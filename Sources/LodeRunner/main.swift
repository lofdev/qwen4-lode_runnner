import Cocoa
import MetalKit

// MARK: - Application

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var mtkView: MTKView!
    private let game = Game()
    private let input = InputController()
    private var renderer: Renderer!

    // HUD
    private var hudLeft: NSTextField!
    private var hudRight: NSTextField!
    private var centerLabel: NSTextField!
    private var hintLabel: NSTextField!
    private var lastHUD = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not available on this machine")
        }

        let widthPts = 800.0, heightPts = 576.0 // 25 x 18 tiles at 32 pts
        let rect = NSRect(x: 0, y: 0, width: widthPts, height: heightPts)

        window = NSWindow(contentRect: rect,
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "Lode Runner"
        window.isReleasedWhenClosed = false

        mtkView = MTKView(frame: rect, device: device)
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.framebufferOnly = true
        mtkView.clearColor = MTLClearColor(red: 0.035, green: 0.035, blue: 0.06, alpha: 1)
        mtkView.preferredFramesPerSecond = 60
        window.contentView = mtkView

        renderer = Renderer(device: device, game: game, input: input)
        renderer.onFrame = { [weak self] in self?.updateHUD() }
        mtkView.delegate = renderer

        setupHUD(in: mtkView)
        setupKeys()

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    // MARK: HUD

    private func makeLabel(size: CGFloat, color: NSColor, align: NSTextAlignment = .left) -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = .monospacedSystemFont(ofSize: size, weight: .bold)
        l.textColor = color
        l.alignment = align
        l.drawsBackground = true
        l.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        l.wantsLayer = true
        l.layer?.cornerRadius = 6
        l.isBezeled = false
        l.isEditable = false
        return l
    }

    private func setupHUD(in view: NSView) {
        hudLeft = makeLabel(size: 13, color: .white)
        hudLeft.frame = NSRect(x: 10, y: view.bounds.height - 40, width: 360, height: 28)
        hudLeft.autoresizingMask = [.maxXMargin, .minYMargin]

        hudRight = makeLabel(size: 13, color: .white, align: .right)
        hudRight.frame = NSRect(x: view.bounds.width - 330, y: view.bounds.height - 40, width: 320, height: 28)
        hudRight.autoresizingMask = [.minXMargin, .minYMargin]

        centerLabel = makeLabel(size: 26, color: NSColor.systemYellow, align: .center)
        centerLabel.frame = NSRect(x: view.bounds.width / 2 - 300, y: view.bounds.height / 2 + 40, width: 600, height: 48)
        centerLabel.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        centerLabel.isHidden = true

        hintLabel = makeLabel(size: 12, color: NSColor(white: 0.85, alpha: 1), align: .center)
        hintLabel.frame = NSRect(x: view.bounds.width / 2 - 330, y: 8, width: 660, height: 24)
        hintLabel.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        hintLabel.stringValue = "←→ move   ↑↓ climb ropes/ladders   SPACE dig   R restart level"

        view.addSubview(hudLeft)
        view.addSubview(hudRight)
        view.addSubview(centerLabel)
        view.addSubview(hintLabel)
    }

    private func updateHUD() {
        let def = levels[min(game.levelIndex, levels.count - 1)]
        let timeStr = String(format: "TIME %d", Int(game.timeRemaining.rounded(.up)))
        let key = "\(game.levelIndex)|\(game.collectedCount)|\(timeStr)|\(game.lives)|\(game.score)|\(Int(game.player.trapped ? 1 : 0))|\(game.state)"
        if key != lastHUD {
            lastHUD = key
            hudLeft.stringValue = "LV \(game.levelIndex + 1)/\(levels.count)  \(def.name)   GOLD \(game.collectedCount)/\(game.totalCount)"
            let timeColor: NSColor = game.timeRemaining < 15 ? .systemRed : .white
            hudRight.attributedStringValue = attributed(
                "SCORE \(game.score)   \(timeStr)   LIVES \(max(game.lives, 0))",
                timeColor: timeColor)

            switch game.state {
            case .playing:
                centerLabel.isHidden = !game.player.trapped
                if game.player.trapped {
                    centerLabel.stringValue = "TRAPPED!  Press R to restart the level"
                }
            case .levelComplete:
                centerLabel.isHidden = false
                centerLabel.stringValue = "LEVEL COMPLETE!  —  press SPACE"
            case .gameOver:
                centerLabel.isHidden = false
                centerLabel.stringValue = "GAME OVER  —  press R to try again"
            case .victory:
                centerLabel.isHidden = false
                centerLabel.stringValue = "YOU WIN!  Final score \(game.score)  —  press R"
            }
        }
    }

    private func attributed(_ s: String, timeColor: NSColor) -> NSAttributedString {
        let a = NSMutableAttributedString(string: s, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        if let range = s.range(of: "TIME \(Int(game.timeRemaining.rounded(.up)))") {
            a.addAttribute(.foregroundColor, value: timeColor, range: NSRange(range, in: s))
        }
        return a
    }

    // MARK: Keys

    private func setupKeys() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handleKey(event)
            return event
        }
    }

    private func handleKey(_ event: NSEvent) {
        let down = event.type == .keyDown
        switch event.keyCode {
        case 123: input.left = down   // left arrow
        case 124: input.right = down  // right arrow
        case 125: input.down = down   // down arrow
        case 126: input.up = down     // up arrow
        default:
            if !down { return }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": input.left = true
            case "d": input.right = true
            case "w": input.up = true
            case "s": input.down = true
            case " ":
                if game.state == .playing {
                    input.pendingDig = true
                } else {
                    advanceOrRestart()
                }
            case "\r":
                advanceOrRestart()
            case "r":
                if game.state == .gameOver || game.state == .victory {
                    game.restartGame()
                } else {
                    // restart the current level (also the escape hatch if you
                    // ever dig yourself into an unclimbable pit)
                    game.loadLevel(game.levelIndex)
                }
            default:
                break
            }
        }
    }

    private func advanceOrRestart() {
        switch game.state {
        case .levelComplete:
            game.advanceLevel()
        case .gameOver, .victory:
            game.restartGame()
        case .playing:
            break
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()