// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import AlleyCatEngine
import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: AlleyCatViewModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            viewModel?.stopSession()
        }
    }
}

struct AlleyCatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel: AlleyCatViewModel
    @State private var isImportingFile = false

    init() {
        let cliPath = Self.extractGamePathArgument()
        _viewModel = State(initialValue: AlleyCatViewModel(cliGamePath: cliPath))
    }

    var body: some Scene {
        WindowGroup("Alley Cat") {
            ContentView(viewModel: viewModel, isImportingFile: $isImportingFile)
                .onAppear {
                    appDelegate.viewModel = viewModel
                    if let closeAfter = Self.extractSelfTestWindowSeconds() {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(closeAfter))
                            NSApp.terminate(nil)
                        }
                    }
                }
        }
        .defaultSize(width: 960, height: 720)
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Abrir CAT.EXE…") {
                    isImportingFile = true
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandMenu("Jogo") {
                Button(viewModel.phase == .paused ? "Continuar" : "Pausar") {
                    viewModel.togglePause()
                }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(viewModel.phase != .playing && viewModel.phase != .paused)

                Button("Reiniciar") {
                    viewModel.restartGame()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.phase == .onboarding)

                Divider()

                Button(viewModel.isSoundEnabled ? "Silenciar Som" : "Ativar Som") {
                    viewModel.isSoundEnabled.toggle()
                }
                .keyboardShortcut("m", modifiers: .command)

                Button("Capturar Tela (PNG)") {
                    _ = viewModel.captureScreenshot()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandMenu("Visualização") {
                ForEach(Array(CGADisplayMode.allCases.enumerated()), id: \.element.id) { index, mode in
                    Button {
                        viewModel.displayMode = mode
                    } label: {
                        HStack {
                            Text(mode.title)
                            if viewModel.displayMode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }

                Divider()

                Button(viewModel.isHUDVisible ? "Ocultar HUD Flutuante" : "Mostrar HUD Flutuante") {
                    viewModel.isHUDVisible.toggle()
                }
                .keyboardShortcut("h", modifiers: .command)
            }
        }
    }

    private static func extractGamePathArgument() -> String? {
        let args = CommandLine.arguments
        guard args.count > 1 else { return nil }
        for i in 1..<args.count {
            let arg = args[i]
            if arg == "--selftest-window" || arg == "--selftest-render" {
                continue
            }
            if i > 1 && (args[i - 1] == "--selftest-window" || args[i - 1] == "--selftest-render") {
                continue
            }
            if !arg.hasPrefix("-") {
                return arg
            }
        }
        return nil
    }

    private static func extractSelfTestWindowSeconds() -> Double? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--selftest-window"), idx + 1 < args.count else {
            return nil
        }
        return Double(args[idx + 1])
    }
}
