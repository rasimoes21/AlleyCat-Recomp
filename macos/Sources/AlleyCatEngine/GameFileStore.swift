// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
import CAlleyCatCore
import Foundation

public enum GameFileStatus: Equatable, Sendable {
    case valid(path: String, size: Int)
    case missing(path: String)
    case wrongChecksum(path: String)
}

public final class LoadedGameBinary: @unchecked Sendable {
    public let bytes: Data
    public let sourceURL: URL

    public init(bytes: Data, sourceURL: URL) {
        self.bytes = bytes
        self.sourceURL = sourceURL
    }
}

public enum GameFileStore {
    private static let bookmarkKey = "com.rasimoes21.alleycat.catExeBookmark"
    public static let expectedByteCount = 55_067

    public static func validate(url: URL) -> Result<LoadedGameBinary, GameFileLoadError> {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        var rawPtr: UnsafeMutablePointer<UInt8>?
        var rawLen: Int = 0
        let rc = url.path.withCString { cPath in
            ac_load_game_file(cPath, &rawPtr, &rawLen)
        }

        if rc == Int32(AC_GAME_FILE_OK), let ptr = rawPtr {
            defer { ac_free_buffer(ptr) }
            let data = Data(bytes: ptr, count: rawLen)
            return .success(LoadedGameBinary(bytes: data, sourceURL: url))
        }

        if rc == Int32(AC_GAME_FILE_WRONG) {
            return .failure(.wrongChecksum)
        }
        return .failure(.cannotRead)
    }

    public static func saveBookmark(for url: URL) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    public static func clearBookmark() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    public static func discoverSavedURL(cliArgumentPath: String?) -> URL? {
        if let cliArgumentPath, !cliArgumentPath.isEmpty {
            return URL(fileURLWithPath: cliArgumentPath)
        }

        if let bookmarkData = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                if stale {
                    saveBookmark(for: resolved)
                }
                return resolved
            }
        }

        let candidates: [URL?] = [
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("CAT.EXE"),
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("AlleyCat", isDirectory: true)
                .appendingPathComponent("CAT.EXE")
        ]
        for candidate in candidates.compactMap({ $0 }) {
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}

public enum GameFileLoadError: Error, LocalizedError, Equatable {
    case cannotRead
    case wrongChecksum

    public var errorDescription: String? {
        switch self {
        case .cannotRead:
            "Não foi possível ler o arquivo CAT.EXE selecionado."
        case .wrongChecksum:
            "Este arquivo não corresponde ao CAT.EXE original de 1984 (55.067 bytes, IBM PC)."
        }
    }
}
