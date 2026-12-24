# Lode Runner for macOS — Swift + Metal

A clone of the classic Apple ][ / Broderbund game **Lode Runner**, built as a native
macOS app in Swift with hand-rolled **Metal** rendering. All graphics are procedural
shader art (no image assets), the window/HUD use AppKit, and the five levels are
original layouts designed in the style of the classics — diggable dirt, ropes,
ladders, patrolling guards, gold, and a hidden exit that appears once you've got it
all.

## What we're doing / project layout

```
LodeRunner/
├── Package.swift                  SwiftPM executable target (macOS 13+)
├── README.md                      game-specific docs (rules, level legend)
├── run_tests.sh                   compile + run the headless logic tests
├── Sources/LodeRunner/
│   ├── main.swift                 AppKit app: window, HUD labels, keyboard input
│   ├── Renderer.swift             Metal pipeline + in-source shader string;
│   │                              per-frame scene builder and camera
│   ├── Game.swift                 all game logic: physics, digging, climbing,
│   │                              guard AI, gold, collisions (pure Foundation)
│   └── Levels.swift               5 levels as ASCII maps with a legend
└── Tests/sim/
    └── main.swift                 headless simulation tests that "play" the game
```

The key design decision: **game logic has zero Metal/AppKit dependencies**, so it
can be compiled and tested headlessly — the sim harness plays full levels
programmatically (walking, step-ups, dig traps, climbs, shaft exits) without a
window or GPU.

## Prerequisites

- macOS 13+ on an Apple Silicon / Metal-capable Mac
- Xcode command-line tools (`swiftc`, Swift 5.9+) — `xcode-select --install` if needed

## Compile & run the game

```sh
cd LodeRunner
swift run -c release          # builds and launches the game window
```

Or build once and launch the binary directly:

```sh
cd LodeRunner
swift build -c release
.build/release/LodeRunner
```

### Controls

| Key | Action |
|---|---|
| ← → (or A/D) | run left / right |
| ↑ ↓ (or W/S) | climb ropes & ladders |
| Space | dig — tunnels forward through dirt at body level, or straight down when nothing is in front (the classic guard-trap move) |
| R | restart the current level (escape hatch if you dig yourself into an unclimbable pit) |
| Space / Enter | confirm on level-complete / game-over screens |

Goal: collect all the gold, then reach the glowing exit before time runs out.
Guards can't be fought — but lure them into holes you dig and they're trapped
forever (and gold that falls in on top of them counts for you). Full rules and
the level-editing legend are in [LodeRunner/README.md](LodeRunner/README.md).

## Test

The game logic is validated by a headless simulation suite (24 checks across 10
scenarios: movement, digging, trap-and-trap-guard tactics, ladder/rope climbs with
ledge snap-offs, shaft exits in both directions, timer/lives, gold physics —
including a full level-1 playthrough to the exit):

```sh
./LodeRunner/run_tests.sh
```

Expected output ends with:

```
ALL SIMULATION TESTS PASSED
```

The script compiles `Game.swift` + `Levels.swift` + `Tests/sim/main.swift` into a
standalone binary and runs it — no display or GPU required, so it works over SSH.

To add tests, extend `LodeRunner/Tests/sim/main.swift`: each scenario constructs a
`Game`, feeds it `InputState`s frame by frame at 1/60s steps, and asserts on the
resulting state via the `check(...)` helper.

## Notes & known limitations

- Sprites are static (no walk animation); no sound yet.
- Digging yourself into a pit deeper than one tile traps you — press **R** to
  restart the level (authentic to the arcade original's risk).
- Levels are original designs inspired by classic-style layouts; nothing is copied
  from the original game's assets or data files.