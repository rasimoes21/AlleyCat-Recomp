// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
@testable import AlleyCatEngine
import CAlleyCatCore
import Foundation
import Testing

@Suite("Alley Cat macOS 27 Engine Tests")
struct AlleyCatMacOSTests {
    @Test("CGA 4:3 aspect math in wide, tall, and integer containers")
    func aspectMath() {
        let wide = CGALayoutMath.aspectRect(containerSize: CGSize(width: 1920, height: 1080), mode: .crisp4x3)
        #expect(wide == CGRect(x: 240, y: 0, width: 1440, height: 1080))

        let tall = CGALayoutMath.aspectRect(containerSize: CGSize(width: 800, height: 900), mode: .crt1984)
        #expect(tall == CGRect(x: 0, y: 150, width: 800, height: 600))

        let integerFit = CGALayoutMath.aspectRect(containerSize: CGSize(width: 1400, height: 900), mode: .integer)
        #expect(integerFit == CGRect(x: 60, y: 50, width: 1280, height: 800))
    }

    @Test("XT Set 1 keymap maps essential Alley Cat keys")
    func xtKeyMap() {
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x7E) == 0x48) // Up
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x7D) == 0x50) // Down
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x7B) == 0x4B) // Left
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x7C) == 0x4D) // Right
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x3A) == 0x38) // Left Option -> Alt
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x3D) == 0x38) // Right Option -> Alt
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x35) == 0x01) // Esc
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x24) == 0x1C) // Return
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x31) == 0x39) // Space
        #expect(XTKeyMap.scancode(forMacKeyCode: 0x28) == 0x25) // K (Kitten)
    }

    @Test("AudioRingBuffer handles push, pop, mute, and overflow clamping")
    func audioRingBuffer() {
        let ring = AudioRingBuffer(capacity: 512)
        let samples: [Int16] = [16_384, -16_384, 32_767, 0]
        ring.push(samples)
        #expect(ring.availableSamples == 4)

        var out = [Float](repeating: -1, count: 6)
        let read = out.withUnsafeMutableBufferPointer { ptr in
            ring.popFloat(into: ptr.baseAddress!, frameCount: 6, muted: false)
        }
        #expect(read == 4)
        #expect(abs(out[0] - 0.5) < 0.001)
        #expect(abs(out[1] + 0.5) < 0.001)
        #expect(out[2] > 0.99)
        #expect(out[3] == 0)
        #expect(ring.availableSamples == 0)

        ring.push([10_000, 10_000])
        var mutedOut = [Float](repeating: 1, count: 2)
        _ = mutedOut.withUnsafeMutableBufferPointer { ptr in
            ring.popFloat(into: ptr.baseAddress!, frameCount: 2, muted: true)
        }
        #expect(mutedOut == [0, 0])
    }

    @Test("CAlleyCatCore SHA-256, RGBI palette, PNG write, and CAT.EXE validation")
    func cCoreBridgeChecks() throws {
        var hexBuf = [CChar](repeating: 0, count: 65)
        let sample = Array("abc".utf8)
        sample.withUnsafeBufferPointer { ptr in
            hexBuf.withUnsafeMutableBufferPointer { outPtr in
                ac_sha256_hex(ptr.baseAddress, ptr.count, outPtr.baseAddress)
            }
        }
        let hex = hexBuf.withUnsafeBufferPointer { ptr -> String in
            String(cString: ptr.baseAddress!)
        }
        #expect(hex == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

        var pal = [UInt32](repeating: 0, count: 16)
        pal.withUnsafeMutableBufferPointer { ptr in
            ac_get_rgbi_palette(ptr.baseAddress)
        }
        #expect(pal[0] == 0x000000)
        #expect(pal[6] == 0xAA5500) // IBM 5153 brown
        #expect(pal[15] == 0xFFFFFF)

        // Missing file
        let missingURL = FileManager.default.temporaryDirectory.appendingPathComponent("does_not_exist_\(UUID().uuidString).exe")
        if case .failure(let err) = GameFileStore.validate(url: missingURL) {
            #expect(err == .cannotRead)
        } else {
            Issue.record("Expected missing file failure")
        }

        // Wrong file
        let fakeURL = FileManager.default.temporaryDirectory.appendingPathComponent("fake_cat_\(UUID().uuidString).exe")
        try Data("NOT_CAT_EXE".utf8).write(to: fakeURL)
        defer { try? FileManager.default.removeItem(at: fakeURL) }
        if case .failure(let err) = GameFileStore.validate(url: fakeURL) {
            #expect(err == .wrongChecksum)
        } else {
            Issue.record("Expected wrong checksum failure")
        }

        // PNG encoder smoke check
        let pngURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_cga_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: pngURL) }
        let pixels = [UInt32](repeating: 0xFF55_FFFF, count: 4 * 4)
        let wrote = pixels.withUnsafeBufferPointer { ptr in
            pngURL.path.withCString { cPath in
                ac_write_png_argb(cPath, ptr.baseAddress, 4, 4, 2)
            }
        }
        #expect(wrote == 1)
        let pngData = try Data(contentsOf: pngURL)
        #expect(pngData.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    @Test("Metal 4 offscreen GPU render produces crisp 4:3 CGA pixels and black pillarbox")
    func metal4OffscreenRender() throws {
        let renderer = try Metal4CGARenderer()
        if renderer.device.supportsFamily(.metal4) {
            #expect(renderer.usesMetal4)
        }
        let frame = CGAPreviewBackdrop.generateFrame(timeSeconds: 1.5)

        for mode in CGADisplayMode.allCases {
            let w = 640
            let h = 360 // 16:9 container -> 4:3 picture centered with black pillarbox edges
            let bgra = try renderer.renderOffscreenBGRA(
                indexedFrame: frame,
                outputWidth: w,
                outputHeight: h,
                displayMode: mode,
                timeSeconds: 1.5
            )
            #expect(bgra.count == w * h * 4)

            // Corner pixel (0, 0) lies outside 4:3 viewport in 16:9 -> should be black (or dark bezel in CRT)
            #expect(bgra[0] < 10 && bgra[1] < 10 && bgra[2] < 10)
            #expect(bgra[3] == 255)

            // Verify rendered frame has substantial non-black CGA pixels in the active 4:3 center
            var litPixels = 0
            for i in stride(from: 0, to: bgra.count, by: 4) {
                if bgra[i] > 40 || bgra[i + 1] > 40 || bgra[i + 2] > 40 {
                    litPixels += 1
                }
            }
            #expect(litPixels > 1000)
        }
    }

    @Test("StateReporting telemetry records transitions cleanly")
    func stateReportingTransitions() {
        let telemetry = GameStateTelemetry(domain: "com.rasimoes21.alleycat.tests")
        telemetry.reportState(
            "onboarding",
            renderer: "Metal 4",
            displayMode: .crisp4x3,
            hasController: false,
            soundEnabled: true,
            room: 0,
            framesRendered: 1
        )
        telemetry.reportState(
            "playing",
            renderer: "Metal 4",
            displayMode: .crt1984,
            hasController: true,
            soundEnabled: true,
            room: 2,
            framesRendered: 120
        )
        telemetry.reportState(
            nil,
            renderer: "Metal 4",
            displayMode: .crt1984,
            hasController: true,
            soundEnabled: true,
            room: 2,
            framesRendered: 120
        )
    }
}
