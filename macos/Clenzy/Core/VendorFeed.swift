import Foundation

final class VendorFeed: NSObject, XMLParserDelegate {
    private var inside = false
    private var fields: [String:String] = [:]
    private var key = ""
    private var text = ""
    private(set) var versions: [String] = []
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String : String] = [:]) {
        key = elementName
        text = ""
        if elementName == "item" { inside = true; fields = [:] }
        if inside, elementName == "enclosure" {
            for (k,v) in attributes where fields[k] == nil { fields[k] = v }
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inside else { return }
        if elementName == key, elementName.hasPrefix("sparkle:") { fields[key] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard elementName == "item" else { return }
        inside = false
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let system = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        guard (fields["sparkle:channel"] ?? "").isEmpty,
              (fields["sparkle:minimumSystemVersion"] ?? "0").compare(system, options: .numeric) != .orderedDescending,
              fields["sparkle:maximumSystemVersion"].map({ $0.compare(system, options: .numeric) != .orderedAscending }) ?? true,
              let version = fields["sparkle:shortVersionString"] ?? fields["sparkle:version"],
              version.range(of: #"^[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil else { return }
        versions.append(version)
    }
    static func latest(_ data: Data) -> String? {
        guard data.count <= 4_000_000 else { return nil }
        let parser = XMLParser(data: data), feed = VendorFeed()
        parser.delegate = feed
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return nil }
        return feed.versions.max { $0.compare($1, options: .numeric) == .orderedAscending }
    }
}
