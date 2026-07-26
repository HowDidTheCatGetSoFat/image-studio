import AppKit

/// Writes an image pasted from the clipboard to a temporary file the params panels can
/// hand to mflux as a path.
///
/// Every well used to spell this out for itself, keyed on a whole-second timestamp: two
/// pastes inside the same second wrote to one path, so the second silently replaced the
/// first reference, and the write result was discarded, so a failure still appended a
/// path pointing at nothing. The name is unique here and a failed write returns nil.
enum PastedImage {
    /// Saves `image` as a PNG under a unique temporary path, or nil when it cannot be
    /// encoded or written.
    static func save(_ image: NSImage, prefix: String) -> String? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString).png")
        do {
            try png.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        return url.path
    }

    /// The clipboard's image as a usable path: a file URL it already points at, or a
    /// PNG written from raw bitmap data. Nil when the clipboard holds neither.
    static func path(from pasteboard: NSPasteboard, extensions: Set<String>, prefix: String) -> String? {
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], let url = urls.first(where: { extensions.contains($0.pathExtension.lowercased()) }) {
            return url.path
        }
        guard let image = NSImage(pasteboard: pasteboard) else { return nil }
        return save(image, prefix: prefix)
    }
}
