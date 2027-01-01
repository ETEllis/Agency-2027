import Foundation
import Metal
import Testing
import ImageIO
import UniformTypeIdentifiers
@testable import Agency

@Test @MainActor func everyOfficeViewHasItsOwnStableArtworkAndCrop() throws {
    #expect(Set(OfficeWindow.allCases.map { $0.artwork(portrait: false, dark: false) }).count == 7)
    for view in OfficeWindow.allCases where view != .observatory {
        for portrait in [true, false] {
            let image = try #require(OfficeArtwork.read(view.artwork(portrait: portrait, dark: false)))
            #expect(min(image.width, image.height) >= 750)
            for size in [CGSize(width: 390, height: 844), CGSize(width: 1180, height: 780),
                         CGSize(width: 820, height: 1100), CGSize(width: 1240, height: 432)] {
                let camera = JourneyCamera(size: size, photo: image, scene: view.sceneID(portrait: portrait),
                                           focus: view.focalPoint, dark: false)
                let left = camera.center.x - 0.5 / camera.scale.x
                let right = camera.center.x + 0.5 / camera.scale.x
                #expect(left > 0.018 && right < 0.982)
                #expect(camera.center.y - 0.5 / camera.scale.y > 0.014)
                #expect(camera.center.y + 0.5 / camera.scale.y < 0.986)
                #expect(left <= Float(view.focalPoint) && Float(view.focalPoint) <= right)
            }
        }
    }
}

@Test @MainActor func sceneryRendersStillFramesAndChangesWithTimeAndViewpoint() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let renderer = try JourneyRenderer(device: device)
    let w = 800, h = 510
    let target = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    target.storageMode = .shared
    target.usage = .renderTarget
    let output = try #require(device.makeTexture(descriptor: target))
    target.pixelFormat = .depth32Float
    target.storageMode = .private
    let pass = MTLRenderPassDescriptor()
    let depth = try #require(device.makeTexture(descriptor: target))
    pass.depthAttachment.texture = depth
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    pass.colorAttachments[0].texture = output
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColorMake(1,0,1,0)
    pass.colorAttachments[0].storeAction = .store
    for view in OfficeWindow.allCases where view != .observatory {
        let image = try #require(OfficeArtwork.read(view.artwork(portrait: false, dark: false)))
        let tex = try #require(renderer.texture(image))
        let camera = JourneyCamera(size: CGSize(width: w, height: h), photo: image,
                                   scene: view.sceneID(portrait: false), focus: view.focalPoint, dark: false)
        func frame(_ time: Float, _ eye: SIMD2<Float>) throws -> Data {
            var c = camera
            c.time = time
            c.eye = eye
            let command = try #require(renderer.frame(texture: tex, camera: c, pass: pass))
            command.commit()
            command.waitUntilCompleted()
            try #require(command.status == .completed)
            var data = Data(count: w*h*4)
            data.withUnsafeMutableBytes {
                output.getBytes($0.baseAddress!, bytesPerRow: w*4,
                                from: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0)
            }
            let covered = stride(from: 3, to: data.count, by: 4).allSatisfy { data[$0] == 255 }
            #expect(covered, "Edges of \(view.name) must not reveal empty pixels")
            return data
        }
        let first = try frame(0, .zero)
        let again = try frame(0, .zero)
        let elapsed = try frame(3.7, .zero)
        let moved = try frame(3.7, SIMD2(1,-1))
        #expect(first == again)
        #expect(first != elapsed)
        #expect(elapsed != moved)
        if let folder = ProcessInfo.processInfo.environment["AGENCY_SCENE_CHECK_DIR"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(view.rawValue + ".png")
            let data = try #require(CGDataProvider(data: first as CFData))
            let pixels = try #require(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
            let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(file, pixels, nil)
            #expect(CGImageDestinationFinalize(file))
        }
    }
}
