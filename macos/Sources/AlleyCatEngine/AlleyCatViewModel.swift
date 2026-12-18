// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import CAlleyCatCore
import Darwin
import Foundation
import Observation
import OSLog
import QuartzCore
import Synchronization

public enum GamePhase: Equatable, Sendable {
    case onboarding
    case playing
    case paused
    case error(String)
}

/// Thread-safe holder shared between the 4.77 MHz emulator thread and the Metal display link.
final class FrameMailbox: @unchecked Sendable {
    private struct State {
        var buffer = [UInt8](repeating: 0, count: CGALayoutMath.nativeWidth * CGALayoutMath.nativeHeight)
        var hasEmulatorFrame = false
        var frameNumber: UInt64 = 0
        var room: UInt8 = 0
    }

    private let mutex = Mutex(State())

    func writeFrame(_ ptr: UnsafePointer<UInt8>, frameNumber: UInt64, room: UInt8) {
        mutex.withLock { state in
            state.buffer.withUnsafeMutableBufferPointer { dst in
                guard let base = dst.baseAddress else { return }
                base.update(from: ptr, count: CGALayoutMath.nativeWidth * CGALayoutMath.nativeHeight)
            }
            state.hasEmulatorFrame = true
            state.frameNumber = frameNumber
            state.room = room
        }
    }

    func snapshot(into scratch: inout [UInt8]) -> (hasFrame: Bool, frameNumber: UInt64, room: UInt8) {
        mutex.withLock { state in
            if state.hasEmulatorFrame {
                if scratch.count != state.buffer.count {
                    scratch = state.buffer
                } else {
                    scratch.withUnsafeMutableBufferPointer { dst in
                        state.buffer.withUnsafeBufferPointer { src in
                            if let d = dst.baseAddress, let s = src.baseAddress {
                                d.update(from: s, count: src.count)
                            }
                        }
                    }
                }
            }
            return (state.hasEmulatorFrame, state.frameNumber, state.room)
        }
    }

    func reset() {
        mutex.withLock { state in
            state.hasEmulatorFrame = false
            state.frameNumber = 0
            state.room = 0
        }
    }
}

private final class SessionTrampolineContext: @unchecked Sendable {
    let mailbox: FrameMailbox
    let audioRing: AudioRingBuffer
    let pauseCondition = NSCondition()
    var isPaused = false
    var stopRequested = false

    // Pacing state (59.92 Hz CGA frame rate = 304 * 262 / 4772727 s)
    private var timebase = mach_timebase_info_data_t()
    private var nextDeadlineAbs: UInt64 = 0
    private let frameDurationNs: Double = (304.0 * 262.0 / 4_772_727.0) * 1_000_000_000.0
    var onSessionEnded: (@Sendable (Int?, String?) -> Void)?
    var onRoomChanged: (@Sendable (UInt8, UInt64) -> Void)?
    private var lastRoom: UInt8 = 255

    init(mailbox: FrameMailbox, audioRing: AudioRingBuffer) {
        self.mailbox = mailbox
        self.audioRing = audioRing
        mach_timebase_info(&timebase)
        resetPacing()
    }

    func resetPacing() {
        nextDeadlineAbs = mach_absolute_time()
    }

    func setPaused(_ paused: Bool) {
        pauseCondition.lock()
        isPaused = paused
        if !paused {
            resetPacing()
            pauseCondition.broadcast()
        }
        pauseCondition.unlock()
    }

    func requestStop() {
        pauseCondition.lock()
        stopRequested = true
        isPaused = false
        pauseCondition.broadcast()
        pauseCondition.unlock()
    }

    func handleFrame(
        pixels: UnsafePointer<UInt8>?,
        audioSamples: UnsafePointer<Int16>?,
        audioCount: Int32,
        frameNumber: UInt64,
        room: UInt8
    ) -> Bool {
        if let pixels {
            mailbox.writeFrame(pixels, frameNumber: frameNumber, room: room)
        }
        if let audioSamples, audioCount > 0 {
            audioRing.push(audioSamples, count: Int(audioCount))
        }
        if room != lastRoom || frameNumber % 60 == 0 {
            lastRoom = room
            onRoomChanged?(room, frameNumber)
        }

        // Wait cleanly if paused from macOS UI
        pauseCondition.lock()
        while isPaused && !stopRequested {
            pauseCondition.wait()
        }
        let shouldStop = stopRequested
        pauseCondition.unlock()
        if shouldStop { return false }

        // Pace to authentic 59.92 Hz CGA vertical retrace
        let stepAbs = UInt64(frameDurationNs * Double(timebase.denom) / Double(timebase.numer))
        nextDeadlineAbs &+= stepAbs
        let now = mach_absolute_time()
        // If we fell behind by > 250 ms (e.g. debugger/sleep), resync deadline
        let quarterSecAbs = UInt64(250_000_000.0 * Double(timebase.denom) / Double(timebase.numer))
        if now > nextDeadlineAbs &+ quarterSecAbs {
            nextDeadlineAbs = now
        } else if now < nextDeadlineAbs {
            mach_wait_until(nextDeadlineAbs)
        }
        return true
    }
}

@MainActor
@Observable
public final class AlleyCatViewModel {
    public private(set) var phase: GamePhase = .onboarding
    public private(set) var rendererBackendName: String = "Metal 4"
    public private(set) var currentRoom: Int = 0
    public private(set) var frameCount: Int = 0
    public private(set) var controllerConnected: Bool = false
    public private(set) var controllerName: String?
    public private(set) var statusBanner: String?

    public var displayMode: CGADisplayMode = .crisp4x3 {
        didSet { updateTelemetry() }
    }
    public var isSoundEnabled: Bool = true {
        didSet {
            audioEngine.setMuted(!isSoundEnabled)
            if let session {
                ac_session_set_sound_enabled(session, isSoundEnabled)
            }
            updateTelemetry()
        }
    }
    public var isFullscreen: Bool = false {
        didSet { updateTelemetry() }
    }
    public var isHUDVisible: Bool = true

    public let renderer: Metal4CGARenderer?
    public let gamepadMonitor = GamepadMonitor()

    private let audioEngine = PCSpeakerAudioEngine()
    private let mailbox = FrameMailbox()
    private let telemetry = GameStateTelemetry()
    private let logger = Logger(subsystem: "com.rasimoes21.alleycat", category: "ViewModel")

    private var session: OpaquePointer?
    private var emulatorThread: Thread?
    private var trampolineCtx: SessionTrampolineContext?
    private var loadedBinary: LoadedGameBinary?
    private var renderScratch = [UInt8](repeating: 0, count: CGALayoutMath.nativeWidth * CGALayoutMath.nativeHeight)
    private let startTimestamp = ProcessInfo.processInfo.systemUptime
    private var heldXTKeys = Set<UInt8>()

    public init(cliGamePath: String? = nil) {
        do {
            let r = try Metal4CGARenderer()
            self.renderer = r
            self.rendererBackendName = r.usesMetal4 ? "Metal 4" : "Metal 3"
        } catch {
            self.renderer = nil
            self.rendererBackendName = "Indisponível"
            self.phase = .error(error.localizedDescription)
        }

        gamepadMonitor.onStatusChanged = { [weak self] connected, name in
            guard let self else { return }
            self.controllerConnected = connected
            self.controllerName = name
            self.updateTelemetry()
        }
        gamepadMonitor.startMonitoring()

        if let savedURL = GameFileStore.discoverSavedURL(cliArgumentPath: cliGamePath) {
            loadGame(from: savedURL, persistBookmark: cliGamePath == nil)
        } else {
            updateTelemetry()
        }
    }

    public func loadGame(from url: URL, persistBookmark: Bool = true) {
        switch GameFileStore.validate(url: url) {
        case .success(let binary):
            if persistBookmark {
                GameFileStore.saveBookmark(for: url)
            }
            self.loadedBinary = binary
            startSession(with: binary)
        case .failure(let err):
            if case .playing = phase {
                showBanner(err.localizedDescription)
            } else {
                phase = .error(err.localizedDescription)
            }
        }
    }

    public func restartGame() {
        guard let binary = loadedBinary else { return }
        startSession(with: binary)
    }

    public func togglePause() {
        switch phase {
        case .playing:
            trampolineCtx?.setPaused(true)
            phase = .paused
            releaseAllKeys()
            updateTelemetry()
        case .paused:
            trampolineCtx?.setPaused(false)
            phase = .playing
            updateTelemetry()
        default:
            break
        }
    }

    public func stopSession() {
        if let ctx = trampolineCtx {
            ctx.requestStop()
        }
        if let session {
            ac_session_request_stop(session)
        }
        while emulatorThread?.isFinished == false {
            Thread.sleep(forTimeInterval: 0.005)
        }
        if let session {
            ac_session_destroy(session)
            self.session = nil
        }
        emulatorThread = nil
        trampolineCtx = nil
        audioEngine.stop()
        mailbox.reset()
        releaseAllKeys()
    }

    private func startSession(with binary: LoadedGameBinary) {
        stopSession()

        guard let newSession = ac_session_create() else {
            phase = .error("Falha ao alocar memória para o IBM PC (1 MB).")
            return
        }

        let now = Date()
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute, .second], from: now)
        let secs = Double((comps.hour ?? 0) * 3600 + (comps.minute ?? 0) * 60 + (comps.second ?? 0))
        let tickBase = UInt32(secs * 1_193_182.0 / 65_536.0)

        let initialized = binary.bytes.withUnsafeBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            return ac_session_init(newSession, ptr, binary.bytes.count, controllerConnected, tickBase)
        }

        guard initialized else {
            ac_session_destroy(newSession)
            phase = .error("Não foi possível inicializar o executável CAT.EXE.")
            return
        }

        ac_session_set_sound_enabled(newSession, isSoundEnabled)
        audioEngine.setMuted(!isSoundEnabled)
        audioEngine.start()

        let ctx = SessionTrampolineContext(mailbox: mailbox, audioRing: audioEngine.ringBuffer)
        ctx.onRoomChanged = { [weak self] room, frames in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.currentRoom = Int(room)
                self.frameCount = Int(frames)
                self.updateTelemetry()
            }
        }
        ctx.onSessionEnded = { [weak self] exitCode, fatalReport in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.audioEngine.stop()
                if let fatalReport {
                    self.phase = .error("Erro interno na emulação 8086: \(fatalReport)")
                } else if let exitCode {
                    self.logger.info("Alley Cat exited cleanly with code \(exitCode)")
                    self.phase = .onboarding
                }
                self.updateTelemetry()
            }
        }

        self.session = newSession
        self.trampolineCtx = ctx
        self.phase = .playing
        self.statusBanner = nil
        updateTelemetry()

        let sessionAddr = UInt(bitPattern: newSession)
        let thread = Thread {
            let opaqueCtx = Unmanaged.passRetained(ctx).toOpaque()
            let restoredSession = OpaquePointer(bitPattern: sessionAddr)
            ac_session_run(
                restoredSession,
                opaqueCtx,
                { rawCtx, pixels, audio, audioCount, frameNum, room, _ in
                    guard let rawCtx else { return false }
                    let localCtx = Unmanaged<SessionTrampolineContext>.fromOpaque(rawCtx).takeUnretainedValue()
                    return localCtx.handleFrame(
                        pixels: pixels,
                        audioSamples: audio,
                        audioCount: audioCount,
                        frameNumber: frameNum,
                        room: room
                    )
                },
                { rawCtx, code in
                    guard let rawCtx else { return }
                    let localCtx = Unmanaged<SessionTrampolineContext>.fromOpaque(rawCtx).takeUnretainedValue()
                    localCtx.onSessionEnded?(Int(code), nil)
                },
                { rawCtx, reportPtr in
                    guard let rawCtx else { return }
                    let localCtx = Unmanaged<SessionTrampolineContext>.fromOpaque(rawCtx).takeUnretainedValue()
                    let msg = reportPtr.map { String(cString: $0) } ?? "Falha desconhecida"
                    localCtx.onSessionEnded?(nil, msg)
                }
            )
            Unmanaged<SessionTrampolineContext>.fromOpaque(opaqueCtx).release()
        }
        thread.name = "AlleyCat.8086Core"
        thread.qualityOfService = .userInteractive
        thread.stackSize = 4 * 1024 * 1024
        self.emulatorThread = thread
        thread.start()
    }

    public func drawMetalFrame(into layer: CAMetalLayer) {
        guard let renderer else { return }

        if phase == .playing, let session {
            let pad = gamepadMonitor.pollSnapshot()
            ac_session_set_joystick(
                session,
                pad.snapshot.connected,
                pad.snapshot.axisX,
                pad.snapshot.axisY,
                pad.snapshot.buttons
            )
            for (sc, down) in pad.keyTransitions {
                ac_session_push_key(session, sc, down)
            }
        }

        let snap = mailbox.snapshot(into: &renderScratch)
        let elapsed = ProcessInfo.processInfo.systemUptime - startTimestamp
        if !snap.hasFrame {
            renderScratch = CGAPreviewBackdrop.generateFrame(timeSeconds: elapsed)
        }

        renderScratch.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress {
                renderer.render(
                    to: layer,
                    indexedFrame: base,
                    displayMode: displayMode,
                    timeSeconds: Float(elapsed)
                )
            }
        }
    }

    public func handleKey(macKeyCode: UInt16, down: Bool) {
        guard phase == .playing, let session else { return }
        guard let scancode = XTKeyMap.scancode(forMacKeyCode: macKeyCode) else { return }
        if down {
            heldXTKeys.insert(scancode)
            ac_session_push_key(session, scancode, true)
        } else if heldXTKeys.remove(scancode) != nil {
            ac_session_push_key(session, scancode, false)
        }
    }

    public func handleModifierKey(scancode: UInt8, down: Bool) {
        guard phase == .playing, let session else { return }
        if down {
            if heldXTKeys.insert(scancode).inserted {
                ac_session_push_key(session, scancode, true)
            }
        } else if heldXTKeys.remove(scancode) != nil {
            ac_session_push_key(session, scancode, false)
        }
    }

    public func releaseAllKeys() {
        if let session {
            for sc in heldXTKeys {
                ac_session_push_key(session, sc, false)
            }
        }
        heldXTKeys.removeAll()
    }

    @discardableResult
    public func captureScreenshot() -> URL? {
        let snap = mailbox.snapshot(into: &renderScratch)
        if !snap.hasFrame {
            renderScratch = CGAPreviewBackdrop.generateFrame(
                timeSeconds: ProcessInfo.processInfo.systemUptime - startTimestamp
            )
        }

        var palette = [UInt32](repeating: 0, count: 16)
        palette.withUnsafeMutableBufferPointer { ptr in
            ac_get_rgbi_palette(ptr.baseAddress)
        }

        var argb = [UInt32](repeating: 0, count: CGALayoutMath.nativeWidth * CGALayoutMath.nativeHeight)
        for i in 0..<argb.count {
            let idx = Int(renderScratch[i] & 0x0F)
            argb[i] = 0xFF00_0000 | palette[idx]
        }

        let dir = screenshotDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        let outURL = dir.appendingPathComponent("alleycat_\(fmt.string(from: Date())).png")

        let ok = argb.withUnsafeBufferPointer { buf in
            outURL.path.withCString { cPath in
                ac_write_png_argb(
                    cPath,
                    buf.baseAddress,
                    Int32(CGALayoutMath.nativeWidth),
                    Int32(CGALayoutMath.nativeHeight),
                    3
                )
            }
        }
        if ok != 0 {
            showBanner("Captura salva em \(outURL.lastPathComponent)")
            return outURL
        }
        return nil
    }

    private func screenshotDirectory() -> URL {
        if let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first {
            return pictures.appendingPathComponent("AlleyCat", isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
    }

    private func showBanner(_ text: String) {
        statusBanner = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if self?.statusBanner == text {
                self?.statusBanner = nil
            }
        }
    }

    private func updateTelemetry() {
        let label: String?
        switch phase {
        case .onboarding:
            label = "onboarding"
        case .playing:
            label = isFullscreen ? "fullscreen" : "playing"
        case .paused:
            label = "paused"
        case .error:
            label = "stopped"
        }

        telemetry.reportState(
            label,
            renderer: rendererBackendName,
            displayMode: displayMode,
            hasController: controllerConnected,
            soundEnabled: isSoundEnabled,
            room: currentRoom,
            framesRendered: frameCount
        )
    }

    /// Headless Metal 4 GPU self-test: renders the CGA preview frame via GPU and writes a PNG.
    public static func runSelfTestRender(outputPath: String, mode: CGADisplayMode = .crt1984) throws {
        let renderer = try Metal4CGARenderer()
        let frame = CGAPreviewBackdrop.generateFrame(timeSeconds: 1.75)
        let w = 1280
        let h = 960
        let bgra = try renderer.renderOffscreenBGRA(
            indexedFrame: frame,
            outputWidth: w,
            outputHeight: h,
            displayMode: mode,
            timeSeconds: 1.75
        )
        var argb = [UInt32](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let b = UInt32(bgra[i * 4 + 0])
            let g = UInt32(bgra[i * 4 + 1])
            let r = UInt32(bgra[i * 4 + 2])
            let a = UInt32(bgra[i * 4 + 3])
            argb[i] = (a << 24) | (r << 16) | (g << 8) | b
        }
        let ok = argb.withUnsafeBufferPointer { buf in
            outputPath.withCString { cPath in
                ac_write_png_argb(cPath, buf.baseAddress, Int32(w), Int32(h), 1)
            }
        }
        if ok == 0 {
            throw NSError(domain: "AlleyCatSelfTest", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Failed to write selftest PNG to \(outputPath)"
            ])
        }
    }
}
