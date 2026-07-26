import AppKit
import SwiftUI

/// Reads the true pixel dimensions (not point size) of the image at `path`. A pure
/// header read with no shared state, so it is callable off the main actor: the sheet
/// measures the source on a detached task rather than blocking the interface.
private nonisolated func seedVR2PixelSize(ofImageAt path: String) -> CGSize? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int,
          let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
    return CGSize(width: w, height: h)
}

/// Sheet for configuring a SeedVR2 upscale of one or more existing images. SeedVR2
/// is prompt-free super-resolution, so the only inputs are scale factor, softness,
/// model size (3B/7B), and quantize. Presented from the "Upscale…" action in the
/// preview pane / gallery detail; a gallery multi-selection passes every selected
/// image, and the chosen settings apply to all of them. On confirm it hands the
/// fully-built ``SeedVR2Job``s back to ``ContentView`` for enqueueing and remembers
/// the choices as defaults.
struct SeedVR2UpscaleSheet: View {
    /// One image to upscale, paired with the gallery board its result should land in.
    struct Source: Identifiable {
        let id = UUID()
        let path: String
        let board: String
    }

    let sources: [Source]
    let settings: AppSettings
    let onConfirm: ([SeedVR2Job]) -> Void
    let onCancel: () -> Void

    @State private var scale: Int
    /// 0 = use the scale factor above; otherwise a shortest-edge pixel target.
    @State private var shortEdge: Int = 0
    @State private var softness: Double
    @State private var is7B: Bool
    @State private var quantize: Int
    /// Memory levers. SeedVR2 has no per-model Settings form — its defaults are the
    /// AppSettings scalars this sheet writes back — so they belong here.
    @State private var lowRam: Bool
    @State private var vaeTileSize: Int
    /// -1 = random seed each run; otherwise a fixed integer seed (matches the
    /// generation param forms' seed convention).
    @State private var seed: Int = -1
    @State private var sourceSize: CGSize?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upscale with SeedVR2").font(.headline)
                    Text(subtitle)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)

            Divider()

            VStack(alignment: .leading, spacing: 18) {
                scaleRow
                shortEdgeRow
                softnessRow
                modelRow
                quantizeRow
                memoryRow
                seedRow
            }
            .padding(20)

            Divider()

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(isBatch ? "Upscale \(sources.count)" : "Upscale") { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 440)
        .onAppear(perform: loadSourceSize)
    }

    // MARK: - Rows

    private var scaleRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Scale").font(.subheadline).fontWeight(.medium)
                Spacer()
                Text(resultDimsLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Picker("", selection: $scale) {
                Text("2×").tag(2)
                Text("3×").tag(3)
                Text("4×").tag(4)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// An absolute shortest-edge target, which the scale picker cannot express. It is
    /// the only way to ask for a fixed output size, or for anything below 2x when the
    /// source is already large.
    private var shortEdgeRow: some View {
        HStack {
            Text("Or target size").font(.subheadline).fontWeight(.medium)
            Spacer()
            Picker("", selection: $shortEdge) {
                Text("Use factor").tag(0)
                Text("1080 px").tag(1080)
                Text("1440 px").tag(1440)
                Text("2160 px").tag(2160)
                Text("4320 px").tag(4320)
            }
            .pickerStyle(.menu).labelsHidden().frame(width: 130)
        }
        .accessibilityLabel("Shortest-edge target")
        .accessibilityHint("Overrides the scale factor with a fixed shortest edge")
    }

    private var softnessRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Softness").font(.subheadline).fontWeight(.medium)
                Spacer()
                Text(String(format: "%.2f", softness))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $softness, in: 0 ... 1, step: 0.05)
            Text("0 keeps maximum detail; higher values smooth noise and artifacts.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private var modelRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Model").font(.subheadline).fontWeight(.medium)
            Picker("", selection: $is7B) {
                Text("3B — fast").tag(false)
                Text("7B — quality").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var quantizeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quantize").font(.subheadline).fontWeight(.medium)
            Picker("", selection: $quantize) {
                Text("None").tag(0)
                Text("8-bit").tag(8)
                Text("4-bit").tag(4)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// Low RAM and tiled decode. A 7B 4x run decodes a latent for an 8K-ish frame with
    /// the transformer still resident, and that decode is the peak — so these are the
    /// only in-app remedy when it will not fit.
    private var memoryRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $lowRam) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Low RAM").font(.subheadline).fontWeight(.medium)
                    Text("Frees the transformer and text encoder around the run, at a speed cost.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Tiled decode").font(.subheadline).fontWeight(.medium)
                Spacer()
                Picker("", selection: $vaeTileSize) {
                    // mflux requires >= 128 and a multiple of 16.
                    Text("Auto").tag(0)
                    Text("512 px").tag(512)
                    Text("384 px").tag(384)
                    Text("256 px").tag(256)
                }
                .pickerStyle(.menu).labelsHidden().frame(width: 130)
            }
            Text("An explicit tile size also overrides the tiling Low RAM sets on its own.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .contain)
    }

    private var seedRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text("Seed").font(.subheadline).fontWeight(.medium)
                InfoButton(
                    title: "Random Seed",
                    description: "The same seed + input image produces the same upscale every time."
                        + " Use -1 for a unique result each run."
                )
            }
            HStack(spacing: 4) {
                TextField("-1", value: $seed, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 100)
                    .accessibilityLabel("Seed")
                    .accessibilityHint("Use -1 for random")
                Button {
                    seed = Int.random(in: 0 ..< 1_000_000_000)
                } label: {
                    Image(systemName: "dice").font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pick random seed")
                Button {
                    seed = -1
                } label: {
                    Image(systemName: "arrow.counterclockwise").font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset to random (-1)")
                Spacer()
            }
        }
    }

    // MARK: - Helpers

    private var isBatch: Bool {
        sources.count > 1
    }

    /// Header subtitle: the single filename, or a count for a multi-selection.
    private var subtitle: String {
        if isBatch { return "\(sources.count) images" }
        return (sources.first?.path as NSString?)?.lastPathComponent ?? ""
    }

    /// What SeedVR2 will actually produce for a source of this size. A shortest-edge
    /// target overrides the scale factor, so the projection has to follow whichever mode
    /// is active. Both the preview label and the job's recorded dimensions come from
    /// here, so they cannot disagree with each other or with the result.
    private func projectedSize(for size: CGSize) -> (width: Int, height: Int) {
        let sourceW = Int(size.width)
        let sourceH = Int(size.height)
        guard shortEdge > 0, sourceW > 0, sourceH > 0 else {
            return (sourceW * scale, sourceH * scale)
        }
        let factor = Double(shortEdge) / Double(min(sourceW, sourceH))
        return (Int((Double(sourceW) * factor).rounded()), Int((Double(sourceH) * factor).rounded()))
    }

    private var resultDimsLabel: String {
        // Per-image dimensions vary across a batch, so only preview them for a
        // single source; a batch just notes how many images will be upscaled.
        if isBatch { return "\(sources.count) images" }
        guard let size = sourceSize else { return "" }
        let projected = projectedSize(for: size)
        return "\(Int(size.width))×\(Int(size.height)) → \(projected.width)×\(projected.height)"
    }

    init(
        sources: [Source],
        settings: AppSettings,
        onConfirm: @escaping ([SeedVR2Job]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.sources = sources
        self.settings = settings
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _scale = State(initialValue: [2, 3, 4].contains(settings.seedVR2Scale) ? settings.seedVR2Scale : 2)
        _softness = State(initialValue: settings.seedVR2Softness)
        _is7B = State(initialValue: settings.seedVR2Use7B)
        _quantize = State(initialValue: settings.seedVR2Quantize)
        _lowRam = State(initialValue: settings.seedVR2LowRam)
        _vaeTileSize = State(initialValue: settings.seedVR2VaeTileSize)
    }

    private func loadSourceSize() {
        // Only the single-image case shows source→result dimensions in the header.
        guard !isBatch, let path = sources.first?.path else { return }
        Task.detached(priority: .userInitiated) {
            let size = seedVR2PixelSize(ofImageAt: path)
            await MainActor.run { sourceSize = size }
        }
    }

    private func confirm() {
        // Remember the choices as defaults for next time.
        settings.seedVR2Scale = scale
        settings.seedVR2Softness = softness
        settings.seedVR2Use7B = is7B
        settings.seedVR2Quantize = quantize
        settings.seedVR2LowRam = lowRam
        settings.seedVR2VaeTileSize = vaeTileSize

        // One job per source, all sharing the chosen settings. A fixed seed applies
        // to every image; seed -1 lets the runner pick a fresh random seed per job.
        let jobs = sources.map { source -> SeedVR2Job in
            let size = seedVR2PixelSize(ofImageAt: source.path)
            let projected = size.map { projectedSize(for: $0) }
            let outW = projected?.width ?? 0
            let outH = projected?.height ?? 0
            return SeedVR2Job(
                sourcePath: source.path,
                scale: scale,
                shortEdge: shortEdge == 0 ? nil : shortEdge,
                softness: softness,
                is7B: is7B,
                quantize: quantize,
                lowRam: lowRam,
                vaeTileSize: vaeTileSize == 0 ? nil : vaeTileSize,
                seed: seed,
                board: source.board,
                width: outW,
                height: outH
            )
        }
        onConfirm(jobs)
    }
}
