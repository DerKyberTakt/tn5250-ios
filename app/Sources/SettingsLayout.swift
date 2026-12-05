import SwiftUI

/// One page of a settings screen: a row in the side list, a form on the right.
struct SettingsPage: Identifiable, Hashable {
    let id: String
    let title: String
    /// SF Symbol shown in the side list.
    let icon: String
    /// The named group the row sits under in the side list.
    let group: String
}

/// A settings screen in two columns, like the settings of the VS Code extension: a side
/// list of pages in named groups, and the chosen page next to it. On an iPhone the same
/// list is the first screen and a chosen page is pushed.
///
/// Toolbar: SwiftUI shows toolbar items only for the column they are attached to, and a
/// toolbar put on the NavigationSplitView itself is not reliable on iOS 16. So the caller
/// passes its toolbar items in `toolbar`; they go on the side list (always visible on an
/// iPad and the first screen on an iPhone) and, on compact width only, also on the pushed
/// page, where the side list is hidden. On regular width the detail keeps just the breadcrumb.
struct SettingsColumns<Detail: View, Bar: ToolbarContent>: View {
    let title: String
    let pages: [SettingsPage]
    @Binding var selection: String?
    let detail: (SettingsPage) -> Detail
    let barItems: () -> Bar

    @Environment(\.horizontalSizeClass) private var sizeClass

    init(title: String,
         pages: [SettingsPage],
         selection: Binding<String?>,
         @ViewBuilder detail: @escaping (SettingsPage) -> Detail,
         @ToolbarContentBuilder toolbar: @escaping () -> Bar) {
        self.title = title
        self.pages = pages
        self._selection = selection
        self.detail = detail
        self.barItems = toolbar
    }

    /// The group names in the order they first appear in `pages`.
    private var groups: [String] {
        var seen: [String] = []
        for page in pages where !seen.contains(page.group) {
            seen.append(page.group)
        }
        return seen
    }

    private var selectedPage: SettingsPage? {
        guard let id = selection else { return nil }
        return pages.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(groups, id: \.self) { group in
                    Section(LocalizedStringKey(group)) {
                        ForEach(pages.filter { $0.group == group }) { page in
                            Label(LocalizedStringKey(page.title), systemImage: page.icon)
                                .tag(page.id)
                        }
                    }
                }
            }
            .navigationTitle(LocalizedStringKey(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { barItems() }
        } detail: {
            if let page = selectedPage {
                detailColumn(page)
            } else {
                Text("Choose a page")
                    .foregroundColor(.secondary)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            // Pictures in CI: TN5250_UITEST_SETTINGS_PAGE names the page to open.
            let env = ProcessInfo.processInfo.environment
            if let id = env["TN5250_UITEST_SETTINGS_PAGE"], pages.contains(where: { $0.id == id }) {
                selection = id
            } else if selection == nil && sizeClass == .regular {
                selection = pages.first?.id
            }
        }
    }

    /// The chosen page with its title, breadcrumb and toggle look.
    @ViewBuilder
    private func detailColumn(_ page: SettingsPage) -> some View {
        let content = detail(page)
            .navigationTitle(LocalizedStringKey(page.title))
            .navigationBarTitleDisplayMode(.inline)
            .toggleStyle(PrismToggleStyle())
            .toolbar {
                ToolbarItem(placement: .principal) {
                    MorphBreadcrumb(trail: [title, page.title]) { index in
                        if index == 0 { selection = nil }
                    }
                }
            }
        if sizeClass == .compact {
            content.toolbar { barItems() }
        } else {
            content
        }
    }
}

extension View {
    /// Gives a sheet room on an iPad (iOS 18 and later); older systems keep the default size.
    @ViewBuilder
    func roomySheet() -> some View {
        if #available(iOS 18.0, *) {
            self.presentationSizing(.page)
        } else {
            self
        }
    }
}
