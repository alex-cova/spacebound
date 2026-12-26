import Foundation

/// The attributes in a jar's `META-INF/MANIFEST.MF`.
public struct JarManifest: Sendable {
    public private(set) var main: [String: String] = [:]
    /// Those of an entry, by its path. A package has the path of its directory.
    public private(set) var entries: [String: [String: String]] = [:]

    public init(_ data: Data) {
        var section: [String: String] = [:]
        var line = ""
        var isMain = true
        func addLine() {
            guard let colon = line.firstIndex(of: ":") else { return }
            section[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        func addSection() {
            if isMain {
                main = section
            } else if let name = section["Name"] {
                entries[name, default: [:]].merge(section, uniquingKeysWith: { _, last in last })
            }
            isMain = false
            section = [:]
        }
        for next in String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        {
            // A space continues a line, and an empty line ends a section.
            if next.hasPrefix(" ") {
                line += next.dropFirst()
                continue
            }
            addLine()
            line = String(next)
            if next.isEmpty, isMain || !section.isEmpty { addSection() }
        }
        addLine()
        if isMain || !section.isEmpty { addSection() }
    }

    /// An attribute of a package, which can be that of the whole jar.
    public func attribute(_ name: String, ofPackage package: String) -> String? {
        entries[package + "/"]?[name] ?? main[name]
    }
}
