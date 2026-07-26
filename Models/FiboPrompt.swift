import Foundation

/// One object entry in a FIBO structured prompt (`objects[]`). Every field is
/// descriptive free text (FIBO places things by phrases like "left foreground",
/// not pixel boxes). Field order + labels follow the FIBO-VLM schema. Empty
/// fields are omitted from the emitted JSON.
struct FiboObject: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = .init()
    var description: String = ""
    var location: String = ""
    var relativeSize: String = ""
    var shapeAndColor: String = ""
    var texture: String = ""
    var appearanceDetails: String = ""
    var relationship: String = ""
    var orientation: String = ""
    // Human-only fields (the schema adds these when the object is a person).
    var pose: String = ""
    var expression: String = ""
    var clothing: String = ""
    var action: String = ""
    var gender: String = ""
    var skinToneAndTexture: String = ""

    init(id: UUID = UUID()) { self.id = id }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        description = s(.description); location = s(.location); relativeSize = s(.relativeSize)
        shapeAndColor = s(.shapeAndColor); texture = s(.texture); appearanceDetails = s(.appearanceDetails)
        relationship = s(.relationship); orientation = s(.orientation)
        pose = s(.pose); expression = s(.expression); clothing = s(.clothing)
        action = s(.action); gender = s(.gender); skinToneAndTexture = s(.skinToneAndTexture)
    }

    /// The FIBO-VLM object schema: (jsonKey, label, keyPath) in canonical order.
    static let schema: [(key: String, label: String, path: WritableKeyPath<FiboObject, String>)] = [
        ("description", "Description", \.description),
        ("location", "Location", \.location),
        ("relative_size", "Relative size", \.relativeSize),
        ("shape_and_color", "Shape & color", \.shapeAndColor),
        ("texture", "Texture", \.texture),
        ("appearance_details", "Appearance", \.appearanceDetails),
        ("relationship", "Relationship", \.relationship),
        ("orientation", "Orientation", \.orientation),
        ("pose", "Pose", \.pose),
        ("expression", "Expression", \.expression),
        ("clothing", "Clothing", \.clothing),
        ("action", "Action", \.action),
        ("gender", "Gender", \.gender),
        ("skin_tone_and_texture", "Skin tone", \.skinToneAndTexture),
    ]

    var isEmpty: Bool {
        Self.schema.allSatisfy { self[keyPath: $0.path].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// A FIBO structured JSON prompt. FIBO is JSON-native: the SmolLM3 encoder
/// tokenizes the JSON string verbatim, so key ORDER is load-bearing — the
/// hand-built ``toJSON()`` emits keys in the FIBO-VLM schema's canonical order
/// (never an alphabetized `JSONEncoder`) and omits empty fields.
struct FiboPrompt: Codable, Equatable, Hashable {
    var shortDescription: String = ""
    var objects: [FiboObject] = []
    var backgroundSetting: String = ""
    // lighting {}
    var lightingConditions: String = ""
    var lightingDirection: String = ""
    var lightingShadows: String = ""
    // aesthetics {}
    var composition: String = ""
    var colorScheme: String = ""
    var moodAtmosphere: String = ""
    // photographic_characteristics {}
    var depthOfField: String = ""
    var focus: String = ""
    var cameraAngle: String = ""
    var lensFocalLength: String = ""
    // top-level strings
    var styleMedium: String = ""
    var artisticStyle: String = ""
    var context: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
        shortDescription = s(.shortDescription)
        objects = (try? c.decode([FiboObject].self, forKey: .objects)) ?? []
        backgroundSetting = s(.backgroundSetting)
        lightingConditions = s(.lightingConditions); lightingDirection = s(.lightingDirection); lightingShadows = s(.lightingShadows)
        composition = s(.composition); colorScheme = s(.colorScheme); moodAtmosphere = s(.moodAtmosphere)
        depthOfField = s(.depthOfField); focus = s(.focus); cameraAngle = s(.cameraAngle); lensFocalLength = s(.lensFocalLength)
        styleMedium = s(.styleMedium); artisticStyle = s(.artisticStyle); context = s(.context)
    }

    // Per-group schemas (jsonKey, label, keyPath) in canonical order — used by the
    // editor's "add field" menus and by toJSON(). short_description / objects /
    // background_setting are handled directly by the editor as primary fields.
    static let lightingSchema: [(key: String, label: String, path: WritableKeyPath<FiboPrompt, String>)] = [
        ("conditions", "Conditions", \.lightingConditions),
        ("direction", "Direction", \.lightingDirection),
        ("shadows", "Shadows", \.lightingShadows),
    ]
    static let aestheticsSchema: [(key: String, label: String, path: WritableKeyPath<FiboPrompt, String>)] = [
        ("composition", "Composition", \.composition),
        ("color_scheme", "Color scheme", \.colorScheme),
        ("mood_atmosphere", "Mood / atmosphere", \.moodAtmosphere),
    ]
    static let photographicSchema: [(key: String, label: String, path: WritableKeyPath<FiboPrompt, String>)] = [
        ("depth_of_field", "Depth of field", \.depthOfField),
        ("focus", "Focus", \.focus),
        ("camera_angle", "Camera angle", \.cameraAngle),
        ("lens_focal_length", "Lens / focal length", \.lensFocalLength),
    ]
    static let topStringSchema: [(key: String, label: String, path: WritableKeyPath<FiboPrompt, String>)] = [
        ("style_medium", "Style / medium", \.styleMedium),
        ("artistic_style", "Artistic style", \.artisticStyle),
        ("context", "Context", \.context),
    ]

    /// True when nothing has been filled in — used to fall back to a plain prompt.
    var isEmpty: Bool {
        toJSON() == nil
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
                if ch.value < 0x20 { out += String(format: "\\u%04x", ch.value) }
                else { out.unicodeScalars.append(ch) }
            }
        }
        return out
    }

    private static func str(_ v: String) -> String { "\"\(escape(v))\"" }
    private static func trimmed(_ v: String) -> String? {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// A nested `"key": { ... }` object built from a schema, or nil if all empty.
    private func nestedObject(_ key: String, _ schema: [(key: String, label: String, path: WritableKeyPath<FiboPrompt, String>)], indent: String) -> (String, String)? {
        let inner = schema.compactMap { f -> String? in
            guard let v = Self.trimmed(self[keyPath: f.path]) else { return nil }
            return "\(indent)    \(Self.str(f.key)): \(Self.str(v))"
        }
        guard !inner.isEmpty else { return nil }
        return (key, "{\n\(inner.joined(separator: ",\n"))\n\(indent)}")
    }

    /// Builds the canonical-order JSON string, omitting empty fields/objects.
    /// Returns nil when the prompt is effectively empty.
    func toJSON() -> String? {
        var top: [(String, String)] = []

        if let v = Self.trimmed(shortDescription) { top.append(("short_description", Self.str(v))) }

        let filledObjects = objects.filter { !$0.isEmpty }
        if !filledObjects.isEmpty {
            let objJSON = filledObjects.map { obj -> String in
                let fields = FiboObject.schema.compactMap { f -> String? in
                    let raw = obj[keyPath: f.path].trimmingCharacters(in: .whitespacesAndNewlines)
                    return raw.isEmpty ? nil : "      \(Self.str(f.key)): \(Self.str(raw))"
                }
                return "    {\n\(fields.joined(separator: ",\n"))\n    }"
            }.joined(separator: ",\n")
            top.append(("objects", "[\n\(objJSON)\n  ]"))
        }

        if let v = Self.trimmed(backgroundSetting) { top.append(("background_setting", Self.str(v))) }
        if let o = nestedObject("lighting", Self.lightingSchema, indent: "  ") { top.append(o) }
        if let o = nestedObject("aesthetics", Self.aestheticsSchema, indent: "  ") { top.append(o) }
        if let o = nestedObject("photographic_characteristics", Self.photographicSchema, indent: "  ") { top.append(o) }
        for f in Self.topStringSchema {
            if let v = Self.trimmed(self[keyPath: f.path]) { top.append((f.key, Self.str(v))) }
        }

        guard !top.isEmpty else { return nil }
        let body = top.map { "  \(Self.str($0.0)): \($0.1)" }.joined(separator: ",\n")
        return "{\n\(body)\n}"
    }

    /// Parses a FIBO JSON string back into the editor's known fields (extra keys a
    /// richer VLM JSON may carry are ignored, e.g. per-object number_of_objects and
    /// top-level text_render). Returns nil if the string isn't a JSON object.
    init?(json: String) {
        let t = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{"), let data = t.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init()
        shortDescription = (obj["short_description"] as? String) ?? ""
        backgroundSetting = (obj["background_setting"] as? String) ?? ""
        styleMedium = (obj["style_medium"] as? String) ?? ""
        artisticStyle = (obj["artistic_style"] as? String) ?? ""
        context = (obj["context"] as? String) ?? ""
        if let l = obj["lighting"] as? [String: Any] {
            lightingConditions = (l["conditions"] as? String) ?? ""
            lightingDirection = (l["direction"] as? String) ?? ""
            lightingShadows = (l["shadows"] as? String) ?? ""
        }
        if let a = obj["aesthetics"] as? [String: Any] {
            composition = (a["composition"] as? String) ?? ""
            colorScheme = (a["color_scheme"] as? String) ?? ""
            moodAtmosphere = (a["mood_atmosphere"] as? String) ?? ""
            // Some older VLM JSON nested photographic_characteristics inside aesthetics.
            if let p = a["photographic_characteristics"] as? [String: Any] {
                depthOfField = (p["depth_of_field"] as? String) ?? ""
                focus = (p["focus"] as? String) ?? ""
                cameraAngle = (p["camera_angle"] as? String) ?? ""
                lensFocalLength = (p["lens_focal_length"] as? String) ?? ""
            }
        }
        if let p = obj["photographic_characteristics"] as? [String: Any] {
            depthOfField = (p["depth_of_field"] as? String) ?? depthOfField
            focus = (p["focus"] as? String) ?? focus
            cameraAngle = (p["camera_angle"] as? String) ?? cameraAngle
            lensFocalLength = (p["lens_focal_length"] as? String) ?? lensFocalLength
        }
        if let objs = obj["objects"] as? [[String: Any]] {
            objects = objs.map { o in
                var fo = FiboObject()
                for f in FiboObject.schema where o[f.key] is String {
                    fo[keyPath: f.path] = (o[f.key] as? String) ?? ""
                }
                return fo
            }
        }
    }
}
