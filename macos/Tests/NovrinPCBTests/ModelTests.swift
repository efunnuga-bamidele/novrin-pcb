import AppKit
import Foundation
import PCBCore
import Testing
@testable import NovrinPCB

@MainActor private func ready(_ m: BoardModel) async { for _ in 0..<1500 where !m.isChecked { try? await Task.sleep(for: .milliseconds(20)) } }

@MainActor @Suite(.serialized) struct ModelTests {
    @Test func typingIsOneStepAndCountsFromTheBeginning() {
        let m = BoardModel(Samples.blinker), before = m.board
        for v in [2, 24, 240] { m.setSize(v * mm, 32 * mm) }
        #expect(m.board.box?.width == 240 * mm)
        m.undo()
        #expect(m.board.outline == before.outline && m.undoTitle == nil)
        m.redo()
        #expect(m.board.box?.width == 240 * mm)
    }
    @Test func typedBackLeavesNoStep() {
        let m = BoardModel(Samples.blinker), id = m.board.parts[0].id, name = m.board.parts[0].name
        m.change(part: id, "Name", key: "n") { $0.name = "A" }
        #expect(m.undoTitle == "Name")
        m.change(part: id, "Name", key: "n") { $0.name = name }
        #expect(m.undoTitle == nil && !m.canGoBack)
    }
    @Test func whatIsRefusedChangesNothing() {
        let m = BoardModel(Samples.blinker), before = m.board, r = m.revision
        #expect(m.attempt("Bad") { $0.tracks[0].width = 3 } != nil && m.attempt("Bad") { $0.nets[1].name = $0.nets[0].name } != nil && m.attempt("Bad") { $0.parts[0].at.x = .max / 4 } != nil)
        #expect(m.board == before && m.revision == r && m.said.hasPrefix("Not changed."))
    }
    /// Results of the check are only used for the board they were made from.
    @Test func oldResultsAreNotUsed() async {
        let m = BoardModel(Samples.blinker)
        await ready(m)
        #expect(m.faults == 0 && m.joins?.open.isEmpty == true)
        m.perform("x") { $0.tracks.removeAll() }
        #expect(!m.isChecked && m.joins == nil)
        m.connectAll()
        #expect(m.routing == nil)
        await ready(m)
        #expect(m.faults > 0)
    }
    @Test func filesBelongToTheBoard() async {
        let m = BoardModel(Samples.single)
        m.makeFiles()
        for _ in 0..<1500 where m.made == nil { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(m.made != nil)
        m.perform("x") { $0.revision = "Z" }
        #expect(m.made == nil)
    }
    @Test func diagramIsListedThenTaken() throws {
        let m = BoardModel(Samples.blinker), data = Data(SelfTest.netlist.utf8), before = m.board, r1 = before.parts.first { $0.name == "R1" }!
        try m.propose(data, name: "a.net")
        let p = try #require(m.proposal)
        #expect(m.board == before && !p.changes.lines.isEmpty)
        // A change in between: the old list is not used
        m.perform("x") { $0.revision = "B" }
        m.take(p, removeGone: true)
        #expect(m.board.parts.count == before.parts.count)
        try m.propose(data, name: "a.net")
        m.take(m.proposal!, removeGone: false)
        let now = m.board.parts.first { $0.name == "R1" }!
        #expect(now.at == r1.at && now.footprint == r1.footprint && now.value == "330" && m.board.parts.count == before.parts.count)
        #expect(throws: Trouble.self) { try m.propose(Data("nonsense".utf8), name: "b") }
        try m.propose(data, name: "a.net"); m.take(m.proposal!, removeGone: true)
        #expect(m.board.parts.count == 3)
    }
    @Test func numbersAreNeverUsedTwice() {
        let m = BoardModel(Samples.blinker)
        m.add(hole: .zero, .zero)
        let id = m.board.holes.last!.id
        m.undo()
        m.add(hole: Pt(1, 1), Pt(1, 1))
        #expect(m.board.holes.last!.id != id)
    }
    @Test func turnsAndSides() {
        let m = BoardModel(Samples.sensor), before = m.board
        m.pickAll()
        for _ in 0..<4 { m.turn(900) }
        #expect(m.board.parts == before.parts && m.board.vias == before.vias && m.board.tracks == before.tracks)
        m.pick(Set(before.parts.map { .part($0.id) }))
        m.flip()
        #expect(m.board.parts.allSatisfy { p in p.isBack != before.part(p.id)!.isBack })
        m.flip()
        #expect(m.board.parts == before.parts)
    }
    @Test func stepsHaveALimitAndGoBackWorks() {
        let m = BoardModel(Samples.single), before = m.board
        for i in 0..<250 { m.perform("x") { $0.revision = "\(i)" } }
        m.goBackToOpened()
        #expect(m.board.revision == before.revision && !m.canGoBack)
        m.undo()
        #expect(m.board.revision == "249")
        var n = 0
        while m.undoTitle != nil { m.undo(); n += 1 }
        #expect(n == BoardModel.steps - 1)
    }
    /// A window that is drawn again within a frame, also with 2,000 parts and 20,000 pieces of track.
    @Test func aLargeBoardIsDrawnFast() async {
        let m = BoardModel(Samples.large(parts: 2000, tracks: 20_000)), c = Canvas(m)
        c.setFrameSize(NSSize(width: 1000, height: 700))
        await ready(m)
        let rep = c.bitmapImageRepForCachingDisplay(in: c.bounds)!
        func best(_ n: Int = 5, _ f: () -> Void) -> Double { (0..<n).map { _ in let t = Date(); f(); return Date().timeIntervalSince(t) * 1000 }.min()! }
        c.cacheDisplay(in: c.bounds, to: rep)
        let still = best { c.cacheDisplay(in: c.bounds, to: rep) }
        let zoom = best { c.zoom(by: 1.05); c.cacheDisplay(in: c.bounds, to: rep) }
        let near = best { c.zoom(to: 3e-5); c.zoom(by: 1.01); c.cacheDisplay(in: c.bounds, to: rep) }
        // The picture in the background comes, and is the right one
        for _ in 0..<500 where !c.isCrisp { try? await Task.sleep(for: .milliseconds(20)); c.cacheDisplay(in: c.bounds, to: rep) }
        #expect(c.isCrisp)
        let change = best(3) { m.perform("x") { $0.vias.append(Via(id: $0.newID(), net: 0, at: .zero, size: mm, hole: mm / 2)) } }
        print("large board, ms: still \(still), whole \(zoom), near \(near), change \(change)")
        // Generous: other programs may be busy
        #expect(still < 100 && zoom < 100 && near < 300 && change < 600)
    }
}
