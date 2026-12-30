import Foundation
@testable import PCBCore
import Testing

@Suite struct DiagramTests {
    /// A small drawing in the form of the other app: a supply, two resistors, a relay with a contact on page 2, names, a crossing and a dot.
    static func drawing(value: String = "10k", second: String = "R2", label: String = "OUT") -> Data {
        Data("""
        {"format": "novrin-schematic", "version": 1, "titleBlock": {"title": "Test"}, "pages": [
          {"name": "", "paper": "A3", "upright": false,
           "parts": [{"symbol": "supply.positive", "x": 10, "y": 10, "name": "+5V"}, {"symbol": "resistor", "x": 10, "y": 14, "name": "R1", "value": "\(value)"}, {"symbol": "resistor", "x": 10, "y": 20, "name": "\(second)", "value": "1k", "turn": 180},
                     {"symbol": "relay.coil", "x": 20, "y": 14, "name": "K1"}, {"symbol": "source.battery", "x": 30, "y": 14, "name": "G1"}],
           "wires": [[[10, 10], [10, 12]], [[10, 16], [10, 18]], [[10, 17], [20, 17], [20, 16]], [[5, 11], [40, 11]], [[20, 12], [20, 5]]],
           "labels": [{"name": "\(label)", "x": 10, "y": 17}], "notes": []},
          {"name": "", "paper": "A3", "upright": false, "parts": [{"symbol": "contact.make", "x": 5, "y": 5, "name": "K1"}], "wires": [[[5, 3], [8, 3]]], "labels": [{"name": "+5V", "x": 8, "y": 3}], "notes": []}
        ]}
        """.utf8)
    }
    @Test func theConnectionsOfADrawing() throws {
        let c = try Circuit.read(Self.drawing())
        #expect(c.title == "Test" && c.items.map(\.name) == ["G1", "K1", "R1", "R2"])
        #expect(c.items[0].pins == ["+", "-"] && c.items[1].pins == ["A1", "A2", "13", "14"] && c.items[2].value == "10k")
        // The line at y 11 crosses two others without a dot
        #expect(c.lines == [
            Circuit.Line(name: "+5V", isMadeUp: false, pins: [.init("K1", "13"), .init("R1", "1")]),
            Circuit.Line(name: "OUT", isMadeUp: false, pins: [.init("K1", "A2"), .init("R1", "2"), .init("R2", "2")]),
        ])
    }
    @Test func whatCannotBeSortedIsRefused() throws {
        func text(_ d: Data) -> String { do { _ = try Circuit.read(d); return "" } catch { return error.text } }
        #expect(text(Self.drawing(second: "R1")).contains("Two parts are called R1"))
        #expect(text(Self.drawing(second: "")).contains("without a name"))
        let s = String(decoding: Self.drawing(), as: UTF8.self)
        #expect(text(Data(s.replacingOccurrences(of: "\"version\": 1", with: "\"version\": 2").utf8)).contains("newer"))
        #expect(text(Data(s.replacingOccurrences(of: "relay.coil", with: "relay.x").utf8)).contains("relay.x"))
        #expect(text(Data(s.replacingOccurrences(of: "[20, 16]", with: "[21, 16]").utf8)).contains("slanted"))
        #expect(text(Data(s.dropLast(9).utf8)).contains("whole"))
        #expect(text(Data("hello".utf8)).contains("neither"))
        #expect(text(Data()).contains("neither"))
    }
    static let kicad = """
    (export (version "E")
      (design (source "x.kicad_sch") (date "") (tool "Eeschema"))
      (components
        (comp (ref "R1") (value "10k") (footprint "Resistor_SMD:R_0805_2012Metric") (libsource (lib "Device") (part "R") (description "")) (tstamps "1"))
        (comp (ref "U1") (value "NE555 \\"x\\"") (footprint "")))
      (nets
        (net (code "1") (name "GND") (node (ref "U1") (pin "1") (pinfunction "GND") (pintype "power_in")) (node (ref "R1") (pin "2")))
        (net (code "2") (name "unconnected-(U1-Pad5)") (node (ref "U1") (pin "5")))
        (net (code "3") (name "Net-(R1-Pad1)") (node (ref "R1") (pin "1")) (node (ref "U1") (pin "3")))))
    """
    @Test func aKiCadNetlist() throws {
        let c = try Circuit.read(Data(Self.kicad.utf8))
        #expect(c.items.map(\.name) == ["R1", "U1"] && c.items[0].wish == "Resistor_SMD:R_0805_2012Metric" && c.items[1].value == "NE555 \"x\"")
        #expect(c.lines.map(\.name) == ["GND", "Net-(R1-Pad1)"] && c.lines[0].pins == [.init("R1", "2"), .init("U1", "1")])
        // Version D has no quotes
        let old = Self.kicad.replacingOccurrences(of: "\"E\"", with: "D").replacingOccurrences(of: "\"GND\"", with: "GND").replacingOccurrences(of: "\"R1\"", with: "R1")
        #expect(try Circuit.read(Data(old.utf8)) == c)
        func text(_ s: String) -> String { do { _ = try Circuit.read(Data(s.utf8)); return "" } catch { return error.text } }
        #expect(text(Self.kicad.replacingOccurrences(of: "\"E\"", with: "\"F\"")).contains("version F"))
        #expect(text(Self.kicad + ")").contains("brackets"))
        #expect(text(String(Self.kicad.dropLast())).contains("brackets"))
        #expect(text(Self.kicad.replacingOccurrences(of: "(ref \"R1\") (pin \"1\")", with: "(ref \"R9\") (pin \"1\")")).contains("R9"))
        #expect(text(Self.kicad.replacingOccurrences(of: "(ref \"R1\") (pin \"1\")", with: "(ref \"R1\") (pin \"2\")")).contains("two connections"))
        #expect(text("(kicad_pcb (version 1))").contains("not a netlist"))
        #expect(text(String(repeating: "(", count: 100_000)).contains("brackets"))
    }
    @Test func changesAreListedAndPlacedPartsStay() throws {
        var b = try Changes(Board(), Circuit.read(Self.drawing())).apply(to: Board(), removeGone: false)
        #expect(b.parts.count == 4 && b.nets.map(\.name) == ["+5V", "OUT"])
        #expect(try Changes(b, Circuit.read(Self.drawing())).isEmpty)
        #expect(Set(b.parts.map(\.at)).count == 4)
        b.outline = Box(0, 0, 40 * mm, 40 * mm).corners
        let i = b.parts.firstIndex { $0.name == "R1" }!, k = b.parts.firstIndex { $0.name == "R2" }!
        b.parts[i].at = Pt(10 * mm, 10 * mm); b.setFootprint(b.parts[i].id, Library.byID["chip-0805"]!)
        b.parts[k].at = Pt(20 * mm, 10 * mm); b.setFootprint(b.parts[k].id, Library.byID["chip-0805"]!)
        let out = b.nets.first { $0.name == "OUT" }!.id
        b.nets[b.nets.firstIndex { $0.id == out }!].group = NetClass.standard
        // R1 pad 2 to R2 pad 2
        b.tracks = [Track(id: b.newID(), net: out, layer: .top, Pt(10_950_000, 10 * mm), Pt(20_950_000, 10 * mm), width: 250_000)]
        // Another value, a net with another name, and R2 is called R7
        let next = try Circuit.read(Self.drawing(value: "22k", second: "R7", label: "SIGNAL")), x = try Changes(b, next)
        let lines = x.lines.map(\.text)
        #expect(lines.contains("New part R7, 1k") && lines.contains("R1: value “22k”, was “10k”") && lines.contains("R2 is not in the diagram any more") && lines.contains("Net OUT is called SIGNAL now"), "\(lines)")
        let n = x.apply(to: b, removeGone: false)
        #expect(n.parts.first { $0.name == "R1" }!.at == b.parts[i].at && n.parts.first { $0.name == "R1" }!.footprint == "chip-0805")
        #expect(n.parts.count == 5 && n.net(out)?.name == "SIGNAL" && n.tracks[0].net == out)
        #expect(x.apply(to: b, removeGone: true).parts.count == 4)
        // Nets with changed names: the tracks go with the pads
        var swapped = next
        let a = swapped.lines.firstIndex { $0.name == "+5V" }!, s = swapped.lines.firstIndex { $0.name == "SIGNAL" }!
        (swapped.lines[a].name, swapped.lines[s].name) = ("SIGNAL", "+5V")
        let g = x.apply(to: b, removeGone: true), m = try Changes(g, swapped).apply(to: g, removeGone: false)
        #expect(m.net(m.tracks[0].net)?.name == "+5V" && m.net(m.tracks[0].net)!.pins.contains { $0.part == b.parts[i].id && $0.pin == "2" })
    }
    /// The real app writes its files with every symbol; the table here knows them all.
    @Test func allSymbolsAreKnown() {
        #expect(Diagram.kinds.count == 61 && Diagram.kinds.values.allSatisfy { !$0.pins.isEmpty })
        #expect(Diagram.kinds["transistor.npn"]!.pins.map(\.number) == ["B", "C", "E"])
    }
}
