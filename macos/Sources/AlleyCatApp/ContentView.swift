// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import AlleyCatEngine
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var viewModel: AlleyCatViewModel
    @Binding var isImportingFile: Bool
    @Environment(\.appearsActive) private var appearsActive
    @State private var isHoveringHUD = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MetalGameView(viewModel: viewModel)
                .ignoresSafeArea()

            VStack {
                if shouldShowTopHUD {
                    topControlBar
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Spacer()
                if let banner = viewModel.statusBanner {
                    Text(banner)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.opacity)
                }
            }
            .padding(16)
            .animation(.easeInOut(duration: 0.2), value: shouldShowTopHUD)
            .animation(.easeInOut(duration: 0.2), value: viewModel.statusBanner)

            switch viewModel.phase {
            case .onboarding:
                onboardingOverlay
            case .paused:
                pausedOverlay
            case .error(let message):
                errorOverlay(message)
            case .playing:
                EmptyView()
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .onHover { hovering in
            isHoveringHUD = hovering
        }
        .fileImporter(
            isPresented: $isImportingFile,
            allowedContentTypes: [.exe, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    viewModel.loadGame(from: url)
                }
            case .failure(let error):
                _ = error
            }
        }
    }

    private var shouldShowTopHUD: Bool {
        if !viewModel.isHUDVisible && viewModel.phase == .playing {
            return false
        }
        if viewModel.phase != .playing {
            return true
        }
        return isHoveringHUD || !appearsActive
    }

    private var topControlBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.phase == .playing ? Color.cyan : Color.pink)
                        .frame(width: 8, height: 8)
                    Text("Alley Cat • \(viewModel.rendererBackendName)")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular, in: Capsule())

                if viewModel.phase == .playing || viewModel.phase == .paused {
                    HStack(spacing: 6) {
                        Button {
                            viewModel.togglePause()
                        } label: {
                            Image(systemName: viewModel.phase == .paused ? "play.fill" : "pause.fill")
                        }
                        .help("Pausar / Continuar (⌘P)")

                        Button {
                            viewModel.restartGame()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .help("Reiniciar (⌘R)")

                        Button {
                            viewModel.isSoundEnabled.toggle()
                        } label: {
                            Image(systemName: viewModel.isSoundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        }
                        .help("Som (⌘M)")

                        Button {
                            _ = viewModel.captureScreenshot()
                        } label: {
                            Image(systemName: "camera.fill")
                        }
                        .help("Capturar Tela (⌘⇧S)")
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }

                Spacer(minLength: 0)

                Picker("Modo", selection: $viewModel.displayMode) {
                    ForEach(CGADisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: Capsule())

                Button {
                    isImportingFile = true
                } label: {
                    Label("CAT.EXE", systemImage: "folder")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular.interactive(), in: Capsule())
                .help("Abrir CAT.EXE (⌘O)")
            }
        }
        .opacity(appearsActive ? 1.0 : 0.78)
    }

    private var onboardingOverlay: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("ALLEY CAT (1984)")
                    .font(.system(.title, design: .monospaced, weight: .bold))
                Text("Recompilação nativa para macOS 27 • \(viewModel.rendererBackendName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text("Este projeto contém apenas código nativo C11/Swift/Metal e não inclui arquivos protegidos por direitos autorais. Selecione ou arraste o seu arquivo original CAT.EXE (55.067 bytes, IBM PC 1984) para jogar.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button {
                    isImportingFile = true
                } label: {
                    Label("Selecionar CAT.EXE…", systemImage: "doc.badge.plus")
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .keyboardShortcut(.defaultAction)

                Button {
                    _ = viewModel.captureScreenshot()
                } label: {
                    Label("Testar Captura", systemImage: "camera")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("Setas: mover, pular e escalar", systemImage: "arrowkeys")
                Label("Option (Alt): ação especial (beber leite, largar presente)", systemImage: "option")
                Label("Esc: pausar no jogo • Controle: analógico / D-Pad / botão A", systemImage: "gamecontroller")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(28)
        .frame(maxWidth: 480)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
    }

    private var pausedOverlay: some View {
        VStack(spacing: 14) {
            Text("PAUSADO")
                .font(.system(.title2, design: .monospaced, weight: .bold))
            HStack(spacing: 12) {
                Button("Continuar") {
                    viewModel.togglePause()
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)

                Button("Reiniciar") {
                    viewModel.restartGame()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
            Text("Não foi possível iniciar o jogo")
                .font(.headline)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Selecionar outro CAT.EXE…") {
                    isImportingFile = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
            }
        }
        .padding(24)
        .frame(maxWidth: 440)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
    }
}

private extension UTType {
    static let exe = UTType(filenameExtension: "exe") ?? .data
}
