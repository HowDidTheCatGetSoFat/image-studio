import SwiftUI

/// A group of optional FIBO schema fields (e.g. `lighting`, `aesthetics`, or one
/// object's attributes). Shows only the fields that are filled or explicitly
/// added; the rest live behind an "Add field" menu, so the full schema is
/// reachable without a wall of empty inputs. Generic over the owning value
/// (``FiboPrompt`` or ``FiboObject``) via writable key paths.
struct FiboFieldGroup<Root>: View {
    var title: String?
    let schema: [(key: String, label: String, path: WritableKeyPath<Root, String>)]
    @Binding var root: Root

    @State private var added: Set<String> = []

    private func isShown(_ f: (key: String, label: String, path: WritableKeyPath<Root, String>)) -> Bool {
        added.contains(f.key)
            || !root[keyPath: f.path].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shownFields: [(key: String, label: String, path: WritableKeyPath<Root, String>)] {
        schema.filter(isShown)
    }

    private var addableFields: [(key: String, label: String, path: WritableKeyPath<Root, String>)] {
        schema.filter { !isShown($0) }
    }

    private func binding(_ path: WritableKeyPath<Root, String>) -> Binding<String> {
        Binding(get: { root[keyPath: path] }, set: { root[keyPath: path] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
            }
            ForEach(shownFields, id: \.key) { f in
                HStack(spacing: 6) {
                    Text(f.label).font(.caption2).foregroundStyle(.tertiary)
                        .frame(width: 96, alignment: .leading)
                    TextField(f.label, text: binding(f.path))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    // Removing a field just clears it (and drops it from `added`).
                    Button {
                        root[keyPath: f.path] = ""
                        added.remove(f.key)
                    } label: {
                        Image(systemName: "minus.circle").font(.caption2)
                    }
                    .buttonStyle(.plain).foregroundStyle(.tertiary)
                    .help("Remove \(f.label)")
                }
            }
            if !addableFields.isEmpty {
                Menu {
                    ForEach(addableFields, id: \.key) { f in
                        Button(f.label) { added.insert(f.key) }
                    }
                } label: {
                    Label(shownFields.isEmpty ? "Add field" : "Add field", systemImage: "plus.circle")
                        .font(.caption2)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }
}

/// Field-by-field editor for a FIBO structured prompt. FIBO places objects by
/// descriptive phrases ("left foreground"), not pixel boxes. Emits canonical
/// JSON via ``FiboPrompt/toJSON()`` — the warm-driver path. The full VLM schema
/// is reachable through the per-section "Add field" menus.
struct FiboPromptEditorView: View {
    @Binding var prompt: FiboPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            primaryArea("Short description",
                        hint: "One or two sentences summarizing the whole image.",
                        text: $prompt.shortDescription)

            objectsSection

            primaryArea("Background / setting",
                        hint: "The scene behind the subjects (optional).",
                        text: $prompt.backgroundSetting)

            card { FiboFieldGroup(title: "Lighting", schema: FiboPrompt.lightingSchema, root: $prompt) }
            card { FiboFieldGroup(title: "Aesthetics", schema: FiboPrompt.aestheticsSchema, root: $prompt) }
            card { FiboFieldGroup(title: "Camera", schema: FiboPrompt.photographicSchema, root: $prompt) }
            card { FiboFieldGroup(title: "Style", schema: FiboPrompt.topStringSchema, root: $prompt) }
        }
    }

    // MARK: - Objects

    private var objectsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Objects").font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
                if !prompt.objects.isEmpty {
                    Text("\(prompt.objects.count)")
                        .font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.blue.opacity(0.2), in: Capsule())
                }
                Spacer()
                Button { prompt.objects.append(FiboObject()) } label: {
                    Image(systemName: "plus").font(.caption).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Add an object (max 5)")
                .disabled(prompt.objects.count >= 5)
            }
            ForEach($prompt.objects) { $obj in
                FiboObjectCard(object: $obj, onDelete: { prompt.objects.removeAll { $0.id == obj.id } })
            }
        }
    }

    // MARK: - Builders

    @ViewBuilder
    private func primaryArea(_ label: String, hint: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
            TextField(hint, text: text, axis: .vertical)
                .lineLimit(2 ... 5)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
    }

    @ViewBuilder
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(8)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// One object card: its description (always shown) plus the rest of the object
/// schema behind the shared "Add field" menu.
struct FiboObjectCard: View {
    @Binding var object: FiboObject
    let onDelete: () -> Void

    // description is the primary field; the group covers everything after it.
    private var restSchema: [(key: String, label: String, path: WritableKeyPath<FiboObject, String>)] {
        Array(FiboObject.schema.dropFirst())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Object description", text: $object.description)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                Button(action: onDelete) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Remove object")
            }
            FiboFieldGroup(title: nil, schema: restSchema, root: $object)
        }
        .padding(8)
        .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 8))
    }
}
