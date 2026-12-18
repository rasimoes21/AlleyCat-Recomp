// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import AlleyCatEngine
import AppKit
import Metal
import QuartzCore
import SwiftUI

struct MetalGameView: NSViewRepresentable {
    var viewModel: AlleyCatViewModel

    func makeNSView(context: Context) -> MetalCanvasNSView {
        let view = MetalCanvasNSView(viewModel: viewModel)
        return view
    }

    func updateNSView(_ nsView: MetalCanvasNSView, context: Context) {
        nsView.viewModel = viewModel
        nsView.updateLayerSizing()
    }
}

@MainActor
final class MetalCanvasNSView: NSView {
    var viewModel: AlleyCatViewModel
    private var displayLink: CADisplayLink?
    private var metalLayer: CAMetalLayer?
    private var fullscreenObservers: [any NSObjectProtocol] = []
    private var defaultPresentationOptions: NSApplication.PresentationOptions = []

    init(viewModel: AlleyCatViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        if let device = viewModel.renderer?.device ?? MTLCreateSystemDefaultDevice() {
            layer.device = device
        }
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.displaySyncEnabled = true
        layer.maximumDrawableCount = 3
        layer.contentsGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        self.metalLayer = layer
        return layer
    }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate()
        displayLink = nil

        for obs in fullscreenObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        fullscreenObservers.removeAll()

        guard let window else {
            restorePresentationOptions()
            return
        }

        updateLayerSizing()
        window.makeFirstResponder(self)

        let link = displayLink(target: self, selector: #selector(onDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        self.displayLink = link

        let nc = NotificationCenter.default
        fullscreenObservers.append(
            nc.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.applyFullscreenPresentation(true)
                }
            }
        )
        fullscreenObservers.append(
            nc.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.applyFullscreenPresentation(false)
                }
            }
        )
        fullscreenObservers.append(
            nc.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.viewModel.releaseAllKeys()
                }
            }
        )
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateLayerSizing()
    }

    override func layout() {
        super.layout()
        updateLayerSizing()
    }

    func updateLayerSizing() {
        guard let metalLayer else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        let pixelSize = CGSize(
            width: max(1, floor(bounds.width * scale)),
            height: max(1, floor(bounds.height * scale))
        )
        if metalLayer.drawableSize != pixelSize {
            metalLayer.drawableSize = pixelSize
        }
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        guard let metalLayer else { return }
        viewModel.drawMetalFrame(into: metalLayer)
    }

    private func applyFullscreenPresentation(_ entering: Bool) {
        viewModel.isFullscreen = entering
        if entering {
            defaultPresentationOptions = NSApp.presentationOptions
            // macOS 27 SDK: disable hot corners while playing in fullscreen.
            NSApp.presentationOptions = [
                .autoHideMenuBar,
                .autoHideDock,
                .disableScreenCornerInteractions
            ]
        } else {
            restorePresentationOptions()
        }
    }

    private func restorePresentationOptions() {
        if NSApp.presentationOptions.contains(.disableScreenCornerInteractions) {
            NSApp.presentationOptions = defaultPresentationOptions
        }
    }

    // MARK: - Keyboard forwarding to IBM XT Set 1

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        if viewModel.phase == .playing {
            viewModel.handleKey(macKeyCode: event.keyCode, down: true)
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyUp(with: event)
            return
        }
        if viewModel.phase == .playing {
            viewModel.handleKey(macKeyCode: event.keyCode, down: false)
        } else {
            super.keyUp(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags
        viewModel.handleModifierKey(scancode: 0x38, down: flags.contains(.option))  // Option -> Alt
        viewModel.handleModifierKey(scancode: 0x1D, down: flags.contains(.control)) // Control
        viewModel.handleModifierKey(scancode: 0x2A, down: flags.contains(.shift))   // Shift
        super.flagsChanged(with: event)
    }

    // MARK: - Drag & Drop CAT.EXE

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard extractDroppedFileURL(from: sender) != nil else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let url = extractDroppedFileURL(from: sender) else { return false }
        viewModel.loadGame(from: url)
        return true
    }

    private func extractDroppedFileURL(from draggingInfo: any NSDraggingInfo) -> URL? {
        let pb = draggingInfo.draggingPasteboard
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL]
        return urls?.first
    }
}
