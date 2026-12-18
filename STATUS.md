# STATUS — AlleyCat-Recomp (macOS 27 Native Port)

## Resumo
- **Projeto base (upstream)**: [Syncr0ndi/AlleyCat-Recomp](https://github.com/Syncr0ndi/AlleyCat-Recomp) — recompilação e reescrita integral em C11 das 260 rotinas do jogo original *Alley Cat* (Bill Williams, 1984, IBM PC DOS).
- **Fork**: [rasimoes21/AlleyCat-Recomp](https://github.com/rasimoes21/AlleyCat-Recomp)
- **Diretório local**: `/Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp`
- **Status atual**: Compilado e verificado para **macOS 27 (`arm64-apple-macos27.0`, SDK `macosx27.3`)** com empacotamento nativo em `/Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp/build/AlleyCat.app` e runner headless `/Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp/build/cat_test_release`.

## Arquitetura & Recursos do SDK 27 Utilizados
- **Núcleo C11 (`CAlleyCatCore`)**: CPU NEC V30/8086, modelo mínimo de IBM PC 5150/XT (CGA 320x200, PIT 8253 + PC Speaker, teclado XT IRQ1, Game Port) e 260 rotinas reescritas compiladas nativamente em `arm64`, ligadas ao Swift via `/Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp/src/macos_bridge/alleycat_bridge.c`.
- **Renderização Metal 4 (`Metal4CGARenderer`)**: `MTL4CommandQueue`, `MTL4Compiler`, `MTL4RenderPipelineDescriptor`, ring de 3 `MTL4CommandAllocator`s, `MTL4ArgumentTable`, `MTLResidencySet` (incluindo `CAMetalLayer.residencySet`), sincronização por `MTLSharedEvent` e shaders compilados com `-std=metal4.0` (`/Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp/macos/Sources/AlleyCatEngine/Shaders/CGAShaders.metal`), com fallback automático para Metal 3. Modos: **Nítido 4:3**, **CRT 1984** e **Pixel Inteiro**.
- **Interface SwiftUI Liquid Glass & AppKit 27**: HUD flutuante com `GlassEffectContainer` e `.glassEffect(_:in:)`, adaptação a `@Environment(\.appearsActive)`, `CAMetalLayer` via `CADisplayLink`, suporte a arrastar-e-soltar `CAT.EXE`, Security-Scoped Bookmarks, `LSSupportsGameMode = true` e bloqueio de cantos ativos em tela cheia via `.disableScreenCornerInteractions` (macOS 27 SDK).
- **Áudio & Controles**: `AVAudioEngine` + `AVAudioSourceNode` usando `connectNode(_:to:format:)` (SDK 27) com ring buffer protegido por `Synchronization.Mutex` (44.1 kHz mono) e suporte a `GameController` (`GCController`).
- **Telemetria macOS 27**: `StateReporting` (`@ReportableMetadata` e `StateReporter`) + `OSLog` em `/Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp/macos/Sources/AlleyCatEngine/GameStateTelemetry.swift`.

## Como Compilar e Executar
```bash
cd /Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp
./macos/build_app.sh
open /Users/rodrigo/Developer/OpenBot/Lab/AlleyCat-Recomp/build/AlleyCat.app
```

## Verificações Executadas
- `swift test`: 6/6 testes aprovados (`CGALayoutMath`, `XTKeyMap`, `AudioRingBuffer`, `CAlleyCatCore` SHA-256/RGBI/PNG, renderização GPU Metal 4 offscreen nos 3 modos, `StateReporting`).
- `./macos/build_app.sh`: concluído com sucesso (`arm64`, `minos 27.0`, `codesign --verify --deep --strict` válido com Hardened Runtime).
- `--selftest-render`: frame CRT 1984 renderizado via Metal 4 na Apple M1 Pro e verificado visualmente.
- `--selftest-window 2.0`: aplicativo `AlleyCat.app` aberto ao vivo com janela SwiftUI + Metal 4 e encerrado com código 0 sem processos órfãos.
- `cat_test_release`: binário CLI C11 headless `arm64` (`sdk 27.3`) verificado.

## Pendência para Jogar
- Por questões de direitos autorais, o arquivo original **`CAT.EXE`** (1984, 55.067 bytes, IBM PC) não acompanha o repositório. Ao abrir o app, selecione ou arraste sua cópia legal do `CAT.EXE` (ou abra via `⌘O`).
