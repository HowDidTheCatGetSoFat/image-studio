import Foundation

// MARK: - Ideogram 4 metadata

nonisolated struct Ideogram4Metadata: Codable {
    @MainActor static func from(job: Ideogram4Job) -> Self {
        Self(
            caption: job.caption,
            usePlainPrompt: job.usePlainPrompt,
            plainPrompt: job.plainPrompt,
            preset: job.preset,
            seed: job.resolvedSeed ?? job.seed,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            lowRam: job.lowRam,
            loras: job.loras.isEmpty ? nil : job.loras,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    var caption: IdeogramCaption
    var usePlainPrompt: Bool
    var plainPrompt: String
    var preset: Ideogram4Preset
    var seed: Int
    var width: Int
    var height: Int
    var quantize: Int
    var lowRam: Bool
    // Optional so existing sidecars (written before LoRA support) still decode.
    var loras: [LoraEntry]?
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?
}

// MARK: - FLUX metadata

nonisolated struct GenerationMetadata: Codable {
    @MainActor static func from(job: FluxJob) -> Self {
        Self(
            prompt: job.prompt,
            negativePrompt: job.negativePrompt,
            model: job.model,
            customModelRepo: job.customModelRepo,
            customBaseModel: job.customBaseModel,
            seed: job.resolvedSeed ?? job.seed,
            steps: job.steps,
            guidance: job.guidance,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            lowRam: job.lowRam,
            matchSourceDimensions: job.matchSourceDimensions ? true : nil,
            vaeTileSize: job.vaeTileSize,
            imagePath: job.imagePath,
            imageStrength: job.imageStrength,
            editImagePaths: job.isEditMode && !job.editImagePaths.isEmpty ? job.editImagePaths : nil,
            loras: job.loras,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    var prompt: String
    var negativePrompt: String
    var model: FluxModelVariant
    var customModelRepo: String
    var customBaseModel: FluxModelVariant
    var seed: Int
    var steps: Int
    var guidance: Double
    var width: Int
    var height: Int
    var quantize: Int
    var lowRam: Bool
    /// Edit mode rendered at the reference's own size rather than the canvas.
    /// Optional and omitted when off, so every sidecar written before this — and
    /// every other family's — still decodes.
    var matchSourceDimensions: Bool?
    /// Tiled VAE decode size in force; nil decoded the whole frame.
    var vaeTileSize: Int?
    var imagePath: String
    var imageStrength: Double
    /// Edit mode's reference images, in order. Optional so older sidecars decode,
    /// and absent for plain text-to-image.
    var editImagePaths: [String]?
    var loras: [LoraEntry]
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?
}

// MARK: - Krea 2 metadata

nonisolated struct Krea2Metadata: Codable {
    @MainActor static func from(job: Krea2Job) -> Self {
        Self(
            prompt: job.prompt,
            negativePrompt: job.negativePrompt.isEmpty ? nil : job.negativePrompt,
            seed: job.resolvedSeed ?? job.seed,
            steps: job.steps,
            guidance: job.guidance,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            loras: job.loras.isEmpty ? nil : job.loras,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            controls: job.hasControls ? job.controls.filter { $0.isValid } : nil,
            controlnetStrength: job.hasControls ? job.controlnetStrength : nil,
            depthIsPrecomputed: job.hasControls ? job.depthIsPrecomputed : nil,
            scheduler: job.scheduler == "er_sde" ? nil : job.scheduler,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    var prompt: String
    var negativePrompt: String?
    var seed: Int
    var steps: Int
    var guidance: Double
    var width: Int
    var height: Int
    var quantize: Int
    var loras: [LoraEntry]?
    var imagePath: String?
    var imageStrength: Double?
    var controls: [ControlEntry]?
    var controlnetStrength: Double?
    /// The depth hint was a ready-made map (`--depth-image-path`) rather than a
    /// photo mflux estimated depth from. Optional so older sidecars decode.
    var depthIsPrecomputed: Bool?
    /// Sampler when it was not the er_sde default. Optional so older sidecars decode.
    var scheduler: String?
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?
}

// MARK: - Z-Image metadata

nonisolated struct ZImageMetadata: Codable {
    @MainActor static func from(job: ZImageJob) -> Self {
        Self(
            modelVariant: job.modelVariant,
            prompt: job.prompt,
            negativePrompt: job.negativePrompt.isEmpty ? nil : job.negativePrompt,
            seed: job.resolvedSeed ?? job.seed,
            steps: job.steps,
            guidance: job.guidance,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            lowRam: job.lowRam,
            vaeTileSize: job.vaeTileSize,
            sigmaSchedule: job.sigmaSchedule,
            loras: job.loras.isEmpty ? nil : job.loras,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            controls: job.hasControls ? job.controls.filter { $0.isValid } : nil,
            controlnetStrength: job.hasControls ? job.controlnetStrength : nil,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    /// Which Z-Image variant produced the image (Turbo or base). Optional so
    /// sidecars written before the field decode; defaults to Turbo on read.
    var modelVariant: FluxModelVariant?
    var prompt: String
    var negativePrompt: String?
    var seed: Int
    var steps: Int
    var guidance: Double
    var width: Int
    var height: Int
    var quantize: Int
    /// The memory settings in force for the run. Optional so sidecars written before
    /// they existed still decode. `lowRam` does not move the pixels; `vaeTileSize`
    /// does, since tiles are cross-faded on decode. Neither is replayed on remix —
    /// they describe the machine and are re-read from Settings for the new run — so a
    /// remix under a different tile setting is not pixel-identical.
    var lowRam: Bool?
    var vaeTileSize: Int?
    /// Sigma schedule when one was picked. Optional so older sidecars decode.
    var sigmaSchedule: String?
    var loras: [LoraEntry]?
    var imagePath: String?
    var imageStrength: Double?
    var controls: [ControlEntry]?
    var controlnetStrength: Double?
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?

    /// Resolved variant, defaulting to Turbo for pre-field sidecars.
    var resolvedVariant: FluxModelVariant {
        modelVariant ?? .zimageTurbo
    }
}

// MARK: - Mage Flow metadata

nonisolated struct MageFlowMetadata: Codable {
    @MainActor static func from(job: MageFlowJob) -> Self {
        Self(
            modelVariant: job.modelVariant,
            prompt: job.prompt,
            negativePrompt: job.negativePrompt.isEmpty ? nil : job.negativePrompt,
            seed: job.resolvedSeed ?? job.seed,
            steps: job.steps,
            guidance: job.guidance,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            lowRam: job.lowRam,
            editImagePaths: job.editImagePaths.isEmpty ? nil : job.editImagePaths,
            maxSize: job.maxSize,
            renormalization: job.renormalization ? true : nil,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    /// Which Mage Flow variant produced the image. Optional so sidecars written
    /// before the field decode; defaults to Turbo on read.
    var modelVariant: FluxModelVariant?
    var prompt: String
    var negativePrompt: String?
    var seed: Int
    var steps: Int
    var guidance: Double
    var width: Int
    var height: Int
    var quantize: Int
    /// Low RAM in force for the run; optional so older sidecars decode.
    var lowRam: Bool?
    /// Mage Flow Edit: the reference images the edit conditioned on, in order,
    /// and the longest-edge cap. Optional so older sidecars decode.
    var editImagePaths: [String]?
    var maxSize: Int?
    /// Velocity renormalization was on. Optional and omitted when off.
    var renormalization: Bool?
    var imagePath: String?
    var imageStrength: Double?
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?

    /// Resolved variant, defaulting to Turbo for pre-field sidecars.
    var resolvedVariant: FluxModelVariant {
        modelVariant ?? .mageFlowTurbo
    }
}

// MARK: - Qwen metadata

nonisolated struct QwenMetadata: Codable {
    @MainActor static func from(job: QwenJob) -> Self {
        Self(
            modelVariant: job.modelVariant,
            prompt: job.prompt,
            negativePrompt: job.negativePrompt.isEmpty ? nil : job.negativePrompt,
            seed: job.resolvedSeed ?? job.seed,
            steps: job.steps,
            guidance: job.guidance,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            lowRam: job.lowRam,
            vaeTileSize: job.vaeTileSize,
            loras: job.loras.isEmpty ? nil : job.loras,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            editImagePaths: job.editImagePaths.isEmpty ? nil : job.editImagePaths,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    /// Which Qwen checkpoint produced the image. Optional so pre-field sidecars
    /// decode; defaults to Qwen-Image (txt2img) on read.
    var modelVariant: FluxModelVariant?
    var prompt: String
    var negativePrompt: String?
    var seed: Int
    var steps: Int
    var guidance: Double
    var width: Int
    var height: Int
    var quantize: Int
    /// The memory settings in force for the run. Optional so sidecars written before
    /// they existed still decode. `lowRam` does not move the pixels; `vaeTileSize`
    /// does, since tiles are cross-faded on decode. Neither is replayed on remix —
    /// they describe the machine and are re-read from Settings for the new run — so a
    /// remix under a different tile setting is not pixel-identical.
    var lowRam: Bool?
    var vaeTileSize: Int?
    var loras: [LoraEntry]?
    var imagePath: String?
    var imageStrength: Double?
    var editImagePaths: [String]?
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?

    /// Resolved variant, defaulting to Qwen-Image for pre-field sidecars.
    var resolvedVariant: FluxModelVariant {
        modelVariant ?? .qwenImage
    }
}

// MARK: - FIBO metadata

nonisolated struct FiboMetadata: Codable {
    @MainActor static func from(job: FiboJob) -> Self {
        Self(
            modelVariant: job.modelVariant,
            prompt: job.prompt,
            // FIBO Lite runs guidance-free — the runner drops its negative prompt, so
            // don't record one the CLI never received.
            negativePrompt: (job.isLite || job.negativePrompt.isEmpty) ? nil : job.negativePrompt,
            seed: job.resolvedSeed ?? job.seed,
            steps: job.steps,
            guidance: job.guidance,
            width: job.width,
            height: job.height,
            quantize: job.quantize,
            lowRam: job.lowRam,
            vaeTileSize: job.vaeTileSize,
            imagePath: job.imagePath.isEmpty ? nil : job.imagePath,
            imageStrength: job.imagePath.isEmpty ? nil : job.imageStrength,
            maskPath: (job.modelVariant.isFiboEdit && !job.maskPath.isEmpty) ? job.maskPath : nil,
            emitMatte: job.modelVariant.isFiboEditRMBG ? job.emitMatte : nil,
            editScale: job.modelVariant.isFiboEdit ? job.editScale : nil,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log
        )
    }

    /// Which FIBO variant produced the image. Optional so pre-field sidecars
    /// decode; defaults to base FIBO on read.
    var modelVariant: FluxModelVariant?
    var prompt: String
    var negativePrompt: String?
    var seed: Int
    var steps: Int
    var guidance: Double
    var width: Int
    var height: Int
    var quantize: Int
    /// Memory settings in force. Optional so older sidecars decode. Note mflux
    /// tiles the decode by default whenever Low RAM is on, so a nil tile size does
    /// not mean the frame was decoded whole. Remix re-reads both from Settings.
    var lowRam: Bool?
    var vaeTileSize: Int?
    var imagePath: String?
    var imageStrength: Double?
    /// FIBO Edit: the localized-edit mask, if one was used.
    var maskPath: String?
    /// FIBO Edit (RMBG): whether the raw grayscale matte was written too.
    var emitMatte: Bool?
    /// FIBO Edit: the fraction of the source size the image was generated at.
    /// nil means the source's own size. Optional so older sidecars decode.
    var editScale: Double?
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?

    /// Resolved variant, defaulting to base FIBO for pre-field sidecars.
    var resolvedVariant: FluxModelVariant {
        modelVariant ?? .fibo
    }
}

// MARK: - SeedVR2 metadata

/// The pre-upscale generation metadata resolved from a source image's sidecar.
/// Exactly one family is non-nil (or all nil when the source carried no sidecar).
nonisolated struct SeedVR2Source {
    var flux: GenerationMetadata?
    var ideogram4: Ideogram4Metadata?
    var krea2: Krea2Metadata?
    var zimage: ZImageMetadata?
    var mageFlow: MageFlowMetadata?
    var qwen: QwenMetadata?
    var fibo: FiboMetadata?
}

/// Source-forward display fields for a SeedVR2 upscale, derived from the source
/// generation metadata folded into its sidecar. Failable: nil when the source
/// carried no sidecar, so callers fall back to showing the upscale parameters.
nonisolated struct SeedVR2DisplayFields {
    var prompt: String
    var negativePrompt: String
    var sourceModel: String
    var steps: Int
    var guidance: Double
    var loras: [LoraEntry]
    var seed: Int
    var width: Int
    var height: Int

    init?(source: SeedVR2Source) {
        if let s = source.flux {
            prompt = s.prompt
            negativePrompt = s.negativePrompt
            sourceModel = s.model == .custom ? "Custom" : s.model.displayName
            steps = s.steps
            guidance = s.guidance
            loras = s.loras
            seed = s.seed
            width = s.width
            height = s.height
        } else if let s = source.ideogram4 {
            prompt = s.usePlainPrompt ? s.plainPrompt : s.caption.highLevelDescription
            negativePrompt = ""
            sourceModel = "Ideogram 4"
            steps = s.preset.stepCount
            guidance = 1.0
            loras = s.loras ?? []
            seed = s.seed
            width = s.width
            height = s.height
        } else if let s = source.krea2 {
            prompt = s.prompt
            negativePrompt = s.negativePrompt ?? ""
            sourceModel = "Krea 2 Turbo"
            steps = s.steps
            guidance = s.guidance
            loras = s.loras ?? []
            seed = s.seed
            width = s.width
            height = s.height
        } else if let s = source.zimage {
            prompt = s.prompt
            negativePrompt = s.negativePrompt ?? ""
            sourceModel = s.resolvedVariant.displayName
            steps = s.steps
            guidance = s.guidance
            loras = s.loras ?? []
            seed = s.seed
            width = s.width
            height = s.height
        } else if let s = source.mageFlow {
            prompt = s.prompt
            negativePrompt = s.negativePrompt ?? ""
            sourceModel = s.resolvedVariant.displayName
            steps = s.steps
            guidance = s.guidance
            loras = []
            seed = s.seed
            width = s.width
            height = s.height
        } else if let s = source.qwen {
            prompt = s.prompt
            negativePrompt = s.negativePrompt ?? ""
            sourceModel = s.resolvedVariant.displayName
            steps = s.steps
            guidance = s.guidance
            loras = s.loras ?? []
            seed = s.seed
            width = s.width
            height = s.height
        } else if let s = source.fibo {
            prompt = s.prompt
            negativePrompt = s.negativePrompt ?? ""
            sourceModel = s.resolvedVariant.displayName
            steps = s.steps
            guidance = s.guidance
            loras = []
            seed = s.seed
            width = s.width
            height = s.height
        } else {
            return nil
        }
    }
}

nonisolated struct SeedVR2Metadata: Codable {
    @MainActor static func from(job: SeedVR2Job) -> Self {
        let source = resolveSource(for: job.sourcePath)
        return Self(
            sourcePath: job.sourcePath,
            model: job.is7B ? "seedvr2-7b" : "seedvr2-3b",
            scale: job.scale,
            softness: job.softness,
            quantize: job.quantize,
            lowRam: job.lowRam,
            vaeTileSize: job.vaeTileSize,
            seed: job.resolvedSeed ?? job.seed,
            width: job.width,
            height: job.height,
            board: job.board.isEmpty ? nil : job.board,
            generatedAt: job.completedAt ?? Date(),
            startedAt: job.startedAt,
            log: job.log.isEmpty ? nil : job.log,
            sourceFlux: source.flux,
            sourceIdeogram4: source.ideogram4,
            sourceKrea2: source.krea2,
            sourceZImage: source.zimage,
            sourceMageFlow: source.mageFlow,
            sourceQwen: source.qwen,
            sourceFibo: source.fibo
        )
    }

    /// Reads the source image's sidecar so the upscale can stand on its own once the
    /// original is deleted. At most one family is non-nil (the reads are mutually
    /// exclusive — a sidecar decodes as exactly one family). If the source is itself
    /// an upscale, its already-inherited source is carried forward so chained
    /// upscales don't lose the original recipe (no recursion — one hop, flattened).
    nonisolated static func resolveSource(for sourcePath: String) -> SeedVR2Source {
        // Z-Image and Krea 2 sidecars share an identical required-field shape, so a
        // blind decode is ambiguous (a Z-Image sidecar decodes cleanly as Krea 2).
        // Disambiguate by the source filename prefix first — mirroring
        // GalleryStore's classifier — before the generic decode chain below.
        let name = (sourcePath as NSString).lastPathComponent.lowercased()
        // Qwen and Mage Flow sidecars share the FLUX / Z-Image shape too, so they
        // must be prefix-probed before the blind decode chain, else an upscale of
        // one mis-decodes as flux/krea2 and files under the wrong family.
        if name.hasPrefix("qwen"), let qwen = MetadataSidecar.readQwen(for: sourcePath) {
            return SeedVR2Source(qwen: qwen)
        }
        if name.hasPrefix("fibo"), let fibo = MetadataSidecar.readFibo(for: sourcePath) {
            return SeedVR2Source(fibo: fibo)
        }
        if name.hasPrefix("mageflow"), let mageFlow = MetadataSidecar.readMageFlow(for: sourcePath) {
            return SeedVR2Source(mageFlow: mageFlow)
        }
        if name.hasPrefix("zimage"), let zimage = MetadataSidecar.readZImage(for: sourcePath) {
            return SeedVR2Source(zimage: zimage)
        }
        if name.hasPrefix("krea2"), let krea2 = MetadataSidecar.readKrea2(for: sourcePath) {
            return SeedVR2Source(krea2: krea2)
        }
        if let flux = MetadataSidecar.read(for: sourcePath) {
            return SeedVR2Source(flux: flux)
        }
        if let ideogram4 = MetadataSidecar.readIdeogram4(for: sourcePath) {
            return SeedVR2Source(ideogram4: ideogram4)
        }
        if let krea2 = MetadataSidecar.readKrea2(for: sourcePath) {
            return SeedVR2Source(krea2: krea2)
        }
        if let zimage = MetadataSidecar.readZImage(for: sourcePath) {
            return SeedVR2Source(zimage: zimage)
        }
        if let priorUpscale = MetadataSidecar.readSeedVR2(for: sourcePath) {
            return SeedVR2Source(
                flux: priorUpscale.sourceFlux,
                ideogram4: priorUpscale.sourceIdeogram4,
                krea2: priorUpscale.sourceKrea2,
                zimage: priorUpscale.sourceZImage,
                mageFlow: priorUpscale.sourceMageFlow,
                qwen: priorUpscale.sourceQwen,
                fibo: priorUpscale.sourceFibo
            )
        }
        return SeedVR2Source()
    }

    var sourcePath: String
    var model: String
    var scale: Int
    var softness: Double
    var quantize: Int
    /// Memory settings in force; optional so older sidecars decode.
    var lowRam: Bool?
    var vaeTileSize: Int?
    var seed: Int
    var width: Int
    var height: Int
    var board: String?
    var generatedAt: Date
    var startedAt: Date?
    var log: String?

    // Source (pre-upscale) generation metadata, captured at write time. Exactly one
    // is non-nil (or all nil for a source that carried no sidecar). Lets the upscale
    // display the original prompt/loras and replay via Apply-Settings/Remix.
    var sourceFlux: GenerationMetadata?
    var sourceIdeogram4: Ideogram4Metadata?
    var sourceKrea2: Krea2Metadata?
    var sourceZImage: ZImageMetadata?
    var sourceMageFlow: MageFlowMetadata?
    var sourceQwen: QwenMetadata?
    var sourceFibo: FiboMetadata?
}

enum MetadataSidecar {
    static func write(_ metadata: GenerationMetadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeIdeogram4(_ metadata: Ideogram4Metadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeKrea2(_ metadata: Krea2Metadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeZImage(_ metadata: ZImageMetadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeMageFlow(_ metadata: MageFlowMetadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeQwen(_ metadata: QwenMetadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeFibo(_ metadata: FiboMetadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func writeSeedVR2(_ metadata: SeedVR2Metadata, for imagePath: String) {
        let url = sidecarURL(for: imagePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(metadata) else { return }
        try? data.write(to: url, options: .atomic)
    }

    nonisolated static func read(for imagePath: String) -> GenerationMetadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GenerationMetadata.self, from: data)
    }

    nonisolated static func readIdeogram4(for imagePath: String) -> Ideogram4Metadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Ideogram4Metadata.self, from: data)
    }

    nonisolated static func readKrea2(for imagePath: String) -> Krea2Metadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Krea2Metadata.self, from: data)
    }

    nonisolated static func readZImage(for imagePath: String) -> ZImageMetadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ZImageMetadata.self, from: data)
    }

    nonisolated static func readMageFlow(for imagePath: String) -> MageFlowMetadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MageFlowMetadata.self, from: data)
    }

    nonisolated static func readQwen(for imagePath: String) -> QwenMetadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(QwenMetadata.self, from: data)
    }

    nonisolated static func readFibo(for imagePath: String) -> FiboMetadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(FiboMetadata.self, from: data)
    }

    nonisolated static func readSeedVR2(for imagePath: String) -> SeedVR2Metadata? {
        let url = sidecarURL(for: imagePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SeedVR2Metadata.self, from: data)
    }

    nonisolated static func sidecarURL(for imagePath: String) -> URL {
        URL(fileURLWithPath: imagePath).deletingPathExtension().appendingPathExtension("json")
    }
}
