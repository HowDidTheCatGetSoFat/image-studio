import SwiftUI

/// The empty state of an image well: a generous dashed target that says an image
/// can be dropped on it, and browses on click.
///
/// Every well in the app already accepted drops (both an in-app gallery drag, which
/// arrives as a path `String`, and a Finder drag, which arrives as a `public.file-url`),
/// but the empty state was a single small "Choose Image…" button — roughly a 30 pt
/// strip with nothing indicating a drop would work, so the feature was invisible and
/// easy to miss. The drop modifiers stay on the owning view; this only draws the
/// target, so the drop area grows to the whole zone.
struct ImageDropZone: View {
    var title: String = "Drop an image here"
    var subtitle: String = "or click to browse"
    var systemImage: String = "photo.badge.plus"
    /// Mirrors the owner's drop-target state so the zone can highlight itself.
    var isTargeted: Bool = false
    var onBrowse: () -> Void
    /// Whether the clipboard currently holds an image; drives the Paste button.
    /// Kept as a Bool + plain closure rather than an optional closure because a
    /// `cond ? someMethod : nil` argument sends the type checker into
    /// "failed to produce diagnostic for expression" inside these view builders.
    var canPaste: Bool = false
    var onPaste: () -> Void = {}

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text(title)
                .font(.caption).fontWeight(.medium)
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            if canPaste {
                Button(action: onPaste) {
                    Label("Paste from clipboard", systemImage: "doc.on.clipboard")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
                .accessibilityLabel("Paste image from clipboard")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(isTargeted ? 0.08 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
        )
        // The whole zone is the click/drop target, not just the labels.
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture(perform: onBrowse)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityHint("Drop an image here, or activate to browse")
        .accessibilityAddTraits(.isButton)
    }
}
