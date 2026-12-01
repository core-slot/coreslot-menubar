import Testing
@testable import CoreslotMenubar

@Suite struct DockerDisclosureTests {
    // Mutation: start open; red.
    @Test func closedUntilClicked() {
        let d = DockerDisclosure()
        #expect(!d.isOpen && d.state == "collapsed" && d.chevron == "chevron.right")
    }

    // Mutation: the bar's click toggles as the line's does; its second click closes the block, red.
    // Mutation: the line only opens; it does not close the block again, red.
    // Mutation: read out "collapsed" whatever the state; red.
    @Test func theBarOnlyOpensTheLineOpensAndCloses() {
        var d = DockerDisclosure()
        d.open()
        d.open()
        #expect(d.isOpen && d.state == "expanded" && d.chevron == "chevron.down")
        d.toggle()
        #expect(!d.isOpen)
        d.toggle()
        #expect(d.isOpen)
        d.close()
        #expect(d == DockerDisclosure())
    }
}
