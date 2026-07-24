import AppKit
import SwiftUI

/// Qwen submission form. Two checkpoints share this panel: Qwen-Image (txt2img
/// with an optional img2img reference) and Qwen-Image Edit (multi-image reference
/// edit). Prompt (+ negative prompt), dimensions, steps, guidance, seed/batch,
/// LoRA, and output folder. The image section branches on the picked variant.
struct QwenParamsPanelView: View {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    @Bindable var params: QwenParamsPanelState
    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    @Environment(TimingStore.self) private var timing
    @Environment(LoraLibraryStore.self) private var loraLibrary

    @State private var isImageDropTargeted: Bool = false
    @State private var isEditDropTargeted: Bool = false
    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ["png", "jpg", "jpeg", "webp"])

    /// Learned-time estimate for the current Qwen configuration.
    private var estimate: TimingStore.Estimate? {
        timing.estimate(
            model: params.variant.rawValue,
            quantize: params.quantize, lowRam: false,
            steps: params.steps,
            megapixels: Double(params.width * params.height) / 1_000_000
        )
    }

    var body: some View {
        SectionContainerView(
            title: "Prompt",
            info: params.isEditVariant
                ? "Describe the edit to apply to your reference image(s). Qwen-Image Edit "
                + "conditions on one or more images plus the prompt.\n\n"
                + "Wildcards: {red|black|white} makes Generate run one job per option "
                + "(up to 10), in order. Smaller groups cycle; a batch count overrides."
                : "Describe what you want to generate. Qwen-Image uses classifier-free "
                + "guidance; add a negative prompt to steer away from elements.\n\n"
                + "Wildcards: {red|black|white} makes Generate run one job per option "
                + "(up to 10), in order. Smaller groups cycle; a batch count overrides."
        ) {
            GrowingPromptField(
                text: $params.prompt,
                placeholder: params.isEditVariant ? "Describe the edit…" : "Describe your image…",
                label: "Prompt",
                hint: "Describe the image you want to generate",
                tokenSoftCap: params.variant.promptTokenSoftCap
            )
            GrowingPromptField(
                text: $params.negativePrompt,
                placeholder: "Negative prompt (optional)…",
                label: "Negative prompt",
                hint: "Describe elements to avoid (used when Guidance > 1)"
            )
        } accessory: {
            HStack(spacing: 6) {
                ScenarioGeneratorButton { params.prompt = $0 }
                PromptHistoryButton { params.prompt = $0 }
            }
        }

        Divider()

        SectionContainerView(
            title: params.isEditVariant ? "Reference Images" : "Image Input",
            info: params.isEditVariant
                ? "One or more reference images to edit. Drag here or click to add; drag rows "
                + "to reorder. Qwen-Image Edit conditions the generation on these images."
                : "Optional reference image for image-to-image generation. Drag an image "
                + "here or click to browse. Higher strength = closer to the original image."
        ) {
            if params.isEditVariant {
                editImagesSection
            } else {
                img2ImgSection
            }
        }
        .onAppear { clipboardMonitor.start() }
        .onDisappear { clipboardMonitor.stop() }

        Divider()

        SectionContainerView(
            title: "Folder",
            info: "Organizes generated images into named subfolders inside your output "
                + "directory. Leave as Default to keep everything in one place."
        ) {
            FolderComboBox(
                text: $params.board,
                options: gallery.boards.filter { $0 != "Default" },
                placeholder: "Default"
            )
            .accessibilityLabel("Output group")
            .accessibilityHint("Subfolder name for organizing generated images")
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            VStack(alignment: .leading, spacing: 6) {
                DimensionPickerView(width: $params.width, height: $params.height, constraints: .qwen)
                GenerationEstimateView(estimate: estimate, width: params.width, height: params.height)
            }
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            stepsAndSeedRow
        }

        Divider()

        SectionContainerView(
            title: "Guidance",
            info: "How closely the model follows your prompt. Higher = stricter adherence. "
                + "Qwen-Image is tuned around 3.5, Qwen-Image Edit around 2.5."
        ) {
            guidanceRow
        }

        Divider()

        LoraManagerView(
            loras: $params.loras,
            showAdd: false,
            defaultLoras: loraLibrary.defaultLoras(for: .qwen),
            modelFamily: .qwen,
            library: loraLibrary,
            onInsertTriggerWords: { params.prompt = insertTriggerWords($0, into: params.prompt) },
            onReset: {
                params.loras = loraLibrary.defaultLoras(for: .qwen)
            }
        )
        .padding(.bottom, 8)
    }

    // MARK: - Steps + Seed (one row)

    private var stepsAndSeedRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Text("Steps").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                    InfoButton(
                        title: "Denoising Steps",
                        description: "More steps add compute with diminishing returns; 20–30 is typical for Qwen."
                    )
                }
                Stepper(value: $params.steps, in: 1 ... 100) {
                    TextField("", value: $params.steps, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                        .onSubmit { params.steps = max(1, min(100, params.steps)) }
                }
                .accessibilityLabel("Steps")
                .accessibilityValue("\(params.steps)")
            }

            Divider().frame(height: 44)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Text("Seed").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                    InfoButton(
                        title: "Random Seed",
                        description: "The same seed + prompt produces the same image every time. "
                            + "Use -1 for a unique result each run."
                    )
                }
                HStack(spacing: 4) {
                    TextField("-1", value: $params.seed, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 100)
                        .accessibilityLabel("Seed")
                        .accessibilityHint("Use -1 for random")
                    Button {
                        params.seed = Int.random(in: 0 ..< 1_000_000_000)
                    } label: {
                        Image(systemName: "dice").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pick random seed")
                    Button {
                        params.seed = -1
                    } label: {
                        Image(systemName: "arrow.counterclockwise").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reset to random (-1)")
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Guidance

    private var guidanceRow: some View {
        HStack(spacing: 6) {
            Slider(value: $params.guidance, in: 1.0 ... 15.0, step: 0.5)
                .accessibilityLabel("Guidance")
                .accessibilityValue(String(format: "%.1f", params.guidance))
                .accessibilityHint("Higher = follows prompt more strictly.")
            Text(String(format: "%.1f", params.guidance))
                .font(.system(.caption, design: .monospaced))
                .frame(width: 28)
        }
    }

    // MARK: - Img2img (txt2img variant)

    private var img2ImgSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !params.imagePath.isEmpty {
                HStack(spacing: 4) {
                    Spacer()
                    Button {
                        params.imagePath = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove reference image")
                }
            }

            if params.imagePath.isEmpty {
                HStack(spacing: 6) {
                    Button { browseImage() } label: {
                        HStack {
                            Image(systemName: "photo.badge.plus")
                            Text("Choose Image…")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Choose reference image")

                    if clipboardMonitor.hasImage {
                        Button { pasteImage() } label: {
                            Image(systemName: "doc.on.clipboard")
                                .padding(.vertical, 6)
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("Paste image from clipboard")
                        .help("Paste image from clipboard")
                    }
                }
            } else {
                HStack(spacing: 8) {
                    if let img = NSImage(contentsOfFile: params.imagePath) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .thumbnailHoverPreview(imagePath: params.imagePath)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(URL(fileURLWithPath: params.imagePath).lastPathComponent)
                            .font(.caption).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 4) {
                            Text("Strength").font(.caption2).foregroundStyle(.secondary)
                            Slider(value: $params.imageStrength, in: 0.05 ... 0.95)
                                .onChange(of: params.imageStrength) { _, v in params.imageStrength = round(v / 0.05) * 0.05 }
                                .accessibilityLabel("Image strength")
                                .accessibilityValue(String(format: "%.0f%%", params.imageStrength * 100))
                            Text(String(format: "%.0f%%", params.imageStrength * 100))
                                .font(.caption2).monospacedDigit().frame(width: 30)
                        }
                    }
                }
            }
        }
        .dropDestination(for: String.self, action: { paths, _ in
            guard let path = paths.first else { return false }
            let ext = (path as NSString).pathExtension.lowercased()
            guard Self.imageExtensions.contains(ext) else { return false }
            params.imagePath = path
            params.adoptResolvedPromptForImg2Img(at: path)
            return true
        }, isTargeted: { isImageDropTargeted = $0 })
        .onDrop(of: [.fileURL], isTargeted: $isImageDropTargeted) { providers in
            providers.first?.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                guard let data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let ext = url.pathExtension.lowercased()
                guard Self.imageExtensions.contains(ext) else { return }
                DispatchQueue.main.async {
                    self.params.imagePath = url.path
                    self.params.adoptResolvedPromptForImg2Img(at: url.path)
                }
            }
            return true
        }
        .dropHighlight(isImageDropTargeted)
    }

    // MARK: - Multi-image edit (edit variant)

    private var editImagesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !params.editImagePaths.isEmpty {
                HStack(spacing: 4) {
                    Spacer()
                    Button { params.editImagePaths = [] } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove all images")
                }

                VStack(spacing: 4) {
                    ForEach(Array(params.editImagePaths.enumerated()), id: \.offset) { idx, path in
                        editImageRow(path: path, index: idx)
                    }
                    .onMove { from, to in params.editImagePaths.move(fromOffsets: from, toOffset: to) }
                }
            }

            HStack(spacing: 6) {
                Button { browseEditImages() } label: {
                    HStack {
                        Image(systemName: "photo.badge.plus")
                        Text(params.editImagePaths.isEmpty ? "Choose Image…" : "Add Image…")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Add reference image")

                if clipboardMonitor.hasImage {
                    Button { pasteEditImage() } label: {
                        Image(systemName: "doc.on.clipboard")
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Paste image from clipboard")
                    .help("Paste image from clipboard")
                }
            }
        }
        .dropDestination(for: String.self, action: { paths, _ in
            let valid = paths.filter { Self.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            guard !valid.isEmpty else { return false }
            for path in valid where !params.editImagePaths.contains(path) {
                params.editImagePaths.append(path)
            }
            return true
        }, isTargeted: { isEditDropTargeted = $0 })
        .onDrop(of: [.fileURL], isTargeted: $isEditDropTargeted) { providers in
            for provider in providers {
                provider.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    guard Self.imageExtensions.contains(url.pathExtension.lowercased()) else { return }
                    DispatchQueue.main.async {
                        if !self.params.editImagePaths.contains(url.path) { self.params.editImagePaths.append(url.path) }
                    }
                }
            }
            return true
        }
        .dropHighlight(isEditDropTargeted)
    }

    private func editImageRow(path: String, index: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.caption).foregroundStyle(.tertiary)
                .help("Drag to reorder")
            if let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .thumbnailHoverPreview(imagePath: path)
            }
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.caption).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                params.editImagePaths.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove image")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Image helpers

    private func pasteImage() {
        guard let path = imagePathFromPasteboard(tempPrefix: "pasted-qwen") else { return }
        params.imagePath = path
    }

    private func pasteEditImage() {
        guard let path = imagePathFromPasteboard(tempPrefix: "pasted-qwen-edit") else { return }
        if !params.editImagePaths.contains(path) { params.editImagePaths.append(path) }
    }

    private func imagePathFromPasteboard(tempPrefix: String) -> String? {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { Self.imageExtensions.contains($0.pathExtension.lowercased()) }) {
            return url.path
        }
        guard let image = NSImage(pasteboard: pb) else { return nil }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(tempPrefix)-\(Int(Date().timeIntervalSince1970)).png")
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? png.write(to: tmp)
        return tmp.path
    }

    private func browseImage() {
        let panel = NSOpenPanel()
        panel.allowsOtherFileTypes = true
        panel.title = "Select Reference Image"
        if panel.runModal() == .OK, let url = panel.url {
            if Self.imageExtensions.contains(url.pathExtension.lowercased()) {
                params.imagePath = url.path
            }
        }
    }

    private func browseEditImages() {
        let panel = NSOpenPanel()
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = true
        panel.title = "Select Images"
        if panel.runModal() == .OK {
            let valid = panel.urls.filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
            for url in valid where !params.editImagePaths.contains(url.path) {
                params.editImagePaths.append(url.path)
            }
        }
    }
}
