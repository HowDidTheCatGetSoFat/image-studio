import Foundation

/// Where this build keeps its own state.
///
/// The folder used to be the literal string "MLXBits Image Studio" repeated in every
/// store, which meant any build carrying that string shared one queue, one settings
/// file and one set of installed backends with every other. It is derived from the
/// bundle now, so a fork and the app it came from can sit on the same Mac without
/// standing on each other.
///
/// A build that finds the old shared folder and no folder of its own inherits it once,
/// by moving it, which keeps multi-gigabyte backend environments where they are instead
/// of copying them.
enum AppPaths {
    /// The legacy shared location, kept only so an existing install can be adopted.
    private static let legacyFolderName = "MLXBits Image Studio"

    static let applicationSupport: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let ours = base.appendingPathComponent(folderName, isDirectory: true)
        adoptLegacyDirectoryIfNeeded(into: ours, base: base)
        try? FileManager.default.createDirectory(at: ours, withIntermediateDirectories: true)
        return ours
    }()

    /// What this build calls itself, for window titles and the default output folder.
    static var displayName: String { folderName }

    /// The bundle's display name, falling back to the identifier's last component, so a
    /// rename of either lands here without another string to keep in sync.
    private static var folderName: String {
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
            return name
        }
        if let identifier = Bundle.main.bundleIdentifier, let last = identifier.split(separator: ".").last {
            return String(last)
        }
        return legacyFolderName
    }

    private static func adoptLegacyDirectoryIfNeeded(into ours: URL, base: URL) {
        let fm = FileManager.default
        let legacy = base.appendingPathComponent(legacyFolderName, isDirectory: true)
        guard legacy.path != ours.path,
              fm.fileExists(atPath: legacy.path),
              !fm.fileExists(atPath: ours.path) else { return }
        try? fm.moveItem(at: legacy, to: ours)
    }
}
