import Foundation

// MARK: - Tiles

enum Tile: UInt8 {
    case empty = 0
    case dirt = 1
    case stone = 2
    case rope = 3
    case ladder = 4
}

// MARK: - Entities

struct Gold {
    var col: Int
    var row: Int          // cell the gold occupies (rests on tile below)
    var yOff: Double = 0  // visual fall offset while dropping (>= 0, downward)
    var vy: Double = 0
    var collected = false
}

struct Entity {
    var x: Double   // center x in tile units
    var y: Double   // feet y in tile units (y grows downward; y == top of the floor row stood on)
    var vx: Double = 0
    var vy: Double = 0
    var onGround = false
    var climbing = false
    var trapped = false
    var facing: Double = 1
    var fallStart: Double? = nil // y where the current airborne phase began

    static let w = 0.62
    static let h = 0.92

    var left: Double { x - Entity.w / 2 }
    var right: Double { x + Entity.w / 2 }
    var top: Double { y - Entity.h }
}

enum GuardKind {
    case walker
    case climber
}

struct Guard {
    var e: Entity
    var kind: GuardKind
    var dir: Double = 1
}

// MARK: - Input

struct InputState {
    var left = false
    var right = false
    var up = false
    var down = false
    var digPressed = false // edge-triggered; cleared by the game each update
}

// MARK: - Game states

enum GameState {
    case playing
    case levelComplete
    case gameOver
    case victory
}

// MARK: - Game

final class Game {
    private(set) var cols = levelWidth
    private(set) var rows = levelHeight
    private(set) var tiles: [Tile] = []
    private(set) var dug: Set<Int> = []       // cells where dirt was removed (holes)
    private(set) var golds: [Gold] = []
    private(set) var player = Entity(x: 2, y: 9)
    private(set) var guards: [Guard] = []
    private(set) var exitCol = 0
    private(set) var exitRow = 0

    private var spawnX = 2.0
    private var spawnY = 9.0

    var levelIndex = 0
    var state: GameState = .playing
    var timeRemaining: Double = 90
    var lives = 3
    var score = 0
    var collectedCount = 0
    var totalCount = 0

    // hooks for the app layer (sounds / effects)
    var onLifeLost: (() -> Void)?
    var onGoldCollected: (() -> Void)?
    var onLevelComplete: (() -> Void)?
    var onDig: (() -> Void)?

    private var digCooldown = 0.0

    init() {
        loadLevel(0)
    }

    // MARK: - Level loading

    func loadLevel(_ index: Int) {
        let def = levels[min(index, levels.count - 1)]
        levelIndex = index
        cols = max(levelWidth, def.rows.map(\.count).max() ?? levelWidth)
        rows = levelHeight
        tiles = Array(repeating: Tile.empty, count: cols * rows)
        dug.removeAll()
        golds.removeAll()
        guards.removeAll()
        collectedCount = 0

        for (r, line) in def.rows.enumerated() where r < rows {
            for (c, ch) in line.enumerated() where c < cols {
                switch ch {
                case "#": setTile(.dirt, c, r)
                case "=": setTile(.stone, c, r)
                case "|": setTile(.rope, c, r)
                case "H": setTile(.ladder, c, r)
                case "*": golds.append(Gold(col: c, row: r))
                case "E": exitCol = c; exitRow = r
                case "P": spawnX = Double(c) + 0.5; spawnY = Double(r) + 1
                case "1": guards.append(Guard(e: Entity(x: Double(c) + 0.5, y: Double(r) + 1), kind: .walker))
                case "2": guards.append(Guard(e: Entity(x: Double(c) + 0.5, y: Double(r) + 1), kind: .climber))
                default: break
                }
            }
        }
        totalCount = golds.count
        respawnPlayer()
        timeRemaining = Double(def.timeLimit)
        state = .playing
    }

    private func respawnPlayer() {
        player = Entity(x: spawnX, y: spawnY)
        // settle onto ground if the spawn point is mid-air
        var attempts = 0
        while !hasSupport(e: player) && player.y < Double(rows) && attempts < rows {
            player.y += 1
            attempts += 1
        }
    }

    subscript(cell c: Int, row r: Int) -> Tile {
        get {
            guard c >= 0, c < cols, r >= 0, r < rows else { return .stone } // borders are solid
            return tiles[r * cols + c]
        }
        set {
            guard c >= 0, c < cols, r >= 0, r < rows else { return }
            tiles[r * cols + c] = newValue
        }
    }

    func tile(_ c: Int, _ r: Int) -> Tile { self[cell: c, row: r] }

    func setTile(_ t: Tile, _ c: Int, _ r: Int) { self[cell: c, row: r] = t }

    func isSolid(_ t: Tile) -> Bool { t == .dirt || t == .stone }
    func solid(_ c: Int, _ r: Int) -> Bool { isSolid(tile(c, r)) }
    func climbable(_ c: Int, _ r: Int) -> Bool {
        let t = tile(c, r)
        return t == .rope || t == .ladder
    }

    var exitActive: Bool { totalCount > 0 && collectedCount >= totalCount }

    // MARK: - Geometry helpers

    /// True if the body rect (center x, feet y) overlaps any solid tile.
    private func rectBlocked(x: Double, yFeet: Double) -> Bool {
        let topRow = Int((yFeet - Entity.h + 0.02).rounded(.down))
        let botRow = Int((yFeet - 0.02).rounded(.down))
        let leftCol = Int((x - Entity.w / 2 + 0.02).rounded(.down))
        let rightCol = Int((x + Entity.w / 2 - 0.02).rounded(.down))
        for r in topRow...botRow where r >= 0 && r < rows {
            for c in leftCol...rightCol where solid(c, r) {
                return true
            }
        }
        return false
    }

    /// True if there is floor (or climbable anchor doesn't count) directly under the feet center.
    private func hasSupport(e: Entity) -> Bool {
        let col = Int(e.x.rounded(.down))
        let row = Int((e.y + 0.02).rounded(.down))
        return solid(col, row)
    }

    /// Apply gravity; snaps to the floor on landing and reports the fall distance
    /// (measured from takeoff) when a real fall ends.
    @discardableResult
    private func applyGravity(_ e: inout Entity, dt: Double) -> Double? {
        guard !e.climbing else { return nil }
        let startY = e.y
        if e.onGround {
            e.fallStart = nil // resting on ground: reset fall tracking
        } else if e.fallStart == nil {
            e.fallStart = startY // first airborne frame: remember the takeoff height
        }
        e.vy = min(e.vy + 26 * dt, 14)
        let ny = e.y + e.vy * dt
        if e.vy >= 0 {
            let col = Int(e.x.rounded(.down))
            let r = Int(ny.rounded(.down))
            if solid(col, r) && startY <= Double(r) + 0.01 {
                let fellFrom = e.fallStart ?? startY
                e.y = Double(r)
                e.vy = 0
                e.onGround = true
                e.fallStart = nil
                return (Double(r) - fellFrom) >= 0.5 ? Double(r) - fellFrom : nil
            }
        }
        e.y = ny
        e.onGround = false
        return nil
    }

    /// Horizontal move; player may step up one tile, guards may not.
    private func moveHorizontal(_ e: inout Entity, dx: Double, canStepUp: Bool) -> Bool {
        let nx = e.x + dx
        if !rectBlocked(x: nx, yFeet: e.y) {
            e.x = nx
            return true
        }
        guard canStepUp else { return false }

        // Try stepping up exactly one tile onto the obstacle top. The raised body
        // must be clear, and support must exist under the center OR the leading
        // edge (walking toward a 1-tile platform, the leading edge hits first).
        let stepY = Double(Int(e.y.rounded(.down)) - 1)
        guard stepY >= 0, !rectBlocked(x: nx, yFeet: stepY) else { return false }
        let supRow = Int(stepY + 0.5)
        let leadCol = dx > 0 ? Int((nx + Entity.w / 2 - 0.02).rounded(.down))
                             : Int((nx - Entity.w / 2 + 0.02).rounded(.down))

        var fx = nx
        if !solid(Int(fx.rounded(.down)), supRow) {
            guard solid(leadCol, supRow) else { return false }
            // nudge the center onto the supported tile so gravity keeps us up,
            // then re-validate the final position
            fx = Double(leadCol) + (dx > 0 ? 0.45 : 0.55)
            guard !rectBlocked(x: fx, yFeet: stepY), solid(Int(fx.rounded(.down)), supRow) else {
                return false
            }
        }
        e.y = stepY
        e.x = fx
        e.vy = 0
        e.onGround = true
        return true
    }

    // MARK: - Update

    func update(dt: Double, input: InputState) {
        guard state == .playing else { return }

        timeRemaining -= dt
        if timeRemaining <= 0 {
            loseLife()
            return
        }

        digCooldown = max(0, digCooldown - dt)
        updatePlayer(dt: dt, input: input)
        for i in guards.indices {
            updateGuard(&guards[i], dt: dt)
        }
        updateGold(dt: dt)
        checkCollisions()
    }

    // MARK: - Player

    private func updatePlayer(dt: Double, input: InputState) {
        var e = player

        if input.digPressed && digCooldown == 0 && !e.trapped {
            tryDig(entity: &e)
            digCooldown = 0.25
        }

        let fc = Int(e.x.rounded(.down))

        if e.climbing {
            let sideDir = input.right ? 1.0 : (input.left ? -1.0 : 0.0)
            _ = updateClimb(&e, dt: dt, speed: 3.4,
                            wantUp: input.up, wantDown: input.down,
                            sideDir: sideDir, preferDir: sideDir)
        } else {
            var moveDir = 0.0
            if input.left { moveDir -= 1; e.facing = -1 }
            if input.right { moveDir += 1; e.facing = 1 }
            if moveDir != 0 && !e.trapped {
                _ = moveHorizontal(&e, dx: moveDir * 5.2 * dt, canStepUp: true)
            }

            // grab climbable with up/down
            let fr = Int((e.y - 0.01).rounded(.down))
            if (input.up || input.down) && !e.trapped
                && (climbable(fc, fr) || climbable(fc, fr - 1)) {
                e.climbing = true
                e.vy = 0
            }

            applyGravity(&e, dt: dt)
        }

        // recompute trapped state every frame so digging an escape works
        e.trapped = !e.climbing && isPitBound(e: e)

        player = e
    }

    // MARK: - Climbing (shared by player & guards)

    /// Moves an entity along a rope/ladder. Returns true if still climbing.
    /// Handles three exits:
    ///  - side input: detach and try to step onto nearby ground
    ///  - descending onto solid floor: detach and stand
    ///  - running out of climbable cells (top/bottom): detach, snap onto a ledge
    ///    if one is within reach (direction-aware so shafts can be exited both ways),
    ///    otherwise free-fall.
    @discardableResult
    private func updateClimb(_ e: inout Entity, dt: Double, speed: Double,
                             wantUp: Bool, wantDown: Bool,
                             sideDir: Double, preferDir: Double) -> Bool {
        let fc = Int(e.x.rounded(.down))
        e.vy = 0
        if wantUp { e.y -= speed * dt }
        if wantDown { e.y += speed * dt }
        e.y = max(0.5, min(e.y, Double(rows) - 0.01))

        if sideDir != 0 {
            e.facing = sideDir
            // Step off only onto a ledge that is clearly ABOVE the feet (a real
            // step-off, like hopping off a ladder onto a shelf). Ground at or
            // below foot level is not a step-off — keeping the climb prevents
            // grab/detach oscillation loops (e.g. at the bottom of a shaft).
            if let spot = findSnapOff(feetY: e.y, col: fc, preferDir: preferDir,
                                      lateralOnly: true) {
                e.climbing = false
                e.x = spot.x
                e.y = spot.y
                e.vy = 0
                e.onGround = true
                return false
            }
            return true
        }

        // descending onto solid floor -> stand on it
        if wantDown {
            let sr = Int((e.y + 0.02).rounded(.down))
            if solid(fc, sr) && e.y >= Double(sr) - 0.55 {
                e.climbing = false
                e.y = Double(sr)
                e.vy = 0
                e.onGround = true
                return false
            }
        }

        // ran out of climbable cells around the feet -> detach
        let cr = Int((e.y - 0.01).rounded(.down))
        if !climbable(fc, cr) && !climbable(fc, cr - 1) {
            e.climbing = false
            trySnapOff(&e, preferDir: preferDir)
            return false
        }
        return true
    }

    /// Finds the nearest standable spot within reach of the feet, preferring
    /// `preferDir`. Returns nil if there is none.
    /// - lateralOnly: only consider spots clearly above the feet (a real
    ///   step-off ledge), never ground at/below foot level.
    private func findSnapOff(feetY: Double, col: Int, preferDir: Double,
                             lateralOnly: Bool) -> (x: Double, y: Double)? {
        var bestScore = Double.greatestFiniteMagnitude
        var bestX = 0.0, bestY = 0.0
        var found = false
        for dc in -2...2 {
            let c2 = col + dc
            if lateralOnly && dc == 0 { continue }
            for r in (Int(feetY) - 1)...(Int(feetY) + 2) where r >= 0 && r < rows {
                guard solid(c2, r) else { continue }
                let fy = Double(r)
                if lateralOnly {
                    guard fy - feetY <= -0.15 else { continue } // must be a step UP
                } else {
                    guard fy - feetY >= -0.6, fy - feetY <= 1.6 else { continue }
                }
                guard !rectBlocked(x: Double(c2) + 0.5, yFeet: fy) else { continue }
                var score = abs(fy - feetY) * 2.0 + abs(Double(dc)) * 0.3
                if preferDir != 0 && Double(dc) * preferDir < 0 { score += 3.0 }
                if score < bestScore {
                    bestScore = score
                    bestX = Double(c2) + 0.5
                    bestY = fy
                    found = true
                }
            }
        }
        return found ? (bestX, bestY) : nil
    }

    /// After leaving a climb, place the entity on the nearest standable ground.
    private func trySnapOff(_ e: inout Entity, preferDir: Double) {
        if let spot = findSnapOff(feetY: e.y, col: Int(e.x.rounded(.down)),
                                  preferDir: preferDir, lateralOnly: false) {
            e.x = spot.x
            e.y = spot.y
            e.vy = 0
            e.onGround = true
        }
    }

    /// Player is stuck when both sides are walled for the full body height,
    /// there's nothing to climb, and a one-tile step-up can't get out either way.
    private func isPitBound(e: Entity) -> Bool {
        let topRow = Int((e.y - Entity.h + 0.05).rounded(.down))
        let botRow = Int((e.y - 0.05).rounded(.down))
        guard topRow <= botRow else { return false }
        let col = Int(e.x.rounded(.down))

        // Only the foot-level body row counts as a "wall" — head-height solids
        // (ledges/overhangs above open ground) must not flag a trapped player.
        func wall(_ dc: Int) -> Bool {
            return solid(col + dc, botRow)
        }
        guard wall(-1), wall(1) else { return false }
        if climbable(col, botRow) || climbable(col, topRow) { return false }

        // can we step out either side? probe far enough that the body center
        // actually crosses into the neighboring column (same test moveHorizontal uses)
        for dc in [-0.6, 0.6] {
            let nx = e.x + dc
            let stepY = Double(Int(e.y.rounded(.down)) - 1)
            if !rectBlocked(x: nx, yFeet: stepY), solid(Int(nx.rounded(.down)), Int(stepY + 0.5)) {
                return false
            }
        }
        return true
    }

    // MARK: - Digging

    private func tryDig(entity e: inout Entity) {
        let fc = Int(e.x.rounded(.down))

        // 1) tunnel forward: dirt directly in front at body level takes priority,
        //    otherwise a dirt floor would always win and walls could never be tunneled
        let sideCol = e.facing > 0 ? fc + 1 : fc - 1
        let bodyRow = Int((e.y - 0.5).rounded(.down))
        if tile(sideCol, bodyRow) == .dirt {
            setTile(.empty, sideCol, bodyRow)
            dug.insert(bodyRow * cols + sideCol)
            onDig?()
            return
        }

        // 2) otherwise dig down (the classic guard-trap move on open ground)
        let belowRow = Int((e.y + 0.01).rounded(.down))
        if tile(fc, belowRow) == .dirt {
            setTile(.empty, fc, belowRow)
            dug.insert(belowRow * cols + fc)
            onDig?()
        }
    }

    // MARK: - Guards

    private func updateGuard(_ g: inout Guard, dt: Double) {
        var e = g.e
        if e.trapped {
            applyGravity(&e, dt: dt)
            g.e = e
            return
        }

        let speed = 2.6
        let col = Int(e.x.rounded(.down))
        let feetRow = Int((e.y - 0.01).rounded(.down))

        // Climbers chase the player up and down ropes/ladders.
        if g.kind == .climber && !e.climbing {
            let dy = player.y - e.y
            let dx = abs(player.x - e.x)
            if abs(dy) > 1.2 && dx < 7 {
                if climbable(col, feetRow) || climbable(col, feetRow - 1) {
                    e.climbing = true
                } else {
                    // step toward a nearby rope column
                    if climbable(col + 1, feetRow) || climbable(col + 1, feetRow - 1) { g.dir = 1 }
                    else if climbable(col - 1, feetRow) || climbable(col - 1, feetRow - 1) { g.dir = -1 }
                }
            }
        }

        if e.climbing {
            if abs(player.y - e.y) <= 0.4 {
                // level with the player: hop off toward them and keep chasing
                e.climbing = false
                trySnapOff(&e, preferDir: g.dir)
            } else {
                _ = updateClimb(&e, dt: dt, speed: 2.4,
                                wantUp: player.y < e.y - 0.4,
                                wantDown: player.y > e.y + 0.4,
                                sideDir: 0, preferDir: g.dir)
            }
        } else {
            let nextX = e.x + g.dir * speed * dt

            // wall check (guards cannot step up)
            var blocked = rectBlocked(x: nextX, yFeet: e.y)

            // ledge / hole logic:
            //  - floor missing ahead and it's a dug hole -> walk in and fall (trapped later)
            //  - floor missing ahead otherwise -> real ledge, turn around
            if !blocked {
                let aheadCol = g.dir > 0 ? Int((nextX + Entity.w / 2 + 0.05).rounded(.down))
                                         : Int((nextX - Entity.w / 2 - 0.05).rounded(.down))
                let supportRow = Int(e.y.rounded(.down))
                if !solid(aheadCol, supportRow) && !climbable(aheadCol, feetRow) {
                    let isHole = dug.contains(supportRow * cols + aheadCol)
                        || (dug.contains((supportRow - 1) * cols + aheadCol) && solid(aheadCol, supportRow + 1))
                    if !isHole {
                        blocked = true
                    }
                }
            }

            if blocked {
                g.dir *= -1
                e.facing = g.dir
            } else {
                e.x = nextX
                e.facing = g.dir
            }

            if applyGravity(&e, dt: dt) != nil {
                // fell a real distance: trapped only when we landed inside a dug
                // hole (a climber dropping off a rope onto open floor is fine)
                let bodyRow = Int((e.y - 0.5).rounded(.down))
                let gc2 = Int(e.x.rounded(.down))
                if dug.contains(bodyRow * cols + gc2) || dug.contains((bodyRow - 1) * cols + gc2) {
                    e.trapped = true
                }
            }
        }

        g.e = e
    }

    // MARK: - Gold

    private func updateGold(dt: Double) {
        for i in golds.indices where !golds[i].collected {
            var gld = golds[i]
            let supported = solid(gld.col, gld.row + 1) || climbable(gld.col, gld.row + 1)
            if !supported && gld.vy == 0 && gld.yOff == 0 {
                gld.vy = 0.1 // start falling
            }
            if gld.vy > 0 || gld.yOff > 0 {
                gld.vy = min(gld.vy + 26 * dt, 14)
                let nyOff = gld.yOff + gld.vy * dt
                // find the first solid row below the current bottom
                var landRow = -1
                for r in (gld.row + 1)...min(gld.row + 1 + Int(nyOff) + 2, rows - 1) {
                    if solid(gld.col, r) || climbable(gld.col, r) {
                        landRow = r
                        break
                    }
                }
                if landRow >= 0 && Double(landRow) <= Double(gld.row + 1) + nyOff {
                    // rest on top of landRow -> occupies cell landRow - 1
                    gld.row = landRow - 1
                    gld.yOff = 0
                    gld.vy = 0
                } else {
                    gld.yOff = nyOff
                }
            }
            golds[i] = gld
        }
    }

    // MARK: - Collisions

    private func checkCollisions() {
        let p = player
        let pL = p.left, pR = p.right, pT = p.top, pB = p.y

        // player collects gold
        for i in golds.indices where !golds[i].collected {
            if overlapsGold(pL: pL, pR: pR, pT: pT, pB: pB, gold: golds[i]) {
                golds[i].collected = true
                collectedCount += 1
                score += 25
                onGoldCollected?()
            }
        }

        for gi in guards.indices {
            let g = guards[gi].e
            // free guard contact kills the player — but only a *grounded* one:
            // a guard falling into a hole can't hurt you mid-air, and it ends up
            // trapped on landing anyway (classic behavior)
            if !g.trapped && g.onGround && pL < g.right && pR > g.left && pT < g.y && pB > g.top + 0.15 {
                loseLife()
                return
            }
            // any guard standing over gold collects it (trapped ones collect for you)
            for k in golds.indices where !golds[k].collected {
                if overlapsGold(pL: g.left, pR: g.right, pT: g.top, pB: g.y, gold: golds[k]) {
                    golds[k].collected = true
                    collectedCount += 1
                    score += 25
                    onGoldCollected?()
                }
            }
        }

        // exit
        if exitActive {
            let exL = Double(exitCol), exR = Double(exitCol) + 1
            let exT = Double(exitRow), exB = Double(exitRow) + 1
            if pR > exL + 0.25 && pL < exR - 0.25 && pB > exT + 0.3 && pT < exB {
                score += Int(timeRemaining * 10)
                state = .levelComplete
                onLevelComplete?()
            }
        }
    }

    private func overlapsGold(pL: Double, pR: Double, pT: Double, pB: Double, gold: Gold) -> Bool {
        let gL = Double(gold.col) + 0.15
        let gR = Double(gold.col) + 0.85
        let bottom = Double(gold.row + 1) + gold.yOff
        let gT = bottom - 0.75
        return pR > gL && pL < gR && pB > gT && pT < bottom
    }

    private func loseLife() {
        lives -= 1
        onLifeLost?()
        if lives <= 0 {
            state = .gameOver
        } else {
            loadLevel(levelIndex) // classic: the level resets
        }
    }

    func advanceLevel() {
        if levelIndex + 1 >= levels.count {
            state = .victory
        } else {
            loadLevel(levelIndex + 1)
        }
    }

    func restartGame() {
        lives = 3
        score = 0
        loadLevel(0)
    }
}

private extension Entity {
    var colIdx: Int { Int(x.rounded(.down)) }
}