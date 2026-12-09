import CoreslotKit
import Foundation
import SwiftUI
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
}

@Suite struct PaletteTests {
    // Mutation: give the jobs green, outside's third; red. Mutation: give them teal, cyan's twin; red.
    // Mutation: one colour for two zones; red. Mutation: a reason, chip or badge tone back to blue
    // (`case .cyan: .blue`); red. Mutation: the header's tight dot back to yellow; red.
    // Orange means memory is short or tight: no zone or job has it. Mutation: orange back among the
    // zones; red. Mutation: orange among the jobs; red.
    @MainActor @Test func noJobColourOrItsTwinColoursAnythingElse() {
        let twins: [Color: Color] = [.pink: .red, .red: .pink, .cyan: .teal, .teal: .cyan]
        let jobs = Set(Palette.jobColors + Palette.jobColors.compactMap { twins[$0] })
        let bar = Palette.zoneColors + [Palette.docker, Palette.coreslot, Palette.compressed, Palette.free, .orange]
        // Red, pink's twin, is kept where it means danger: a reason, a badge, the header's dot; never on the bar.
        let tones = ReasonTone.allCases.map(toneColor) + [PopoverModel.Tone.calm, .tight, .critical, .unknown].map(HeaderView.dot)
        #expect(Palette.jobColors.count == 4 && Set(Palette.jobColors).count == 4)
        #expect(Palette.zoneColors.count == 5 && Set(Palette.zoneColors).count == 5 && Palette.zoneColors[Palette.otherIndex] == .gray)
        #expect(Palette.zoneColors.count == Zone.named + 1 && !(Palette.zoneColors + Palette.jobColors).contains(.orange))
        // Closed, outside and Docker are two greys well apart, and apart from the reserve's and from
        // the grey of an open block's rest. Mutation: outside in Other's grey; red. Mutation: the
        // greys of 0.3.0's successor, systemGray and slate; red. Mutation: coreslot's reserved part
        // in its use's colour, or a job's; red.
        #expect(Set([Palette.fill(.outside), Palette.fill(.docker), Palette.fill(.reserve), Palette.fill(.zone(docker: true, index: Palette.otherIndex))]).count == 4)
        func apart(_ a: UInt32, _ b: UInt32) -> Double {
            var sum = 0.0
            for shift: UInt32 in [16, 8, 0] {
                let d = Double(Int((a >> shift) & 0xFF) - Int((b >> shift) & 0xFF))
                sum += d * d
            }
            return sum.squareRoot()
        }
        #expect(apart(Palette.outsideHue.light, Palette.dockerHue.light) > 90)
        #expect(apart(Palette.outsideHue.dark, Palette.dockerHue.dark) > 90)
        #expect(Palette.fill(.reserved(short: false)) != Palette.fill(.used) && Palette.fill(.holdReserved(color: 0)) != Palette.fill(.hold(color: 0)))
        // Free memory and the reserve are light in the dark too, so they read as room in both.
        // Mutation: the old dark green, or a dark grey reserve; red.
        func luminance(_ v: UInt32) -> Double {
            let (r, g, b): (Double, Double, Double) = (Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF))
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        #expect([Palette.freeHue, Palette.reserveHue].allSatisfy { luminance($0.light) > 180 && luminance($0.dark) > 150 } && Palette.freeHue != Palette.reserveHue)
        #expect(jobs.isDisjoint(with: bar) && jobs.subtracting([.red]).isDisjoint(with: tones))
    }

    // Hatched is what coreslot does not manage: outside, Docker and the custom reserve; coreslot's
    // own parts and free memory are flat. Mutation: draw zones solid (drop `.zone` from the
    // hatched); red. Mutation: hatch a job's use; red. Mutation: draw compressed memory solid;
    // red. Mutation: hatch coreslot's reserved part; red. Mutation: leave the reserve flat; red.
    @Test func hatchedIsWhatCoreslotDoesNotManage() {
        let plain: [MemoryModel.Kind] = [.hold(color: 0), .holdReserved(color: 0), .used, .reserved(short: false), .reserved(short: true), .room]
        let hatched: [MemoryModel.Kind] = [.reserve, .outside, .zone(docker: false, index: 0), .zone(docker: true, index: 4), .docker, .compressed]
        #expect(plain.allSatisfy { !Palette.hatched($0) } && hatched.allSatisfy(Palette.hatched))
    }

    // The hatching is broad bands, each half the part's height wide, rising left to right with no
    // gap between the two tones, cut to the part, and in step from one part to the next.
    // Mutation: bands 1.5 pt wide; red. Mutation: no cut to the part; red. Mutation: falling
    // bands; red. Mutation: each part starts its bands afresh; red. Mutation: start the bands at
    // the part's left edge, losing the top-left one; red. Mutation: stop a band early, losing the
    // bottom-right one; red. Mutation: swap the two tones, or drop the lighter one; red.
    @Test func theHatchingIsBroadBandsCutToThePart() {
        let bands = Palette.bands(CGRect(x: 0, y: 0, width: 60, height: 14))
        #expect(CGRect(x: 0, y: 0, width: 60, height: 14).insetBy(dx: -0.01, dy: -0.01).contains(bands.boundingRect))
        let bottom = stride(from: 0.5, through: 27.5, by: 1).map { bands.contains(CGPoint(x: $0, y: 13.9)) }
        #expect(bottom == (0..<28).map { $0 % 14 < 7 })
        #expect(bands.contains(CGPoint(x: 6.5, y: 10.4)) && !bands.contains(CGPoint(x: 0.5, y: 10.4)))
        #expect(Palette.bands(CGRect(x: 75, y: 0, width: 30, height: 14)).contains(CGPoint(x: 84.5, y: 13.9)))
        #expect(bands.contains(CGPoint(x: 0.5, y: 0.5)) && bands.contains(CGPoint(x: 59.5, y: 13.9)))
        var sketch = Sketcher(), rect = CGRect(x: 0, y: 0, width: 60, height: 14)
        Palette.hatch(&sketch, rect, .cyan)
        guard case .fill(let base, let light) = sketch.items.first, case .fill(let deep, let dark) = sketch.items.last else { Issue.record("not two fills"); return }
        #expect(sketch.items.count == 2 && base == Path(rect) && light == .cyan.opacity(0.45) && deep == bands && dark == .cyan.opacity(0.65))
    }

    // Two parts side by side are parted by a 1 pt gap, cut from the wider of the two, so a part
    // under 2 pt still shows; none between two parts under 3 pt, nor where they do not touch.
    // Mutation: cut half from each; red. Mutation: always cut the left part; red. Mutation: part
    // two narrow parts; red. Mutation: part parts that do not touch; red. Mutation: keep the
    // empty parts, cutting both sides of one; red.
    @Test func neighboursArePartedWithoutLosingANarrowPart() {
        let r = { (x: CGFloat, w: CGFloat) in CGRect(x: x, y: 0, width: w, height: 4) }
        #expect(Palette.parted([r(0, 40), r(40, 1.5), r(41.5, 0), r(41.5, 58.5)]) == [r(0, 39), r(40, 1.5), r(41.5, 0), r(42.5, 57.5)])
        #expect(Palette.parted([r(0, 2), r(2, 2), r(10, 20)]) == [r(0, 2), r(2, 2), r(10, 20)])
        #expect(Palette.parted([r(0, 40), r(40, 0), r(40, 60)]) == [r(0, 40), r(40, 0), r(41, 59)])
    }

    // A wait's hatch is drawn only where no reason covers it, so the gap between them is clear.
    // Mutation: leave the wait whole; red. Mutation: drop the piece after the last reason; red.
    @Test func aWaitIsCutWhereItsReasonsAre() {
        let r = { (x: CGFloat, w: CGFloat) in CGRect(x: x, y: 0, width: w, height: 4) }
        #expect(Palette.minus(r(0, 100), [r(60, 10), r(20, 10)]) == [r(0, 20), r(30, 30), r(70, 30)])
        #expect(Palette.minus(r(0, 10), [r(0, 10)]).isEmpty)
    }

    // A closed block is one part of the bar in its own colour, named as its legend item; open, its
    // zones, the VM's rest among them in a kind of its own. Mutation: never merge; red. Mutation:
    // merge Docker's zones into outside's; red. Mutation: leave compressed memory apart; red.
    // Mutation: keep a zone's text; red. Mutation: leave the open VM's rest in Docker's kind, or
    // outside's open rest in outside's; red.
    @Test func aClosedBlockIsOnePart() {
        let parts: [(MemoryModel.Kind, Double, String)] = [(.zone(docker: false, index: 0), 0.2, "Safari"), (.compressed, 0.1, "compressed"),
            (.outside, 0.1, "outside 19.2 GiB"), (.zone(docker: true, index: 0), 0.05, "db"), (.docker, 0.05, "Docker 4.8 GiB"), (.used, 0.5, "coreslot")]
        let bar = parts.enumerated().map { MemoryModel.Segment(id: $0, kind: $1.0, fraction: $1.1, hover: $1.2) }
        let closed = MemoryModel.collapsed(bar, outside: false, docker: false)
        #expect(closed.map(\.kind) == [.outside, .docker, .used] && closed.map(\.id) == [0, 1, 2])
        #expect(closed.map(\.hover) == ["outside 19.2 GiB", "Docker 4.8 GiB", "coreslot"] && abs(closed[0].fraction - 0.4) < 1e-9)
        #expect(MemoryModel.collapsed(bar, outside: true, docker: false).map(\.kind) == [.zone(docker: false, index: 0), .compressed, .zone(docker: false, index: Palette.otherIndex), .docker, .used])
        #expect(MemoryModel.collapsed(bar, outside: false, docker: true).map(\.kind) == [.outside, .zone(docker: true, index: 0), .zone(docker: true, index: Palette.otherIndex), .used])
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
