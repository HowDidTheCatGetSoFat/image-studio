import AppKit
import SwiftUI

/// FIBO submission form. FIBO is JSON-native: the prompt field takes EITHER a
/// structured JSON object OR plain text (the CLI's FIBO-VLM structures plain text
/// into JSON automatically). Base FIBO uses classifier-free guidance + a negative
/// prompt; FIBO Lite is distilled (guidance 1.0, no negative). Optional img2img.
struct FiboParamsPanelView: View {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    @Bindable var params: FiboParamsPanelState
    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    @Environment(TimingStore.self) private var timing

    @State private var isImageDropTargeted: Bool = false
    @State private var isMaskDropTargeted: Bool = false
    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ["png", "jpg", "jpeg", "webp"])

    /// Learned-time estimate for the current FIBO configuration.
    private var estimate: TimingStore.Estimate? {
        timing.estimate(
            model: params.variant.rawValue,
            quantize: params.quantize, lowRam: false,
            steps: params.steps,
            megapixels: Double(params.width * params.height) / 1_000_000
        )
    }

    /// Whether the current prompt parses as JSON (drives the badge).
    private var promptIsJSON: Bool {
        let trimmed = params.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    var body: some View {
        if params.isEdit {
            editPromptSection
        } else {
            scenePromptSection
        }

        Divider()

        SectionContainerView(
            title: params.isEdit ? "Image to edit" : "Image Input",
            info: params.isEdit
                ? "The source image FIBO Edit modifies (required). Drag an image here or "
                + "click to browse. Output dimensions follow this image."
                : "Optional reference image for image-to-image generation. Drag an image "
                + "here or click to browse. Higher strength = closer to the original image."
        ) {
            img2ImgSection
        }
        .onAppear { clipboardMonitor.start() }
        .onDisappear { clipboardMonitor.stop() }

        if params.isEdit {
            Divider()
            SectionContainerView(
                title: "Mask (optional)",
                info: "Restrict the edit to part of the image. White areas are edited, black "
                    + "kept. The mask must match the source image's size."
            ) {
                maskSection
            }
            if params.variant.isFiboEditRMBG {
                Divider()
                SectionContainerView(
                    title: "Matte",
                    info: "Fibo-Edit-RMBG cuts the subject out onto transparency. It can also "
                        + "save the raw grayscale alpha matte next to the result, handy for "
                        + "compositing the subject onto a new background."
                ) {
                    Toggle(isOn: $params.emitMatte) {
                        Text("Also save the grayscale matte").font(.caption)
                    }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Save grayscale matte")
                }
            }
        }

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

        if !params.isEdit {
            Divider()
            SectionContainerView(title: nil, info: nil) {
                VStack(alignment: .leading, spacing: 6) {
                    DimensionPickerView(width: $params.width, height: $params.height, constraints: .fibo)
                    GenerationEstimateView(estimate: estimate, width: params.width, height: params.height)
                }
            }
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            stepsAndSeedRow
        }

        if !params.isLite {
            Divider()
            SectionContainerView(
                title: "Guidance",
                info: params.isEdit
                    ? "How closely the edit follows your instruction. Fibo-Edit-RMBG is tuned "
                    + "around 1.0."
                    : "How closely the model follows your prompt. Base FIBO is tuned around 5.0; "
                    + "FIBO Lite runs guidance-free."
            ) {
                guidanceRow
            }
        }
    }

    // MARK: - Prompt sections

    /// The JSON-native scene prompt (structured editor / raw JSON-or-text) for the
    /// txt2img FIBO variants.
    private var scenePromptSection: some View {
        SectionContainerView(
            title: "Prompt",
            info: "FIBO is JSON-native. The Structured editor builds the JSON for you "
                + "field by field. Raw mode takes a pasted JSON object OR a plain "
                + "description — plain text is structured by the FIBO-VLM. Either way the "
                + "model stays warm between runs; a plain description just pays a one-time "
                + "VLM load the first time you use it."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $params.useStructured) {
                    Text("Structured").tag(true)
                    Text("Raw / plain").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if params.useStructured {
                    Label("Builds JSON → stays warm", systemImage: "bolt.fill")
                        .font(.caption2).foregroundStyle(.green)
                    FiboVLMAssistView(params: params)
                    FiboPromptEditorView(prompt: $params.structured)
                } else {
                    GrowingPromptField(
                        text: $params.prompt,
                        placeholder: "Paste a FIBO JSON object, or type a plain description…",
                        label: "Prompt",
                        hint: "A JSON object (warm) or plain text (VLM-structured, not warm)"
                    )
                    if !params.prompt.trimmingCharacters(in: .whitespaces).isEmpty {
                        Label(promptIsJSON ? "Structured JSON — stays warm" : "Plain text — VLM structures it (warm after 1st load)",
                              systemImage: promptIsJSON ? "curlybraces" : "text.alignleft")
                            .font(.caption2)
                            .foregroundStyle(promptIsJSON ? .green : .secondary)
                    }
                }

                if !params.isLite {
                    GrowingPromptField(
                        text: $params.negativePrompt,
                        placeholder: "Negative prompt (optional)…",
                        label: "Negative prompt",
                        hint: "Describe elements to avoid"
                    )
                }
            }
        } accessory: {
            HStack(spacing: 6) {
                if !params.useStructured {
                    ScenarioGeneratorButton { params.prompt = $0 }
                    PromptHistoryButton { params.prompt = $0 }
                }
            }
        }
    }

    /// The plain-language edit instruction for FIBO Edit. Required for the general
    /// editor; optional for RMBG (an empty instruction removes the background).
    private var editPromptSection: some View {
        SectionContainerView(
            title: "Edit instruction",
            info: params.variant.isFiboEditRMBG
                ? "Optional. Leave empty to cut the main subject out of the background. Or "
                + "describe which subject to keep (e.g. \"keep the red car\")."
                : "Describe the change in plain language (e.g. \"make the car red\", \"add "
                + "sunglasses\"). The FIBO-VLM turns it into a structured edit against your "
                + "source image."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                GrowingPromptField(
                    text: $params.prompt,
                    placeholder: params.variant.isFiboEditRMBG
                        ? "What subject to keep? (optional — empty removes the background)…"
                        : "What should change?…",
                    label: "Edit instruction",
                    hint: "Plain language; the VLM structures it against the source image"
                )
                // The edit model runs classifier-free guidance whenever guidance != 1.0,
                // so a negative prompt works here just like it does for base FIBO.
                GrowingPromptField(
                    text: $params.negativePrompt,
                    placeholder: "Negative prompt (optional)…",
                    label: "Negative prompt",
                    hint: params.guidance == 1.0
                        ? "Needs guidance above 1.0 to take effect"
                        : "Describe elements to avoid"
                )
            }
        } accessory: {
            PromptHistoryButton { params.prompt = $0 }
        }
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
                        description: params.isLite
                            ? "FIBO Lite is distilled for few-step generation (~8). More steps add "
                            + "compute with diminishing returns."
                            : "Base FIBO uses ~50 steps. More steps = more compute with diminishing "
                            + "quality returns."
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

    // MARK: - Guidance (base only)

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

    // MARK: - Img2img

    private var img2ImgSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !params.imagePath.isEmpty {
                HStack(spacing: 4) {
                    Spacer()
                    Button { params.imagePath = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption).foregroundStyle(.secondary)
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
                        // FIBO Edit has no img2img strength — the whole source image is edited.
                        if !params.isEdit {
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
        }
        .dropDestination(for: String.self, action: { paths, _ in
            guard let path = paths.first else { return false }
            let ext = (path as NSString).pathExtension.lowercased()
            guard Self.imageExtensions.contains(ext) else { return false }
            params.imagePath = path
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
                }
            }
            return true
        }
        .dropHighlight(isImageDropTargeted)
    }

    // MARK: - Img2img helpers

    private func pasteImage() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { Self.imageExtensions.contains($0.pathExtension.lowercased()) }) {
            params.imagePath = url.path
            return
        }
        guard let image = NSImage(pasteboard: pb) else { return }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasted-fibo-\(Int(Date().timeIntervalSince1970)).png")
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: tmp)
        params.imagePath = tmp.path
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

    // MARK: - Mask (FIBO Edit)

    private var maskSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if params.maskPath.isEmpty {
                Button { browseMask() } label: {
                    HStack {
                        Image(systemName: "square.dashed")
                        Text("Choose Mask…")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Choose mask image")
            } else {
                HStack(spacing: 8) {
                    if let img = NSImage(contentsOfFile: params.maskPath) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .thumbnailHoverPreview(imagePath: params.maskPath)
                    }
                    Text(URL(fileURLWithPath: params.maskPath).lastPathComponent)
                        .font(.caption).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { params.maskPath = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove mask")
                }
                // mflux rejects a mask whose pixel size differs from the source image,
                // and on some paths it reports that failure as a success that wrote no
                // file — so say so here and keep Generate disabled.
                if params.maskSizeMismatch {
                    Label("Mask size doesn't match the source image — pick a mask with the same dimensions",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .dropDestination(for: String.self, action: { paths, _ in
            guard let path = paths.first else { return false }
            let ext = (path as NSString).pathExtension.lowercased()
            guard Self.imageExtensions.contains(ext) else { return false }
            params.maskPath = path
            return true
        }, isTargeted: { isMaskDropTargeted = $0 })
        // In-app gallery drags arrive as a plain path String; Finder drags arrive as
        // public.file-url, so both destinations are needed (same pairing as the
        // source-image well above).
        .onDrop(of: [.fileURL], isTargeted: $isMaskDropTargeted) { providers in
            providers.first?.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                guard let data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let ext = url.pathExtension.lowercased()
                guard Self.imageExtensions.contains(ext) else { return }
                DispatchQueue.main.async {
                    self.params.maskPath = url.path
                }
            }
            return true
        }
        .dropHighlight(isMaskDropTargeted)
    }

    private func browseMask() {
        let panel = NSOpenPanel()
        panel.allowsOtherFileTypes = true
        panel.title = "Select Mask Image"
        if panel.runModal() == .OK, let url = panel.url,
           Self.imageExtensions.contains(url.pathExtension.lowercased()) {
            params.maskPath = url.path
        }
    }
}
