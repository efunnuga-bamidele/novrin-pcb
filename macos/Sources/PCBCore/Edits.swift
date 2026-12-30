import Foundation

extension Board {
    /// A copy of a footprint of the library in the board, if it is not there yet.
    public mutating func take(_ f: Footprint) { if !footprints.contains(where: { $0.id == f.id }) { footprints.append(f) } }
    public mutating func setFootprint(_ part: Int, _ f: Footprint?) {
        guard let i = parts.firstIndex(where: { $0.id == part }) else { return }
        if let f { take(f) }
        parts[i].footprint = f?.id
        parts[i].nameAt = Board.usualName(f, parts[i])
        dropUnused()
    }
    /// Footprints of the library that nobody uses go; own ones stay.
    public mutating func dropUnused() { let used = Set(parts.compactMap(\.footprint)); footprints.removeAll { !$0.isOwn && !$0.isCompared && !used.contains($0.id) } }
    @discardableResult public mutating func addNet(_ name: String, _ pins: [Net.Pin] = [], group: String = NetClass.standard) -> Int { let id = newID(); nets.append(Net(id: id, name: name, group: group, pins: pins)); return id }
    /// Puts a pin into a net and takes it out of its old one.
    public mutating func setNet(_ pin: Net.Pin, _ net: Int?) {
        for i in nets.indices { nets[i].pins.removeAll { $0 == pin }; if nets[i].id == net { nets[i].pins.append(pin) } }
    }
    /// Turns round a place.
    public mutating func turnPart(_ i: Int, by a: Int, round m: Pt? = nil) {
        parts[i].angle = Lengths.angle(parts[i].angle + a)
        parts[i].nameAt = Geo.turn(parts[i].nameAt, a)
        if let m { parts[i].at = m + Geo.turn(parts[i].at - m, a) }
    }
    /// To the other side: what was left is right then, seen from the top. The turn is mirrored too, so that it looks as if the part went through the board.
    public mutating func flipPart(_ i: Int, over x: Int? = nil) {
        parts[i].isBack.toggle()
        parts[i].angle = Lengths.angle(-parts[i].angle)
        parts[i].nameAt.x = -parts[i].nameAt.x
        if let x { parts[i].at.x = 2 * x - parts[i].at.x }
    }
    public mutating func remove(_ r: Set<Ref>) {
        let gone = Set(parts.filter { r.contains(.part($0.id)) && !$0.isLocked }.map(\.id))
        if !gone.isEmpty { parts.removeAll { gone.contains($0.id) }; for i in nets.indices { nets[i].pins.removeAll { gone.contains($0.part) } } }
        tracks.removeAll { r.contains(.track($0.id)) }; vias.removeAll { r.contains(.via($0.id)) }; zones.removeAll { r.contains(.zone($0.id)) }
        keepouts.removeAll { r.contains(.keepout($0.id)) }; holes.removeAll { r.contains(.hole($0.id)) }; cutouts.removeAll { r.contains(.cutout($0.id)) }
        notes.removeAll { r.contains(.note($0.id)) }; lines.removeAll { r.contains(.line($0.id)) }
        dropUnused()
    }
}
