import Foundation

/// The Xcode `.xip` files macOS environments use. The app and the CLI put a copy in Homerun's own
/// folder, because the background agent may not read the person's Downloads without a prompt.
public enum XcodeArchive {
    /// Copies `path` into `folder` (on APFS a clone, which takes no space) and returns the copy.
    public static func adopt(_ path: String, into folder: URL) throws -> String {
        let source = URL(fileURLWithPath: path).standardizedFileURL
        guard source.pathExtension == "xip" else { throw HomerunError.invalidConfiguration("\(path) is not an Xcode .xip file") }
        let copy = folder.standardizedFileURL.appendingPathComponent(source.lastPathComponent)
        if copy.path == source.path { return copy.path }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent("\(UUID().uuidString).part")
        do {
            try fm.copyItem(at: source, to: temporary)
            try? fm.removeItem(at: copy)
            try fm.moveItem(at: temporary, to: copy)
        } catch {
            try? fm.removeItem(at: temporary)
            throw HomerunError.host("cannot copy \(path): \(error.localizedDescription)")
        }
        return copy.path
    }

    /// The archives in `folder` that no environment uses, or last built with.
    public static func unused(in folder: URL, environments: [RunnerEnvironment]) -> [String] {
        let used = Set(environments.flatMap { [$0.recipe?.macOS?.xcode, $0.built?.recipe.macOS?.xcode] }.compactMap { $0 })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".xip") }.map { folder.appendingPathComponent($0).path }.filter { !used.contains($0) }.sorted()
    }
}
