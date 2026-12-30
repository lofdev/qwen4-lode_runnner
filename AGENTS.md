# Project
A Mac clone of Apple II Lode Runner, in Swift with Metal. Personal project.

# How to work
- Make one small change at a time. State your plan in a few lines first.
- After every change, run: <your build command>. Fix all errors before continuing.
- Never say something works unless you ran it. Say what you could not verify.
- Change only what the task needs. No unrequested refactors or rewrites.
- If two fixes for a bug fail, stop, add logging, and report what you find.
- If a game rule is not written below, ask. Do not guess.

# Layout
<main folders and files, one line each>
Keep game logic separate from Metal rendering, with unit tests for the logic.

# Game rules
- The player runs, climbs ladders, and moves hand over hand along bars.
- The player can dig brick to the lower left or right, but not solid blocks.
- Holes refill after a delay. Guards can fall in and be trapped.
- There is no jumping, and falling any distance is harmless.
- Collecting all the gold reveals the exit ladders.
