import Foundation

/// Persistable snapshot of the FIBO form, remembered across app launches.
/// Decoded defensively (every field `decodeIfPresent ?? default`) so adding a
/// field never silently wipes a saved snapshot. Seed is intentionally not stored.
struct FiboFormState: Codable {
    var variant: FluxModelVariant = .fibo
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 50
    var guidance: Double = 5.0
    var quantize: Int = 8
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var board: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVariant = (try? c.decode(FluxModelVariant.self, forKey: .variant)) ?? .fibo
        variant = decodedVariant.isFibo ? decodedVariant : .fibo
        prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        negativePrompt = (try? c.decode(String.self, forKey: .negativePrompt)) ?? ""
        width = (try? c.decode(Int.self, forKey: .width)) ?? 1024
        height = (try? c.decode(Int.self, forKey: .height)) ?? 1024
        steps = (try? c.decode(Int.self, forKey: .steps)) ?? 50
        guidance = (try? c.decode(Double.self, forKey: .guidance)) ?? 5.0
        quantize = (try? c.decode(Int.self, forKey: .quantize)) ?? 8
        imagePath = (try? c.decode(String.self, forKey: .imagePath)) ?? ""
        imageStrength = (try? c.decode(Double.self, forKey: .imageStrength)) ?? 0.75
        board = (try? c.decode(String.self, forKey: .board)) ?? ""
    }
}

/// Observable form state for the FIBO params panel. Shared by both variants
/// (base + Lite); ``variant`` mirrors the top model picker and drives which
/// controls (guidance / negative prompt) are shown.
@Observable
@MainActor
final class FiboParamsPanelState {
    var variant: FluxModelVariant = .fibo
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 50
    var guidance: Double = 5.0
    var seed: Int = -1
    var batchSeeds: [Int] = []
    var quantize: Int = 8
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var board: String = ""

    /// True for the distilled, guidance-free FIBO Lite variant.
    var isLite: Bool {
        variant.isFiboLite
    }

    var canGenerate: Bool {
        !prompt.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Aligns the form to a newly-picked variant, swapping step/guidance defaults
    /// only when the field still holds the previous variant's default.
    func adoptVariant(_ newVariant: FluxModelVariant, settings: AppSettings) {
        guard newVariant.isFibo, newVariant != variant else { return }
        let old = variant
        variant = newVariant
        if steps == old.defaultSteps { steps = settings.resolvedDefaults(for: newVariant).steps }
        if guidance == old.defaultGuidance { guidance = settings.resolvedDefaults(for: newVariant).guidance }
    }

    func applyDefaults(settings: AppSettings) {
        // Restore the last-used form across launches when present; otherwise fall
        // back to the model defaults from Settings → Models.
        if let s = settings.lastFibo {
            variant = s.variant.isFibo ? s.variant : .fibo
            prompt = s.prompt
            negativePrompt = s.negativePrompt
            width = s.width
            height = s.height
            steps = s.steps
            guidance = s.guidance
            quantize = s.quantize
            imagePath = s.imagePath
            imageStrength = s.imageStrength
            board = s.board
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
    }

    /// Captures the current form for cross-launch persistence (seed excluded).
    func snapshot() -> FiboFormState {
        var s = FiboFormState()
        s.variant = variant
        s.prompt = prompt
        s.negativePrompt = negativePrompt
        s.width = width
        s.height = height
        s.steps = steps
        s.guidance = guidance
        s.quantize = quantize
        s.imagePath = imagePath
        s.imageStrength = imageStrength
        s.board = board
        return s
    }

    /// Adopts a generated candidate's resolved prompt when it becomes the img2img
    /// reference and the prompt box still holds wildcards.
    func adoptResolvedPromptForImg2Img(at path: String) {
        guard WildcardExpander.containsWildcards(prompt),
              let meta = MetadataSidecar.readFibo(for: path) else { return }
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
    }

    /// Replays a completed generation's settings back into the form.
    func apply(metadata meta: FiboMetadata, newSeed: Bool) {
        variant = meta.resolvedVariant
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        quantize = meta.quantize
        imagePath = meta.imagePath ?? ""
        imageStrength = meta.imageStrength ?? 0.75
        board = meta.board ?? ""
        batchSeeds = []
        seed = newSeed ? -1 : meta.seed
    }

    /// Builds a job. `resolvedPrompt` supplies fully-resolved prompt text for
    /// wildcard batches; when nil, any wildcards collapse to a single sample.
    func makeJob(count: Int = 1, resolvedPrompt: (positive: String, negative: String)? = nil) -> FiboJob {
        let finalPrompt = resolvedPrompt?.positive
            ?? WildcardExpander.expandVariants(prompt, count: 1).first ?? prompt
        let finalNegative = resolvedPrompt?.negative
            ?? WildcardExpander.expandVariants(negativePrompt, count: 1).first ?? negativePrompt
        let job = FiboJob(
            modelVariant: variant,
            prompt: finalPrompt,
            negativePrompt: finalNegative,
            width: width,
            height: height,
            seed: seed,
            steps: steps,
            guidance: guidance,
            quantize: quantize,
            imagePath: imagePath,
            imageStrength: imageStrength,
            board: board
        )
        if count > 1 {
            job.seeds = (0 ..< count).map { _ in Int(UInt32.random(in: 0 ..< UInt32.max)) }
        } else if !batchSeeds.isEmpty {
            job.seeds = batchSeeds
        }
        return job
    }

    func isReadyToGenerate(settings _: AppSettings) -> Bool {
        canGenerate
    }
}
