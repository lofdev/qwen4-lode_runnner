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
    /// Set when a guard is carrying this gold: it leaves the world (hidden,
    /// uncollectable) until the carrier is trapped or crushed, at which point
    /// it is released in the cell directly above them.
    var carriedBy: UUID? = nil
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
    let id = UUID()          // stable identity for carried-gold tracking
    var carriesGold = false  // true while a gold piece rides with this guard
}

// MARK: - Input
//
// Controls: J/L run (ropes at body height support you — walk across gaps),
// I climbs up ladders, K descends ladders / drops through a rope over open space,
// U digs down-left, O digs diagonally down-right. The dig flags are edge-triggered
// (one per press).

struct InputState {
    var left = false
    var right = false
    var up = false
    var down = false
    var digLeftPressed = false  // U
    var digRightPressed = false // O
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
    /// Seconds a dug cell takes to heal back into solid dirt.
    static let healDelay = 5.0

    private(set) var cols = levelWidth
    private(set) var rows = levelHeight
    private(set) var tiles: [Tile] = []
    private(set) var dug: Set<Int> = []       // cells where dirt was removed (holes)
    private var healTimers: [Int: Double] = [:] // cell index -> seconds until healed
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
        healTimers.removeAll()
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
    /// Vertical climbing surface (ladders only — ropes are horizontal bars now).
    func climbable(_ c: Int, _ r: Int) -> Bool {
        return tile(c, r) == .ladder
    }
    /// True if the cell is "completely empty" for dig-clearance purposes:
    /// open air or a dug hole counts; gold, ladders and ropes do not.
    func cellDigClear(_ c: Int, _ r: Int) -> Bool {
        guard tile(c, r) == .empty else { return false }
        for gld in golds where !gld.collected && gld.carriedBy == nil {
            if gld.col == c, gld.row == r { return false }
        }
        return true
    }
    /// Rope/bar cell. Rule 1: "you are on a rope" — a body occupying this cell
    /// is supported; a fall path crossing it is arrested there.
    func barAt(_ c: Int, _ r: Int) -> Bool {
        return tile(c, r) == .rope
    }

    /// Rule 1, positional: "you are on a rope" — the entity's body currently
    /// occupies a rope cell. Returns that row, or nil. Support is a property of
    /// the position, evaluated every frame; it does not matter how the body got
    /// there (walking, climbing, or falling).
    func ropeRowUnderBody(_ e: Entity) -> Int? {
        let c = Int(e.x.rounded(.down))
        let r = Int((e.y - 0.02).rounded(.down))
        return barAt(c, r) ? r : nil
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

    /// True if the entity's position satisfies Rule 1: it is on a rope (body
    /// occupies a rope cell), or there is floor directly under the feet center —
    /// a solid tile, a ladder, or another entity filling that cell (see "Atomic
    /// cell occupancy" above).
    private func hasSupport(e: Entity) -> Bool {
        if ropeRowUnderBody(e) != nil { return true }
        let col = Int(e.x.rounded(.down))
        let row = Self.rowBelowFeet(e.y)
        // Rule 1: supported by a wall, a ladder, or a guard directly below
        return solid(col, row) || climbable(col, row) || cellFilled(col, row)
    }

    // MARK: - Atomic cell occupancy
    //
    // Every grounded, non-climbing entity *fills* exactly one grid cell — the
    // cell its body occupies (the cell directly above the surface it rests on).
    // A filled cell acts as ground for every other entity: support checks,
    // gravity landings and climb-downs treat it like a solid tile. This is what
    // lets a runner walk across the top of an enemy standing in a hole, and
    // lets entities stack inside a shaft (each landing snaps to an exact cell
    // boundary) instead of sharing one cell.
    //
    // Horizontal movement stays tile-only on purpose: blocking entity-vs-entity
    // horizontally would turn guards into harmless walls and break the
    // lethal-contact rule, so entities remain pass-through sideways (classic).

    /// The grid cell an entity's body fills while it rests. Returns nil when
    /// airborne or climbing — in-transit entities fill nothing.
    func filledCell(_ e: Entity) -> (c: Int, r: Int)? {
        guard e.onGround && !e.climbing else { return nil }
        let c = Int(e.x.rounded(.down))
        let r = Int((e.y - 0.02).rounded(.down))
        guard c >= 0, c < cols, r >= 0, r < rows else { return nil }
        return (c, r)
    }

    /// True if a resting entity's body fills this cell.
    func cellFilled(_ c: Int, _ r: Int) -> Bool {
        if let f = filledCell(player), f.c == c, f.r == r { return true }
        for g in guards {
            if let f = filledCell(g.e), f.c == c, f.r == r { return true }
        }
        return false
    }

    /// The grid row directly below a foot position (single source of truth for
    /// "which cell am I standing on" queries).
    static func rowBelowFeet(_ y: Double) -> Int {
        Int((y + 0.02).rounded(.down))
    }

    /// True if the entity's body currently sits inside a *dug* hole (a cell in
    /// `dug`). Dug holes are true traps: an entity inside one cannot step or
    /// climb back out over the rim — only a ladder in the same column can
    /// get you out, and digging never creates those. Natural terrain notches
    /// and shafts (never in `dug`) keep their normal step-up/climb escapes.
    func isInHole(_ e: Entity) -> Bool {
        let c = Int(e.x.rounded(.down))
        let r = Int((e.y - 0.02).rounded(.down))
        guard c >= 0, c < cols, r >= 0, r < rows else { return false }
        return dug.contains(r * cols + c)
    }

    /// Apply gravity; snaps to the floor on landing and reports the fall distance
    /// (measured from takeoff) when a real fall ends.
    @discardableResult
    private func applyGravity(_ e: inout Entity, dt: Double) -> Double? {
        guard !e.climbing else { return nil }
        // Rule 1, positional: "you are on a rope" — if the body occupies a rope
        // cell you are supported and no falling occurs. This holds for grounded
        // bodies (walking across a shaft mouth with J/L alone) AND for falls:
        // a fall path that crosses a rope is arrested there, player or guard.
        if let rr = ropeRowUnderBody(e) {
            let fellFrom = e.fallStart ?? e.y
            e.y = Double(rr + 1) // rest with the body in the rope cell (feet at its bottom edge)
            e.vy = 0
            e.onGround = true
            e.fallStart = nil
            return (Double(rr + 1) - fellFrom) >= 0.5 ? Double(rr + 1) - fellFrom : nil
        }
        let startY = e.y
        if e.onGround {
            e.fallStart = nil // resting on ground: reset fall tracking
        } else if e.fallStart == nil {
            e.fallStart = startY // first airborne frame: remember the takeoff height
            // Just left the ground. If we're dropping into a hole/shaft whose
            // walls would clip our body (we straddle an adjacent solid column
            // at the row we're entering), nudge toward the fall column's center
            // so we fall in cleanly instead of getting wedged in the corner.
            let col = Int(e.x.rounded(.down))
            let enterRow = Int((e.y + 0.02).rounded(.down))
            let bodyL = e.x - Entity.w / 2
            let bodyR = e.x + Entity.w / 2
            if solid(col - 1, enterRow), bodyL < Double(col) {
                e.x = Double(col) + 0.5
            } else if solid(col + 1, enterRow), bodyR > Double(col) + 1 {
                e.x = Double(col) + 0.5
            }
        }
        e.vy = min(e.vy + 26 * dt, 14)
        let ny = e.y + e.vy * dt
        if e.vy >= 0 {
            let col = Int(e.x.rounded(.down))
            let r = Int(ny.rounded(.down))
            // Rule 1/2: fall until something supports you — a wall, a ladder,
            // or an entity-filled cell (stacking); landings snap to the exact
            // cell boundary
            if (solid(col, r) || climbable(col, r) || cellFilled(col, r)) && startY <= Double(r) + 0.01 {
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

    /// Horizontal move (Rule 3): allowed only when the space you're moving into
    /// is not a wall. There is no step-up and no diagonal movement — verticality
    /// comes from ladders, bars and falling.
    private func moveHorizontal(_ e: inout Entity, dx: Double) -> Bool {
        let nx = e.x + dx
        if !rectBlocked(x: nx, yFeet: e.y) {
            e.x = nx
            return true
        }
        return false
    }

    // MARK: - Update

    func update(dt: Double, input: InputState) {
        guard state == .playing else { return }

        timeRemaining -= dt
        if timeRemaining <= 0 {
            loseLife()
            return
        }

        updatePlayer(dt: dt, input: input)
        // Copy out / copy back instead of `&guards[i]`: occupancy queries
        // (cellFilled) read the live guards array during physics, which would
        // conflict with an inout borrow of an element. Sequential order is
        // preserved, so a guard landing on another's head sees that guard's
        // post-update position.
        for i in guards.indices {
            var g = guards[i]
            updateGuard(&g, dt: dt)
            guards[i] = g
        }
        updateGold(dt: dt)
        checkCollisions()
        guard state == .playing else { return } // a life may have been lost above
        updateHealing(dt: dt)
    }

    // MARK: - Player

    private func updatePlayer(dt: Double, input: InputState) {
        var e = player

        // diagonal digs: U clears the cell down-left of the feet, O down-right
        if !e.trapped {
            if input.digLeftPressed { tryDiagDig(&e, dir: -1) }
            if input.digRightPressed { tryDiagDig(&e, dir: 1) }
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
            // no mid-air steering: horizontal movement is a grounded maneuver,
            // so falls are always perfectly straight down (classic rule)
            if moveDir != 0 && !e.trapped && e.onGround {
                _ = moveHorizontal(&e, dx: moveDir * 5.2 * dt)
            }

            // climb ladders with up & down; drop off a rope over open space
            let fr = Int((e.y - 0.01).rounded(.down))
            if !e.trapped {
                if input.up && (climbable(fc, fr) || climbable(fc, fr - 1)) {
                    // climbing UP needs a ladder cell at body or head level —
                    // standing on a ladder top with nothing above must NOT
                    // re-grab an empty climb (that would freeze the player)
                    e.climbing = true
                    e.vy = 0
                } else if input.down
                    && (climbable(fc, fr) || climbable(fc, fr - 1)
                        // standing ON a ladder top: K grabs the ladder below you
                        || climbable(fc, Int(e.y.rounded(.down)))) {
                    e.climbing = true
                    e.vy = 0
                } else if input.down && ropeRowUnderBody(e) != nil
                    && !climbable(fc, Self.rowBelowFeet(e.y))
                    && !solid(fc, Self.rowBelowFeet(e.y)) {
                    // Rule 3 "down" over open space: drop off the rope. The body
                    // moves below the rope row — no longer a supported position —
                    // so Rule 2 takes over and you fall straight down. This is the
                    // only way through a rope-covered gap; over a ladder column the
                    // branch above climbs instead.
                    e.y += 1
                    e.onGround = false
                    e.vy = 0
                }
            }

            applyGravity(&e, dt: dt)
        }

        // recompute trapped state every frame (only while grounded — a falling
        // body would otherwise flicker "trapped" mid-air and freeze controls)
        e.trapped = !e.climbing && e.onGround && isPitBound(e: e)

        player = e
    }

    // MARK: - Climbing (shared by player & guards)

    /// Moves an entity up/down a ladder. Returns true if still climbing.
    /// Handles three exits:
    ///  - side input: step off into the adjacent column whenever it is not a wall
    ///    (Rule 3 — the same rule as anywhere else); if that space has no support,
    ///    Rule 2 makes you fall straight down from there
    ///  - descending onto solid floor: detach and stand
    ///  - running out of climbable cells (top/bottom): stand on whatever supports
    ///    you directly below (the ladder top — it behaves exactly like a brick edge);
    ///    if nothing supports you, snap onto a nearby ledge when one is within reach
    ///    (direction-aware so shafts can be exited both ways), otherwise free-fall.
    @discardableResult
    private func updateClimb(_ e: inout Entity, dt: Double, speed: Double,
                             wantUp: Bool, wantDown: Bool,
                             sideDir: Double, preferDir: Double) -> Bool {
        let fc = Int(e.x.rounded(.down))
        e.vy = 0
        if wantUp { e.y -= speed * dt }
        if wantDown { e.y += speed * dt }
        e.y = max(0.5, min(e.y, Double(rows) - 0.01))

        // ran out of climbable cells around the feet -> detach. This check MUST
        // run before the side-input branch: skipping it while a direction key is
        // held let climbers fly past the top of a ladder up to the screen clamp.
        // The third probe covers standing on a ladder top (the ladder cell sits
        // directly below the feet there).
        let cr = Int((e.y - 0.01).rounded(.down))
        if !climbable(fc, cr) && !climbable(fc, cr - 1)
            && !climbable(fc, Int(e.y.rounded(.down))) {
            e.climbing = false
            // Ran out of climbable cells. If something supports you directly
            // below your feet — normally the topmost ladder cell itself — just
            // stand on it: a ladder top behaves exactly like the edge of a brick,
            // walk across and off at will, never teleport sideways off it.
            // The +0.1 tolerance covers one frame of climb movement (~0.06): the
            // detach fires the instant the feet cross above the ladder's top edge,
            // so the feet can be a hair short of the boundary when we get here.
            let br = Int((e.y + 0.1).rounded(.down))
            if (climbable(fc, br) || solid(fc, br))
                && !rectBlocked(x: e.x, yFeet: Double(br)) {
                e.y = Double(br)
                e.vy = 0
                e.onGround = true
                return false
            }
            trySnapOff(&e, preferDir: preferDir)
            return false
        }

        if sideDir != 0 {
            e.facing = sideDir
            // Rule 3: left/right is allowed whenever the space is not a wall —
            // the same rule as anywhere else. Step off into any open space; if
            // that space has no support, Rule 2 takes over on the next frame and
            // you fall straight down from there (no mid-air steering). A wall in
            // the way simply blocks the move — the climb continues.
            let dc = fc + (sideDir > 0 ? 1 : -1)
            if !rectBlocked(x: Double(dc) + 0.5, yFeet: e.y) {
                e.climbing = false
                e.x = Double(dc) + 0.5 // atomic: one body per cell
                e.vy = 0
                e.onGround = false
                return false
            }
            return true
        }

        // descending onto solid floor (or an entity filling that cell) -> stand
        if wantDown {
            let sr = Self.rowBelowFeet(e.y)
            if (solid(fc, sr) || cellFilled(fc, sr)) && e.y >= Double(sr) - 0.55 {
                e.climbing = false
                e.y = Double(sr)
                e.vy = 0
                e.onGround = true
                return false
            }
        }

        return true
    }

    /// Finds the nearest standable spot within reach of the feet, preferring
    /// `preferDir`. Returns nil if there is none.
    private func findSnapOff(feetY: Double, col: Int, preferDir: Double) -> (x: Double, y: Double)? {
        var bestScore = Double.greatestFiniteMagnitude
        var bestX = 0.0, bestY = 0.0
        var found = false
        for dc in -2...2 {
            let c2 = col + dc
            for r in (Int(feetY) - 1)...(Int(feetY) + 2) where r >= 0 && r < rows {
                guard solid(c2, r) else { continue }
                let fy = Double(r)
                guard fy - feetY >= -0.6, fy - feetY <= 1.6 else { continue }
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
                                  preferDir: preferDir) {
            e.x = spot.x
            e.y = spot.y
            e.vy = 0
            e.onGround = true
        }
    }

    /// Player is stuck when both sides are walled at body level and there's
    /// nothing to climb in this column. There is no step-up (Rule 3: left/right
    /// only into non-wall space, no diagonal movement), so a walled-in body can
    /// only get out via a rope/ladder — which digging never creates.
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
        return true
    }

    // MARK: - Digging

    /// Diagonal-down dig (Rule 3): the space diagonally below must be brick,
    /// AND the space directly beside you (same row as your body, one column
    /// over) must be completely empty — a dug hole counts, but gold, ladders
    /// and ropes block the shot. Stone is indestructible. The cleared cell
    /// heals back into dirt after `healDelay` seconds.
    private func tryDiagDig(_ e: inout Entity, dir: Double) {
        let fc = Int(e.x.rounded(.down))
        // grid-cell semantics: the cell your body occupies and the one
        // diagonally below it — identical whether grounded, on a ladder, or
        // resting on a rope (digging is allowed from all three)
        let cellRow = Int((e.y - 0.5).rounded(.down))
        let targetCol = fc + (dir > 0 ? 1 : -1)
        let targetRow = cellRow + 1
        guard tile(targetCol, targetRow) == .dirt else { return }
        guard cellDigClear(targetCol, cellRow) else { return } // clearance check
        setTile(.empty, targetCol, targetRow)
        let key = targetRow * cols + targetCol
        dug.insert(key)
        healTimers[key] = Self.healDelay
        onDig?()
    }

    // MARK: - Healing ground

    private func updateHealing(dt: Double) {
        var expired: [Int] = []
        for (key, t) in healTimers {
            let nt = t - dt
            if nt <= 0 { expired.append(key) } else { healTimers[key] = nt }
        }
        for key in expired {
            guard state == .playing else { return }
            resolveHeal(key)
        }
    }

    /// A dug cell's timer fired. Dirt fills back in unless something is inside:
    ///  - the player  -> lose a life and restart the level (spec)
    ///  - a guard     -> crushed (removed from play)
    ///  - gold        -> healing is deferred (gold must never be destroyed,
    ///                   or the level could become unwinnable)
    private func resolveHeal(_ key: Int) {
        guard dug.contains(key) else { healTimers[key] = nil; return }
        let r = key / cols
        let c = key % cols
        guard tile(c, r) == .empty else {
            // safety: cell is not an open hole anymore
            dug.remove(key)
            healTimers[key] = nil
            return
        }

        // player inside -> fatal
        if overlapsCell(player.left, player.right, player.top, player.y, c: c, r: r) {
            loseLife()
            return
        }

        // guards inside -> crushed (remember any gold they carried so it can be
        // released onto the freshly healed dirt instead of into the open hole)
        var crushedCarriers: [UUID] = []
        var i = guards.count - 1
        while i >= 0 {
            let g = guards[i].e
            if overlapsCell(g.left, g.right, g.top, g.y, c: c, r: r) {
                if guards[i].carriesGold { crushedCarriers.append(guards[i].id) }
                guards.remove(at: i)
            }
            i -= 1
        }

        // gold inside -> defer (retry shortly); carried gold is not in the world
        for gld in golds where !gld.collected && gld.carriedBy == nil {
            let bottom = Double(gld.row + 1) + gld.yOff
            if overlapsCell(Double(gld.col) + 0.15, Double(gld.col) + 0.85,
                            bottom - 0.75, bottom, c: c, r: r) {
                healTimers[key] = 0.5
                return
            }
        }

        // clear -> the ground heals
        setTile(.dirt, c, r)
        dug.remove(key)
        healTimers[key] = nil

        // release crushed carriers' gold in the cell directly above the healed one
        for id in crushedCarriers {
            releaseCarriedGold(carrierID: id, aboveCol: c, aboveRow: r - 1)
        }
    }

    /// Axis-aligned overlap test between an entity rect (left/right/top/bottom,
    /// bottom = feet) and a grid cell.
    private func overlapsCell(_ l: Double, _ rgt: Double, _ t: Double, _ btm: Double,
                              c: Int, r: Int) -> Bool {
        return rgt > Double(c) && l < Double(c) + 1
            && btm > Double(r) && t < Double(r) + 1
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

        // Climbers chase the player up and down ladders.
        if g.kind == .climber && !e.climbing {
            let dy = player.y - e.y
            let dx = abs(player.x - e.x)
            if abs(dy) > 1.2 && dx < 7 {
                if climbable(col, feetRow) || climbable(col, feetRow - 1) {
                    e.climbing = true
                } else {
                    // step toward a nearby ladder column
                    if climbable(col + 1, feetRow) || climbable(col + 1, feetRow - 1) { g.dir = 1 }
                    else if climbable(col - 1, feetRow) || climbable(col - 1, feetRow - 1) { g.dir = -1 }
                }
            }
        }

        if e.climbing {
            if abs(player.y - e.y) <= 0.4 {
                // level with the player: step off toward them — same rule as
                // anywhere (Rule 3): into any open, non-wall space; if that space
                // is unsupported the guard falls straight down from it. Both sides
                // walled -> stay on the ladder and keep chasing.
                let fcG = Int(e.x.rounded(.down))
                var steppedX: Double? = nil
                for dir in [g.dir, -g.dir] {
                    let dc = fcG + (dir > 0 ? 1 : -1)
                    if !rectBlocked(x: Double(dc) + 0.5, yFeet: e.y) {
                        steppedX = Double(dc) + 0.5
                        break
                    }
                }
                if let nx = steppedX {
                    e.climbing = false
                    e.x = nx
                    e.vy = 0
                    e.onGround = false
                }
            } else {
                _ = updateClimb(&e, dt: dt, speed: 2.4,
                                wantUp: player.y < e.y - 0.4,
                                wantDown: player.y > e.y + 0.4,
                                sideDir: 0, preferDir: g.dir)
            }
        } else {
            // Patrol horizontally only while grounded — an airborne guard falls
            // perfectly straight down (no momentum drift), same rule as the player.
            if e.onGround {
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
                    // an entity filling the cell ahead counts as floor (walk over it)
                    if !solid(aheadCol, supportRow) && !climbable(aheadCol, feetRow)
                        && !cellFilled(aheadCol, supportRow) {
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
            }

            if applyGravity(&e, dt: dt) != nil {
                // fell a real distance: trapped only when we landed inside a dug
                // hole (a climber dropping off a ladder onto open floor is fine)
                let bodyRow = Int((e.y - 0.5).rounded(.down))
                let gc2 = Int(e.x.rounded(.down))
                if dug.contains(bodyRow * cols + gc2) || dug.contains((bodyRow - 1) * cols + gc2) {
                    e.trapped = true
                    if g.carriesGold {
                        // classic rule: a guard carrying gold drops it the moment
                        // it drops into a hole — the piece lands in the cell
                        // directly above their head, ready to be walked over
                        releaseCarriedGold(carrierID: g.id, aboveCol: gc2, aboveRow: bodyRow - 1)
                        g.carriesGold = false
                    }
                }
            }
        }

        g.e = e
    }

    // MARK: - Gold

    private func updateGold(dt: Double) {
        for i in golds.indices where !golds[i].collected && golds[i].carriedBy == nil {
            var gld = golds[i]
            // gold rests on solid/climbable tiles AND on an entity filling the
            // cell below (e.g. released above a trapped guard's head)
            let supported = solid(gld.col, gld.row + 1) || climbable(gld.col, gld.row + 1)
                || cellFilled(gld.col, gld.row + 1)
            if !supported && gld.vy == 0 && gld.yOff == 0 {
                gld.vy = 0.1 // start falling
            }
            if gld.vy > 0 || gld.yOff > 0 {
                gld.vy = min(gld.vy + 26 * dt, 14)
                let nyOff = gld.yOff + gld.vy * dt
                // find the first solid row below the current bottom
                var landRow = -1
                for r in (gld.row + 1)...min(gld.row + 1 + Int(nyOff) + 2, rows - 1) {
                    if solid(gld.col, r) || climbable(gld.col, r) || cellFilled(gld.col, r) {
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

        // player collects gold (gold a guard is carrying is not in the world)
        for i in golds.indices where !golds[i].collected && golds[i].carriedBy == nil {
            if overlapsGold(pL: pL, pR: pR, pT: pT, pB: pB, gold: golds[i]) {
                golds[i].collected = true
                collectedCount += 1
                score += 25
                onGoldCollected?()
            }
        }

        for gi in guards.indices {
            let g = guards[gi]
            // free guard contact kills the player — but only a *grounded* one:
            // a guard falling into a hole can't hurt you mid-air, and it ends up
            // trapped on landing anyway (classic behavior)
            if !g.e.trapped && g.e.onGround && pL < g.e.right && pR > g.e.left
                && pT < g.e.y && pB > g.e.top + 0.15 {
                loseLife()
                return
            }
            // a free guard that touches gold picks it up and carries it (the
            // piece leaves the world until the guard is trapped or crushed,
            // then it drops in the cell directly above them)
            if !g.e.trapped && !g.carriesGold {
                for k in golds.indices where !golds[k].collected && golds[k].carriedBy == nil {
                    if overlapsGold(pL: g.e.left, pR: g.e.right, pT: g.e.top, pB: g.e.y,
                                    gold: golds[k]) {
                        golds[k].carriedBy = g.id
                        guards[gi].carriesGold = true
                        break // one piece at a time
                    }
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

    /// Drop the gold a guard was carrying back into the world in the cell
    /// directly above (`aboveCol`, `aboveRow`) — the guard's own body cell —
    /// at rest.
    private func releaseCarriedGold(carrierID: UUID, aboveCol c: Int, aboveRow r: Int) {
        guard let k = golds.firstIndex(where: { $0.carriedBy == carrierID }) else { return }
        golds[k].carriedBy = nil
        golds[k].col = max(0, min(c, cols - 1))
        golds[k].row = max(0, min(r, rows - 1))
        golds[k].yOff = 0
        golds[k].vy = 0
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

    // MARK: - Test support (headless sim suite only)
    //
    // Thin wrappers over existing state so scenarios can set up exact board
    // conditions without depending on AI timing. They mutate the same tiles /
    // dug / healTimers / guards arrays the game itself uses — no parallel state.

    /// Clear a dirt cell into a tracked hole with a fresh heal timer,
    /// regardless of player adjacency (mirrors tryDiagDig's bookkeeping).
    func debugDig(c: Int, r: Int) {
        guard tile(c, r) == .dirt else { return }
        setTile(.empty, c, r)
        let key = r * cols + c
        dug.insert(key)
        healTimers[key] = Self.healDelay
    }

    /// Remove every guard — used by geometry-only completability probes that
    /// verify a level can be finished without depending on AI timing.
    func debugClearGuards() {
        guards.removeAll()
    }

    /// Place the player at an exact position (feet y) — deterministic reference
    /// point for guard-chase tests.
    func debugSetPlayer(x: Double, y: Double) {
        player = Entity(x: x, y: y)
    }

    /// Append a guard at an exact position (feet y). Returns its index.
    /// With `carrying: true`, the first free gold piece in the level is marked
    /// as carried by this guard (it leaves the world until released).
    @discardableResult
    func debugAddGuard(x: Double, y: Double, kind: GuardKind = .walker,
                       carrying: Bool = false) -> Int {
        guards.append(Guard(e: Entity(x: x, y: y), kind: kind))
        if carrying, let k = golds.firstIndex(where: { !$0.collected && $0.carriedBy == nil }) {
            golds[k].carriedBy = guards[guards.count - 1].id
            guards[guards.count - 1].carriesGold = true
        }
        return guards.count - 1
    }
}

private extension Entity {
    var colIdx: Int { Int(x.rounded(.down)) }
}