// SPDX-License-Identifier: Apache-2.0
import Cocoa
import CoreText
import CryptoKit
import zlib

struct ChemOfficeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
let maxSourceBytes = 8 * 1024 * 1024
let maxCarrierBytes = 48 * 1024 * 1024
let sourceKey = "ChemOffice.Source"

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw ChemOfficeError(message) }
}
func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
func xml(_ data: Data, preserveWhitespace: Bool = false) throws -> XMLDocument {
    try require(data.count <= maxCarrierBytes, L("native.150"))
    try require(data.range(of: Data("<!ENTITY".utf8)) == nil, L("native.151"))
    let options: XMLNode.Options = preserveWhitespace ? [.nodeLoadExternalEntitiesNever,.nodePreserveWhitespace] : [.nodeLoadExternalEntitiesNever]
    let document = try XMLDocument(data:data,options:options)
    document.dtd = nil
    return document
}
func nodes(_ node: XMLNode, _ path: String) throws -> [XMLElement] { try node.nodes(forXPath: path).compactMap { $0 as? XMLElement } }
func attribute(_ element: XMLElement, _ name: String) -> String { element.attribute(forName: name)?.stringValue ?? "" }
func localAttribute(_ element: XMLElement, _ name: String) -> String {
    element.attributes?.first { $0.localName == name }?.stringValue ?? ""
}
func element(_ name: String, _ attributes: [String:String]) -> XMLElement {
    let result = XMLElement(name: name)
    for (key, value) in attributes { result.addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode) }
    return result
}
func inflateData(_ data: Data, limit: Int, raw: Bool = false) throws -> Data {
    var stream = z_stream()
    try require(inflateInit2_(&stream, raw ? -MAX_WBITS : MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK, L("native.152"))
    defer { inflateEnd(&stream) }
    var output = Data(count: limit + 1)
    let status = data.withUnsafeBytes { input in output.withUnsafeMutableBytes { buffer in
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
        stream.avail_in = uInt(data.count)
        stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
        stream.avail_out = uInt(limit + 1)
        return inflate(&stream, Z_FINISH)
    }}
    try require(status == Z_STREAM_END && stream.total_out <= limit && stream.avail_in == 0, L("native.153"))
    output.count = Int(stream.total_out)
    return output
}
func inflateGzipData(_ data: Data, limit: Int) throws -> Data {
    var stream = z_stream()
    try require(inflateInit2_(&stream, MAX_WBITS + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK, L("native.152"))
    defer { inflateEnd(&stream) }
    var output = Data(count: limit + 1)
    let status = data.withUnsafeBytes { input in output.withUnsafeMutableBytes { buffer in
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
        stream.avail_in = uInt(data.count)
        stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
        stream.avail_out = uInt(limit + 1)
        return inflate(&stream, Z_FINISH)
    }}
    try require(status == Z_STREAM_END && stream.total_out <= limit && stream.avail_in == 0, L("native.153"))
    output.count = Int(stream.total_out)
    return output
}
func canonicalInDrawInt(_ source: Data) -> Data? {
    guard isInDrawIntSource(source), var text = String(data: source, encoding: .utf8) else { return nil }
    if text.hasPrefix("\u{feff}") { text.removeFirst() }
    while text.last == "\0" { text.removeLast() }
    if text.hasPrefix("INDRAW_INT_COMPRESSED\n") || text.hasPrefix("INDRAW_INT_COMPRESSED\r\n") {
        guard let nl = text.firstIndex(of: "\n") else { return nil }
        let b64 = String(text[text.index(after: nl)...]).filter { !$0.isWhitespace }
        guard let gz = Data(base64Encoded: b64),
              let raw = try? inflateGzipData(gz, limit: maxSourceBytes),
              let decoded = String(data: raw, encoding: .utf8) else { return nil }
        text = decoded
    }
    // Strip per-save volatile session/timestamp fields so an untouched save compares equal.
    if let tabRe = try? NSRegularExpression(pattern: #""tabId"\s*:\s*"[^"]*""#) {
        text = tabRe.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: #""tabId":"""#)
    }
    if let tsRe = try? NSRegularExpression(pattern: #"InDraw \d{10}2D"#) {
        text = tsRe.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "InDraw 00000000002D")
    }
    return Data(text.utf8)
}
func deflateData(_ data: Data) throws -> Data {
    var size = compressBound(uLong(data.count)), output = Data(count: Int(compressBound(uLong(data.count))))
    let status = data.withUnsafeBytes { input in output.withUnsafeMutableBytes { buffer in
        compress2(buffer.bindMemory(to: Bytef.self).baseAddress, &size, input.bindMemory(to: Bytef.self).baseAddress, uLong(data.count), Z_DEFAULT_COMPRESSION)
    }}
    try require(status == Z_OK, L("native.154"))
    output.count = Int(size); return output
}
func isInDrawIntSource(_ source: Data) -> Bool {
    guard !source.isEmpty && source.count <= maxSourceBytes,
          let raw = String(data: source, encoding: .utf8) else { return false }
    var text = raw
    if text.hasPrefix("\u{feff}") { text.removeFirst() }
    while text.last == "\0" { text.removeLast() }
    if text.hasPrefix("INDRAW_INT_COMPRESSED\n") || text.hasPrefix("INDRAW_INT_COMPRESSED\r\n") { return true }
    return text.contains("\"acs\"") || text.contains("InDrawENDTAG")
}
func sourceExtension(_ source: Data) -> String {
    if source.starts(with: Data("VjCD0100".utf8)) { return "cdx" }
    if isInDrawIntSource(source) { return "int" }
    return "cdxml"
}
func validateSource(_ source: Data) throws {
    try require(!source.isEmpty && source.count <= maxSourceBytes, L("native.155"))
    if source.starts(with: Data("VjCD0100".utf8)) && source.count >= 30 { return }
    if isInDrawIntSource(source) { return }
    try require(try xml(source).rootElement()?.name == "CDXML", L("native.156"))
}
func normalizeCDXHeader(_ source: Data) -> Data {
    guard source.starts(with: Data("VjCD0100".utf8)), source.count >= 28 else { return source }
    var normalized = source
    if normalized[8..<12] == Data([0, 0, 0, 0]) {
        normalized.replaceSubrange(8..<12, with: Data([0x04, 0x03, 0x02, 0x01]))
    }
    // InDraw writes 16 reserved zero bytes before kCDXObj_Document (0x8000) instead
    // of the standard 10 bytes, placing 0x8000 at offset 28 instead of 22.
    if normalized.count >= 34,
       normalized[22..<28] == Data([0, 0, 0, 0, 0, 0]),
       normalized[28] == 0x00, normalized[29] == 0x80 {
        normalized.removeSubrange(22..<28)
    }
    return normalized
}
private func isInDrawBondArtifact(lineWidth: Double?, bondLength: Double?, boldWidth: Double?, hashSpacing: Double?, bondSpacing: Double?) -> Bool {
    guard let lw = lineWidth, lw >= 0.74, lw <= 0.79 else { return false }
    if let bl = bondLength, bl >= 20.5, bl <= 21.5 { return true }
    if let bw = boldWidth, bw >= 2.7, bw <= 2.9 { return true }
    if let bs = bondSpacing, bs >= 11.5, bs <= 12.5 { return true }
    if let hs = hashSpacing, hs >= 1.84, hs <= 1.94 { return true }
    return false
}
private func stripInDrawCDXBondArtifacts(_ source: Data) -> Data {
    guard source.starts(with: Data("VjCD0100".utf8)), source.count >= 30 else { return source }
    var offset = 22
    var objects = [Int]()
    var currentBondProps = [(tag: Int, range: Range<Int>, value: Double)]()
    var removeRanges = [Range<Int>]()
    func flushBond() {
        var lw: Double?, bl: Double?, bw: Double?, hs: Double?, bs: Double?
        for prop in currentBondProps {
            switch prop.tag {
            case 0x0807: lw = prop.value
            case 0x0805: bl = prop.value
            case 0x0806: bw = prop.value
            case 0x0809: hs = prop.value
            case 0x0804: bs = prop.value
            default: break
            }
        }
        if isInDrawBondArtifact(lineWidth: lw, bondLength: bl, boldWidth: bw, hashSpacing: hs, bondSpacing: bs) {
            for prop in currentBondProps {
                let keepRemoval: Bool
                switch prop.tag {
                case 0x0807: keepRemoval = prop.value >= 0.74 && prop.value <= 0.79
                case 0x0805: keepRemoval = prop.value >= 20.5 && prop.value <= 21.5
                case 0x0806: keepRemoval = prop.value >= 2.7 && prop.value <= 2.9
                case 0x0809: keepRemoval = prop.value >= 1.84 && prop.value <= 1.94
                case 0x0804: keepRemoval = prop.value >= 11.5 && prop.value <= 12.5
                default: keepRemoval = false
                }
                if keepRemoval { removeRanges.append(prop.range) }
            }
        }
        currentBondProps.removeAll()
    }
    while offset + 2 <= source.count {
        let start = offset
        let tag = Int(source[offset]) | (Int(source[offset + 1]) << 8); offset += 2
        if tag == 0 {
            guard !objects.isEmpty else { return source }
            let closed = objects.removeLast()
            if closed == 0x8005 { flushBond() }
            if objects.isEmpty { break }
        } else if tag & 0x8000 != 0 {
            guard offset + 4 <= source.count else { return source }
            offset += 4
            objects.append(tag)
            if tag == 0x8005 { currentBondProps.removeAll() }
        } else {
            guard offset + 2 <= source.count else { return source }
            var length = Int(source[offset]) | (Int(source[offset + 1]) << 8); offset += 2
            if length == 0xffff {
                guard offset + 4 <= source.count else { return source }
                length = Int(source[offset]) | (Int(source[offset + 1]) << 8) | (Int(source[offset + 2]) << 16) | (Int(source[offset + 3]) << 24)
                offset += 4
            }
            guard length >= 0 && offset + length <= source.count else { return source }
            if objects.last == 0x8005 {
                let end = offset + length
                if [0x0805, 0x0806, 0x0807, 0x0809].contains(tag) && length == 4 {
                    let bits = UInt32(source[offset]) | (UInt32(source[offset + 1]) << 8) | (UInt32(source[offset + 2]) << 16) | (UInt32(source[offset + 3]) << 24)
                    let value = Double(Int32(bitPattern: bits)) / 65536.0
                    currentBondProps.append((tag, start..<end, value))
                } else if tag == 0x0804 && length == 2 {
                    let bits = UInt16(source[offset]) | (UInt16(source[offset + 1]) << 8)
                    let value = Double(Int16(bitPattern: bits)) / 10.0
                    currentBondProps.append((tag, start..<end, value))
                }
            }
            offset += length
        }
    }
    guard objects.isEmpty, !removeRanges.isEmpty else { return source }
    var cleaned = source
    for range in removeRanges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
        cleaned.removeSubrange(range)
    }
    return (try? validateSource(cleaned)) != nil ? cleaned : source
}
private func sanitizeInDrawCDXML(_ source: Data, original: Data?) -> Data {
    guard let doc = try? xml(source, preserveWhitespace: true),
          let root = doc.rootElement(), root.name == "CDXML" else { return source }
    var modified = false
    if let bonds = try? nodes(doc, "//b") {
        for bond in bonds {
            let lw = Double(attribute(bond, "LineWidth"))
            let bl = Double(attribute(bond, "BondLength"))
            let bw = Double(attribute(bond, "BoldWidth"))
            let hs = Double(attribute(bond, "HashSpacing"))
            let bs = Double(attribute(bond, "BondSpacing"))
            guard isInDrawBondArtifact(lineWidth: lw, bondLength: bl, boldWidth: bw, hashSpacing: hs, bondSpacing: bs) else { continue }
            if let v = lw, v >= 0.74, v <= 0.79 { bond.removeAttribute(forName: "LineWidth"); modified = true }
            if let v = bl, v >= 20.5, v <= 21.5 { bond.removeAttribute(forName: "BondLength"); modified = true }
            if let v = bw, v >= 2.7, v <= 2.9 { bond.removeAttribute(forName: "BoldWidth"); modified = true }
            if let v = hs, v >= 1.84, v <= 1.94 { bond.removeAttribute(forName: "HashSpacing"); modified = true }
            if let v = bs, v >= 11.5, v <= 12.5 { bond.removeAttribute(forName: "BondSpacing"); modified = true }
        }
    }
    // InDraw drops LabelFont/LabelSize and replaces the fonttable with a single
    // Times New Roman entry when exporting CDXML. Restore the original document's
    // font defaults so atom labels keep their ChemDraw typography.
    if attribute(root, "LabelFont").isEmpty,
       let original, let origSettings = try? ChemDrawSourceSettings(original),
       let fonts = try? nodes(root, "./fonttable/font"), fonts.count == 1,
       attribute(fonts[0], "name").lowercased() == "times new roman",
       let origFont = origSettings.fonts["label font"], !origFont.isEmpty {
        let fontID = attribute(fonts[0], "id").isEmpty ? "4" : attribute(fonts[0], "id")
        fonts[0].removeAttribute(forName: "name")
        fonts[0].addAttribute(XMLNode.attribute(withName: "name", stringValue: origFont) as! XMLNode)
        root.addAttribute(XMLNode.attribute(withName: "LabelFont", stringValue: fontID) as! XMLNode)
        if attribute(root, "CaptionFont").isEmpty {
            root.addAttribute(XMLNode.attribute(withName: "CaptionFont", stringValue: fontID) as! XMLNode)
        }
        if attribute(root, "LabelSize").isEmpty, let sizeTwips = origSettings.numbers["label size"], sizeTwips > 0 {
            let pt = Double(sizeTwips) / 20.0
            let formatted = pt.rounded() == pt ? String(Int(pt)) : String(pt)
            root.addAttribute(XMLNode.attribute(withName: "LabelSize", stringValue: formatted) as! XMLNode)
            if attribute(root, "CaptionSize").isEmpty {
                root.addAttribute(XMLNode.attribute(withName: "CaptionSize", stringValue: formatted) as! XMLNode)
            }
        }
        modified = true
    }
    guard modified else { return source }
    let cleaned = doc.xmlData
    return (try? validateSource(cleaned)) != nil ? cleaned : source
}
func sanitizeInDrawSavedSource(_ source: Data, original: Data? = nil) -> Data {
    if source.starts(with: Data("VjCD0100".utf8)) {
        return stripInDrawCDXBondArtifacts(normalizeCDXHeader(source))
    }
    if isInDrawIntSource(source) { return source }
    return sanitizeInDrawCDXML(source, original: original)
}
func chemDrawNaturalWidth(_ source: Data) -> Double? {
    if let bounds = (try? ChemDrawSourceSettings(source))?.drawingBounds,
       bounds.width.isFinite, bounds.width > 0 {
        return bounds.width + 4.0
    }
    if source.starts(with: Data("VjCD0100".utf8)) {
        let normalized = normalizeCDXHeader(source)
        var offset = 22, objects = [Int]()
        var minX = Double.infinity, maxX = -Double.infinity
        while offset + 2 <= normalized.count {
            let tag = Int(normalized[offset]) | (Int(normalized[offset + 1]) << 8); offset += 2
            if tag == 0 {
                if objects.isEmpty { break }
                objects.removeLast(); if objects.isEmpty { break }
            } else if tag & 0x8000 != 0 {
                guard offset + 4 <= normalized.count else { break }
                offset += 4; objects.append(tag)
            } else {
                guard offset + 2 <= normalized.count else { break }
                var length = Int(normalized[offset]) | (Int(normalized[offset + 1]) << 8); offset += 2
                if length == 0xffff {
                    guard offset + 4 <= normalized.count else { break }
                    length = Int(normalized[offset]) | (Int(normalized[offset + 1]) << 8) | (Int(normalized[offset + 2]) << 16) | (Int(normalized[offset + 3]) << 24)
                    offset += 4
                }
                guard length >= 0 && offset + length <= normalized.count else { break }
                if objects.last != 0x8001 {
                    func coord(_ at: Int) -> Double {
                        let bits = UInt32(normalized[at]) | (UInt32(normalized[at + 1]) << 8) | (UInt32(normalized[at + 2]) << 16) | (UInt32(normalized[at + 3]) << 24)
                        return Double(Int32(bitPattern: bits)) / 65536.0
                    }
                    if tag == 0x0200 && length == 8 {
                        let x = coord(offset + 4)
                        if x.isFinite { minX = min(minX, x); maxX = max(maxX, x) }
                    } else if tag == 0x0204 && length == 16 {
                        let left = coord(offset + 4), right = coord(offset + 12)
                        if left.isFinite && right.isFinite { minX = min(minX, min(left, right)); maxX = max(maxX, max(left, right)) }
                    }
                }
                offset += length
            }
        }
        if minX.isFinite && maxX.isFinite && maxX > minX { return (maxX - minX) + 4.0 }
        return nil
    }
    if let doc = try? xml(source), let elements = try? nodes(doc, "//*") {
        var minX = Double.infinity, maxX = -Double.infinity
        for node in elements where node.name != "page" {
            let box = attribute(node, "BoundingBox").split(separator: " ").compactMap { Double($0) }
            if box.count == 4 { minX = min(minX, min(box[0], box[2])); maxX = max(maxX, max(box[0], box[2])) }
            let p = attribute(node, "p").split(separator: " ").compactMap { Double($0) }
            if p.count == 2 { minX = min(minX, p[0]); maxX = max(maxX, p[0]) }
        }
        if minX.isFinite && maxX.isFinite && maxX > minX { return (maxX - minX) + 4.0 }
    }
    return nil
}
func inDrawNaturalWidth(_ source: Data) -> Double? {
    guard isInDrawIntSource(source), var text = String(data: source, encoding: .utf8) else { return nil }
    if text.hasPrefix("\u{feff}") { text.removeFirst() }
    while text.last == "\0" { text.removeLast() }
    if text.hasPrefix("INDRAW_INT_COMPRESSED\n") || text.hasPrefix("INDRAW_INT_COMPRESSED\r\n") {
        guard let nl = text.firstIndex(of: "\n") else { return nil }
        let b64 = String(text[text.index(after: nl)...]).filter { !$0.isWhitespace }
        guard let gz = Data(base64Encoded: b64),
              let raw = try? inflateGzipData(gz, limit: maxSourceBytes),
              let decoded = String(data: raw, encoding: .utf8) else { return nil }
        text = decoded
    }
    let lines = text.components(separatedBy: .newlines)
    guard let countsIdx = lines.firstIndex(where: { $0.contains("V2000") && $0.count >= 6 }) else { return nil }
    let countsLine = lines[countsIdx]
    let nAtomsStr = countsLine.prefix(3).trimmingCharacters(in: .whitespaces)
    guard let nAtoms = Int(nAtomsStr), nAtoms > 0 else { return nil }
    var minX = Double.infinity, maxX = -Double.infinity, parsed = 0
    for i in 1...nAtoms {
        let idx = countsIdx + i
        guard idx < lines.count else { break }
        let parts = lines[idx].split(whereSeparator: \.isWhitespace)
        if parts.count >= 2, let x = Double(parts[0]), x.isFinite {
            minX = min(minX, x); maxX = max(maxX, x); parsed += 1
        }
    }
    guard parsed > 0, minX.isFinite, maxX.isFinite else { return nil }
    return (maxX - minX) + 1.4
}
func svgViewBoxWidth(_ svg: Data) -> Double? {
    guard let doc = try? xml(svg), let root = doc.rootElement() else { return nil }
    let vb = attribute(root, "viewBox").replacingOccurrences(of: ",", with: " ")
        .split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
    guard vb.count == 4, vb[2].isFinite, vb[2] > 0 else { return nil }
    return vb[2]
}
private func svgRendererTag(_ svg: Data) -> String {
    guard let text = String(data: svg.prefix(4096), encoding: .utf8) else { return "other" }
    if text.contains("pdfclip") || text.contains("id=\"pdf") { return "pdf-vector" }
    if text.contains("data:image/png;base64,") { return "png-fallback" }
    if text.contains("ChemOLEInDrawTight") { return "indraw-svg-tight" }
    return "indraw-svg"
}
func svgNaturalWidthPt(_ svg: Data) -> Double? {
    guard let w = svgViewBoxWidth(svg), w.isFinite, w > 0 else { return nil }
    switch svgRendererTag(svg) {
    case "pdf-vector": return w
    case "indraw-svg", "indraw-svg-tight": return w * 0.75
    default: return nil
    }
}
func pdfMediaBoxWidthPt(_ pdf: Data) -> Double? {
    guard pdf.starts(with: Data("%PDF-".utf8)),
          let provider = CGDataProvider(data: pdf as CFData),
          let doc = CGPDFDocument(provider),
          let page = doc.page(at: 1) else { return nil }
    let crop = page.getBoxRect(.cropBox)
    let rect = (crop.width > 0 && crop.height > 0) ? crop : page.getBoxRect(.mediaBox)
    let w = Double(rect.width)
    return (w.isFinite && w > 0) ? w : nil
}
func proportionalWidthScale(oldSource: Data, newSource: Data, oldVector: Data?, newVector: Data, originalPDFWidthPt: Double? = nil) -> Double {
    var ratio: Double? = nil
    // Tier 1: exact physical-point ratio whenever both SVGs have known physical scale
    // (works across pdf-vector, indraw-svg, indraw-svg-tight, and cross-editor edits).
    if let oldVector,
       let oldPt = svgNaturalWidthPt(oldVector), let newPt = svgNaturalWidthPt(newVector),
       oldPt > 0, newPt > 0 {
        ratio = newPt / oldPt
    }
    // Tier 1.5: legacy PDF edit (e.g. Mac ChemDraw/InDraw without-addon clipboard PDF).
    // Comparing the new SVG's physical pt width against the original PDF MediaBox width
    // strips excess watermark/margin padding without blowing up molecule size or bond width.
    if ratio == nil, let oldPDFPt = originalPDFWidthPt, oldPDFPt.isFinite, oldPDFPt > 0,
       let newPt = svgNaturalWidthPt(newVector), newPt > 0 {
        ratio = newPt / oldPDFPt
    }
    // Tier 2: renderer-independent source coordinate ratio (Windows OLE fallback).
    if ratio == nil {
        let oldIsInt = isInDrawIntSource(oldSource), newIsInt = isInDrawIntSource(newSource)
        if oldIsInt && newIsInt {
            if let oldW = inDrawNaturalWidth(oldSource), let newW = inDrawNaturalWidth(newSource), oldW > 0, newW > 0 {
                ratio = newW / oldW
            }
        } else if !oldIsInt && !newIsInt {
            if let oldW = chemDrawNaturalWidth(oldSource), let newW = chemDrawNaturalWidth(newSource), oldW > 0, newW > 0 {
                ratio = newW / oldW
            }
        }
    }
    guard let scale = ratio, scale.isFinite, scale >= 0.05, scale <= 20.0 else { return 1.0 }
    return abs(scale - 1.0) < 0.002 ? 1.0 : scale
}
private func inflatePDFStream(_ data: Data, limit: Int) -> Data? {
    guard !data.isEmpty else { return nil }
    for windowBits in [MAX_WBITS, -MAX_WBITS, MAX_WBITS + 32] {
        var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { continue }
        defer { inflateEnd(&stream) }
        var output = Data(count: limit + 1)
        let status = data.withUnsafeBytes { input in output.withUnsafeMutableBytes { buffer in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
            stream.avail_out = uInt(limit + 1)
            return inflate(&stream, Z_FINISH)
        }}
        if status == Z_STREAM_END && stream.total_out > 0 && stream.total_out <= limit {
            output.count = Int(stream.total_out)
            return output
        }
    }
    return nil
}
private func extractValidCDX(in data: Data) -> Data? {
    let magic = Data("VjCD0100".utf8)
    var searchStart = data.startIndex
    while searchStart < data.endIndex,
          let found = data.range(of: magic, in: searchStart..<data.endIndex) {
        let start = found.lowerBound
        searchStart = found.upperBound
        let remaining = data.endIndex - start
        guard remaining >= 30 else { continue }
        let slice = data.subdata(in: start..<min(data.endIndex, start + maxSourceBytes))
        var offset = 22
        var depth = 0
        var valid = false
        while offset + 2 <= slice.count {
            let tag = Int(slice[offset]) | (Int(slice[offset + 1]) << 8)
            offset += 2
            if tag == 0 {
                guard depth > 0 else { valid = false; break }
                depth -= 1
                if depth == 0 {
                    if offset + 2 <= slice.count && slice[offset] == 0 && slice[offset + 1] == 0 {
                        offset += 2
                    }
                    valid = true
                    break
                }
            } else if tag & 0x8000 != 0 {
                guard offset + 4 <= slice.count else { valid = false; break }
                offset += 4
                depth += 1
            } else {
                guard offset + 2 <= slice.count else { valid = false; break }
                var length = Int(slice[offset]) | (Int(slice[offset + 1]) << 8)
                offset += 2
                if length == 0xffff {
                    guard offset + 4 <= slice.count else { valid = false; break }
                    length = Int(slice[offset]) | (Int(slice[offset + 1]) << 8) | (Int(slice[offset + 2]) << 16) | (Int(slice[offset + 3]) << 24)
                    offset += 4
                }
                guard length >= 0 && offset + length <= slice.count else { valid = false; break }
                offset += length
            }
        }
        if valid && depth == 0 && offset >= 30 && offset <= maxSourceBytes {
            let candidate = slice.subdata(in: 0..<offset)
            if (try? validateSource(candidate)) != nil { return candidate }
        }
    }
    return nil
}
private func decodeBasicXMLEntities(_ text: String) -> String {
    text.replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&amp;", with: "&")
}
private func extractValidCDXML(in text: String) -> Data? {
    func parseDirect(_ input: String) -> Data? {
        guard let openRe = try? NSRegularExpression(pattern: #"<CDXML\b"#, options: [.caseInsensitive]),
              let closeRe = try? NSRegularExpression(pattern: #"</CDXML\s*>"#, options: [.caseInsensitive]) else { return nil }
        let fullRange = NSRange(input.startIndex..., in: input)
        guard let openMatch = openRe.firstMatch(in: input, range: fullRange),
              let openRange = Range(openMatch.range, in: input) else { return nil }
        let closeMatches = closeRe.matches(in: input, range: fullRange)
        guard let lastClose = closeMatches.last,
              let closeRange = Range(lastClose.range, in: input),
              closeRange.upperBound > openRange.lowerBound else { return nil }
        let prefixFloor = input.index(openRange.lowerBound, offsetBy: -min(4096, input.distance(from: input.startIndex, to: openRange.lowerBound)))
        let prefix = input[prefixFloor..<openRange.lowerBound]
        var startIndex = openRange.lowerBound
        if let xmlRange = prefix.range(of: "<?xml", options: .backwards) {
            startIndex = xmlRange.lowerBound
        } else if let docRange = prefix.range(of: "<!DOCTYPE", options: .backwards) {
            startIndex = docRange.lowerBound
        }
        let candidate = Data(String(input[startIndex..<closeRange.upperBound]).utf8)
        guard (try? validateSource(candidate)) != nil else { return nil }
        return candidate
    }
    if let direct = parseDirect(text) { return direct }
    if text.range(of: "&lt;CDXML", options: .caseInsensitive) != nil {
        return parseDirect(decodeBasicXMLEntities(text))
    }
    return nil
}
private func extractValidInDrawInt(in text: String) -> Data? {
    guard text.contains("com.integle.indraw") || text.contains("indraw-pdf-data") || text.contains("indraw:structureData") else { return nil }
    let fullRange = NSRange(text.startIndex..., in: text)
    if let re = try? NSRegularExpression(pattern: #"<indraw-pdf-data\b([^>]*)>([\s\S]*?)</indraw-pdf-data>"#, options: [.caseInsensitive]),
       let match = re.firstMatch(in: text, range: fullRange),
       let attrRange = Range(match.range(at: 1), in: text),
       let bodyRange = Range(match.range(at: 2), in: text) {
        let attrs = String(text[attrRange])
        let body = String(text[bodyRange]).filter { !$0.isWhitespace }
        if !body.isEmpty {
            let compressed = attrs.range(of: #"encoding\s*=\s*["']indraw-int-compressed["']"#, options: [.regularExpression, .caseInsensitive]) != nil
            if compressed {
                guard let gz = Data(base64Encoded: body),
                      (try? inflateGzipData(gz, limit: maxSourceBytes)) != nil else { return nil }
                let candidate = Data(("INDRAW_INT_COMPRESSED\n" + body).utf8)
                if (try? validateSource(candidate)) != nil { return candidate }
            } else if let decoded = Data(base64Encoded: body), isInDrawIntSource(decoded), (try? validateSource(decoded)) != nil {
                return decoded
            }
        }
    }
    if let re = try? NSRegularExpression(pattern: #"<indraw:structureData[^>]*>([\s\S]*?)</indraw:structureData>"#, options: [.caseInsensitive]),
       let match = re.firstMatch(in: text, range: fullRange),
       let bodyRange = Range(match.range(at: 1), in: text) {
        let body = String(text[bodyRange]).filter { !$0.isWhitespace }
        if let decoded = Data(base64Encoded: body), isInDrawIntSource(decoded), (try? validateSource(decoded)) != nil {
            return decoded
        }
    }
    return nil
}
private func extractChemistryFromPDFPayload(_ data: Data, allowWrappedDecode: Bool) -> Data? {
    guard !data.isEmpty && data.count <= maxSourceBytes else { return nil }
    if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
        if text.contains("indraw"), let intData = extractValidInDrawInt(in: text) { return intData }
        if text.range(of: "CDXML", options: .caseInsensitive) != nil, let cdxml = extractValidCDXML(in: text) { return cdxml }
    }
    if data.range(of: Data("VjCD0100".utf8)) != nil, let cdx = extractValidCDX(in: data) { return cdx }
    guard allowWrappedDecode else { return nil }
    if let inflated = inflatePDFStream(data, limit: maxSourceBytes) {
        if let nested = extractChemistryFromPDFPayload(inflated, allowWrappedDecode: false) { return nested }
    }
    if let ascii = String(data: data, encoding: .ascii) {
        let compact = ascii.filter { !$0.isWhitespace }
        if compact.count >= 40, compact.count <= maxSourceBytes * 2,
           let decoded = Data(base64Encoded: compact),
           let nested = extractChemistryFromPDFPayload(decoded, allowWrappedDecode: false) {
            return nested
        }
    }
    return nil
}
func extractEmbeddedChemistryFromPDF(_ pdf: Data) -> Data? {
    guard pdf.starts(with: Data("%PDF-".utf8)) && pdf.count <= maxCarrierBytes else { return nil }
    // Fast pass 1: uncompressed metadata directly inside raw PDF bytes.
    if pdf.range(of: Data("indraw".utf8)) != nil,
       let text = String(data: pdf, encoding: .isoLatin1),
       let intData = extractValidInDrawInt(in: text) { return intData }
    if pdf.range(of: Data("CDXML".utf8)) != nil || pdf.range(of: Data("cdxml".utf8)) != nil,
       let text = String(data: pdf, encoding: .isoLatin1),
       let cdxml = extractValidCDXML(in: text) { return cdxml }
    if pdf.range(of: Data("VjCD0100".utf8)) != nil,
       let cdx = extractValidCDX(in: pdf) { return cdx }

    // Pass 2: parse PDF streams, prioritizing vendor/metadata streams and skipping images/fonts.
    let streamToken = Data("stream".utf8)
    let endStreamToken = Data("endstream".utf8)
    let dictOpen = Data("<<".utf8)
    var vendorStreams = [(dict: String, data: Data)]()
    var otherStreams = [(dict: String, data: Data)]()
    var cursor = pdf.startIndex

    while cursor < pdf.endIndex,
          let found = pdf.range(of: streamToken, in: cursor..<pdf.endIndex) {
        cursor = found.upperBound
        // Skip "endstream" or identifiers containing "stream".
        if found.lowerBound >= pdf.startIndex + 3 &&
           pdf[found.lowerBound - 3] == 0x65 && pdf[found.lowerBound - 2] == 0x6e && pdf[found.lowerBound - 1] == 0x64 {
            continue
        }
        if found.lowerBound > pdf.startIndex {
            let prev = pdf[found.lowerBound - 1]
            if (prev >= 0x41 && prev <= 0x5a) || (prev >= 0x61 && prev <= 0x7a) || (prev >= 0x30 && prev <= 0x39) || prev == 0x5f || prev == 0x2f {
                continue
            }
        }
        // PDF stream keyword must be followed by CRLF or LF.
        var bodyStart = found.upperBound
        if bodyStart + 1 < pdf.endIndex && pdf[bodyStart] == 0x0d && pdf[bodyStart + 1] == 0x0a {
            bodyStart += 2
        } else if bodyStart < pdf.endIndex && pdf[bodyStart] == 0x0a {
            bodyStart += 1
        } else {
            continue
        }
        // Locate enclosing dictionary before `stream`.
        let searchFloor = max(pdf.startIndex, found.lowerBound - 2048)
        let dictText: String
        if let dictRange = pdf.range(of: dictOpen, options: .backwards, in: searchFloor..<found.lowerBound) {
            dictText = String(data: pdf.subdata(in: dictRange.lowerBound..<found.lowerBound), encoding: .isoLatin1) ?? ""
        } else {
            dictText = ""
        }
        // Resolve stream end via explicit /Length when valid, else search for endstream.
        var bodyEnd: Int? = nil
        if let lenRe = try? NSRegularExpression(pattern: #"/Length\s+(\d+)\b(?!\s+\d+\s+R)"#),
           let m = lenRe.firstMatch(in: dictText, range: NSRange(dictText.startIndex..., in: dictText)),
           let r = Range(m.range(at: 1), in: dictText),
           let explicitLen = Int(dictText[r]), explicitLen >= 0, bodyStart + explicitLen <= pdf.endIndex {
            let probeEnd = min(pdf.endIndex, bodyStart + explicitLen + 16)
            if pdf.range(of: endStreamToken, in: (bodyStart + explicitLen)..<probeEnd) != nil {
                bodyEnd = bodyStart + explicitLen
            }
        }
        if bodyEnd == nil {
            guard let endFound = pdf.range(of: endStreamToken, in: bodyStart..<pdf.endIndex) else { break }
            var e = endFound.lowerBound
            if e > bodyStart && pdf[e - 1] == 0x0a { e -= 1 }
            if e > bodyStart && pdf[e - 1] == 0x0d { e -= 1 }
            bodyEnd = e
            cursor = endFound.upperBound
        } else {
            cursor = min(pdf.endIndex, bodyEnd! + endStreamToken.count)
        }
        guard let end = bodyEnd, end > bodyStart, end - bodyStart <= maxCarrierBytes else { continue }
        let lowerDict = dictText.lowercased()
        // Skip raster image and TrueType font streams for speed and memory safety.
        if lowerDict.contains("/subtype /image") || lowerDict.contains("/subtype/image") || lowerDict.contains("/length1") {
            continue
        }
        let rawStream = pdf.subdata(in: bodyStart..<end)
        let decodedStream: Data
        if lowerDict.contains("/flatedecode") {
            guard let inflated = inflatePDFStream(rawStream, limit: maxSourceBytes) else { continue }
            decodedStream = inflated
        } else {
            guard rawStream.count <= maxSourceBytes else { continue }
            decodedStream = rawStream
        }
        let isPriority = lowerDict.contains("/vendor") || lowerDict.contains("/metadata") || lowerDict.contains("/subtype /xml") || lowerDict.contains("/subtype/xml")
            || lowerDict.contains("chemdraw") || lowerDict.contains("cambridgesoft") || lowerDict.contains("perkinelmer")
            || lowerDict.contains("revvity") || lowerDict.contains("indraw") || lowerDict.contains("integle")
        if isPriority { vendorStreams.append((lowerDict, decodedStream)) }
        else { otherStreams.append((lowerDict, decodedStream)) }
    }
    for entry in vendorStreams {
        if let found = extractChemistryFromPDFPayload(entry.data, allowWrappedDecode: true) { return found }
    }
    for entry in otherStreams {
        if let found = extractChemistryFromPDFPayload(entry.data, allowWrappedDecode: false) { return found }
    }
    return nil
}
private func parseSimpleSVGPath(_ d: String) -> CGPath? {
    let chars = Array(d.unicodeScalars)
    var i = 0
    func skipSeparators() {
        while i < chars.count {
            let v = chars[i].value
            if v == 0x20 || v == 0x09 || v == 0x0a || v == 0x0d || v == 0x2c { i += 1 } else { break }
        }
    }
    func isCommand(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        return (v >= 0x41 && v <= 0x5a) || (v >= 0x61 && v <= 0x7a)
    }
    func readNumber() -> Double? {
        skipSeparators()
        guard i < chars.count else { return nil }
        let start = i
        if chars[i] == "+" || chars[i] == "-" { i += 1 }
        var hasDigits = false
        while i < chars.count, chars[i].value >= 0x30, chars[i].value <= 0x39 { hasDigits = true; i += 1 }
        if i < chars.count && chars[i] == "." {
            i += 1
            while i < chars.count, chars[i].value >= 0x30, chars[i].value <= 0x39 { hasDigits = true; i += 1 }
        }
        guard hasDigits else { i = start; return nil }
        if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
            let expStart = i
            i += 1
            if i < chars.count && (chars[i] == "+" || chars[i] == "-") { i += 1 }
            var expDigits = false
            while i < chars.count, chars[i].value >= 0x30, chars[i].value <= 0x39 { expDigits = true; i += 1 }
            if !expDigits { i = expStart }
        }
        let token = String(String.UnicodeScalarView(chars[start..<i]))
        guard let value = Double(token), value.isFinite else { return nil }
        return value
    }

    let path = CGMutablePath()
    var current = CGPoint.zero
    var subpathStart = CGPoint.zero
    var hasMoved = false
    var cmd: Character? = nil

    skipSeparators()
    while i < chars.count {
        if isCommand(chars[i]) {
            cmd = Character(chars[i])
            i += 1
        } else if cmd == nil {
            return nil
        }
        guard let active = cmd else { return nil }
        switch active {
        case "M", "m":
            guard let x = readNumber(), let y = readNumber() else { return nil }
            let pt = active == "m" && hasMoved ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            path.move(to: pt); current = pt; subpathStart = pt; hasMoved = true
            cmd = active == "M" ? "L" : "l"
        case "L", "l":
            guard hasMoved, let x = readNumber(), let y = readNumber() else { return nil }
            let pt = active == "l" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            path.addLine(to: pt); current = pt
        case "H", "h":
            guard hasMoved, let x = readNumber() else { return nil }
            let pt = CGPoint(x: active == "h" ? current.x + x : x, y: current.y)
            path.addLine(to: pt); current = pt
        case "V", "v":
            guard hasMoved, let y = readNumber() else { return nil }
            let pt = CGPoint(x: current.x, y: active == "v" ? current.y + y : y)
            path.addLine(to: pt); current = pt
        case "Q", "q":
            guard hasMoved, let cx = readNumber(), let cy = readNumber(), let x = readNumber(), let y = readNumber() else { return nil }
            let c1 = active == "q" ? CGPoint(x: current.x + cx, y: current.y + cy) : CGPoint(x: cx, y: cy)
            let pt = active == "q" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            path.addQuadCurve(to: pt, control: c1); current = pt
        case "C", "c":
            guard hasMoved,
                  let c1x = readNumber(), let c1y = readNumber(),
                  let c2x = readNumber(), let c2y = readNumber(),
                  let x = readNumber(), let y = readNumber() else { return nil }
            let c1 = active == "c" ? CGPoint(x: current.x + c1x, y: current.y + c1y) : CGPoint(x: c1x, y: c1y)
            let c2 = active == "c" ? CGPoint(x: current.x + c2x, y: current.y + c2y) : CGPoint(x: c2x, y: c2y)
            let pt = active == "c" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            path.addCurve(to: pt, control1: c1, control2: c2); current = pt
        case "Z", "z":
            guard hasMoved else { return nil }
            path.closeSubpath(); current = subpathStart
            cmd = nil
        default:
            return nil
        }
        skipSeparators()
    }
    return path.isEmpty ? nil : path
}

private func formatSVGCoord(_ v: CGFloat) -> String {
    let rounded = (Double(v) * 10000.0).rounded() / 10000.0
    if rounded == 0 { return "0" }
    if rounded.rounded() == rounded && abs(rounded) < 1e9 { return String(Int64(rounded)) }
    var s = String(format: "%.4f", rounded)
    while s.last == "0" { s.removeLast() }
    if s.last == "." { s.removeLast() }
    return s
}

private func serializeSVGPath(_ path: CGPath) -> String {
    var out = ""
    path.applyWithBlock { element in
        let e = element.pointee, p = e.points
        func xy(_ idx: Int) -> String { "\(formatSVGCoord(p[idx].x)) \(formatSVGCoord(p[idx].y))" }
        switch e.type {
        case .moveToPoint: out += "M\(xy(0))"
        case .addLineToPoint: out += "L\(xy(0))"
        case .addQuadCurveToPoint: out += "Q\(xy(0)) \(xy(1))"
        case .addCurveToPoint: out += "C\(xy(0)) \(xy(1)) \(xy(2))"
        case .closeSubpath: out += "Z"
        @unknown default: break
        }
    }
    return out
}

private func expandInDrawStrokedPath(_ node: XMLElement) {
    guard node.localName == "path" else { return }
    let fillVal = attribute(node, "fill").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard fillVal == "none" else { return }
    let strokeVal = attribute(node, "stroke").trimmingCharacters(in: .whitespacesAndNewlines)
    let strokeLower = strokeVal.lowercased()
    guard !strokeVal.isEmpty, strokeLower != "none", !strokeLower.contains("url(") else { return }
    let dashVal = attribute(node, "stroke-dasharray").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard dashVal.isEmpty || dashVal == "none" else { return }
    for blocked in ["marker-start", "marker-mid", "marker-end", "filter", "mask", "clip-path", "transform", "vector-effect", "style"] {
        if !attribute(node, blocked).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
    }
    let swText = attribute(node, "stroke-width").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let sw = Double(swText), sw.isFinite, sw >= 0.05, sw <= 20.0 else { return }
    let d = attribute(node, "d")
    guard !d.isEmpty, let cgPath = parseSimpleSVGPath(d) else { return }

    let cap: CGLineCap
    switch attribute(node, "stroke-linecap").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "round": cap = .round
    case "square": cap = .square
    default: cap = .butt
    }
    let join: CGLineJoin
    switch attribute(node, "stroke-linejoin").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "round": join = .round
    case "bevel": join = .bevel
    default: join = .miter
    }
    let miter = Double(attribute(node, "stroke-miterlimit").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 4.0
    let stroked = cgPath.copy(strokingWithWidth: CGFloat(sw), lineCap: cap, lineJoin: join, miterLimit: CGFloat(max(1.0, miter)))
    let finalPath: CGPath
    if #available(macOS 13.0, *) {
        finalPath = stroked.normalized(using: .winding)
    } else {
        finalPath = stroked
    }
    let serialized = serializeSVGPath(finalPath)
    guard !serialized.isEmpty else { return }

    node.removeAttribute(forName: "d")
    node.addAttribute(XMLNode.attribute(withName: "d", stringValue: serialized) as! XMLNode)
    node.removeAttribute(forName: "fill")
    node.addAttribute(XMLNode.attribute(withName: "fill", stringValue: strokeVal) as! XMLNode)
    node.removeAttribute(forName: "fill-rule")
    node.addAttribute(XMLNode.attribute(withName: "fill-rule", stringValue: "nonzero") as! XMLNode)
    if let strokeOpacity = node.attribute(forName: "stroke-opacity")?.stringValue, !strokeOpacity.isEmpty {
        node.removeAttribute(forName: "fill-opacity")
        node.addAttribute(XMLNode.attribute(withName: "fill-opacity", stringValue: strokeOpacity) as! XMLNode)
    }
    for attr in ["stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "stroke-opacity"] {
        node.removeAttribute(forName: attr)
    }
    node.addAttribute(XMLNode.attribute(withName: "stroke", stringValue: "none") as! XMLNode)
}

private func unwrapRedundantInDrawGroups(_ element: XMLElement) {
    let children = (element.children ?? []).compactMap { $0 as? XMLElement }
    for child in children { unwrapRedundantInDrawGroups(child) }
    guard element.localName == "g",
          attribute(element, "id") != "ChemOLEInDrawTight",
          let parent = element.parent as? XMLElement else { return }
    let attrs = element.attributes ?? []
    let isIdentityGroup: Bool
    if attrs.isEmpty {
        isIdentityGroup = true
    } else if attrs.count == 1, attrs[0].name == "transform" {
        let compact = (attrs[0].stringValue ?? "").filter { !$0.isWhitespace }.lowercased()
        isIdentityGroup = compact == "scale(1,1)" || compact == "scale(1)" || compact == "translate(0,0)" || compact == "translate(0)"
    } else {
        isIdentityGroup = false
    }
    guard isIdentityGroup else { return }
    let idx = element.index
    let grandChildren = element.children ?? []
    for child in grandChildren { child.detach() }
    element.detach()
    for (offset, child) in grandChildren.enumerated() {
        parent.insertChild(child, at: idx + offset)
    }
}

private func parseSVGFontSizePx(_ raw: String) -> Double? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !s.isEmpty else { return nil }
    let units: [(String, Double)] = [
        ("pt", 96.0 / 72.0), ("px", 1.0), ("pc", 16.0),
        ("in", 96.0), ("cm", 96.0 / 2.54), ("mm", 96.0 / 25.4)
    ]
    for (suffix, scale) in units {
        if s.hasSuffix(suffix),
           let v = Double(s.dropLast(suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)),
           v > 0, v.isFinite {
            return v * scale
        }
    }
    if let v = Double(s), v > 0, v.isFinite { return v }
    return nil
}

private func inheritedSVGAttribute(_ node: XMLElement, name: String) -> String {
    var current: XMLElement? = node
    while let el = current {
        let value = attribute(el, name).trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { return value }
        current = el.parent as? XMLElement
    }
    return ""
}

private func normalizeInDrawTextNode(_ node: XMLElement) {
    guard node.localName == "text" || node.localName == "tspan" else { return }
    let rawFontSize = inheritedSVGAttribute(node, name: "font-size")
    let fontSizePx = parseSVGFontSizePx(rawFontSize)

    // Convert CSS pt/in/cm/mm font-size into 96-DPI SVG user units so macOS CoreSVG
    // (which interprets pt at 72 DPI) matches Chromium/Office's 96-DPI layout metrics.
    if let localFontSize = node.attribute(forName: "font-size")?.stringValue,
       localFontSize.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix("pt"),
       let px = parseSVGFontSizePx(localFontSize) {
        node.removeAttribute(forName: "font-size")
        node.addAttribute(XMLNode.attribute(withName: "font-size", stringValue: formatSVGCoord(CGFloat(px))) as! XMLNode)
    }

    // Microsoft Office's SVG engine ignores `dominant-baseline` (e.g. `hanging` used by
    // InDraw's canvas2svg for subscripts like NH₂ / CO₂H) and renders every text element
    // as `alphabetic`, shifting subscripts up into superscript position. Convert any
    // non-alphabetic baseline into an explicit `alphabetic` y-coordinate using CoreText
    // font metrics matching Chromium Canvas2D's baseline table.
    let baseline = attribute(node, "dominant-baseline").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !baseline.isEmpty, baseline != "alphabetic", baseline != "auto",
          let sizePx = fontSizePx else { return }

    let rawFamily = inheritedSVGAttribute(node, name: "font-family")
    let primaryFamily = rawFamily
        .split(separator: ",")
        .first
        .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'"))) }
        .flatMap { $0.isEmpty ? nil : $0 } ?? "Arial"
    let ctFont = CTFontCreateWithName(primaryFamily as CFString, CGFloat(sizePx), nil)
    let ascent = Double(CTFontGetAscent(ctFont))
    let descent = Double(CTFontGetDescent(ctFont))

    let deltaY: Double
    switch baseline {
    case "hanging":
        deltaY = 0.8 * ascent
    case "text-before-edge", "text-top", "top":
        deltaY = ascent
    case "central", "middle":
        deltaY = (ascent - descent) * 0.5
    case "text-after-edge", "ideographic", "text-bottom", "bottom":
        deltaY = -descent
    case "mathematical":
        deltaY = 0.5 * ascent
    default:
        return
    }

    let yRaw = attribute(node, "y").trimmingCharacters(in: .whitespacesAndNewlines)
    let yVal: Double
    if let parsed = Double(yRaw), parsed.isFinite {
        yVal = parsed
    } else if yRaw.isEmpty && node.localName == "text" {
        yVal = 0.0
    } else {
        return
    }

    node.removeAttribute(forName: "y")
    node.addAttribute(XMLNode.attribute(withName: "y", stringValue: formatSVGCoord(CGFloat(yVal + deltaY))) as! XMLNode)
    node.removeAttribute(forName: "dominant-baseline")
    node.addAttribute(XMLNode.attribute(withName: "dominant-baseline", stringValue: "alphabetic") as! XMLNode)
}

func sanitizeInDrawSVG(_ data: Data) throws -> Data {
    let document = try xml(data)
    guard let root = document.rootElement(), root.localName == "svg" else { throw ChemOfficeError(L("native.184")) }
    if root.uri != "http://www.w3.org/2000/svg" {
        root.addNamespace(XMLNode.namespace(withName: "", stringValue: "http://www.w3.org/2000/svg") as! XMLNode)
    }
    let forbidden = Set(["script", "foreignObject", "style", "animate", "set"])
    for node in try nodes(document, "//*") where forbidden.contains(node.localName ?? "") {
        node.detach()
    }
    // Strip non-standard / invalid attributes (e.g. empty stroke-dasharray="", SVG 2 paint-order)
    // that can cause Office's SVG renderer to fall back to low-res rasterization, remove
    // invisible full-canvas spacer rects, and upgrade InDraw's grayish #111 ink to crisp #000000.
    for node in try nodes(document, "//*") {
        if node.localName == "rect",
           attribute(node, "fill").lowercased() == "none",
           attribute(node, "stroke").lowercased() == "none" {
            node.detach()
            continue
        }
        node.removeAttribute(forName: "paint-order")
        if let dash = node.attribute(forName: "stroke-dasharray")?.stringValue,
           dash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            node.removeAttribute(forName: "stroke-dasharray")
        }
        // InDraw's CDX/CDXML importer inflates standard 0.6pt ChemDraw bonds to
        // stroke-width="1.022" / "1.0267" (+28% thicker than InDraw's own 0.8px = 0.6pt bonds).
        // Normalize that exact import artifact so old and newly drawn bonds match.
        if let sw = node.attribute(forName: "stroke-width")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           let swVal = Double(sw), swVal >= 1.01, swVal <= 1.04 {
            node.removeAttribute(forName: "stroke-width")
            node.addAttribute(XMLNode.attribute(withName: "stroke-width", stringValue: "0.8") as! XMLNode)
        }
        for colorAttr in ["stroke", "fill"] {
            if let value = node.attribute(forName: colorAttr)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               value == "#111" || value == "#111111" || value == "rgb(17,17,17)" || value == "rgb(17, 17, 17)" {
                node.removeAttribute(forName: colorAttr)
                node.addAttribute(XMLNode.attribute(withName: colorAttr, stringValue: "#000000") as! XMLNode)
            }
        }
        // Expand simple stroked bond paths into closed filled contours (matching ChemDraw's
        // filled-polygon SVG style) so Office's SVG rasterizer renders angled bonds cleanly.
        expandInDrawStrokedPath(node)
        normalizeInDrawTextNode(node)
    }
    unwrapRedundantInDrawGroups(root)
    document.isStandalone = false
    let existingViewBox = attribute(root, "viewBox").replacingOccurrences(of: ",", with: " ")
        .split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
    var vbX = 0.0, vbY = 0.0, vbW = 0.0, vbH = 0.0
    if existingViewBox.count == 4 && existingViewBox[2] > 0 && existingViewBox[3] > 0 {
        vbX = existingViewBox[0]; vbY = existingViewBox[1]
        vbW = existingViewBox[2]; vbH = existingViewBox[3]
    } else {
        let w = Double(attribute(root, "width").replacingOccurrences(of: "px", with: "")) ?? 0
        let h = Double(attribute(root, "height").replacingOccurrences(of: "px", with: "")) ?? 0
        try require(w > 0 && h > 0, L("native.182"))
        vbW = w; vbH = h
    }
    for attr in ["version", "x", "y", "width", "height", "viewBox"] { root.removeAttribute(forName: attr) }
    let intrinsicWidth = 4096
    root.addAttribute(XMLNode.attribute(withName: "width", stringValue: String(intrinsicWidth)) as! XMLNode)
    root.addAttribute(XMLNode.attribute(withName: "height", stringValue: String(Double(intrinsicWidth) * vbH / vbW)) as! XMLNode)
    root.addAttribute(XMLNode.attribute(withName: "viewBox", stringValue: "\(vbX) \(vbY) \(vbW) \(vbH)") as! XMLNode)

    let preCrop = document.xmlData(options: [])
    // Tighten InDraw's generous outer whitespace padding by measuring actual rendered ink bounds,
    // which handles paths, Bezier curves, text labels, and nested transforms identically.
    if let probe = try? renderImage(preCrop, width: 1024),
       let rgba = probe.bitmapData, probe.pixelsWide > 0, probe.pixelsHigh > 0 {
        let pw = probe.pixelsWide, ph = probe.pixelsHigh, rowBytes = probe.bytesPerRow
        var minX = pw, maxX = -1, minY = ph, maxY = -1
        for y in 0..<ph {
            let row = rgba.advanced(by: y * rowBytes)
            for x in 0..<pw {
                let r = Int(row[x * 4]), g = Int(row[x * 4 + 1]), b = Int(row[x * 4 + 2])
                if r < 248 || g < 248 || b < 248 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        if maxX >= minX && maxY >= minY {
            let inkMinX = vbX + (Double(minX) / Double(pw)) * vbW
            let inkMaxX = vbX + (Double(maxX + 1) / Double(pw)) * vbW
            let inkMinY = vbY + (Double(minY) / Double(ph)) * vbH
            let inkMaxY = vbY + (Double(maxY + 1) / Double(ph)) * vbH
            let inkW = max(1.0, inkMaxX - inkMinX), inkH = max(1.0, inkMaxY - inkMinY)
            let pad = max(2.0, min(inkW, inkH) * 0.025)
            let cropX = max(vbX, inkMinX - pad)
            let cropY = max(vbY, inkMinY - pad)
            let cropRight = min(vbX + vbW, inkMaxX + pad)
            let cropBottom = min(vbY + vbH, inkMaxY + pad)
            let cropW = cropRight - cropX, cropH = cropBottom - cropY
            if cropW > 1.0 && cropH > 1.0 {
                let wrapper = XMLElement(name: "g")
                wrapper.addAttribute(XMLNode.attribute(withName: "id", stringValue: "ChemOLEInDrawTight") as! XMLNode)
                wrapper.addAttribute(XMLNode.attribute(withName: "transform", stringValue: "translate(\(-cropX) \(-cropY))") as! XMLNode)
                let movable = (root.children ?? []).filter { ($0 as? XMLElement)?.localName != "defs" }
                for child in movable {
                    child.detach()
                    wrapper.addChild(child)
                }
                root.addChild(wrapper)
                root.removeAttribute(forName: "width")
                root.removeAttribute(forName: "height")
                root.removeAttribute(forName: "viewBox")
                root.addAttribute(XMLNode.attribute(withName: "width", stringValue: String(intrinsicWidth)) as! XMLNode)
                root.addAttribute(XMLNode.attribute(withName: "height", stringValue: String(Double(intrinsicWidth) * cropH / cropW)) as! XMLNode)
                root.addAttribute(XMLNode.attribute(withName: "viewBox", stringValue: "0 0 \(cropW) \(cropH)") as! XMLNode)
            }
        }
    }

    let cleaned = document.xmlData(options: [])
    let reparsed = try xml(cleaned)
    try validateSVG(reparsed)
    try require(try hasVectors(reparsed), L("native.189"))
    return cleaned
}
func pngFallbackVectorSVG(_ png: Data) throws -> Data {
    try require(png.starts(with: [137,80,78,71,13,10,26,10]), L("native.142"))
    guard let bitmap = NSBitmapImageRep(data: png), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
        throw ChemOfficeError(L("native.142"))
    }
    let w = Double(bitmap.pixelsWide), h = Double(bitmap.pixelsHigh)
    let intrinsicWidth = 4096.0, intrinsicHeight = intrinsicWidth * h / w
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="\(intrinsicWidth)" height="\(intrinsicHeight)" viewBox="0 0 \(w) \(h)"><rect x="0" y="0" width="\(w)" height="\(h)" fill="none"/><image x="0" y="0" width="\(w)" height="\(h)" xlink:href="data:image/png;base64,\(png.base64EncodedString())"/></svg>
    """
    return Data(svg.utf8)
}
// Clipboard CDX is a document: its drawing defaults and page grid belong to the
// captured structure, rather than the current ChemDraw application's defaults.
func unpaginatedPreviewSource(_ source:Data) throws -> Data {
    if source.starts(with:Data("VjCD0100".utf8)) {
        var offset = 22, objects = [Int](), pages = [Int](), layout = [Range<Int>]()
        var margins:Range<Int>?, rootStart = 28, paginated = false
        var maxX = 0.0, maxY = 0.0
        while offset < source.count {
            let start = offset
            let tag = try source.integer(offset,2); offset += 2
            if tag == 0 {
                guard !objects.isEmpty else { throw ChemOfficeError(L("native.156")) }
                objects.removeLast(); if objects.isEmpty { break }
            } else if tag & 0x8000 != 0 {
                _ = try source.integer(offset,4); offset += 4; objects.append(tag)
                if tag == 0x8000 { rootStart = offset }
                if tag == 0x8001 { pages.append(offset) }
            } else {
                var length = try source.integer(offset,2); offset += 2
                if length == 0xffff { length = try source.integer(offset,4); offset += 4 }
                try require(offset <= source.count-length,L("native.156"))
                if objects.count == 1 && tag == 0x0802 { margins = start..<offset+length }
                if objects.last == 0x8001 && (0x080f...0x0813).contains(tag) {
                    layout.append(start..<offset+length)
                    if [0x080f,0x0810].contains(tag) {
                        try require(length == 2,L("native.156"))
                        let count = try source.integer(offset,2)
                        paginated = paginated || count > 1
                    }
                }
                func coordinate(_ at:Int) throws -> Double { Double(Int32(bitPattern:UInt32(try source.integer(at,4))))/65536 }
                if objects.last != 0x8001 {
                    if tag == 0x0204 && length == 16 {
                        maxY = max(maxY,try coordinate(offset+8)); maxX = max(maxX,try coordinate(offset+12))
                    } else if tag == 0x0200 && length == 8 {
                        maxY = max(maxY,try coordinate(offset)); maxX = max(maxX,try coordinate(offset+4))
                    }
                }
                offset += length
            }
        }
        try require(objects.isEmpty,L("native.156"))
        guard paginated else { return source }
        // A continuous Poster canvas avoids both per-page folding and clipping
        // of later-page coordinates. Geometry and drawing styles stay byte exact.
        let width = max(100,ceil(maxX+8)), height = max(100,ceil(maxY+8))
        try require(width < 32768 && height < 32768,L("native.156"))
        func property(_ tag:UInt16,_ data:Data) -> Data {
            var result = Data([UInt8(tag & 255),UInt8(tag >> 8),UInt8(data.count & 255),UInt8(data.count >> 8)])
            result.append(data); return result
        }
        func size(_ value:Double) -> Data {
            var v = Int32(value*65536).littleEndian; return withUnsafeBytes(of:&v) { Data($0) }
        }
        let poster = property(0x080f,Data([1,0]))+property(0x0810,Data([1,0]))+property(0x0811,Data([1]))+property(0x0812,size(width))+property(0x0813,size(height))
        var edits = layout.map { ($0,Data()) }
        edits += pages.map { ($0..<$0,poster) }
        edits.append((margins ?? rootStart..<rootStart,property(0x0802,Data(repeating:0,count:16))))
        var result = source
        // Delete existing page properties before inserting at the same offset.
        for (range,data) in edits.sorted(by:{ $0.0.lowerBound == $1.0.lowerBound ? $0.0.count > $1.0.count : $0.0.lowerBound > $1.0.lowerBound }) {
            result.replaceSubrange(range,with:data)
        }
        return result
    }
    let document = try xml(source)
    let pages = try nodes(document,"/CDXML/page")
    guard pages.contains(where:{ (Int(attribute($0,"WidthPages")) ?? 1) > 1 || (Int(attribute($0,"HeightPages")) ?? 1) > 1 }) else { return source }
    var maxX = 0.0, maxY = 0.0
    for node in try nodes(document,"//*") where node.name != "page" {
        let box = attribute(node,"BoundingBox").split(separator:" ").compactMap { Double($0) }
        let p = attribute(node,"p").split(separator:" ").compactMap { Double($0) }
        if box.count == 4 { maxX = max(maxX,box[2]); maxY = max(maxY,box[3]) }
        if p.count == 2 { maxX = max(maxX,p[0]); maxY = max(maxY,p[1]) }
    }
    for page in pages {
        // ChemDraw 22's CDXML reader accepts the lowercase enum spelling.
        // "Poster" silently retains page clipping and loses later-page objects.
        for (key,value) in [("WidthPages","1"),("HeightPages","1"),("DrawingSpace","poster"),("Width",String(max(100,ceil(maxX+8)))),("Height",String(max(100,ceil(maxY+8))))] {
            page.removeAttribute(forName:key); page.addAttribute(XMLNode.attribute(withName:key,stringValue:value) as! XMLNode)
        }
    }
    let root = document.rootElement()!
    root.removeAttribute(forName:"PrintMargins"); root.addAttribute(XMLNode.attribute(withName:"PrintMargins",stringValue:"0 0 0 0") as! XMLNode)
    return document.xmlData
}

struct ChemDrawSourceSettings {
    var columns = 1
    var drawingBounds: CGRect?
    var pageBounds: CGRect?
    var printMargins = NSEdgeInsets()
    var numbers = [String:Int]()
    var fonts = [String:String]()
    init(_ source:Data) throws {
        var values = [String:String]()
        func rectangle(_ values:[Double]) -> CGRect? {
            guard values.count == 4, values.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }), values[2] > values[0], values[3] > values[1] else { return nil }
            return CGRect(x:values[0],y:values[1],width:values[2]-values[0],height:values[3]-values[1])
        }
        if source.starts(with:Data("VjCD0100".utf8)) {
            var offset = 22, depth = 0, root = [Int:Data](), page = [Int:Data]()
            var firstPage = false, inFirstPage = false
            while offset < source.count {
                let tag = try source.integer(offset,2); offset += 2
                if tag == 0 {
                    if depth == 2 { inFirstPage = false }
                    depth -= 1
                    if depth <= 0 { break }
                } else if tag & 0x8000 != 0 {
                    _ = try source.integer(offset,4); offset += 4; depth += 1
                    if depth == 2 && tag == 0x8001 && !firstPage { firstPage = true; inFirstPage = true }
                } else {
                    var length = try source.integer(offset,2); offset += 2
                    if length == 0xffff { length = try source.integer(offset,4); offset += 4 }
                    try require(offset <= source.count-length,L("native.156"))
                    let data = source.subdata(in:offset..<offset+length); offset += length
                    if depth == 1 { root[tag] = data }
                    if depth == 2 && inFirstPage { page[tag] = data }
                }
            }
            if let width = page[0x080f], width.count == 2 { columns = max(1,try width.integer(0,2)) }
            func binaryRectangle(_ data:Data?) throws -> CGRect? {
                guard let data, data.count == 16 else { return nil }
                let v = try stride(from:0,to:16,by:4).map { Double(Int32(bitPattern:UInt32(try data.integer($0,4))))/65536 }
                return rectangle([v[1],v[0],v[3],v[2]])
            }
            drawingBounds = try binaryRectangle(root[0x0204])
            pageBounds = try binaryRectangle(page[0x0204])
            if let data = root[0x0802], data.count == 16 {
                values["PrintMargins"] = try stride(from:0,to:16,by:4).map { String(Double(try data.integer($0,4))/65536) }.joined(separator:" ")
            }
            for (tag,name) in [(0x0803,"ChainAngle"),(0x0805,"BondLength"),(0x0806,"BoldWidth"),(0x0807,"LineWidth"),(0x0808,"MarginWidth"),(0x0809,"HashSpacing")] {
                if let data = root[tag], data.count == 4 { values[name] = String(Double(try data.integer(0,4))/65536) }
            }
            if let data = root[0x0804], data.count == 2 { values["BondSpacing"] = String(Double(try data.integer(0,2))/10) }
            var fontNames = [Int:String]()
            if let table = root[0x0100], table.count >= 4 {
                var cursor = 4
                for _ in 0..<(try table.integer(2,2)) {
                    let id = try table.integer(cursor,2), length = try table.integer(cursor+4,2); cursor += 6
                    try require(cursor <= table.count-length,L("native.156"))
                    let bytes = table.subdata(in:cursor..<cursor+length); cursor += length
                    fontNames[id] = String(data:bytes,encoding:.utf8) ?? String(data:bytes,encoding:.macOSRoman)
                }
            }
            for (tag,prefix) in [(0x080a,"Label"),(0x080b,"Caption")] {
                if let style = root[tag], style.count == 8 {
                    values[prefix+"Font"] = fontNames[try style.integer(0,2)]
                    values[prefix+"Size"] = String(Double(try style.integer(4,2))/20)
                }
            }
            for (tag,name) in [(0x081a,"LabelFont"),(0x081b,"CaptionFont")] {
                if let data = root[tag], data.count == 2 { values[name] = fontNames[try data.integer(0,2)] }
            }
            for (tag,name) in [(0x081c,"LabelSize"),(0x081d,"CaptionSize")] {
                if let data = root[tag], data.count == 2 { values[name] = String(Double(try data.integer(0,2))/20) }
            }
        } else {
            guard let document = try xml(source).rootElement() else { throw ChemOfficeError(L("native.156")) }
            for node in document.attributes ?? [] { values[node.name ?? ""] = node.stringValue }
            drawingBounds = rectangle(attribute(document,"BoundingBox").split(whereSeparator:{ $0.isWhitespace }).compactMap { Double($0) })
            if let page = try nodes(document,"./page").first {
                columns = max(1,Int(attribute(page,"WidthPages")) ?? 1)
                pageBounds = rectangle(attribute(page,"BoundingBox").split(whereSeparator:{ $0.isWhitespace }).compactMap { Double($0) })
            }
            let table = try nodes(document,"./fonttable/font")
            for key in ["LabelFont","CaptionFont"] {
                if let font = table.first(where:{ attribute($0,"id") == values[key] }) { values[key] = attribute(font,"name") }
                else { values.removeValue(forKey:key) }
            }
        }
        if let margins = values["PrintMargins"]?.split(whereSeparator:{ $0.isWhitespace }).compactMap({ Double($0) }), margins.count == 4, margins.allSatisfy({ $0.isFinite && $0 >= 0 && $0 < 10000 }) {
            // CDX rectangles are TLBR; CDXML rectangles are LTRB.
            printMargins = source.starts(with:Data("VjCD0100".utf8))
                ? NSEdgeInsets(top:margins[0],left:margins[1],bottom:margins[2],right:margins[3])
                : NSEdgeInsets(top:margins[1],left:margins[0],bottom:margins[3],right:margins[2])
        }
        for (key,property,factor) in [("BondLength","fixed length",20.0),("LineWidth","line width",20),("BoldWidth","bold width",20),("MarginWidth","margin width",20),("HashSpacing","hash spacing",20),("ChainAngle","chain angle",1),("BondSpacing","bond spacing",1),("LabelSize","label size",20),("CaptionSize","caption size",20)] {
            if let value = values[key].flatMap(Double.init), value.isFinite, value > 0, value*factor <= Double(Int32.max) {
                numbers[property] = Int((value*factor).rounded())
            }
        }
        for (key,property) in [("LabelFont","label font"),("CaptionFont","caption font")] {
            if let font = values[key], !font.isEmpty { fonts[property] = font }
        }
    }
}
func encodeSource(_ source: Data, id: String = UUID().uuidString.lowercased()) throws -> String {
    try validateSource(source)
    guard let uuid = UUID(uuidString: id) else { throw ChemOfficeError(L("native.157")) }
    let prefix: String
    if source.starts(with: Data("VjCD0100".utf8)) {
        prefix = "CFM2:\(uuid.uuidString.lowercased()):cdx"
    } else if isInDrawIntSource(source) {
        prefix = "CFM2:\(uuid.uuidString.lowercased()):int"
    } else {
        prefix = "CFM1:\(uuid.uuidString.lowercased())"
    }
    return "\(prefix):\(sha256(source)):\(try deflateData(source).base64EncodedString())"
}
func decodeSource(_ tag: String) throws -> (id: String, source: Data) {
    try require(tag.utf8.count <= maxCarrierBytes, L("native.159"))
    let parts = tag.components(separatedBy: ":")
    let isCFM2 = parts.first == "CFM2"
    let format = isCFM2 && parts.count == 5 ? parts[2] : nil
    try require((parts.count == 4 && parts[0] == "CFM1") || (isCFM2 && (format == "cdx" || format == "int")), L("native.160"))
    guard let id = UUID(uuidString: parts[1]), let compressed = Data(base64Encoded: parts.last!) else { throw ChemOfficeError(L("native.161")) }
    let source = try inflateData(compressed, limit: maxSourceBytes)
    try validateSource(source)
    if format == "cdx" {
        try require(source.starts(with: Data("VjCD0100".utf8)), L("native.162"))
    } else if format == "int" {
        try require(isInDrawIntSource(source), L("native.162"))
    } else {
        try require(!source.starts(with: Data("VjCD0100".utf8)) && !isInDrawIntSource(source), L("native.162"))
    }
    try require(sha256(source) == parts[parts.count - 2], L("native.163"))
    return (id.uuidString.lowercased(), source)
}
func objectID(_ tag: String) throws -> String {
    for prefix in ["ChemOffice Drawing:", "CFM1_"] where tag.hasPrefix(prefix) {
        let parts = tag.dropFirst(prefix.count).split(separator:":",omittingEmptySubsequences:false)
        guard (1...2).contains(parts.count), let uuid = UUID(uuidString:String(parts[0])) else { throw ChemOfficeError(L("native.157")) }
        if parts.count == 2 { try require(prefix == "ChemOffice Drawing:",L("native.157")); _ = try figureRevision(tag) }
        return uuid.uuidString.lowercased()
    }
    return try decodeSource(tag).id
}
func figureRevision(_ tag: String) throws -> String? {
    guard tag.hasPrefix("ChemOffice Drawing:") else { return nil }
    let parts = tag.dropFirst("ChemOffice Drawing:".count).split(separator:":",omittingEmptySubsequences:false)
    if parts.count == 1 { return nil }
    try require(parts.count == 2 && UUID(uuidString:String(parts[0])) != nil && parts[1].count == 64 && parts[1].allSatisfy { "0123456789abcdef".contains($0) },L("native.170"))
    return String(parts[1])
}
func figureMarker(_ id: String, source: Data) throws -> String {
    guard let uuid = UUID(uuidString:id) else { throw ChemOfficeError(L("native.157")) }
    return "ChemOffice Drawing:\(uuid.uuidString.lowercased()):\(sha256(source))"
}

extension Data {
    func integer(_ offset: Int, _ count: Int, bigEndian: Bool = false) throws -> Int {
        try require(offset >= 0 && count <= 4 && offset <= self.count - count, L("native.173"))
        let bytes = self[offset..<offset+count]
        return (bigEndian ? Array(bytes) : Array(bytes.reversed())).reduce(0) { ($0 << 8) | Int($1) }
    }
    mutating func appendBE(_ value: UInt32) { var big = value.bigEndian; Swift.withUnsafeBytes(of: &big) { append(contentsOf: $0) } }
}
func pngChunk(_ name: String, _ bytes: Data) -> Data {
    var result = Data(); result.appendBE(UInt32(bytes.count))
    let payload = Data(name.utf8) + bytes; result.append(payload)
    let checksum = payload.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(payload.count)) }
    result.appendBE(UInt32(checksum)); return result
}
func sourcePNG(_ tag: String) throws -> Data {
    var png = Data([137,80,78,71,13,10,26,10])
    var header = Data(); header.appendBE(1); header.appendBE(1); header.append(contentsOf: [8,6,0,0,0])
    png.append(pngChunk("IHDR", header))
    png.append(pngChunk("iTXt", Data((sourceKey + "\0\0\0\0\0" + tag).utf8)))
    png.append(pngChunk("IDAT", try deflateData(Data([0,0,0,0,0]))))
    png.append(pngChunk("IEND", Data())); return png
}
func pngSource(_ png: Data) throws -> String? {
    try require(png.count <= maxCarrierBytes && png.starts(with: [137,80,78,71,13,10,26,10]), L("native.174"))
    var offset = 8, matches = [String]()
    while offset < png.count {
        let length = try png.integer(offset, 4, bigEndian: true)
        try require(length <= png.count - offset - 12, L("native.175"))
        let type = String(decoding: png[offset+4..<offset+8], as: UTF8.self)
        let bytes = png.subdata(in: offset+8..<offset+8+length)
        let crcData = png.subdata(in: offset+4..<offset+8+length)
        let checksum = crcData.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(crcData.count)) }
        try require(Int(checksum) == png.integer(offset+8+length, 4, bigEndian: true), L("native.176"))
        if type == "iTXt", let zero = bytes.firstIndex(of: 0), String(decoding: bytes[..<zero], as: UTF8.self) == sourceKey {
            try require(zero + 3 <= bytes.count, L("native.177"))
            let compressed = bytes[zero+1]
            try require(compressed <= 1 && bytes[zero+2] == 0, L("native.178"))
            guard let languageEnd = bytes[(zero+3)...].firstIndex(of: 0),
                  let translatedEnd = bytes[(languageEnd+1)...].firstIndex(of: 0) else { throw ChemOfficeError(L("native.179")) }
            var text = bytes.subdata(in: translatedEnd+1..<bytes.count)
            if compressed == 1 { text = try inflateData(text, limit: maxCarrierBytes) }
            guard let tag = String(data: text, encoding: .utf8) else { throw ChemOfficeError(L("native.180")) }
            matches.append(tag)
        }
        offset += length + 12
        if type == "IEND" { break }
    }
    try require(matches.count <= 1, L("native.181"))
    return matches.first
}
func hasVectors(_ document: XMLDocument) throws -> Bool {
    let names = Set(["path", "text", "line", "polyline", "polygon", "rect", "circle", "ellipse"])
    return try nodes(document, "//*").contains { $0.uri == "http://www.w3.org/2000/svg" && names.contains($0.localName ?? "") }
}
func svgAspect(_ data: Data) throws -> Double {
    let root = try xml(data).rootElement()
    let bounds = root.map { attribute($0,"viewBox").replacingOccurrences(of: ",", with: " ").split(whereSeparator: \.isWhitespace).compactMap { Double($0) } } ?? []
    try require(bounds.count == 4, L("native.182"))
    try require(bounds.allSatisfy(\.isFinite) && bounds[2] > 0 && bounds[3] > 0, L("native.183"))
    return bounds[3] / bounds[2]
}
func validateSVG(_ document: XMLDocument) throws {
    guard let root = document.rootElement(), root.localName == "svg", root.uri == "http://www.w3.org/2000/svg" else { throw ChemOfficeError(L("native.184")) }
    for node in try nodes(document, "//*") {
        try require(!["script", "foreignObject", "style", "animate", "set"].contains(node.localName ?? ""), L("native.185"))
        for attr in node.attributes ?? [] {
            let name = attr.localName?.lowercased() ?? "", value = attr.stringValue ?? ""
            try require(!name.hasPrefix("on"), L("native.186"))
            if name == "href" { try require(value.hasPrefix("#") || value.hasPrefix("data:image/png;base64,") || value.isEmpty, L("native.187")) }
            if value.lowercased().contains("url(") {
                let expression = try NSRegularExpression(pattern: #"url\(\s*['\"]?(?!#)"#, options: .caseInsensitive)
                try require(expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) == nil, L("native.187"))
            }
        }
    }
}
func createCarrier(_ source: Data, id: String, vector: Data) throws -> (tag: String, svg: Data) {
    let document = try xml(vector); try validateSVG(document)
    document.isStandalone = false
    try require(try hasVectors(document), L("native.189"))
    let root = document.rootElement()!
    for image in try nodes(document, "//*[local-name()='image']") {
        let href = localAttribute(image,"href")
        if href.hasPrefix("data:image/png;base64,"), let png = Data(base64Encoded: String(href.dropFirst(22))), try pngSource(png) != nil { image.detach() }
    }
    for canvas in try nodes(document, "//*[@id='ChemOfficeCanvas']") { canvas.detach() }
    let bounds = attribute(root,"viewBox").replacingOccurrences(of: ",", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
    try require(bounds.count == 4, L("native.182"))
    root.insertChild(element("rect", ["x":bounds[0], "y":bounds[1], "width":bounds[2], "height":bounds[3], "fill":"white", "fill-opacity":"0", "id":"ChemOfficeCanvas"]), at: 0)
    let tag = try encodeSource(source, id: id)
    root.addChild(element("image", ["x":"0", "y":"0", "width":"1", "height":"1", "opacity":"0", "href":"data:image/png;base64,\(try sourcePNG(tag).base64EncodedString())"]))
    if root.namespace(forPrefix: "xlink") == nil { root.addNamespace(XMLNode.namespace(withName: "xlink", stringValue: "http://www.w3.org/1999/xlink") as! XMLNode) }
    let image = root.children!.last as! XMLElement
    image.removeAttribute(forName: "href")
    image.addAttribute(XMLNode.attribute(withName: "xlink:href", stringValue: "data:image/png;base64,\(try sourcePNG(tag).base64EncodedString())") as! XMLNode)
    return (tag, document.xmlData(options: []))
}
func readCarrier(_ svg: Data) throws -> String {
    let document = try xml(svg); try validateSVG(document)
    var tags = [String]()
    for image in try nodes(document, "//*[local-name()='image']") {
        let href = localAttribute(image,"href")
        if href.hasPrefix("data:image/png;base64,"), let png = Data(base64Encoded: String(href.dropFirst(22))), let tag = try pngSource(png) { _ = try decodeSource(tag); tags.append(tag) }
    }
    try require(tags.count == 1, L("native.193"))
    return tags[0]
}

func renderImage(_ data: Data, width: Int = 1024, opaqueWhite: Bool = true) throws -> NSBitmapImageRep {
    var safeData = data
    if data.prefix(8) != Data([137,80,78,71,13,10,26,10]) {
        let document = try xml(data); try validateSVG(document); safeData = document.xmlData
    }
    guard let image = NSImage(data: safeData), image.size.width > 0, image.size.height > 0 else { throw ChemOfficeError(L("native.194")) }
    let height = Int((Double(width) * image.size.height / image.size.width).rounded())
    try require(height > 0 && height <= 8192, L("native.195"))
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width*4, bitsPerPixel: 32),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw ChemOfficeError(L("native.196")) }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
    if opaqueWhite {
        NSColor.white.setFill(); NSRect(x:0,y:0,width:width,height:height).fill()
    } else {
        NSColor.clear.setFill(); NSRect(x:0,y:0,width:width,height:height).fill(using: .copy)
    }
    context.imageInterpolation = .high
    image.draw(in: NSRect(x:0,y:0,width:width,height:height), from: .zero, operation: .sourceOver, fraction: 1)
    context.flushGraphics(); NSGraphicsContext.restoreGraphicsState()
    return bitmap
}
func renderPNG(_ svg: Data, width: Int = 2048, opaqueWhite: Bool = false) throws -> Data {
    var effectiveWidth = width
    if let aspect = try? svgAspect(svg), aspect.isFinite, aspect > 0 {
        effectiveWidth = max(256, min(width, Int((8000.0 / aspect).rounded())))
    }
    guard let png = try renderImage(svg, width: effectiveWidth, opaqueWhite: opaqueWhite).representation(using: .png, properties: [:]) else { throw ChemOfficeError(L("native.197")) }
    return png
}
// ChemDraw cannot export SVG artwork from a document with no objects. Keep a
// positive, selectable white canvas so the original Office figure stays editable.
func blankDrawingSVG() -> Data {
    Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\" viewBox=\"0 0 100 100\"><rect width=\"100\" height=\"100\" fill=\"white\"/></svg>".utf8)
}
func previewAgreement(_ actual: Data, _ expected: Data) throws -> [String:Any] {
    let a = try renderImage(actual), b = try renderImage(expected)
    try require(a.pixelsHigh == b.pixelsHigh, L("native.198"))
    let width = a.pixelsWide, height = a.pixelsHigh
    let ap = a.bitmapData!, bp = b.bitmapData!
    var inkA = [Bool](repeating:false,count:width*height), inkB = inkA, error = 0.0
    var countA = 0, countB = 0
    for index in 0..<width*height {
        let i = index*4
        for c in 0..<3 { error += abs(Double(ap[i+c]) - Double(bp[i+c])) }
        inkA[index] = (Int(ap[i])*299 + Int(ap[i+1])*587 + Int(ap[i+2])*114) < 180000
        inkB[index] = (Int(bp[i])*299 + Int(bp[i+1])*587 + Int(bp[i+2])*114) < 180000
        if inkA[index] { countA += 1 }; if inkB[index] { countB += 1 }
    }
    if countA == 0 || countB == 0 {
        try require(countA == 0 && countB == 0, L("native.199"))
        let mean = error/Double(width*height*3)
        try require(mean <= 1.5, L("native.200"))
        return ["mean_pixel_error":mean,"ink_coverage":[1.0,1.0],"saved_preview_size":[width,height],"blank_canvas":true]
    }
    func coverage(_ first: [Bool], _ second: [Bool], _ count: Int) -> Double {
        var covered = 0
        for i in first.indices where first[i] {
            let x = i % width, y = i / width
            var found = false
            for yy in max(0,y-2)...min(height-1,y+2) {
                for xx in max(0,x-2)...min(width-1,x+2) where second[yy*width+xx] { found = true; break }
                if found { break }
            }
            if found { covered += 1 }
        }
        return Double(covered)/Double(count)
    }
    let ca = coverage(inkA,inkB,countA), cb = coverage(inkB,inkA,countB), mean = error/Double(width*height*3)
    try require(mean <= 1.5 && min(ca,cb) >= 0.995, L("native.201"))
    return ["mean_pixel_error":mean, "ink_coverage":[ca,cb], "saved_preview_size":[width,height]]
}

struct OfficeArchive {
    struct Entry { let offset: Int; let packed: Int; let size: Int; let method: Int; let checksum: Int; let mode:Int }
    let data: Data
    var entries = [String:Entry]()
    init(_ url: URL) throws {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        try require(size <= 512*1024*1024, L("native.202"))
        data = try Data(contentsOf:url)
        try require(data.count >= 22, L("native.203"))
        let minimum = max(0,data.count-65557)
        guard let end = stride(from:data.count-22,through:minimum,by:-1).first(where:{ (try? data.integer($0,4)) == 0x06054b50 }) else { throw ChemOfficeError(L("native.204")) }
        let count = try data.integer(end+10,2)
        var position = try data.integer(end+16,4)
        for _ in 0..<count {
            try require(try data.integer(position,4) == 0x02014b50, L("native.205"))
            let flags = try data.integer(position+8,2), method = try data.integer(position+10,2)
            try require(flags & 1 == 0 && [0,8].contains(method), L("native.206"))
            let packed = try data.integer(position+20,4), size = try data.integer(position+24,4)
            let nameSize = try data.integer(position+28,2), extra = try data.integer(position+30,2), comment = try data.integer(position+32,2)
            try require(position+46+nameSize+extra+comment <= data.count, L("native.207"))
            let name = String(decoding:data[position+46..<position+46+nameSize],as:UTF8.self)
            try require(entries[name] == nil, L("native.208"))
            entries[name] = Entry(offset:try data.integer(position+42,4),packed:packed,size:size,method:method,checksum:try data.integer(position+16,4),mode:try data.integer(position+38,4) >> 16)
            position += 46+nameSize+extra+comment
        }
    }
    func read(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw ChemOfficeError(L("native.209",name)) }
        try require(entry.size <= maxCarrierBytes && entry.packed <= maxCarrierBytes, L("native.210"))
        try require(try data.integer(entry.offset,4) == 0x04034b50, L("native.211"))
        let start = try entry.offset+30+data.integer(entry.offset+26,2)+data.integer(entry.offset+28,2)
        try require(start <= data.count-entry.packed, L("native.212"))
        let packed = data.subdata(in:start..<start+entry.packed)
        let result = entry.method == 0 ? packed : try inflateData(packed,limit:entry.size,raw:true)
        let checksum = result.withUnsafeBytes { crc32(0,$0.bindMemory(to:Bytef.self).baseAddress,uInt(result.count)) }
        try require(result.count == entry.size && Int(checksum) == entry.checksum, L("native.213"))
        return result
    }
}
struct SavedFigure {
    let tag: String, source: Data, preview: Data
    let evidence: [String:Any]
    let aspect: Double?
    let dimensions: [Double]
}
func readSavedFigure(_ document: String, host: String, id: String) throws -> SavedFigure {
    let archive = try OfficeArchive(URL(fileURLWithPath:document))
    if host == "word", let native = try ChemDrawOLE.savedWordFigure(archive,id:id) { return native }
    if host == "excel", let native = try ChemDrawOLE.savedExcelFigure(archive,id:id) { return native }
    let prefix = host == "excel" ? "xl/drawings/drawing" : "ppt/slides/slide"
    let parts = host == "word" ? ["word/document.xml"] : archive.entries.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".xml") }
    var candidates = [(String,XMLElement,String)]()
    for part in parts {
        let root = try xml(archive.read(part))
        if host == "word" {
            for drawing in try nodes(root,"//*[local-name()='drawing']") {
                let tag = try nodes(drawing,".//*[local-name()='docPr']").first.map { attribute($0,"descr") } ?? ""
                if tag == "ChemOffice Drawing:\(id)" || tag.hasPrefix("ChemOffice Drawing:\(id):") || tag.hasPrefix("CFM1:\(id):") || tag.hasPrefix("CFM2:\(id):") { candidates.append((part,drawing,tag)) }
            }
        } else if host == "excel" {
            for picture in try nodes(root,"//*[local-name()='pic']") {
                if let properties = try nodes(picture,"./*[local-name()='nvPicPr']/*[local-name()='cNvPr']").first {
                    let description = attribute(properties,"descr"), name = attribute(properties,"name")
                    let tag = [name,description].first { $0 == "ChemOffice Drawing:\(id)" || $0.hasPrefix("ChemOffice Drawing:\(id):") || $0.hasPrefix("CFM1:\(id):") || $0.hasPrefix("CFM2:\(id):") } ?? ""
                    if tag == "ChemOffice Drawing:\(id)" || tag.hasPrefix("ChemOffice Drawing:\(id):") || tag.hasPrefix("CFM1:\(id):") || tag.hasPrefix("CFM2:\(id):") { candidates.append((part,picture,tag)) }
                }
            }
        } else {
            var tag = ""
            for frame in try nodes(root,"//*[local-name()='graphicFrame']") {
                guard let properties = try nodes(frame,"./*[local-name()='nvGraphicFramePr']/*[local-name()='cNvPr']").first else { continue }
                let name = attribute(properties,"name")
                if name == "ChemOffice Drawing:\(id)" || name.hasPrefix("ChemOffice Drawing:\(id):") { candidates.append((part,frame,name)) }
            }
            for shape in try nodes(root,"//*[local-name()='sp']") {
                let name = try nodes(shape,"./*[local-name()='nvSpPr']/*[local-name()='cNvPr']").first.map { attribute($0,"name") }
                if name == "CFM_DATA_\(id)" { tag = try nodes(shape,".//*[local-name()='t']").map { $0.stringValue ?? "" }.joined() }
            }
            // PowerPoint copies the frame's name onto the OLE preview picture
            // when saving. That nested picture belongs to the same object.
            for picture in try nodes(root,"//*[local-name()='pic' and not(ancestor::*[local-name()='graphicFrame'])]") {
                let name = try nodes(picture,"./*[local-name()='nvPicPr']/*[local-name()='cNvPr']").first.map { attribute($0,"name") }
                if let name, name == "CFM1_\(id)" || name == "ChemOffice Drawing:\(id)" || name.hasPrefix("ChemOffice Drawing:\(id):") { candidates.append((part,picture,name.hasPrefix("ChemOffice Drawing:\(id):") ? name : tag)) }
            }
        }
    }
    try require(candidates.count == 1, L("native.219"))
    let (part,drawing,metadata) = candidates[0]
    let svgBlip = try nodes(drawing,".//*[local-name()='svgBlip']").first
    guard let blip = try svgBlip ?? nodes(drawing,".//*[local-name()='blip']").first else { throw ChemOfficeError(L("native.220")) }
    let relID = localAttribute(blip,"embed"), directory = (part as NSString).deletingLastPathComponent
    let relPath = directory + "/_rels/" + (part as NSString).lastPathComponent + ".rels"
    let rels = try nodes(xml(archive.read(relPath)),"//*[local-name()='Relationship']").filter { attribute($0,"Id") == relID && attribute($0,"TargetMode") != "External" }
    try require(rels.count == 1, L("native.221"))
    let raw = attribute(rels[0],"Target")
    var segments = [String]()
    for segment in (raw.hasPrefix("/") ? raw : directory+"/"+raw).split(separator:"/") {
        if segment == "." { continue }
        if segment == ".." { try require(!segments.isEmpty,L("native.222")); segments.removeLast() }
        else { segments.append(String(segment)) }
    }
    let target = segments.joined(separator:"/")
    let preview = try archive.read(target), portable = svgBlip != nil || target.lowercased().hasSuffix(".svg")
    if let ole = try nodes(drawing,".//*[local-name()='oleObj']").first {
        let relationships = try nodes(xml(archive.read(relPath)),"//*[local-name()='Relationship']").filter {
            attribute($0,"Id") == localAttribute(ole,"id") && attribute($0,"TargetMode") != "External" && attribute($0,"Type").hasSuffix("/oleObject")
        }
        try require(relationships.count == 1,L("native.221"))
        let rawOLE = attribute(relationships[0],"Target")
        let base = URL(fileURLWithPath:"/"+directory,isDirectory:true)
        let olePart = URL(fileURLWithPath:rawOLE,relativeTo:base).standardizedFileURL.path.dropFirst()
        let source = try CompoundFile(archive.read(String(olePart))).chemdrawSource()
        if let revision = try figureRevision(metadata) { try require(sha256(source) == revision,L("native.223")) }
        let extent = try nodes(drawing,"./*[local-name()='xfrm']/*[local-name()='ext']").first
        let dimensions: [Double] = extent.map { [Double(attribute($0,"cx")) ?? 0.0,Double(attribute($0,"cy")) ?? 0.0] } ?? []
        return SavedFigure(tag:try encodeSource(source,id:id),source:source,preview:preview,
            evidence:["ole_object":true,"prog_id":attribute(ole,"progId"),"source_bytes":source.count,"verified_part":part,"embedded_part":String(olePart),"preview_part":target,"display_size_emu":dimensions],
            aspect:nil,dimensions:dimensions)
    }
    let tag = portable ? try readCarrier(preview) : metadata
    let decoded = try decodeSource(tag)
    if let revision = try figureRevision(metadata) { try require(sha256(decoded.source) == revision,L("native.223")) }
    if portable && metadata.hasPrefix("CFM") { try require(try decodeSource(metadata).source == decoded.source, L("native.224")) }
    try require(decoded.id == id, L("native.139"))
    let vector = try portable && hasVectors(xml(preview))
    let extentPath = host == "word" ? ".//*[local-name()='extent']" : "./*[local-name()='spPr']/*[local-name()='xfrm']/*[local-name()='ext']"
    let extent = try nodes(drawing,extentPath).first
    let dimensions: [Double] = extent.map { [Double(attribute($0,"cx")) ?? 0.0, Double(attribute($0,"cy")) ?? 0.0] } ?? []
    return SavedFigure(tag:tag,source:decoded.source,preview:preview,
        evidence:["source_bytes":decoded.source.count,"preview_part":target,"verified_part":part,"portable_carrier":portable,"vector_artwork":vector,"display_size_emu":dimensions],
        aspect:vector ? try svgAspect(preview) : nil,dimensions:dimensions)
}
func verifySavedFigure(_ document: String, host: String, id: String, source: Data, expected: Data) throws -> [String:Any] {
    let saved = try readSavedFigure(document,host:host,id:id)
    try require(saved.source == source, L("native.226"))
    if let aspect = saved.aspect {
        try require(saved.dimensions.count == 2 && saved.dimensions.min()! > 0 && abs((saved.dimensions[1]/saved.dimensions[0])/aspect-1) <= 0.005, L("native.227"))
    }
    return try saved.evidence.merging(previewAgreement(saved.preview,expected)) { _,new in new }
}
