import SwiftUI
import UIKit

struct ReaderView: View {
    @Environment(AppState.self) private var appState
    let record: BookRecord

    @State private var book: EPUBBook?
    @State private var loadError: String?
    @State private var isLoading = true

    @State private var chapterIndex = 0
    @State private var pageIndex = 0
    @State private var anchorCharacterOffset = 0
    @State private var chapterAttributedString = NSAttributedString()
    @State private var currentPageSlice = NSAttributedString()
    @State private var pages: [NSRange] = []
    @State private var pageContainerSize: CGSize = .zero

    @State private var showOverlay = false
    @State private var pageOpacity = 1.0

    private var textColor: Color {
        appState.effectiveTextColor
    }

    private var controlColor: Color {
        appState.effectiveTextColor
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLoading {
                ProgressView()
                    .tint(textColor)
            } else if let error = loadError {
                errorView(error)
            } else {
                readerContent
            }

            // Dimmer layer over reading text (up to 85% black)
            Color.black
                .opacity(appState.effectiveDimmerOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Tap zones when overlay is hidden
            if !showOverlay && !isLoading && loadError == nil {
                tapZones
            }

            // Minimal controls overlay
            if showOverlay {
                controlsOverlay
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task(id: record.id) {
            await loadBook()
        }
        .onChange(of: appState.fontSize) { _, _ in
            repaginateKeepingAnchor()
        }
    }

    private var readerContent: some View {
        GeometryReader { proxy in
            let horizontalPadding: CGFloat = 28
            let topPadding: CGFloat = 16
            let bottomPadding: CGFloat = 16
            let availableSize = CGSize(
                width: max(0, proxy.size.width - horizontalPadding * 2),
                height: max(0, proxy.size.height - topPadding - bottomPadding)
            )

            CoreTextPageView(
                pageAttributedString: currentPageSlice,
                textColor: appState.effectiveTextUIColor
            )
            .opacity(pageOpacity)
            .frame(width: availableSize.width, height: availableSize.height)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .onAppear {
                if pageContainerSize != availableSize {
                    pageContainerSize = availableSize
                    repaginateKeepingAnchor()
                }
            }
            .onChange(of: availableSize) { _, newSize in
                if pageContainerSize != newSize {
                    pageContainerSize = newSize
                    repaginateKeepingAnchor()
                }
            }
        }
    }

    private var tapZones: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            let width = max(proxy.size.width, 1)
                            let x = value.location.x
                            if x < width / 3 {
                                previousPage()
                            } else if x > width * 2 / 3 {
                                nextPage()
                            } else {
                                showOverlay = true
                            }
                        }
                )
        }
        .ignoresSafeArea()
    }

    private var controlsOverlay: some View {
        ZStack {
            // Tap outside controls to dismiss
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    showOverlay = false
                }

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomPanel
            }
            .ignoresSafeArea(edges: .bottom)

            // Cap dimmer over controls so overlay never flashes brightly and stays legible at 85%
            Color.black
                .opacity(min(appState.effectiveDimmerOpacity, 0.55))
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                appState.closeBook()
            } label: {
                Text("← Biblioteca")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(controlColor)
                    .padding(.vertical, 8)
                    .padding(.trailing, 12)
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.black)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(controlColor.opacity(0.22))
                .frame(height: 0.5)
        }
    }

    private var bottomPanel: some View {
        @Bindable var state = appState

        return VStack(alignment: .leading, spacing: 18) {
            paletteRow
            dimmerRow(binding: $state.dimmerOpacity)
            fontSizeRow
            sleepTimerRow
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 34)
        .background(Color.black)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(controlColor.opacity(0.22))
                .frame(height: 0.5)
        }
    }

    private var paletteRow: some View {
        HStack(spacing: 10) {
            Text("Paleta")
                .font(.system(size: 13))
                .foregroundStyle(controlColor.opacity(0.75))
                .frame(width: 54, alignment: .leading)

            ForEach(SleepPalette.allCases) { option in
                let isSelected = appState.palette == option
                Button {
                    appState.palette = option
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(option.color)
                            .frame(width: 8, height: 8)
                        Text(option.label)
                            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(controlColor.opacity(isSelected ? 1.0 : 0.6))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(controlColor.opacity(isSelected ? 0.85 : 0.22), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
    }

    private func dimmerRow(binding: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Dimmer")
                    .font(.system(size: 13))
                    .foregroundStyle(controlColor.opacity(0.75))
                Spacer()
                Text("\(Int(round(appState.dimmerOpacity * 100)))%")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(controlColor.opacity(0.85))
            }

            Slider(value: binding, in: 0.0...0.85)
                .tint(controlColor)
        }
    }

    private var fontSizeRow: some View {
        HStack {
            Text("Fonte")
                .font(.system(size: 13))
                .foregroundStyle(controlColor.opacity(0.75))

            Spacer()

            Text("\(Int(appState.fontSize)) pt")
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(controlColor.opacity(0.85))
                .padding(.trailing, 8)

            HStack(spacing: 8) {
                Button {
                    appState.fontSize = max(14.0, appState.fontSize - 2.0)
                } label: {
                    Text("A−")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(controlColor.opacity(appState.fontSize <= 14.0 ? 0.3 : 1.0))
                        .frame(width: 44, height: 32)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(controlColor.opacity(0.3), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(appState.fontSize <= 14.0)

                Button {
                    appState.fontSize = min(30.0, appState.fontSize + 2.0)
                } label: {
                    Text("A+")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(controlColor.opacity(appState.fontSize >= 30.0 ? 0.3 : 1.0))
                        .frame(width: 44, height: 32)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(controlColor.opacity(0.3), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(appState.fontSize >= 30.0)
            }
        }
    }

    private var sleepTimerRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sono")
                    .font(.system(size: 13))
                    .foregroundStyle(controlColor.opacity(0.75))
                Spacer()
                if let remaining = appState.formattedSleepTimerRemaining {
                    Text(remaining)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(controlColor.opacity(0.85))
                }
            }

            HStack(spacing: 8) {
                ForEach(SleepTimerOption.allCases) { option in
                    let isSelected = appState.sleepTimerOption == option
                    Button {
                        appState.setSleepTimer(option)
                    } label: {
                        Text(option.label)
                            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(controlColor.opacity(isSelected ? 1.0 : 0.6))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(controlColor.opacity(isSelected ? 0.85 : 0.22), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Text(message)
                .font(.system(size: 15, design: .serif))
                .foregroundStyle(textColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                appState.closeBook()
            } label: {
                Text("Voltar à Biblioteca")
                    .font(.system(size: 14))
                    .foregroundStyle(textColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(textColor.opacity(0.4), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Loading & Pagination

    private func loadBook() async {
        isLoading = true
        loadError = nil

        let url = appState.bookURL(for: record)
        let savedPosition = appState.readingPosition(for: record)

        do {
            let parsed = try await Task.detached(priority: .userInitiated) {
                try EPUBParser.parseBook(at: url)
            }.value

            book = parsed
            let clampedChapter = min(max(savedPosition.chapterIndex, 0), max(0, parsed.chapters.count - 1))
            chapterIndex = clampedChapter
            pageIndex = max(0, savedPosition.pageIndex)
            anchorCharacterOffset = max(0, savedPosition.characterOffset)
            isLoading = false

            if pageContainerSize.width > 40 && pageContainerSize.height > 40 {
                paginateChapter(at: chapterIndex, target: .characterOffset(anchorCharacterOffset))
            }
        } catch {
            loadError = error.localizedDescription
            isLoading = false
        }
    }

    private enum PaginationTarget {
        case firstPage
        case lastPage
        case characterOffset(Int)
    }

    private func repaginateKeepingAnchor() {
        guard book != nil,
              pageContainerSize.width > 40,
              pageContainerSize.height > 40 else {
            return
        }
        paginateChapter(at: chapterIndex, target: .characterOffset(anchorCharacterOffset))
    }

    private func paginateChapter(at index: Int, target: PaginationTarget) {
        guard let book, index >= 0, index < book.chapters.count else { return }
        guard pageContainerSize.width > 40, pageContainerSize.height > 40 else { return }

        let chapter = book.chapters[index]
        let attributed = PagePaginator.buildAttributedString(
            for: chapter,
            fontSize: CGFloat(appState.fontSize),
            textColor: appState.effectiveTextUIColor
        )
        let computedPages = PagePaginator.paginate(
            attributedString: attributed,
            containerSize: pageContainerSize
        )

        chapterIndex = index
        chapterAttributedString = attributed
        pages = computedPages

        let newPageIndex: Int
        switch target {
        case .firstPage:
            newPageIndex = 0
        case .lastPage:
            newPageIndex = max(0, computedPages.count - 1)
        case .characterOffset(let offset):
            newPageIndex = PagePaginator.pageIndex(forCharacterOffset: offset, in: computedPages)
        }

        pageIndex = newPageIndex
        updateCurrentPageSlice()
        persistCurrentPosition()
    }

    private func updateCurrentPageSlice() {
        guard !pages.isEmpty, pageIndex >= 0, pageIndex < pages.count else {
            currentPageSlice = NSAttributedString()
            anchorCharacterOffset = 0
            return
        }
        let range = pages[pageIndex]
        if range.length > 0 && range.location + range.length <= chapterAttributedString.length {
            currentPageSlice = chapterAttributedString.attributedSubstring(from: range)
            anchorCharacterOffset = range.location
        } else {
            currentPageSlice = NSAttributedString()
            anchorCharacterOffset = 0
        }
    }

    private func nextPage() {
        guard let book else { return }
        if pageIndex + 1 < pages.count {
            pageIndex += 1
            updateCurrentPageSlice()
            persistCurrentPosition()
            triggerSubtleFade()
        } else if chapterIndex + 1 < book.chapters.count {
            paginateChapter(at: chapterIndex + 1, target: .firstPage)
            triggerSubtleFade()
        }
    }

    private func previousPage() {
        if pageIndex > 0 {
            pageIndex -= 1
            updateCurrentPageSlice()
            persistCurrentPosition()
            triggerSubtleFade()
        } else if chapterIndex > 0 {
            paginateChapter(at: chapterIndex - 1, target: .lastPage)
            triggerSubtleFade()
        }
    }

    private func triggerSubtleFade() {
        pageOpacity = 0.65
        withAnimation(.easeOut(duration: 0.12)) {
            pageOpacity = 1.0
        }
    }

    private func persistCurrentPosition() {
        appState.saveReadingPosition(
            ReadingPosition(
                chapterIndex: chapterIndex,
                pageIndex: pageIndex,
                characterOffset: anchorCharacterOffset
            ),
            for: record
        )
    }
}
