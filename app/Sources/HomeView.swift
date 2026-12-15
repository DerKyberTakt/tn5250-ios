import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// What the connection editor is opened for.
struct EditorTarget: Identifiable {
    let id = UUID()
    var profile: ConnectionProfile
    var isNew: Bool
}

/// Where the project lives. The tip jar has no address yet: its row says so.
enum AppLinks {
    static let source = URL(string: "https://github.com/DerKyberTakt/tn5250-ios")
    static let author = URL(string: "https://github.com/DerKyberTakt")
    static let license = URL(string: "https://github.com/DerKyberTakt/tn5250-ios/blob/swift/LICENSE")
    static let tip: URL? = nil
}

/// The home screen. On top the saved connections in a frame that grows with them: a ring
/// around a connection says a session of it is open (green), connecting (yellow) or has lost
/// its connection (red). The open sessions lie below them as a deck of cards, each showing
/// the screen its session stands on. The foot of the screen is one line that stays: the
/// project's links, folded away behind a key, and a cup of coffee.
struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @State private var editor: EditorTarget?
    @State private var deleting: ConnectionProfile?
    @State private var showSettings = false
    @State private var showQuickScan = false
    @State private var showHelp = false
    @State private var tipNote = false
    /// The links of the project are folded out of the foot of the screen.
    @State private var aboutOpen = false
    /// The connection that shows its back: the actions.
    @State private var expandedID: UUID?
    /// The connection a finger is moving to another place.
    @State private var dragging: UUID?

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                layout(geo.size)
            }
            .background(
                ZStack {
                    BackdropView()
                    // The field of dots that answers every touch.
                    TouchFieldView()
                }
            )
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(verbatim: "CONNECTIONS")
                            .foregroundColor(Color(white: 0.82))
                        if !activeNote.isEmpty {
                            Text(verbatim: activeNote)
                                .foregroundColor(AppColors.accent)
                        }
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showHelp = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("How it works")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showQuickScan = true
                    } label: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .accessibilityLabel("Quick scan")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        editor = EditorTarget(profile: store.blankProfile(), isNew: true)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New connection")
                }
            }
            .sheet(item: $editor) { target in
                ConnectionEditor(profile: target.profile, isNew: target.isNew)
                    .environmentObject(store)
                    .environmentObject(sessions)
            }
            .sheet(isPresented: $showQuickScan) {
                QuickScanSheet()
                    .environmentObject(store)
                    .environmentObject(sessions)
            }
            .sheet(isPresented: $showHelp) {
                HelpView()
                    .environmentObject(sessions)
            }
            .alert("The tip jar is not open yet", isPresented: $tipNote) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Thank you for the thought. The app is free and stays free.")
            }
        }
        .onAppear(perform: appeared)
        // Settings open out of the gear: a circle grows from it until it covers the screen,
        // and folds back into it on Done.
        .circleReveal(isPresented: $showSettings, origin: UnitPoint(x: 0.07, y: 0.07)) {
            SettingsView(done: { showSettings = false })
                .environmentObject(store)
                .background(Color.black.ignoresSafeArea())
        }
    }

    // MARK: layout

    /// The connections above the deck of open sessions, the foot under both; on a phone that
    /// lies on its side the deck stands beside the connections. Without an open session the
    /// connections have the screen down to the foot.
    @ViewBuilder private func layout(_ size: CGSize) -> some View {
        if sessions.sessions.isEmpty {
            VStack(spacing: 0) {
                scroll(width: size.width)
                footer
            }
        } else if size.width > size.height && size.height < 520 {
            let panel = (size.width * 0.46).rounded()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    scroll(width: size.width - panel)
                    footer
                }
                deck(width: panel, height: size.height)
                    .frame(width: panel)
            }
        } else {
            let height = min(max((size.height - HomeStyle.footHeight - 12) * 0.46, 260), 470)
            VStack(spacing: 0) {
                // The connections end in a blurred line, not in an edge: the rows fade and blur
                // as they scroll down into it, and the open sessions stand below it.
                scroll(width: size.width, fade: HomeStyle.dividerHeight)
                    .overlay(alignment: .bottom) { DividerBand() }
                deck(width: size.width, height: height)
                footer
            }
        }
    }

    /// The part that scrolls: the connections. With a `fade` the bottom of that height lets
    /// the rows through less and less (the blur over it is the DividerBand), and the list ends
    /// above it, so the last row rests clear of the line.
    private func scroll(width: CGFloat, fade: CGFloat = 0) -> some View {
        // A wide screen keeps the frames at a width that reads well.
        let inner = min(width - 32, 760)
        return ScrollView {
            VStack(spacing: 16) {
                connections(width: inner)
            }
            .frame(width: max(inner, 200))
            .padding(.top, 8)
            .padding(.bottom, 20 + fade)
            .frame(maxWidth: .infinity)
        }
        .mask(fadeMask(fade))
    }

    /// Opaque down to `fade` above the bottom edge, then a gradient to a faint remainder.
    /// Without a fade the mask is plain.
    private func fadeMask(_ fade: CGFloat) -> some View {
        return VStack(spacing: 0) {
            Color.black
            if fade > 0 {
                LinearGradient(colors: [Color.black, Color.black.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
            }
        }
    }

    private func connections(width: CGFloat) -> some View {
        return WireFrame("") {
            if store.connections.isEmpty {
                emptyState
            } else {
                ForEach(store.connections) { profile in
                    card(profile)
                }
            }
            // Until the look around was finished once; after that it lives in How it works.
            if !store.demoDone {
                demoCard
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: store.connections.map { $0.id })
    }

    /// "2 active sessions" under the heading in the top bar; nothing while no session is
    /// connected.
    private var activeNote: String {
        let active = sessions.sessions.filter { $0.status.connected }.count
        if active == 0 { return "" }
        return active == 1 ? "1 active session" : "\(active) active sessions"
    }

    /// One connection. Held, it is lifted and can be dragged to another place in the list;
    /// the others make room as it passes.
    private func card(_ profile: ConnectionProfile) -> some View {
        return ConnectionCard(
            profile: profile,
            link: link(of: profile),
            expanded: expandedID == profile.id,
            toggle: {
                expandedID = expandedID == profile.id ? nil : profile.id
            },
            connect: { sessions.open(profile, store: store) },
            tool: { kind in sessions.openTool(kind, profile: profile, store: store) },
            edit: { editor = EditorTarget(profile: profile, isNew: false) },
            duplicate: { store.duplicate(profile) },
            delete: { deleting = profile }
        )
        .opacity(dragging == profile.id ? 0.45 : 1)
        .onDrag {
            Haptics.tap()
            dragging = profile.id
            expandedID = nil
            return NSItemProvider(object: profile.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ReorderDrop(target: profile.id, dragging: $dragging, store: store))
        // The question stands at the row it is about.
        .confirmationDialog("Delete this connection?", isPresented: Binding(
            get: { deleting?.id == profile.id },
            set: { shown in
                if !shown && deleting?.id == profile.id { deleting = nil }
            }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.remove(profile)
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text(verbatim: profile.title + " and its saved password are removed from this device.")
        }
    }

    /// The built-in demo system: a canned 5250 that needs no connection, for a first look
    /// and for whoever has no system at hand. The card goes when the look around was
    /// finished; How it works opens the demo after that.
    private var demoCard: some View {
        let open = sessions.sessions.contains { !$0.demoScene.isEmpty }
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            Haptics.tap()
            sessions.openTour()
        } label: {
            HStack(spacing: 12) {
                Robot(size: 20)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Demo system")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("Try the app with no connection.")
                        .font(.subheadline)
                        .foregroundColor(Color(white: 0.65))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Image(systemName: "play.fill")
                    .font(.system(size: 13))
                    .foregroundColor(AppColors.accent)
                    .frame(width: 36, height: 36)
                    .background(Color(white: 0.18))
                    .cornerRadius(9)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .background(HomeStyle.plate)
            .clipShape(shape)
            .overlay(shape.stroke(open ? LinkState.connected.color : LinkState.idle.color, lineWidth: open ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Demo system, no connection needed")
    }

    /// How a connection stands: the best of its sessions decides.
    private func link(of profile: ConnectionProfile) -> LinkState {
        let own = sessions.sessions.filter { $0.profile.id == profile.id }.map { LinkState.of($0) }
        if own.isEmpty { return .idle }
        if own.contains(.connected) { return .connected }
        if own.contains(.connecting) { return .connecting }
        return .lost
    }

    /// The open sessions as a deck at the bottom (or the side) of the screen. No frame and no
    /// heading: the screens stand on the background.
    private func deck(width: CGFloat, height: CGFloat) -> some View {
        // What the deck takes of the height besides the screens: the dots under it and some air.
        let room = height - 96 - SessionCard.barHeight
        // The floor under the screens takes a part of the height too.
        let card = max(150, min(width - 96, 580, room / (1 + SessionDeck.floorPart) * ScreenPainter.aspect))
        return SessionDeck(cardWidth: card.rounded())
            .clipped()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Open sessions")
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .frame(maxWidth: 792)
            .frame(maxWidth: .infinity)
    }

    /// The foot of the home screen, one line that stays where it is. The key on the left
    /// folds the links of the project out (source, author, license); they take the line and
    /// push the coffee to the right, where only its cup is left.
    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
                    aboutOpen.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 17))
                        .foregroundColor(.white)
                    FoldArrow(open: aboutOpen)
                }
                .padding(.horizontal, 11)
                .frame(height: HomeStyle.footHeight)
                .background(HomeStyle.plate)
                .cornerRadius(12)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(aboutOpen ? "Hide the links of the project" : "About this app")
            if aboutOpen {
                footerLink("chevron.left.forwardslash.chevron.right", "Source", AppLinks.source)
                footerLink("person.crop.circle", "GitHub", AppLinks.author)
                footerLink("doc.text", "License", AppLinks.license)
            }
            coffee
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: 792)
        .frame(maxWidth: .infinity)
    }

    /// The coffee: a line of text while the links are folded away, only the cup beside them.
    private var coffee: some View {
        Button {
            if let url = AppLinks.tip {
                UIApplication.shared.open(url)
            } else {
                tipNote = true
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 16))
                    .foregroundColor(HomeStyle.gold)
                if !aboutOpen {
                    Text("Buy me a cup of coffee")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    if AppLinks.tip == nil {
                        Text("Soon")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Color(white: 0.75))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color(white: 0.22))
                            .cornerRadius(6)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: HomeStyle.footHeight)
            .frame(maxWidth: aboutOpen ? nil : CGFloat.infinity, alignment: .leading)
            .background(HomeStyle.plate)
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Buy me a cup of coffee")
    }

    private func footerLink(_ icon: String, _ title: String, _ url: URL?) -> some View {
        Button {
            if let url = url { UIApplication.shared.open(url) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(AppColors.accent)
                Text(verbatim: title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: HomeStyle.footHeight)
            .background(HomeStyle.plate)
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
        .transition(.move(edge: .leading).combined(with: .opacity))
        .accessibilityLabel(Text(verbatim: title))
    }

    private func appeared() {
        let env = ProcessInfo.processInfo.environment
        // TN5250_UITEST_ABOUT folds the links of the project out (pictures in CI).
        if env["TN5250_UITEST_ABOUT"] != nil {
            // A moment after the first picture, the way a tap does it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { aboutOpen = true }
            }
        }
        // TN5250_UITEST_HELP opens the page that says what the keys do (pictures in CI).
        if env["TN5250_UITEST_HELP"] != nil { showHelp = true }
        // TN5250_UITEST_SETTINGS opens the settings (pictures in CI; TN5250_UITEST_SETTINGS_PAGE
        // names the page).
        if env["TN5250_UITEST_SETTINGS"] != nil { showSettings = true }
        // TN5250_UITEST_EXPAND turns the first connection over (pictures in CI).
        if env["TN5250_UITEST_EXPAND"] != nil && expandedID == nil {
            expandedID = store.connections.first?.id
        }
        // TN5250_UITEST_EDITOR opens the New connection editor (pictures in CI).
        if env["TN5250_UITEST_EDITOR"] != nil && editor == nil {
            editor = EditorTarget(profile: store.blankProfile(), isNew: true)
        }
    }

    private var deletingShown: Binding<Bool> {
        return Binding(get: { deleting != nil }, set: { shown in if !shown { deleting = nil } })
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack.badge.plus")
                .font(.system(size: 40))
                .foregroundColor(AppColors.accent)
            Text("No connections yet")
                .font(.headline)
            Text("Add the IBM i system you want to reach.")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button("Add a connection") {
                editor = EditorTarget(profile: store.blankProfile(), isNew: true)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// The surfaces of the home screen: they let a little of the photo behind them through.
enum HomeStyle {
    static let plate = Color(white: 0.10).opacity(0.86)
    static let wire = Color(white: 0.36)
    /// The tools of a connection (SQL, IFS) and the cup of coffee.
    static let gold = Color(red: 0.95, green: 0.76, blue: 0.30)
    /// The height of the one line at the foot of the screen.
    static let footHeight: CGFloat = 40
    /// The height of the blurred line between the connections and the open sessions.
    static let dividerHeight: CGFloat = 30
}

/// The line between the connections and the open sessions: a band of frosted glass that is
/// clear at its top and frosted at its bottom, so the rows that scroll down into it go out of
/// focus instead of ending at an edge. It depends on nothing but what stands behind it: it
/// does not move by itself. With Reduce Transparency it is a plain dark fade instead of glass.
struct DividerBand: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack(alignment: .bottom) {
            if reduceTransparency {
                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .mask(LinearGradient(colors: [Color.black.opacity(0), Color.black],
                                         startPoint: .top, endPoint: .bottom))
            }
            // A thin, faint rule at the bottom edge of the band.
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: HomeStyle.dividerHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The small green arrow beside the information key at the foot of the home screen. While
/// the links are folded away it beats mildly, to say there is something behind the key;
/// while they are out it points back and stands still.
struct FoldArrow: View {
    let open: Bool

    var body: some View {
        if open {
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColors.accent)
        } else {
            Beat()
        }
    }

    private struct Beat: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var out = false

        var body: some View {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColors.accent)
                .scaleEffect(out ? 1.3 : 1)
                .opacity(out ? 1 : 0.7)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: out)
                .onAppear {
                    // A picture of a test run shows it at rest.
                    if reduceMotion || Flair.testRun { return }
                    DispatchQueue.main.async { out = true }
                }
        }
    }
}

/// A frame of one thin line around a part of the home screen, its heading (when it has
/// one) inside the top left corner. It is as high as what stands in it.
struct WireFrame<Content: View>: View {
    let title: String
    let note: String
    let content: Content
    init(_ title: String, note: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty {
                HStack(spacing: 8) {
                    Text(verbatim: title.uppercased())
                        .foregroundColor(Color(white: 0.78))
                    if !note.isEmpty {
                        Text(verbatim: "-")
                            .foregroundColor(Color(white: 0.5))
                        Text(verbatim: note)
                            .foregroundColor(AppColors.accent)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(12)
        .background(shape.fill(Color.black.opacity(0.30)))
        .overlay(shape.stroke(HomeStyle.wire, lineWidth: 1))
    }
}

/// A row of the home screen dragged over another takes its place; the list follows the
/// finger, row by row.
struct ReorderDrop: DropDelegate {
    let target: UUID
    @Binding var dragging: UUID?
    let store: AppStore

    func dropEntered(info: DropInfo) {
        guard let id = dragging, id != target else { return }
        Haptics.tap()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            store.move(id, onto: target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// Two faces of one card. It turns over about its long axis, as a flap of a departure
/// board does: the front tips away and the back comes up. With Reduce Motion the faces
/// change without the turn.
struct Flip<Front: View, Back: View>: View, Animatable {
    /// 0 = the front, 180 = the back.
    private var angle: Double
    private let plain: Bool
    private let front: Front
    private let back: Back

    var animatableData: Double {
        get { return angle }
        set { angle = newValue }
    }

    init(turned: Bool, plain: Bool, @ViewBuilder front: () -> Front, @ViewBuilder back: () -> Back) {
        self.angle = turned ? 180 : 0
        self.plain = plain
        self.front = front()
        self.back = back()
    }

    var body: some View {
        ZStack {
            front
                .opacity(angle < 90 ? 1 : 0)
                .rotation3DEffect(.degrees(plain ? 0 : angle), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
                .allowsHitTesting(angle < 90)
                .accessibilityHidden(angle >= 90)
            back
                .opacity(angle < 90 ? 0 : 1)
                .rotation3DEffect(.degrees(plain ? 0 : angle - 180), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
                .allowsHitTesting(angle >= 90)
                .accessibilityHidden(angle < 90)
        }
    }
}

/// One connection as a card with two faces. The front: its badge, its name and host, and a
/// key that turns the card over. The back: Connect, Settings, Copy, SQL, IFS and Delete, each
/// as wide as the others, all in sight. On a narrow screen (iPhone) a tap on the front turns
/// the card too; on a wide one (iPad) a tap on the front connects.
struct ConnectionCard: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let profile: ConnectionProfile
    let link: LinkState
    /// The card shows its back.
    let expanded: Bool
    let toggle: () -> Void
    let connect: () -> Void
    let tool: (ToolKind) -> Void
    let edit: () -> Void
    let duplicate: () -> Void
    let delete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var narrow: Bool { return sizeClass == .compact }

    private static let height: CGFloat = 60

    var body: some View {
        Flip(turned: expanded, plain: reduceMotion) {
            face { front }
        } back: {
            face { back }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: expanded)
    }

    /// A face of the card: the plate and the ring in the colour of how the connection stands.
    private func face<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return content()
            .frame(maxWidth: .infinity)
            .frame(height: ConnectionCard.height)
            .background(HomeStyle.plate)
            .clipShape(shape)
            .overlay(shape.stroke(link.color, lineWidth: link == .idle ? 1 : 2))
            .contentShape(shape)
    }

    private var front: some View {
        HStack(spacing: 4) {
            summary
                .contentShape(Rectangle())
                .onTapGesture {
                    Haptics.tap()
                    if narrow {
                        toggle()
                    } else {
                        connect()
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(Text(verbatim: (narrow ? "" : "Connect to ") + profile.title
                                         + (link == .idle ? "" : ", " + link.word)))
            Button {
                Haptics.tap()
                toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color(white: 0.18))
                    .foregroundColor(Color(white: 0.7))
                    .cornerRadius(9)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show the actions")
            .accessibilityIdentifier("card-turn")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
    }

    /// The actions, all in sight, and the key that turns the card back.
    private var back: some View {
        HStack(spacing: 6) {
            tile("bolt.fill", "Connect", prominent: true, color: AppColors.accent, run: connect)
            tile("wrench.and.screwdriver", "Settings", color: AppColors.accent, run: edit)
            tile("plus.square.on.square", "Copy", color: AppColors.accent, run: duplicate)
            tile(ToolKind.sql.icon, "SQL", color: HomeStyle.gold) { tool(.sql) }
            tile(ToolKind.files.icon, "IFS", color: HomeStyle.gold) { tool(.files) }
            tile("trash", "Delete", color: .red, run: delete)
            Button {
                Haptics.tap()
                toggle()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 44)
                    .background(Color(white: 0.30))
                    .foregroundColor(.white)
                    .cornerRadius(9)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide the actions")
            .accessibilityIdentifier("card-back")
        }
        .padding(.horizontal, 8)
    }

    /// The badge, the display name with its lock and key, and the host line.
    private var summary: some View {
        let palette = Palette.of(profile.style)
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(uiColor: palette.background))
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(white: 0.3), lineWidth: 1)
                Text(verbatim: String(profile.title.prefix(2)).uppercased())
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(uiColor: palette.color(0)))
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: profile.title)
                        .font(.headline)
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if profile.tls {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundColor(Color(white: 0.65))
                            .accessibilityLabel("Encrypted")
                    }
                    if profile.savePassword {
                        Image(systemName: "key.fill")
                            .font(.caption)
                            .foregroundColor(Color(white: 0.65))
                            .accessibilityLabel("Bypass sign-on")
                    }
                }
                Text(verbatim: profile.subtitle)
                    .font(.subheadline)
                    .foregroundColor(Color(white: 0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
    }

    /// One action: an icon over its word.
    private func tile(_ icon: String, _ title: String, prominent: Bool = false, color: Color,
                      run: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            run()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .frame(height: 18)
                Text(verbatim: title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(prominent ? color : Color(white: 0.2))
            .foregroundColor(prominent ? .black : color)
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
    }
}

/// New connection and Edit connection.
struct ConnectionEditor: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    /// How the editor closes when it is not a sheet (the home screen rolls it away).
    /// Without it the editor dismisses itself.
    private let onClose: (() -> Void)?
    private let hadPassword: Bool
    @State private var profile: ConnectionProfile
    @State private var portText: String
    @State private var password = ""
    @State private var passwordTyped = false
    /// The password row shows dots and a Change button (a password is saved or was just set).
    @State private var masked: Bool
    @State private var removePassword = false
    @State private var changing = false
    @State private var newPassword = ""
    @State private var askDefaults: Bool
    @State private var defaultsApplied = false
    @State private var confirmDelete = false
    /// The device name block: own name or not, the typed part, a letter or a digit per session.
    @State private var useDevice: Bool
    @State private var deviceBase: String
    @State private var deviceLetter: Bool
    @State private var deviceDigit: Bool
    /// The page open in the editor (nil on an iPhone while the list shows).
    @State private var page: String? = nil

    init(profile: ConnectionProfile, isNew: Bool, onClose: (() -> Void)? = nil) {
        self.isNew = isNew
        self.onClose = onClose
        self.hadPassword = !isNew && Keychain.has(for: profile.id)
        let template = profile.deviceName.trimmingCharacters(in: .whitespaces)
        _useDevice = State(initialValue: !template.isEmpty)
        _deviceBase = State(initialValue: template.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "=", with: ""))
        _deviceLetter = State(initialValue: template.contains("*"))
        _deviceDigit = State(initialValue: template.contains("="))
        _profile = State(initialValue: profile)
        _portText = State(initialValue: String(profile.port))
        _askDefaults = State(initialValue: isNew)
        _masked = State(initialValue: !isNew && Keychain.has(for: profile.id))
    }

    /// The workstation name template the form describes ("" = the system assigns the name).
    private var deviceTemplate: String {
        let typed = deviceBase.trimmingCharacters(in: .whitespaces).uppercased()
        if !useDevice || typed.isEmpty { return "" }
        return typed + (deviceLetter ? "*" : "") + (deviceDigit ? "=" : "")
    }

    private var tlsBinding: Binding<Bool> {
        return Binding(get: { profile.tls }, set: { on in
            profile.tls = on
            if on && portText == "23" { portText = "992" }
            if !on && portText == "992" { portText = "23" }
            if !on { profile.trustAnyCertificate = false }
        })
    }

    private var hostIsEmpty: Bool {
        return profile.host.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func close() {
        if let onClose = onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    /// The pages of the editor, in the order of the side list.
    private var pages: [SettingsPage] {
        return [
            SettingsPage(id: "connection", title: "Connection", icon: "network", group: "Connection"),
            SettingsPage(id: "signon", title: "Sign-on", icon: "key", group: "Connection"),
            SettingsPage(id: "device", title: "Device name", icon: "desktopcomputer", group: "Connection"),
            SettingsPage(id: "screen", title: "Screen", icon: "rectangle.expand.vertical", group: "Appearance"),
            SettingsPage(id: "look", title: "Look", icon: "paintpalette", group: "Appearance"),
            SettingsPage(id: "scanner", title: "Barcode scanner", icon: "barcode.viewfinder", group: "Input")
        ]
    }

    /// The form of one page. All state lives in the editor, so Save works from any page.
    @ViewBuilder
    private func pageView(_ page: SettingsPage) -> some View {
        switch page.id {
        case "connection":
            Form {
                Section("Connection") {
                    LabeledContent("Host") {
                        TextField("name or address", text: $profile.host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Display name") {
                        TextField("optional", text: $profile.name)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle("Encrypted (TLS)", isOn: tlsBinding)
                    if profile.tls {
                        Picker("Certificate", selection: $profile.trustAnyCertificate) {
                            Text("From a public authority").tag(false)
                            Text("Its own (self-signed)").tag(true)
                        }
                    }
                    HStack {
                        Text("Port")
                        Spacer()
                        TextField("port", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }

                if !isNew {
                    Section {
                        Button("Delete connection", role: .destructive) {
                            confirmDelete = true
                        }
                    }
                }
            }
        case "signon":
            Form {
                Section {
                    LabeledContent("User") {
                        TextField("user profile", text: $profile.user)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    if masked {
                        HStack {
                            Text("Password")
                            Spacer()
                            Text(verbatim: "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}")
                                .foregroundColor(.secondary)
                            Button("Change") {
                                newPassword = ""
                                changing = true
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        LabeledContent("Password") {
                            SecureField("not saved", text: $password)
                                .multilineTextAlignment(.trailing)
                                .onChange(of: password) { value in
                                    // The first character switches bypass sign-on on; clearing it, off.
                                    let typed = !value.isEmpty
                                    if typed != passwordTyped {
                                        passwordTyped = typed
                                        profile.savePassword = typed
                                    }
                                }
                        }
                    }
                    Toggle("Bypass sign-on", isOn: $profile.savePassword)
                        .disabled(!masked && password.isEmpty)
                    if masked {
                        Button("Remove the saved password", role: .destructive) {
                            masked = false
                            removePassword = true
                            password = ""
                            passwordTyped = false
                            profile.savePassword = false
                        }
                    }
                } header: {
                    Text("Sign-on")
                } footer: {
                    Text("Bypass sign-on fills in the sign-on screen and presses Enter. The password stays in the keychain of this device, never in iCloud.")
                }
            }
        case "device":
            Form {
                Section {
                    Toggle("Own device name", isOn: $useDevice)
                    if useDevice {
                        LabeledContent("Name") {
                            TextField("for example MYDEVICE", text: $deviceBase)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                        }
                        Toggle("Add a letter per session (A, B, C)", isOn: $deviceLetter)
                        Toggle("Add a number per session (0 to 9)", isOn: $deviceDigit)
                        if !deviceTemplate.isEmpty {
                            LabeledContent("First session", value: DeviceName.expand(deviceTemplate, user: profile.user, ordinal: 0))
                        }
                    }
                } header: {
                    Text("Device name")
                } footer: {
                    Text("Off: the system names the session (QPADEV and a number). On: your own name, at most 10 letters and digits; &USERN in the name stands for the user. With a letter or a number, each session of this connection gets its own name, and a name that is in use moves on to the next one.")
                }
            }
        case "screen":
            Form {
                Section {
                    Toggle("Wide screen (27 x 132)", isOn: $profile.wide)
                    Toggle("Enhanced interface", isOn: $profile.enhanced)
                    CodePagePicker(codePage: $profile.codePage)
                } header: {
                    Text("Screen")
                } footer: {
                    Text("Wide screen: programs that can use 132 columns, like SEU and PDM, show more of each line. Enhanced interface: windows, choices, push buttons and scroll bars of a program become controls to tap. Both apply from the next connection.")
                }
            }
        case "look":
            Form {
                if askDefaults {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Bring over your default style?", systemImage: "paintpalette")
                                .font(.headline)
                            Text("Theme, cursor, screen size and code page from your defaults.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            HStack(spacing: 12) {
                                Button("Yes") {
                                    store.defaults.apply(to: &profile)
                                    defaultsApplied = true
                                    askDefaults = false
                                }
                                .buttonStyle(.borderedProminent)
                                Button("No") {
                                    askDefaults = false
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else if defaultsApplied {
                    Section {
                        Label("Default style applied", systemImage: "checkmark.circle.fill")
                            .foregroundColor(AppColors.accent)
                    }
                }

                Section("Look") {
                    StyleFields(style: $profile.style)
                    if !isNew {
                        Button("Copy the defaults into this connection") {
                            store.defaults.apply(to: &profile)
                        }
                    }
                }
            }
        default:
            Form {
                Section("Barcode scanner") {
                    ScanFields(style: $profile.style)
                }
            }
        }
    }

    var body: some View {
        SettingsColumns(
            title: isNew ? "New connection" : "Edit connection",
            pages: pages,
            selection: $page,
            detail: { page in pageView(page) },
            toolbar: {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(hostIsEmpty)
                }
            }
        )
        .roomySheet()
        .confirmationDialog("Delete this connection?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.remove(profile)
                close()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Change password", isPresented: $changing) {
            SecureField("New password", text: $newPassword)
            Button("Save") {
                if !newPassword.isEmpty {
                    password = newPassword
                    masked = true
                    removePassword = false
                }
                newPassword = ""
            }
            Button("Cancel", role: .cancel) {
                newPassword = ""
            }
        } message: {
            Text("What do you want to change your password to?")
        }
    }

    private func save() {
        var p = profile
        p.host = profile.host.trimmingCharacters(in: .whitespaces)
        p.name = profile.name.trimmingCharacters(in: .whitespaces)
        p.user = profile.user.trimmingCharacters(in: .whitespaces)
        p.deviceName = deviceTemplate
        if let port = Int(portText), port > 0, port < 65536 {
            p.port = port
        } else {
            p.port = p.tls ? 992 : 23
        }
        // The password is kept whether bypass sign-on is on or off; only Remove deletes it.
        if !password.isEmpty {
            Keychain.set(password, for: p.id)
        } else if removePassword {
            Keychain.delete(for: p.id)
        }
        let hasPassword = !password.isEmpty || (hadPassword && !removePassword)
        if !hasPassword {
            p.savePassword = false
        }
        p.autoSignOn = false
        password = ""
        store.upsert(p)
        sessions.profileChanged(p)
        close()
    }
}

/// The defaults for new connections and the app-wide switches.
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// When set, Done calls this instead of dismissing (the screen is shown in an overlay).
    var done: (() -> Void)? = nil
    /// The page open in the settings (nil on an iPhone while the list shows).
    @State private var page: String? = nil

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return short + " (" + build + ")"
    }

    /// Closes the screen: the caller's `done` when it shows this in an overlay, else dismiss.
    private func finish() {
        if let done = done {
            done()
        } else {
            dismiss()
        }
    }

    /// The pages of the settings, in the order of the side list.
    private var pages: [SettingsPage] {
        return [
            SettingsPage(id: "defaults", title: "New connections", icon: "plus.rectangle.on.rectangle", group: "Defaults"),
            SettingsPage(id: "scanner", title: "Barcode scanner", icon: "barcode.viewfinder", group: "Defaults"),
            SettingsPage(id: "passwords", title: "Passwords", icon: "key", group: "Security"),
            SettingsPage(id: "sessions", title: "Sessions", icon: "arrow.triangle.2.circlepath", group: "Behaviour"),
            SettingsPage(id: "keyboard", title: "Keyboard", icon: "keyboard", group: "Input"),
            SettingsPage(id: "home", title: "Home screen", icon: "photo", group: "Appearance"),
            SettingsPage(id: "about", title: "About", icon: "info.circle", group: "About")
        ]
    }

    /// The form of one page.
    @ViewBuilder
    private func pageView(_ page: SettingsPage) -> some View {
        switch page.id {
        case "defaults":
            Form {
                Section {
                    StyleFields(style: $store.defaults.style)
                    Toggle("Wide screen (27 x 132)", isOn: $store.defaults.wide)
                    Toggle("Enhanced interface", isOn: $store.defaults.enhanced)
                    CodePagePicker(codePage: $store.defaults.codePage)
                } header: {
                    Text("Defaults for new connections")
                } footer: {
                    Text("A new connection can take these over. Connections you already have keep their own settings.")
                }
            }
        case "scanner":
            Form {
                Section("Barcode scanner defaults") {
                    ScanFields(style: $store.defaults.style)
                }
            }
        case "passwords":
            Form {
                Section {
                    Toggle("Ask for \(DeviceAuth.name) first", isOn: $store.confirmBeforePassword)
                } header: {
                    Text("Saved passwords")
                } footer: {
                    Text("Before the app types a saved password into a sign-on screen.")
                }
            }
        case "sessions":
            Form {
                Section {
                    Toggle("Reconnect when the app comes back", isOn: $store.reconnectOnReturn)
                    Toggle("Keep the screen on in a session", isOn: $store.keepAwake)
                } header: {
                    Text("Sessions")
                } footer: {
                    Text("iOS pauses an app shortly after you leave it or the device locks, and the host may end a session that does not answer. The app keeps its connections alive for a short look at another app; a session that was lost anyway is connected again when you return. With bypass sign-on it signs on again; the job you were in has ended or waits as a disconnected job, as the system is set up. Keep the screen on: the device does not lock itself while a session is in front.")
                }


                Section {
                    Toggle("Haptic feedback", isOn: $store.haptics)
                } footer: {
                    Text("A vibration for keys, hotspots, scans, input errors, the host's alarm and a new connection. iPhone only: an iPad has no vibration motor.")
                }
            }
        case "keyboard":
            Form {
                Section {
                    KeyboardChoices()
                } header: {
                    Text("Keyboard")
                } footer: {
                    Text("The TN5250 keyboards have nothing between a key and the screen: no autocorrect, no suggestions. On an iPad the function keys also stand in two rows above the keyboard.")
                }
                Section {
                    Toggle("Function key strip", isOn: $store.hardwareStrip)
                } header: {
                    Text("Keyboard attached")
                } footer: {
                    Text("With a keyboard attached the app shows none on the screen, only a small strip with F1 to F24 at the foot of a session; an arrow on it folds the strip away. Off, the key bar stays as it is.")
                }
                Section {
                    Picker("Show", selection: $store.retroDesk) {
                        ForEach(DeskMode.allCases) { mode in
                            Text(verbatim: mode.title).tag(mode)
                        }
                    }
                } header: {
                    Text("Retro desk")
                } footer: {
                    Text("A session as an old display station: the screen in a beige monitor on the upper half, a 122-key keyboard with F13 to F24 above F1 to F12 on the lower half. On a foldable iPhone it comes up by itself when the phone stands half open like a small laptop. The keys are English (US).")
                }
            }
        case "home":
            Form {
                Section {
                    BackdropFields()
                } header: {
                    Text("Home screen background")
                } footer: {
                    Text("A blurred copy of the photo stands behind the home screen; without one, a soft evening sky does. iOS does not let an app see the wallpaper of the device, so the photo is picked here. Only the blurred copy is kept, on this device.")
                }
            }
        default:
            Form {
                // The name of the app, drawn in characters: a lens runs over it once.
                Section {
                    LensLogo()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.black)
                        .listRowInsets(EdgeInsets())
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    if let url = AppLinks.source {
                        Link(destination: url) {
                            Label("Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    if let url = AppLinks.license {
                        Link(destination: url) {
                            Label("License: AGPL-3.0", systemImage: "doc.text")
                        }
                    }
                    if let url = Feedback.issueURL() {
                        Link(destination: url) {
                            Label("Report a problem", systemImage: "exclamationmark.bubble")
                        }
                    }
                    Button("Watch the introduction again") {
                        store.introSeen = false
                        finish()
                    }
                    Button("Show the welcome setup again") {
                        store.onboarded = false
                        finish()
                    }
                }
            }
        }
    }

    var body: some View {
        SettingsColumns(
            title: "Settings",
            pages: pages,
            selection: $page,
            detail: { page in pageView(page) },
            toolbar: {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }
                }
            }
        )
        .roomySheet()
    }
}
