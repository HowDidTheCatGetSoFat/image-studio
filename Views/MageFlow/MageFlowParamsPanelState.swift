import Foundation

/// Persistable snapshot of the Mage Flow form, remembered across app launches.
/// Decoded defensively (every field `decodeIfPresent ?? default`) so adding a
/// field never silently wipes a saved snapshot. Seed is intentionally not stored.
struct MageFlowFormState: Codable {
    var variant: FluxModelVariant = .mageFlowTurbo
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 4
    var guidance: Double = 1.0
    var quantize: Int = 8
    var board: String = ""
    var editImagePaths: [String] = []
    var maxSize: Int?
    var renormalization: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVariant = (try? c.decode(FluxModelVariant.self, forKey: .variant)) ?? .mageFlowTurbo
        variant = decodedVariant.isMageFlow ? decodedVariant : .mageFlowTurbo
        prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        negativePrompt = (try? c.decode(String.self, forKey: .negativePrompt)) ?? ""
        width = (try? c.decode(Int.self, forKey: .width)) ?? 1024
        height = (try? c.decode(Int.self, forKey: .height)) ?? 1024
        steps = (try? c.decode(Int.self, forKey: .steps)) ?? 4
        guidance = (try? c.decode(Double.self, forKey: .guidance)) ?? 1.0
        quantize = (try? c.decode(Int.self, forKey: .quantize)) ?? 8
        board = (try? c.decode(String.self, forKey: .board)) ?? ""
        // The edit half of the family. Left out when the edit variants were added, so a
        // saved reference list, size cap and renormalization toggle were encoded on
        // quit and thrown away on the next launch.
        editImagePaths = (try? c.decode([String].self, forKey: .editImagePaths)) ?? []
        maxSize = try? c.decode(Int.self, forKey: .maxSize)
        renormalization = (try? c.decode(Bool.self, forKey: .renormalization)) ?? false
    }
}

/// Observable form state for the Mage Flow params panel. Shared by all variants
/// (Turbo + RL + base); ``variant`` mirrors the top model picker and drives which
/// controls (guidance / negative prompt) are shown.
@Observable
@MainActor
final class MageFlowParamsPanelState {
    var variant: FluxModelVariant = .mageFlowTurbo
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 4
    var guidance: Double = 1.0
    var seed: Int = -1
    var batchSeeds: [Int] = []
    var quantize: Int = 8
    var board: String = ""
    var editImagePaths: [String] = []
    var maxSize: Int?
    var renormalization: Bool = false
    /// Mirrors Settings -> Models for the picked variant, refreshed at submit time by
    /// ``applyMemoryDefaults(settings:)`` — `applyDefaults` runs once at launch and
    /// `adoptVariant` early-returns when the variant is unchanged, so without that a
    /// Settings edit would not reach the running session.
    var lowRam: Bool = false

    /// True for the distilled Turbo variant (guidance 1.0, no CFG, no negative prompt).
    /// True for the multi-reference edit checkpoints, which take --image-paths and
    /// size the output from the references rather than from a canvas.
    var isEditVariant: Bool {
        variant.isMageFlowEdit
    }

    var isTurbo: Bool {
        variant.isMageFlowTurbo
    }

    var canGenerate: Bool {
        guard !prompt.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        // The edit CLI requires --image-paths; without one it would fail at argparse.
        return isEditVariant ? !editImagePaths.isEmpty : true
    }

    /// Aligns the form to a newly-picked variant, swapping step/guidance defaults
    /// only when the field still holds the previous variant's default.
    func adoptVariant(_ newVariant: FluxModelVariant, settings: AppSettings) {
        guard newVariant.isMageFlow, newVariant != variant else { return }
        let old = variant
        variant = newVariant
        if steps == old.defaultSteps { steps = settings.resolvedDefaults(for: newVariant).steps }
        if guidance == old.defaultGuidance { guidance = settings.resolvedDefaults(for: newVariant).guidance }
    }

    func applyDefaults(settings: AppSettings) {
        // Restore the last-used form across launches when present; otherwise fall
        // back to the model defaults from Settings → Models.
        if let s = settings.lastMageFlow {
            variant = s.variant.isMageFlow ? s.variant : .mageFlowTurbo
            prompt = s.prompt
            negativePrompt = s.negativePrompt
            width = s.width
            height = s.height
            steps = s.steps
            guidance = s.guidance
            quantize = s.quantize
            board = s.board
            editImagePaths = s.editImagePaths
            maxSize = s.maxSize
            renormalization = s.renormalization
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
    /// Re-reads the memory settings for the picked variant, just before a job is built.
    func applyMemoryDefaults(settings: AppSettings) {
        lowRam = settings.resolvedDefaults(for: variant).lowRam
    }

    func snapshot() -> MageFlowFormState {
        var s = MageFlowFormState()
        s.variant = variant
        s.prompt = prompt
        s.negativePrompt = negativePrompt
        s.width = width
        s.height = height
        s.steps = steps
        s.guidance = guidance
        s.quantize = quantize
        s.board = board
        s.editImagePaths = editImagePaths
        s.maxSize = maxSize
        s.renormalization = renormalization
        return s
    }

    /// Replays a completed generation's settings back into the form.
    /// `newSeed == true` (Remix) resets the seed to random; otherwise the original
    /// seed is restored.
    func apply(metadata meta: MageFlowMetadata, newSeed: Bool) {
        variant = meta.resolvedVariant
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        quantize = meta.quantize
        board = meta.board ?? ""
        editImagePaths = meta.editImagePaths ?? []
        maxSize = meta.maxSize
        renormalization = meta.renormalization ?? false
        batchSeeds = []
        seed = newSeed ? -1 : meta.seed
    }

    /// Builds a job. `resolvedPrompt` supplies fully-resolved prompt text for
    /// wildcard batches; when nil, any wildcards collapse to a single sample.
    func makeJob(count: Int = 1, resolvedPrompt: (positive: String, negative: String)? = nil) -> MageFlowJob {
        let finalPrompt = resolvedPrompt?.positive
            ?? WildcardExpander.expandVariants(prompt, count: 1).first ?? prompt
        let finalNegative = resolvedPrompt?.negative
            ?? WildcardExpander.expandVariants(negativePrompt, count: 1).first ?? negativePrompt
        let job = MageFlowJob(
            modelVariant: variant,
            prompt: finalPrompt,
            negativePrompt: finalNegative,
            width: width,
            height: height,
            seed: seed,
            steps: steps,
            guidance: guidance,
            quantize: quantize,
            lowRam: lowRam,
            editImagePaths: isEditVariant ? editImagePaths : [],
            maxSize: isEditVariant ? maxSize : nil,
            renormalization: renormalization,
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
