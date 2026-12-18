// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import Foundation
import GameController

public struct GamepadSnapshot: Sendable, Equatable {
    public var connected: Bool = false
    public var controllerName: String?
    public var axisX: UInt8 = 128
    public var axisY: UInt8 = 128
    public var buttons: UInt8 = 0
    public var arrowMask: UInt8 = 0 // bit0=L, bit1=R, bit2=U, bit3=D
    public var actionA: Bool = false
    public var pauseStart: Bool = false

    public init() {}
}

@MainActor
public final class GamepadMonitor {
    public private(set) var activeController: GCController?
    public var onStatusChanged: ((Bool, String?) -> Void)?

    private var connectObserver: (any NSObjectProtocol)?
    private var disconnectObserver: (any NSObjectProtocol)?
    private var lastArrowMask: UInt8 = 0
    private var lastActionA = false
    private var lastStart = false

    public init() {
        GCController.shouldMonitorBackgroundEvents = false
    }

    public func startMonitoring() {
        refreshController()
        let nc = NotificationCenter.default
        connectObserver = nc.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshController()
            }
        }
        disconnectObserver = nc.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshController()
            }
        }
    }

    public func stopMonitoring() {
        let nc = NotificationCenter.default
        if let connectObserver { nc.removeObserver(connectObserver) }
        if let disconnectObserver { nc.removeObserver(disconnectObserver) }
        connectObserver = nil
        disconnectObserver = nil
    }

    private func refreshController() {
        activeController = GCController.controllers().first(where: { $0.extendedGamepad != nil })
            ?? GCController.controllers().first
        onStatusChanged?(activeController != nil, activeController?.vendorName)
    }

    /// Reads current analog stick / D-pad / buttons and returns XT key transitions to emit.
    public func pollSnapshot() -> (snapshot: GamepadSnapshot, keyTransitions: [(scancode: UInt8, down: Bool)]) {
        var snap = GamepadSnapshot()
        var transitions: [(UInt8, Bool)] = []

        guard let pad = activeController?.extendedGamepad else {
            // Release any held synthetic keys if controller disconnected.
            if lastArrowMask != 0 {
                let codes: [UInt8] = [0x4B, 0x4D, 0x48, 0x50]
                for i in 0..<4 where (lastArrowMask & (1 << i)) != 0 {
                    transitions.append((codes[i], false))
                }
                lastArrowMask = 0
            }
            if lastActionA { transitions.append((0x38, false)); lastActionA = false }
            if lastStart { transitions.append((0x01, false)); lastStart = false }
            return (snap, transitions)
        }

        snap.connected = true
        snap.controllerName = activeController?.vendorName

        var fx = pad.leftThumbstick.xAxis.value
        var fy = pad.leftThumbstick.yAxis.value
        if pad.dpad.left.isPressed { fx = -1 } else if pad.dpad.right.isPressed { fx = 1 }
        if pad.dpad.up.isPressed { fy = 1 } else if pad.dpad.down.isPressed { fy = -1 }

        // PC game port uses Y=0 for up, Y=255 for down (inverted relative to GCController +Y up).
        let nx = max(0, min(255, Int((fx * 0.5 + 0.5) * 255.0)))
        let ny = max(0, min(255, Int(((-fy) * 0.5 + 0.5) * 255.0)))
        snap.axisX = UInt8(nx)
        snap.axisY = UInt8(ny)

        let btnA = pad.buttonA.isPressed
        let btnB = pad.buttonB.isPressed
        snap.buttons = (btnA ? 1 : 0) | (btnB ? 2 : 0)

        var arrowMask: UInt8 = 0
        if pad.dpad.left.isPressed || fx < -0.48 { arrowMask |= 1 }
        if pad.dpad.right.isPressed || fx > 0.48 { arrowMask |= 2 }
        if pad.dpad.up.isPressed || fy > 0.48 { arrowMask |= 4 }
        if pad.dpad.down.isPressed || fy < -0.48 { arrowMask |= 8 }
        snap.arrowMask = arrowMask

        let codes: [UInt8] = [0x4B, 0x4D, 0x48, 0x50]
        for i in 0..<4 {
            let bit: UInt8 = 1 << i
            let nowDown = (arrowMask & bit) != 0
            let prevDown = (lastArrowMask & bit) != 0
            if nowDown != prevDown {
                transitions.append((codes[i], nowDown))
            }
        }
        lastArrowMask = arrowMask

        if btnA != lastActionA {
            transitions.append((0x38, btnA)) // Alt
            lastActionA = btnA
        }
        snap.actionA = btnA

        let start = pad.buttonMenu.isPressed
        if start != lastStart {
            transitions.append((0x01, start)) // Esc
            lastStart = start
        }
        snap.pauseStart = start

        return (snap, transitions)
    }
}
