// SPDX-License-Identifier: Apache-2.0
import Cocoa

private let copiedFileCacheLock = NSLock()
private var copiedFileCache: (board: ObjectIdentifier, generation: Int, result: (ext: String, url: URL, data: Data)?)?

private func copiedChemicalFile(on board: NSPasteboard, generation: Int) -> (ext: String, url: URL, data: Data)? {
    let boardID = ObjectIdentifier(board)
    copiedFileCacheLock.lock()
    if let cached = copiedFileCache, cached.board == boardID, cached.generation == generation {
        copiedFileCacheLock.unlock()
        return cached.result
    }
    copiedFileCacheLock.unlock()

    func store(_ value: (ext: String, url: URL, data: Data)?) -> (ext: String, url: URL, data: Data)? {
        copiedFileCacheLock.lock()
        copiedFileCache = (boardID, generation, value)
        copiedFileCacheLock.unlock()
        return value
    }

    let items = board.pasteboardItems ?? []
    var candidateURL: URL? = nil
    if items.count == 1, let raw = items[0].string(forType: .fileURL), let parsed = URL(string: raw), parsed.isFileURL {
        candidateURL = parsed.standardizedFileURL
    } else if items.count <= 1,
              let paths = board.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String],
              paths.count == 1 {
        candidateURL = URL(fileURLWithPath: paths[0]).standardizedFileURL
    }
    guard let url = candidateURL else { return store(nil) }
    let ext = url.pathExtension.lowercased()
    guard ext == "cdx" || ext == "cdxml" else { return store(nil) }
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
          values.isRegularFile == true,
          let size = values.fileSize, size > 0, size <= 8 * 1024 * 1024,
          let data = try? Data(contentsOf: url) else { return store(nil) }
    if ext == "cdx" {
        guard data.count >= 30, data.starts(with: Data("VjCD0100".utf8)) else { return store(nil) }
        return store(("cdx", url, data))
    }
    guard let text = String(data: data, encoding: .utf8), text.range(of: "<CDXML", options: .caseInsensitive) != nil else { return store(nil) }
    return store(("cdxml", url, data))
}

private let clipboardCacheLock = NSLock()
private var clipboardCache: (board: ObjectIdentifier, generation: Int, result: (String, Data, Int)?)?

func chemicalClipboard(_ board: NSPasteboard = .general) -> (String, Data, Int)? {
    let generation = board.changeCount
    let boardID = ObjectIdentifier(board)
    clipboardCacheLock.lock()
    if let cached = clipboardCache, cached.board == boardID, cached.generation == generation {
        clipboardCacheLock.unlock()
        return cached.result
    }
    clipboardCacheLock.unlock()

    func store(_ value: (String, Data, Int)?) -> (String, Data, Int)? {
        clipboardCacheLock.lock()
        clipboardCache = (boardID, generation, value)
        clipboardCacheLock.unlock()
        return value
    }

    let available = Set((board.types ?? []).map(\.rawValue))
    for name in ["com.revvity.chemdraw.cdx-clipboard", "com.perkinelmer.chemdraw.cdx-clipboard", "com.cambridgesoft.chemdraw.cdx-clipboard", "CorePasteboardFlavorType 0x43444946"] where available.contains(name) {
        if let data = board.data(forType: NSPasteboard.PasteboardType(name)), data.count <= 8 * 1024 * 1024,
           data.starts(with: Data("VjCD0100".utf8)), board.changeCount == generation { return store(("cdx", data, generation)) }
    }
    for name in ["com.integle.indraw.int", "application/vnd.integle.indraw.int"] where available.contains(name) {
        if let data = board.data(forType: NSPasteboard.PasteboardType(name)), !data.isEmpty, data.count <= 8 * 1024 * 1024,
           let text = String(data: data, encoding: .utf8),
           (text.contains("INDRAW_INT_COMPRESSED") || text.contains("\"acs\"") || text.contains("InDrawENDTAG")),
           board.changeCount == generation { return store(("int", data, generation)) }
    }
    for name in ["com.microsoft.image-svg-xml", "public.svg-image"] where available.contains(name) {
        guard let data = board.data(forType: NSPasteboard.PasteboardType(name)), data.count <= 48 * 1024 * 1024,
              let svg = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #"(?:xlink:)?href\s*=\s*["']data:image/png;base64,([^"']+)"#) else { continue }
        for match in regex.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)) {
            guard let range = Range(match.range(at: 1), in: svg),
                  let png = Data(base64Encoded: String(svg[range])),
                  png.range(of: Data("ChemOffice.Source\0".utf8)) != nil else { continue }
            guard board.changeCount == generation else { return nil }
            return store(("svg", data, generation))
        }
    }
    if (available.contains(NSPasteboard.PasteboardType.fileURL.rawValue) || available.contains("NSFilenamesPboardType")),
       let file = copiedChemicalFile(on: board, generation: generation), board.changeCount == generation {
        return store((file.ext == "cdx" ? "cdx-file" : "cdxml-file", file.data, generation))
    }
    return store(nil)
}

func captureChemicalClipboard(_ directory: URL, _ item: (String, Data, Int), board: NSPasteboard = .general) throws {
    guard board.changeCount == item.2 else { throw NSError(domain: "ChemOLE Add-in for Mac", code: 4,userInfo:[NSLocalizedDescriptionKey:L("native.149")]) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    if item.0 == "svg" {
        try item.1.write(to: directory.appendingPathComponent("carrier.svg"))
    } else if item.0 == "int" {
        try item.1.write(to: directory.appendingPathComponent("source.int"))
        for pdfType in ["com.adobe.pdf", "public.pdf", "Apple PDF pasteboard type"] {
            if let pdf = board.data(forType: NSPasteboard.PasteboardType(pdfType)), pdf.starts(with: Data("%PDF-".utf8)), pdf.count <= 48 * 1024 * 1024 {
                try pdf.write(to: directory.appendingPathComponent("preview.pdf"))
                break
            }
        }
        for pngType in ["public.png", "Apple PNG pasteboard type"] {
            if let png = board.data(forType: NSPasteboard.PasteboardType(pngType)), png.starts(with: Data([137,80,78,71,13,10,26,10])), png.count <= 48 * 1024 * 1024 {
                try png.write(to: directory.appendingPathComponent("preview.png"))
                break
            }
        }
    } else if item.0 == "cdx-file" || item.0 == "cdxml-file" {
        let filename = item.0 == "cdx-file" ? "source.cdx" : "source.cdxml"
        try item.1.write(to: directory.appendingPathComponent(filename))
        if let file = copiedChemicalFile(on: board, generation: item.2) {
            try Data(file.url.path.utf8).write(to: directory.appendingPathComponent("source-path.txt"))
        }
    } else {
        // Capture only immutable chemistry on the event tap. NativeBridge exports
        // the vector preview later, away from the input callback.
        try item.1.write(to: directory.appendingPathComponent("source.cdx"))
    }
    guard board.changeCount == item.2 else { throw NSError(domain: "ChemOLE Add-in for Mac", code: 4,userInfo:[NSLocalizedDescriptionKey:L("native.149")] ) }
}

