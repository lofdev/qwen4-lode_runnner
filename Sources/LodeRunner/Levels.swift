import Foundation

// MARK: - Level data
//
// Each level is an ASCII map, 28 columns x 16 rows (the whole playfield fits on
// screen — no scrolling). Legend:
//   #  dirt      (diggable; heals back after a few seconds)
//   =  stone     (indestructible)
//   |  rope      (horizontal support at body height: walk across with J/L;
//                 a fall crossing it is arrested; K over open space drops
//                 through into the shaft — ropes only ever run horizontally)
//   H  ladder    (vertical climb)
//   *  gold
//   E  exit location (appears once all gold is collected)
//   X  exit on a ladder top (the ladder stays in place — climb to the
//      very top of that ladder to escape)
//   P  player start
//   1  guard (walkers and climbers share one chase AI — see Game.swift)
//   2  guard: the same AI; kept for level-data compatibility
//
// Digging is diagonal-down only (U = down-left, O = down-right), which clears a
// foot-level notch beside the player — it can never clear a body-level wall cell.
// There are no step-ups and no diagonal movement (Rule 3: left/right only into
// non-wall space), so levels use ladders, ropes and pre-carved shafts for
// verticality; notches serve as guard traps and fall hazards (the ground
// heals after a while, and it is fatal to be inside a hole when it does).
// A body inside a *dug* hole can never climb back out over the rim (only a
// ladder in its column could — digging never makes those), so keep every
// route a player must travel free of reliance on escaping their own holes.
// Falls are always straight down (no mid-air steering). Free guards pick up and
// carry gold; trapping or crushing a carrier releases it in the cell directly
// above them, so remote gold is meant to be freed via guard traps.
//
// Entities are atomic on cells: a grounded entity fills exactly one grid cell and
// that filled cell acts as ground for everyone else — runners and guards can walk
// across the top of an enemy standing in a hole, and entities stack inside
// occupied shafts instead of sharing a cell (see Game.swift, "Atomic cell
// occupancy").

struct LevelDef {
    let name: String
    let timeLimit: Int
    let rows: [String]
}

let levelWidth = 28
let levelHeight = 16

let levels: [LevelDef] = [
    // Level 1 — the classic Lode Runner opening screen, reproduced cell-for-cell
    // from the original layout (28x16): nine ladders, two horizontal ropes over
    // open shafts, six gold pieces, three guards, and the commando starting on
    // the bottom floor. The exit materializes at the right end of the upper
    // platform once every piece is collected.
    LevelDef(
        name: "GALACTIC COMMANDO",
        timeLimit: 120,
        rows: [
            "..................H.........", // 0
            "....*.........E...H.........", // 1
            "#######H#######...H.........", // 2
            ".......H||||||||||H....*....", // 3
            ".......H....##H...#######H##", // 4
            ".......H....##H..........H..", // 5
            ".....1.H....##H.......*1.H..", // 6
            "##H#####....########H#######", // 7
            "..H.................H.......", // 8
            "..H...........2.....H.......", // 9
            "#########H##########H.......", // 10
            ".........H..........H.......", // 11
            ".......*.H||||||||||H...*...", // 12
            "....H######.........#######H", // 13
            "....H.........P..*.........H", // 14
            "############################", // 15
        ]
    ),

    // Levels 2-10 — cloned cell-for-cell from the original Apple II
    // layouts (screen captures via filmote's Arduboy port). Transcribed
    // programmatically from the level images and validated: every gold
    // piece and every exit is reachable under the game's movement and
    // digging rules.
    // Level 2 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 8 gold, 3 guards; the exit sits at the top of the col-27 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 2",
        timeLimit: 120,
        rows: [
            "...*.......................X", // 0
            "H#####H...........*........H", // 1
            "H.....H....H#########H.*...H", // 2
            "H.*.1.H....H.........H#####H", // 3
            "H#####H....H.........H.....H", // 4
            "H.....H||||H||||||..1H.....H", // 5
            "H.....H....H.....H#########H", // 6
            "H.....H....H..*..H.........H", // 7
            "H...1.H.*..H#####H.........H", // 8
            "###########H.........H###H##", // 9
            "#####......H.........H...H..", // 10
            "#*..#......H...||||||H...H.*", // 11
            "########H#######.....H..####", // 12
            "........H............H......", // 13
            "........H...P........H......", // 14
            "############################", // 15
        ],
    ),
    // Level 3 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 7 gold, 3 guards; the exit sits at the top of the col-27 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 3",
        timeLimit: 120,
        rows: [
            "...........................X", // 0
            "||||||||||....*............H", // 1
            "H.*......H##########H......H", // 2
            "#####H...H..........H#######", // 3
            ".....H.1.H.....*....H.......", // 4
            ".....H######H#####H##.......", // 5
            "..*..H......H.....H..||.....", // 6
            "####H#......H..1..H....||...", // 7
            "....H....H######H##......||*", // 8
            "....H||||H......H..1.......#", // 9
            "....H.......H#########H.....", // 10
            "....H.......H#########H.....", // 11
            "###H##########...*...#####H#", // 12
            "###H##########.H###H.#####H#", // 13
            "...H......P....H###H...*..H.", // 14
            "############################", // 15
        ],
    ),
    // Level 4 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 14 gold, 3 guards; the exit sits at the top of the col-0 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 4",
        timeLimit: 120,
        rows: [
            "X...........................", // 0
            "H|||||||||||................", // 1
            "H.....H.....#.*.#.....H.....", // 2
            "H.*..HHH..*.#####.*..HHH..*.", // 3
            "H.HH..H..HH.......HH..H..HH.", // 4
            "H.H.HHHHH.H.......H.HHHHH.H.", // 5
            "H.H..*1*..H...H...H..*1*..H.", // 6
            "H..H#####H...HHH...H#####H..", // 7
            "H...HHHHH.HH..H..HH.HHHHH...", // 8
            "H.........H.HHHHH.H.........", // 9
            "H....*....H..*1*..H.....*...", // 10
            "H######H...H#####H..H#######", // 11
            "H......H....HHHHH...H.......", // 12
            "H......H............H.......", // 13
            "H......H.......*..P.H.......", // 14
            "############################", // 15
        ],
    ),
    // Level 5 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 7 gold, 4 guards; the exit sits at the top of the col-9 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 5",
        timeLimit: 120,
        rows: [
            ".........X..................", // 0
            ".........H.......*......1...", // 1
            "###......H......####H#######", // 2
            "..##.....H.....##...H.......", // 3
            "...##....H....##....H.......", // 4
            "*1.###...H..*###....H...*...", // 5
            "##H####..H..####H###H#######", // 6
            "..H...##.H.##...H...........", // 7
            "..H*1..##H##....H.....*.....", // 8
            "H###H....H.....#H##H###.....", // 9
            "H...H..............H........", // 10
            "H...H....*.....1...H........", // 11
            "H...H#######H######H#####H##", // 12
            "H...........H............H..", // 13
            "H...........H..P.........H..", // 14
            "############################", // 15
        ],
    ),
    // Level 6 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 16 gold, 5 guards; the exit sits at the top of the col-18 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 6",
        timeLimit: 120,
        rows: [
            "##################X#########", // 0
            "#.*...............H#.1.*...#", // 1
            "#####H####H...*...H#######H#", // 2
            "#####H##############.###..H#", // 3
            "#....H..*.1.....####.###..H#", // 4
            "#H#########H########.###..H#", // 5
            "#H...######H#####**#.###*.H#", // 6
            "#H...######H##############H#", // 7
            "#H...#....*H....*..1...*.#H#", // 8
            "#H...###H#######H#######H#H#", // 9
            "#H..*###H.......H#######H#H#", // 10
            "#H####..H....P..H..##...H#H#", // 11
            "#H####H#####H########**.H#H#", // 12
            "#H####H#####H######*######H#", // 13
            "#H1...H##*##H....*..1.....H#", // 14
            "############################", // 15
        ],
    ),
    // Level 7 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 8 gold, 4 guards; the exit sits at the top of the col-2 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 7",
        timeLimit: 120,
        rows: [
            "..X.........................", // 0
            "..H.................||||||||", // 1
            "..H..........1......H......H", // 2
            "#####H#....#H###...1H....*.H", // 3
            ".....H......H....###H#######", // 4
            "..1..H...*..H.......H.......", // 5
            "#####H####..H.......H.......", // 6
            ".....H......H.......H.......", // 7
            "..*..H...*..H.......H.......", // 8
            "##H############H....H.####.H", // 9
            "..H............H.*..H.####.H", // 10
            "..H..*.........H||||H.#.*#.H", // 11
            "#######H............H.#####H", // 12
            ".......H............H......H", // 13
            ".......H.P........*.H..1...H", // 14
            "############################", // 15
        ],
    ),
    // Level 8 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 7 gold, 6 guards; the exit sits at the top of the col-11 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 8",
        timeLimit: 120,
        rows: [
            "...........X....H...........", // 0
            "...........H....H...........", // 1
            "...*.1...H#H....H#H...1.*...", // 2
            "H#####H||H#H....H#H||H#####H", // 3
            "H#...#H...#H....H#...H#...#H", // 4
            "H#...#H...#H....H#...H#...#H", // 5
            "H#.*.#H...#H....H#...H#.*.#H", // 6
            "H#####H...#H....H#...H#####H", // 7
            "H#...#H...#H....H#...H#...#H", // 8
            "H#...#H|||#H####H#|||H#...#H", // 9
            "H#...#...H#H....H#H...#...#H", // 10
            "H#1*.#...H#H..*1H#H...#.*1#H", // 11
            "H#####...H########H...#####H", // 12
            "H.....#..H........H..#.....H", // 13
            "H......#1H....P...H.#......H", // 14
            "############################", // 15
        ],
    ),
    // Level 9 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 4 gold, 5 guards; the exit sits at the top of the col-0 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 9",
        timeLimit: 120,
        rows: [
            "X...........................", // 0
            "H|||||||||||||||||||||||||||", // 1
            "H#.1...#.............#.....#", // 2
            "H.#####...............#####.", // 3
            "H.#.###...............#*###.", // 4
            "H.#####.1....1......1.#####.", // 5
            "H.###.###################.#.", // 6
            "H.#########.*##.*########H#.", // 7
            "H.#######################H#.", // 8
            "H.#######################H#.", // 9
            "H.##########....#########H#.", // 10
            "H.##########....#########H#.", // 11
            "H.##########...*H########H#.", // 12
            "H...........####H||||||||H..", // 13
            "H..........####.............", // 14
            "H......P..####......1.......", // 15
        ],
    ),
    // Level 10 — cloned cell-for-cell from the original Apple II layout (screen captures via filmote's Arduboy port): 10 gold, 2 guards; the exit sits at the top of the col-25 ladder (X) and materializes once every piece is collected.
    LevelDef(
        name: "LEVEL 10",
        timeLimit: 120,
        rows: [
            "..........*..............X..", // 0
            "........H#######..*......H..", // 1
            "....*...H......######....H..", // 2
            "##########H.........*....H..", // 3
            "..........H######H#####H##..", // 4
            "1.........H......H.....H....", // 5
            "##########H......H.1...H...*", // 6
            "##########H#########...H####", // 7
            "##########H............H....", // 8
            "##########H.......*.|||H....", // 9
            "##......##H.......##...H....", // 10
            "##..**..##H.....*......H....", // 11
            "###########H#######H...H....", // 12
            "...........H.......########H", // 13
            "....*....P.H...............H", // 14
            "############################", // 15
        ],
    ),

    // ---- Test fixtures (not part of the 10-level campaign; the
    // headless simulation suite uses these controlled geometries) ----
    LevelDef(
        name: "MINE ENTRANCE",
        timeLimit: 90,
        rows: [
            "                            ", // 0
            "                            ", // 1
            "                            ", // 2
            "                            ", // 3
            "                            ", // 4
            "                            ", // 5
            "                            ", // 6
            "                            ", // 7
            "                            ", // 8
            "                            ", // 9
            "  P    *     *    1     * E ", // 10
            "############################", // 11
            "############################", // 12
            "############################", // 13
            "############################", // 14
            "============================", // 15
        ]
    ),
    LevelDef(
        name: "THE DEEP SHAFT",
        timeLimit: 100,
        rows: [
            "                            ", // 0
            "                            ", // 1
            "                            ", // 2
            "                            ", // 3
            "                            ", // 4
            "                            ", // 5
            "                            ", // 6
            "   E**                      ", // 7
            "   ====H                    ", // 8
            "       H                    ", // 9
            "  P    H     || 1     * 2   ", // 10  rope over the shaft mouth (cols 13-14)
            "#############H #############", // 11
            "#############H #############", // 12
            "#############H #############", // 13
            "#############H*#############", // 14
            "============================", // 15
        ]
    ),
    LevelDef(
        name: "GOLD RUN",
        timeLimit: 100,
        rows: [
            "                            ", // 0
            "                            ", // 1
            "                            ", // 2
            "                            ", // 3
            "                **          ", // 4
            "              =====H        ", // 5
            "                   H        ", // 6
            "      **           H        ", // 7
            "    =====H         H        ", // 8
            "         H         H        ", // 9
            "  P      H  1      H  2 *  E", // 10 (exit on the floor — no step-ups)
            "############################", // 11
            "############################", // 12
            "############################", // 13
            "############################", // 14
            "============================", // 15
        ]
    ),
    LevelDef(
        name: "FINAL HAUL",
        timeLimit: 120,
        rows: [
            "                            ", // 0
            "                            ", // 1
            "                            ", // 2
            "                            ", // 3
            "              **            ", // 4
            "            =====H          ", // 5
            "                 H          ", // 6
            "     **          H          ", // 7
            "   =====H        H          ", // 8
            "        H        H          ", // 9
            "  P  1  H||  1   H*2 *   E* ", // 10 rope over the shaft mouth (cols 9-10)
            "#########H ############=====", // 11
            "#########H ############=====", // 12
            "#########H ############=====", // 13
            "#########H*############=====", // 14
            "============================", // 15
        ]
    ),
]
