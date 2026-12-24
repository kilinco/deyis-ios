import DeyisCore
import SwiftUI

/// Public SwiftUI root entry point for **Deyiş**, hosting the 4-tab Anatolian Manuscript experience.
public struct DeyisRootView: View {
    @State private var store: DeyisStore

    /// Launches the live production experience backed by bundled `sayings.sqlite` and local `user_state.sqlite`.
    public init() {
        self._store = State(initialValue: DeyisStore.live())
    }

    /// Launches `DeyisRootView` with an injected `DeyisStore` for deterministic previews or UI testing.
    public init(store: DeyisStore) {
        self._store = State(initialValue: store)
    }

    public var body: some View {
        TabView(selection: $store.selectedTab) {
            NavigationStack {
                DiscoverView(store: store)
                    .navigationDestination(for: Saying.self) { saying in
                        SayingDetailView(saying: saying, store: store)
                    }
            }
            .tabItem {
                Label("Keşfet", systemImage: "sparkles")
            }
            .tag(DeyisTab.discover)

            NavigationStack {
                SearchView(store: store)
                    .navigationDestination(for: Saying.self) { saying in
                        SayingDetailView(saying: saying, store: store)
                    }
            }
            .tabItem {
                Label("Ara", systemImage: "magnifyingglass")
            }
            .tag(DeyisTab.search)

            NavigationStack {
                QuizView(store: store)
                    .navigationDestination(for: Saying.self) { saying in
                        SayingDetailView(saying: saying, store: store)
                    }
            }
            .tabItem {
                Label("Anlam Avı", systemImage: "flame.fill")
            }
            .tag(DeyisTab.quiz)

            NavigationStack {
                NotebookView(store: store)
                    .navigationDestination(for: Saying.self) { saying in
                        SayingDetailView(saying: saying, store: store)
                    }
            }
            .tabItem {
                Label("Defterim", systemImage: "book.closed.fill")
            }
            .tag(DeyisTab.notebook)
        }
        .tint(DeyisPalette.iznikTurquoise)
    }
}
