# Novrin PCB

Circuit boards on the Mac: from the circuit diagram to the files for the factory.

> **It does not certify safety.** The check compares the drawing with your rules, nothing more. A board for mains voltage needs a qualified person. Before you order, look at the factory's own preview, and order a few boards first.

- **Parts and connections** from Novrin Schematic (`.nsch`) or a KiCad netlist (`.net`). When the diagram changes, you see a list of the differences before anything is taken over. Placed parts and tracks stay.
- **Footprints** from published standard sizes: chip parts 0402 to 1206, SOT-23, SOIC, TSSOP, QFP, QFN, DIP, TO-220, pin headers, screw terminals and more. Each one shows its sizes and says “check against the datasheet”. You can make your own.
- **One, two or four copper layers.** Outline by typing, drawing or from DXF, with holes, slots and cut-outs.
- **Tracks** in 45° steps, with vias, and a width for each class of nets. What would break a rule is red and is not drawn. Nothing is pushed aside.
- **Copper areas** that keep their distance and are filled again after every change, keep-out areas, texts and lines on the print.
- **Connect by itself:** for single connections or all missing ones. Only a way that passes the whole check is taken. It is simple, and will not finish a crowded board.
- **The check** runs after every change: shorts, distances, widths, holes, edges, open connections and more. Each line leads to its place. It also says what it does *not* check.
- **Factory files in one ZIP:** Gerber X2, drill files, outline, part list and placing list. The app reads the finished files again, compares them with your board, and shows them. PDF in true size and DXF too.

## Before you order

1. Compare every footprint with the datasheet of the part you really buy: sizes, pin numbers, pin 1. The check lists those you have not marked as compared.
2. Set the rules from the page of your factory, in “Board”.
3. Look at every line in “Checks”, also at the notes.
4. Open “Files” and look at each layer. The bottom is shown as seen through the board from the top, so its texts are mirrored.
5. Print the PDF at 100 %, measure its 50 mm line, and lay your parts on it.
6. Upload the ZIP and look at the factory's own preview: layers, holes, slots, outline. If parts are placed for you, check the turn of every part there. Factories count it differently.
7. For a board with one copper layer, tell the factory that the copper is at the bottom.

No board has been made with this app yet.

## Your files

- A board with a file is saved by itself, a few seconds after each change. *Go Back to How It Was Opened* takes that back.
- A board without a file is kept in the app's own folder and comes back after a crash. A crash loses at most a few seconds.
- A new file is written completely before it takes the place of the old one.
- A file that is damaged, or from a newer version, is not opened and not touched. The app says what is wrong.
- When something else has changed the file, the app asks before it saves over it.

The files end in `.npcb` and are readable text. The format is in [docs/design.md](docs/design.md).

## Keys

| Key | Does |
|---|---|
| ⌘1 ⌘2 ⌘3 | board, footprints, files |
| S T V | select, track, via |
| A K | copper area, keep-out area |
| O C H | outline, cut-out, hole |
| W L | text, line on the print |
| 1 2 3 4 | copper layer |
| V | while drawing a track: a via, and on to the next layer |
| Space | while drawing a track: bend the other way; else turn |
| R, F | turn, other side |
| ⇧ click | place several; pick several |
| ⌥ | not on the grid; draw a track although it breaks a rule |
| ↩, double click, Esc | end a line or an area; stop |
| Arrows, with ⇧ | move by one step of the grid, by ten |
| ⌘L and ⇧⌘L | lock, unlock |
| ⌘I | compare with a diagram |
| ⌘E | factory files |
| ⌘+ ⌘− ⌘0 | zoom in, zoom out, whole board |
| ⌘Z and ⇧⌘Z | undo, redo |

Lengths are in millimetres. `10 mil` and `0.1 in` can be typed too.

## Limits

- Tracks do not follow a part that is moved. The check shows what is open then.
- No 3D view, no round tracks, no blind or buried vias, no pairs of tracks for fast signals, no panels.
- Distances along the surface, currents and heat are not checked.
- Undo is forgotten when you close the board.
- It has been tried on one Mac with Apple silicon. It has not been tried on Intel or on other Macs, and the download is for Apple silicon only.

## Privacy

It never uses the internet, orders nothing, and needs no password. Boards that are not in a file yet stay in `~/Library/Application Support/Novrin PCB`.

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security.

## Build

- `macos/Sources/PCBCore`: board, footprints, check, files, without the window.
- `macos/Sources/NovrinPCB`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests work only with invented boards in temporary folders.

For trying things out, in a debug build only:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps unsaved boards there |
| `NOVRIN_DEMO=1` | shows an invented board in a folder of its own |
| `NOVRIN_SNAPSHOT=<file.png>` | draws the window into a file and quits; the scenes are listed in `Demo.swift`, `NOVRIN_SIZE` is `1400x900` or `smallest`, `NOVRIN_LOOK` is `light` or `dark` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with an invented circuit through its canvas, keys, menu, fields and buttons, and ends with code 0 when all was right. Real mouse clicks are not in it |
