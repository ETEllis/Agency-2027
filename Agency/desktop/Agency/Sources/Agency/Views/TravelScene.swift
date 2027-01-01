import SwiftUI
import MetalKit
import Combine

/// A single GPU surface lives behind the desk. The timebase pauses at rest,
/// so changing tabs or putting the iPad to sleep never skips the camera ahead.
struct TravelScene: View {
    let view: OfficeWindow
    let portrait: Bool
    let eye: CGSize
    @Environment(\.studioInk) private var ink
    @Environment(\.scenePhase) private var phase
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(OfficeWindow.pauseKey) private var paused = false
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var animate: Bool { !reduced && !saving && !paused && active && phase == .active }

    var body: some View {
        let name = view.artwork(portrait: portrait, dark: ink.dark)
        if let photo = OfficeArtwork.read(name) {
            GeometryReader { box in
                let size = box.size
                if let engine = JourneyRenderer.shared {
                    JourneySurface(renderer: engine, photo: photo, name: name, scene: view.sceneID(portrait: portrait),
                                   focus: view.focalPoint, eye: eye, size: size, moving: animate, dark: ink.dark)
                } else {
                    Image(decorative: photo, scale: 1).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height).clipped()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: RunLoop.main)) { _ in saving = ProcessInfo.processInfo.isLowPowerModeEnabled }
        } else {
            ObservatoryWall()
        }
    }
}

private struct JourneySurface {
    let renderer: JourneyRenderer
    let photo: CGImage
    let name: String
    let scene: Int
    let focus: CGFloat
    let eye, size: CGSize
    let moving, dark: Bool
}

#if os(iOS)
extension JourneySurface: UIViewRepresentable {
    func makeUIView(context: Context) -> JourneyView { JourneyView(renderer) }
    func updateUIView(_ view: JourneyView, context: Context) { view.update(self) }
}
#else
extension JourneySurface: NSViewRepresentable {
    func makeNSView(context: Context) -> JourneyView { JourneyView(renderer) }
    func updateNSView(_ view: JourneyView, context: Context) { view.update(self) }
}
#endif

@MainActor private final class JourneyView: MTKView {
    private let renderer: JourneyRenderer
    private var name = ""
    private var photo: MTLTexture?
    private var parameters = JourneyCamera()
    private var clock = OrbitClock()
    private var moving = false

    init(_ renderer: JourneyRenderer) {
        self.renderer = renderer
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        isPaused = true
        enableSetNeedsDisplay = false
        autoResizeDrawable = false
        preferredFramesPerSecond = 24
    }
    required init(coder: NSCoder) { fatalError("JourneyView is code only") }

    func update(_ scene: JourneySurface) {
        guard scene.size.width > 0, scene.size.height > 0 else { return }
        let scale = min(2, 1920 / max(scene.size.width, scene.size.height))
        let pixels = CGSize(width: max(1, round(scene.size.width * scale)),
                            height: max(1, round(scene.size.height * scale)))
        if drawableSize != pixels { drawableSize = pixels }
        if name != scene.name {
            photo = renderer.texture(scene.photo)
            if photo != nil { name = scene.name }
        }
        parameters = JourneyCamera(size: pixels, photo: scene.photo, scene: scene.scene,
                                   focus: scene.focus, dark: scene.dark)
        if scene.moving { parameters.eye = SIMD2(Float(scene.eye.width), Float(scene.eye.height)) }
        moving = scene.moving
        syncClock()
        if isPaused { draw() }
    }

    private func syncClock() {
        let run = moving && window != nil
        clock.setRunning(run, at: ProcessInfo.processInfo.systemUptime)
        isPaused = !run
    }

    #if os(iOS)
    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncClock()
        if window != nil && isPaused { draw() }
    }
    #else
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncClock()
        if window != nil && isPaused { draw() }
    }
    #endif

    override func draw(_ rect: CGRect) {
        guard let photo, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
        parameters.time = Float(clock.elapsed(at: ProcessInfo.processInfo.systemUptime))
        guard let command = renderer.frame(texture: photo, camera: parameters, pass: pass) else { return }
        command.present(drawable)
        command.commit()
    }
}

/// The camera always has a little extra picture outside its frustum. The
/// portrait crop follows the landmark, retaining the original Coast art.
struct JourneyCamera {
    var scale = SIMD2<Float>(repeating: 1)
    var center = SIMD2<Float>(repeating: 0.5)
    var eye = SIMD2<Float>.zero
    var time: Float = 0
    var scene: Int32 = 0
    var night: Float = 0

    init() {}
    init(size: CGSize, photo: CGImage, scene: Int, focus: CGFloat, dark: Bool) {
        self.scene = Int32(scene)
        night = dark && scene > 3 ? 1 : 0
        let ratio = CGFloat(photo.width) * size.height / (CGFloat(photo.height) * size.width)
        scale = SIMD2(Float(max(1, ratio)), Float(max(1, 1 / ratio))) * 1.055
        let lower = 0.5 / scale.x + 0.021
        center.x = min(1 - lower, max(lower, Float(focus)))
        center.y = scene == 2 ? 0.229 + 0.271 * 1.055 / scale.y : 0.5
    }
}

@MainActor final class JourneyRenderer {
    static let shared = MTLCreateSystemDefaultDevice().flatMap { try? JourneyRenderer(device: $0) }
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let solid, air: MTLRenderPipelineState
    private let depth, transparent: MTLDepthStencilState
    private let mesh: MTLBuffer
    private let count: Int
    enum ResourceError: Error { case unsupported }

    init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw ResourceError.unsupported }
        self.queue = queue
        let library = try device.makeLibrary(source: JourneyShader.source, options: nil)
        func pipeline(_ name: String, blend: Bool) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = library.makeFunction(name: name + "Vertex")
            p.fragmentFunction = library.makeFunction(name: name + "Pixel")
            p.depthAttachmentPixelFormat = .depth32Float
            let output = p.colorAttachments[0]!
            output.pixelFormat = .bgra8Unorm
            if blend {
                output.isBlendingEnabled = true
                output.sourceRGBBlendFactor = .sourceAlpha
                output.destinationRGBBlendFactor = .oneMinusSourceAlpha
                output.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: p)
        }
        solid = try pipeline("world", blend: false)
        air = try pipeline("air", blend: true)
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .lessEqual
        d.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: d) else { throw ResourceError.unsupported }
        self.depth = depth
        d.isDepthWriteEnabled = false
        guard let transparent = device.makeDepthStencilState(descriptor: d) else { throw ResourceError.unsupported }
        self.transparent = transparent

        var indices = [UInt16]()
        for y in 0..<160 {
            for x in 0..<240 {
                let a = UInt16(y * 241 + x)
                indices.append(contentsOf: [a, a+1, a+241, a+241, a+1, a+242])
            }
        }
        count = indices.count
        guard let buffer = device.makeBuffer(bytes: indices, length: count * 2) else { throw ResourceError.unsupported }
        mesh = buffer
    }

    func texture(_ image: CGImage) -> MTLTexture? {
        // JPEGs can arrive as 24-bit RGB with embedded profiles. Normalize
        // once, in sRGB, before upload. No conversion occurs in the draw loop.
        let w = image.width, h = image.height
        let target = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
            width: w, height: h, mipmapped: false)
        target.usage = .shaderRead
        target.storageMode = .shared
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data, let result = device.makeTexture(descriptor: target) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        result.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                       withBytes: pixels, bytesPerRow: w * 4)
        return result
    }

    func frame(texture: MTLTexture, camera: JourneyCamera, pass: MTLRenderPassDescriptor) -> MTLCommandBuffer? {
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var data = camera
        encoder.setVertexBytes(&data, length: MemoryLayout<JourneyCamera>.stride, index: 0)
        encoder.setFragmentBytes(&data, length: MemoryLayout<JourneyCamera>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setRenderPipelineState(solid)
        encoder.setDepthStencilState(depth)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint16,
                                      indexBuffer: mesh, indexBufferOffset: 0)
        if camera.scene >= 4 {
            encoder.setRenderPipelineState(air)
            encoder.setDepthStencilState(transparent)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                                   instanceCount: camera.scene == 6 ? 14 : 136)
        }
        encoder.endEncoding()
        return command
    }
}
