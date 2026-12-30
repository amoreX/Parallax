import AppKit

// Each committed session refers to one immutable local photo. A nil identifier
// denotes the bundled sample. Only the small JSON file changes during edits.
struct Session: Codable, Equatable {
    let image: UUID?
    let name: String
    let gain: Double
    let prism: Double
    let fit: Bool
    let camera: Bool
    let reverse: Bool
    let paused: Bool
    let position: SIMD3<Float>
    let wallpaper: Bool
    let span: Bool
}

struct SceneStore {
    let folder: URL
    static let standard = SceneStore(folder:URL.applicationSupportDirectory.appendingPathComponent("Parallax"))
    private var settings: URL { folder.appendingPathComponent("Session.json") }
    func photo(_ id:UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".image") }
    private func prepare() throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,
                                                 attributes:[.posixPermissions:0o700])
    }
    func read() throws -> Session? {
        guard FileManager.default.fileExists(atPath:settings.path) else { return nil }
        return try JSONDecoder().decode(Session.self,from:Data(contentsOf:settings))
    }
    func write(_ session:Session) throws {
        try prepare()
        let previous = try? read()
        guard previous != session else { return }
        try JSONEncoder().encode(session).write(to:settings,options:.atomic)
        if let old = previous?.image, old != session.image { discard(old) }
    }
    func stage(_ id:UUID, from url:URL) throws {
        try prepare()
        try FileManager.default.copyItem(at:url,to:photo(id))
    }
    func stage(_ id:UUID, from image:CGImage) throws {
        try prepare()
        guard let data = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
        else { throw Problem.message("Couldn’t keep a local copy of the pasted image.") }
        try data.write(to:photo(id),options:.atomic)
    }
    func discard(_ id:UUID) { try? FileManager.default.removeItem(at:photo(id)) }
}
