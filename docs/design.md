# Novrin PCB for Mac: first version

Circuit boards for somebody who is not an expert: take the parts and connections from the circuit diagram, place the parts, draw the tracks, run the check, write the files for the factory.

Boards with one, two or four copper layers. A wrong file costs money, so being right comes before having many functions.

## Units and directions

- Every length is a **whole number of nanometres** (`Int`). Nothing is kept as a binary fraction. Widths and diameters are even, so that half of them is whole too.
- x goes to the right, **y goes up**, and the board is **always seen from the top**, also the bottom layers. This is how Gerber, drill files and DXF count, so no number is turned round on the way to the factory. Only the drawing on the screen flips y.
- Angles are tenths of a degree, counter-clockwise, seen from the top.
- Places are within ±500 mm. All exact sums then fit into 64 bits.
- A part on the bottom: its drawing is mirrored left to right, then turned, then moved. `place(p) = at + turn(mirror(p))`.
- Turned corners are rounded to a nanometre. The check allows 2 nm for that, and nothing else.

## Copper

Every piece of copper is a **core** with a **radius**: all points not farther from the core than the radius.

| Thing | Core | Radius |
|---|---|---|
| track | the line from a to b | half the width |
| via, round pad | a point | half the diameter |
| long round pad | a line | half the smaller side |
| rectangle, rounded or not | a smaller rectangle | the corner radius |
| copper area | polygons with holes | half its smallest width |

One rule for all distances: distance of the cores minus both radii. Circles are never replaced by polygons for tracks, vias and pads.

**Two pieces of one net count as connected when the core of one reaches the copper of the other** (distance of the cores ≤ the larger radius). Copper that only touches at its edges is not counted as connected; the check then still shows the connection as open. Copper of two nets that touches at all is a short.

A pad with a hole is there on all copper layers with the same shape. Vias go through all layers. No buried or blind vias.

## Layers

`1`: copper only at the bottom; nothing is plated; vias are not possible. `2`: top and bottom. `4`: top, inner 1, inner 2, bottom.
Print, solder mask and paste for top and bottom, the outline, and holes.
Mask openings are the pads plus the mask margin of the rules. Vias are covered, or open when the board says so. Paste is the SMD pads as they are.

## Copper areas

An area belongs to a net and a layer and has an outline drawn by the user. What is filled is never stored. It is worked out again after every change, so it cannot be out of date. The copper stays inside the outline that was drawn.

1. The core is the outline, minus everything that must keep a distance: copper of other nets, holes, the edge, keep-outs, pads of the own net (when they get thermal spokes), each grown by its distance and by half the smallest width; plus the spokes.
2. Pieces of the core with no pad, via or track of the net are left out: no copper without a connection.
3. The copper is the core grown by half the smallest width. So no part of an area can be thinner than that.

Areas on one layer never lie on each other. The one higher in the list wins; the lower one keeps its distance, also when both have the same net.

The polygons are worked out in whole nanometres: all edges are cut at their crossings and the crossings rounded, again until no edge crosses another. Then all comparisons are exact. When that does not end within its limits, the area has no filling and the check says so. Circles are replaced by polygons around them here, at most 5 µm too far away and never too near.

The filled area is then checked like all other copper, by the distance rule above, which is other code.

## Nets and the circuit diagram

A net has a name, a class and its pins (`R1`, `2`). Tracks, vias and areas have a net of their own; what they touch is compared with it.

**From Novrin Schematic** (`.nsch`): the app reads the drawing itself and works out the connections by the rule of that app: what touches is connected, except two lines that cross without a dot; equal names connect on all pages. The list of symbols and pins is copied from it, and an unknown symbol or a newer file is refused. Supplies are names of nets, not parts. Contacts belong to the device with the same name. A part without a name, or two devices with one name, stop the import, because the board could not tell them apart.
The pin has the number that is printed in the diagram; where one part has a number twice (`~` at a rectifier), the id of the pin is used.

**From KiCad**: the netlist with `(export (version …) (components …) (nets …))`. Other forms are refused.

**When the diagram changes**, the differences are listed first: new parts, missing parts, other values, pins on another net, nets with a new name. Nothing changes before the yes. Placed parts, their footprints and tracks stay. Parts that are missing in the diagram are only removed when the user says so. Tracks follow the pads they are connected to when their net has another name now. A net split off from others keeps the class with the largest distance among them, so that mains stays mains; the list names it. Two parts with one name on the board stop the comparison.

**Pins and pads** are matched by their exact name. A pin without a pad is a fault with its name; the user can say which pad it is. It is never guessed. For pins and part names `−` and `-` count as the same sign; for names of nets they do not, as in Novrin Schematic. Two nets cannot have one name.

## Footprints

Every footprint used by a board is stored in the board. A new version of the app never changes a board that is there.

The library is worked out from published body sizes (EIA chip sizes, JEDEC outlines) with the usual sums for solder lands: outer distance = smallest length + 2 × toe + tolerance; inner distance = largest inner length − 2 × heel − tolerance; width = smallest lead + 2 × side + tolerance; rounded to 0.05 mm. Each footprint shows the sizes it came from. **They are a starting point. Makers differ, so each one says “check against the datasheet”**, and the check lists every footprint nobody has marked as compared.

0° is as drawn in the library: pin 1 at the upper left, or left. Numbers run counter-clockwise, seen from the top.

Own footprints are edited in the board: pads (number, place, size, corner, hole), lines, body.

## Rules

For the board: smallest distance, track, hole, ring round a hole, distance to the edge, between holes, from a hole without copper, smallest print line, mask margin.
For each class of nets: distance, track width, via and its hole. Between two nets the larger distance counts, also between two nets of one class.

## The check

Runs by itself after every change, and in full before an export.

| Finding | Kind |
|---|---|
| copper of two nets touches; distance too small | fault |
| track, hole, ring too small; holes too near to each other | fault |
| copper too near to the edge or to a hole without copper; outside the board; in a keep-out | fault |
| a connection is open | fault |
| a part without footprint; pin without pad; parts on each other; part outside | fault |
| outline missing, open or crossing itself | fault |
| SMD pads or vias where there is no copper layer; plated holes on a one-layer board | fault, note |
| an area that could not be worked out or has no copper | fault, note |
| a track or via connected to no pad; a track end in nothing | note |
| print on a bare pad, outside the board, too thin; a letter the print does not have | note |
| footprint not compared with a datasheet; net with one pin; fewer than two spokes; a body that hangs over the edge | note |

Notes do not stop an export, but are listed. **The app never says “ready”.** With no faults it says “No faults found” and what was not checked. When something could not be checked, that is a fault of its own.

Not checked, and said so in the app: currents and heat, distances along the surface round a slot or through the board, high-frequency things, solder bridges, whether a footprint fits the real part, whether the circuit works. **It does not certify safety. A board for mains voltage needs a qualified person.** The distances for high voltage are the user's own numbers.

## Factory files

One ZIP, all in millimetres, all with the same zero:

- **Gerber X2** (specification 2026.05), format 4.6: the numbers in the file are our nanometres. Copper, mask, paste, print for the sides that are used, and the outline. Pads are flashed, turned pads by aperture macros, tracks drawn with round apertures. Areas are regions; their holes are cleared (`LPC`), larger areas first; then the outline of the area is drawn with its smallest width; then tracks, vias and pads. Arcs are not used.
- **Drill files** (Excellon, the XNC way): one for plated and one for not plated holes, decimal numbers; slots are routed (`G00 M15 G01 M16`).
- **Part list and placing list** as CSV. The turn is counter-clockwise seen from the top for both sides, as in the Gerber specification; a second column has it seen from the side of the part, because assemblers differ.
- `read-me.txt`: layers, order, sizes, what was found by the check and accepted.

**The files are read again before they are given to the user**, by code of its own that knows nothing of the board: a reader for the commands we write, which refuses everything else. It cuts the copper of every layer into lines 10 µm apart, joins what touches, joins the layers through the plated holes, and compares the result with the netlist: every connection is there, and no two nets touch. Holes, pads, paste openings and outline are compared by place and size, print and tracks line by line, and both lists row by row. A short the user has accepted covers only the nets it names. When something differs, the ZIP is not written. The viewer shows only what was read back from the ZIP.

For a one-layer board, the copper file is called `Copper,L2,Bot`, because the specification keeps L1 for the top. The read-me says that there is no top copper. This is not certain for every factory.

PDF (1:1, one page for each layer and side) and DXF (outline, holes, bodies, copper) for looking and for the case; they are not for making the board.

## File

`.npcb`, UTF-8 JSON, one line for each thing, lengths in whole nanometres. Reading is strict: a newer version, an unknown word, a wrong or missing value: the file is not opened and not touched.
Limits: 64 MB, 20,000 parts, 200,000 tracks, 2,000 areas, 20,000 points each, 200,000 placed pads, a million lines of print, and a limit on the work for areas and the check. When a limit is reached the app says what was not done; without a whole check there are no factory files.

## Keeping work safe

As in the other apps of the family: safety copy in the app's own folder first, then the file, each on its own queue, so that a dead server holds up nothing. A new file is written beside the old one, read back, and swapped in one step. A file changed by something else is never overwritten without a question. 200 steps of undo; *Go Back to How It Was Opened* and *Open the File's Version* take over the whole board and can be undone.

## Parts

`PCBCore` (no window, tested) and `NovrinPCB` (the app).

| In Core | Does |
|---|---|
| `Units`, `Geometry` | lengths, distances, finding neighbours |
| `Region` | exact polygons: union and difference |
| `Board`, `Edits`, `Library`, `Strokes` | the document, footprints, print letters |
| `Copper`, `Fill`, `Joins` | all copper, areas, what is connected and what is still open |
| `Check` | the rules |
| `Diagram`, `DiagramSymbols`, `Changes` | parts and nets from outside, differences |
| `Router` | one connection by itself; only a way that passes the check is taken |
| `Gerber`, `Lists`, `Zip`, `Factory` | writing |
| `GerberReader`, `Readback` | reading again and comparing; uses nothing of the code above |
| `FileFormat`, `JSON`, `Store` | the file |
| `DXF`, `Paper`, `Letters`, `Painter`, `Scene` | outline from DXF, DXF, PDF, drawing, what is under the pointer |

## The window

Three pages: **Board** (parts and library on the left, drawing in the middle, details on the right), **Footprints** (all sizes, own ones can be changed), **Files** (made again after every change, shown as read back, saved as ZIP).

- Every change goes through one door (`BoardModel.attempt`), which refuses a board that could not be saved. Keys typed one after another in one field are one step of undo.
- Results of the check carry the number of the board they were made from. Findings of an older board are shown as “Checking…”, and are used for nothing. Files are only saved when check and files belong to the board as it is now.
- A track begins on copper and takes its net from there. A piece that breaks a rule is red, says what is in the way, and is not drawn. With ⌥ it is drawn, and the check shows it. Nothing is ever pushed aside.
- Saving the ZIP of a board with faults asks first; Cancel is the first button.
- A board that takes long to draw is drawn beside the window; until then the last picture is moved along.

## Must hold

2,000 parts and 20,000 tracks: a frame while moving under 33 ms (measured: 4 to 25), the check under a second when the areas did not change (measured: 0.2; the first time 1.2), in the background. No internet. The app orders nothing.

`NOVRIN_DATA`, `NOVRIN_DEMO`, `NOVRIN_SNAPSHOT`, `NOVRIN_SELFTEST` work in debug builds with invented boards.

## Sure and not sure

Sure, because read in the specification or tried with a second calculation: Gerber commands and attributes, our own reading back, distances, areas.
Not sure: whether every factory takes the one-layer naming and slots without a question; how each assembler counts turns; the land patterns for a particular maker's part. No board has been made with it yet. **Look at the factory's own preview, and order a few boards first.**

## Later

3D view, full automatic router, arcs in tracks, tracks that follow a moved part, blind vias, own library across boards beyond copying from another board, panels, differential pairs, distances along the surface.
