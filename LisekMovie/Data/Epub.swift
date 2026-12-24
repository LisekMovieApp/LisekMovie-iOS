import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A small tree of an XML document: names without their namespace prefix.
final class XmlNode {
    let name: String
    let attributes: [String: String]
    fileprivate(set) var children: [XmlNode] = []
    fileprivate(set) var ownText = ""

    fileprivate init(_ name: String, _ attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// Text of the node and everything in it, on one line.
    var text: String {
        var out = ownText
        for child in children { out += " " + child.text }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func children(_ name: String) -> [XmlNode] { children.filter { $0.name == name } }

    /// All nodes with this name below this one, in the document's order.
    func all(_ name: String) -> [XmlNode] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) }
    }

    /// An attribute by its name without a prefix (`epub:type` as `type`).
    subscript(_ name: String) -> String? {
        attributes[name] ?? attributes.first { $0.key.hasSuffix(":" + name) }?.value
    }

    static func parse(_ data: Data) -> XmlNode? {
        // Books often use HTML entities without declaring them: turned into numbers here.
        // The declaration part goes: nothing in it is needed, nothing is loaded from it.
        var text = String(decoding: data, as: UTF8.self)
        if let doctype = text.range(of: "<!DOCTYPE[^>\\[]*(\\[[^\\]]*\\])?\\s*>", options: [.regularExpression, .caseInsensitive]) {
            text.removeSubrange(doctype)
        }
        for (name, code) in entities { text = text.replacingOccurrences(of: "&\(name);", with: "&#\(code);") }
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldResolveExternalEntities = false
        let builder = Builder()
        parser.delegate = builder
        return parser.parse() ? builder.root : nil
    }

    private static let entities = [
        "nbsp": 160, "shy": 173, "mdash": 8212, "ndash": 8211, "hellip": 8230, "laquo": 171, "raquo": 187,
        "copy": 169, "rsquo": 8217, "lsquo": 8216, "rdquo": 8221, "ldquo": 8220,
    ]

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XmlNode?
        private var open: [XmlNode] = []

        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            // Deeper than any real book: stop reading.
            guard open.count < 200 else { return p.abortParsing() }
            let node = XmlNode(name.split(separator: ":").last.map(String.init) ?? name, attributes)
            if let parent = open.last { parent.children.append(node) } else { root = node }
            open.append(node)
        }

        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { open.removeLast() }
        func parser(_ p: XMLParser, foundCharacters text: String) { open.last?.ownText += text }
    }
}

/// An EPUB: its reading order, table of contents and files.
final class EpubBook {
    /// One chapter; `spine` is its place among all entries of the book's spine, as CFIs count.
    struct Section: Equatable {
        var path: String
        var spine: Int
        var size: Int
    }

    struct Contents: Equatable, Hashable {
        var label: String
        var section: Int
        var anchor: String?
        var depth: Int
    }

    private let zip: ZipFile
    let sections: [Section]
    private(set) var contents: [Contents] = []
    let weights: SectionWeights

    init?(_ data: Data) {
        guard let zip = ZipFile(data),
              let container = zip.read("META-INF/container.xml").flatMap(XmlNode.parse),
              let place = container.all("rootfile").first?["full-path"], !place.isEmpty,
              let package = zip.read(place).flatMap(XmlNode.parse) else { return nil }
        self.zip = zip
        let base = Self.folder(place)
        var manifest: [String: (path: String, type: String, properties: String)] = [:]
        for item in package.all("item") {
            guard let id = item["id"], let href = item["href"] else { continue }
            manifest[id] = (Self.resolve(base, href), item["media-type"] ?? "", item["properties"] ?? "")
        }
        sections = package.all("itemref").enumerated().compactMap { n, ref in
            guard let item = ref["idref"].flatMap({ manifest[$0] }),
                  item.type.contains("html") || item.path.lowercased().hasSuffix("html"),
                  let entry = zip.entries[item.path] else { return nil }
            return Section(path: item.path, spine: n, size: entry.size)
        }
        guard !sections.isEmpty else { return nil }
        weights = SectionWeights(sections.map(\.size))

        if let nav = manifest.values.first(where: { $0.properties.split(separator: " ").contains("nav") }) {
            contents = navContents(nav.path)
        }
        if contents.isEmpty {
            let named = package.all("spine").first?["toc"].flatMap { manifest[$0] }
            if let ncx = named ?? manifest.values.first(where: { $0.type == "application/x-dtbncx+xml" }) { contents = ncxContents(ncx.path) }
        }
    }

    func read(_ path: String) -> Data? { zip.read(path) }
    func section(of path: String) -> Int? { sections.firstIndex { $0.path == path } }

    /// The section of a saved CFI: the last one at or before its place in the spine.
    func section(cfi: String) -> Int? {
        guard let spine = Locator.spine(cfi) else { return nil }
        return sections.lastIndex { $0.spine <= spine } ?? 0
    }

    /// EPUB 3: the `<nav epub:type="toc">` list.
    private func navContents(_ path: String) -> [Contents] {
        guard let navs = zip.read(path).flatMap(XmlNode.parse)?.all("nav"),
              let toc = navs.first(where: { $0["type"] == "toc" }) ?? navs.first else { return [] }
        var out: [Contents] = []
        func walk(_ list: XmlNode, _ depth: Int) {
            for li in list.children("li") {
                if let link = li.children("a").first { add(&out, link.text, path, link["href"], depth) }
                for inner in li.children("ol") { walk(inner, depth + 1) }
            }
        }
        for list in toc.children("ol") { walk(list, 0) }
        return out
    }

    /// EPUB 2: the NCX `navMap`.
    private func ncxContents(_ path: String) -> [Contents] {
        guard let map = zip.read(path).flatMap(XmlNode.parse)?.all("navMap").first else { return [] }
        var out: [Contents] = []
        func walk(_ parent: XmlNode, _ depth: Int) {
            for point in parent.children("navPoint") {
                add(&out, point.children("navLabel").first?.text ?? "", path, point.children("content").first?["src"], depth)
                walk(point, depth + 1)
            }
        }
        walk(map, 0)
        return out
    }

    private func add(_ out: inout [Contents], _ label: String, _ from: String, _ href: String?, _ depth: Int) {
        guard let href, !label.isEmpty else { return }
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let section = section(of: Self.resolve(Self.folder(from), parts[0])) else { return }
        out.append(Contents(label: label, section: section, anchor: parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil, depth: depth))
    }

    private static func folder(_ path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }

    /// A path inside the archive: `href` as seen from the folder `base`. Never leaves it.
    static func resolve(_ base: String, _ href: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        var parts = decoded.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for part in decoded.split(separator: "/") {
            switch part {
            case ".": break
            case "..": _ = parts.popLast()
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    static func mime(_ path: String) -> String {
        switch path.split(separator: ".").last?.lowercased() {
        case "xhtml", "xht": return "application/xhtml+xml"
        case "html", "htm": return "text/html"
        case "css": return "text/css"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "webp": return "image/webp"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}

/// Places in books, written as the web and desktop readers write them, so a book goes on
/// in any of them: an EPUB CFI, `pos:0.12345` for texts, `page:N` for comics and PDF.
enum Locator {
    /// The start of an entry of the spine (counted from 0).
    static func epub(spine: Int) -> String { "epubcfi(/6/\((spine + 1) * 2)!/4)" }

    /// The entry of the spine a CFI such as `epubcfi(/6/14[ch05]!/4/2/1:0)` is in.
    static func spine(_ cfi: String) -> Int? {
        guard cfi.hasPrefix("epubcfi(") else { return nil }
        let steps = cfi.dropFirst(8).prefix { $0 != "!" }.split(separator: "/")
        guard steps.count >= 2, steps[0] == "6", let n = Int(steps[1].prefix { $0.isNumber }), n >= 2, n % 2 == 0 else { return nil }
        return n / 2 - 1
    }

    static func pos(_ fraction: Double) -> String { String(format: "pos:%.5f", min(max(fraction, 0), 1)) }

    static func fraction(_ locator: String) -> Double? {
        guard locator.hasPrefix("pos:"), let value = Double(locator.dropFirst(4)), value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }

    /// `page` counts from 0, the locator from 1.
    static func page(_ page: Int) -> String { "page:\(page + 1)" }

    static func page(_ locator: String) -> Int? {
        guard locator.hasPrefix("page:"), let n = Int(locator.dropFirst(5)) else { return nil }
        return max(n - 1, 0)
    }
}

/// Sections weighted by size: a place in one of them as a share of the whole book, and back.
struct SectionWeights {
    private let sizes: [Double]
    private let starts: [Double]
    private let total: Double

    init(_ sizes: [Int]) {
        self.sizes = sizes.map { Double(max($0, 1)) }
        var sum = 0.0
        starts = self.sizes.map { size in
            defer { sum += size }
            return sum
        }
        total = max(sum, 1)
    }

    func fraction(_ section: Int, _ inside: Double) -> Double {
        guard sizes.indices.contains(section) else { return 1 }
        return min((starts[section] + sizes[section] * min(max(inside, 0), 1)) / total, 1)
    }

    /// The place in `section` of a share of the whole book, when it falls into it.
    func inside(_ section: Int, _ fraction: Double) -> Double? {
        guard sizes.indices.contains(section) else { return nil }
        let place = (min(max(fraction, 0), 1) * total - starts[section]) / sizes[section]
        return (-0.02...1.02).contains(place) ? min(max(place, 0), 1) : nil
    }

    func locate(_ fraction: Double) -> (section: Int, inside: Double) {
        let at = min(max(fraction, 0), 1) * total
        let n = starts.lastIndex { $0 <= at } ?? 0
        return (n, sizes.isEmpty ? 0 : min((at - starts[n]) / sizes[n], 1))
    }
}
