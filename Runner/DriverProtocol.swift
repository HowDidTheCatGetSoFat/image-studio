import Foundation

// MARK: - Warm-driver protocol types
//
// NDJSON messages exchanged with Resources/mflux_driver.py over stdio.
// Requests encode to snake_case; events decode from snake_case. The driver
// ignores keys it doesn't know, so requests may carry app-only fields
// (modelVariantRaw, modelLabel) used to render the header chip.

/// Text-encoder residency policy sent with each generate request. `auto`
/// resolves to keep/evict app-side from measured peak memory vs physical RAM.
enum WarmTextEncoderPolicy: String, Codable, CaseIterable {
    case auto, keep, evict

    var displayName: String {
        switch self {
        case .auto: "Automatic"
        case .keep: "Always keep"
        case .evict: "Always evict"
        }
    }
}

struct DriverOutput: Codable {
    let seed: Int
    let path: String
    /// FIBO Edit (RMBG) only: where to write the raw grayscale matte alongside the
    /// RGBA composite. Spelled out per seed here rather than as a `{seed}` template,
    /// because the driver writes each output to the exact path it is given.
    var mattePath: String?
}

/// One ControlNet input as the driver receives it, mirroring mflux's ControlSpec.
struct DriverControl: Codable, Hashable {
    var type: String
    var imagePath: String
    var strength: Double
}

struct DriverGenerateRequest: Codable {
    var cmd: String = "generate"
    var id: String
    /// Model family adapter in the driver: "flux2", "krea2", "ideogram4", or
    /// "z_image" (Turbo vs base resolved from `modelVariantRaw`).
    var family: String
    /// Warm-instance identity: family + resolved model + quantize + LoRA
    /// stack. A mismatch makes the driver unload before loading (never two
    /// resident).
    var fingerprint: String
    /// Resolved model argument (repo ID or local path), mirroring the CLI
    /// resolution in the family spec's `buildArgs`.
    var model: String
    /// Present only when falling back to in-memory quantization (BF16 base).
    var quantize: Int?
    var loraPaths: [String]
    var loraScales: [Double]
    var prompt: String
    /// Krea 2 only; nil elsewhere (FLUX.2 rejects it, Ideogram has none).
    var negativePrompt: String?
    var width: Int
    var height: Int
    var steps: Int
    var guidance: Double
    var imagePath: String?
    var imageStrength: Double?
    /// Ideogram 4 only: sampler preset name, strict caption validation, and
    /// CFG truncation point.
    var preset: String?
    var strictCaptionValidation: Bool?
    var cfgEnd: Double?
    /// Explicit per-seed output paths — the driver saves exactly here and
    /// emits an `image` event per path, so no filesystem reconciliation.
    var outputs: [DriverOutput]
    var stepwiseDir: String
    var tePolicy: String
    var cacheLimitGb: Double
    /// Tiled VAE decode size in px; nil decodes the whole frame. Sent only by the
    /// families whose warm path honours it, and applied per request so it can never
    /// stick to the resident model.
    var vaeTileSize: Int?
    /// ControlNet specs for the families whose warm path builds a control model.
    /// Present means the driver must construct the ControlNet variant rather than
    /// the plain one, so it also belongs in the fingerprint.
    var controls: [DriverControl]?
    var controlnetStrength: Double?
    /// Multi-image conditioning for the edit variants, in order.
    var editImagePaths: [String]?
    /// FLUX.2 Edit: render at the primary reference's own size. The CLI gets this by
    /// leaving `--width/--height` at their "auto" default, which has no equivalent in
    /// an explicit request, so the driver resolves the size from that image instead.
    var matchSourceDimensions: Bool?
    /// Krea 2 sampler ("euler"; nil leaves mflux's er_sde default) and Z-Image sigma
    /// schedule ("karras" / "cosine" / "exponential"; nil means linear).
    var scheduler: String?
    var sigmaSchedule: String?
    /// FIBO Edit: optional mask marking the region to edit, and the fraction of the
    /// source resolution to generate at (the driver resolves the pixel size from the
    /// source image exactly as the CLI's `--width 0.5x` does).
    var maskPath: String?
    var editScale: Double?
    /// Krea 2 depth ControlNet: the required checkpoint, and whether the hint is
    /// already a depth map rather than a photo to estimate from.
    var controlnetPath: String?
    var depthIsPrecomputed: Bool?
    /// Mage Flow Edit: longest output edge, and velocity renormalization.
    var maxSize: Int?
    var renormalization: Bool?
    /// App-only: `FluxModelVariant.rawValue`, compared on model-picker
    /// switches to trigger proactive eviction.
    var modelVariantRaw: String
    /// App-only: human-readable name for the header warm-model chip.
    var modelLabel: String
}

/// One decoded driver event. `event` discriminates; the optional fields are
/// populated per event type (see mflux_driver.py's emit calls).
struct DriverEvent: Codable {
    let event: String
    var component: String?
    /// `phase` events only: "denoise" while the denoise loop runs, "decode"
    /// once it ends. Marks the window where a cooperative cancel can land.
    var phase: String?
    var seed: Int?
    var path: String?
    var step: Int?
    var total: Int?
    var seconds: Double?
    var memoryGb: Double?
    var peakGb: Double?
    var reason: String?
    var message: String?
    var cancelled: Bool?
    var fingerprint: String?
    var mfluxVersion: String?
    var loaded: Bool?
    var id: String?

    init(event: String, message: String? = nil) {
        self.event = event
        self.message = message
    }
}

enum DriverRunResult {
    case completed
    case cancelled
    case failed(String)
}
