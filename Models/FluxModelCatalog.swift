import Foundation

enum FluxModelVariant: String, CaseIterable, Codable, Hashable {
    case flux2Klein4B = "flux2-klein-4b"
    case flux2Klein9B = "flux2-klein-9b"
    case flux2KleinBase4B = "flux2-klein-base-4b"
    case flux2KleinBase9B = "flux2-klein-base-9b"
    case ideogram4
    case krea2
    case zimageTurbo = "z-image-turbo"
    case zimage = "z-image"
    case mageFlowTurbo = "mage-flow-turbo"
    case mageFlow = "mage-flow"
    case mageFlowBase = "mage-flow-base"
    /// Mage Flow Edit — the multi-reference edit half of the family, one checkpoint
    /// per txt2img sibling. Driven by `mflux-generate-mage-flow-edit`: it conditions
    /// on one or more reference images (`--image-paths`) plus the prompt.
    case mageFlowEditTurbo = "mage-flow-edit-turbo"
    case mageFlowEdit = "mage-flow-edit"
    case mageFlowEditBase = "mage-flow-edit-base"
    /// Qwen-Image (txt2img) and Qwen-Image Edit (multi-image reference edit) —
    /// two DISTINCT checkpoints selected in the picker, sharing the ``.qwen``
    /// ``ModelFamily`` and one ``QwenJob`` (which carries both the img2img and the
    /// multi-image-edit inputs). Available when the mflux backend ships
    /// `mflux-generate-qwen` / `mflux-generate-qwen-edit` (mflux-cv today).
    case qwenImage = "qwen-image"
    case qwenImageEdit = "qwen-image-edit"
    /// FIBO (Bria) — JSON-native txt2img. `fibo` base (CFG, ~50 steps) and
    /// `fibo-lite` distilled (guidance 1.0, few-step). Gated HF repos. Share the
    /// ``.fibo`` ``ModelFamily``; carried on ``FiboJob``.
    case fibo
    case fiboLite = "fibo-lite"
    /// FIBO Edit (Bria Fibo-Edit) — general instruction-based image editing: a
    /// plain-language edit instruction (the FIBO-VLM structures it against the
    /// source image) rewrites the pixels. CLI-only (`mflux-generate-fibo-edit`);
    /// shares the ``.fibo`` family + ``FiboJob``.
    ///
    /// NOT SELECTABLE: the published `briaai/Fibo-Edit` weights don't work. The model
    /// ignores the conditioning image and generates from the text alone — a rich
    /// scene JSON reproduces the described scene buried in colour noise, and a short
    /// instruction produces pure noise. Isolated across quantize (bf16/Q8), guidance
    /// (1.0/3.5/5.0, i.e. CFG on and off) and prompt length; the sibling
    /// `Fibo-Edit-RMBG` checkpoint is clean through the exact same code path, its
    /// 846 transformer tensor names match one-for-one, and base FIBO is clean with
    /// CFG — so this is the checkpoint, not the port or the arguments. Narrowed to
    /// the transformer: the two repos ship byte-identical `vae` and `text_encoder`
    /// blobs, and the `transformer_old/` the repo also publishes fails exactly the
    /// same way (tested — so it is not a case of the base pipeline's weights having
    /// been uploaded in place of the edit-trained ones, which the shared
    /// `_name_or_path: …/base_pipeline/transformer` had suggested).
    /// Everything below stays wired: re-listing it in ``allModels`` and the picker is
    /// all it takes once upstream fixes the weights.
    case fiboEdit = "fibo-edit"
    /// FIBO Edit RMBG (Bria Fibo-Edit-RMBG) — background removal: produces an RGBA
    /// cutout of the subject (original RGB + generated alpha matte) plus an optional
    /// grayscale matte file. Same edit CLI/panel as ``.fiboEdit``.
    case fiboEditRMBG = "fibo-edit-rmbg"
    case custom

    /// Flux.2 variants only — used for base-model pickers and LoRA sections.
    static var builtIn: [Self] {
        [.flux2Klein9B, .flux2Klein4B, .flux2KleinBase9B, .flux2KleinBase4B]
    }

    /// All non-custom models shown in Settings → Models.
    static var allModels: [Self] {
        builtIn + [
            .ideogram4, .krea2, .zimageTurbo, .zimage,
            .mageFlowTurbo, .mageFlow, .mageFlowBase,
            .mageFlowEditTurbo, .mageFlowEdit, .mageFlowEditBase,
            .qwenImage, .qwenImageEdit,
            // .fiboEdit is deliberately absent — see the case's docs (upstream weights).
            .fibo, .fiboLite, .fiboEditRMBG,
        ]
    }

    /// Returns true if the HF hub model directory is fully downloaded: no in-flight
    /// `.incomplete` blobs, and a real multi-GB weight payload (not a metadata-only
    /// partial where only configs/tokenizer came down — e.g. a gated repo whose LFS
    /// weights were blocked, which leaves no `.incomplete` marker).
    static func isCompleteHFCache(at dirURL: URL) -> Bool {
        let blobsURL = dirURL.appendingPathComponent("blobs")
        guard let blobs = try? FileManager.default.contentsOfDirectory(
            at: blobsURL, includingPropertiesForKeys: [.fileSizeKey]
        ), !blobs.isEmpty else { return false }
        if blobs.contains(where: { $0.lastPathComponent.hasSuffix(".incomplete") }) { return false }
        let totalBytes = blobs.reduce(0) { sum, url in
            sum + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        // Every supported model's weights are multiple GB; a config-only partial is ~tens of MB.
        return totalBytes > 1_073_741_824
    }

    /// Returns true if mflux-saved weights already exist at the given path.
    /// mflux-save writes component subdirectories (transformer/, text_encoder/, vae/, tokenizer/)
    /// each containing .safetensors files, so we check one level deep.
    static func hasSavedWeights(at url: URL) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return false }
        for entry in entries {
            let ext = entry.pathExtension.lowercased()
            if ext == "safetensors" { return true }
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isDir,
               let sub = try? FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil),
               sub.contains(where: { $0.pathExtension.lowercased() == "safetensors" }) {
                return true
            }
        }
        return false
    }

    var isIdeogram4: Bool {
        self == .ideogram4
    }

    var isKrea2: Bool {
        self == .krea2
    }

    /// Both Z-Image variants (base + distilled Turbo). They share the ``.zimage``
    /// ``ModelFamily`` and one generation pipeline.
    var isZImage: Bool {
        self == .zimageTurbo || self == .zimage
    }

    /// The distilled/guidance-free Z-Image Turbo specifically.
    var isZImageTurbo: Bool {
        self == .zimageTurbo
    }

    /// All Mage Flow variants (base + RL + distilled Turbo). They share the
    /// ``.mageFlow`` ``ModelFamily`` and one generation pipeline.
    var isMageFlow: Bool {
        self == .mageFlowTurbo || self == .mageFlow || self == .mageFlowBase || isMageFlowEdit
    }

    /// The multi-reference edit checkpoints specifically: they take `--image-paths`,
    /// run a different CLI, and have no warm-driver path.
    var isMageFlowEdit: Bool {
        self == .mageFlowEditTurbo || self == .mageFlowEdit || self == .mageFlowEditBase
    }

    /// The distilled/few-step Mage Flow Turbo specifically (guidance 1.0, no CFG).
    var isMageFlowTurbo: Bool {
        self == .mageFlowTurbo || self == .mageFlowEditTurbo
    }

    /// Both Qwen checkpoints (txt2img + multi-image edit). They share the
    /// ``.qwen`` ``ModelFamily`` and one ``QwenJob``.
    var isQwen: Bool {
        self == .qwenImage || self == .qwenImageEdit
    }

    /// The multi-image reference-edit checkpoint specifically (uses --image-paths,
    /// CLI-only, no warm driver).
    var isQwenImageEdit: Bool {
        self == .qwenImageEdit
    }

    /// All FIBO variants (base + distilled Lite + Edit + Edit RMBG). They share the
    /// ``.fibo`` ``ModelFamily`` and one ``FiboJob``.
    var isFibo: Bool {
        self == .fibo || self == .fiboLite || self == .fiboEdit || self == .fiboEditRMBG
    }

    /// The distilled/guidance-free FIBO Lite specifically.
    var isFiboLite: Bool {
        self == .fiboLite
    }

    /// Either image-editing variant (`mflux-generate-fibo-edit`): needs a source
    /// image, takes a plain-language edit instruction plus an optional mask. CLI
    /// -only, no warm driver, no structured scene editor.
    var isFiboEdit: Bool {
        self == .fiboEdit || self == .fiboEditRMBG
    }

    /// The background-removal edit variant specifically (Fibo-Edit-RMBG): outputs an
    /// RGBA cutout and can also save the grayscale matte.
    var isFiboEditRMBG: Bool {
        self == .fiboEditRMBG
    }

    var isFlux: Bool {
        !isIdeogram4 && !isKrea2 && !isZImage && !isMageFlow && !isQwen && !isFibo && self != .custom
    }

    /// The ``ModelFamily`` this variant belongs to. Used to classify a gallery image
    /// by its recorded variant when the filename prefix is ambiguous (older app
    /// versions saved z-image/krea2 generations as generic `image_*.png` with a
    /// Flux-shaped sidecar whose `model` names the real variant).
    var family: ModelFamily {
        if isIdeogram4 { return .ideogram4 }
        if isKrea2 { return .krea2 }
        if isZImage { return .zimage }
        if isMageFlow { return .mageFlow }
        if isQwen { return .qwen }
        if isFibo { return .fibo }
        return .flux
    }

    var displayName: String {
        switch self {
        case .flux2Klein4B: "FLUX.2 Klein 4B"
        case .flux2Klein9B: "FLUX.2 Klein 9B"
        case .flux2KleinBase4B: "FLUX.2 Klein Base 4B"
        case .flux2KleinBase9B: "FLUX.2 Klein Base 9B"
        case .ideogram4: "Ideogram 4"
        case .krea2: "Krea 2 Turbo"
        case .zimageTurbo: "Z-Image Turbo"
        case .zimage: "Z-Image"
        case .mageFlowTurbo: "Mage Flow Turbo"
        case .mageFlow: "Mage Flow"
        case .mageFlowBase: "Mage Flow Base"
        case .mageFlowEditTurbo: "Mage Flow Edit Turbo"
        case .mageFlowEdit: "Mage Flow Edit"
        case .mageFlowEditBase: "Mage Flow Edit Base"
        case .qwenImage: "Qwen-Image"
        case .qwenImageEdit: "Qwen-Image Edit"
        case .fibo: "FIBO"
        case .fiboLite: "FIBO Lite"
        case .fiboEdit: "FIBO Edit"
        case .fiboEditRMBG: "FIBO Edit RMBG"
        case .custom: "Custom Model"
        }
    }

    var isDistilled: Bool {
        self == .flux2Klein4B || self == .flux2Klein9B || self == .zimageTurbo || self == .mageFlowTurbo || self == .mageFlowEditTurbo
            || self == .fiboLite
    }

    var defaultSteps: Int {
        switch self {
        case .ideogram4: 20 // Normal preset (not directly used — preset drives step count)
        case .krea2: 8 // turbo reference default
        case .zimageTurbo: 9 // mflux z-image-turbo default
        case .zimage: 50 // mflux z-image default
        case .mageFlowTurbo: 4 // mflux mage-flow-turbo default
        case .mageFlow: 20 // RL-enhanced default
        case .mageFlowBase: 30 // base default
        case .mageFlowEditTurbo: 4 // mflux mage-flow-edit-turbo default
        case .mageFlowEdit, .mageFlowEditBase: 30 // MODEL_INFERENCE_STEPS
        case .qwenImage, .qwenImageEdit: 20 // Qwen-Image reference default
        case .fibo: 50 // base FIBO typical
        case .fiboLite: 8 // distilled few-step
        case .fiboEdit: 50 // fibo-edit MODEL_INFERENCE_STEPS
        case .fiboEditRMBG: 10 // fibo-edit-rmbg MODEL_INFERENCE_STEPS
        default: isDistilled ? 4 : 50
        }
    }

    var defaultGuidance: Double {
        switch self {
        case .ideogram4: 7.0 // not used by Ideogram4 runner
        case .krea2: 1.0 // turbo reference (CFG 1.0)
        case .zimageTurbo: 1.0 // guidance-free turbo (model forces guidance 0)
        case .zimage: 3.5 // base model classifier-free guidance
        case .mageFlowTurbo: 1.0 // turbo runs at guidance 1.0 (no CFG)
        case .mageFlow, .mageFlowBase: 5.0 // classifier-free guidance
        case .mageFlowEditTurbo: 1.0 // distilled edit variant, no CFG
        case .mageFlowEdit, .mageFlowEditBase: 5.0 // classifier-free guidance
        case .qwenImage: 3.5 // GUIDANCE_SCALE
        case .qwenImageEdit: 2.5 // GUIDANCE_SCALE_KONTEXT
        case .fibo: 5.0 // base FIBO typical
        case .fiboLite: 1.0 // distilled, no CFG
        // Bria's Fibo-Edit reference uses guidance_scale=5; mflux falls back to its
        // generic 3.5 only because the model ships no per-model default.
        case .fiboEdit: 5.0
        case .fiboEditRMBG: 1.0 // fibo-edit-rmbg FIBO_EDIT_RMBG_GUIDANCE_DEFAULT
        default: isDistilled ? 1.0 : 3.5
        }
    }

    var supportsNegativePrompt: Bool {
        // Not `.custom`: a custom repo is driven through the FLUX.2 CLIs, and those
        // reject the flag outright ("--negative-prompt is not supported for FLUX.2"),
        // so offering the field only produced a hard argparse failure on every run.
        self == .zimage || self == .mageFlow || self == .mageFlowBase || isQwen
            || self == .mageFlowEdit || self == .mageFlowEditBase
            || self == .fibo || isFiboEdit
    }

    /// Soft cap (in estimated tokens) for the prompt field, or `nil` to hide the
    /// counter. FLUX.2 Klein and Krea 2 encode prompts with Qwen at
    /// `max_sequence_length=512`; text beyond that is truncated by the backend
    /// before it reaches the model. Ideogram routes through its own params panel;
    /// `custom` has an unknown encoder.
    var promptTokenSoftCap: Int? {
        switch self {
        case .flux2Klein4B, .flux2Klein9B, .flux2KleinBase4B, .flux2KleinBase9B: 512
        case .krea2: 1024 // krea/Krea-2 qwen3vl tokenizer max_length=1024
        case .zimageTurbo, .zimage: 512 // Qwen3-4B encoder at max_sequence_length=512
        case .mageFlowTurbo, .mageFlow, .mageFlowBase,
             .mageFlowEditTurbo, .mageFlowEdit, .mageFlowEditBase: nil // Qwen3-VL encoder, 2048-token window
        case .qwenImage, .qwenImageEdit: nil // Qwen2.5-VL 7B encoder, long context
        case .fibo, .fiboLite, .fiboEdit, .fiboEditRMBG: nil // JSON prompt / SmolLM3 encoder
        case .ideogram4, .custom: nil
        }
    }

    var approximateBF16SizeGB: Double {
        switch self {
        case .flux2Klein4B, .flux2KleinBase4B: 15.0
        case .flux2Klein9B, .flux2KleinBase9B: 35.0
        case .ideogram4: 28.0 // FP8 checkpoint
        case .krea2: 27.0 // krea/Krea-2-Turbo (~26.6 GB bf16)
        case .zimageTurbo, .zimage: 20.0 // 6.15B DiT + Qwen3-4B encoder + VAE, bf16
        case .mageFlowTurbo, .mageFlow, .mageFlowBase,
             .mageFlowEditTurbo, .mageFlowEdit, .mageFlowEditBase: 17.5 // ~17.5 GB bf16
        case .qwenImage, .qwenImageEdit: 58.0 // 20B DiT + Qwen2.5-VL 7B encoder + VAE, bf16
        case .fibo, .fiboLite: 24.0 // ~24 GB bf16 (DiT + SmolLM3 encoder + VAE)
        case .fiboEdit, .fiboEditRMBG: 24.0 // Fibo-Edit: ~24 GB bf16 (edit DiT + encoder + VAE)
        case .custom: 0
        }
    }

    var recommendedQuantize: Int {
        8
    }

    var mfluxModelID: String {
        switch self {
        case .krea2: "krea/Krea-2-Turbo" // official repo; rawValue "krea2" is reserved for local paths/keys
        case .zimageTurbo: "Tongyi-MAI/Z-Image-Turbo"
        case .zimage: "Tongyi-MAI/Z-Image"
        case .mageFlowTurbo: "microsoft/Mage-Flow-Turbo"
        case .mageFlow: "microsoft/Mage-Flow"
        case .mageFlowBase: "microsoft/Mage-Flow-Base"
        case .mageFlowEditTurbo: "microsoft/Mage-Flow-Edit-Turbo"
        case .mageFlowEdit: "microsoft/Mage-Flow-Edit"
        case .mageFlowEditBase: "microsoft/Mage-Flow-Edit-Base"
        case .qwenImage: "Qwen/Qwen-Image-2512"
        case .qwenImageEdit: "Qwen/Qwen-Image-Edit-2511"
        case .fibo: "briaai/FIBO"
        case .fiboLite: "briaai/Fibo-lite"
        case .fiboEdit: "briaai/Fibo-Edit"
        case .fiboEditRMBG: "briaai/Fibo-Edit-RMBG"
        default: rawValue
        }
    }

    /// Label for the Q0 (base) weights. BF16 for Flux, FP8 for Ideogram 4.
    var baseWeightLabel: String {
        self == .ideogram4 ? "FP8" : "BF16"
    }

    /// BF16/FP8 source repo on HuggingFace (used when no pre-quantized repo exists).
    var bf16HFRepoID: String? {
        switch self {
        case .flux2Klein9B: "mlx-community/flux2-klein-9b-bf16"
        case .flux2Klein4B: "mlx-community/flux2-klein-4b-bf16"
        case .flux2KleinBase9B: "black-forest-labs/FLUX.2-klein-base-9B"
        case .flux2KleinBase4B: "black-forest-labs/FLUX.2-klein-base-4B"
        case .ideogram4: nil // gated — user must accept terms manually
        case .krea2: "krea/Krea-2-Turbo"
        case .zimageTurbo: "Tongyi-MAI/Z-Image-Turbo"
        case .zimage: "Tongyi-MAI/Z-Image"
        case .mageFlowTurbo: "microsoft/Mage-Flow-Turbo"
        case .mageFlow: "microsoft/Mage-Flow"
        case .mageFlowBase: "microsoft/Mage-Flow-Base"
        case .mageFlowEditTurbo: "microsoft/Mage-Flow-Edit-Turbo"
        case .mageFlowEdit: "microsoft/Mage-Flow-Edit"
        case .mageFlowEditBase: "microsoft/Mage-Flow-Edit-Base"
        case .qwenImage: "Qwen/Qwen-Image-2512"
        case .qwenImageEdit: "Qwen/Qwen-Image-Edit-2511"
        case .fibo: "briaai/FIBO"
        case .fiboLite: "briaai/Fibo-lite"
        case .fiboEdit: "briaai/Fibo-Edit"
        case .fiboEditRMBG: "briaai/Fibo-Edit-RMBG"
        case .custom: nil
        }
    }

    /// Pattern used to match the model's base-weight directory in the HF hub cache.
    var bf16CacheKey: String {
        switch self {
        case .flux2Klein9B: "flux.2-klein-9b"
        case .flux2Klein4B: "flux.2-klein-4b"
        case .flux2KleinBase9B: "flux.2-klein-base-9b"
        case .flux2KleinBase4B: "flux.2-klein-base-4b"
        case .ideogram4: "ideogram-4-fp8"
        case .krea2: "krea-2-turbo"
        case .zimageTurbo: "z-image-turbo"
        case .zimage: "tongyi-mai--z-image"
        case .mageFlowTurbo: "mage-flow-turbo"
        case .mageFlow: "microsoft--mage-flow"
        case .mageFlowBase: "mage-flow-base"
        case .mageFlowEditTurbo: "mage-flow-edit-turbo"
        case .mageFlowEdit: "microsoft--mage-flow-edit"
        case .mageFlowEditBase: "mage-flow-edit-base"
        case .qwenImage: "qwen-image-2512"
        case .qwenImageEdit: "qwen-image-edit-2511"
        case .fibo: "briaai--fibo"
        case .fiboLite: "fibo-lite"
        case .fiboEdit: "briaai--fibo-edit"
        case .fiboEditRMBG: "fibo-edit-rmbg"
        case .custom: ""
        }
    }

    /// Returns true if any quantized variant of this model is fully downloaded in the HuggingFace hub cache.
    var isOnDisk: Bool {
        guard self != .custom else { return false }
        let hubDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: hubDir.path) else { return false }
        // Match the EXACT bf16 hub dir derived from the repo id: a base repo name is
        // a prefix of its sibling's cache dir (z-image ⊂ z-image-turbo, briaai/FIBO ⊂
        // Fibo-lite, qwen-image ⊂ qwen-image-edit-2511), so a substring match
        // false-positives on the sibling. Fall back to the substring key only when
        // there's no bf16 repo id (e.g. Ideogram).
        let match: String?
        if let repo = bf16HFRepoID {
            let cacheName = "models--" + repo.replacingOccurrences(of: "/", with: "--")
            match = entries.first { $0.caseInsensitiveCompare(cacheName) == .orderedSame }
        } else if !bf16CacheKey.isEmpty {
            match = entries.first { $0.lowercased().contains(bf16CacheKey) }
        } else {
            match = entries.first { $0.lowercased().contains(rawValue.lowercased()) }
        }
        guard let match else { return false }
        return Self.isCompleteHFCache(at: hubDir.appendingPathComponent(match))
    }

    /// Whether generating at this quantize level will quantize the weights IN MEMORY
    /// on load (a slower first start), versus loading an already-quantized copy from
    /// disk (a pre-quantized repo or an mflux-saved dir). BF16 (quantize 0) never
    /// quantizes. FIBO always quantizes in memory (its VAE doesn't survive mflux-save);
    /// the mflux-save families quantize in memory only until their first saved dir exists.
    func quantizesInMemory(quantize: Int, savedIn cacheDir: URL) -> Bool {
        guard self != .custom, quantize > 0 else { return false }
        if preQuantizedRepoID(quantize: quantize) != nil, isOnDisk(quantize: quantize) { return false }
        if Self.hasSavedWeights(at: savedModelPath(quantize: quantize, in: cacheDir)) { return false }
        return true
    }

    /// Local path where mflux-save writes quantized weights for this model + quantize level.
    /// Stored under {MFLUX_CACHE_DIR}/saved/{rawValue}-q{quantize}/.
    func savedModelPath(quantize: Int, in cacheDir: URL) -> URL {
        cacheDir.appendingPathComponent("saved/\(rawValue)-q\(quantize)", isDirectory: true)
    }

    /// Returns the HuggingFace repo URL for this model + quantize combination, if known.
    /// Used to link users directly to the gated repo so they can accept terms.
    func hfRepoURL(quantize: Int) -> URL? {
        if self == .ideogram4 { return URL(string: "https://huggingface.co/ideogram-ai/ideogram-4-fp8") }
        let repoID = preQuantizedRepoID(quantize: quantize) ?? bf16HFRepoID
        return repoID.flatMap { URL(string: "https://huggingface.co/\($0)") }
    }

    /// Returns the HF repo ID of a pre-quantized model published by mlx-community, if one is known.
    /// When present, mflux is passed this repo directly (no --quantize flag) so it loads pre-quantized
    /// weights without needing the full BF16 model in memory.
    func preQuantizedRepoID(quantize: Int) -> String? {
        switch (self, quantize) {
        case (.flux2Klein9B, 8): "mlx-community/flux2-klein-9b-8bit"
        case (.flux2Klein4B, 8): "mlx-community/flux2-klein-4b-8bit"
        case (.ideogram4, 8): "MLXBits/ideogram-4-mlx-q8"
        case (.ideogram4, 4): "MLXBits/ideogram-4-mlx-q4"
        case (.zimageTurbo, 4): "filipstrand/Z-Image-Turbo-mflux-4bit"
        default: nil
        }
    }

    /// Approximate on-disk / unified-memory footprint in GB for a quantize level.
    /// Ideogram 4 ships as FP8 (already 8-bit), so its Q8 is roughly FP8-sized while
    /// Q4 roughly halves it — the generic BF16×factor model doesn't apply.
    func approximateSizeGB(quantize: Int) -> Double {
        if self == .ideogram4 {
            switch quantize {
            case 4: return 15
            case 8: return 27
            default: return 28
            }
        }
        // Krea 2 quantizes only the transformer; the Qwen3-VL text encoder + VAE stay
        // BF16, so the saved dir is larger than the generic BF16×factor estimate.
        if self == .krea2 {
            switch quantize {
            case 4: return 12
            case 8: return 21
            default: return 27
            }
        }
        // Z-Image quantizes the transformer; the Qwen3-4B encoder + VAE stay BF16,
        // so the footprint sits above the generic BF16×factor estimate.
        if isZImage {
            switch quantize {
            case 4: return 10
            case 8: return 14
            default: return 20
            }
        }
        // Mage Flow quantizes the transformer; the Qwen3-VL encoder + VAE stay BF16.
        if isMageFlow {
            switch quantize {
            case 4: return 10
            case 8: return 14
            default: return 17
            }
        }
        // Qwen quantizes only the 20B transformer; the Qwen2.5-VL 7B encoder + VAE
        // stay BF16, so the footprint sits well above the generic BF16×factor.
        if isQwen {
            switch quantize {
            case 4: return 25
            case 8: return 35
            default: return 58
            }
        }
        // FIBO quantizes the transformer; the SmolLM3 encoder + VAE stay BF16.
        if isFibo {
            switch quantize {
            case 4: return 10
            case 8: return 15
            default: return 24
            }
        }
        let factor: Double = quantize == 4 ? 0.25 : quantize == 8 ? 0.5 : 1.0
        return approximateBF16SizeGB * factor
    }

    /// Returns true for a specific quantize level, checking the mflux saved-weights dir first,
    /// then falling back to the HuggingFace hub cache.
    func isOnDisk(quantize: Int, savedIn cacheDir: URL) -> Bool {
        // Ideogram Q8/Q4 load pre-quantized weights straight from the HF cache; the
        // legacy mflux-save dir is never used for them and may be stale, so ignore it
        // and report on-disk purely from the published repo's cache.
        if isIdeogram4, quantize > 0, preQuantizedRepoID(quantize: quantize) != nil {
            return isOnDisk(quantize: quantize)
        }
        let savePath = savedModelPath(quantize: quantize, in: cacheDir)
        if Self.hasSavedWeights(at: savePath) { return true }
        return isOnDisk(quantize: quantize)
    }

    /// Returns true for a specific quantize level (0=bf16, 4=q4, 8=q8), only if fully downloaded.
    func isOnDisk(quantize: Int) -> Bool {
        guard let url = onDiskURL(quantize: quantize) else { return false }
        return Self.isCompleteHFCache(at: url)
    }

    /// Returns the HF hub cache directory URL for the given quantize level, only if fully downloaded.
    func onDiskURL(quantize: Int) -> URL? {
        guard self != .custom else { return nil }
        // FIBO quantizes IN MEMORY from the bf16 repo (no pre-quantized repo, no
        // mflux-save dir), so a quantized level is on disk exactly when bf16 is —
        // resolve any quantize>0 to the bf16 hub dir.
        if isFibo, quantize > 0 { return onDiskURL(quantize: 0) }
        let hubDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: hubDir.path) else { return nil }
        // A published pre-quantized repo maps directly to its hub cache dir
        // (models--org--name), so match it explicitly rather than by substring.
        if quantize > 0, let repo = preQuantizedRepoID(quantize: quantize) {
            let cacheName = "models--" + repo.replacingOccurrences(of: "/", with: "--")
            guard entries.contains(cacheName) else { return nil }
            let url = hubDir.appendingPathComponent(cacheName)
            return Self.isCompleteHFCache(at: url) ? url : nil
        }
        let match: String?
        switch quantize {
        case 8:
            let key = rawValue.lowercased()
            match = entries.first { $0.lowercased().contains(key) && $0.contains("8bit") }
        case 4:
            let key = rawValue.lowercased()
            match = entries.first { $0.lowercased().contains(key) && $0.contains("4bit") }
        default:
            // Match the EXACT bf16 hub dir derived from the repo id, not a substring:
            // a base repo name is a prefix of its sibling's cache dir (briaai/FIBO ⊂
            // models--briaai--Fibo-lite, Tongyi-MAI/Z-Image ⊂ …--Z-Image-Turbo), so a
            // `contains(bf16CacheKey)` match false-positives on the sibling.
            if let repo = bf16HFRepoID {
                let cacheName = "models--" + repo.replacingOccurrences(of: "/", with: "--")
                match = entries.first { $0.caseInsensitiveCompare(cacheName) == .orderedSame }
            } else if !bf16CacheKey.isEmpty {
                match = entries.first { $0.lowercased().contains(bf16CacheKey) }
            } else {
                return nil
            }
        }
        guard let match else { return nil }
        let url = hubDir.appendingPathComponent(match)
        return Self.isCompleteHFCache(at: url) ? url : nil
    }
}
