import Foundation

// Headless simulation tests for LodeRunner game logic (28x16 grid edition).
// Compiled with Game.swift + Levels.swift only (no Metal/AppKit).
//
// Controls under test: J/L run, I/K climb, U dig down-left, O dig down-right.
// Ground heals after Game.healDelay seconds; being inside a hole when it heals
// costs the player a life and restarts the level.

func inp(l: Bool = false, r: Bool = false, u: Bool = false, d: Bool = false,
         digL: Bool = false, digR: Bool = false) -> InputState {
    InputState(left: l, right: r, up: u, down: d,
               digLeftPressed: digL, digRightPressed: digR)
}

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    if cond { print("  PASS: \(msg)") } else { print("  FAIL: \(msg)"); failures += 1 }
}
func fmt(_ v: Double) -> String { String(format: "%.2f", v) }

// The flat mine/shaft levels put their dirt floor at rows 11..14 -> walking
// surface y=11 (the classic level-1 bottom floor is row 15, surface y=15).
let SURFACE = 11.0

print("== Scenario A: level load, walking, gold collection ==")
do {
    let g = Game() // GALACTIC COMMANDO — the classic opening screen
    check(g.levelIndex == 0, "starts on level 1")
    check(g.totalCount == 6, "L1 has 6 gold (got \(g.totalCount))")
    check(abs(g.player.y - 15) < 0.01,
          "player spawns standing on the bottom floor y=15 (y=\(fmt(g.player.y)))")
    for _ in 0..<90 { g.update(dt: 1.0 / 60.0, input: inp(r: true)) }
    check(!g.player.trapped, "not falsely trapped while walking")
    check(g.collectedCount >= 1,
          "collected the bottom-floor gold by walking over it (got \(g.collectedCount))")
}

print("== Scenario B: diagonal dig creates a notch; falling in is a trap ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let x0 = g.player.x
    let fc = Int(x0.rounded(.down))
    g.update(dt: 1.0 / 60.0, input: inp(digR: true)) // O: dig down-right
    check(g.tile(fc + 1, 11) == .empty, "O cleared the dirt cell down-right of the feet")
    check(!g.dug.isEmpty, "dug cell is tracked as a hole")
    // walk right into the notch
    var frames = 0
    while g.player.y < SURFACE + 0.5 && frames < 120 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        frames += 1
    }
    check(g.player.y > SURFACE + 0.5, "fell into the notch (y=\(fmt(g.player.y)))")
    // keep holding right: a dug hole has no rim step-out — you are stuck inside
    for _ in 0..<120 { g.update(dt: 1.0 / 60.0, input: inp(r: true)) }
    check(g.player.y > SURFACE + 0.5 && g.player.trapped,
          "cannot climb back out of a dug hole without a ladder (y=\(fmt(g.player.y)), trapped=\(g.player.trapped))")
}

print("== Scenario C: unoccupied notches heal back into dirt ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let x0 = g.player.x
    let fc = Int(x0.rounded(.down))
    g.update(dt: 1.0 / 60.0, input: inp(digR: true))
    check(g.tile(fc + 1, 11) == .empty, "notch is open")
    // stand well away from it and wait past the heal delay
    for _ in 0..<Int((Game.healDelay + 1.5) * 60) { g.update(dt: 1.0 / 60.0, input: inp()) }
    check(g.tile(fc + 1, 11) == .dirt, "ground healed back into dirt after \(Game.healDelay)s")
    check(g.dug.isEmpty, "no holes remain tracked")
}

print("== Scenario D: guard falls into a dug notch and is neutralized ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    var neutralizedFrame = -1
    for frame in 0..<(60 * 40) {
        let p = g.player
        var i = inp()
        let freeGuardNear = g.guards.contains(where: { !$0.e.trapped && abs($0.e.x - p.x) < 3.5 })
        if freeGuardNear && p.onGround {
            // dig a notch toward whichever side the guard is on, then stand still
            if let gd = g.guards.first(where: { !$0.e.trapped && abs($0.e.y - p.y) < 0.6 }) {
                i = gd.e.x > p.x ? inp(digR: true) : inp(digL: true)
            }
        }
        g.update(dt: 1.0 / 60.0, input: i)
        let stillFree = g.guards.contains(where: { !$0.e.trapped })
        if neutralizedFrame < 0 && !stillFree { neutralizedFrame = frame }
        if neutralizedFrame >= 0 { break }
    }
    check(neutralizedFrame >= 0,
          "guard was trapped (or crushed by the healing ground) at frame \(neutralizedFrame)")
}

print("== Scenario E: full playthrough of the flat mine level to the exit ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    var digCooldown = 0
    var waitingForTrap = false
    var finished = false
    for frame in 0..<(60 * 85) {
        let p = g.player
        var threatened = false
        var anyFreeGuardClose = false
        var guardSide: Double = 1
        for gd in g.guards where !gd.e.trapped {
            if abs(gd.e.x - p.x) < 8 { anyFreeGuardClose = true }
            let dx = gd.e.x - p.x
            if abs(gd.e.y - p.y) < 0.6 && abs(dx) < 4.5 {
                threatened = true
                guardSide = dx >= 0 ? 1 : -1
            }
        }
        digCooldown -= 1

        var i = inp()
        let grounded = p.onGround && !p.trapped
        if waitingForTrap {
            // stand perfectly still until the guard is trapped/crushed/gone —
            // falling into our own notch must not read as "threat over"
            if !anyFreeGuardClose { waitingForTrap = false }
        } else if threatened {
            if grounded && digCooldown <= 0 {
                i = guardSide > 0 ? inp(digR: true) : inp(digL: true)
                digCooldown = 18
                waitingForTrap = true
            }
        } else {
            i.right = g.state == .playing
        }

        if p.trapped {
            i = inp()
            if frame % 90 == 0 { g.loadLevel(g.levelIndex) } // R-restart safety net
        }
        g.update(dt: 1.0 / 60.0, input: i)
        if g.state == .levelComplete { finished = true; break }
        if g.state == .gameOver { break }
    }
    check(finished, "reached the exit and completed level 1 (gold=\(g.collectedCount)/\(g.totalCount), lives=\(g.lives))")
}

print("== Scenario F: ladder climb ends standing on the ladder top (level 4) ==")
do {
    let g = Game()
    g.loadLevel(3) // GOLD RUN: floor y=11, shelf B row 8 cols 4..8, ladder col 9 rows 8..10
    check(abs(g.player.y - SURFACE) < 0.01, "L4 player spawns on floor y=11 (y=\(fmt(g.player.y)))")
    var frames = 0
    while g.player.x < 9.3 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        frames += 1
    }
    check(abs(g.player.x - 9.5) < 0.8, "reached the ladder column (x=\(fmt(g.player.x)))")
    var sawClimb = false
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if g.player.climbing { sawClimb = true }
        if sawClimb && !g.player.climbing && g.player.onGround { break }
    }
    check(sawClimb, "grabbed and climbed the ladder")
    check(abs(g.player.y - 8) < 0.2 && g.player.x >= 9.0 && g.player.x < 10.0,
          "climb ends standing on the ladder top at y=8 (y=\(fmt(g.player.y)), x=\(fmt(g.player.x)))")
}

print("== Scenario G: rope IS support — walk across the shaft mouth with J/L alone ==")
do {
    let g = Game()
    g.loadLevel(2) // THE DEEP SHAFT: rope over the shaft mouth, row 10 cols 13-14
    g.debugClearGuards()
    var maxY = 0.0
    var crossedMouth = false
    for _ in 0..<60 * 30 {
        if g.player.x >= 15.2 { break }
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        maxY = max(maxY, g.player.y)
        let p = g.player
        if p.x >= 14.0 && p.x < 15.0 { crossedMouth = true }
    }
    check(crossedMouth, "walked over the shaft mouth (rope cells at body height)")
    check(maxY < SURFACE + 0.1,
          "never fell while crossing — the rope supports (max y=\(fmt(maxY)))")
    check(g.player.onGround && abs(g.player.y - SURFACE) < 0.1 && g.player.x > 15.0,
          "reached the far rim by walking alone (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")

    // K over the OPEN column drops through the rope into the shaft — the only way down
    g.loadLevel(2)
    g.debugClearGuards()
    var dropped = false
    for _ in 0..<60 * 30 {
        let p = g.player
        if p.onGround && abs(p.y - SURFACE) < 0.1 && p.x >= 14.05 && p.x < 14.95 {
            for _ in 0..<60 * 10 {
                g.update(dt: 1.0 / 60.0, input: inp(d: true))
                if g.player.y > SURFACE + 1 { dropped = true; break }
            }
            break
        }
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
    }
    check(dropped, "K over the open column drops through the rope into the shaft (y=\(fmt(g.player.y)))")

    // K over the LADDER column climbs down it instead of dropping through
    g.loadLevel(2)
    g.debugClearGuards()
    var climbed = false
    for _ in 0..<60 * 30 {
        let p = g.player
        if p.onGround && abs(p.y - SURFACE) < 0.1 && p.x >= 13.05 && p.x < 13.95 {
            for _ in 0..<60 * 10 {
                g.update(dt: 1.0 / 60.0, input: inp(d: true))
                if g.player.climbing || g.player.y > SURFACE + 0.5 { climbed = true; break }
            }
            break
        }
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
    }
    check(climbed, "K over the ladder column climbs down the ladder")
}

print("== Scenario R: ladder tops are walkable ground; K descends on demand ==")
do {
    let g = Game()
    g.loadLevel(3) // GOLD RUN: shelf B row 8 cols 4..8, ladder col 9 rows 8..10
    // climb up onto the shelf first (same route as scenario F)
    var frames = 0
    while g.player.x < 9.3 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        frames += 1
    }
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if !g.player.climbing && g.player.onGround && g.player.y < 9 { break }
    }
    check(abs(g.player.y - 8) < 0.2, "on shelf B (y=\(fmt(g.player.y)))")

    // walk right across the shelf edge and onto the ladder top: it must behave
    // exactly like ground — stand on it, no auto-descent, no freeze
    var steps = 0
    while g.player.x < 9.3 && steps < 120 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        steps += 1
    }
    check(g.player.onGround && !g.player.climbing && abs(g.player.y - 8) < 0.05
          && g.player.x > 9.0,
          "walked across the ladder top like a brick (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")

    // pressing K while standing on it grabs the ladder and descends — only on
    // explicit input, never automatically
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(d: true))
        if g.player.onGround && !g.player.climbing { break }
    }
    check(g.player.onGround && abs(g.player.y - SURFACE) < 0.05,
          "K descended the ladder to the floor (y=\(fmt(g.player.y)))")

    // and walking right off its far edge falls, exactly like any ledge
    g.loadLevel(3)
    g.debugClearGuards()
    frames = 0
    while g.player.x < 9.3 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        frames += 1
    }
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if !g.player.climbing && g.player.onGround && g.player.y < 9 { break }
    }
    var fellOff = false
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        if !g.player.onGround && g.player.y > 8.5 { fellOff = true; break }
    }
    check(fellOff, "walking off the far edge of a ladder top falls like any ledge")
}

print("== Scenario H: shaft climb-out both ways (level 3, no softlock) ==")
do {
    let g = Game()
    g.loadLevel(2) // THE DEEP SHAFT: shaft cols 13-14, ladder col 13 rows 11..14, floor y=11

    // drop into the shaft through the rope over the open column — walking across
    // the mouth is safe now, so K is the only way down; falls are straight (no drift)
    var frames = 0
    var dropping = false
    while !(g.player.y > 14.5 && g.player.onGround) && frames < 60 * 30 {
        var i = inp(r: true)
        if !dropping && g.player.onGround && abs(g.player.y - SURFACE) < 0.1
            && g.player.x >= 14.05 && g.player.x < 14.55 {
            i = inp(r: true, d: true) // K over the open column drops through the rope
            dropping = true
        } else if dropping {
            i = inp(r: true)
        }
        g.update(dt: 1.0 / 60.0, input: i)
        frames += 1
    }
    check(g.player.y > 14.5,
          "dropped through the rope to the shaft bottom (y=\(fmt(g.player.y)), x=\(fmt(g.player.x)))")

    // walk back to the ladder column and climb out (no side input -> exits left)
    frames = 0
    while g.player.x > 13.8 && frames < 60 * 5 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true))
        frames += 1
    }
    for _ in 0..<300 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if g.player.onGround && !g.player.climbing && g.player.y < SURFACE + 0.5 { break }
    }
    check(g.player.onGround && g.player.y < SURFACE + 0.5,
          "climbed out of the shaft (y=\(fmt(g.player.y)), x=\(fmt(g.player.x)))")

    // drop in again through the rope, then climb out holding RIGHT -> right side
    frames = 0
    dropping = false
    while !(g.player.y > 14.5 && g.player.onGround) && frames < 60 * 30 {
        var i = inp(r: true)
        if !dropping && g.player.onGround && abs(g.player.y - SURFACE) < 0.1
            && g.player.x >= 14.05 && g.player.x < 14.55 {
            i = inp(r: true, d: true)
            dropping = true
        } else if dropping {
            i = inp(r: true)
        }
        g.update(dt: 1.0 / 60.0, input: i)
        frames += 1
    }
    check(g.player.y > 14.5, "dropped into the shaft again (y=\(fmt(g.player.y)))")
    frames = 0
    while g.player.x > 13.8 && frames < 60 * 5 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true))
        frames += 1
    }
    // climb straight out (I only) -> stand on the ladder top; a mid-climb side-step
    // now falls into the gap column, so the rim exit goes over the top...
    for _ in 0..<300 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if g.player.onGround && !g.player.climbing && g.player.y < SURFACE + 0.5 { break }
    }
    check(g.player.onGround && !g.player.climbing && abs(g.player.y - SURFACE) < 0.1
          && g.player.x >= 13.0 && g.player.x < 14.0,
          "climbed out standing on the ladder top (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")
    // ...then walk RIGHT across the rope mouth onto the far rim
    for _ in 0..<60 * 20 {
        let p = g.player
        if p.onGround && !p.climbing && p.x > 14.6 { break }
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
    }
    check(g.player.onGround && !g.player.climbing && g.player.x > 14.6
          && g.player.y < SURFACE + 0.5,
          "walked across the rope mouth onto the RIGHT rim (x=\(fmt(g.player.x)), y=\(fmt(g.player.y))) — no softlock")
}

print("== Scenario I: timer expiry costs a life and resets the level ==")
do {
    let g = Game()
    let livesBefore = g.lives
    g.timeRemaining = 0.2
    for _ in 0..<30 { g.update(dt: 1.0 / 60.0, input: inp()) }
    check(g.lives == livesBefore - 1, "lost a life when time ran out (lives \(livesBefore) -> \(g.lives))")
    check(g.state == .playing && g.timeRemaining > 50, "level restarted with fresh timer (t=\(fmt(g.timeRemaining)))")
}

print("== Scenario J: gold stays put while supported ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    // mine level: gold at col 7 row 10 rests on the dirt floor row 11
    let before = g.golds.first(where: { $0.col == 7 })!
    check(before.row == 10 && before.yOff == 0, "gold starts resting at row 10")
    for _ in 0..<60 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let after = g.golds.first(where: { $0.col == 7 })!
    check(after.row == 10 && !after.collected, "supported gold does not fall or vanish")
}

print("== Scenario K: SPEC — healing ground kills a player standing in the hole ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let livesBefore = g.lives
    let x0 = g.player.x
    let fc = Int(x0.rounded(.down))
    g.update(dt: 1.0 / 60.0, input: inp(digR: true))   // notch at (fc+1, 11)
    // walk into the notch, then stop pressing keys and stand in it while the
    // heal timer runs out (a dug hole is a trap — there is no stepping back out)
    var frames = 0
    while g.player.y < SURFACE + 0.5 && frames < 120 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        frames += 1
    }
    check(g.player.y > SURFACE + 0.5, "player is down inside the notch (y=\(fmt(g.player.y)))")
    // wait out the heal delay while standing in it
    for _ in 0..<Int((Game.healDelay + 2.0) * 60) { g.update(dt: 1.0 / 60.0, input: inp()) }
    check(g.lives == livesBefore - 1, "lost a life when the ground healed around us (lives \(livesBefore) -> \(g.lives))")
    check(abs(g.player.y - SURFACE) < 0.05 && abs(g.player.x - x0) < 0.6,
          "level restarted from the beginning (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")
}

print("== Scenario L: healing ground crushes a trapped guard ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    var trappedOnce = false
    var crushedFrame = -1
    for frame in 0..<(60 * 45) {
        let p = g.player
        var i = inp()
        let freeGuardNear = g.guards.contains(where: { !$0.e.trapped && abs($0.e.x - p.x) < 3.5 })
        if freeGuardNear && p.onGround {
            if let gd = g.guards.first(where: { !$0.e.trapped && abs($0.e.y - p.y) < 0.6 }) {
                i = gd.e.x > p.x ? inp(digR: true) : inp(digL: true)
            }
        }
        g.update(dt: 1.0 / 60.0, input: i)
        if !trappedOnce && g.guards.contains(where: \.e.trapped) { trappedOnce = true }
        if trappedOnce && crushedFrame < 0 && g.guards.isEmpty { crushedFrame = frame }
        if crushedFrame >= 0 { break }
    }
    check(trappedOnce, "guard got trapped in the notch")
    check(crushedFrame >= 0,
          "trapped guard was crushed when the ground healed (frame \(crushedFrame), guards left: \(g.guards.count))")
}

print("== Scenario M: atomic occupancy — walk across an enemy filling a hole ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let fc = Int(g.player.x.rounded(.down)) // player column; the notch goes to fc+1
    g.debugDig(c: fc + 1, r: 11)
    let aIdx = g.debugAddGuard(x: Double(fc + 1) + 0.5, y: 12) // feet at hole bottom
    for _ in 0..<30 { g.update(dt: 1.0 / 60.0, input: inp()) }
    check(g.guards[aIdx].e.onGround && g.cellFilled(fc + 1, 11),
          "guard settles into the hole and fills its cell")

    // walk right across the occupied notch; track y while centered over it
    var maxYOverHole = SURFACE
    var crossed = false
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        let p = g.player
        if abs(p.x - (Double(fc + 1) + 0.5)) < 0.45 {
            maxYOverHole = max(maxYOverHole, p.y)
        }
        if p.x > Double(fc + 1) + 1.2 { crossed = true; break }
    }
    check(crossed && maxYOverHole <= SURFACE + 0.05,
          "runner walked across the occupied hole without falling (max y over hole=\(fmt(maxYOverHole)))")
    check(abs(g.player.y - SURFACE) < 0.05,
          "back on the surface past the hole (y=\(fmt(g.player.y)))")
}

print("== Scenario N: atomic stacking — a second guard lands on the first's head ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let fc = Int(g.player.x.rounded(.down))
    g.debugDig(c: fc + 1, r: 11)
    _ = g.debugAddGuard(x: Double(fc + 1) + 0.5, y: 12) // fills (fc+1, 11)
    for _ in 0..<30 { g.update(dt: 1.0 / 60.0, input: inp()) }

    let bIdx = g.debugAddGuard(x: Double(fc + 1) + 0.5, y: 6) // drop into the same column
    var landed = false
    for _ in 0..<240 { // stays well inside the 5s heal window
        g.update(dt: 1.0 / 60.0, input: inp())
        if g.guards[bIdx].e.onGround { landed = true; break }
    }
    let b = g.guards[bIdx].e
    check(landed && abs(b.y - SURFACE) < 0.05,
          "second guard landed on the first's head at surface level (y=\(fmt(b.y)))")
    check(g.cellFilled(fc + 1, 10),
          "stacked guard fills the cell above the hole — one entity per cell")
    check(!b.trapped, "stacked guard is not trapped (it can walk off)")

    // let it patrol a bit: must stay on the surface, never sink into the hole
    var maxY = b.y
    for _ in 0..<90 {
        g.update(dt: 1.0 / 60.0, input: inp())
        maxY = max(maxY, g.guards[bIdx].e.y)
    }
    check(g.guards[bIdx].e.onGround && maxY <= SURFACE + 0.05,
          "stacked guard stays on the surface while walking off (max y=\(fmt(maxY)))")
}

print("== Scenario O: falls are perfectly straight down (no mid-air drift) ==")
do {
    let g = Game()
    g.loadLevel(2) // THE DEEP SHAFT: K through the rope at col 14 is the only way down
    var fallX: Double? = nil
    var frames = 0
    var dropping = false
    while g.player.y < 14.5 && frames < 60 * 30 {
        var i = inp(r: true) // hold right the whole way down (no mid-air steering)
        if !dropping && g.player.onGround && abs(g.player.y - SURFACE) < 0.1
            && g.player.x >= 14.05 && g.player.x < 14.55 {
            i = inp(r: true, d: true) // K over the open column drops through the rope
            dropping = true
        } else if dropping {
            i = inp(r: true)
        }
        g.update(dt: 1.0 / 60.0, input: i)
        if g.player.y > SURFACE + 0.5 && fallX == nil { fallX = g.player.x }
        frames += 1
    }
    check(g.player.y > 14.5, "fell to the shaft bottom via the rope drop (y=\(fmt(g.player.y)))")
    check(fallX != nil && abs(g.player.x - (fallX ?? 0)) < 0.001,
          "held right mid-air but fell straight down (x stayed \(fmt(g.player.x)))")
    // the drop column is col 14 — no drift into the far wall
    check(g.player.x > 13.9 && g.player.x < 14.6,
          "landed in the fall column, not drifted into the far wall (x=\(fmt(g.player.x)))")

    // guards obey the same rule: drop one down an empty column (col 8 — no rope
    // overhead) and watch its x
    g.loadLevel(2)
    let gi = g.debugAddGuard(x: 8.5, y: 6)
    var guardDrift = 0.0
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp())
        let gd = g.guards[gi].e
        if !gd.onGround && !gd.climbing { guardDrift = max(guardDrift, abs(gd.x - 8.5)) }
        if gd.onGround { break }
    }
    check(g.guards[gi].e.onGround && guardDrift < 0.001,
          "guard fell straight down too (max airborne drift=\(fmt(guardDrift)))")
}

print("== Scenario P: a trapped guard drops carried gold right above its head ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let fc = Int(g.player.x.rounded(.down)) // ~2; the hole goes at fc+3
    g.debugDig(c: fc + 3, r: 11)
    _ = g.debugAddGuard(x: Double(fc + 1) + 0.5, y: SURFACE, carrying: true)
    // the guard walks right into the hole; stay well inside the 5s heal window
    var released = false
    for _ in 0..<120 {
        g.update(dt: 1.0 / 60.0, input: inp())
        if g.guards.contains(where: { $0.e.trapped })
            && g.golds.contains(where: { $0.col == fc + 3 && $0.row == 10
                                            && $0.carriedBy == nil && !$0.collected }) {
            released = true
            break
        }
    }
    check(released, "carrying guard fell in and dropped its gold in the cell directly above it")

    // walk right across the trapped guard's head and collect the released gold
    // (short burst — just far enough to cross the hole; the level's own patrolling
    //  guard is still out there and contact would reset the level)
    for _ in 0..<150 { g.update(dt: 1.0 / 60.0, input: inp(r: true)) }
    check(g.collectedCount >= 1,
          "player collected the released gold by walking over it (got \(g.collectedCount))")
}

print("== Scenario Q: crushing a carrying guard drops its gold onto the healed ground ==")
do {
    let g = Game()
    g.loadLevel(1) // flat mine level — mechanics fixture
    for _ in 0..<10 { g.update(dt: 1.0 / 60.0, input: inp()) }
    let fc = Int(g.player.x.rounded(.down)) // ~2; the hole goes at fc+3
    g.debugDig(c: fc + 3, r: 11)
    let gi = g.debugAddGuard(x: Double(fc + 3) + 0.5, y: 12, carrying: true) // stands inside the hole
    let carrierID = g.guards[gi].id
    for _ in 0..<Int((Game.healDelay + 2.0) * 60) { g.update(dt: 1.0 / 60.0, input: inp()) }
    check(g.tile(fc + 3, 11) == .dirt, "the hole healed back into dirt (the guard inside was crushed)")
    check(!g.guards.contains(where: { $0.id == carrierID }),
          "carrying guard was removed from play when the ground healed")
    check(g.golds.contains(where: { $0.col == fc + 3 && $0.row == 10
                                    && $0.carriedBy == nil && !$0.collected }),
          "its gold was released onto the ground directly above where it stood")
}

print("== Scenario S: level 3 is geometrically completable end to end ==")
do {
    let g = Game()
    g.loadLevel(2) // THE DEEP SHAFT — guards cleared so the route is deterministic
    g.debugClearGuards()
    var phase = 0
    var frames = 0
    while frames < 60 * 240 && g.state == .playing {
        frames += 1
        let p = g.player
        var i = inp()
        switch phase {
        case 0: // walk right to the shelf ladder (col 7), climb up onto shelf B
            if p.climbing || (p.onGround && p.x >= 7.25) { i = inp(u: true) } else { i = inp(r: true) }
            if !p.climbing && p.onGround && p.y < 9 { phase = 1 }
        case 1: // shelf B: left over the two golds, then commit right off the edge
            if g.collectedCount >= 2 { i = inp(r: true) }
            else if p.x > 4.3 { i = inp(l: true) }
            else { i = inp(r: true) }
            if !p.onGround && p.y > 9 { phase = 2 }
        case 2: // walk right along the floor; K over the open column drops through the rope
            if !p.onGround { i = inp(r: true) } // falling: no mid-air steering anyway
            else if p.x >= 14.05 && p.x < 14.95 { i = inp(d: true) } // over the gap: drop!
            else { i = inp(r: true) }
            if p.y > 14.5 { phase = 3 }
        case 3: // shaft bottom: right over the gold at col 14, then commit left to ladder
            if g.collectedCount >= 3 { i = inp(l: true) }
            else if p.x < 14.3 { i = inp(r: true) }
            else { i = inp(l: true) }
            if p.x <= 13.4 { phase = 4 }
        case 4: // climb straight up -> stand on the ladder top -> walk right across the rope
            // hold RIGHT while on the ladder top AND while crossing the rope mouth
            // (the window must span both columns — stopping at col 13 would press I
            // mid-rope and stall); the advance check below fires once past the rim
            if p.onGround && !p.climbing && abs(p.y - SURFACE) < 0.1 && p.x >= 13.0 && p.x < 15.0 {
                i = inp(r: true)
            } else {
                i = inp(u: true)
            }
            if p.onGround && !p.climbing && p.y < 11.5 && p.x > 14.6 { phase = 5 }
        case 5: // walk right to the floor gold at col 22
            i = inp(r: true)
            if g.collectedCount >= 4 { phase = 6 }
        case 6: // head left; walking back across the rope mouth is safe — no falling
            i = inp(l: true)
            if p.onGround && p.x <= 7.4 { phase = 7 }
        case 7: // climb the shelf ladder (col 7) up onto its top / the shelf
            if p.climbing || (p.onGround && p.x <= 7.4) { i = inp(u: true) } else { i = inp(l: true) }
            if !p.climbing && p.onGround && p.y < 9 { phase = 8 }
        default: // walk left across the shelf into the exit cell (col 3, row 7)
            i = inp(l: true)
        }
        g.update(dt: 1.0 / 60.0, input: i)
    }
    check(g.state == .levelComplete && g.collectedCount == g.totalCount,
          "completed level 3 end to end (gold=\(g.collectedCount)/\(g.totalCount), lives=\(g.lives))")
}

print("== Scenario T: level-6 rope — walk across with J/L; K drops straight down ==")
do {
    let g = Game()
    g.loadLevel(5) // FINAL HAUL: rope over the shaft mouth (row 10, cols 9-10)
    g.debugClearGuards()
    var maxY = 0.0
    for _ in 0..<60 * 30 {
        if g.player.x >= 11.2 { break }
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        maxY = max(maxY, g.player.y)
    }
    check(g.player.onGround && abs(g.player.y - SURFACE) < 0.1 && g.player.x > 11.0,
          "walked across the level-6 shaft mouth on the rope alone (x=\(fmt(g.player.x)))")
    check(maxY < SURFACE + 0.1, "never fell while crossing (max y=\(fmt(maxY)))")

    // K over the open column (col 10) drops straight down — zero horizontal drift
    g.loadLevel(5)
    g.debugClearGuards()
    var dropping = false
    var dropX = 0.0
    var drift = 0.0
    for _ in 0..<60 * 30 {
        let p = g.player
        if !dropping && p.onGround && abs(p.y - SURFACE) < 0.1
            && p.x >= 10.05 && p.x < 10.95 {
            dropping = true
            dropX = p.x
        }
        var i = inp(r: true)
        if dropping { i = inp(d: true) } // K held -> drop straight down through the rope
        g.update(dt: 1.0 / 60.0, input: i)
        if dropping && !p.onGround { drift = max(drift, abs(g.player.x - dropX)) }
        if dropping && g.player.onGround && g.player.y > SURFACE + 2 { break }
    }
    check(dropping, "reached the rope over the open column")
    check(drift < 0.001, "K dropped straight down through the rope (drift=\(fmt(drift)))")
}

print("== Scenario U: climbing up a ladder ends STANDING ON its top — no sideways teleport ==")
do {
    let g = Game()
    g.loadLevel(2) // THE DEEP SHAFT: shaft ladder col 13 rows 11..14, rope over the mouth
    g.debugClearGuards()
    // drop into the shaft through the rope over the open column (walking across
    // the mouth is safe now), then walk left to the ladder column and climb up
    var frames = 0
    var dropping = false
    while !(g.player.y > 14.5 && g.player.onGround) && frames < 60 * 30 {
        var i = inp(r: true)
        if !dropping && g.player.onGround && abs(g.player.y - SURFACE) < 0.1
            && g.player.x >= 14.05 && g.player.x < 14.55 {
            i = inp(r: true, d: true); dropping = true
        } else if dropping {
            i = inp(r: true)
        }
        g.update(dt: 1.0 / 60.0, input: i); frames += 1
    }
    check(g.player.y > 14.5, "dropped through the rope to the shaft bottom (y=\(fmt(g.player.y)))")
    frames = 0
    while g.player.x > 13.4 && frames < 60 * 5 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true)); frames += 1
    }
    for _ in 0..<300 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if g.player.onGround && !g.player.climbing { break }
    }
    check(g.player.onGround && !g.player.climbing
          && abs(g.player.y - SURFACE) < 0.1
          && g.player.x >= 13.0 && g.player.x < 14.0,
          "climb-out ends standing ON the ladder top, col 13 (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")
    // I at a ladder top (nothing above) must not start an empty climb or drop —
    // the player simply stays standing there
    for _ in 0..<60 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
    }
    check(g.player.onGround && !g.player.climbing && abs(g.player.y - SURFACE) < 0.1
          && g.player.x >= 13.0 && g.player.x < 14.0,
          "I at a ladder top is a no-op — stays standing (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")

    // same rule on level 4: climbing col 9 must end on the ladder top (x in [9,10)),
    // not snapped sideways onto the shelf
    g.loadLevel(3)
    g.debugClearGuards()
    frames = 0
    while g.player.x < 9.3 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true)); frames += 1
    }
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if !g.player.climbing && g.player.onGround { break }
    }
    check(abs(g.player.y - 8) < 0.1 && g.player.x >= 9.0 && g.player.x < 10.0,
          "L4 climb ends on the ladder top, not snapped onto the shelf (x=\(fmt(g.player.x)), y=\(fmt(g.player.y)))")
}

print("== Scenario V: falls crossing a rope are arrested — player or guard ==")
do {
    let g = Game()
    g.loadLevel(2) // THE DEEP SHAFT: rope at row 10 cols 13-14; open column 14 below
    g.debugClearGuards()
    // drop a guard from above the rope line into the open column: its fall path
    // crosses the rope cell, so the fall must arrest there (Rule 1, positional)
    let gi = g.debugAddGuard(x: 14.5, y: 8.0)
    var arrestedFrame = -1
    for f in 0..<60 * 10 {
        g.update(dt: 1.0 / 60.0, input: inp())
        let ge = g.guards[gi].e
        if ge.onGround && abs(ge.y - SURFACE) < 0.1 { arrestedFrame = f; break }
    }
    check(arrestedFrame >= 0,
          "guard's fall was arrested by the rope (y=\(fmt(g.guards[gi].e.y)))")
    check(g.guards[gi].e.y < SURFACE + 2.5, "guard never reached the shaft floor")

    // holding a direction while standing on a ladder top must never freeze the
    // player: I+left from the L4 ladder top has to walk off / move, not hang in mid-climb
    g.loadLevel(3)
    g.debugClearGuards()
    var frames = 0
    while g.player.x < 9.3 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true)); frames += 1
    }
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if !g.player.climbing && g.player.onGround { break }
    }
    let xTop = g.player.x
    var moved = false
    for _ in 0..<120 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true, u: true)) // left + I held together
        if abs(g.player.x - xTop) > 0.3 { moved = true; break }
    }
    check(moved, "I+direction on a ladder top moves the player — no mid-climb freeze (x=\(fmt(g.player.x)))")
}

print("== Scenario W: ladder side-steps follow the universal rule (open -> move, unsupported -> fall) ==")
do {
    // (a) L4 col-9 ladder: mid-climb, step RIGHT into open space -> fall straight down
    let g = Game()
    g.loadLevel(3) // GOLD RUN: ladder col 9 rows 8..10; floor y=11; col 10 is open air
    g.debugClearGuards()
    var frames = 0
    while g.player.x < 9.3 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true)); frames += 1
    }
    // climb until clearly mid-ladder (feet above row 10)
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if g.player.climbing && g.player.y < 9.8 { break }
    }
    check(g.player.climbing && g.player.y < 9.8, "climbed mid-ladder (y=\(fmt(g.player.y)))")
    // step right into the open column — unsupported -> fall straight down to the floor
    var fallX: Double? = nil
    var drift = 0.0
    for _ in 0..<60 * 10 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true)) // hold right; no mid-air steering
        let p = g.player
        if !p.climbing && !p.onGround {
            if fallX == nil { fallX = p.x }
            drift = max(drift, abs(p.x - (fallX ?? p.x)))
        }
        if p.onGround && !p.climbing { break }
    }
    check(!g.player.climbing && g.player.onGround && abs(g.player.y - SURFACE) < 0.1,
          "stepped off into open space and fell to the floor (y=\(fmt(g.player.y)))")
    check(abs(g.player.x - 10.5) < 0.1, "landed in the stepped-into column (x=\(fmt(g.player.x)))")
    check(drift < 0.001, "the fall was perfectly straight down (drift=\(fmt(drift)))")

    // (b) L3 shaft ladder: mid-climb, step LEFT into a wall -> the climb continues
    g.loadLevel(2) // THE DEEP SHAFT: ladder col 13; dirt wall at col 12
    g.debugClearGuards()
    frames = 0
    var dropping = false
    while !(g.player.y > 14.5 && g.player.onGround) && frames < 60 * 30 {
        var i = inp(r: true)
        if !dropping && g.player.onGround && abs(g.player.y - SURFACE) < 0.1
            && g.player.x >= 14.05 && g.player.x < 14.55 {
            i = inp(r: true, d: true); dropping = true
        } else if dropping {
            i = inp(r: true)
        }
        g.update(dt: 1.0 / 60.0, input: i); frames += 1
    }
    frames = 0
    while g.player.x > 13.4 && frames < 60 * 5 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true)); frames += 1
    }
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if g.player.climbing && g.player.y < 13.5 { break }
    }
    check(g.player.climbing, "climbed the shaft ladder (y=\(fmt(g.player.y)))")
    let xWall = g.player.x
    for _ in 0..<60 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true)) // left is a dirt wall at col 12
    }
    check(g.player.climbing && abs(g.player.x - xWall) < 0.001,
          "a wall blocks the side-step — still climbing, unmoved (x=\(fmt(g.player.x)))")

    // (c) a climber guard levels with the player and steps off into open space -> falls
    g.loadLevel(2)
    g.debugClearGuards()
    _ = g.debugAddGuard(x: 13.5, y: 15.0, kind: .climber) // shaft bottom, ladder column
    g.debugSetPlayer(x: 16.0, y: SURFACE)                  // player waits on the right rim
    var guardFell = false
    for _ in 0..<60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp())
        let ge = g.guards[0].e
        if !ge.climbing && !ge.onGround && ge.y > SURFACE + 1 { guardFell = true }
        if guardFell && ge.onGround && ge.y > 14.5 { break }
    }
    let ge = g.guards[0].e
    check(guardFell, "guard stepped off the ladder into open space and fell (y=\(fmt(ge.y)))")
    check(ge.onGround && abs(ge.x - 14.5) < 0.1 && ge.y > 14.5,
          "guard landed straight down in the gap column (x=\(fmt(ge.x)), y=\(fmt(ge.y)))")
}

print("== Scenario X: the classic level-1 layout loads and its routes work ==")
do {
    let g = Game() // GALACTIC COMMANDO — the classic opening screen
    check(g.totalCount == 6, "six gold pieces")
    check(g.guards.count == 3, "three guards")
    for gd in g.guards {
        let c = Int(gd.e.x.rounded(.down))
        let below = Int((gd.e.y + 0.02).rounded(.down))
        check(g.solid(c, below), "guard at col \(c) stands on solid footing")
    }
    // ropes only ever run horizontally — no vertical strands anywhere
    var verticalRope = false
    for c in 0..<g.cols {
        for r in 0..<g.rows where g.barAt(c, r) {
            if g.barAt(c, r + 1) || (r > 0 && g.barAt(c, r - 1)) { verticalRope = true }
        }
    }
    check(!verticalRope, "no vertical rope strands")

    // route smoke test: bottom floor -> col-4 ladder -> row-13 platform -> its gold
    var frames = 0
    while g.player.x > 4.4 && frames < 60 * 20 {
        g.update(dt: 1.0 / 60.0, input: inp(l: true)); frames += 1
    }
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(u: true))
        if !g.player.climbing && g.player.onGround && g.player.y < 14 { break }
    }
    check(!g.player.climbing && g.player.onGround && abs(g.player.y - 13) < 0.1,
          "climbed the col-4 ladder onto the row-13 platform (y=\(fmt(g.player.y)))")
    for _ in 0..<240 {
        g.update(dt: 1.0 / 60.0, input: inp(r: true))
        if g.collectedCount >= 1 { break }
    }
    check(g.collectedCount >= 1,
          "collected the platform gold by walking over it (got \(g.collectedCount))")
}

print()
if failures == 0 {
    print("ALL SIMULATION TESTS PASSED")
} else {
    print("\(failures) TEST(S) FAILED")
    exit(1)
}