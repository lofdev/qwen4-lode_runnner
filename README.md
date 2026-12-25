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
  - A **trapped guard** inside a healing hole is crushed (removed from play).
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
- **Guards carry gold.** A free guard that touches a gold piece picks it up and
  carries it off (the piece vanishes from the board). Trap or crush that guard —
  by letting the hole heal around them — and the gold drops in the cell directly
  above them, where you can walk over and collect it. Levels are built so you
  often have to bait guards into traps to free remote gold.
- Guards can't be fought — but lure them into notches and they fall in and are
  trapped (or eventually crushed by the healing ground).
- Climber guards (the second guard type) chase you up and down ladders.
- Standing in a hole when it heals is fatal, dug or natural.

## Levels

1. **GALACTIC COMMANDO** — the classic Lode Runner opening screen, reproduced
   cell-for-cell from the original layout: nine ladders, two horizontal ropes over
   open shafts, six gold pieces, three guards; the exit materializes at the right
   end of the upper platform once every piece is collected
2. **MINE ENTRANCE** — flat dirt floor: walking, gold, and your first notch trap
3. **THE DEEP SHAFT** — ladder shaft with gold at the bottom, shelf + exit on a
   ladder, a horizontal rope strung over the shaft mouth (walk across), walker +
   climber guards
4. **GOLD RUN** — two shelves on ladders; floor gold and a floor-level exit
5. **TRAP MASTER** — open dirt floor and three guards: a notch-trap playground,
   plus a shelf, floor gold and a floor-level exit
6. **FINAL HAUL** — everything at once: two shelves, a shaft with a rope strung over
   its mouth, floor-level exit and gold, three guards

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
*  gold          E  exit                   P  player start
1  walker guard    2  climber guard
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