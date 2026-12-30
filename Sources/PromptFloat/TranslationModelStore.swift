import Foundation
import zlib

enum TranslationModelError: LocalizedError, Sendable {
    case coreMissing
    case languageNotInstalled(AIResponseLanguage)
    case decompressionFailed(String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .coreMissing:
            return "Offline translation core model is missing. Download a language pack to restore it."
        case .languageNotInstalled(let lang):
            return "\(lang.name) offline pack is not downloaded yet."
        case .decompressionFailed(let detail):
            return "Could not unpack offline translation model: \(detail)"
        case .downloadFailed(let detail):
            return "Download failed: \(detail)"
        }
    }
}

struct TranslationPackPaths: Sendable {
    let core: URL
    let sourceLang: URL
    let sourceIn: URL
    let targetLang: URL
    let targetOut: URL
}

final class TranslationModelStore: @unchecked Sendable {
    static let shared = TranslationModelStore()

    static let remoteBaseURL = URL(string: "https://raw.githubusercontent.com/dkaraush/tinytranslate/main/models/")!
    /// Approximate compressed download size per language (emb + in + out).
    static let approximateLanguageDownloadMB: Int = 17

    private let bundledDirectory: URL?
    let cacheDirectory: URL
    private let session: URLSession
    private let lock = NSLock()

    init(
        bundledDirectory: URL? = nil,
        cacheDirectory: URL? = nil,
        session: URLSession = .shared
    ) {
        self.bundledDirectory = bundledDirectory ?? Self.resolveDefaultBundledDirectory()
        self.cacheDirectory = cacheDirectory ?? Self.defaultCacheDirectory()
        self.session = session
    }

    private static func defaultCacheDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("Hover", isDirectory: true)
            .appendingPathComponent("TinyTranslate", isDirectory: true)
    }

    private static func resolveDefaultBundledDirectory() -> URL? {
        let fm = FileManager.default
        if let bundleResources = Bundle.main.resourceURL?.appendingPathComponent("TinyTranslate", isDirectory: true),
           fm.fileExists(atPath: bundleResources.path) {
            return bundleResources
        }
        let cwdCandidate = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("Resources/TinyTranslate", isDirectory: true)
        if fm.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/TinyTranslate", isDirectory: true)
        if fm.fileExists(atPath: sourceRoot.path) {
            return sourceRoot
        }
        return nil
    }

    private func packNames(for language: AIResponseLanguage) -> [String] {
        let iso = language.isoCode
        return [iso, "\(iso)_in", "\(iso)_out"]
    }

    private func cachedPackURL(_ name: String) -> URL {
        cacheDirectory.appendingPathComponent("\(name).ttpack")
    }

    private func bundledPackGZURL(_ name: String) -> URL? {
        guard let dir = bundledDirectory else { return nil }
        let url = dir.appendingPathComponent("\(name).ttpack.gz")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func isPackAvailable(_ name: String) -> Bool {
        if FileManager.default.fileExists(atPath: cachedPackURL(name).path) {
            return true
        }
        return bundledPackGZURL(name) != nil
    }

    func isCoreAvailable() -> Bool {
        isPackAvailable("core")
    }

    func isLanguageBundled(_ language: AIResponseLanguage) -> Bool {
        packNames(for: language).allSatisfy { bundledPackGZURL($0) != nil }
    }

    func isLanguageInstalled(_ language: AIResponseLanguage) -> Bool {
        packNames(for: language).allSatisfy { isPackAvailable($0) }
    }

    func installedLanguages() -> Set<AIResponseLanguage> {
        Set(AIResponseLanguage.allCases.filter { isLanguageInstalled($0) })
    }

    func totalCachedBytes() -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for url in urls where url.pathExtension == "ttpack" {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func preparePackPaths(source: AIResponseLanguage, target: AIResponseLanguage) throws -> TranslationPackPaths {
        guard isCoreAvailable() else { throw TranslationModelError.coreMissing }
        guard isLanguageInstalled(source) else { throw TranslationModelError.languageNotInstalled(source) }
        guard isLanguageInstalled(target) else { throw TranslationModelError.languageNotInstalled(target) }

        let coreURL = try ensureUnpacked("core")
        let srcLang = try ensureUnpacked(source.isoCode)
        let srcIn = try ensureUnpacked("\(source.isoCode)_in")
        let tgtLang = try ensureUnpacked(target.isoCode)
        let tgtOut = try ensureUnpacked("\(target.isoCode)_out")
        return TranslationPackPaths(
            core: coreURL,
            sourceLang: srcLang,
            sourceIn: srcIn,
            targetLang: tgtLang,
            targetOut: tgtOut
        )
    }

    func ensureUnpacked(_ name: String) throws -> URL {
        let dest = cachedPackURL(name)
        if FileManager.default.fileExists(atPath: dest.path) {
            return dest
        }

        lock.lock()
        defer { lock.unlock() }

        if FileManager.default.fileExists(atPath: dest.path) {
            return dest
        }
        guard let gzURL = bundledPackGZURL(name) else {
            throw TranslationModelError.decompressionFailed("Missing \(name).ttpack.gz")
        }
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try Self.gunzipFile(from: gzURL, to: dest)
        return dest
    }

    func downloadLanguage(
        _ language: AIResponseLanguage,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        var needed: [String] = []
        if !isCoreAvailable() {
            needed.append("core")
        } else if !FileManager.default.fileExists(atPath: cachedPackURL("core").path) {
            _ = try ensureUnpacked("core")
        }
        for name in packNames(for: language) where !FileManager.default.fileExists(atPath: cachedPackURL(name).path) {
            if bundledPackGZURL(name) != nil {
                _ = try ensureUnpacked(name)
            } else {
                needed.append(name)
            }
        }
        guard !needed.isEmpty else {
            onProgress(1.0)
            return
        }

        let totalFiles = Double(needed.count)
        for (idx, name) in needed.enumerated() {
            try Task.checkCancellation()
            let baseProgress = Double(idx) / totalFiles
            let sliceWeight = 1.0 / totalFiles
            let remoteURL = Self.remoteBaseURL.appendingPathComponent("\(name).ttpack.gz")
            let tempGZ = cacheDirectory.appendingPathComponent("\(name).\(UUID().uuidString).gz.tmp")
            defer { try? FileManager.default.removeItem(at: tempGZ) }

            let (bytes, response) = try await session.bytes(from: remoteURL)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw TranslationModelError.downloadFailed("HTTP \(status) for \(name).ttpack.gz")
            }

            let expected = max(1, response.expectedContentLength)
            FileManager.default.createFile(atPath: tempGZ.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tempGZ)
            defer { try? handle.close() }

            var buffer = Data()
            buffer.reserveCapacity(65_536)
            var received: Int64 = 0
            var lastReported = baseProgress

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 65_536 {
                    try handle.write(contentsOf: buffer)
                    received += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    let frac = min(0.96, Double(received) / Double(expected))
                    let overall = baseProgress + frac * sliceWeight
                    if overall - lastReported >= 0.01 {
                        lastReported = overall
                        onProgress(overall)
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
            }
            try handle.close()

            guard received > 1024 else {
                throw TranslationModelError.downloadFailed("Downloaded file \(name) was unexpectedly small.")
            }
            try Self.gunzipFile(from: tempGZ, to: cachedPackURL(name))
            onProgress(min(1.0, Double(idx + 1) / totalFiles))
        }
    }

    func deleteLanguage(_ language: AIResponseLanguage) throws {
        guard !isLanguageBundled(language) else { return }
        let fm = FileManager.default
        for name in packNames(for: language) {
            let url = cachedPackURL(name)
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
    }

    static func gunzipFile(from source: URL, to destination: URL) throws {
        guard let gz = gzopen(source.path, "rb") else {
            throw TranslationModelError.decompressionFailed("Unable to open \(source.lastPathComponent)")
        }
        defer { gzclose(gz) }

        let tempDest = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tempDest.path, contents: nil)
        guard let outHandle = try? FileHandle(forWritingTo: tempDest) else {
            try? FileManager.default.removeItem(at: tempDest)
            throw TranslationModelError.decompressionFailed("Unable to create \(destination.lastPathComponent)")
        }

        let chunkSize = 65_536
        var raw = [UInt8](repeating: 0, count: chunkSize)
        do {
            while true {
                let readCount = raw.withUnsafeMutableBytes { ptr -> Int32 in
                    gzread(gz, ptr.baseAddress, UInt32(chunkSize))
                }
                if readCount < 0 {
                    throw TranslationModelError.decompressionFailed("Corrupted gzip stream in \(source.lastPathComponent)")
                }
                if readCount == 0 {
                    break
                }
                try outHandle.write(contentsOf: raw.prefix(Int(readCount)))
            }
            try outHandle.close()
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempDest, to: destination)
        } catch {
            try? outHandle.close()
            try? FileManager.default.removeItem(at: tempDest)
            throw error
        }
    }
}
