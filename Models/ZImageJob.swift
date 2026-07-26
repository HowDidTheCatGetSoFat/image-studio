import AppKit
import Foundation

/// A single Z-Image generation request managed by ``ZImageJobStore``.
///
/// `ZImageJob` holds both the *input parameters* submitted by the user and the
/// *runtime state* updated while the job executes. All properties are observable;
/// views bind to them directly. Jobs are persisted by ``ZImageJobStore`` and
/// survive app restarts.
///
/// Z-Image is a single-stream DiT text-to-image model with an optional img2img
/// path. ``modelVariant`` selects between distilled Z-Image Turbo (guidance-free)
/// and base Z-Image (classifier-free guidance + negative prompt). `imagePath`
/// empty = pure text-to-image.
@Observable
final class ZImageJob: Identifiable {
    let id: UUID
    /// Which Z-Image variant this job runs: `.zimageTurbo` or `.zimage` (base).
    var modelVariant: FluxModelVariant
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
    var loras: [LoraEntry]
    /// Low-RAM mode (`--low-ram`): caps the MLX buffer cache and frees the text encoder
    /// and transformer around the denoise loop, trading speed for peak memory.
    var lowRam: Bool
    /// Tiled VAE decode size in px (`--vae-tile-size`, which implies `--vae-tiling`);
    /// nil decodes the whole frame. At the large canvases the picker allows, the decode
    /// rather than the denoise loop is the memory spike. Tiles are cross-faded, so this
    /// moves the pixels, which is why the sidecar records it.
    var vaeTileSize: Int?
    /// Sigma schedule: nil for mflux's default, or "karras" / "cosine" /
    /// "exponential". Where the steps sit on the curve is one of the largest levers
    /// on a 9-step distilled model like Z-Image Turbo.
    var sigmaSchedule: String?
    /// Optional init image for img2img. Empty string = pure text-to-image.
    var imagePath: String
    /// How strongly the init image influences the output (0.05–0.95). Only used when `imagePath` is set.
    var imageStrength: Double
    /// ControlNet stack (Union): each valid entry is one `--control type:path:strength`.
    /// Non-empty switches the job to the `mflux-generate-z-image-controlnet` CLI.
    var controls: [ControlEntry]
    /// Global ControlNet multiplier (`--controlnet-strength`, default 0.4).
    var controlnetStrength: Double
    /// Output subfolder within the global output directory. Empty string = root.
    var board: String

    /// True when at least one control entry has a hint image (drives CLI routing).
    var hasControls: Bool {
        controls.contains { $0.isValid }
    }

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

    /// Whether this job uses guidance-free distilled Turbo weights.
    var isTurbo: Bool {
        modelVariant.isZImageTurbo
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
        modelVariant: FluxModelVariant = .zimageTurbo,
        prompt: String = "",
        negativePrompt: String = "",
        width: Int = 1024,
        height: Int = 1024,
        seed: Int = -1,
        seeds: [Int] = [],
        steps: Int = 9,
        guidance: Double = 1.0,
        quantize: Int = 8,
        loras: [LoraEntry] = [],
        lowRam: Bool = false,
        vaeTileSize: Int? = nil,
        sigmaSchedule: String? = nil,
        imagePath: String = "",
        imageStrength: Double = 0.75,
        controls: [ControlEntry] = [],
        controlnetStrength: Double = 0.4,
        board: String = "Default",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.modelVariant = modelVariant.isZImage ? modelVariant : .zimageTurbo
        self.prompt = prompt
        self.negativePrompt = negativePrompt
        self.width = width
        self.height = height
        self.seed = seed
        self.seeds = seeds
        self.steps = steps
        self.guidance = guidance
        self.quantize = quantize
        self.loras = loras
        self.lowRam = lowRam
        self.vaeTileSize = vaeTileSize
        self.sigmaSchedule = sigmaSchedule
        self.imagePath = imagePath
        self.imageStrength = imageStrength
        self.controls = controls
        self.controlnetStrength = controlnetStrength
        self.board = board
        status = .pending
        log = ""
        currentStep = 0
        totalSteps = steps
        self.createdAt = createdAt
    }
}

extension ZImageJob: Codable {
    enum CodingKeys: String, CodingKey {
        case id, modelVariant, prompt, negativePrompt
        case width, height, seed, seeds, steps, guidance, quantize, loras, lowRam, vaeTileSize, sigmaSchedule, imagePath, imageStrength, board
        case controls, controlnetStrength
        case status, log, outputPath, resolvedSeed, thumbnailData
        case currentStep, totalSteps, createdAt, startedAt, completedAt
    }

    convenience init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(UUID.self, forKey: .id),
            modelVariant: (try? c.decode(FluxModelVariant.self, forKey: .modelVariant)) ?? .zimageTurbo,
            prompt: (try? c.decode(String.self, forKey: .prompt)) ?? "",
            negativePrompt: (try? c.decode(String.self, forKey: .negativePrompt)) ?? "",
            width: (try? c.decode(Int.self, forKey: .width)) ?? 1024,
            height: (try? c.decode(Int.self, forKey: .height)) ?? 1024,
            seed: (try? c.decode(Int.self, forKey: .seed)) ?? -1,
            seeds: (try? c.decode([Int].self, forKey: .seeds)) ?? [],
            steps: (try? c.decode(Int.self, forKey: .steps)) ?? 9,
            guidance: (try? c.decode(Double.self, forKey: .guidance)) ?? 1.0,
            quantize: (try? c.decode(Int.self, forKey: .quantize)) ?? 8,
            loras: (try? c.decode([LoraEntry].self, forKey: .loras)) ?? [],
            lowRam: (try? c.decode(Bool.self, forKey: .lowRam)) ?? false,
            vaeTileSize: try? c.decode(Int.self, forKey: .vaeTileSize),
            sigmaSchedule: try? c.decode(String.self, forKey: .sigmaSchedule),
            imagePath: (try? c.decode(String.self, forKey: .imagePath)) ?? "",
            imageStrength: (try? c.decode(Double.self, forKey: .imageStrength)) ?? 0.75,
            controls: (try? c.decode([ControlEntry].self, forKey: .controls)) ?? [],
            controlnetStrength: (try? c.decode(Double.self, forKey: .controlnetStrength)) ?? 0.4,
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
        try c.encode(loras, forKey: .loras)
        try c.encode(lowRam, forKey: .lowRam)
        try c.encodeIfPresent(vaeTileSize, forKey: .vaeTileSize)
        try c.encodeIfPresent(sigmaSchedule, forKey: .sigmaSchedule)
        try c.encode(imagePath, forKey: .imagePath)
        try c.encode(imageStrength, forKey: .imageStrength)
        try c.encode(controls, forKey: .controls)
        try c.encode(controlnetStrength, forKey: .controlnetStrength)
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
