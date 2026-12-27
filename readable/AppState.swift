import Foundation
import Observation
import SwiftUI
import UIKit

final class BrightnessController {
    private var savedOriginalBrightness: CGFloat?
    private let readerBrightness: CGFloat = 0.02
    private var observers: [NSObjectProtocol] = []

    init() {
        let resignObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreIfNeeded()
            }
        }

        let terminateObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreIfNeeded()
            }
        }

        observers = [resignObserver, terminateObserver]
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func enterReader() {
        guard let screen = activeScreen else { return }
        if savedOriginalBrightness == nil {
            savedOriginalBrightness = screen.brightness
        }
        let baseline = savedOriginalBrightness ?? screen.brightness
        screen.brightness = min(baseline, readerBrightness)
    }

    func restoreIfNeeded() {
        guard let saved = savedOriginalBrightness,
              let screen = activeScreen else {
            return
        }
        screen.brightness = saved
        savedOriginalBrightness = nil
    }

    private var activeScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .screen
    }
}

@Observable
final class AppState {
    private enum Keys {
        static let palette = "readable.palette"
        static let fontSize = "readable.fontSize"
        static let dimmerOpacity = "readable.dimmerOpacity"
        static let books = "readable.books"
        static let positions = "readable.positions"
    }

    private let defaults = UserDefaults.standard
    private let fileManager = FileManager.default
    let brightnessController = BrightnessController()

    var palette: SleepPalette {
        didSet {
            defaults.set(palette.rawValue, forKey: Keys.palette)
        }
    }

    var fontSize: Double {
        didSet {
            let clamped = min(max(fontSize, 14.0), 30.0)
            if clamped != fontSize {
                fontSize = clamped
                return
            }
            defaults.set(fontSize, forKey: Keys.fontSize)
        }
    }

    var dimmerOpacity: Double {
        didSet {
            let clamped = min(max(dimmerOpacity, 0.0), 0.85)
            if clamped != dimmerOpacity {
                dimmerOpacity = clamped
                return
            }
            defaults.set(dimmerOpacity, forKey: Keys.dimmerOpacity)
        }
    }

    var books: [BookRecord] = []
    var openBook: BookRecord?
    var importError: String?

    var sleepTimerOption: SleepTimerOption = .off
    var sleepTimerTotalSeconds: Int = 0
    var sleepTimerRemainingSeconds: Int = 0

    private var positions: [String: ReadingPosition] = [:]
    private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var loadedCovers: [UUID: UIImage] = [:]

    init() {
        if let rawPalette = defaults.string(forKey: Keys.palette),
           let savedPalette = SleepPalette(rawValue: rawPalette) {
            self.palette = savedPalette
        } else {
            self.palette = .deepRed
        }

        let storedFontSize = defaults.object(forKey: Keys.fontSize) as? Double ?? 20.0
        self.fontSize = min(max(storedFontSize, 14.0), 30.0)

        let storedDimmer = defaults.object(forKey: Keys.dimmerOpacity) as? Double ?? 0.0
        self.dimmerOpacity = min(max(storedDimmer, 0.0), 0.85)

        if let positionData = defaults.data(forKey: Keys.positions),
           let decoded = try? JSONDecoder().decode([String: ReadingPosition].self, from: positionData) {
            self.positions = decoded
        }

        if let booksData = defaults.data(forKey: Keys.books),
           let decoded = try? JSONDecoder().decode([BookRecord].self, from: booksData) {
            self.books = decoded
        }

        reconcileLibraryWithDocuments()
        backfillMissingCovers()
    }

    // MARK: - Library

    var documentsDirectory: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var coversDirectory: URL {
        documentsDirectory.appendingPathComponent("Covers", isDirectory: true)
    }

    func bookURL(for book: BookRecord) -> URL {
        documentsDirectory.appendingPathComponent(book.fileName)
    }

    func coverURL(for book: BookRecord) -> URL? {
        guard let coverFileName = book.coverFileName, !coverFileName.isEmpty else {
            return nil
        }
        return coversDirectory.appendingPathComponent(coverFileName)
    }

    func coverImage(for book: BookRecord) -> UIImage? {
        if let cached = loadedCovers[book.id] {
            return cached
        }
        guard let url = coverURL(for: book),
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else {
            return nil
        }
        loadedCovers[book.id] = image
        return image
    }

    func importEPUBs(from urls: [URL]) {
        importError = nil
        var importedAny = false

        for url in urls {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            guard url.pathExtension.lowercased() == "epub" else {
                importError = "Apenas arquivos .epub são suportados."
                continue
            }

            do {
                let destination = uniqueDestinationURL(for: url.lastPathComponent)
                try fileManager.copyItem(at: url, to: destination)
                let metadata = EPUBParser.extractMetadata(from: destination)
                let bookID = UUID()
                let coverFileName = saveCoverData(metadata.coverImageData, for: bookID)
                let record = BookRecord(
                    id: bookID,
                    title: metadata.title,
                    fileName: destination.lastPathComponent,
                    addedAt: Date(),
                    coverFileName: coverFileName,
                    coverChecked: true
                )
                books.insert(record, at: 0)
                importedAny = true
            } catch {
                importError = "Falha ao importar \(url.lastPathComponent)."
            }
        }

        if importedAny {
            persistBooks()
        }
    }

    func deleteBook(_ book: BookRecord) {
        let url = bookURL(for: book)
        try? fileManager.removeItem(at: url)
        if let coverURL = coverURL(for: book) {
            try? fileManager.removeItem(at: coverURL)
        }
        loadedCovers.removeValue(forKey: book.id)
        books.removeAll { $0.id == book.id }
        positions.removeValue(forKey: book.fileName)
        if openBook?.id == book.id {
            closeBook()
        }
        persistBooks()
        persistPositions()
    }

    // MARK: - Navigation & Lifecycle

    func open(_ book: BookRecord) {
        importError = nil
        openBook = book
        brightnessController.enterReader()
    }

    func closeBook() {
        setSleepTimer(.off)
        openBook = nil
        brightnessController.restoreIfNeeded()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            if openBook != nil {
                brightnessController.enterReader()
            }
        case .inactive, .background:
            brightnessController.restoreIfNeeded()
        @unknown default:
            brightnessController.restoreIfNeeded()
        }
    }

    // MARK: - Reading Position

    func readingPosition(for book: BookRecord) -> ReadingPosition {
        positions[book.fileName] ?? .start
    }

    func saveReadingPosition(_ position: ReadingPosition, for book: BookRecord) {
        guard positions[book.fileName] != position else { return }
        positions[book.fileName] = position
        persistPositions()
    }

    // MARK: - Sleep Timer & Effective Appearance

    func setSleepTimer(_ option: SleepTimerOption) {
        timerTask?.cancel()
        timerTask = nil

        sleepTimerOption = option
        if option == .off {
            sleepTimerTotalSeconds = 0
            sleepTimerRemainingSeconds = 0
            return
        }

        sleepTimerTotalSeconds = option.seconds
        sleepTimerRemainingSeconds = option.seconds

        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                if self.sleepTimerRemainingSeconds > 0 {
                    self.sleepTimerRemainingSeconds -= 1
                } else {
                    self.timerTask = nil
                    return
                }
            }
        }
    }

    var effectiveDimmerOpacity: Double {
        guard sleepTimerOption != .off, sleepTimerTotalSeconds > 0 else {
            return dimmerOpacity
        }
        let progress = 1.0 - (Double(sleepTimerRemainingSeconds) / Double(sleepTimerTotalSeconds))
        let clampedProgress = min(max(progress, 0.0), 1.0)
        return min(0.85, dimmerOpacity + max(0.0, 0.85 - dimmerOpacity) * clampedProgress)
    }

    var effectiveTextRGB: (r: Double, g: Double, b: Double) {
        let base = palette.rgb
        guard sleepTimerOption != .off, sleepTimerTotalSeconds > 0 else {
            return base
        }

        let total = Double(sleepTimerTotalSeconds)
        let shiftWindow = min(total, max(total * 0.35, 300.0))
        let elapsedInWindow = max(0.0, shiftWindow - Double(sleepTimerRemainingSeconds))
        let t = min(1.0, elapsedInWindow / shiftWindow)

        let targetR = 66.0 / 255.0 // #420808
        let targetG = 8.0 / 255.0
        let targetB = 8.0 / 255.0

        return (
            r: base.r + (targetR - base.r) * t,
            g: base.g + (targetG - base.g) * t,
            b: base.b + (targetB - base.b) * t
        )
    }

    var effectiveTextColor: Color {
        let rgb = effectiveTextRGB
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    var effectiveTextUIColor: UIColor {
        let rgb = effectiveTextRGB
        return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
    }

    var formattedSleepTimerRemaining: String? {
        guard sleepTimerOption != .off else { return nil }
        let minutes = sleepTimerRemainingSeconds / 60
        let seconds = sleepTimerRemainingSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    // MARK: - Helpers

    private func reconcileLibraryWithDocuments() {
        let contents = (try? fileManager.contentsOfDirectory(
            at: documentsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        let epubURLs = contents.filter { $0.pathExtension.lowercased() == "epub" }
        let existingFileNames = Set(epubURLs.map(\.lastPathComponent))

        var updated = books.filter { existingFileNames.contains($0.fileName) }
        let knownFileNames = Set(updated.map(\.fileName))

        for url in epubURLs where !knownFileNames.contains(url.lastPathComponent) {
            let metadata = EPUBParser.extractMetadata(from: url)
            let bookID = UUID()
            let coverFileName = saveCoverData(metadata.coverImageData, for: bookID)
            updated.append(
                BookRecord(
                    id: bookID,
                    title: metadata.title,
                    fileName: url.lastPathComponent,
                    addedAt: Date(),
                    coverFileName: coverFileName,
                    coverChecked: true
                )
            )
        }

        if updated != books {
            books = updated
            persistBooks()
        }
    }

    private func backfillMissingCovers() {
        let targets: [(id: UUID, url: URL)] = books.compactMap { book in
            let needsCheck = book.coverChecked != true
            let missingFile: Bool
            if let coverURL = coverURL(for: book) {
                missingFile = !fileManager.fileExists(atPath: coverURL.path)
            } else {
                missingFile = false
            }
            guard needsCheck || missingFile else { return nil }
            return (book.id, bookURL(for: book))
        }

        guard !targets.isEmpty else { return }

        Task { [weak self] in
            let extracted = await Task.detached(priority: .utility) { () -> [(UUID, Data?)] in
                targets.map { target in
                    let metadata = EPUBParser.extractMetadata(from: target.url)
                    let jpeg = metadata.coverImageData.flatMap { AppState.prepareCoverJPEG(from: $0) }
                    return (target.id, jpeg)
                }
            }.value

            guard let self else { return }
            var changed = false
            for (bookID, jpegData) in extracted {
                guard let index = self.books.firstIndex(where: { $0.id == bookID }) else { continue }
                let savedFileName = self.writeCoverJPEG(jpegData, for: bookID)
                self.books[index].coverFileName = savedFileName
                self.books[index].coverChecked = true
                changed = true
            }
            if changed {
                self.persistBooks()
            }
        }
    }

    private func saveCoverData(_ data: Data?, for bookID: UUID) -> String? {
        guard let data, let jpeg = Self.prepareCoverJPEG(from: data) else {
            return nil
        }
        return writeCoverJPEG(jpeg, for: bookID)
    }

    private func writeCoverJPEG(_ jpegData: Data?, for bookID: UUID) -> String? {
        guard let jpegData else { return nil }
        let directory = coversDirectory
        if !fileManager.fileExists(atPath: directory.path) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let fileName = "\(bookID.uuidString).jpg"
        let url = directory.appendingPathComponent(fileName)
        do {
            try jpegData.write(to: url, options: .atomic)
            if let image = UIImage(data: jpegData) {
                loadedCovers[bookID] = image
            }
            return fileName
        } catch {
            return nil
        }
    }

    nonisolated private static func prepareCoverJPEG(from rawData: Data, maxDimension: CGFloat = 480) -> Data? {
        guard let image = UIImage(data: rawData) else { return nil }
        let originalSize = image.size
        guard originalSize.width > 0, originalSize.height > 0 else { return nil }

        let largestSide = max(originalSize.width, originalSize.height)
        let scale = largestSide > maxDimension ? (maxDimension / largestSide) : 1.0
        let targetSize = CGSize(
            width: max(1, (originalSize.width * scale).rounded()),
            height: max(1, (originalSize.height * scale).rounded())
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return resized.jpegData(compressionQuality: 0.82)
    }

    private func uniqueDestinationURL(for originalFileName: String) -> URL {
        let sanitized = originalFileName.isEmpty ? "livro.epub" : originalFileName
        let candidate = documentsDirectory.appendingPathComponent(sanitized)
        if !fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }

        let baseName = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var counter = 2
        while true {
            let nextName = "\(baseName)-\(counter).\(ext)"
            let nextURL = documentsDirectory.appendingPathComponent(nextName)
            if !fileManager.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            counter += 1
        }
    }

    private func persistBooks() {
        if let data = try? JSONEncoder().encode(books) {
            defaults.set(data, forKey: Keys.books)
        }
    }

    private func persistPositions() {
        if let data = try? JSONEncoder().encode(positions) {
            defaults.set(data, forKey: Keys.positions)
        }
    }
}
