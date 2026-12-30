# Lode Runner — Swift + Metal

A macOS clone of the classic Apple ][ / Broderbund game **Lode Runner**, written in
Swift with hand-rolled Metal rendering (all graphics are procedural shader art —
no image assets) and AppKit for the window/HUD.

The playfield is a fixed, non-scrolling **28×16 tile grid**. The six levels are
original layouts designed in the style of the classics (diggable dirt, ropes,
ladders, patrolling guards, hidden exit), verified reachable by a BFS that mirrors
the in-game movement rules.

## Run it

```sh
cd LodeRunner
swift run -c release
```

Or build once and launch the binary directly:

```sh
swift build -c release
.build/release/LodeRunner
```

Requires macOS 13+ with Apple Silicon / any Metal-capable GPU (Xcode 15+ toolchain).

## Controls

| Key | Action |
|---|---|
| J / L | run left / right — a rope at body height supports you, so you walk across gaps |
| I | climb up ladders (nothing else — ropes need no grab key) |
| K | climb down ladders · drop through a rope over open space · descend from a ladder top |
| U | dig the cell diagonally **down-left** of your feet |
| O | dig the cell diagonally **down-right** of your feet |
| R | restart the current level |
| Space / Enter | confirm on level-complete / game-over screens |

## Rules

- Collect all the gold, then reach the glowing exit hole. Beat the clock; 3 lives.
- **Diagonal digs only.** U/O clear the brick diagonally below-left / below-right of
  your feet (the foot-level *notch* beside you). They can never remove a body-level
  wall cell. The space *directly beside* you must be completely empty to fire —
  a dug hole counts, but gold, ladders and ropes block the shot. Digging works from
  the ground, a ladder, or a bar. Notches serve as guard traps and fall hazards.
- **No step-ups, no diagonal movement.** Left/right is allowed only when the space
  you're moving into is not a wall; verticality comes from ladders, bars and falling.
  You are supported by a wall, a ladder, or a guard directly below you — or by being
  on a ladder/bar yourself. If you aren't supported, you fall straight down with no
  control until something supports you.
- **Ladders are the only vertical climb; ropes/bars only run horizontally and are
  passive support.** A rope cell at body height satisfies Rule 1 ("you are on a
  rope"): walk across gaps with J/L from either rim — no grab key. A fall path that
  crosses a rope is arrested there, player or guard. K over open space drops you
  through the rope into the shaft below (the only way down); K over a ladder column
  climbs down it. Levels 2 and 5 string a rope over each shaft mouth.
- **Ladder tops are walkable ground.** The top cell of a ladder acts exactly like
  a brick: stand on it, walk across it, and walking off its far edge falls — no
  auto-descent, ever. Climbing up a ladder ends with you standing on its top (never
  snapped sideways off it). Press K while standing on a ladder top to climb down it.
  While climbing, left/right steps off into the adjacent column whenever it is not a
  wall — the same rule as anywhere else; if that space has no support you fall
  straight down from there (guards use the same rule when they dismount).
- **The ground heals.** Every dug notch fills back into solid dirt after ~5 seconds
  (`Game.healDelay` in `Game.swift`). Consequences:
  - If the ground heals around **you** (you're standing in the hole), you lose a
    life and the level restarts from the beginning.
  - A **trapped guard** inside a healing hole is crushed — and reappears at a
    random empty spot near the top of the screen (S1).
  - **Gold** sitting in a hole defers the heal until it's collected or falls out,
    so a level can never become unwinnable.
- **Entities are atomic on cells.** A grounded entity *fills* exactly one grid cell
  (the cell its body occupies), and a filled cell acts as ground for everyone else:
  you — or another enemy — can walk across the top of an enemy standing in a hole
  as if it were solid dirt, and anything dropped into an occupied shaft stacks on
  top instead of sharing the cell. Landings always snap to exact cell boundaries.
  Horizontal movement stays tile-only: entities pass through each other sideways,
  so contact with a free guard is still lethal.
- **Falls are perfectly straight down.** There is no mid-air steering and no fall
  damage: once you leave the ground (or a guard steps off a ledge), horizontal
  movement stops until you land.
- **Dug holes are true traps.** Once your body is inside a *dug* hole you cannot
  climb back out over the rim. The only escape from a hole is a ladder in its
  column — and digging never creates those — so a runner stuck in a dug notch is
  flagged TRAPPED on the HUD — press R to restart. Natural terrain notches and
  shafts (never dug) keep their normal escapes via ladders and bars.
- **Guards hunt you, by the book.** Guards follow your movement rules (they can't
  dig), never move into each other, and the more guards a level has, the slower
  each one moves. Each guard takes one step at a time, re-deciding every step
  (no memory): if it shares your row with continuous footing it walks straight at
  you; otherwise it ranks each reachable ladder or drop — reaching your row first
  (shortest horizontal distance), then ending above you, then below you — with
  ties broken down, up, left, right. Route finding is blind to holes you have
  dug: a guard plans across a fresh notch as if it were solid ground and is
  caught when it steps in.
- **Trapped guards wait, then climb out.** A guard that falls into a dug hole is
  caught in it (it can never drop out the bottom onto the floor below) and waits
  ~3.5 seconds (S2) — you can safely walk across its head. Then it rises one row
  and slides sideways out over the rim (S3), unless the ground heals over it
  first (S1).
- **Guards carry gold.** A free guard that touches a gold piece picks it up and
  carries it off (the piece vanishes from the board), and may drop it later while
  running. When a carrying guard falls into a hole it leaves the gold in the cell
  directly above — where you can walk over and collect it. If that space isn't
  empty, the gold is lost for good and no longer required to finish the level.
  Levels are built so you often have to bait guards into traps to free remote gold.
- Guards can't be fought — but lure them into notches and they fall in, drop any
  gold, and are trapped until they climb out or the ground heals.
- Standing in a hole when it heals is fatal, dug or natural.

## Levels

The campaign is the first ten levels of the original Apple II game, cloned
cell-for-cell (levels 2–10 were transcribed programmatically from screen captures
and validated so every gold piece and exit is reachable under the game's movement
and digging rules). Clearing level 10 wins the game.

1. **GALACTIC COMMANDO** — the classic Lode Runner opening screen: nine ladders,
   two horizontal ropes over open shafts, six gold pieces, three guards; the exit
   materializes at the right end of the upper platform once every piece is collected
2–10. **LEVEL 2 … LEVEL 10** — the original layouts: sealed vaults and brick
   masses that must be dug into, rope bridges, ladder shafts, and guard packs.
   Each level's exit sits at the top of a ladder that reaches the top row (the `X`
   marker) and materializes once all of its gold is collected.

Four extra maps after the campaign are **test fixtures** for the headless
simulation suite (flat mine, deep shaft, gold run, final haul) — they are not
reachable through play.

## Code layout

| File | Role |
|---|---|
| `Sources/LodeRunner/main.swift` | AppKit app: window, HUD labels, keyboard handling |
| `Sources/LodeRunner/Renderer.swift` | Metal pipeline (compiled from an in-source shader string), per-frame scene builder, fixed camera |
| `Sources/LodeRunner/Game.swift` | All game logic: physics, diagonal digging, healing ground, climbing, guard AI, gold, collisions |
| `Sources/LodeRunner/Levels.swift` | ASCII level maps + legend (easy to edit — add a row of `#` and it's there) |

The game logic is pure Foundation with no Metal/AppKit dependencies, which makes it
possible to validate the whole simulation headlessly (`./run_tests.sh`) before ever
opening a window.

## Editing levels

Levels are plain ASCII in `Levels.swift`, 28 columns × 16 rows:

```
#  dirt (diggable; heals back after ~5s)   =  stone (indestructible)
|  bar (horizontal only — hang & traverse) H  ladder (vertical climb;
                                           its top cell is walkable ground)
*  gold          E  exit (on open ground)  X  exit on a ladder top
                                           (the ladder stays; climb to the top)
P  player start
1  guard           2  guard (same AI; kept for level-data compatibility)
```

Layout rules that keep a level playable:

- The dirt floor is typically rows 11–14 with stone at row 15 → walking surface y=11.
- There are no step-ups and no diagonal movement: every height change must use a
  ladder, a bar, or a fall. Never place an exit or required gold somewhere only
  reachable by stepping up onto it.
- Diagonal digs can't clear body-level walls, so never require tunnelling through
  2+ tall obstacles — use ladders, bars, or pre-carved shafts instead.
- Keep each guard's patrol area connected (a wall splits it and can strand a guard),
  and keep guards off raised stone pedestals they could never be trapped from.
- Ladder tops sit level with the destination floor; bar runs are horizontal only.
- Gold and exits always rest on something solid or climbable.