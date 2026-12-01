// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation

/// Builds an SVG's reference graph as `XMLParser` reads it. Node 0 is the document; every element
/// declaring an id is a node of its own, so an id declared twice is two nodes.
///
/// Element names are never tested and attribute names are compared lowercased: CoreSVG follows
/// `href` under any prefix and in any case, and reads `xml:id` as an id.
final class SVGReferenceCollector: NSObject, XMLParserDelegate {
    private var edges: [[Int]] = [[]]
    private var nodesByID: [String: [Int]] = [:]
    private var references: [(from: Int, target: String)] = []

    /// The nearest node at or above each open element.
    private var openNodes: [Int] = [0]

    /// Each node's outgoing edges: the id-bearing elements directly beneath it, and every
    /// declaration of each id it or its id-less descendants reference. A node's reference to
    /// itself is left out.
    var graph: [[Int]] {
        var graph = edges

        for reference in references {
            for target in nodesByID[reference.target] ?? [] where target != reference.from {
                graph[reference.from].append(target)
            }
        }

        return graph
    }

    func parser(
        _: XMLParser,
        didStartElement _: String,
        namespaceURI _: String?,
        qualifiedName _: String?,
        attributes: [String: String]
    ) {
        var current = openNodes[openNodes.count - 1]
        let named = attributes.map { (name: $0.key.lowercased(), value: $0.value) }

        if let id = named.first(where: { Self.declaresID($0.name) && !$0.value.isEmpty })?.value {
            edges.append([])
            let node = edges.count - 1
            nodesByID[id, default: []].append(node)

            // Not from the document: what it draws is what it references.
            if current != 0 { edges[current].append(node) }
            current = node
        }

        openNodes.append(current)

        var targets: Set<String> = []

        for (name, value) in named where !Self.declaresID(name) {
            if name == "href" || name.hasSuffix(":href") {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("#") { targets.insert(String(trimmed.dropFirst())) }
            } else if value.contains("(") {
                Self.collectURLTargets(in: value, into: &targets)
            }
        }

        for target in targets {
            references.append((current, target))
        }
    }

    func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) {
        openNodes.removeLast()
    }

    private static func declaresID(_ name: String) -> Bool {
        name == "id" || name == "xml:id"
    }

    /// The target of every `url(#...)` in an attribute value, `style` included.
    private static func collectURLTargets(in text: String, into targets: inout Set<String>) {
        let padding = CharacterSet(charactersIn: " \t\r\n'\"")
        var rest = Substring(text)

        while let open = rest.range(of: "url(", options: .caseInsensitive) {
            rest = rest[open.upperBound...]
            guard let close = rest.firstIndex(of: ")") else { break }

            let inner = rest[..<close].trimmingCharacters(in: padding)
            if inner.hasPrefix("#") { targets.insert(String(inner.dropFirst())) }
            rest = rest[close...]
        }
    }
}
