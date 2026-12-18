// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import AlleyCatEngine
import Foundation

let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--selftest-render"), idx + 1 < args.count {
    let outPath = args[idx + 1]
    do {
        try AlleyCatViewModel.runSelfTestRender(outputPath: outPath, mode: .crt1984)
        print("SELFTEST_RENDER_OK \(outPath)")
        exit(0)
    } catch {
        fputs("SELFTEST_RENDER_ERR: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

AlleyCatApp.main()
