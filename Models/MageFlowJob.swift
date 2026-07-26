import AppKit
import Foundation

/// A single Mage Flow generation request managed by ``MageFlowJobStore``.
///
/// `MageFlowJob` holds both the *input parameters* submitted by the user and the
/// *runtime state* updated while the job executes. All properties are observable;
/// views bind to them directly. Jobs are persisted by ``MageFlowJobStore`` and
/// survive app restarts.
///
/// Mage Flow is Microsoft's native-resolution flow transformer (Qwen3-VL text
/// encoder + its own VAE). ``modelVariant`` selects between the distilled Turbo
/// (4-step, guidance 1.0), the RL-enhanced base (`mage-flow`), and the plain base
/// (`mage-flow-base`) which run classifier-free guidance with a negative prompt.
/// `imagePath` empty = pure text-to-image. Mage Flow does not take LoRA adapters.
@Observable
final class MageFlowJob: Identifiable {
    let id: UUID
    /// Which Mage Flow variant this job runs: `.mageFlowTurbo`, `.mageFlow`, or `.mageFlowBase`.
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
    /// Low-RAM mode (`--low-ram`): caps the MLX buffer cache and frees the text encoder
    /// and transformer around the denoise loop, trading speed for peak memory. Mage Flow
    /// is ~17.5 GB in bf16 on top of a Qwen3-VL encoder. Tiled decode is deliberately
    /// absent: this family's decode ignores a tiling config, so the flag would be inert.
    var lowRam: Bool
    /// Mage Flow Edit only: the reference images the edit conditions on
    /// (`--image-paths`). Order is meaningful — list the primary subject first.
    var editImagePaths: [String]
    /// Mage Flow Edit only: longest output edge (`--max-size`); the shorter edge
    /// follows the reference's aspect. nil leaves mflux's own default in place.
    var maxSize: Int?
    /// Rescale guided velocity per token (`--renormalization`), the family's own
    /// remedy for the over-saturation its CFG variants show at high guidance. Inert
    /// on Turbo, which runs guidance-free.
    var renormalization: Bool
    /// Optional init image for img2img. Empty string = pure text-to-image.
    var imagePath: String
    /// How strongly the init image influences the output (0.05–0.95). Only used when `imagePath` is set.
    var imageStrength: Double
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

    /// Whether this job uses the guidance-free distilled Turbo weights.
    var isTurbo: Bool {
        modelVariant.isMageFlowTurbo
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
        modelVariant: FluxModelVariant = .mageFlowTurbo,
        prompt: String = "",
        negativePrompt: String = "",
        width: Int = 1024,
        height: Int = 1024,
        seed: Int = -1,
        seeds: [Int] = [],
        steps: Int = 4,
        guidance: Double = 1.0,
        quantize: Int = 8,
        lowRam: Bool = false,
        editImagePaths: [String] = [],
        maxSize: Int? = nil,
        renormalization: Bool = false,
        imagePath: String = "",
        imageStrength: Double = 0.75,
        board: String = "Default",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.modelVariant = modelVariant.isMageFlow ? modelVariant : .mageFlowTurbo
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
        self.editImagePaths = editImagePaths
        self.maxSize = maxSize
        self.renormalization = renormalization
        self.imagePath = imagePath
        self.imageStrength = imageStrength
        self.board = board
        status = .pending
        log = ""
        currentStep = 0
        totalSteps = steps
        self.createdAt = createdAt
    }
}

extension MageFlowJob: Codable {
    enum CodingKeys: String, CodingKey {
        case id, modelVariant, prompt, negativePrompt
        case width, height, seed, seeds, steps, guidance, quantize, lowRam, editImagePaths, maxSize, renormalization, imagePath, imageStrength, board
        case status, log, outputPath, resolvedSeed, thumbnailData
        case currentStep, totalSteps, createdAt, startedAt, completedAt
    }

    convenience init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(UUID.self, forKey: .id),
            modelVariant: (try? c.decode(FluxModelVariant.self, forKey: .modelVariant)) ?? .mageFlowTurbo,
            prompt: (try? c.decode(String.self, forKey: .prompt)) ?? "",
            negativePrompt: (try? c.decode(String.self, forKey: .negativePrompt)) ?? "",
            width: (try? c.decode(Int.self, forKey: .width)) ?? 1024,
            height: (try? c.decode(Int.self, forKey: .height)) ?? 1024,
            seed: (try? c.decode(Int.self, forKey: .seed)) ?? -1,
            seeds: (try? c.decode([Int].self, forKey: .seeds)) ?? [],
            steps: (try? c.decode(Int.self, forKey: .steps)) ?? 4,
            guidance: (try? c.decode(Double.self, forKey: .guidance)) ?? 1.0,
            quantize: (try? c.decode(Int.self, forKey: .quantize)) ?? 8,
            lowRam: (try? c.decode(Bool.self, forKey: .lowRam)) ?? false,
            editImagePaths: (try? c.decode([String].self, forKey: .editImagePaths)) ?? [],
            maxSize: try? c.decode(Int.self, forKey: .maxSize),
            renormalization: (try? c.decode(Bool.self, forKey: .renormalization)) ?? false,
            imagePath: (try? c.decode(String.self, forKey: .imagePath)) ?? "",
            imageStrength: (try? c.decode(Double.self, forKey: .imageStrength)) ?? 0.75,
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
        try c.encode(editImagePaths, forKey: .editImagePaths)
        try c.encodeIfPresent(maxSize, forKey: .maxSize)
        try c.encode(renormalization, forKey: .renormalization)
        try c.encode(imagePath, forKey: .imagePath)
        try c.encode(imageStrength, forKey: .imageStrength)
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
