import AppKit
import SwiftUI

/// A reusable image well bound to a file path: choose (NSOpenPanel), paste from
/// the clipboard, drag-and-drop a file, preview a 48×48 thumbnail (with a
/// hover popover), and clear. Extracted from the Z-Image / Krea 2 img2img
/// sections so the ControlNet stack can reuse the exact same interaction.
///
/// The bound `path` is the ORIGINAL hint image — mflux computes every control
/// modality (canny / depth / mlsd / hed / pose) locally, so no client-side
/// preprocessing happens here.
struct HintImageWell: View {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    @Binding var path: String
    var placeholder: String = "Choose Image…"

    @State private var isDropTargeted: Bool = false
    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ["png", "jpg", "jpeg", "webp"])

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if path.isEmpty {
                emptyState
            } else {
                filledState
            }
        }
        .onAppear { clipboardMonitor.start() }
        .onDisappear { clipboardMonitor.stop() }
        .dropDestination(for: String.self, action: { paths, _ in
            guard let dropped = paths.first else { return false }
            let ext = (dropped as NSString).pathExtension.lowercased()
            guard Self.imageExtensions.contains(ext) else { return false }
            path = dropped
            return true
        }, isTargeted: { isDropTargeted = $0 })
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            providers.first?.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                guard let data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let ext = url.pathExtension.lowercased()
                guard Self.imageExtensions.contains(ext) else { return }
                DispatchQueue.main.async { self.path = url.path }
            }
            return true
        }
        .dropHighlight(isDropTargeted)
    }

    /// The default placeholder is a button label ("Choose Image…"); the drop zone
    /// wants a drop-phrased title. A caller-supplied placeholder is used verbatim.
    private var dropTitle: String {
        placeholder == "Choose Image…" ? "Drop a hint image here" : placeholder
    }

    private var emptyState: some View {
        ImageDropZone(
            title: dropTitle,
            isTargeted: isDropTargeted,
            onBrowse: browse,
            canPaste: clipboardMonitor.hasImage,
            onPaste: paste
        )
    }

    private var filledState: some View {
        HStack(spacing: 8) {
            if let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .thumbnailHoverPreview(imagePath: path)
            }
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.caption).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { path = "" } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove control image")
        }
    }

    // MARK: - Helpers

    private func paste() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { Self.imageExtensions.contains($0.pathExtension.lowercased()) }) {
            path = url.path
            return
        }
        guard let image = NSImage(pasteboard: pb) else { return }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasted-control-\(Int(Date().timeIntervalSince1970)).png")
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: tmp)
        path = tmp.path
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.allowsOtherFileTypes = true
        panel.title = "Select Control Image"
        if panel.runModal() == .OK, let url = panel.url {
            let ext = url.pathExtension.lowercased()
            if Self.imageExtensions.contains(ext) {
                path = url.path
            }
        }
    }
}
