import AppKit
import Metal
import ModelIO
import SceneKit
import SceneKit.ModelIO
import Testing
import TamuCore
@testable import TamuCode

/// A box, two units by one by half, written in the format the file name asks for. Model I/O writes every
/// format of the first version but USDZ, which SceneKit writes.
private func writeBox(to url: URL) throws {
    if url.pathExtension == "usdz" {
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: SCNBox(width: 2, height: 1, length: 0.5, chamferRadius: 0)))
        try #require(scene.write(to: url, options: nil, delegate: nil, progressHandler: nil))
        return
    }
    let mesh = MDLMesh(boxWithExtent: [2, 1, 0.5], segments: [1, 1, 1], inwardNormals: false, geometryType: .triangles, allocator: nil)
    let asset = MDLAsset()
    asset.add(mesh)
    try #require(MDLAsset.canExportFileExtension(url.pathExtension), "\(url.pathExtension)")
    try asset.export(to: url)
}

/// The extent of the model as it stands in the scene, along its longest side, and its center
@MainActor
private func placement(of scene: SCNScene) -> (extent: Float, center: simd_float3) {
    var low = simd_float3(repeating: .infinity), high = simd_float3(repeating: -.infinity)
    scene.rootNode.enumerateHierarchy { node, _ in
        guard node.geometry != nil else { return }
        let (a, b) = node.boundingBox
        for x in [a.x, b.x] {
            for y in [a.y, b.y] {
                for z in [a.z, b.z] {
                    let corner = node.simdConvertPosition(simd_float3(Float(x), Float(y), Float(z)), to: nil)
                    low = simd_min(low, corner)
                    high = simd_max(high, corner)
                }
            }
        }
    }
    return (simd_reduce_max(high - low), (low + high) / 2)
}

/// Draws the viewer's scene off screen, from its camera, and counts the sampled pixels that differ from the
/// corner (the background). No window is involved.
@MainActor
private func drawnPixels(_ viewer: ModelViewer) throws -> Int {
    let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    let scene: SCNScene = try #require(viewer.scene)
    renderer.scene = scene
    renderer.pointOfView = viewer.pointOfView
    renderer.autoenablesDefaultLighting = true
    let image = renderer.snapshot(atTime: 0, with: CGSize(width: 160, height: 160), antialiasingMode: .none)
    let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    let corner = try #require(bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.deviceRGB))
    var count = 0
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            let difference = abs(color.redComponent - corner.redComponent) + abs(color.greenComponent - corner.greenComponent)
                + abs(color.blueComponent - corner.blueComponent)
            if difference > 0.05 { count += 1 }
        }
    }
    return count
}

/// These read real files with SceneKit off the main thread, so they wait on the clock
@MainActor
@Suite struct ModelViewerTests {
    /// Waits until the viewer has loaded its file or given up
    private func loaded(_ viewer: ModelViewer) async throws {
        try await settle { viewer.state != .loading }
    }

    @Test func everyFormatOfTheFirstVersionIsReadCenteredAndDrawn() async throws {
        let dir = try TempDir()
        for format in ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply", "abc"] {
            let file = dir.path("box." + format)
            try writeBox(to: file)
            let viewer = ModelViewer(file: file, language: .en)
            #expect(viewer.state == .loading, "\(format)")
            try await loaded(viewer)
            guard case .shown(let geometries) = viewer.state else {
                Issue.record("\(format) was not shown: \(viewer.state)")
                continue
            }
            #expect(geometries > 0, "\(format)")
            // Whatever its size and place in the file, the model stands at the origin, two units across.
            // (An Alembic file written by Model I/O arrives collapsed to a point; see `ModelLoader`.)
            let placed = placement(of: try #require(viewer.scene))
            #expect(abs(placed.extent - ModelLoader.normalizedExtent) < 0.01, "\(format): \(placed.extent)")
            #expect(simd_length(placed.center) < 0.01, "\(format): \(placed.center)")
            #expect(try drawnPixels(viewer) > 50, "\(format)")
            viewer.close()
        }
    }

    /// A file with bare positions and faces (no normals, no material) is common: hand-written OBJ, scans
    @Test func aBareModelOfAnySizeIsBroughtToTheSameSizeAndDrawn() async throws {
        let dir = try TempDir()
        // A triangle a thousand units across, far from the origin
        let file = try dir.file("big.obj", "v 5000 5000 5000\nv 6000 5000 5000\nv 5000 5400 5000\nf 1 2 3\n")
        let viewer = ModelViewer(file: file, language: .en)
        try await loaded(viewer)
        let placed = placement(of: try #require(viewer.scene))
        #expect(abs(placed.extent - 2) < 0.01)
        #expect(simd_length(placed.center) < 0.01)
        // A thin triangle covers few of the sampled points; what matters is that it is there at all
        #expect(try drawnPixels(viewer) > 5)
    }

    /// The repair is for the one case that was seen. A node scaled very small, or flattened along an axis,
    /// keeps the transform its file gave it.
    @Test func onlyATransformThatIsAllZeroCountsAsCollapsed() {
        #expect(ModelLoader.isAllZero(simd_float4x4()))
        #expect(!ModelLoader.isAllZero(matrix_identity_float4x4))
        #expect(!ModelLoader.isAllZero(simd_float4x4(diagonal: [0.0001, 0.0001, 0.0001, 1]))) // determinant 1e-12
        #expect(!ModelLoader.isAllZero(simd_float4x4(diagonal: [1, 0, 1, 1]))) // flattened: determinant 0
        var moved = simd_float4x4()
        moved.columns.3 = [3, 0, 0, 1]
        #expect(!ModelLoader.isAllZero(moved))
    }

    @Test func aNodeScaledVerySmallOrFlatKeepsItsTransform() async throws {
        let dir = try TempDir()
        // A quad under a node that is tiny, next to one under a node flattened along y
        let file = try dir.file("scaled.usda", """
            #usda 1.0
            ( defaultPrim = "Root" )
            def Xform "Root"
            {
                def Xform "Tiny"
                {
                    float3 xformOp:scale = (0.0001, 0.0001, 0.0001)
                    uniform token[] xformOpOrder = ["xformOp:scale"]
                    def Mesh "Quad"
                    {
                        int[] faceVertexCounts = [4]
                        int[] faceVertexIndices = [0, 1, 2, 3]
                        point3f[] points = [(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)]
                    }
                }
                def Xform "Flat"
                {
                    float3 xformOp:scale = (1, 0, 1)
                    uniform token[] xformOpOrder = ["xformOp:scale"]
                    def Mesh "Quad"
                    {
                        int[] faceVertexCounts = [4]
                        int[] faceVertexIndices = [0, 1, 2, 3]
                        point3f[] points = [(-1, 0, -1), (1, 0, -1), (1, 0, 1), (-1, 0, 1)]
                    }
                }
            }

            """)
        let viewer = ModelViewer(file: file, language: .en)
        try await loaded(viewer)
        // The diagonal of each node's transform, as it stands after loading
        var diagonals: [String: simd_float4] = [:]
        try #require(viewer.scene).rootNode.enumerateHierarchy { node, _ in
            guard let name = node.name, ["Tiny", "Flat"].contains(name) else { return }
            let m = node.simdTransform
            diagonals[name] = [m.columns.0.x, m.columns.1.y, m.columns.2.z, m.columns.3.w]
        }
        #expect(simd_distance(try #require(diagonals["Tiny"]), [0.0001, 0.0001, 0.0001, 1]) < 1e-6, "\(diagonals)")
        #expect(simd_distance(try #require(diagonals["Flat"]), [1, 0, 1, 1]) < 1e-6, "\(diagonals)")
    }

    @Test func theTextureNextToAnOBJFileIsUsed() async throws {
        let dir = try TempDir()
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try dir.file("tex.png", try #require(image?.representation(using: .png, properties: [:])))
        try dir.file("quad.mtl", "newmtl m\nKd 1 1 1\nmap_Kd tex.png\n")
        let file = try dir.file("quad.obj", """
            mtllib quad.mtl
            v -1 -1 0
            v 1 -1 0
            v 1 1 0
            v -1 1 0
            vt 0 0
            vt 1 0
            vt 1 1
            vt 0 1
            vn 0 0 1
            usemtl m
            f 1/1/1 2/2/1 3/3/1 4/4/1

            """)
        let viewer = ModelViewer(file: file, language: .en)
        try await loaded(viewer)
        var textured = false
        try #require(viewer.scene).rootNode.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] where material.diffuse.contents != nil && !(material.diffuse.contents is NSColor) {
                textured = true
            }
        }
        #expect(textured)
    }

    @Test func aFileThatIsNotAModelSaysSoInTheUsersLanguage() async throws {
        let dir = try TempDir()
        for (file, language) in [(try dir.file("empty.obj", "# nothing here\n"), AppLanguage.en),
                                 (try dir.file("broken.usdz", "not a model"), .ja), (dir.path("missing.stl"), .en)] {
            let viewer = ModelViewer(file: file, language: language)
            try await loaded(viewer)
            #expect(viewer.state == .failed(.unreadable), "\(file.lastPathComponent)")
            #expect(viewer.scene == nil)
            let label = viewer.view.subviews.first?.subviews.first as? NSTextField
            #expect(label?.stringValue == L10n.string(.unreadableFile, language), "\(file.lastPathComponent)")
        }
    }

    @Test func aFileOverTheLimitIsNotRead() throws {
        let dir = try TempDir()
        let file = dir.path("huge.stl")
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(ModelLoader.maxFileSize) + 1) // a sparse file: no data is written
        try handle.close()
        guard case .failure(.tooLarge) = ModelLoader.load(file) else {
            Issue.record("a file over the limit was read")
            return
        }
    }

    /// The file is read off the main thread; a viewer that was discarded meanwhile must not come to life
    @Test func aModelThatArrivesAfterTheViewerWasClosedIsDropped() async throws {
        let dir = try TempDir()
        let file = dir.path("box.obj")
        try writeBox(to: file)
        let gate = Gate<Result<LoadedModel, ModelLoader.Failure>>()
        let viewer = ModelViewer(file: file, language: .en) { _ in await gate.wait() }
        try await drain { gate.arrivals == 1 }
        viewer.close()
        gate.release(0, ModelLoader.load(file))
        await drain()
        #expect(viewer.state == .loading)
        #expect(viewer.scene == nil)
    }

    // MARK: - Handling

    private func shownBox() async throws -> ModelViewer {
        let dir = try TempDir()
        let file = dir.path("box.obj")
        try writeBox(to: file)
        let viewer = ModelViewer(file: file, language: .en)
        try await loaded(viewer)
        return viewer
    }

    @Test func theCameraOfTheViewIsTheOrbitCamera() async throws {
        let viewer = try await shownBox()
        #expect(viewer.camera == OrbitCamera())
        #expect(simd_distance(viewer.pointOfView.simdPosition, OrbitCamera().position) < 0.001)

        viewer.turn(dx: 80, dy: -30)
        viewer.move(dx: 20, dy: 10)
        var expected = OrbitCamera()
        expected.turn(dx: 80, dy: -30)
        expected.move(dx: 20, dy: 10)
        #expect(viewer.camera == expected)
        #expect(simd_distance(viewer.pointOfView.simdPosition, expected.position) < 0.001)
        #expect(simd_distance(viewer.pointOfView.simdOrientation.vector, expected.orientation.vector) < 0.001)
        // The model is still in the picture, seen from the new place
        #expect(try drawnPixels(viewer) > 50)

        viewer.resetCamera()
        #expect(viewer.camera == OrbitCamera())
    }

    @Test func aPinchZoomsFromWhereItBegan() async throws {
        let viewer = try await shownBox()
        viewer.pinch(magnification: 1) // fingers twice as far apart
        #expect(viewer.camera.distance == OrbitCamera.homeDistance / 2)
        viewer.pinch(magnification: 0.5) // the same pinch, eased back: still measured from its start
        #expect(abs(viewer.camera.distance - OrbitCamera.homeDistance / 1.5) < 0.001)
        viewer.pinch(magnification: -5) // closed further than a pinch can go
        #expect(viewer.camera.distance == OrbitCamera.distanceRange.upperBound)
    }

    /// The trackpad and the mouse wheel both arrive as scroll events
    @Test func aTrackpadScrollMovesTheModelAndAMouseWheelZooms() async throws {
        let viewer = try await shownBox()
        viewer.scrolled(deltaX: 30, deltaY: 0, precise: true)
        #expect(viewer.camera.distance == OrbitCamera.homeDistance)
        #expect(viewer.camera.target != .zero)
        var expected = OrbitCamera()
        expected.move(dx: 30, dy: 0)
        #expect(viewer.camera == expected)

        viewer.resetCamera()
        viewer.scrolled(deltaX: 0, deltaY: 4, precise: false)
        #expect(viewer.camera.target == .zero)
        #expect(abs(viewer.camera.distance - OrbitCamera.homeDistance * 0.8) < 0.001)
    }
}
