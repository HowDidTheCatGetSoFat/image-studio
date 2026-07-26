import AppKit
import SwiftUI

/// An ordered list of reference images for the multi-image edit models.
///
/// Order is meaningful to those models — the primary subject goes first — so rows can
/// be dragged to reorder, and the drop handler resolves providers by index rather than
/// by whichever loads first. Empty, the whole area is a drop zone; once it holds
/// something the list itself is the drop target, so it shrinks to a compact Add button.
struct ReferenceImagesField: View {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    @Binding var paths: [String]
    var dropTitle: String = "Drop reference images here"

    @State private var isTargeted: Bool = false
    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ["png", "jpg", "jpeg", "webp"])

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
                    .onMove { from, to in paths.move(fromOffsets: from, toOffset: to) }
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
                        .accessibilityLabel("Paste image from clipboard")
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
            Button { paths.removeAll { $0 == path } } label: {
                Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(URL(fileURLWithPath: path).lastPathComponent)")
        }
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
            for url in urls where Self.imageExtensions.contains(url.pathExtension.lowercased()) {
                if !paths.contains(url.path) { paths.append(url.path) }
            }
            return
        }
        guard let image = NSImage(pasteboard: pb),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasted-reference-\(Int(Date().timeIntervalSince1970)).png")
        try? png.write(to: tmp)
        paths.append(tmp.path)
    }
}
