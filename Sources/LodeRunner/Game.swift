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
    var trappedTimer: Double = 0 // S2: seconds left waiting in the hole
    var stepX: Double? = nil     // S5: current step target (cell-center x)
    var stepY: Double? = nil     // S5: current step target (feet y)
    var stepClimbing = false     // S3: rising out of a hole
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
    /// S2: seconds a trapped guard waits in the hole before climbing out (S3).
    static let trappedDelay = 3.5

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
                case "X": setTile(.ladder, c, r); exitCol = c; exitRow = r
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
                            sideDir: sideDir)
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
                    e.onGround = false // hanging on a ladder is not standing
                    // no repositioning: the body keeps its exact x — grabbing a
                    // ladder must never slide the player sideways
                } else if input.down
                    && (climbable(fc, fr) || climbable(fc, fr - 1)
                        // standing ON a ladder top: K grabs the ladder below you
                        || climbable(fc, Int(e.y.rounded(.down)))) {
                    e.climbing = true
                    e.vy = 0
                    e.onGround = false // hanging on a ladder is not standing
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

        // never resolve a trapped body out of its own pit
        if !e.trapped { resolveBodyOverlap(&e, dt: dt) }
        player = e
    }

    /// A fall alongside a wall face can leave the body rect overlapping a solid
    /// column (falls are perfectly vertical — there is no steering). Slide the
    /// body out of the overlap at a capped rate: a few pixels per frame, never
    /// a teleport. Without this the body could come to rest wedged against a
    /// wall with no legal move; with it, the escape is smooth and invisible.
    private func resolveBodyOverlap(_ e: inout Entity, dt: Double) {
        guard rectBlocked(x: e.x, yFeet: e.y) else { return }
        let topRow = Int((e.y - Entity.h + 0.02).rounded(.down))
        let botRow = Int((e.y - 0.02).rounded(.down))
        guard topRow <= botRow else { return }
        let col = Int(e.x.rounded(.down))
        let leftCol = Int((e.x - Entity.w / 2 + 0.02).rounded(.down))
        let rightCol = Int((e.x + Entity.w / 2 - 0.02).rounded(.down))
        var leftSolid = false, rightSolid = false
        for r in topRow...botRow where r >= 0 && r < rows {
            if leftCol < col && solid(leftCol, r) { leftSolid = true }
            if rightCol > col && solid(rightCol, r) { rightSolid = true }
        }
        // push away from whichever wall is overlapping (both -> prefer the side
        // with more room, i.e. the non-walled neighbor)
        var dir = 0.0
        if leftSolid && !rightSolid { dir = 1 }
        else if rightSolid && !leftSolid { dir = -1 }
        else if leftSolid && rightSolid { dir = e.x >= Double(col) + 0.5 ? 1 : -1 }
        guard dir != 0 else { return }
        // Find the nearest CLEAR resting spot in the push direction (within one
        // cell). The sweep between here and there may pass through still-
        // blocked positions; on a grid only resting spots matter, so slide
        // toward the clear spot at a capped rate instead of stopping at the
        // first blocked intermediate step.
        var target: Double? = nil
        var d = 0.02
        while d <= 1.0 {
            if !rectBlocked(x: e.x + dir * d, yFeet: e.y) { target = e.x + dir * d; break }
            d += 0.02
        }
        guard let tgt = target else { return }
        let delta = tgt - e.x
        let rate = 6.0 * dt
        e.x += abs(delta) <= rate ? delta : dir * rate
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
    ///    if nothing supports you, detach and fall straight down (Rule 2).
    ///    The climb never moves the entity sideways on its own: positional changes
    ///    come from the player's input alone.
    @discardableResult
    private func updateClimb(_ e: inout Entity, dt: Double, speed: Double,
                             wantUp: Bool, wantDown: Bool,
                             sideDir: Double) -> Bool {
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
            // Scan the foot row and the one below so a frame-timing overshoot
            // past the ladder's top edge still settles onto it (vertical settle
            // only — the climb never moves the entity sideways).
            let startRow = Int(e.y.rounded(.down))
            for br in startRow...(startRow + 1) where br >= 0 && br < rows {
                if (climbable(fc, br) || solid(fc, br))
                    && !rectBlocked(x: e.x, yFeet: Double(br)) {
                    e.y = Double(br)
                    e.vy = 0
                    e.onGround = true
                    return false
                }
            }
            // Nothing below in this column — Rule 2: detach and fall straight
            // down. No ledge snapping: the game never moves you toward a ledge
            // you did not choose.
            return false
        }

        if sideDir != 0 {
            e.facing = sideDir
            // Rule 3: left/right is allowed whenever the space is not a wall —
            // the same rule as anywhere else. Step off into any open space; if
            // that space has no support, Rule 2 takes over on the next frame and
            // you fall straight down from there (no mid-air steering). A wall in
            // the way simply blocks the move — the climb continues.
            // Step off with the same continuous movement as walking — no
            // teleport. A wall in the way simply blocks the move; the moment the
            // body's center crosses into the next column, the detach check above
            // ends the climb (that is exactly how walking off a brick edge
            // behaves: unsupported -> fall straight down from there).
            let nx = e.x + sideDir * 5.2 * dt
            if !rectBlocked(x: nx, yFeet: e.y) {
                e.x = nx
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

        // guards inside -> crushed (S1): they reappear at a random empty spot
        // near the top. Remember any gold they carried so it can be released
        // onto the freshly healed dirt instead of into the open hole.
        var crushedCarriers: [UUID] = []
        for i in guards.indices {
            var gCopy = guards[i] // copy out: respawn reads the guards array
            let g = gCopy.e
            if overlapsCell(g.left, g.right, g.top, g.y, c: c, r: r) {
                if gCopy.carriesGold { crushedCarriers.append(gCopy.id) }
                respawnGuardNearTop(&gCopy)
                guards[i] = gCopy
            }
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
    //
    // State machine (first match applies):
    //   S1 Respawn      — crushed by refilling brick -> reappears near the top
    //   S2 Trapped      — waits in the hole; the runner can walk across its head
    //   S3 Climbing out — moves up one row, then sideways off the hole
    //   S4 Falling      — an unsupported guard falls; landing in a dug hole traps
    //   S5 Chasing      — otherwise it takes one step, chosen by C1/C2
    // Step choice: C1 direct chase; C2 route ranking (reach the runner's row
    // first, then end above him, then below); C3 ties -> down, up, left, right;
    // C4 no memory (re-decided at every step); C5 blind spot (route finding
    // ignores holes the runner has dug — the guard walks into them and is
    // caught). M2: guards never move into each other. M4: speed scales down
    // with the number of guards.

    /// M4: the more guards on a level, the slower each one moves.
    private func guardSpeed() -> Double {
        return 2.6 * pow(0.8, Double(max(0, guards.count - 1)))
    }

    /// M2: does another guard's body currently occupy this cell?
    private func otherGuardAt(_ c: Int, _ r: Int, excluding id: UUID) -> Bool {
        for og in guards where og.id != id {
            if Int(og.e.x.rounded(.down)) == c,
               Int((og.e.y - 0.02).rounded(.down)) == r { return true }
        }
        return false
    }

    /// A standing surface at this cell: solid tile, ladder, or an entity filling it.
    private func footingAt(_ c: Int, _ r: Int) -> Bool {
        return solid(c, r) || climbable(c, r) || cellFilled(c, r)
    }

    private func updateGuard(_ g: inout Guard, dt: Double) {
        var e = g.e
        let speed = guardSpeed() // M4
        let climbSpeed = speed * 0.85

        // ---- S2/S3: trapped — wait in the hole, then climb out ----
        if e.trapped {
            g.trappedTimer -= dt
            if let tx = g.stepX, !g.stepClimbing {
                // S3, second half: sliding sideways off the hole at rim level.
                // This slide is a climb maneuver — it ignores gravity (the hole
                // is right below) and finishes with the guard out of the hole,
                // where normal physics takes over (lands or falls).
                let dx = tx - e.x
                let step = min(abs(dx), climbSpeed * dt)
                e.x += dx > 0 ? step : -step
                if abs(tx - e.x) < 0.02 {
                    e.x = tx
                    g.stepX = nil
                    g.stepY = nil
                    e.trapped = false
                    e.climbing = false
                    e.vy = 0
                    e.onGround = false
                }
                g.e = e
                return
            }
            if g.stepClimbing, let ty = g.stepY {
                // S3, first half: rising one row out of the hole
                e.y -= climbSpeed * dt
                if e.y <= ty {
                    e.y = ty
                    g.stepY = nil
                    g.stepClimbing = false
                    if let sc = climbOutSide(col: Int(e.x.rounded(.down)),
                                             row: Int((e.y - 0.02).rounded(.down)),
                                             excluding: g.id) {
                        g.stepX = Double(sc) + 0.5 // slide sideways out
                    } else {
                        e.climbing = false
                        g.trappedTimer = 1.0 // both sides walled — wait, retry
                    }
                }
                g.e = e
                return
            }
            if g.trappedTimer <= 0 {
                let col = Int(e.x.rounded(.down))
                let row = Int((e.y - 0.02).rounded(.down))
                if row > 0 && !solid(col, row - 1) {
                    g.stepY = Double(row) // rise one row: feet to the rim
                    g.stepClimbing = true
                    e.climbing = true
                    e.vy = 0
                    e.onGround = false
                } else {
                    g.trappedTimer = 1.0
                }
            }
            g.e = e
            return
        }

        // ---- S5 execution: move toward the current step target ----
        if let tx = g.stepX, let ty = g.stepY {
            if e.climbing {
                // ladder move: one cell vertically
                let dy = ty - e.y
                let step = min(abs(dy), climbSpeed * dt)
                e.y += dy > 0 ? step : -step
                if abs(ty - e.y) < 0.02 {
                    e.y = ty
                    g.stepX = nil
                    g.stepY = nil
                    e.climbing = false // gravity settles it back onto footing
                }
            } else if e.onGround {
                // ground move: horizontal at guard speed (M4)
                let dx = tx - e.x
                let step = min(abs(dx), speed * dt)
                let nx = e.x + (dx > 0 ? step : -step)
                if !rectBlocked(x: nx, yFeet: e.y) {
                    e.x = nx
                    if abs(dx) > 0.02 { e.facing = dx > 0 ? 1 : -1 }
                } else {
                    g.stepX = nil // world changed underfoot — re-decide (C4)
                    g.stepY = nil
                }
                if let cx = g.stepX, abs(cx - e.x) < 0.02 {
                    g.stepX = nil
                    g.stepY = nil
                }
                // A2: may drop carried gold while running — into empty space
                // with footing below (its own cell qualifies)
                if g.carriesGold && Double.random(in: 0..<1) < 0.10 * dt {
                    tryDropGoldHere(&g, e)
                }
            }
        }

        // ---- S5 decision: idle and grounded -> choose the next step ----
        if g.stepX == nil && g.stepY == nil && e.onGround && !e.climbing {
            decideGuardStep(&g, &e)
        }

        // ---- S4: physics — a fall is straight down, with no steering ----
        if !e.onGround && !e.climbing {
            g.stepX = nil
            g.stepY = nil
        }
        if e.climbing {
            e.vy = 0
        } else {
            if applyGravity(&e, dt: dt) != nil {
                // fell a real distance: trapped when the body's own cell is a
                // dug hole (a climber dropping off a ladder onto open floor is fine)
                let bodyRow = Int((e.y - 0.5).rounded(.down))
                let gc2 = Int(e.x.rounded(.down))
                if dug.contains(bodyRow * cols + gc2) {
                    e.trapped = true
                    g.trappedTimer = Self.trappedDelay
                    if g.carriesGold {
                        // A3: on falling into a hole it leaves the gold just above
                        releaseCarriedGold(carrierID: g.id, aboveCol: gc2, aboveRow: bodyRow - 1)
                        g.carriesGold = false
                    }
                }
            }

            // Caught in the hole: a guard that falls into a player-dug hole is
            // caught by it — it can never drop OUT of the bottom of a dug hole
            // onto the ground below. The instant the falling body enters a dug
            // cell it stops there, trapped — unless the cell below is also dug,
            // in which case the holes are one connected shaft and the fall
            // continues to the bottom of the shaft, caught the same way.
            if !e.trapped && !e.climbing && e.onGround == false {
                let bodyR = Int((e.y - 0.02).rounded(.down))
                let gc3 = Int(e.x.rounded(.down))
                if bodyR >= 0 && bodyR < rows && dug.contains(bodyR * cols + gc3) {
                    let belowDug = (bodyR + 1) < rows && dug.contains((bodyR + 1) * cols + gc3)
                    if !belowDug {
                        e.y = Double(bodyR + 1) // rest at the bottom of the dug cell
                        e.vy = 0
                        e.onGround = true
                        e.trapped = true
                        g.trappedTimer = Self.trappedDelay
                        if g.carriesGold {
                            releaseCarriedGold(carrierID: g.id, aboveCol: gc3, aboveRow: bodyR - 1)
                            g.carriesGold = false
                        }
                    }
                }
            }
        }

        if !e.climbing { resolveBodyOverlap(&e, dt: dt) }
        g.e = e
    }

    /// S3 side choice: prefer the side toward the runner (C1), else either open
    /// side (C3: left before right).
    private func climbOutSide(col: Int, row: Int, excluding id: UUID) -> Int? {
        let pCol = Int(player.x.rounded(.down))
        var order: [Int] = [-1, 1]
        if pCol > col { order = [1, -1] }
        for dc in order {
            let c2 = col + dc
            if c2 >= 0 && c2 < cols && !solid(c2, row) && !otherGuardAt(c2, row, excluding: id) {
                return c2
            }
        }
        return nil
    }

    /// A2: drop the carried piece into the guard's own cell — allowed only when
    /// that space is empty (no other piece there) with footing below (true by
    /// definition while the guard stands).
    private func tryDropGoldHere(_ g: inout Guard, _ e: Entity) {
        guard let k = golds.firstIndex(where: { $0.carriedBy == g.id }) else { return }
        let c = Int(e.x.rounded(.down))
        let r = Int((e.y - 0.02).rounded(.down))
        for j in golds.indices where j != k && !golds[j].collected && golds[j].carriedBy == nil
            && golds[j].col == c && golds[j].row == r {
            return // space not empty — the piece stays with the guard
        }
        golds[k].carriedBy = nil
        golds[k].col = c
        golds[k].row = r
        golds[k].yOff = 0
        golds[k].vy = 0
        g.carriesGold = false
    }

    /// C1–C5: choose the guard's next single step.
    private func decideGuardStep(_ g: inout Guard, _ e: inout Entity) {
        let col = Int(e.x.rounded(.down))
        let row = Int((e.y - 0.02).rounded(.down))
        let pCol = Int(player.x.rounded(.down))
        let pRow = Int((player.y - 0.02).rounded(.down))

        // C1: direct chase — on the runner's row with continuous footing to him
        if pRow == row {
            let dirP = pCol > col ? 1 : (pCol < col ? -1 : 0)
            if dirP != 0 {
                var clear = !solid(col + dirP, row)
                var c = col + dirP
                while clear && c != pCol + dirP {
                    if solid(c, row) || !footingAt(c, row + 1) { clear = false; break }
                    c += dirP
                }
                if clear && !otherGuardAt(col + dirP, row, excluding: g.id) {
                    g.stepX = Double(col + dirP) + 0.5
                    g.stepY = e.y
                    return
                }
            }
        }

        // C2: rate each reachable ladder or drop. Class 0 = ends on the
        // runner's row (shortest horizontal distance wins); class 1 = ends
        // above him, closest to his row; class 2 = ends below him. C3 ties:
        // down, up, left, right. C5: dug holes are invisible to the ranking —
        // a dug cell ahead is rated as ordinary footing.
        struct Cand { let order: Int; let cls: Int; let dist: Double
                      let x: Double; let y: Double; let climb: Bool }
        var cands: [Cand] = []
        func add(_ order: Int, _ outRow: Int, _ outCol: Int, _ climb: Bool) {
            let cls: Int
            let dist: Double
            if outRow == pRow { cls = 0; dist = Double(abs(outCol - pCol)) }
            else if outRow < pRow { cls = 1; dist = Double(pRow - outRow) }
            else { cls = 2; dist = Double(outRow - pRow) }
            cands.append(Cand(order: order, cls: cls, dist: dist,
                              x: Double(outCol) + 0.5,
                              y: e.y + Double(outRow - row), climb: climb))
        }

        // down: a ladder cell directly below the feet
        let belowFeet = Int((e.y + 0.02).rounded(.down))
        if belowFeet < rows && climbable(col, belowFeet)
            && !otherGuardAt(col, row + 1, excluding: g.id) {
            add(0, row + 1, col, true)
        }
        // up: a ladder at body or head level
        if row - 1 >= 0 && (climbable(col, row - 1)
                            || (row - 2 >= 0 && climbable(col, row - 2)))
            && !otherGuardAt(col, row - 1, excluding: g.id) {
            add(1, row - 1, col, true)
        }
        // left / right
        for (order, dc) in [(2, -1), (3, 1)] {
            let c2 = col + dc
            guard c2 >= 0 && c2 < cols else { continue }
            if solid(c2, row) { continue }                        // wall
            if otherGuardAt(c2, row, excluding: g.id) { continue } // M2
            if footingAt(c2, row + 1) {
                add(order, row, c2, false)                         // walk
            } else if dug.contains((row + 1) * cols + c2) {
                add(order, row, c2, false)  // C5: rated as flat ground — the
                // guard does not see the hole and is caught when it steps in
            } else {
                // a natural gap: a planned drop — fall in this column
                var land = -1
                for r in (row + 1)...(rows - 1) where footingAt(c2, r) { land = r; break }
                if land >= 0 { add(order, land - 1, c2, false) }
            }
        }

        guard let best = cands.min(by: { a, b in
            if a.cls != b.cls { return a.cls < b.cls }
            if a.dist != b.dist { return a.dist < b.dist }
            return a.order < b.order
        }) else { return } // nowhere to go — stand still

        g.stepX = best.x
        g.stepY = best.y
        if best.climb { e.climbing = true }
    }

    // MARK: - Gold

    private func updateGold(dt: Double) {
        for i in golds.indices where !golds[i].collected && golds[i].carriedBy == nil {
            var gld = golds[i]
            // gold rests on solid/climbable tiles, on a rope (the original
            // levels place pieces on rope lines), AND on an entity filling the
            // cell below (e.g. released above a trapped guard's head)
            let supported = solid(gld.col, gld.row + 1) || climbable(gld.col, gld.row + 1)
                || cellFilled(gld.col, gld.row + 1) || barAt(gld.col, gld.row + 1)
            if !supported && gld.vy == 0 && gld.yOff == 0 {
                gld.vy = 0.1 // start falling
            }
            if gld.vy > 0 || gld.yOff > 0 {
                gld.vy = min(gld.vy + 26 * dt, 14)
                let nyOff = gld.yOff + gld.vy * dt
                // find the first solid row below the current bottom
                var landRow = -1
                for r in (gld.row + 1)...min(gld.row + 1 + Int(nyOff) + 2, rows - 1) {
                    if solid(gld.col, r) || climbable(gld.col, r) || cellFilled(gld.col, r)
                        || barAt(gld.col, r) {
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

    /// A3: on falling into a hole the guard leaves its gold in the cell
    /// directly above. If that space isn't empty, the gold is lost — and no
    /// longer required to finish the level.
    private func releaseCarriedGold(carrierID: UUID, aboveCol c: Int, aboveRow r: Int) {
        guard let k = golds.firstIndex(where: { $0.carriedBy == carrierID }) else { return }
        var occupied = false
        for (j, gld) in golds.enumerated() where j != k {
            if !gld.collected && gld.carriedBy == nil && gld.col == c && gld.row == r {
                occupied = true
                break
            }
        }
        golds[k].carriedBy = nil
        let spaceEmpty = c >= 0 && c < cols && r >= 0 && r < rows
            && tile(c, r) == .empty && !occupied
        if !spaceEmpty {
            golds[k].collected = true // lost — removed from the world and no
            totalCount = max(0, totalCount - 1) // longer required
            return
        }
        golds[k].col = c
        golds[k].row = r
        golds[k].yOff = 0
        golds[k].vy = 0
    }

    /// S1: a crushed guard reappears at a random empty spot near the top of
    /// the screen — an empty cell with footing, clear of gold and other bodies.
    private func respawnGuardNearTop(_ g: inout Guard) {
        var spots: [(Int, Int)] = []
        for rr in 0..<min(6, rows) {
            for cc in 0..<cols {
                guard tile(cc, rr) == .empty else { continue }
                guard solid(cc, rr + 1) || climbable(cc, rr + 1) else { continue }
                var taken = false
                for gld in golds where !gld.collected && gld.carriedBy == nil
                    && gld.col == cc && gld.row == rr { taken = true; break }
                if !taken {
                    for og in guards where og.id != g.id {
                        if Int(og.e.x.rounded(.down)) == cc,
                           Int((og.e.y - 0.02).rounded(.down)) == rr { taken = true; break }
                    }
                }
                if !taken {
                    if Int(player.x.rounded(.down)) == cc,
                       Int((player.y - 0.02).rounded(.down)) == rr { taken = true }
                }
                if !taken { spots.append((cc, rr)) }
            }
        }
        let spot = spots.randomElement()
            ?? (Int(Double.random(in: 1..<Double(max(2, cols - 1)))), 0)
        g.e = Entity(x: Double(spot.0) + 0.5, y: Double(spot.1) + 1)
        g.e.vy = 0
        g.e.onGround = false
        g.e.climbing = false
        g.e.trapped = false
        g.e.fallStart = nil
        g.trappedTimer = 0
        g.stepX = nil
        g.stepY = nil
        g.stepClimbing = false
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

    /// The campaign is the ten original levels; the levels after that are
    /// headless-test fixtures and are never reached through play.
    static let campaignLevels = 10

    func advanceLevel() {
        if levelIndex + 1 >= Self.campaignLevels {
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