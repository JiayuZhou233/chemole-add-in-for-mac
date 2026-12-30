// SPDX-License-Identifier: Apache-2.0
import Cocoa
import UniformTypeIdentifiers

enum ChemEditorKind: String, Codable, Equatable, CaseIterable {
    case chemdraw
    case indraw
}

enum EditorPreference: String, Codable, Equatable, CaseIterable {
    case auto
    case chemdraw
    case indraw

    private struct Stored: Codable {
        var preferredEditor: String
    }

    static func file(work: URL) -> URL {
        work.appendingPathComponent("preferences.json")
    }

    static func load(work: URL) -> EditorPreference {
        guard let data = try? Data(contentsOf: file(work: work)),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              let value = EditorPreference(rawValue: stored.preferredEditor) else { return .chemdraw }
        return value == .auto ? .chemdraw : value
    }

    func save(work: URL) throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(Stored(preferredEditor: rawValue))
        try data.write(to: Self.file(work: work), options: .atomic)
    }
}

struct ChemDrawApplication: Codable, Equatable {
    private static let publishers = ["cambridgesoft", "camsoft", "perkinelmer", "revvity"]
    private static let bundlePattern = #"(?i)^com\.(?:\#(publishers.joined(separator: "|")))\.chemdraw(?:\.\d+)*$"#
    static let inDrawBundle = "com.integle.indraw"

    let path: String
    let bundle: String
    let version: String
    let kind: ChemEditorKind

    init(path: String, bundle: String, version: String, kind: ChemEditorKind = .chemdraw) {
        self.path = path
        self.bundle = bundle
        self.version = version
        self.kind = kind
    }

    enum CodingKeys: String, CodingKey {
        case path, bundle, version, kind
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        bundle = try container.decode(String.self, forKey: .bundle)
        version = try container.decode(String.self, forKey: .version)
        if let decodedKind = try container.decodeIfPresent(ChemEditorKind.self, forKey: .kind) {
            kind = decodedKind
        } else {
            kind = bundle.caseInsensitiveCompare(Self.inDrawBundle) == .orderedSame ? .indraw : .chemdraw
        }
    }

    static func inspect(_ url: URL) -> ChemDrawApplication? {
        guard url.pathExtension.lowercased() == "app",
              let app = Bundle(url: url), let identifier = app.bundleIdentifier,
              app.executableURL.map({ FileManager.default.isExecutableFile(atPath: $0.path) }) == true else { return nil }
        // A Windows application shared by Parallels also has an .app wrapper
        // named ChemDraw. Only the native editor's publisher identifiers qualify;
        // display names also match this add-in, launchers and preview helpers.
        let kind: ChemEditorKind
        if identifier.range(of: bundlePattern, options: .regularExpression) != nil {
            kind = .chemdraw
        } else if identifier.caseInsensitiveCompare(inDrawBundle) == .orderedSame {
            kind = .indraw
        } else {
            return nil
        }
        let version = app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? app.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return ChemDrawApplication(path: url.resolvingSymlinksInPath().path, bundle: identifier, version: version, kind: kind)
    }

    static func sorted(_ applications: [ChemDrawApplication]) -> [ChemDrawApplication] {
        applications.sorted {
            if $0.kind != $1.kind { return $0.kind == .chemdraw }
            let order = $0.version.compare($1.version, options: [.numeric, .caseInsensitive])
            return order == .orderedSame ? $0.path < $1.path : order == .orderedDescending
        }
    }

    private static func registeredURLs() -> [URL] {
        let workspace = NSWorkspace.shared
        let knownApps = publishers.flatMap {
            workspace.urlsForApplications(withBundleIdentifier: "com.\($0).ChemDraw")
        } + workspace.urlsForApplications(withBundleIdentifier: inDrawBundle)
        // Native CDX handlers also cover versioned bundle IDs in custom locations.
        let documentHandlers = UTType.types(tag: "cdx", tagClass: .filenameExtension, conformingTo: nil)
            .flatMap { workspace.urlsForApplications(toOpen: $0) }
        return knownApps + documentHandlers
    }

    static func installed(kind: ChemEditorKind? = nil, roots: [URL]? = nil, registeredURLs: () -> [URL] = { ChemDrawApplication.registeredURLs() }) -> [ChemDrawApplication] {
        let fm = FileManager.default
        var paths = Set(registeredURLs().map(\.path))
        for root in roots ?? [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in files where url.pathExtension.lowercased() == "app" { paths.insert(url.path) }
        }
        var seen = Set<String>()
        let discovered = paths.compactMap { inspect(URL(fileURLWithPath: $0)) }.filter { seen.insert($0.path).inserted }
        let filtered = kind.map { wanted in discovered.filter { $0.kind == wanted } } ?? discovered
        return sorted(filtered)
    }

    static func resolve(preference: EditorPreference, requiredKind: ChemEditorKind? = nil, apps: [ChemDrawApplication]? = nil) -> ChemDrawApplication? {
        let available = apps ?? installed()
        if let requiredKind { return available.first { $0.kind == requiredKind } }
        switch preference {
        case .indraw:
            return available.first { $0.kind == .indraw } ?? available.first { $0.kind == .chemdraw }
        case .chemdraw, .auto:
            return available.first { $0.kind == .chemdraw } ?? available.first { $0.kind == .indraw }
        }
    }
}

struct ChemDrawInstallationCheck {
    private var applicationPath: String?
    private var nextRetry: TimeInterval = 0
    private var retryDelay: TimeInterval = 15

    mutating func hasInstallation(force: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                                  discover: () -> [ChemDrawApplication] = { ChemDrawApplication.installed() }) -> Bool {
        if let applicationPath {
            if ChemDrawApplication.inspect(URL(fileURLWithPath: applicationPath)) != nil { return true }
        } else if !force && now < nextRetry {
            return false
        }
        applicationPath = discover().first?.path
        nextRetry = now + retryDelay
        retryDelay = applicationPath == nil ? min(60,retryDelay * 2) : 15
        return applicationPath != nil
    }
}
