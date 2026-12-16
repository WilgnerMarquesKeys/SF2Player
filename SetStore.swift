import Foundation

/// Um "set": uma performance salva com nome, tonalidade e até 4 variações.
struct SetFile: Codable {
    var name: String
    var key: String
    var variations: [PerformanceState?]
    var active: Int

    static func new(name: String = "Novo set") -> SetFile {
        return SetFile(name: name, key: "C", variations: [nil, nil, nil, nil], active: 0)
    }
}

/// Sets ficam em ~/Library/Application Support/CeuNaTerra/Sets (um arquivo .ceuset por set).
enum SetStore {

    static func folder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("CeuNaTerra", isDirectory: true)
            .appendingPathComponent("Sets", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func fileName(for name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = name.components(separatedBy: forbidden).joined(separator: "-")
        return cleaned.trimmingCharacters(in: .whitespaces) + ".ceuset"
    }

    private static func url(for name: String) -> URL {
        return folder().appendingPathComponent(fileName(for: name))
    }

    static func exists(_ name: String) -> Bool {
        return FileManager.default.fileExists(atPath: url(for: name).path)
    }

    /// Nomes dos sets salvos, em ordem alfabética.
    static func names() -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: nil) else { return [] }
        let names = files.filter { $0.pathExtension == "ceuset" }
            .map { $0.deletingPathExtension().lastPathComponent }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func load(_ name: String) -> SetFile? {
        guard let data = try? Data(contentsOf: url(for: name)) else { return nil }
        return try? JSONDecoder().decode(SetFile.self, from: data)
    }

    static func save(_ set: SetFile) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(set)
        try data.write(to: url(for: set.name), options: .atomic)
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: url(for: name))
    }
}
