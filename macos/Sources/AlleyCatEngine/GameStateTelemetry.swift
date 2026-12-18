// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import Foundation
import OSLog
import StateReporting

@available(macOS 27.0, *)
@ReportableMetadata
public struct AlleyCatStableMetadata: Sendable {
    public var renderer: String
    public var displayMode: String
    public var hasController: Bool
    public var soundEnabled: Bool

    public init(renderer: String, displayMode: String, hasController: Bool, soundEnabled: Bool) {
        self.renderer = renderer
        self.displayMode = displayMode
        self.hasController = hasController
        self.soundEnabled = soundEnabled
    }
}

@available(macOS 27.0, *)
@ReportableMetadata
public struct AlleyCatVolatileMetadata: Sendable {
    public var room: Int
    public var framesRendered: Int

    public init(room: Int, framesRendered: Int) {
        self.room = room
        self.framesRendered = framesRendered
    }
}

/// Integrates macOS 27 `StateReporting` so Instruments Game Performance Overview
/// and system telemetry correlate game states (onboarding, playing, paused, fullscreen)
/// with Metal 4 GPU frame rates.
@available(macOS 27.0, *)
public final class GameStateTelemetry: @unchecked Sendable {
    private let reporter: StateReporter<AlleyCatStableMetadata, AlleyCatVolatileMetadata>
    private let logger = Logger(subsystem: "com.rasimoes21.alleycat", category: "StateReporting")
    private var lastReportedState: String?
    private var lastRoom: Int = -1

    public init(domain: String = "com.rasimoes21.alleycat.session") {
        self.reporter = StateReporter.reporter(
            for: domain,
            stableMetadata: AlleyCatStableMetadata.self,
            volatileMetadata: AlleyCatVolatileMetadata.self
        )
    }

    public func reportState(
        _ label: String?,
        renderer: String,
        displayMode: CGADisplayMode,
        hasController: Bool,
        soundEnabled: Bool,
        room: Int,
        framesRendered: Int
    ) {
        let stable = AlleyCatStableMetadata(
            renderer: renderer,
            displayMode: displayMode.telemetryName,
            hasController: hasController,
            soundEnabled: soundEnabled
        )
        let volatileMeta = AlleyCatVolatileMetadata(room: room, framesRendered: framesRendered)

        if label != lastReportedState {
            reporter.reportTransition(to: label, stableMetadata: stable, volatileMetadata: volatileMeta)
            lastReportedState = label
            lastRoom = room
            logger.debug("State transition -> \(label ?? "nil", privacy: .public) room=\(room)")
        } else if room != lastRoom {
            reporter.reportVolatileMetadataUpdate(volatileMeta)
            lastRoom = room
        }
    }
}
