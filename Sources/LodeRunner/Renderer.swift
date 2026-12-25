import Cocoa
import MetalKit

// MARK: - Input shared between the app layer and the render loop

final class InputController {
    var left = false   // J
    var right = false  // L
    var up = false     // I (climbing)
    var down = false   // K (climbing)
    var pendingDigLeft = false  // U (edge-triggered)
    var pendingDigRight = false // O (edge-triggered)

    func snapshotAndClear() -> InputState {
        defer { pendingDigLeft = false; pendingDigRight = false }
        return InputState(left: left, right: right, up: up, down: down,
                          digLeftPressed: pendingDigLeft, digRightPressed: pendingDigRight)
    }
}

// MARK: - Renderer

final class Renderer: NSObject, MTKViewDelegate {
    struct Vertex {
        var position: SIMD2<Float> // NDC
        var uv: SIMD2<Float>       // 0..1 within the quad
        var color: SIMD4<Float>    // tint (white = full palette)
        var material: Float
    }

    let game: Game
    let input: InputController
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private var pipeline: MTLRenderPipelineState!

    private let startTime = CACurrentMediaTime()
    private var lastFrame = CACurrentMediaTime()
    private var camXPoints: Double = 0 // camera left edge in points (32 pts per tile)

    static let tileSize: Double = 32

    var onFrame: (() -> Void)?

    init(device: any MTLDevice, game: Game, input: InputController) {
        self.device = device
        self.game = game
        self.input = input
        self.queue = device.makeCommandQueue()!
        super.init()
        buildPipeline()
    }

    // MARK: Pipeline

    private func buildPipeline() {
        let src = ShaderSource.text
        guard let library = try? device.makeLibrary(source: src, options: nil) else {
            fatalError("Failed to compile Metal shaders")
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "vertex_main")
        desc.fragmentFunction = library.makeFunction(name: "fragment_main")

        // vertex layout must match the Vertex struct and shader attributes:
        // position float2 @0, uv float2 @8, color float4 @16, material float @32
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float2
        vd.attributes[0].offset = 0
        vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float2
        vd.attributes[1].offset = 8
        vd.attributes[1].bufferIndex = 0
        vd.attributes[2].format = .float4
        vd.attributes[2].offset = 16
        vd.attributes[2].bufferIndex = 0
        vd.attributes[3].format = .float
        vd.attributes[3].offset = 32
        vd.attributes[3].bufferIndex = 0
        vd.layouts[0].stride = MemoryLayout<Vertex>.stride
        desc.vertexDescriptor = vd

        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try! device.makeRenderPipelineState(descriptor: desc)
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        var dt = now - lastFrame
        lastFrame = now
        dt = min(max(dt, 0), 1.0 / 30.0)

        game.update(dt: dt, input: input.snapshotAndClear())

        guard let rpd = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else { return }

        let wPoints = Double(view.bounds.width)
        let hPoints = Double(view.bounds.height)
        let ts = Renderer.tileSize

        // camera follows the player horizontally, clamped to the level
        let targetCam = min(max(game.player.x * ts - wPoints / 2, 0),
                            Double(game.cols) * ts - wPoints)
        camXPoints += (targetCam - camXPoints) * min(1.0, dt * 8.0)

        var verts: [Vertex] = []
        buildScene(into: &verts, viewWidthPts: wPoints, viewHeightPts: hPoints, ts: ts)

        guard let vertexBuffer = device.makeBuffer(bytes: verts,
                                                   length: verts.count * MemoryLayout<Vertex>.stride,
                                                   options: .storageModeShared) else { return }

        let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rpd)
        enc?.setRenderPipelineState(pipeline)
        var t = Float(now - startTime)
        enc?.setFragmentBytes(&t, length: MemoryLayout<Float>.size, index: 0)
        enc?.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        enc?.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: verts.count)
        enc?.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()

        onFrame?()
    }

    // MARK: Scene building

    private func buildScene(into v: inout [Vertex], viewWidthPts w: Double, viewHeightPts h: Double, ts: Double) {
        let g = game

        func quad(_ x0: Double, _ y0: Double, _ qw: Double, _ qh: Double,
                  _ r: Float, _ gg: Float, _ b: Float, _ a: Float, _ mat: Int) {
            // world tiles (y down) -> points -> NDC
            func p(_ wx: Double, _ wy: Double) -> SIMD2<Float> {
                let px = wx * ts - camXPoints
                let py = wy * ts
                return SIMD2<Float>(Float(px / w * 2 - 1), Float(1 - py / h * 2))
            }
            let c = SIMD4<Float>(r, gg, b, a)
            let m = Float(mat)
            func vert(_ pos: SIMD2<Float>, _ uv: SIMD2<Float>) -> Vertex {
                Vertex(position: pos, uv: uv, color: c, material: m)
            }
            let p00 = p(x0, y0), p10 = p(x0 + qw, y0)
            let p01 = p(x0, y0 + qh), p11 = p(x0 + qw, y0 + qh)
            v.append(vert(p00, SIMD2<Float>(0, 0)))
            v.append(vert(p10, SIMD2<Float>(1, 0)))
            v.append(vert(p01, SIMD2<Float>(0, 1)))
            v.append(vert(p10, SIMD2<Float>(1, 0)))
            v.append(vert(p11, SIMD2<Float>(1, 1)))
            v.append(vert(p01, SIMD2<Float>(0, 1)))
        }

        // deterministic per-tile brightness variation
        func tileShade(_ c: Int, _ r: Int) -> Float {
            let n = (c * 73856093) ^ (r * 19349663)
            return 0.92 + 0.14 * Float(abs(n) % 100) / 100.0
        }

        // visible tile range
        let firstCol = max(0, Int(camXPoints / ts) - 1)
        let lastCol = min(g.cols - 1, Int((camXPoints + w) / ts) + 1)

        // tiles (opaque layer first)
        for r in 0..<g.rows {
            for c in firstCol...lastCol {
                let t = g.tile(c, r)
                switch t {
                case .dirt:
                    let s = tileShade(c, r)
                    quad(Double(c), Double(r), 1, 1, 0.60 * s, 0.40 * s, 0.22 * s, 1, 1)
                case .stone:
                    let s = tileShade(c, r)
                    quad(Double(c), Double(r), 1, 1, 0.52 * s, 0.54 * s, 0.60 * s, 1, 2)
                default:
                    break
                }
            }
        }
        // ladders (transparent layer)
        for r in 0..<g.rows {
            for c in firstCol...lastCol {
                if g.tile(c, r) == .ladder {
                    quad(Double(c), Double(r), 1, 1, 0.85, 0.72, 0.45, 1, 4)
                }
            }
        }

        // ropes are horizontal bars only: merge each row's consecutive rope cells
        // into ONE continuous pipe quad (never vertical strands), so a bar reads
        // as a single horizontal pipe: passive support at body height that you
        // walk across with J/L (falls crossing it are arrested).
        for r in 0..<g.rows {
            var c = firstCol
            while c <= lastCol {
                guard g.tile(c, r) == .rope else { c += 1; continue }
                var end = c
                while end + 1 < g.cols && g.tile(end + 1, r) == .rope { end += 1 }
                let w = Double(end - c + 1)
                quad(Double(c), Double(r), w, 1, 0.82, 0.66, 0.38, 1, 11)
                c = end + 1
            }
        }

        // exit (dim hole when inactive, glowing portal when active)
        if g.exitCol >= 0 {
            if g.exitActive {
                quad(Double(g.exitCol), Double(g.exitRow), 1, 1, 1, 1, 1, 1, 8)
            } else {
                quad(Double(g.exitCol), Double(g.exitRow), 1, 1, 1, 1, 1, 1, 10)
            }
        }

        // gold (a piece a guard is carrying is not in the world — skip it)
        for gld in g.golds where !gld.collected && gld.carriedBy == nil {
            let y = Double(gld.row) + gld.yOff
            quad(Double(gld.col) + 0.15, y + 0.2, 0.7, 0.75, 1, 1, 1, 1, 5)
        }

        // guards (trapped ones get a desaturated tint). Sprites are drawn fully
        // inside their grid cell — an entity occupies exactly one cell.
        for gd in g.guards {
            let r: Float = gd.e.trapped ? 0.62 : 1.0
            let gg: Float = gd.e.trapped ? 0.68 : 1.0
            let b: Float = gd.e.trapped ? 0.80 : 1.0
            quad(Double(gd.e.x) - 0.36, gd.e.y - 0.94, 0.72, 0.94, r, gg, b, 1, 7)
        }

        // player
        quad(Double(game.player.x) - 0.36, game.player.y - 0.94, 0.72, 0.94, 1, 1, 1, 1, 6)
    }
}

// MARK: - Shaders (compiled at runtime; no .metal files needed)

enum ShaderSource {
    static let text = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 position [[attribute(0)]];
        float2 uv       [[attribute(1)]];
        float4 color    [[attribute(2)]];
        float  material [[attribute(3)]];
    };

    struct RasterizerData {
        float4 position [[position]];
        float2 uv;
        float4 color;
        float  material;
    };

    vertex RasterizerData vertex_main(VertexIn in [[stage_in]]) {
        RasterizerData out;
        out.position = float4(in.position, 0.0, 1.0);
        out.uv = in.uv;
        out.color = in.color;
        out.material = in.material;
        return out;
    }

    static inline float hash21(float2 p) {
        p = fract(p * float2(234.34, 435.345));
        p += dot(p, p + 34.23);
        return fract(p.x * p.y);
    }

    fragment float4 fragment_main(RasterizerData in [[stage_in]],
                                  constant float &time [[buffer(0)]]) {
        int mat = int(in.material + 0.5);
        float2 uv = in.uv;
        float3 col = in.color.rgb;
        float alpha = in.color.a;

        switch (mat) {
        case 1: { // dirt
            float n = hash21(floor(uv * 9.0));
            col *= 0.86 + 0.26 * n;
            float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
            if (edge < 0.05) col *= 0.78;
            break;
        }
        case 2: { // stone bricks
            float2 b = float2(uv.x * 2.0, uv.y * 2.0);
            b.x += floor(b.y) * 0.5;
            float2 f = fract(b);
            float mortar = max(step(f.x, 0.09), step(f.y, 0.13));
            col *= mix(1.0, 0.62, mortar);
            col *= 0.94 + 0.12 * hash21(floor(uv * 12.0));
            break;
        }
        case 3: { // rope
            float d = abs(uv.x - 0.5);
            if (d > 0.10) discard_fragment();
            col *= 0.8 + 0.35 * fract(uv.y * 16.0);
            col *= 1.0 - smoothstep(0.04, 0.10, d) * 0.5;
            break;
        }
        case 11: { // horizontal bar / pipe (hand-over-hand rope)
            float d = abs(uv.y - 0.5);
            if (d > 0.13) discard_fragment();
            col *= 0.82 + 0.30 * fract(uv.x * 8.0);          // grip bands along the run
            col *= 1.0 - smoothstep(0.05, 0.13, d) * 0.45;   // rounded shading
            break;
        }
        case 4: { // ladder
            float d = abs(uv.x - 0.5);
            bool rail = (d > 0.26 && d < 0.40);
            float rungY = fract(uv.y * 3.0 + 0.25);
            bool rung = (rungY < 0.18) && (d < 0.40);
            if (!rail && !rung) discard_fragment();
            col *= rail ? 1.0 : 0.85;
            break;
        }
        case 5: { // gold nugget
            float2 p = (uv - float2(0.5, 0.55)) * float2(1.0, 1.1);
            float d = length(p);
            if (d > 0.36) discard_fragment();
            col = float3(1.0, 0.82, 0.18);
            float shine = smoothstep(0.16, 0.0, length(p - float2(-0.11, -0.13)));
            col = mix(col, float3(1.0, 0.97, 0.75), shine);
            col *= 0.94 + 0.10 * sin(time * 4.0 + uv.x * 6.0);
            if (d > 0.30) col *= 0.7; // rim shading
            break;
        }
        case 6: { // player: orange jumpsuit, skin head
            float hd = length(uv - float2(0.5, 0.17));
            bool head = hd < 0.145;
            bool body = (uv.x > 0.30 && uv.x < 0.70) && (uv.y >= 0.30 && uv.y < 0.66);
            bool legs = (uv.y >= 0.66 && uv.y < 0.94) &&
                        ((uv.x > 0.34 && uv.x < 0.46) || (uv.x > 0.54 && uv.x < 0.66));
            if (!head && !body && !legs) discard_fragment();
            float3 c = float3(0.95, 0.52, 0.10);
            if (head) {
                c = float3(0.96, 0.80, 0.62);
                // eyes
                float e1 = length(uv - float2(0.44, 0.15));
                float e2 = length(uv - float2(0.56, 0.15));
                if (e1 < 0.022 || e2 < 0.022) c = float3(0.15, 0.10, 0.08);
            }
            if (legs) c *= 0.68;
            col = c * in.color.rgb;
            break;
        }
        case 7: { // guard: blue uniform, cap
            float hd = length(uv - float2(0.5, 0.24));
            bool head = hd < 0.125;
            bool brim = (uv.x > 0.26 && uv.x < 0.74) && (uv.y >= 0.10 && uv.y < 0.16);
            bool crown = (uv.x > 0.34 && uv.x < 0.66) && (uv.y >= 0.02 && uv.y < 0.10);
            bool body = (uv.x > 0.30 && uv.x < 0.70) && (uv.y >= 0.36 && uv.y < 0.68);
            bool legs = (uv.y >= 0.68 && uv.y < 0.94) &&
                        ((uv.x > 0.34 && uv.x < 0.46) || (uv.x > 0.54 && uv.x < 0.66));
            if (!head && !brim && !crown && !body && !legs) discard_fragment();
            float3 c = float3(0.22, 0.42, 0.88);
            if (head) c = float3(0.96, 0.80, 0.62);
            if (brim) c = float3(0.92, 0.92, 0.95);
            if (crown) c = float3(0.16, 0.30, 0.70);
            if (legs) c *= 0.68;
            col = c * in.color.rgb;
            break;
        }
        case 8: { // active exit portal
            float2 p = uv - 0.5;
            float d = length(p);
            if (d > 0.46) discard_fragment();
            float pulse = 0.6 + 0.4 * sin(time * 3.5);
            if (d < 0.27) {
                col = float3(0.03, 0.03, 0.05) + float3(0.55, 0.42, 0.10) * pulse * 0.35;
            } else {
                col = float3(1.0, 0.85, 0.25) * (0.55 + 0.45 * pulse);
            }
            break;
        }
        case 10: { // inactive exit: subtle dark hole
            float2 p = uv - 0.5;
            float d = length(p);
            if (d > 0.38) discard_fragment();
            col = float3(0.10, 0.09, 0.08) * (1.0 - d);
            break;
        }
        default:
            break; // flat tinted quad
        }

        return float4(col, alpha);
    }
    """
}