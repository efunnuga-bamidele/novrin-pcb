import NovrinUI

extension Emblem {
    /// A small board: a chip with its legs, and tracks to round pads.
    static let board = Emblem(light: 0xC8F5D0, middle: 0x2B8A5E, dark: 0x0C3528, body: square, marks: [
        .init("M94 94h52v52H94Z"),
        .init("M94 106H70L56 92V72M94 134H72V168M146 106h22V78M146 134h16l14 14v20M108 94V66M132 146v28", stroke: 8, opacity: 0.85),
        .init("M56 50a11 11 0 1 0 .1 0ZM72 164a11 11 0 1 0 .1 0ZM168 56a11 11 0 1 0 .1 0ZM176 164a11 11 0 1 0 .1 0ZM108 44a11 11 0 1 0 .1 0ZM132 170a11 11 0 1 0 .1 0Z", opacity: 0.95),
    ])
}
extension Palette { static let copper = Palette(main: 0x24805A, deep: 0x124A3A, dark: 0x061E18, bright: 0xB4F5C4) }
