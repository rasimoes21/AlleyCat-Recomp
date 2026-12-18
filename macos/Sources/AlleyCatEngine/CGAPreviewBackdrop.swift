// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import Foundation

/// Deterministic CGA Palette 1 High-Intensity (Black, Light Cyan, Light Magenta, White)
/// 320x200 backdrop shown before the user supplies their original CAT.EXE.
public enum CGAPreviewBackdrop {
    public static let width = 320
    public static let height = 200
    public static let pixelCount = width * height

    // IBM RGBI indices: 0 = Black, 11 = Light Cyan, 13 = Light Magenta, 15 = White
    private static let black: UInt8 = 0
    private static let cyan: UInt8 = 11
    private static let magenta: UInt8 = 13
    private static let white: UInt8 = 15

    public static func generateFrame(timeSeconds: Double) -> [UInt8] {
        var buf = [UInt8](repeating: black, count: pixelCount)

        func setPixel(_ x: Int, _ y: Int, _ color: UInt8) {
            guard x >= 0, x < width, y >= 0, y < height else { return }
            buf[y * width + x] = color
        }

        func fillRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt8) {
            guard w > 0, h > 0 else { return }
            let x0 = max(0, x), x1 = min(width, x + w)
            let y0 = max(0, y), y1 = min(height, y + h)
            guard x0 < x1, y0 < y1 else { return }
            for py in y0..<y1 {
                for px in x0..<x1 {
                    buf[py * width + px] = color
                }
            }
        }

        // Twinkling stars
        let stars: [(Int, Int)] = [
            (22, 16), (48, 32), (76, 14), (105, 28), (138, 12), (172, 26),
            (204, 15), (236, 34), (298, 18), (34, 48), (154, 44), (218, 49)
        ]
        let tick = Int(timeSeconds * 3.0)
        for (i, s) in stars.enumerated() {
            let color = ((i + tick) % 5 == 0) ? cyan : white
            setPixel(s.0, s.1, color)
        }

        // Crescent moon
        for dy in -12...12 {
            for dx in -12...12 {
                let d2 = dx * dx + dy * dy
                let cut = (dx - 5) * (dx - 5) + (dy + 3) * (dy + 3)
                if d2 <= 144 && cut >= 100 {
                    setPixel(274 + dx, 28 + dy, white)
                }
            }
        }

        // Alley buildings with lit/dark windows
        fillRect(0, 42, 74, 128, magenta)
        fillRect(2, 44, 70, 124, black)
        fillRect(246, 38, 74, 132, magenta)
        fillRect(248, 40, 70, 128, black)
        fillRect(88, 56, 144, 114, cyan)
        fillRect(90, 58, 140, 110, black)

        for row in 0..<2 {
            for col in 0..<2 {
                let lit = ((row + col + (tick / 6)) % 3) == 0
                fillRect(14 + col * 28, 60 + row * 38, 18, 22, lit ? cyan : magenta)
                fillRect(16 + col * 28, 62 + row * 38, 14, 18, lit ? white : black)
                fillRect(262 + col * 28, 56 + row * 38, 18, 22, !lit ? cyan : magenta)
                fillRect(264 + col * 28, 58 + row * 38, 14, 18, !lit ? white : black)
            }
        }

        // Center apartment windows
        for row in 0..<2 {
            for col in 0..<3 {
                let wx = 104 + col * 42
                let wy = 72 + row * 38
                fillRect(wx, wy, 24, 24, magenta)
                let glow = ((row * 3 + col + tick / 8) % 4 == 0)
                fillRect(wx + 2, wy + 2, 20, 20, glow ? cyan : black)
                fillRect(wx + 11, wy + 2, 2, 20, magenta)
                fillRect(wx + 2, wy + 11, 20, 2, magenta)
            }
        }

        // Wooden fence across the alley
        fillRect(0, 152, width, 4, cyan)
        fillRect(0, 166, width, 4, cyan)
        for px in stride(from: 6, to: width, by: 16) {
            fillRect(px, 144, 8, 32, cyan)
            fillRect(px + 2, 146, 4, 28, black)
        }

        // Alley ground & trash cans
        fillRect(0, 176, width, 24, magenta)
        fillRect(0, 178, width, 22, black)
        for y in stride(from: 182, to: 198, by: 4) {
            fillRect((y % 8 == 2) ? 0 : 8, y, width, 1, cyan)
        }

        for cx in [52, 142, 250] {
            fillRect(cx, 152, 20, 24, white)
            fillRect(cx + 2, 155, 16, 19, black)
            fillRect(cx - 2, 149, 24, 3, white)
            fillRect(cx + 6, 147, 8, 2, cyan)
            for rib in stride(from: cx + 5, to: cx + 17, by: 4) {
                fillRect(rib, 157, 1, 15, cyan)
            }
        }

        // Animated black-and-magenta pixel-art cat patrolling the fence
        let cycle = timeSeconds.truncatingRemainder(dividingBy: 8.0) / 8.0
        let catX = Int(40.0 + sin(cycle * .pi * 2.0) * 90.0 + 90.0)
        let hop = Int(abs(sin(timeSeconds * 4.5)) * 4.0)
        let catY = 132 - hop
        drawCatSprite(x: catX, y: catY, facingRight: cos(cycle * .pi * 2.0) >= 0, tailPhase: Int(timeSeconds * 6) % 2 == 0, setPixel: setPixel, fillRect: fillRect)

        return buf
    }

    private static func drawCatSprite(
        x: Int,
        y: Int,
        facingRight: Bool,
        tailPhase: Bool,
        setPixel: (Int, Int, UInt8) -> Void,
        fillRect: (Int, Int, Int, Int, UInt8) -> Void
    ) {
        let pattern = [
            "  M   M     ",
            " MMM MMM    ",
            " MWWMWWM    ",
            " MMMMMMM    ",
            "  MMMMMM    ",
            "  MMMMMMMM  ",
            "  MMMMMMMMM ",
            "  MMMMMMMMMM",
            "  MM   MM   ",
            "  MM   MM   "
        ]
        let rows = pattern.count
        let cols = 12
        for (ry, line) in pattern.enumerated() {
            for (rx, ch) in line.enumerated() {
                guard ch != " " else { continue }
                let px = facingRight ? (x + (cols - 1 - rx)) : (x + rx)
                let py = y + ry
                setPixel(px, py, ch == "W" ? white : magenta)
            }
        }
        // Tail curl
        let tx = facingRight ? (x - 3) : (x + cols)
        let ty = y + (tailPhase ? 3 : 5)
        fillRect(tx, ty, 3, 2, magenta)
        setPixel(tx + (facingRight ? -1 : 3), ty - 1, white)
        _ = rows
    }
}
