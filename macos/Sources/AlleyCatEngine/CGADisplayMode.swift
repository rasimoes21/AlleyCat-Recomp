// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import CoreGraphics
import Foundation

public enum CGADisplayMode: UInt32, CaseIterable, Sendable, Identifiable {
    case crisp4x3 = 0
    case crt1984 = 1
    case integer = 2

    public var id: UInt32 { rawValue }

    public var title: String {
        switch self {
        case .crisp4x3: "Nítido 4:3"
        case .crt1984: "CRT 1984"
        case .integer: "Pixel Inteiro"
        }
    }

    public var telemetryName: String {
        switch self {
        case .crisp4x3: "crisp4x3"
        case .crt1984: "crt1984"
        case .integer: "integer"
        }
    }
}

public enum CGALayoutMath {
    public static let nativeWidth = 320
    public static let nativeHeight = 200

    /// Computes a centered destination rect inside `containerSize` (in pixels).
    /// - `.crisp4x3` and `.crt1984` preserve classic IBM 5153 4:3 CRT aspect ratio.
    /// - `.integer` chooses the largest integer multiple of 320x200 that fits (or falls back to 4:3 if smaller than 320x240).
    public static func aspectRect(containerSize: CGSize, mode: CGADisplayMode) -> CGRect {
        let w = max(containerSize.width, 1)
        let h = max(containerSize.height, 1)

        if mode == .integer {
            let maxScaleX = Int(floor(w / Double(nativeWidth)))
            let maxScaleY = Int(floor(h / Double(nativeHeight)))
            let scale = min(maxScaleX, maxScaleY)
            if scale >= 1 {
                let dw = Double(nativeWidth * scale)
                let dh = Double(nativeHeight * scale)
                return CGRect(
                    x: floor((w - dw) * 0.5),
                    y: floor((h - dh) * 0.5),
                    width: dw,
                    height: dh
                )
            }
        }

        // Classic 4:3 CRT aspect ratio (CGA 320x200 had 1:1.2 non-square pixels on a 4:3 display)
        var dw = w
        var dh = floor(w * 3.0 / 4.0)
        if dh > h {
            dh = h
            dw = floor(h * 4.0 / 3.0)
        }
        return CGRect(
            x: floor((w - dw) * 0.5),
            y: floor((h - dh) * 0.5),
            width: dw,
            height: dh
        )
    }
}
