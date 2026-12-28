import Foundation

/// App-owned reference, last output UUID, and import identity survive process
/// termination. Only a filename is persisted, never a stale sandbox URL.
struct LocalStudioSession: Codable {
    var schema = 1
    var referenceFile: String
    var sourceName: String
    var referenceSHA256: String
    var outputID: String? = nil

    static func support(_ fm: FileManager = .default) throws -> URL {
        try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    static func references(_ fm: FileManager = .default) throws -> URL {
        let dir = try support(fm).appendingPathComponent("References", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func documents(_ fm: FileManager = .default) throws -> URL {
        try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    static func models(_ fm: FileManager = .default) throws -> URL {
        var dir = try documents(fm).appendingPathComponent("Models", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir
    }

    static func load() throws -> Self? {
        let url = try support().appendingPathComponent("studio-session.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let record = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard record.schema == 1,
              !record.referenceFile.contains("/"), !record.referenceFile.contains("\\"),
              UUID(uuidString: URL(fileURLWithPath: record.referenceFile).deletingPathExtension().lastPathComponent) != nil,
              record.outputID == nil || UUID(uuidString: record.outputID!) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return record
    }

    func save() throws {
        try JSONEncoder().encode(self).write(to: Self.support().appendingPathComponent("studio-session.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func outputDirectory() throws -> URL? {
        guard let outputID else { return nil }
        return try Self.documents().appendingPathComponent("Exports", isDirectory: true)
            .appendingPathComponent(outputID, isDirectory: true)
    }
}
