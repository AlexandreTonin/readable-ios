import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UTType {
    static let epub = UTType(filenameExtension: "epub")
        ?? UTType("org.idpf.epub-container")
        ?? .data
}

struct LibraryView: View {
    @Environment(AppState.self) private var appState
    @State private var isImporting = false

    private let columns = [
        GridItem(.flexible(), spacing: 18),
        GridItem(.flexible(), spacing: 18)
    ]

    private var accentColor: Color {
        appState.palette.color
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Divider()
                    .background(accentColor.opacity(0.2))

                if appState.books.isEmpty {
                    emptyState
                } else {
                    bookGallery
                }

                if let error = appState.importError {
                    errorBanner(error)
                }
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.epub],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                appState.importEPUBs(from: urls)
            case .failure:
                appState.importError = "Não foi possível abrir o seletor de arquivos."
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Biblioteca")
                .font(.system(size: 18, weight: .regular, design: .serif))
                .foregroundStyle(accentColor)

            Spacer()

            Button {
                isImporting = true
            } label: {
                Text("+ Importar")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(accentColor.opacity(0.9))
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Color.black)
    }

    private var bookGallery: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                ForEach(appState.books) { book in
                    BookCoverTile(
                        book: book,
                        coverImage: appState.coverImage(for: book),
                        accentColor: accentColor,
                        coverTintColor: appState.palette.coverTintColor,
                        onOpen: { appState.open(book) },
                        onDelete: { appState.deleteBook(book) }
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(Color.black)
    }

    private var emptyState: some View {
        VStack {
            Spacer()
            Text("Nenhum livro importado")
                .font(.system(size: 15, weight: .regular, design: .serif))
                .foregroundStyle(accentColor.opacity(0.5))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(accentColor.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Color.black)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(accentColor.opacity(0.25))
                    .frame(height: 0.5)
            }
            .onTapGesture {
                appState.importError = nil
            }
    }
}

private struct BookCoverTile: View {
    let book: BookRecord
    let coverImage: UIImage?
    let accentColor: Color
    let coverTintColor: Color
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                coverView

                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title)
                        .font(.system(size: 14, weight: .regular, design: .serif))
                        .foregroundStyle(accentColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(book.fileName)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(accentColor.opacity(0.5))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("Remover", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var coverView: some View {
        let shape = RoundedRectangle(cornerRadius: 6)

        if let coverImage {
            Color.black
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    Image(uiImage: coverImage)
                        .resizable()
                        .scaledToFill()
                        .saturation(0.15)
                        .colorMultiply(coverTintColor)
                        .opacity(0.92)
                }
                .clipShape(shape)
                .overlay(
                    shape
                        .stroke(accentColor.opacity(0.28), lineWidth: 0.5)
                )
        } else {
            Color.black
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(accentColor.opacity(0.22))
                        .frame(width: 1)
                        .padding(.leading, 12)
                }
                .overlay {
                    Text(book.title)
                        .font(.system(size: 14, weight: .regular, design: .serif))
                        .foregroundStyle(accentColor.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .padding(.leading, 22)
                        .padding(.trailing, 14)
                        .padding(.vertical, 16)
                }
                .clipShape(shape)
                .overlay(
                    shape
                        .stroke(accentColor.opacity(0.32), lineWidth: 1)
                )
        }
    }
}
