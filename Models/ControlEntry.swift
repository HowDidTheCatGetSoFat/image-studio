import Foundation

/// One ControlNet modality. Raw values MUST match mflux's control_types.py
/// `ControlType` (emitted verbatim into the `--control type:path:strength` arg).
enum ControlType: String, CaseIterable, Codable, Hashable {
    case canny
    case depth
    case mlsd
    case hed
    case pose

    var displayName: String {
        switch self {
        case .canny: "Canny"
        case .depth: "Depth"
        case .mlsd: "MLSD (lines)"
        case .hed: "HED (soft edges)"
        case .pose: "Pose"
        }
    }

    var systemImage: String {
        switch self {
        case .canny: "square.on.square.dashed"
        case .depth: "cube.transparent"
        case .mlsd: "ruler"
        case .hed: "scribble"
        case .pose: "figure.walk"
        }
    }
}

/// One entry in a ControlNet stack: a modality, a hint image, and a per-control
/// strength. A struct (like ``LoraEntry``) so a wildcard/batch fan-out copies the
/// stack by value into each job instead of sharing one reference. mflux computes
/// the control map locally from the raw hint image, so `hintImagePath` is the
/// ORIGINAL image (no client-side canny/depth extraction).
struct ControlEntry: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = .init()
    var type: ControlType = .depth
    var hintImagePath: String = ""
    var strength: Double = 1.0

    var isValid: Bool {
        !hintImagePath.trimmingCharacters(in: .whitespaces).isEmpty
    }

    init(
        id: UUID = UUID(),
        type: ControlType = .depth,
        hintImagePath: String = "",
        strength: Double = 1.0
    ) {
        self.id = id
        self.type = type
        self.hintImagePath = hintImagePath
        self.strength = strength
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        type = (try? c.decode(ControlType.self, forKey: .type)) ?? .depth
        hintImagePath = (try? c.decode(String.self, forKey: .hintImagePath)) ?? ""
        strength = (try? c.decode(Double.self, forKey: .strength)) ?? 1.0
    }
}
