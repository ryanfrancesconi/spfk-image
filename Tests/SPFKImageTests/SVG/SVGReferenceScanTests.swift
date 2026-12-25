// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import Testing

@testable import SPFKImage

/// SVG documents whose references loop, multiply or do neither, as strings.
enum SVGReferenceFixtures {
    static let namespaces = #"xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink""#

    static func document(_ body: String) -> String {
        "<svg \(namespaces) width=\"10\" height=\"10\">\(body)</svg>"
    }

    /// `count` groups, each drawing the next and the last drawing the first.
    static func useLoop(count: Int = 2, attribute: String = "xlink:href") -> String {
        document((0 ..< count).map { ##"<g id="n\##($0)"><use \##(attribute)="#n\##(($0 + 1) % count)"/></g>"## }.joined())
    }

    /// A shape, then `depth` levels each using the level below ten times, in `<defs>`. The last
    /// level, `l<depth>`, draws (10^(depth + 1) - 1) / 9 instances.
    static func tenWideDefinitions(depth: Int) -> String {
        var body = #"<defs><rect id="l0" width="1" height="1"/>"#
        for level in 1 ... depth {
            body += #"<g id="l\#(level)">"#
            body += String(repeating: ##"<use xlink:href="#l\##(level - 1)"/>"##, count: 10)
            body += "</g>"
        }
        return body + "</defs>"
    }

    static func tenWide(depth: Int) -> String {
        document(tenWideDefinitions(depth: depth) + ##"<use xlink:href="#l\##(depth)"/>"##)
    }

    /// `uses` drawings of a three-deep nesting inside one group: 1 + uses x 1,111 instances.
    static func tenWideThreeDeep(uses: Int) -> String {
        document(
            tenWideDefinitions(depth: 3)
                + #"<g id="all">"# + String(repeating: ##"<use xlink:href="#l3"/>"##, count: uses) + "</g>"
        )
    }

    /// `length` groups, each using the next, ending at a shape.
    static func chain(length: Int) -> String {
        var body = ""
        for index in 0 ..< length {
            body += ##"<g id="c\##(index)"><use xlink:href="#c\##(index + 1)"/></g>"##
        }
        return document(body + #"<rect id="c\#(length)" width="1" height="1"/>"#)
    }

    static let patternLoop = document(
        """
        <defs>
        <pattern id="p" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="2" height="2" fill="url(#q)"/></pattern>
        <pattern id="q" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="2" height="2" fill="url(#p)"/></pattern>
        </defs>
        <rect width="10" height="10" fill="url(#p)"/>
        """
    )
}

struct SVGReferenceScanTests {
    private typealias Fixtures = SVGReferenceFixtures

    private func isSafe(_ text: String) -> Bool {
        SVGReferenceScan.isSafe(Data(text.utf8))
    }

    // MARK: - Refused

    @Test func aUseLoopIsRefused() {
        #expect(!isSafe(Fixtures.useLoop(count: 2)))
        #expect(!isSafe(Fixtures.useLoop(count: 3)))
    }

    @Test func aLoopThroughASymbolIsRefused() {
        let text = Fixtures.document(
            """
            <symbol id="s"><use xlink:href="#t"/></symbol>
            <symbol id="t"><use xlink:href="#s"/></symbol>
            <use xlink:href="#s"/>
            """
        )

        #expect(!isSafe(text))
    }

    @Test func aHundredThousandInstancesAreRefused() {
        #expect(!isSafe(Fixtures.tenWide(depth: 5)))
    }

    @Test func aChainOfTwentyThousandIsRefusedWithoutRecursing() {
        #expect(!isSafe(Fixtures.chain(length: 20000)))
    }

    @Test func aChainDeeperThanTheLimitIsRefused() {
        #expect(!isSafe(Fixtures.chain(length: 100)))
    }

    @Test func aPatternLoopIsRefused() {
        #expect(!isSafe(Fixtures.patternLoop))
    }

    @Test func textThatIsNotXMLIsRefused() {
        #expect(!isSafe("not an svg #1"))
    }

    @Test func aLoopFollowedByAnUnclosedTagIsRefused() {
        #expect(!isSafe(Fixtures.useLoop().replacingOccurrences(of: "</svg>", with: "<g>")))
    }

    static let loopSpellings: [(name: String, data: Data)] = {
        let svg = "http://www.w3.org/2000/svg"
        let xlink = "http://www.w3.org/1999/xlink"
        let extra = #"<rect id="x" width="1" height="1"/>"#

        let texts: [(String, String)] = [
            ("xlink:href only", Fixtures.useLoop(attribute: "xlink:href")),
            ("href only", Fixtures.useLoop(attribute: "href")),
            (
                "href and xlink:href naming different targets",
                Fixtures.document(
                    ##"<g id="a"><use href="#x" xlink:href="#b"/></g><g id="b"><use href="#x" xlink:href="#a"/></g>"## + extra
                )
            ),
            (
                "a foreign prefix",
                ##"<svg xmlns="\##(svg)" xmlns:z="\##(xlink)"><g id="a"><use z:href="#b"/></g><g id="b"><use z:href="#a"/></g></svg>"##
            ),
            ("HREF", Fixtures.useLoop(attribute: "HREF")),
            (
                "xml:id",
                Fixtures.document(##"<g xml:id="a"><use xlink:href="#b"/></g><g xml:id="b"><use xlink:href="#a"/></g>"##)
            ),
            (
                "an entity target",
                ##"<!DOCTYPE svg [<!ENTITY t "#b">]><svg xmlns="\##(svg)">"##
                    + ##"<g id="a"><use href="&t;"/></g><g id="b"><use href="#a"/></g></svg>"##
            ),
            (
                "a character reference target",
                Fixtures.document(##"<g id="a"><use href="&#35;b"/></g><g id="b"><use href="&#35;a"/></g>"##)
            ),
            (
                "padded with spaces",
                Fixtures.document(##"<g id="a"><use href="  #b "/></g><g id="b"><use href=" #a  "/></g>"##)
            ),
            (
                "an svg: prefix on every element",
                ##"<svg:svg xmlns:svg="\##(svg)"><svg:g id="a"><svg:use href="#b"/></svg:g>"##
                    + ##"<svg:g id="b"><svg:use href="#a"/></svg:g></svg:svg>"##
            ),
        ]

        var spellings = texts.map { (name: $0.0, data: Data($0.1.utf8)) }
        let wide = #"<?xml version="1.0" encoding="UTF-16"?>"# + Fixtures.useLoop()
        spellings.append((name: "UTF-16", data: wide.data(using: .utf16) ?? Data()))
        return spellings
    }()

    @Test(arguments: loopSpellings.map(\.name))
    func aLoopIsRefusedHoweverItIsSpelled(name: String) throws {
        let spelling = try #require(Self.loopSpellings.first { $0.name == name })

        #expect(!spelling.data.isEmpty)
        #expect(!SVGReferenceScan.isSafe(spelling.data))
    }

    // MARK: - Passed

    @Test func aDocumentWithNoReferencesPasses() {
        #expect(isSafe(Fixtures.document(##"<rect id="r" width="10" height="10" fill="#ff0000"/>"##)))
    }

    @Test func oneShapeUsedFiveHundredTimesPasses() {
        let uses = String(repeating: ##"<use xlink:href="#r"/>"##, count: 500)

        #expect(isSafe(Fixtures.document(#"<defs><rect id="r" width="1" height="1"/></defs>"# + uses)))
    }

    @Test func aGradientChainPasses() {
        let text = Fixtures.document(
            """
            <defs>
            <linearGradient id="g1" xlink:href="#g2"/>
            <linearGradient id="g2" xlink:href="#g3"/>
            <linearGradient id="g3"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient>
            </defs>
            <rect width="10" height="10" fill="url(#g1)"/>
            """
        )

        #expect(isSafe(text))
    }

    @Test func aUseNamingItselfPasses() {
        #expect(isSafe(Fixtures.document(##"<use id="u" xlink:href="#u"/>"##)))
    }

    @Test func anIDNestedInsideTheSameIDPasses() {
        let text = Fixtures.document(
            ##"<g id="Page-1"><g id="Page-1"><rect width="10" height="10" fill="#000000"/></g></g><use xlink:href="#Page-1"/>"##
        )

        #expect(isSafe(text))
    }

    @Test func idsInsideACommentAndCDATAAreNotRead() {
        let text = Fixtures.document(
            ##"<!-- <g id="a"><use href="#b"/></g> --><desc><![CDATA[<g id="b"><use href="#a"/></g>]]></desc>"##
                + ##"<g id="a"/><g id="b"/>"##
        )

        #expect(isSafe(text))
    }

    @Test func elevenThousandInstancesPass() {
        #expect(isSafe(Fixtures.tenWide(depth: 4)))
    }

    @Test func aFileThatCannotHoldAReferenceIsPassedWithoutAParse() {
        #expect(isSafe("<svg><g></svg"))
    }
}
