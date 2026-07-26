import Foundation

/// Persistable snapshot of the Qwen form, remembered across app launches.
/// Decoded defensively (every field `decodeIfPresent ?? default`) so adding a
/// field never silently wipes a saved snapshot. Seed is intentionally not stored.
struct QwenFormState: Codable {
    var variant: FluxModelVariant = .qwenImage
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 20
    var guidance: Double = 3.5
    var quantize: Int = 8
    var loras: [LoraEntry] = []
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var editImagePaths: [String] = []
    var board: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVariant = (try? c.decode(FluxModelVariant.self, forKey: .variant)) ?? .qwenImage
        variant = decodedVariant.isQwen ? decodedVariant : .qwenImage
        prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        negativePrompt = (try? c.decode(String.self, forKey: .negativePrompt)) ?? ""
        width = (try? c.decode(Int.self, forKey: .width)) ?? 1024
        height = (try? c.decode(Int.self, forKey: .height)) ?? 1024
        steps = (try? c.decode(Int.self, forKey: .steps)) ?? 20
        guidance = (try? c.decode(Double.self, forKey: .guidance)) ?? 3.5
        quantize = (try? c.decode(Int.self, forKey: .quantize)) ?? 8
        loras = (try? c.decode([LoraEntry].self, forKey: .loras)) ?? []
        imagePath = (try? c.decode(String.self, forKey: .imagePath)) ?? ""
        imageStrength = (try? c.decode(Double.self, forKey: .imageStrength)) ?? 0.75
        editImagePaths = (try? c.decode([String].self, forKey: .editImagePaths)) ?? []
        board = (try? c.decode(String.self, forKey: .board)) ?? ""
    }
}

/// Observable form state for the Qwen params panel. Shared by both variants
/// (Qwen-Image + Qwen-Image Edit); ``variant`` mirrors the top model picker and
/// drives which image section (single img2img vs multi-image edit) is shown.
@Observable
@MainActor
final class QwenParamsPanelState {
    var variant: FluxModelVariant = .qwenImage
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 20
    var guidance: Double = 3.5
    var seed: Int = -1
    var batchSeeds: [Int] = []
    var quantize: Int = 8
    var loras: [LoraEntry] = []
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var editImagePaths: [String] = []
    var board: String = ""
    /// Mirrors Settings -> Models for the picked variant, refreshed at submit time by
    /// ``applyMemoryDefaults(settings:)``. Deliberately absent from ``snapshot()``:
    /// these describe the machine, not the picture, so a remembered form must never
    /// shadow what Settings currently says.
    var lowRam: Bool = false
    var vaeTileSize: Int?

    /// True for the multi-image reference-edit checkpoint.
    var isEditVariant: Bool {
        variant.isQwenImageEdit
    }

    var canGenerate: Bool {
        !prompt.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Aligns the form to a newly-picked variant, swapping step/guidance defaults
    /// only when the field still holds the previous variant's default.
    func adoptVariant(_ newVariant: FluxModelVariant, settings: AppSettings) {
        guard newVariant.isQwen, newVariant != variant else { return }
        let old = variant
        variant = newVariant
        if steps == old.defaultSteps { steps = settings.resolvedDefaults(for: newVariant).steps }
        if guidance == old.defaultGuidance { guidance = settings.resolvedDefaults(for: newVariant).guidance }
        // Drop the other variant's image inputs so they can't leak into the new
        // variant's job/sidecar (edit uses editImagePaths; txt2img uses imagePath).
        if newVariant.isQwenImageEdit {
            imagePath = ""
        } else {
            editImagePaths = []
        }
    }

    func applyDefaults(settings: AppSettings, library: LoraLibraryStore) {
        // Restore the last-used form across launches when present; otherwise fall
        // back to the model defaults from Settings → Models.
        if let s = settings.lastQwen {
            variant = s.variant.isQwen ? s.variant : .qwenImage
            prompt = s.prompt
            negativePrompt = s.negativePrompt
            width = s.width
            height = s.height
            steps = s.steps
            guidance = s.guidance
            quantize = s.quantize
            imagePath = s.imagePath
            imageStrength = s.imageStrength
            editImagePaths = s.editImagePaths
            board = s.board
            loras = s.loras.isEmpty ? library.defaultLoras(for: .qwen) : s.loras
            seed = -1
            return
        }
        let d = settings.resolvedDefaults(for: variant)
        steps = d.steps
        guidance = d.guidance
        quantize = d.quantize
        width = d.width
        height = d.height
        board = settings.defaultBoard
        seed = -1
        loras = library.defaultLoras(for: .qwen)
    }

    /// Captures the current form for cross-launch persistence (seed excluded).
    /// Re-reads the memory settings for the picked variant. Called just before a job is
    /// built so a Settings edit lands on this run rather than only after a relaunch,
    /// which is the same contract Ideogram 4 uses.
    func applyMemoryDefaults(settings: AppSettings) {
        let d = settings.resolvedDefaults(for: variant)
        lowRam = d.lowRam
        vaeTileSize = d.vaeTileSize
    }

    func snapshot() -> QwenFormState {
        var s = QwenFormState()
        s.variant = variant
        s.prompt = prompt
        s.negativePrompt = negativePrompt
        s.width = width
        s.height = height
        s.steps = steps
        s.guidance = guidance
        s.quantize = quantize
        s.loras = loras
        s.imagePath = imagePath
        s.imageStrength = imageStrength
        s.editImagePaths = editImagePaths
        s.board = board
        return s
    }

    /// Adopts a generated candidate's resolved prompt when it becomes the img2img
    /// reference and the prompt box still holds wildcards.
    func adoptResolvedPromptForImg2Img(at path: String) {
        guard WildcardExpander.containsWildcards(prompt),
              let meta = MetadataSidecar.readQwen(for: path) else { return }
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
    }

    /// Replays a completed generation's settings back into the form.
    func apply(metadata meta: QwenMetadata, newSeed: Bool) {
        variant = meta.resolvedVariant
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        quantize = meta.quantize
        // Full replay: a source with no LoRAs clears the form's LoRAs (mirrors the
        // Flux params.apply path), instead of leaving a stale stack behind.
        loras = meta.loras ?? []
        imagePath = meta.imagePath ?? ""
        imageStrength = meta.imageStrength ?? 0.75
        editImagePaths = meta.editImagePaths ?? []
        board = meta.board ?? ""
        batchSeeds = []
        seed = newSeed ? -1 : meta.seed
    }

    /// Builds a job. `resolvedPrompt` supplies fully-resolved prompt text for
    /// wildcard batches; when nil, any wildcards collapse to a single sample.
    func makeJob(count: Int = 1, resolvedPrompt: (positive: String, negative: String)? = nil) -> QwenJob {
        let finalPrompt = resolvedPrompt?.positive
            ?? WildcardExpander.expandVariants(prompt, count: 1).first ?? prompt
        let finalNegative = resolvedPrompt?.negative
            ?? WildcardExpander.expandVariants(negativePrompt, count: 1).first ?? negativePrompt
        let job = QwenJob(
            modelVariant: variant,
            prompt: finalPrompt,
            negativePrompt: finalNegative,
            width: width,
            height: height,
            seed: seed,
            steps: steps,
            guidance: guidance,
            quantize: quantize,
            loras: loras,
            lowRam: lowRam,
            vaeTileSize: vaeTileSize,
            // Only carry the input the picked variant actually uses, so a stale
            // value from the other variant never reaches the job or its sidecar.
            imagePath: isEditVariant ? "" : imagePath,
            imageStrength: imageStrength,
            editImagePaths: isEditVariant ? editImagePaths : [],
            board: board
        )
        if count > 1 {
            job.seeds = (0 ..< count).map { _ in Int(UInt32.random(in: 0 ..< UInt32.max)) }
        } else if !batchSeeds.isEmpty {
            job.seeds = batchSeeds
        }
        return job
    }

    /// The edit variant needs at least one reference image; txt2img needs only a prompt.
    func isReadyToGenerate(settings _: AppSettings) -> Bool {
        guard canGenerate else { return false }
        if isEditVariant { return !editImagePaths.isEmpty }
        return true
    }
}
