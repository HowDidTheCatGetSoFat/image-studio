import SwiftUI

/// Field-by-field editor for a FIBO structured prompt. Every field is descriptive
/// text (FIBO places objects by phrases like "left foreground", not pixel boxes).
/// Emits canonical-order JSON via ``FiboPrompt/toJSON()`` — the warm-driver path.
struct FiboPromptEditorView: View {
    @Binding var prompt: FiboPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledArea("Short description",
                        hint: "One or two sentences summarizing the whole image.",
                        text: $prompt.shortDescription)

            objectsSection

            labeledArea("Background / setting",
                        hint: "The scene behind the subjects.",
                        text: $prompt.backgroundSetting)

            groupCard("Lighting") {
                labeledField("Conditions", text: $prompt.lightingConditions, placeholder: "warm indoor lighting")
                labeledField("Direction", text: $prompt.lightingDirection, placeholder: "front-lit and side-lit")
                labeledField("Shadows", text: $prompt.lightingShadows, placeholder: "soft, diffused shadows")
            }

            groupCard("Composition & style") {
                labeledField("Composition", text: $prompt.composition, placeholder: "centered composition")
                labeledField("Style / medium", text: $prompt.styleMedium, placeholder: "3D render, Pixar style")
                labeledField("Artistic style", text: $prompt.artisticStyle, placeholder: "whimsical, vibrant")
                labeledField("Context", text: $prompt.context, placeholder: "optional extra context")
            }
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
                Button {
                    prompt.objects.append(FiboObject())
                } label: {
                    Image(systemName: "plus").font(.caption).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Add an object")
            }
            ForEach($prompt.objects) { $obj in
                FiboObjectCard(object: $obj, onDelete: {
                    prompt.objects.removeAll { $0.id == obj.id }
                })
            }
        }
    }

    // MARK: - Reusable field builders

    @ViewBuilder
    private func labeledArea(_ label: String, hint: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
            TextField(hint, text: text, axis: .vertical)
                .lineLimit(2 ... 5)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
    }

    @ViewBuilder
    private func labeledField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption2).foregroundStyle(.secondary).frame(width: 88, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
    }

    @ViewBuilder
    private func groupCard(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
            content()
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// One object card in the FIBO structured editor.
struct FiboObjectCard: View {
    @Binding var object: FiboObject
    let onDelete: () -> Void

    @State private var expanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Object description", text: $object.description)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                Button { withAnimation { expanded.toggle() } } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(expanded ? "Fewer fields" : "More fields")
                Button(action: onDelete) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Remove object")
            }
            HStack(spacing: 6) {
                field("Location", text: $object.location, placeholder: "left foreground")
                field("Size", text: $object.relativeSize, placeholder: "medium")
            }
            if expanded {
                field("Shape & color", text: $object.shapeAndColor, placeholder: "rounded, white and pink")
                field("Texture", text: $object.texture, placeholder: "smooth")
                field("Appearance", text: $object.appearanceDetails, placeholder: "floppy ears, rosy cheeks")
                HStack(spacing: 6) {
                    field("Pose", text: $object.pose, placeholder: "standing upright")
                    field("Orientation", text: $object.orientation, placeholder: "facing forward")
                }
            }
        }
        .padding(8)
        .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            TextField(placeholder, text: text).textFieldStyle(.roundedBorder).font(.caption)
        }
    }
}
