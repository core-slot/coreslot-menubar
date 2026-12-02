import Foundation
import Testing
@testable import CoreslotMenubar

@Suite struct DisclosureTests {
    // Mutation: a block starts open; red, for each block.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func closedUntilClicked(_ block: Disclosures.Block) {
        let d = Disclosures()
        #expect(!d[block].isOpen && d[block].state == "collapsed" && d[block].chevronDegrees == 0)
    }

    // Mutation: the bar's click only opens (`if !isOpen { toggle }`); the second does not close, red.
    // Mutation: the line's click does nothing; red. Mutation: one block's click toggles the other; red.
    // Mutation: read out "collapsed" whatever the state; red.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func theBarTheLegendAndTheLineDriveOneState(_ block: Disclosures.Block) {
        var d = Disclosures()
        let opened = d.barClicked(block)
        #expect(opened && d[block].isOpen && d[block].state == "expanded" && d[block].chevronDegrees == 90)
        #expect(!d[block == .outside ? .docker : .outside].isOpen)
        let reopened = d.barClicked(block)
        #expect(!reopened && !d[block].isOpen)
        d.barClicked(block)
        d.lineClicked(block)
        #expect(d == Disclosures())
        d.lineClicked(block)
        #expect(d[block].isOpen)
    }

    // Mutation: animate under Reduce Motion; red. Mutation: never animate; red.
    @Test func reduceMotionOpensAtOnce() {
        #expect(Disclosures.animation(reduceMotion: true) == nil && Disclosures.animation(reduceMotion: false) != nil)
    }

    // Mutation: drop the reset; red.
    @Test func closingThePopoverClosesBoth() {
        var d = Disclosures()
        d.barClicked(.outside)
        d.lineClicked(.docker)
        d.popoverClosed()
        #expect(d == Disclosures())
    }

    // Mutation: read the other block's state (`self[docker ? .outside : .docker]`); red.
    // Mutation: sharpen every part while a block is open; the plain parts go sharp, red.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func eachFamilySharpensWithItsOwnBlock(_ block: Disclosures.Block) {
        var d = Disclosures()
        let (mine, other) = block == .docker ? (true, false) : (false, true)
        #expect(!d.sharpens(.zone(docker: mine, index: 0)))
        d.lineClicked(block)
        #expect(d.sharpens(.zone(docker: mine, index: 2)) && !d.sharpens(.zone(docker: other, index: 2)))
        #expect(!d.sharpens(.outside) && !d.sharpens(.docker))
    }

    // Mutation: one hue for every zone of a family; red. Mutation: Docker's hues outside's; red.
    @Test func eachZoneHasItsOwnHueAndTheFamiliesShareNone() {
        let (outside, docker) = (Palette.outsideHues, Palette.dockerHues)
        // Outside's sixth is Other's.
        for (hues, n) in [(outside, 6), (docker, 5)] {
            #expect(hues.count == n && Set(hues.map(\.light)).count == n && Set(hues.map(\.dark)).count == n)
        }
        #expect(Set(outside.map(\.light)).isDisjoint(with: docker.map(\.light)) && Set(outside.map(\.dark)).isDisjoint(with: docker.map(\.dark)))
    }
}

@Suite struct WindowBackgroundTests {
    // In 0.2.1 the bar's label had a `.regularMaterial` background, and while it showed, the menu
    // bar extra's whole window turned see-through. No view of the app draws on a material.
    // Mutation: put back `.background(.regularMaterial, …)` on the label; red.
    @Test func noViewDrawsOnAMaterial() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/CoreslotMenubar")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" })
        #expect(files.count > 10)
        let materials = ["ultraThinMaterial", "thinMaterial", "regularMaterial", "thickMaterial", "ultraThickMaterial", "barMaterial", "Material."]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for m in materials { #expect(!text.contains(m), "\(file.lastPathComponent) uses \(m)") }
        }
    }
}
