// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import AVFAudio
import Foundation
import OSLog
import Synchronization

/// Lock-free-style fixed-capacity audio ring buffer safe for real-time audio callbacks.
public final class AudioRingBuffer: Sendable {
    private struct Storage: ~Copyable {
        var samples: [Int16]
        var readIndex: Int = 0
        var writeIndex: Int = 0
        var count: Int = 0
        let capacity: Int

        init(capacity: Int) {
            self.capacity = capacity
            self.samples = [Int16](repeating: 0, count: capacity)
        }
    }

    private let mutex: Mutex<Storage>

    public init(capacity: Int = 16_384) {
        self.mutex = Mutex(Storage(capacity: max(capacity, 512)))
    }

    public var availableSamples: Int {
        mutex.withLock { $0.count }
    }

    public func push(_ pointer: UnsafePointer<Int16>, count incomingCount: Int) {
        guard incomingCount > 0 else { return }
        mutex.withLock { state in
            let cap = state.capacity
            // Drop oldest samples if buffer fills up so audio latency stays bounded.
            let overflow = (state.count + incomingCount) - cap
            if overflow > 0 {
                let drop = min(overflow, state.count)
                state.readIndex = (state.readIndex + drop) % cap
                state.count -= drop
            }
            let toWrite = min(incomingCount, cap)
            let startOffset = incomingCount - toWrite
            for i in 0..<toWrite {
                state.samples[state.writeIndex] = pointer[startOffset + i]
                state.writeIndex = (state.writeIndex + 1) % cap
            }
            state.count += toWrite
        }
    }

    public func push(_ array: [Int16]) {
        array.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress {
                push(base, count: buf.count)
            }
        }
    }

    /// Reads up to `frameCount` samples into `destination` as normalized Float32 (-1...1),
    /// smoothly decaying to silence if fewer samples are queued.
    public func popFloat(into destination: UnsafeMutablePointer<Float>, frameCount: Int, muted: Bool) -> Int {
        mutex.withLock { state in
            let available = min(frameCount, state.count)
            let cap = state.capacity
            var lastSample: Float = 0
            for i in 0..<available {
                let sample = Float(state.samples[state.readIndex]) / 32768.0
                state.readIndex = (state.readIndex + 1) % cap
                lastSample = muted ? 0 : sample
                destination[i] = lastSample
            }
            state.count -= available

            if available < frameCount {
                for i in available..<frameCount {
                    lastSample *= 0.92
                    destination[i] = lastSample
                }
            }
            return available
        }
    }

    public func clear() {
        mutex.withLock { state in
            state.readIndex = 0
            state.writeIndex = 0
            state.count = 0
        }
    }
}

private final class AtomicMuteFlag: Sendable {
    private let mutex = Mutex(false)

    func set(_ muted: Bool) {
        mutex.withLock { $0 = muted }
    }

    func get() -> Bool {
        mutex.withLock { $0 }
    }
}

public final class PCSpeakerAudioEngine: @unchecked Sendable {
    public let ringBuffer = AudioRingBuffer(capacity: 16_384)
    private let logger = Logger(subsystem: "com.rasimoes21.alleycat", category: "Audio")
    private let engine = AVAudioEngine()
    private let mutedFlag = AtomicMuteFlag()
    private var sourceNode: AVAudioSourceNode?
    private var isStarted = false

    public init() {}

    public func setMuted(_ muted: Bool) {
        mutedFlag.set(muted)
    }

    public func start() {
        guard !isStarted else { return }
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 44_100,
            channels: 1,
            interleaved: false
        ) else {
            return
        }

        let ring = ringBuffer
        let mutedBox = mutedFlag
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let isMuted = mutedBox.get()
            guard let buf = abl.first, let mData = buf.mData else { return noErr }
            let outPtr = mData.assumingMemoryBound(to: Float.self)
            _ = ring.popFloat(into: outPtr, frameCount: Int(frameCount), muted: isMuted)
            return noErr
        }

        engine.attach(node)
        engine.mainMixerNode.outputVolume = 0.85
        self.sourceNode = node

        do {
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
            try engine.start()
            isStarted = true
        } catch {
            logger.error("Failed to start AVAudioEngine: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func stop() {
        guard isStarted else { return }
        engine.stop()
        if let node = sourceNode {
            engine.detach(node)
        }
        sourceNode = nil
        ringBuffer.clear()
        isStarted = false
    }
}
