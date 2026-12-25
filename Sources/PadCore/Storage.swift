import Foundation

public enum LayoutFileError: Error, Equatable, LocalizedError {
    case tooLarge, notALayout, tooDeep, fromNewerVersion(Int), invalid(String)
    public var errorDescription: String? {
        switch self {
        case .tooLarge: "This file is larger than any Glide layout can be, so it wasn’t opened."
        case .notALayout: "This isn’t a Glide layout, or it’s damaged."
        case .tooDeep: "This file is nested too deeply to be a Glide layout."
        case .fromNewerVersion(let v): "This layout was made by a newer version of Glide (format \(v)). Update Glide to open it."
        case .invalid(let s): "This layout can’t be used: \(s)"
        }
    }
}

/// Limits applied to anything read from disk. Nothing read here is ever executed.
public enum LayoutValidator {
    public static let maximumBytes = 2_000_000, maximumDepth = 24
    public static let maximumLayouts = 200, maximumShapes = 64, maximumSamples = 8, maximumPoints = 256
    public static let maximumName = 80, maximumText = 4000

    static func checkDepth(_ d: Data) throws {
        var depth = 0, inString = false, escaped = false
        for b in d {
            if inString { if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }; continue }
            switch b {
            case 0x22: inString = true
            case 0x7B, 0x5B: depth += 1; if depth > maximumDepth { throw LayoutFileError.tooDeep }
            case 0x7D, 0x5D: depth -= 1
            default: break
            }
        }
    }
    static func clean(_ s: String, _ n: Int) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces).prefix(n).description
    }
    static func check(_ b: ActionBinding) throws {
        let p = b.params
        guard !b.id.isEmpty, b.id.count <= 64 else { throw LayoutFileError.invalid("an action has no valid identifier.") }
        for s in [p.text, p.path, p.url, p.bundleID, p.name, p.key?.key].compactMap({ $0 }) where s.count > maximumText { throw LayoutFileError.invalid("a text value is too long.") }
        if let v = p.value, !v.isFinite { throw LayoutFileError.invalid("a level is not a number.") }
    }
    /// Checks hard limits and repairs what can be repaired safely.
    public static func validate(_ l0: PadLayout) throws -> PadLayout {
        var l = l0
        l.name = clean(l.name, maximumName)
        if l.name.isEmpty { l.name = "Untitled" }
        guard (1...8).contains(l.buttons.count) else { throw LayoutFileError.invalid("it has \(l.buttons.count) buttons. One to eight are allowed.") }
        guard l.shapes.count <= maximumShapes else { throw LayoutFileError.invalid("it has too many shapes.") }
        guard (l.appBundleID?.count ?? 0) <= 255 else { throw LayoutFileError.invalid("the app identifier is too long.") }
        l.geometry = l.geometry.clamped
        for (_, b) in l.allBindings { try check(b) }
        for i in l.buttons.indices {
            let w = l.buttons[i].weight
            l.buttons[i].weight = w.isFinite && w > 0 ? min(max(w, 0.05), 20) : 1
            l.buttons[i].title = l.buttons[i].title.map { clean($0, 40) }
            l.buttons[i].symbol = l.buttons[i].symbol.map { clean($0, 80) }
        }
        for r in RailID.allCases {
            let s = l[rail: r].sensitivity
            l[rail: r].sensitivity = s.isFinite ? min(max(s, 0.25), 4) : 1
            l[rail: r].startArea = l[rail: r].startArea.flatMap { $0.isFinite && $0 < 1 ? max($0, 0.25) : nil }
            l[rail: r].stepDistance = l[rail: r].stepDistance.map { $0.isFinite ? min(max($0, 0.05), 1) : 0.2 }
        }
        for i in l.shapes.indices {
            l.shapes[i].name = clean(l.shapes[i].name, maximumName)
            guard l.shapes[i].samples.count <= maximumSamples else { throw LayoutFileError.invalid("a shape has too many examples.") }
            for s in l.shapes[i].samples where s.count > maximumPoints || s.contains(where: { !$0.isFinite || abs($0.x) > 1000 || abs($0.y) > 1000 }) {
                throw LayoutFileError.invalid("a shape contains bad points.")
            }
            l.shapes[i].samples.removeAll { StrokeForm(exemplar: $0) == nil }
        }
        // Repeated identifiers would make two rows edit each other.
        if Set(l.buttons.map(\.id)).count != l.buttons.count || Set(l.shapes.map(\.id)).count != l.shapes.count {
            let id = l.id; l = l.reidentified(); l.id = id
        }
        return l
    }
}

public struct LayoutFile: Codable {
    public static let fileExtension = "glidelayout", formatName = "glide-layout"
    public var format: String, schemaVersion: Int, layout: PadLayout
    public static func encode(_ l: PadLayout) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(LayoutFile(format: formatName, schemaVersion: PadLibrary.currentVersion, layout: l))
    }
    public static func decode(_ d: Data) throws -> PadLayout {
        guard d.count <= LayoutValidator.maximumBytes else { throw LayoutFileError.tooLarge }
        try LayoutValidator.checkDepth(d)
        struct Header: Decodable { var format: String?, schemaVersion: Int? }
        guard let h = try? JSONDecoder().decode(Header.self, from: d), h.format == formatName, let v = h.schemaVersion, v >= 1 else { throw LayoutFileError.notALayout }
        guard v <= PadLibrary.currentVersion else { throw LayoutFileError.fromNewerVersion(v) }
        guard let f = try? JSONDecoder().decode(LayoutFile.self, from: d) else { throw LayoutFileError.notALayout }
        return try LayoutValidator.validate(f.layout)
    }
    /// What the owner should know before sharing or accepting a layout.
    public static func sensitiveItems(in l: PadLayout) -> [String] {
        l.allBindings.compactMap { place, b in
            switch b.id {
            case "typeText": "\(place) types: “\((b.params.text ?? "").prefix(60))”"
            case "openFile", "openFolder": "\(place) opens a path on this Mac: \(b.params.path ?? "")"
            case "openURL": "\(place) opens \(b.params.url ?? "a link")"
            case "runShortcut": "\(place) runs the shortcut “\(b.params.name ?? "")”"
            case "lockScreen", "sleepDisplay": "\(place): \(ActionCatalog.title(for: b))"
            default: ActionCatalog.spec(b.id) == nil ? "\(place) uses an action this version doesn’t know (\(b.id)). It is kept but does nothing." : nil
            }
        }
    }
}

/// Versioned library with atomic writes and a backup.
public final class LibraryStore {
    public enum LoadResult: Equatable { case fresh, loaded, migrated(from: Int), recoveredFromBackup(URL), reset(URL), newerVersion(URL) }
    public let folder: URL
    public var file: URL { folder.appendingPathComponent("Layouts.json") }
    public var backup: URL { folder.appendingPathComponent("Layouts.backup.json") }
    private var lastBackup = Date.distantPast
    public init(folder: URL) { self.folder = folder }
    public static var standardFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Glide", isDirectory: true)
    }

    public static func encode(_ l: PadLibrary) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(l)
    }
    /// Returns the decoded library and the version it was written with.
    public static func decode(_ d: Data) throws -> (PadLibrary, Int) {
        guard d.count <= LayoutValidator.maximumBytes * 8 else { throw LayoutFileError.tooLarge }
        try LayoutValidator.checkDepth(d)
        guard var j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw LayoutFileError.notALayout }
        let v = j["schemaVersion"] as? Int ?? 0
        guard v <= PadLibrary.currentVersion else { throw LayoutFileError.fromNewerVersion(v) }
        var data = d
        if v < PadLibrary.currentVersion {
            j = migrate(j, from: v)
            data = try JSONSerialization.data(withJSONObject: j)
        }
        guard var lib = try? JSONDecoder().decode(PadLibrary.self, from: data), (1...LayoutValidator.maximumLayouts).contains(lib.layouts.count) else { throw LayoutFileError.notALayout }
        lib.layouts = try lib.layouts.map(LayoutValidator.validate)
        lib.layouts[0].appBundleID = nil; lib.layouts[0].enabled = true
        var seen = Set<UUID>()
        lib.layouts = lib.layouts.map { seen.insert($0.id).inserted ? $0 : $0.reidentified() }
        return (lib, v)
    }
    /// Version 0 was the development format without geometry, drawing or template fields.
    static func migrate(_ j: [String: Any], from v: Int) -> [String: Any] {
        var j = j
        if v < 1 {
            j["layouts"] = (j["layouts"] as? [[String: Any]] ?? []).map { l in
                var l = l
                if l["geometry"] == nil { l["geometry"] = ["top": 0.16, "side": 0.10, "bottom": 0.12] }
                for k in ["enabled", "topEnabled", "drawEnabled"] where l[k] == nil { l[k] = true }
                if l["shapes"] == nil { l["shapes"] = [Any]() }
                return l
            }
            j["schemaVersion"] = 1
        }
        return j
    }

    public func load() -> (PadLibrary, LoadResult) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else {
            if let d = try? Data(contentsOf: backup), let (l, _) = try? Self.decode(d) { return (l, .recoveredFromBackup(backup)) }
            return (.factory, .fresh)
        }
        do {
            let (l, v) = try Self.decode(Data(contentsOf: file))
            if v < PadLibrary.currentVersion { _ = keepAside("v\(v)") ; return (l, .migrated(from: v)) }
            return (l, .loaded)
        } catch {
            if case LayoutFileError.fromNewerVersion? = error as? LayoutFileError { return (.factory, .newerVersion(keepAside("newer"))) }
            let kept = keepAside("damaged")
            if let d = try? Data(contentsOf: backup), let (l, _) = try? Self.decode(d) { return (l, .recoveredFromBackup(kept)) }
            return (.factory, .reset(kept))
        }
    }
    /// The unreadable original always survives next to the new file.
    private func keepAside(_ tag: String) -> URL {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        var url = folder.appendingPathComponent("Layouts.\(tag)-\(f.string(from: Date())).json"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("Layouts.\(tag)-\(f.string(from: Date()))-\(n).json"); n += 1 }
        try? FileManager.default.copyItem(at: file, to: url)
        return url
    }
    public func save(_ l: PadLibrary) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if Date().timeIntervalSince(lastBackup) > 60, let d = try? Data(contentsOf: file), (try? Self.decode(d)) != nil {
            try? d.write(to: backup, options: .atomic); lastBackup = Date()
        }
        try Self.encode(l).write(to: file, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
