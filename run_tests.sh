#!/bin/zsh
# Compile and run the headless game-logic simulation tests.
# The game logic (Game.swift + Levels.swift) is pure Foundation, so it can be
# tested without a window or GPU — the sim "plays" the game programmatically.
set -e
cd "$(dirname "$0")"

BIN=$(mktemp -d)/loderunner-simtests

swiftc -O \
  Sources/LodeRunner/Game.swift \
  Sources/LodeRunner/Levels.swift \
  Tests/sim/main.swift \
  -o "$BIN"

"$BIN"