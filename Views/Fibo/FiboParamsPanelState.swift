import Foundation

/// Persistable snapshot of the FIBO form, remembered across app launches.
/// Decoded defensively (every field `decodeIfPresent ?? default`) so adding a
/// field never silently wipes a saved snapshot. Seed is intentionally not stored.
struct FiboFormState: Codable {
    var variant: FluxModelVariant = .fibo
    var useStructured: Bool = true
    var structured: FiboPrompt = .init()
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 50
    var guidance: Double = 5.0
    var quantize: Int = 8
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var maskPath: String = ""
    var emitMatte: Bool = false
    var editScale: Double?
    var board: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVariant = (try? c.decode(FluxModelVariant.self, forKey: .variant)) ?? .fibo
        variant = decodedVariant.isFibo ? decodedVariant : .fibo
        useStructured = (try? c.decode(Bool.self, forKey: .useStructured)) ?? true
        structured = (try? c.decode(FiboPrompt.self, forKey: .structured)) ?? .init()
        prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        negativePrompt = (try? c.decode(String.self, forKey: .negativePrompt)) ?? ""
        width = (try? c.decode(Int.self, forKey: .width)) ?? 1024
        height = (try? c.decode(Int.self, forKey: .height)) ?? 1024
        steps = (try? c.decode(Int.self, forKey: .steps)) ?? 50
        guidance = (try? c.decode(Double.self, forKey: .guidance)) ?? 5.0
        quantize = (try? c.decode(Int.self, forKey: .quantize)) ?? 8
        imagePath = (try? c.decode(String.self, forKey: .imagePath)) ?? ""
        imageStrength = (try? c.decode(Double.self, forKey: .imageStrength)) ?? 0.75
        maskPath = (try? c.decode(String.self, forKey: .maskPath)) ?? ""
        emitMatte = (try? c.decode(Bool.self, forKey: .emitMatte)) ?? false
        editScale = try? c.decode(Double.self, forKey: .editScale)
        board = (try? c.decode(String.self, forKey: .board)) ?? ""
    }
}

/// Observable form state for the FIBO params panel. Two prompt modes: a
/// structured field-by-field editor (``structured``) that emits canonical JSON —
/// the warm-driver path — and a raw text field (``prompt``) for a pasted JSON
/// object or a plain description (plain text runs CLI-only via the VLM).
@Observable
@MainActor
final class FiboParamsPanelState {
    var variant: FluxModelVariant = .fibo
    /// True = the structured editor drives the prompt; false = the raw text field.
    var useStructured: Bool = true
    var structured: FiboPrompt = .init()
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
    var maskPath: String = ""
    var emitMatte: Bool = false
    var editScale: Double?
    var board: String = ""
    /// Mirrors Settings -> Models for the picked variant, refreshed at submit time by
    /// ``applyMemoryDefaults(settings:)`` — `applyDefaults` runs once at launch and
    /// `adoptVariant` early-returns when the variant is unchanged, so without that a
    /// Settings edit would not reach the running session.
    var lowRam: Bool = false
    var vaeTileSize: Int?

    /// True for the distilled, guidance-free FIBO Lite variant.
    var isLite: Bool {
        variant.isFiboLite
    }

    /// True for the image-editing variant (FIBO Edit / Fibo-Edit-RMBG).
    var isEdit: Bool {
        variant.isFiboEdit
    }

    /// The final prompt string sent to the runner: canonical JSON from the
    /// structured editor, or the raw field (JSON or plain text). Nil when empty.
    /// For FIBO Edit the "prompt" is a plain-language edit instruction taken
    /// straight from the raw field (the structured scene editor doesn't apply).
    var resolvedPromptString: String? {
        if isEdit {
            let t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : prompt
        }
        if useStructured {
            return structured.toJSON()
        }
        let t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : prompt
    }

    /// True when a mask is attached whose pixel size differs from the source image's.
    /// mflux requires them to match and otherwise raises "Mask and image must have the
    /// same size" — which on some edit paths is caught and printed by the CLI, leaving
    /// it to exit 0 so the run would be reported as a success that wrote no image. The
    /// mismatch is blocked up front instead. This also covers a mask left attached
    /// after the source image was swapped: a same-size mask stays valid (so the user
    /// doesn't lose it), a differently-sized one is caught here.
    var maskSizeMismatch: Bool {
        guard isEdit, !maskPath.isEmpty, !imagePath.isEmpty,
              let source = RunnerSupport.pixelSize(ofImageAt: imagePath),
              let mask = RunnerSupport.pixelSize(ofImageAt: maskPath) else { return false }
        return source != mask
    }

    var canGenerate: Bool {
        // Both edit variants need a source image. The general editor also needs an
        // instruction; RMBG can run with an empty one (it removes the background).
        if isEdit {
            guard !maskSizeMismatch else { return false }
            let hasImage = !imagePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if variant.isFiboEditRMBG { return hasImage }
            return hasImage && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return resolvedPromptString != nil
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
            useStructured = s.useStructured
            structured = s.structured
            prompt = s.prompt
            negativePrompt = s.negativePrompt
            width = s.width
            height = s.height
            steps = s.steps
            guidance = s.guidance
            quantize = s.quantize
            imagePath = s.imagePath
            imageStrength = s.imageStrength
            maskPath = s.maskPath
            emitMatte = s.emitMatte
            editScale = s.editScale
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
        maskPath = ""
        emitMatte = false
        editScale = nil
        board = settings.defaultBoard
        seed = -1
    }

    /// Captures the current form for cross-launch persistence (seed excluded).
    /// Re-reads the memory settings for the picked variant, just before a job is built.
    func applyMemoryDefaults(settings: AppSettings) {
        let d = settings.resolvedDefaults(for: variant)
        lowRam = d.lowRam
        vaeTileSize = d.vaeTileSize
    }

    func snapshot() -> FiboFormState {
        var s = FiboFormState()
        s.variant = variant
        s.useStructured = useStructured
        s.structured = structured
        s.prompt = prompt
        s.negativePrompt = negativePrompt
        s.width = width
        s.height = height
        s.steps = steps
        s.guidance = guidance
        s.quantize = quantize
        s.imagePath = imagePath
        s.imageStrength = imageStrength
        s.maskPath = maskPath
        s.emitMatte = emitMatte
        s.editScale = editScale
        s.board = board
        return s
    }

    /// Replays a completed generation. The sidecar stores the FINAL prompt string;
    /// a JSON string is loaded back into the structured editor when it parses as a
    /// FIBO object, otherwise it lands in the raw field.
    func apply(metadata meta: FiboMetadata, newSeed: Bool) {
        variant = meta.resolvedVariant
        // FIBO Edit stores a plain-language edit instruction (or an
        // {"edit_instruction": …} object), not a scene JSON, so keep it in the raw
        // field and don't feed it to the structured scene editor.
        if variant.isFiboEdit {
            prompt = meta.prompt
            useStructured = false
            structured = .init()
        } else if let parsed = FiboPrompt(json: meta.prompt) {
            structured = parsed
            useStructured = true
            prompt = ""
        } else {
            prompt = meta.prompt
            useStructured = false
            structured = .init()
        }
        negativePrompt = meta.negativePrompt ?? ""
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        quantize = meta.quantize
        imagePath = meta.imagePath ?? ""
        imageStrength = meta.imageStrength ?? 0.75
        maskPath = meta.maskPath ?? ""
        emitMatte = meta.emitMatte ?? false
        editScale = meta.editScale
        board = meta.board ?? ""
        batchSeeds = []
        seed = newSeed ? -1 : meta.seed
    }

    /// Builds a job. `resolvedPrompt` supplies fully-resolved prompt text for
    /// wildcard batches (raw mode only); the structured editor emits JSON directly.
    func makeJob(count: Int = 1, resolvedPrompt: (positive: String, negative: String)? = nil) -> FiboJob {
        let finalPrompt = resolvedPrompt?.positive
            ?? resolvedPromptString
            ?? prompt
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
            lowRam: lowRam,
            vaeTileSize: vaeTileSize,
            editScale: isEdit ? editScale : nil,
            imagePath: imagePath,
            imageStrength: imageStrength,
            maskPath: isEdit ? maskPath : "",
            emitMatte: variant.isFiboEditRMBG ? emitMatte : false,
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
