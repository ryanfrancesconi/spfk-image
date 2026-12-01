// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation

/// Reads an SVG's internal references and says whether drawing it is bounded.
///
/// CoreSVG recurses without end on elements that reference each other in a loop, and draws every
/// instance of a `<use>` nested many times over.
enum SVGReferenceScan {
    /// The most elements one node may draw, itself and everything it reaches included.
    static let instanceLimit = 20000

    /// The longest run of references and id-bearing containers from any node.
    static let depthLimit = 64

    /// Whether `data` parses as XML and its references neither loop nor pass a limit.
    static func isSafe(_ data: Data) -> Bool {
        guard canHoldReference(data) else { return true }

        let collector = SVGReferenceCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        parser.shouldResolveExternalEntities = false

        guard parser.parse() else { return false }

        return isBounded(collector.graph)
    }

    /// A reference needs a `#`, written out or as a character or entity reference. That holds for
    /// the bytes only in an ASCII-compatible encoding, so UTF-16 and UTF-32 always answer `true`.
    private static func canHoldReference(_ data: Data) -> Bool {
        let head = data.prefix(4)

        if head.contains(0) || head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) {
            return true
        }

        return data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            return memchr(base, 0x23, bytes.count) != nil || memchr(base, 0x26, bytes.count) != nil
        }
    }

    /// Whether `graph` has no cycle and no node over a limit. The walk keeps its own stack: a
    /// chain of references can be as long as the file allows.
    private static func isBounded(_ graph: [[Int]]) -> Bool {
        enum State { case unseen, open, done }

        var state = [State](repeating: .unseen, count: graph.count)
        var instances = [Int](repeating: 1, count: graph.count)
        var depth = [Int](repeating: 0, count: graph.count)

        for root in graph.indices where state[root] == .unseen {
            var walk: [(node: Int, next: Int)] = [(root, 0)]
            state[root] = .open

            while let top = walk.last {
                let children = graph[top.node]

                if top.next < children.count {
                    walk[walk.count - 1].next += 1
                    let child = children[top.next]

                    switch state[child] {
                    case .open: return false
                    case .unseen:
                        state[child] = .open
                        walk.append((child, 0))
                    case .done: break
                    }
                } else {
                    var total = 1
                    var deepest = 0

                    for child in children {
                        total = min(instanceLimit + 1, total + instances[child])
                        deepest = max(deepest, depth[child] + 1)
                    }

                    guard total <= instanceLimit, deepest <= depthLimit else { return false }

                    instances[top.node] = total
                    depth[top.node] = deepest
                    state[top.node] = .done
                    walk.removeLast()
                }
            }
        }

        return true
    }
}
