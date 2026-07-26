import AppKit
import Foundation

/// A single FIBO generation request managed by ``FiboJobStore``.
///
/// FIBO (Bria) is a JSON-native text-to-image model: `prompt` is EITHER a valid
/// JSON object (a fixed structured schema the SmolLM3 encoder tokenizes verbatim)
/// OR plain text — `mflux-generate-fibo` auto-runs the FIBO-VLM to structure plain
/// text into JSON when `json.loads` fails. Two variants share the pipeline:
/// ``.fibo`` (base, CFG + negative prompt) and ``.fiboLite`` (distilled, guidance
/// 1.0, few-step). Because plain-text prompts need the CLI's VLM pass (which the
/// warm driver skips), FIBO always runs CLI-only.
@Observable
final class FiboJob: Identifiable {
    let id: UUID
    /// Which FIBO variant this job runs: `.fibo` (base) or `.fiboLite` (distilled).
    var modelVariant: FluxModelVariant
    /// The prompt: a JSON object (structured schema) or plain text (VLM-structured by the CLI).
    var prompt: String
    var negativePrompt: String
    var width: Int
    var height: Int
    /// Requested seed. Use `-1` to let the runner pick a random seed at execution time.
    var seed: Int
    /// Multiple seeds for batch generation. Empty array = single-seed run.
    var seeds: [Int]
    var steps: Int
    var guidance: Double
    var quantize: Int
    /// Low-RAM mode (`--low-ram`): caps the MLX buffer cache and frees the text encoder
    /// and transformer around the denoise loop. FIBO carries a 3B SmolLM3 encoder on
    /// top of the DiT, so this is what makes it fit on a smaller machine.
    var lowRam: Bool
    /// Tiled VAE decode size in px (`--vae-tile-size`, which implies `--vae-tiling`);
    /// nil decodes the whole frame. Note mflux already installs a default tiled decode
    /// whenever `--low-ram` is on, so Low RAM alone tiles at its own size.
    var vaeTileSize: Int?
    /// FIBO Edit only: generate at this fraction of the source image's size, sent as
    /// mflux's scale-factor form (`--width 0.5x`, with the other axis auto-computed).
    /// nil generates at the source's own size, which for a phone photo means a
    /// 4032x3024 render. Note RMBG upsamples the matte back to the source before
    /// compositing, so a smaller size costs alpha precision, not output resolution.
    var editScale: Double?
    /// For txt2img variants: an optional init image for img2img (empty = pure
    /// text-to-image). For ``.fiboEdit``: the REQUIRED source image to edit.
    var imagePath: String
    /// How strongly the init image influences the output (0.05–0.95). Only used for
    /// img2img on the txt2img variants; FIBO Edit ignores it.
    var imageStrength: Double
    /// FIBO Edit only: an optional mask for a localized edit (same size as the
    /// source image). Empty string = edit the whole image.
    var maskPath: String
    /// FIBO Edit (RMBG) only: also write the raw grayscale alpha matte next to the
    /// output image.
    var emitMatte: Bool
    /// Output subfolder within the global output directory. Empty string = root.
    var board: String

    var status: JobStatus
    /// Raw stdout/stderr from the generation process. Appended in real time during a run.
    var log: String
    /// Absolute path to the finished image file. Set when the run succeeds.
    var outputPath: String?
    var outputPaths: [String] = [] // transient — multi-seed outputs, not persisted
    var outputThumbnails: [Data] = [] // transient — thumbnails for fan-out, not persisted
    var completedSeedsInBatch: Int = 0 // transient — incremented as each seed's image lands
    /// The seed that was actually used. Differs from ``seed`` when ``seed`` is `-1`.
    var resolvedSeed: Int?
    /// JPEG thumbnail cached in memory and persisted with the job.
    var thumbnailData: Data?
    var currentStep: Int
    var totalSteps: Int
    var latestStepwisePath: String?
    var statusLine: String = "" // transient: live CLI status for display during load/download
    var stepTiming: String? // transient: "1:23 elapsed · 0:05 left" from tqdm
    var isDenoising: Bool = false // transient: true once the denoising loop emits its first 0/N line
    let createdAt: Date
    var startedAt: Date?
    var completedAt: Date?

    /// Whether this job runs the distilled, guidance-free FIBO Lite weights.
    var isLite: Bool {
        modelVariant.isFiboLite
    }

    var progressFraction: Double {
        guard totalSteps > 0 else { return 0 }
        return Double(currentStep) / Double(totalSteps)
    }

    var displayName: String {
        "\(modelVariant.displayName) · \(width)×\(height) · \(steps) steps"
    }

    init(
        id: UUID = UUID(),
        modelVariant: FluxModelVariant = .fibo,
        prompt: String = "",
        negativePrompt: String = "",
        width: Int = 1024,
        height: Int = 1024,
        seed: Int = -1,
        seeds: [Int] = [],
        steps: Int = 50,
        guidance: Double = 5.0,
        quantize: Int = 8,
        lowRam: Bool = false,
        vaeTileSize: Int? = nil,
        editScale: Double? = nil,
        imagePath: String = "",
        imageStrength: Double = 0.75,
        maskPath: String = "",
        emitMatte: Bool = false,
        board: String = "Default",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.modelVariant = modelVariant.isFibo ? modelVariant : .fibo
        self.prompt = prompt
        self.negativePrompt = negativePrompt
        self.width = width
        self.height = height
        self.seed = seed
        self.seeds = seeds
        self.steps = steps
        self.guidance = guidance
        self.quantize = quantize
        self.lowRam = lowRam
        self.vaeTileSize = vaeTileSize
        self.editScale = editScale
        self.imagePath = imagePath
        self.imageStrength = imageStrength
        self.maskPath = maskPath
        self.emitMatte = emitMatte
        self.board = board
        status = .pending
        log = ""
        currentStep = 0
        totalSteps = steps
        self.createdAt = createdAt
    }
}

extension FiboJob: Codable {
    enum CodingKeys: String, CodingKey {
        case id, modelVariant, prompt, negativePrompt
        case width, height, seed, seeds, steps, guidance, quantize, lowRam, vaeTileSize, editScale
        case imagePath, imageStrength, maskPath, emitMatte, board
        case status, log, outputPath, resolvedSeed, thumbnailData
        case currentStep, totalSteps, createdAt, startedAt, completedAt
    }

    convenience init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(UUID.self, forKey: .id),
            modelVariant: (try? c.decode(FluxModelVariant.self, forKey: .modelVariant)) ?? .fibo,
            prompt: (try? c.decode(String.self, forKey: .prompt)) ?? "",
            negativePrompt: (try? c.decode(String.self, forKey: .negativePrompt)) ?? "",
            width: (try? c.decode(Int.self, forKey: .width)) ?? 1024,
            height: (try? c.decode(Int.self, forKey: .height)) ?? 1024,
            seed: (try? c.decode(Int.self, forKey: .seed)) ?? -1,
            seeds: (try? c.decode([Int].self, forKey: .seeds)) ?? [],
            steps: (try? c.decode(Int.self, forKey: .steps)) ?? 50,
            guidance: (try? c.decode(Double.self, forKey: .guidance)) ?? 5.0,
            quantize: (try? c.decode(Int.self, forKey: .quantize)) ?? 8,
            lowRam: (try? c.decode(Bool.self, forKey: .lowRam)) ?? false,
            vaeTileSize: try? c.decode(Int.self, forKey: .vaeTileSize),
            editScale: try? c.decode(Double.self, forKey: .editScale),
            imagePath: (try? c.decode(String.self, forKey: .imagePath)) ?? "",
            imageStrength: (try? c.decode(Double.self, forKey: .imageStrength)) ?? 0.75,
            maskPath: (try? c.decode(String.self, forKey: .maskPath)) ?? "",
            emitMatte: (try? c.decode(Bool.self, forKey: .emitMatte)) ?? false,
            board: (try? c.decode(String.self, forKey: .board)) ?? "Default",
            createdAt: (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        )
        status = (try? c.decode(JobStatus.self, forKey: .status)) ?? .pending
        log = (try? c.decode(String.self, forKey: .log)) ?? ""
        outputPath = try? c.decode(String.self, forKey: .outputPath)
        resolvedSeed = try? c.decode(Int.self, forKey: .resolvedSeed)
        thumbnailData = try? c.decode(Data.self, forKey: .thumbnailData)
        currentStep = (try? c.decode(Int.self, forKey: .currentStep)) ?? 0
        totalSteps = (try? c.decode(Int.self, forKey: .totalSteps)) ?? steps
        startedAt = try? c.decode(Date.self, forKey: .startedAt)
        completedAt = try? c.decode(Date.self, forKey: .completedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(modelVariant, forKey: .modelVariant)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(negativePrompt, forKey: .negativePrompt)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(seed, forKey: .seed)
        try c.encode(seeds, forKey: .seeds)
        try c.encode(steps, forKey: .steps)
        try c.encode(guidance, forKey: .guidance)
        try c.encode(quantize, forKey: .quantize)
        try c.encode(lowRam, forKey: .lowRam)
        try c.encodeIfPresent(vaeTileSize, forKey: .vaeTileSize)
        try c.encodeIfPresent(editScale, forKey: .editScale)
        try c.encode(imagePath, forKey: .imagePath)
        try c.encode(imageStrength, forKey: .imageStrength)
        try c.encode(maskPath, forKey: .maskPath)
        try c.encode(emitMatte, forKey: .emitMatte)
        try c.encode(board, forKey: .board)
        try c.encode(status, forKey: .status)
        try c.encode(log, forKey: .log)
        try c.encode(currentStep, forKey: .currentStep)
        try c.encode(totalSteps, forKey: .totalSteps)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(outputPath, forKey: .outputPath)
        try c.encodeIfPresent(resolvedSeed, forKey: .resolvedSeed)
        try c.encodeIfPresent(thumbnailData, forKey: .thumbnailData)
        try c.encodeIfPresent(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(completedAt, forKey: .completedAt)
    }
}
