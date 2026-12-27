import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let book = appState.openBook {
                ReaderView(record: book)
            } else {
                LibraryView()
            }
        }
    }
}
