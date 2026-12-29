import SwiftUI

/// A list and the page opened from it: one over the other on a phone, side by side where there is room (an open iPhone
/// Duo, an iPad). The links and `navigationDestination`s of the list stay as they are: the system shows what they open
/// in the second column, and keeps it open when the phone is folded.
struct ListAndPage<Content: View, Empty: View>: View {
    /// For a list that opens its pages by a path of its own. Such a list is shown in here only side by side.
    var path: Binding<NavigationPath>?
    @ViewBuilder var list: Content
    /// The second column while nothing is open.
    @ViewBuilder var empty: Empty

    var body: some View {
        // Read before the columns are made: given a new width later, the system may lay the list over the page.
        GeometryReader { proxy in
            columns(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing)
                // The reader stops at the status bar of an iPad; the columns keep clear of it by themselves.
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    private func columns(width: CGFloat) -> some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            list
                .listStyle(.insetGrouped)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(ListAndPageLayout.listWidth(in: width))
        } detail: {
            Group {
                if let path {
                    NavigationStack(path: path) { empty }
                } else {
                    NavigationStack { empty }
                }
            }
            // With a page that asks for more than is left, the system lays the list over it.
            .navigationSplitViewColumnWidth(min: ListAndPageLayout.leastPage, ideal: max(width - ListAndPageLayout.listWidth(in: width), ListAndPageLayout.leastPage))
        }
        .navigationSplitViewStyle(.balanced)
        .environment(\.backgroundWidth, width)
    }
}

nonisolated enum ListAndPageLayout {
    /// The least a page asks for. While an open iPhone Duo held upright unfolds, the list is still wide and leaves 250 points:
    /// a page that asks for more gets the list laid over it, and it stays there.
    static let leastPage: CGFloat = 240

    /// Up to the middle, where an iPhone Duo folds, so that no row lies across it. A larger screen leaves the rest to the page.
    static func listWidth(in width: CGFloat) -> CGFloat { min(max(width / 2, 320), 480) }
}

/// A row that leads to a page: a link in a stack, and beside the second column a button that puts the page there.
struct PageLink<Value: Hashable, Label: View>: View {
    var value: Value
    /// Nil is a link.
    var open: (() -> Void)?
    @ViewBuilder var label: Label

    var body: some View {
        if let open {
            Button(action: open) {
                label
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: value) { label }
        }
    }
}

/// The second column before anything is opened.
struct EmptyPage: View {
    var text: LocalizedStringKey
    var symbol: String
    /// Nothing to choose from yet: the list says what to do.
    var isSilent = false
    /// The title of the page that takes this place by itself. Without a bar here it would come without its title and buttons.
    var title: LocalizedStringKey?

    var body: some View {
        ZStack {
            SpectraBackground()
            if !isSilent {
                ContentUnavailableView {
                    Label { Text(text).font(.headline).foregroundStyle(SpectraStyle.secondaryText) } icon: { Image(systemName: symbol) }
                }
            }
        }
        .modifier(PageTitle(title: title))
    }

    private struct PageTitle: ViewModifier {
        var title: LocalizedStringKey?

        func body(content: Content) -> some View {
            if let title {
                content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            } else {
                content
            }
        }
    }
}
