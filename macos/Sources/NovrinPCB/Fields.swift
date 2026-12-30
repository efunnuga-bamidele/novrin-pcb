import NovrinUI
import PCBCore
import SwiftUI

enum Typed<Value: Equatable & Sendable>: Equatable, Sendable { case empty, value(Value), bad(String) }

/// The same fields stand on the dark side and in the light table.
private struct FieldLook: ViewModifier {
    var isBad = false, isFocused = false, small = false
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let light = scheme == .light, edge = isBad ? (light ? Color(hex: 0xC22B20) : Color(hex: 0xFF8A7A)) : light ? Color(hex: isFocused ? 0x6D6680 : 0xCFC7DE) : .white.opacity(isFocused ? 0.5 : 0.16)
        content.textFieldStyle(.plain).font(.system(size: small ? 12.5 : 13)).foregroundStyle(light ? Tone.ink : .white)
            .padding(.horizontal, small ? 6 : 9).padding(.vertical, small ? 4 : 6)
            .background(light ? .white : .white.opacity(0.13), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(edge, lineWidth: isBad ? 1.5 : 1))
    }
}
struct FieldTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.colorScheme) private var scheme
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(scheme == .light ? Tone.inkSecondary : Tone.secondary).accessibilityHidden(true) }
}

/// Every key press is in the project at once, so nothing typed can get lost.
struct TextEntry: View {
    let title: String, text: String
    var lines = 1...1, inTable = false, hint = "", hasTitle = true
    let set: (String) -> Void
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !inTable, hasTitle { FieldTitle(title) }
            TextField(title, text: Binding { text } set: { set(lines.upperBound > 1 ? Texts.line($0) : Texts.line($0)) }, prompt: Text(hint).foregroundStyle(.white.opacity(0.6)), axis: lines.upperBound > 1 ? .vertical : .horizontal)
                .lineLimit(lines).focused($focused).modifier(FieldLook(isFocused: focused, small: inTable)).accessibilityLabel(title)
        }
    }
}

/// A field for a value that has to be read first. It is in use with every key press that makes sense.
/// When what is typed makes no sense, the value from before typing is in use again, never a part of what was typed, and the field says why.
struct ValueEntry<Value: Equatable & Sendable>: View {
    let title: String
    let value: Value?
    var hint = "", unit = "", inTable = false
    /// An empty field is no value here.
    var isNeeded = false
    let show: (Value) -> String
    let read: (String) -> Typed<Value>
    /// Gives back why the value is not possible.
    let set: (Value?) -> String?
    var tell: (String) -> Void = { _ in }
    @State private var text = ""
    @State private var start: Value?
    /// What is in use now. `value` can be older: it comes with the next drawing, and keys can follow each other faster.
    @State private var latest: Value?
    /// Counts up when typing ends. With the next drawing the field shows what the board made of the value.
    @State private var ends = 0
    @State private var problem: String?
    @FocusState private var focused: Bool

    private func shown(_ v: Value?) -> String { v.map(show) ?? "" }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !inTable { FieldTitle(title) }
            HStack(spacing: 6) {
                TextField(title, text: $text, prompt: Text(hint).foregroundStyle(.secondary)).monospacedDigit().focused($focused).modifier(FieldLook(isBad: problem != nil, isFocused: focused, small: inTable))
                    .accessibilityLabel(title).accessibilityHint(problem ?? "").help(problem ?? "")
                if !unit.isEmpty { Text(unit).font(.system(size: 12)).fixedSize().accessibilityHidden(true) }
            }
            if let problem, !inTable { Text(problem).font(.system(size: 11.5)).foregroundStyle(Color(hex: 0xFFB4A8)).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear { (text, start, latest) = (shown(value), value, value) }
        // ↩ says that this is meant. It can come before the change of the text was looked at
        .onSubmit { typed(); (text, start, problem) = (shown(latest), latest, nil); ends += 1 }
        .onChange(of: text) { if focused { typed() } }
        .onChange(of: value) { latest = value; if !focused { (text, start) = (shown(value), value) } }
        .onChange(of: focused) { if focused { start = latest } else { (text, start, problem) = (shown(latest), latest, nil); ends += 1 } }
        .onChange(of: ends) { (text, start, latest) = (shown(value), value, value) }
    }
    private func typed() {
        guard text != shown(latest) else { problem = nil; return }
        var r = read(text)
        if r == .empty, isNeeded { r = .bad("Write a value.") }
        var why: String?
        switch r {
        case .empty: if latest != nil { why = take(nil) }
        case .value(let v): if v != latest { why = take(v) }
        case .bad(let w): why = w
        }
        problem = why
        guard let why else { return }
        if inTable { tell("“\(text.prefix(30))” is not taken. \(why)") }
        if latest != start { _ = take(start) }
    }
    private func take(_ v: Value?) -> String? {
        let why = set(v)
        if why == nil { latest = v }
        return why
    }
}
extension ValueEntry where Value == String {
    /// A name that must not be empty or there already. While it is not possible, the old one stays, and what is typed stays in the field.
    init(_ title: String, name: String, inTable: Bool = false, tell: @escaping (String) -> Void = { _ in }, set: @escaping (String) -> String?) {
        self.init(title: title, value: name, inTable: inTable, isNeeded: true, show: { $0 }, read: { let t = Texts.line($0); return t.trimmingCharacters(in: .whitespaces).isEmpty ? .empty : .value(t) }, set: { $0.flatMap(set) }, tell: tell)
    }
}
extension ValueEntry where Value == Int {
    /// A length in millimetres; mil and inches can be typed too.
    init(_ title: String, mm value: Int?, in range: ClosedRange<Int> = -Lengths.farthest...Lengths.farthest, even: Bool = false, inTable: Bool = false, tell: @escaping (String) -> Void = { _ in }, set: @escaping (Int) -> String?) {
        self.init(title: title, value: value, unit: inTable ? "" : "mm", inTable: inTable, isNeeded: true, show: { Lengths.text($0) }, read: {
            switch Lengths.read($0, in: range, even: even) { case .value(let v): .value(v); case .empty: .empty; case .bad(let w): .bad(w) }
        }, set: { $0.flatMap(set) }, tell: tell)
    }
    /// Degrees, in tenths.
    init(_ title: String, angle: Int?, set: @escaping (Int) -> String?) {
        self.init(title: title, value: angle, unit: "°", isNeeded: true, show: { Lengths.angleText($0) }, read: {
            let t = $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "°", with: "")
            if t.isEmpty { return .empty }
            guard t.count < 8, let d = Double(t), d.isFinite, abs(d) <= 3600 else { return .bad("Write degrees, like 45.") }
            return .value(Lengths.angle(Int((d * 10).rounded())))
        }, set: { $0.flatMap(set) })
    }
}

/// A few choices beside each other.
struct Choice: View {
    let title: String, all: [String], now: Int?
    var hasTitle = true
    let set: (Int) -> Void
    init(_ title: String, _ all: [String], _ now: Int?, hasTitle: Bool = true, set: @escaping (Int) -> Void) { self.title = title; self.all = all; self.now = now; self.hasTitle = hasTitle; self.set = set }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let light = scheme == .light, ink = light ? Color.black : .white
        VStack(alignment: .leading, spacing: 4) {
            if hasTitle { FieldTitle(title) }
            HStack(spacing: 2) {
                ForEach(Array(all.enumerated()), id: \.offset) { i, t in
                    Button { set(i) } label: { Text(t).font(.system(size: 12, weight: i == now ? .semibold : .regular)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 25).background(light && i == now ? Color.white : ink.opacity(i == now ? 0.26 : 0), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("\(title): \(t)").accessibilityAddTraits(i == now ? .isSelected : [])
                }
            }
            .padding(2).background(ink.opacity(light ? 0.07 : 0.09), in: .rect(cornerRadius: 9))
        }
    }
}
/// A menu that looks like a field.
struct Pick<Value: Hashable>: View {
    let title: String, value: Value, all: [(String, Value)]
    var inTable = false
    let set: (Value) -> Void
    @Environment(\.colorScheme) private var scheme
    init(_ title: String, _ value: Value, _ all: [(String, Value)], inTable: Bool = false, set: @escaping (Value) -> Void) { self.title = title; self.value = value; self.all = all; self.inTable = inTable; self.set = set }
    var body: some View {
        let light = scheme == .light, name = all.first { $0.1 == value }?.0 ?? "–"
        VStack(alignment: .leading, spacing: 4) {
            if !inTable { FieldTitle(title) }
            Menu {
                Picker(title, selection: Binding { value } set: { if $0 != value { set($0) } }) { ForEach(all, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 4) { Text(name).lineLimit(1).truncationMode(.tail); Spacer(minLength: 0); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.7) }
                    .font(.system(size: inTable ? 12.5 : 13)).foregroundStyle(light ? Tone.ink : .white).padding(.horizontal, inTable ? 6 : 9).frame(height: inTable ? 24 : 28)
                    .background(light ? .white : .white.opacity(0.13), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(light ? Color(hex: 0xCFC7DE) : .white.opacity(0.16))).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("\(title): \(name)")
        }
    }
}
struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.colorScheme) private var scheme
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(scheme == .light ? Tone.inkSecondary : Tone.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
}
struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader) }
}
struct IconButton: View {
    let symbol, help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 32, height: 30)
                .background(.white.opacity(0.12), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.14))).opacity(enabled ? 1 : 0.4).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

