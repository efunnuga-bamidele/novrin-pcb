import AppKit
import NovrinUI
import PCBCore
import SwiftUI

@MainActor final class FileHolder { weak var view: SheetsView? }

/// The files for the factory: made, read back, shown and saved.
struct FilesPage: View {
    let model: BoardModel
    let holder: FileHolder
    let actions: DocumentActions
    enum Side: Int { case top, bottom, all }
    /// Opens with what is seen from the top. The state counts for one set of names.
    @State private var hidden: Set<String>?
    @State private var text: String?
    var body: some View {
        Group {
            if let made = model.made { ready(made) } else {
                VStack(spacing: 14) {
                    switch model.files {
                    case .failed(let why):
                        Image(systemName: "xmark.octagon.fill").font(.system(size: 28)).foregroundStyle(Color(hex: 0xFF9C8C)).accessibilityHidden(true)
                        ScrollView { Text(why).font(.system(size: 14)).multilineTextAlignment(.center).textSelection(.enabled).frame(width: 520) }.frame(width: 540, height: 160)
                        Button("Try Again") { model.makeFiles() }.buttonStyle(.chip)
                    default: ProgressView(); Text("Checking the board, writing the files and reading them back…").font(.system(size: 14))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Always for the board as it is now
        .onAppear { if model.made == nil { model.makeFiles() } }
        .onChange(of: model.revision) { model.makeFiles() }
        .onDisappear { if model.made == nil { model.stopFiles() } }
    }
    static func colour(_ k: Package.Kind, _ look: Look) -> CGColor {
        switch k {
        case .copper(let l): look.copper(l)
        case .mask(let back): Look.colour(back ? 0x4FA7A0 : 0x8A5FC9)
        case .paste(let back): Look.colour(back ? 0x7D8FA3 : 0xA0A7AD)
        case .print(let back): back ? look.printBack : look.print
        case .outline: look.edge
        }
    }
    static func away(_ p: Package, _ side: Side) -> Set<String> {
        if side == .all { return [] }
        let back = side == .bottom
        return Set(p.sheets.filter { s in
            switch s.kind { case .copper(let l): l != (back ? .bottom : .top); case .mask(let b), .print(let b): b != back; case .paste: true; case .outline: false }
        }.map(\.name))
    }
    private static func title(_ k: Package.Kind) -> String {
        switch k {
        case .copper(let l): "Copper, \(l.title.lowercased())"
        case .mask(let b): "Mask openings, \(b ? "bottom" : "top")"
        case .paste(let b): "Solder paste, \(b ? "bottom" : "top")"
        case .print(let b): "Print, \(b ? "bottom" : "top")"
        case .outline: "Outline"
        }
    }
    private func ready(_ made: Factory.Made) -> some View {
        let p = made.package, look: Look = model.isLight ? .light : .dark, n = model.faults
        let away = hidden ?? Self.away(p, .top)
        return HStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: n > 0 ? "xmark.octagon.fill" : "doc.text.magnifyingglass").foregroundStyle(n > 0 ? Color(hex: 0xFF9C8C) : .white).accessibilityHidden(true)
                        Text(!model.isChecked ? "Checking…" : n > 0 ? "The board has \(n) \(n == 1 ? "fault" : "faults"). Look at them before you order." : "The check found no faults. Look at every layer, and read what was not checked.").font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(n > 0 ? "Save Files with Faults…" : "Save All as ZIP…", action: actions.files).buttonStyle(.chip).disabled(!model.isChecked)
                    HStack(spacing: 6) { Button("Export PDF…") { actions.export(.pdf) }.buttonStyle(.chip); Button("Export DXF…") { actions.export(.dxf) }.buttonStyle(.chip) }
                    Heading("Layers").padding(.top, 4)
                    Choice("Show", ["Top", "Bottom", "All"], Side.of(p, away)?.rawValue, hasTitle: false) { text = nil; hidden = Self.away(p, Side(rawValue: $0)!) }
                    ForEach(p.sheets) { s in row(s.name, Self.title(s.kind), Self.colour(s.kind, look), away) }
                    ForEach(p.drills) { d in row(d.name, d.isPlated ? "Holes with copper, \(d.image.holes.count)" : "Holes without copper, \(d.image.holes.count)", d.isPlated ? look.wired : look.faint, away) }
                    Heading("Lists").padding(.top, 4)
                    ForEach(p.texts, id: \.name) { t in
                        let on = text == t.name
                        Button { text = on ? nil : t.name } label: { HStack { Image(systemName: "doc.text").font(.system(size: 12)); Text(t.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle); Spacer(minLength: 0) }.padding(.horizontal, 8).frame(height: 26).background(.white.opacity(on ? 0.28 : 0.07), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Show \(t.name)").accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .frame(width: 270, alignment: .leading).padding(.bottom, 10)
            }
            .scrollIndicators(.never).frame(width: 270)
            Group {
                if let text, let t = p.texts.first(where: { $0.name == text }) {
                    ScrollView([.vertical, .horizontal]) { Text(t.text).font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.ink).textSelection(.enabled).fixedSize().padding(16) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Tone.paper)
                } else { SheetsHolder(package: p, hidden: away, isLight: model.isLight, holder: holder) }
            }
            .clipShape(.rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
        }
    }
    private func row(_ name: String, _ title: String, _ colour: CGColor, _ away: Set<String>) -> some View {
        let on = !away.contains(name)
        return Button { text = nil; hidden = on ? away.union([name]) : away.subtracting([name]) } label: {
            HStack(spacing: 8) { Image(systemName: on ? "eye" : "eye.slash").font(.system(size: 11)).frame(width: 18); Circle().fill(Color(cgColor: colour)).frame(width: 10, height: 10); VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 12.5)); Text(name).font(.system(size: 10.5)).foregroundStyle(Tone.secondary).lineLimit(1).truncationMode(.middle) }; Spacer(minLength: 0) }
                .opacity(on ? 1 : 0.65).padding(.horizontal, 6).frame(height: 34).background(.white.opacity(on ? 0.13 : 0.05), in: .rect(cornerRadius: 7)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(title), \(on ? "shown" : "hidden")")
    }
}
@MainActor private extension FilesPage.Side {
    static func of(_ p: Package, _ away: Set<String>) -> FilesPage.Side? { [.top, .bottom, .all].first { FilesPage.away(p, $0) == away } }
}
private struct SheetsHolder: NSViewRepresentable {
    let package: Package, hidden: Set<String>, isLight: Bool, holder: FileHolder
    func makeNSView(context: Context) -> SheetsView { let v = SheetsView(); holder.view = v; set(v); return v }
    func updateNSView(_ v: SheetsView, context: Context) { set(v) }
    private func set(_ v: SheetsView) { v.package = package; v.away = hidden; v.isLight = isLight; v.needsDisplay = true }
}
/// Draws only what was read from the files, not the board.
final class SheetsView: NSView {
    var package: Package?, away: Set<String> = [], isLight = false
    private var k = 0.0, origin = CGPoint.zero
    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    private var box: Box? {
        guard let o = package?.sheet(.outline) else { return nil }
        return Box(o.image.ops.flatMap { $0.shapes.flatMap { s -> [Pt] in switch s { case .disc(let p, _): [p]; case .line(let a, let b, _): [a, b]; case .poly(let p): p } } })
    }
    func fit() {
        guard let b = box, bounds.width > 40, bounds.height > 40 else { return }
        k = min((bounds.width - 60) / Double(max(1, b.width)), (bounds.height - 60) / Double(max(1, b.height)))
        origin = CGPoint(x: bounds.midX - Double(b.middle.x) * k, y: bounds.midY - Double(b.middle.y) * k)
        isFitted = true; needsDisplay = true
    }
    private var isFitted = true
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); if isFitted { k = 0 }; needsDisplay = true }
    override func draw(_ r: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext, let package else { return }
        if k == 0 { fit() }
        let look: Look = isLight ? .light : .dark, q = Painter(look, Stage(k: k, origin: origin, size: bounds.size), .init())
        c.setFillColor(look.plate); c.fill(bounds)
        // From the bottom up; the holes last, so that they are seen in the copper
        func rank(_ k: Package.Kind) -> Int {
            switch k { case .print(let b): b ? 0 : 9; case .paste(let b): b ? 1 : 8; case .mask(let b): b ? 2 : 7; case .copper(let l): 6 - l.rawValue; case .outline: 10 }
        }
        for s in package.sheets.sorted(by: { rank($0.kind) < rank($1.kind) }) where !away.contains(s.name) { q.draw(s.image, FilesPage.colour(s.kind, look), in: c) }
        for d in package.drills where !away.contains(d.name) { q.draw(d.image, d.isPlated ? look.wired : look.faint, in: c) }
    }
    override func scrollWheel(with e: NSEvent) {
        isFitted = false
        if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas { zoom(exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12) * 0.006), convert(e.locationInWindow, from: nil)) } else { origin.x += e.scrollingDeltaX; origin.y -= e.scrollingDeltaY }
        needsDisplay = true
    }
    override func magnify(with e: NSEvent) { zoom(1 + e.magnification, convert(e.locationInWindow, from: nil)) }
    override func mouseDragged(with e: NSEvent) { isFitted = false; origin.x += e.deltaX; origin.y -= e.deltaY; needsDisplay = true }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { fit() } }
    private func zoom(_ f: Double, _ p: CGPoint) { let new = min(2e-3, max(4e-7, k * f)), g = new / k; origin = CGPoint(x: p.x - (p.x - origin.x) * g, y: p.y - (p.y - origin.y) * g); k = new; isFitted = false; needsDisplay = true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { "Picture of the factory files as they were read back" }
}
