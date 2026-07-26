import AppKit
import SwiftUI

/// An ordered list of reference images for the multi-image edit models (FLUX.2 Edit,
/// Qwen-Image Edit, Mage Flow Edit).
///
/// Order is meaningful to those models — the primary subject goes first — so each row
/// shows its position and can be moved with explicit controls; `.onMove` is inert
/// outside a `List`, and these rows live in a `VStack` inside a scrolling params
/// panel. The drop handler resolves providers by index rather than by whichever loads
/// first, so a multi-file drop keeps the order it was dropped in. Empty, the whole
/// area is a drop zone; once it holds something the list itself is the drop target,
/// so it shrinks to a compact Add button.
struct ReferenceImagesField: View {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    @Binding var paths: [String]
    var dropTitle: String = "Drop reference images here"
    /// Filename stem for images pasted as raw bitmaps, so each family's temp files
    /// stay identifiable.
    var pasteFilePrefix: String = "pasted-reference"

    @State private var isTargeted: Bool = false
    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ReferenceImagesField.imageExtensions)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !paths.isEmpty {
                HStack(spacing: 4) {
                    Spacer()
                    Button { paths = [] } label: {
                        Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove all images")
                }
                VStack(spacing: 4) {
                    ForEach(Array(paths.enumerated()), id: \.offset) { index, path in
                        row(path: path, index: index)
                    }
                }
            }

            if paths.isEmpty {
                ImageDropZone(
                    title: dropTitle,
                    subtitle: "several can be dropped at once · or click to browse",
                    isTargeted: isTargeted,
                    onBrowse: browse,
                    canPaste: clipboardMonitor.hasImage,
                    onPaste: paste
                )
            } else {
                HStack(spacing: 6) {
                    Button { browse() } label: {
                        HStack {
                            Image(systemName: "photo.badge.plus")
                            Text("Add Image…")
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .accessibilityLabel("Add reference image")

                    if clipboardMonitor.hasImage {
                        Button { paste() } label: {
                            Image(systemName: "doc.on.clipboard")
                                .padding(.vertical, 6).padding(.horizontal, 4)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .keyboardShortcut("v", modifiers: .command)
                        .accessibilityLabel("Paste image from clipboard")
                        .help("Paste image from clipboard (⌘V)")
                    }
                }
            }
        }
        .onAppear { clipboardMonitor.start() }
        .onDisappear { clipboardMonitor.stop() }
        .imageDropTarget(extensions: Self.imageExtensions, isTargeted: $isTargeted, allowsMultiple: true) { dropped in
            for path in dropped where !paths.contains(path) { paths.append(path) }
        }
        .dropHighlight(isTargeted)
    }

    private func row(path: String, index: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.caption2).monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 14)
            if let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .thumbnailHoverPreview(imagePath: path)
            }
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.caption).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { move(from: index, by: -1) } label: {
                Image(systemName: "chevron.up").font(.caption2)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .disabled(index == 0)
            .accessibilityLabel("Move earlier")
            .help("Move earlier")
            Button { move(from: index, by: 1) } label: {
                Image(systemName: "chevron.down").font(.caption2)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .disabled(index == paths.count - 1)
            .accessibilityLabel("Move later")
            .help("Move later")
            Button { paths.remove(at: index) } label: {
                Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(URL(fileURLWithPath: path).lastPathComponent)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    private func move(from index: Int, by offset: Int) {
        let target = index + offset
        guard paths.indices.contains(index), paths.indices.contains(target) else { return }
        paths.swapAt(index, target)
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowsOtherFileTypes = true
        panel.title = "Select Reference Images"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where Self.imageExtensions.contains(url.pathExtension.lowercased()) {
            if !paths.contains(url.path) { paths.append(url.path) }
        }
    }

    private func paste() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            let valid = urls.filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
            if !valid.isEmpty {
                for url in valid where !paths.contains(url.path) { paths.append(url.path) }
                return
            }
        }
        guard let image = NSImage(pasteboard: pb),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(pasteFilePrefix)-\(Int(Date().timeIntervalSince1970)).png")
        try? png.write(to: tmp)
        paths.append(tmp.path)
    }
}
