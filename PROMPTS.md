##  Prompt History


```
Are you familiar with the Apple ][ game Lode Runner?
```

```
I want you to build a mac version of the game with a few levels (copy them if you can, I am not planning to distribute this). Write it in Swift, and do the graphics with metal.
```

```
Lode Runner should be played on a non-scrolling 2-dimensional grid made up of 28-blocks/sprites wide and 16 blocks/sprites high.  At a minimum, we will need diggable rock, ladders that allow the player and the enemies to climb, and ropes that allow a player to traverse over empty space.  Additionally, the player needs to be able to dig to either the left or right of their position, and the ground needs to heal after a short interval.  Lets change the controls to the keyboard letters I,J,K,L,U, and O.  With I moving up (only on ladders), K moving down (only on ladders), J moving left, L moving right, U digging the space diagonally down and left of the player, and O digging down and to the right of the player.  The player should lose a life and start the level over again if they fall into a hole and it heals while they are in it.
```

```
/compact
```

```
When I launch the app, I get a blank screen, no enemies, no player, no nothing.  Surely this cannot be right?
```

```
It's important to treat the player and the enemies as atomic on the cells.  If an enemy is in a hole, the runner or another enemy should be able to run atop the enemy as if the cell was filled with normal ground.  Additionally, momentum and gravity should behave more atomically.
```

```
Everything should fit in a single cell.  The player is larger than the cell.  The player should not be able to climb out of the cell without a ladder.  When falling, everything should fall straight down, without any momentum drifting.

When an enemy is carrying gold, dropping into a hole should release the gold immediately above them.
```

```
Here is s description of the game mechanics for the original Lode Runner.  Ignore everything about joysticks.


Core Movement & Navigation

• No jumping. Unlike almost every other platformer, the player character (a Galactic Commando) cannot jump.
• Continuous movement. On the Apple II keyboard (I/J/K/L to move, U/O to dig), tapping a direction key keeps the player moving continuously until hitting a wall, reaching the end of a ladder/bar, or pressing the Space bar to stop.
• Gravity and fall safety. Stepping off a ledge or pressing down (K) while hanging from a horizontal bar drops the player straight down. There is no fall damage from any height, and you cannot steer horizontally mid-air.
• Hand-over-hand bars. Horizontal poles allow you to traverse open gaps. While hanging, you can move left/right, drop down, or use your laser drill.

The Digging Mechanic

• Diagonal downward blasting. Your laser drill pistol fires diagonally downward to the left (U or Joystick Button 0) or right (O or Joystick Button 1), dissolving the brick tile immediately adjacent and one row below your feet. You can never dig straight down directly beneath yourself.
• Clearance requirements. To dig a hole, both the target brick tile and the empty air tile directly above it must be unobstructed—meaning you cannot dig beneath a ladder, solid block, gold chest, or another brick.
• Digging from ladders and bars. You can fire your laser drill while standing on a ladder or hanging from a hand-over-hand bar. This is the only way to repeatedly dig straight down a single vertical column, as you can dig to the side, step/drop down one rung, and dig again.
• Pyramid digging. Because you cannot dig straight down while standing on flat ground, excavating a pit N layers deep requires clearing a staircase/pyramid at least N tiles wide at the top.
• Regeneration timer. Dug brick tiles are temporary. After roughly 10 seconds, the brick flickers and solidifies back into place. If the player is inside a brick tile when it regenerates, you lose a life.

Tile & Environment Types

• Fissured Brick. Standard destructible terrain that can be blasted and later regenerates.
• Solid Rock/Steel. Indestructible blocks (commonly forming the bottom floor) that cannot be drilled.
• Trapdoors. Bricks that look identical to standard fissured bricks in normal play, but collapse instantly when the player or a guard walks over them, dropping the character straight through.
• Gold Chests. Collecting every gold piece on the screen triggers the exit.
• Escape Ladders. Hidden ladders that remain invisible until the final piece of gold is collected, at which point they materialize (usually extending to the very top row of the screen) so you can climb out to clear the stage.

Guard AI & Interactions

• Deterministic pursuit. Guards move slightly slower than the player (though their relative speed increases if you loop past Level 150). Their pathfinding evaluates horizontal and vertical distance to your current coordinates, making them predictable enough to herd into traps.
• Trapping and head-walking. When a guard walks over a dug pit, they fall in, freeze, and drop any gold they were carrying. While a guard is stunned inside a pit, the top of their head acts as a solid floor tile—allowing you to safely walk across them.
• Climbing out and respawning. After a few seconds in a pit, a guard wiggles and climbs diagonally upward out of the hole. If the brick regenerates while they are still trapped inside, the guard is crushed and immediately respawns at a random empty space near the top of the screen.
• Gold theft. Guards automatically pick up gold chests they walk over and carry them around. They only drop carried gold either when they fall into a dug pit or randomly as they run across platforms. Because guards can reach areas inaccessible to the player, levels frequently require baiting guards into collecting remote gold and trapping them to retrieve it.

Lives, Progression & Level Editor

• Scoring and lives. You start with 5 lives and earn 1 extra life every time you clear a stage. Touching a guard or getting buried in regenerating brick costs a life and resets the current board. If you trap yourself in an inescapable pit without a guard nearby, pressing Ctrl-A aborts your current life to restart the level.
• 150-level loop. The Apple II disk includes 150 built-in stages. Beating Level 150 loops back to Level 1 (labeled Level 151) with faster guard movement, continuing up to Level 1500.
• Built-in Game Generator. Pressing Ctrl-E opens the integrated level editor, allowing players to place all 10 tile/entity types onto the grid and save custom levels to an initialized floppy disk.
```


