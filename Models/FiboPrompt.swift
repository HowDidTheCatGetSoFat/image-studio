import Foundation

/// One object entry in a FIBO structured prompt (`objects[]`). Every field is
/// descriptive free text (FIBO places things by phrases like "left foreground",
/// not pixel boxes). Empty fields are omitted from the emitted JSON.
struct FiboObject: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = .init()
    var description: String = ""
    var location: String = ""
    var relativeSize: String = ""
    var shapeAndColor: String = ""
    var texture: String = ""
    var appearanceDetails: String = ""
    var pose: String = ""
    var orientation: String = ""

    init(id: UUID = UUID()) { self.id = id }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        location = (try? c.decode(String.self, forKey: .location)) ?? ""
        relativeSize = (try? c.decode(String.self, forKey: .relativeSize)) ?? ""
        shapeAndColor = (try? c.decode(String.self, forKey: .shapeAndColor)) ?? ""
        texture = (try? c.decode(String.self, forKey: .texture)) ?? ""
        appearanceDetails = (try? c.decode(String.self, forKey: .appearanceDetails)) ?? ""
        pose = (try? c.decode(String.self, forKey: .pose)) ?? ""
        orientation = (try? c.decode(String.self, forKey: .orientation)) ?? ""
    }

    /// Ordered (key, value) pairs for JSON emission — the schema's canonical order.
    var orderedFields: [(String, String)] {
        [
            ("description", description),
            ("location", location),
            ("relative_size", relativeSize),
            ("shape_and_color", shapeAndColor),
            ("texture", texture),
            ("appearance_details", appearanceDetails),
            ("pose", pose),
            ("orientation", orientation),
        ]
    }

    var isEmpty: Bool {
        orderedFields.allSatisfy { $0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// A FIBO structured JSON prompt. FIBO is JSON-native: the SmolLM3 encoder
/// tokenizes the JSON string verbatim, so key ORDER is load-bearing — the
/// hand-built ``toJSON()`` emits keys in the schema's canonical order (never an
/// alphabetized `JSONEncoder`) and omits empty fields.
struct FiboPrompt: Codable, Equatable, Hashable {
    var shortDescription: String = ""
    var objects: [FiboObject] = []
    var backgroundSetting: String = ""
    var lightingConditions: String = ""
    var lightingDirection: String = ""
    var lightingShadows: String = ""
    var composition: String = ""
    var styleMedium: String = ""
    var artisticStyle: String = ""
    var context: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shortDescription = (try? c.decode(String.self, forKey: .shortDescription)) ?? ""
        objects = (try? c.decode([FiboObject].self, forKey: .objects)) ?? []
        backgroundSetting = (try? c.decode(String.self, forKey: .backgroundSetting)) ?? ""
        lightingConditions = (try? c.decode(String.self, forKey: .lightingConditions)) ?? ""
        lightingDirection = (try? c.decode(String.self, forKey: .lightingDirection)) ?? ""
        lightingShadows = (try? c.decode(String.self, forKey: .lightingShadows)) ?? ""
        composition = (try? c.decode(String.self, forKey: .composition)) ?? ""
        styleMedium = (try? c.decode(String.self, forKey: .styleMedium)) ?? ""
        artisticStyle = (try? c.decode(String.self, forKey: .artisticStyle)) ?? ""
        context = (try? c.decode(String.self, forKey: .context)) ?? ""
    }

    /// True when nothing has been filled in — used to fall back to a plain prompt.
    var isEmpty: Bool {
        shortDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && backgroundSetting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && objects.allSatisfy(\.isEmpty)
            && [lightingConditions, lightingDirection, lightingShadows, composition, styleMedium, artisticStyle, context]
            .allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Parses a FIBO JSON string back into the editor's known fields (extra keys a
    /// richer VLM JSON may carry are ignored). Returns nil if the string isn't a
    /// JSON object, so callers can fall back to the raw text field.
    init?(json: String) {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init()
        shortDescription = (obj["short_description"] as? String) ?? ""
        backgroundSetting = (obj["background_setting"] as? String) ?? ""
        styleMedium = (obj["style_medium"] as? String) ?? ""
        artisticStyle = (obj["artistic_style"] as? String) ?? ""
        context = (obj["context"] as? String) ?? ""
        if let lighting = obj["lighting"] as? [String: Any] {
            lightingConditions = (lighting["conditions"] as? String) ?? ""
            lightingDirection = (lighting["direction"] as? String) ?? ""
            lightingShadows = (lighting["shadows"] as? String) ?? ""
        }
        if let aesthetics = obj["aesthetics"] as? [String: Any] {
            composition = (aesthetics["composition"] as? String) ?? ""
        }
        if let objs = obj["objects"] as? [[String: Any]] {
            objects = objs.map { o in
                var fo = FiboObject()
                fo.description = (o["description"] as? String) ?? ""
                fo.location = (o["location"] as? String) ?? ""
                fo.relativeSize = (o["relative_size"] as? String) ?? ""
                fo.shapeAndColor = (o["shape_and_color"] as? String) ?? ""
                fo.texture = (o["texture"] as? String) ?? ""
                fo.appearanceDetails = (o["appearance_details"] as? String) ?? ""
                fo.pose = (o["pose"] as? String) ?? ""
                fo.orientation = (o["orientation"] as? String) ?? ""
                return fo
            }
        }
    }

    // MARK: - Ordered JSON emission

    private static func escape(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if ch.value < 0x20 {
                    out += String(format: "\\u%04x", ch.value)
                } else {
                    out.unicodeScalars.append(ch)
                }
            }
        }
        return out
    }

    private static func str(_ v: String) -> String { "\"\(escape(v))\"" }

    /// Builds the canonical-order JSON string, omitting empty fields/objects.
    /// Returns nil when the prompt is effectively empty.
    func toJSON() -> String? {
        guard !isEmpty else { return nil }
        var top: [(String, String)] = []

        func addString(_ key: String, _ value: String) {
            let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            top.append((key, Self.str(t)))
        }

        addString("short_description", shortDescription)

        let filledObjects = objects.filter { !$0.isEmpty }
        if !filledObjects.isEmpty {
            let objJSON = filledObjects.map { obj -> String in
                let fields = obj.orderedFields
                    .filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .map { "      \(Self.str($0.0)): \(Self.str($0.1.trimmingCharacters(in: .whitespacesAndNewlines)))" }
                return "    {\n\(fields.joined(separator: ",\n"))\n    }"
            }.joined(separator: ",\n")
            top.append(("objects", "[\n\(objJSON)\n  ]"))
        }

        addString("background_setting", backgroundSetting)

        var lighting: [(String, String)] = []
        for (k, v) in [("conditions", lightingConditions), ("direction", lightingDirection), ("shadows", lightingShadows)] {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { lighting.append((k, Self.str(t))) }
        }
        if !lighting.isEmpty {
            top.append(("lighting", "{\n\(lighting.map { "    \(Self.str($0.0)): \($0.1)" }.joined(separator: ",\n"))\n  }"))
        }

        let comp = composition.trimmingCharacters(in: .whitespacesAndNewlines)
        if !comp.isEmpty {
            top.append(("aesthetics", "{\n    \(Self.str("composition")): \(Self.str(comp))\n  }"))
        }

        addString("style_medium", styleMedium)
        addString("artistic_style", artisticStyle)
        addString("context", context)

        let body = top.map { "  \(Self.str($0.0)): \($0.1)" }.joined(separator: ",\n")
        return "{\n\(body)\n}"
    }
}
