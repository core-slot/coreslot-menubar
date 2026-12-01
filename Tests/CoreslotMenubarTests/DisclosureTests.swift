import Testing
@testable import CoreslotMenubar

@Suite struct DisclosureTests {
    // Mutation: a block starts open; red, for each block.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func closedUntilClicked(_ block: Disclosures.Block) {
        let d = Disclosures()
        #expect(!d[block].isOpen && d[block].state == "collapsed" && d[block].chevron == "chevron.right")
    }

    // Mutation: the bar's click only opens (`if !isOpen { toggle }`); the second does not close, red.
    // Mutation: the line's click does nothing; red. Mutation: one block's click toggles the other; red.
    // Mutation: read out "collapsed" whatever the state; red.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func theBarTheLegendAndTheLineDriveOneState(_ block: Disclosures.Block) {
        var d = Disclosures()
        let opened = d.barClicked(block)
        #expect(opened && d[block].isOpen && d[block].state == "expanded" && d[block].chevron == "chevron.down")
        #expect(!d[block == .outside ? .docker : .outside].isOpen)
        let reopened = d.barClicked(block)
        #expect(!reopened && !d[block].isOpen)
        d.barClicked(block)
        d.lineClicked(block)
        #expect(d == Disclosures())
        d.lineClicked(block)
        #expect(d[block].isOpen)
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
}
