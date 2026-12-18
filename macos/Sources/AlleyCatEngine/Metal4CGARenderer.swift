// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import CoreGraphics
import Foundation
import Metal
import OSLog
import QuartzCore

public enum MetalRendererError: Error, LocalizedError {
    case metalUnavailable
    case libraryLoadFailed(String)
    case resourceCreationFailed(String)
    case invalidFrameSize

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            "Metal não está disponível nesta GPU."
        case .libraryLoadFailed(let msg):
            "Falha ao carregar shaders Metal: \(msg)"
        case .resourceCreationFailed(let msg):
            "Falha ao criar recurso Metal: \(msg)"
        case .invalidFrameSize:
            "Frame CGA deve ter exatamente 320x200 bytes."
        }
    }
}

private struct CGAUniforms {
    var outputSize: SIMD2<Float>
    var targetSize: SIMD2<Float>
    var displayMode: UInt32
    var timeSeconds: Float
    var _pad: SIMD2<Float> = .zero
}

/// Metal 4 (macOS 26/27) CGA renderer with automatic Metal 3 fallback.
/// Renders 320x200 indexed (0..15) IBM RGBI frames directly on GPU with 4:3 CRT scaling.
public final class Metal4CGARenderer: @unchecked Sendable {
    public let device: any MTLDevice
    public let usesMetal4: Bool

    private let logger = Logger(subsystem: "com.rasimoes21.alleycat", category: "Metal4")
    private let renderLock = NSLock()
    private let frameTexture: any MTLTexture
    private let pipelineState: any MTLRenderPipelineState

    private let maxInFlight = 3
    private var frameCounter: UInt64 = 0

    // Metal 4 path objects
    private let mtl4Queue: (any MTL4CommandQueue)?
    private let mtl4CommandBuffer: (any MTL4CommandBuffer)?
    private let mtl4Allocators: [any MTL4CommandAllocator]
    private let mtl4ArgumentTables: [any MTL4ArgumentTable]
    private let mtl4UniformBuffers: [any MTLBuffer]
    private let mtl4ResidencySet: (any MTLResidencySet)?
    private let mtl4SharedEvent: (any MTLSharedEvent)?
    private weak var registeredLayer: CAMetalLayer?

    // Metal 3 fallback path objects
    private let mtl3Queue: (any MTLCommandQueue)?
    private let mtl3Semaphore = DispatchSemaphore(value: 3)

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws {
        guard let device else {
            throw MetalRendererError.metalUnavailable
        }
        self.device = device

        let library = try Self.loadShaderLibrary(device: device)

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Uint,
            width: CGALayoutMath.nativeWidth,
            height: CGALayoutMath.nativeHeight,
            mipmapped: false
        )
        texDesc.usage = [.shaderRead]
        texDesc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: texDesc) else {
            throw MetalRendererError.resourceCreationFailed("frameTexture")
        }
        tex.label = "CGAIndexedFrame320x200"
        self.frameTexture = tex

        let useM4 = device.supportsFamily(.metal4)
        self.usesMetal4 = useM4

        if useM4,
           let queue4 = device.makeMTL4CommandQueue(),
           let cmdBuf4 = device.makeCommandBuffer(),
           let sharedEvent = device.makeSharedEvent() {
            let compilerDesc = MTL4CompilerDescriptor()
            compilerDesc.label = "AlleyCatMetal4Compiler"
            let compiler = try device.makeCompiler(descriptor: compilerDesc)

            let vsDesc = MTL4LibraryFunctionDescriptor()
            vsDesc.library = library
            vsDesc.name = "cgaVertex"

            let fsDesc = MTL4LibraryFunctionDescriptor()
            fsDesc.library = library
            fsDesc.name = "cgaFragment"

            let pipeDesc = MTL4RenderPipelineDescriptor()
            pipeDesc.label = "AlleyCatCGAPipeline4"
            pipeDesc.vertexFunctionDescriptor = vsDesc
            pipeDesc.fragmentFunctionDescriptor = fsDesc
            pipeDesc.colorAttachments[0].pixelFormat = .bgra8Unorm

            let pso = try compiler.makeRenderPipelineState(descriptor: pipeDesc)

            var allocs: [any MTL4CommandAllocator] = []
            var argTables: [any MTL4ArgumentTable] = []
            var ubufs: [any MTLBuffer] = []

            let resDesc = MTLResidencySetDescriptor()
            resDesc.label = "AlleyCatMetal4Residency"
            resDesc.initialCapacity = 8
            let resSet = try device.makeResidencySet(descriptor: resDesc)
            resSet.addAllocation(tex)

            for idx in 0..<maxInFlight {
                guard let alloc = device.makeCommandAllocator() else {
                    throw MetalRendererError.resourceCreationFailed("MTL4CommandAllocator[\(idx)]")
                }
                let argDesc = MTL4ArgumentTableDescriptor()
                argDesc.label = "CGAArgTable_\(idx)"
                argDesc.maxBufferBindCount = 1
                argDesc.maxTextureBindCount = 1
                let argTable = try device.makeArgumentTable(descriptor: argDesc)

                guard let ubuf = device.makeBuffer(length: MemoryLayout<CGAUniforms>.stride, options: .storageModeShared) else {
                    throw MetalRendererError.resourceCreationFailed("UniformBuffer[\(idx)]")
                }
                ubuf.label = "CGAUniforms_\(idx)"

                argTable.setAddress(ubuf.gpuAddress, index: 0)
                argTable.setTexture(tex.gpuResourceID, index: 0)
                resSet.addAllocation(ubuf)

                allocs.append(alloc)
                argTables.append(argTable)
                ubufs.append(ubuf)
            }

            resSet.commit()
            queue4.addResidencySet(resSet)

            self.pipelineState = pso
            self.mtl4Queue = queue4
            self.mtl4CommandBuffer = cmdBuf4
            self.mtl4Allocators = allocs
            self.mtl4ArgumentTables = argTables
            self.mtl4UniformBuffers = ubufs
            self.mtl4ResidencySet = resSet
            self.mtl4SharedEvent = sharedEvent
            self.mtl3Queue = nil
            logger.info("Initialized Metal 4 renderer on \(device.name, privacy: .public)")
        } else {
            guard let queue3 = device.makeCommandQueue(),
                  let vs = library.makeFunction(name: "cgaVertex"),
                  let fs = library.makeFunction(name: "cgaFragment") else {
                throw MetalRendererError.resourceCreationFailed("Metal 3 fallback queue/functions")
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.label = "AlleyCatCGAPipeline3"
            desc.vertexFunction = vs
            desc.fragmentFunction = fs
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm

            self.pipelineState = try device.makeRenderPipelineState(descriptor: desc)
            self.mtl4Queue = nil
            self.mtl4CommandBuffer = nil
            self.mtl4Allocators = []
            self.mtl4ArgumentTables = []
            self.mtl4UniformBuffers = []
            self.mtl4ResidencySet = nil
            self.mtl4SharedEvent = nil
            self.mtl3Queue = queue3
            logger.info("Initialized Metal 3 fallback renderer on \(device.name, privacy: .public)")
        }
    }

    private static func loadShaderLibrary(device: any MTLDevice) throws -> any MTLLibrary {
        if let mainURL = Bundle.main.url(forResource: "default", withExtension: "metallib"),
           let lib = try? device.makeLibrary(URL: mainURL) {
            return lib
        }
        if let lib = try? device.makeDefaultLibrary(bundle: Bundle.module) {
            return lib
        }
        if let metalURL = Bundle.module.url(forResource: "CGAShaders", withExtension: "metal") {
            let source = try String(contentsOf: metalURL, encoding: .utf8)
            return try device.makeLibrary(source: source, options: nil)
        }
        throw MetalRendererError.libraryLoadFailed("default.metallib and CGAShaders.metal not found")
    }

    public func uploadIndexedFrame(_ indexed320x200: UnsafePointer<UInt8>) {
        let region = MTLRegionMake2D(0, 0, CGALayoutMath.nativeWidth, CGALayoutMath.nativeHeight)
        frameTexture.replace(
            region: region,
            mipmapLevel: 0,
            withBytes: indexed320x200,
            bytesPerRow: CGALayoutMath.nativeWidth
        )
    }

    public func render(
        to layer: CAMetalLayer,
        indexedFrame: UnsafePointer<UInt8>,
        displayMode: CGADisplayMode,
        timeSeconds: Float
    ) {
        renderLock.lock()
        defer { renderLock.unlock() }

        let drawableSize = layer.drawableSize
        guard drawableSize.width >= 1, drawableSize.height >= 1 else { return }

        if usesMetal4, let queue4 = mtl4Queue {
            if registeredLayer !== layer {
                if let prev = registeredLayer {
                    queue4.removeResidencySet(prev.residencySet)
                }
                queue4.addResidencySet(layer.residencySet)
                registeredLayer = layer
            }
        }

        guard let drawable = layer.nextDrawable() else { return }
        uploadIndexedFrame(indexedFrame)

        let targetRect = CGALayoutMath.aspectRect(containerSize: drawableSize, mode: displayMode)
        let uniforms = CGAUniforms(
            outputSize: SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height)),
            targetSize: SIMD2<Float>(Float(targetRect.width), Float(targetRect.height)),
            displayMode: displayMode.rawValue,
            timeSeconds: timeSeconds
        )

        if usesMetal4 {
            renderMetal4(
                targetTexture: drawable.texture,
                drawable: drawable,
                layerResidency: layer.residencySet,
                targetRect: targetRect,
                uniforms: uniforms
            )
        } else {
            renderMetal3(
                targetTexture: drawable.texture,
                drawable: drawable,
                targetRect: targetRect,
                uniforms: uniforms
            )
        }
    }

    /// Renders a 320x200 indexed CGA frame through the live GPU pipeline into an offscreen BGRA8 buffer.
    public func renderOffscreenBGRA(
        indexedFrame: [UInt8],
        outputWidth: Int,
        outputHeight: Int,
        displayMode: CGADisplayMode,
        timeSeconds: Float = 0
    ) throws -> [UInt8] {
        guard indexedFrame.count == CGALayoutMath.nativeWidth * CGALayoutMath.nativeHeight else {
            throw MetalRendererError.invalidFrameSize
        }

        renderLock.lock()
        defer { renderLock.unlock() }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: outputWidth,
            height: outputHeight,
            mipmapped: false
        )
        desc.usage = [.renderTarget]
        desc.storageMode = .shared
        guard let target = device.makeTexture(descriptor: desc) else {
            throw MetalRendererError.resourceCreationFailed("offscreenTarget")
        }

        indexedFrame.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                uploadIndexedFrame(base)
            }
        }

        let drawableSize = CGSize(width: outputWidth, height: outputHeight)
        let targetRect = CGALayoutMath.aspectRect(containerSize: drawableSize, mode: displayMode)
        let uniforms = CGAUniforms(
            outputSize: SIMD2<Float>(Float(outputWidth), Float(outputHeight)),
            targetSize: SIMD2<Float>(Float(targetRect.width), Float(targetRect.height)),
            displayMode: displayMode.rawValue,
            timeSeconds: timeSeconds
        )

        if usesMetal4, let queue4 = mtl4Queue, let event = mtl4SharedEvent {
            let tempResDesc = MTLResidencySetDescriptor()
            tempResDesc.initialCapacity = 1
            let tempRes = try device.makeResidencySet(descriptor: tempResDesc)
            tempRes.addAllocation(target)
            tempRes.commit()
            queue4.addResidencySet(tempRes)

            let targetSignal = renderMetal4(
                targetTexture: target,
                drawable: nil,
                layerResidency: tempRes,
                targetRect: targetRect,
                uniforms: uniforms
            )
            _ = event.wait(untilSignaledValue: targetSignal, timeoutMS: 2000)
            queue4.removeResidencySet(tempRes)
        } else {
            renderMetal3(
                targetTexture: target,
                drawable: nil,
                targetRect: targetRect,
                uniforms: uniforms
            )
        }

        var bgra = [UInt8](repeating: 0, count: outputWidth * outputHeight * 4)
        let bytesPerRow = outputWidth * 4
        bgra.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                target.getBytes(
                    base,
                    bytesPerRow: bytesPerRow,
                    from: MTLRegionMake2D(0, 0, outputWidth, outputHeight),
                    mipmapLevel: 0
                )
            }
        }
        return bgra
    }

    @discardableResult
    private func renderMetal4(
        targetTexture: any MTLTexture,
        drawable: (any CAMetalDrawable)?,
        layerResidency: any MTLResidencySet,
        targetRect: CGRect,
        uniforms: CGAUniforms
    ) -> UInt64 {
        guard let queue4 = mtl4Queue,
              let cmdBuf = mtl4CommandBuffer,
              let sharedEvent = mtl4SharedEvent,
              let resSet = mtl4ResidencySet else {
            return frameCounter
        }

        frameCounter &+= 1
        let signalValue = frameCounter
        if signalValue > UInt64(maxInFlight) {
            _ = sharedEvent.wait(untilSignaledValue: signalValue - UInt64(maxInFlight), timeoutMS: 1000)
        }

        let slot = Int((signalValue - 1) % UInt64(maxInFlight))
        let allocator = mtl4Allocators[slot]
        let argTable = mtl4ArgumentTables[slot]
        let ubuf = mtl4UniformBuffers[slot]

        allocator.reset()
        ubuf.contents().storeBytes(of: uniforms, as: CGAUniforms.self)

        if let drawable {
            queue4.waitForDrawable(drawable)
        }

        cmdBuf.beginCommandBuffer(allocator: allocator)
        cmdBuf.useResidencySets([resSet, layerResidency])

        let rpd = MTL4RenderPassDescriptor()
        rpd.colorAttachments[0].texture = targetTexture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd, options: []) {
            enc.setRenderPipelineState(pipelineState)
            enc.setViewport(MTLViewport(
                originX: targetRect.origin.x,
                originY: targetRect.origin.y,
                width: targetRect.size.width,
                height: targetRect.size.height,
                znear: 0,
                zfar: 1
            ))
            enc.setArgumentTable(argTable, stages: [.vertex, .fragment])
            enc.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        cmdBuf.endCommandBuffer()
        queue4.commit([cmdBuf])

        if let drawable {
            queue4.signalDrawable(drawable)
            drawable.present()
        }
        queue4.signalEvent(sharedEvent, value: signalValue)
        return signalValue
    }

    private func renderMetal3(
        targetTexture: any MTLTexture,
        drawable: (any CAMetalDrawable)?,
        targetRect: CGRect,
        uniforms: CGAUniforms
    ) {
        guard let queue3 = mtl3Queue else { return }
        _ = mtl3Semaphore.wait(timeout: .now() + .seconds(1))

        guard let cmdBuf = queue3.makeCommandBuffer() else {
            mtl3Semaphore.signal()
            return
        }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = targetTexture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) {
            var u = uniforms
            enc.setRenderPipelineState(pipelineState)
            enc.setViewport(MTLViewport(
                originX: targetRect.origin.x,
                originY: targetRect.origin.y,
                width: targetRect.size.width,
                height: targetRect.size.height,
                znear: 0,
                zfar: 1
            ))
            enc.setFragmentBytes(&u, length: MemoryLayout<CGAUniforms>.stride, index: 0)
            enc.setFragmentTexture(frameTexture, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        if let drawable {
            cmdBuf.present(drawable)
        }
        let sem = mtl3Semaphore
        cmdBuf.addCompletedHandler { _ in
            sem.signal()
        }
        cmdBuf.commit()
        if drawable == nil {
            cmdBuf.waitUntilCompleted()
        }
    }
}
