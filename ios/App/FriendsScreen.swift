import SwiftUI

// Friends (0.25): the friend list, requests waiting, and adding someone. Opened from the home (Next trip first's
// bar, Live around you's round button) and from Settings › Friends. Follows the phone's light or dark.
//
// (0.31, "Map first") With an account it's a map: friends' faces where they are (ringed in their vehicle's colour,
// campus in the accent), their routes drawn, and a sheet over it: "Friends · + Add", requests, a card per friend,
// Chats · Groups · Compare, what's going on now (waits, campus, delays, free time, the live link), and More (your
// name and picture, your trips, your timetable, extras, the leaderboard, requests you sent). Nothing of 0.30 went:
// it moved into the sheet, its tiles and More's pages.
//
// (0.40.2) No second map: Friends is a sheet over the home map, as search is (0.40). Half up, the home map shows the
// faces (`FriendsOnMap`) and stays usable; pulled up, the whole list; swiped down, gone. Pages push in the sheet's own
// NavigationStack (the back swipe as everywhere). Opened away from the home map (Settings, the station home), the
// same sheet, full height.

/// (0.31) A page of the Friends screen's More list (or its "+ Add").
enum FriendsPage: String, Hashable, CaseIterable {
    case add, trips, timetable, extras, waiting

    /// (0.50.0) `FriendsNav`'s code for it.
    var code: String {
        switch self {
        case .trips: return "mytrips"
        case .timetable: return "mytimetable"
        default: return rawValue
        }
    }
}

struct FriendsScreen: View {
    @ObservedObject private var store = FriendStore.shared
    @ObservedObject private var chats = FriendChats.shared
    @ObservedObject private var extras = FriendExtrasStore.shared
    @ObservedObject private var routes = FriendRoutes.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var sheet: Sheet?
    @State private var confirmDelete = false
    @State private var pasteWrong = false
    /// (0.50.0, overhaul 3.4) Where you are (`FriendsNav`): the list, a person's page and its part, one detail.
    @State private var nav = FriendsNav.State()
    /// The one-time questions (trips, timetable) are asked once per opening: "Not now" or a swipe leaves them for next time.
    @State private var askedTrips = false
    @State private var askedTimetable = false
    @ObservedObject private var onMap = FriendsOnMap.shared

    /// (0.46.0) The Friends tab: a page of its own, not a sheet (no Done; the tab tapped again goes back to its top).
    let asTab: Bool
    @ObservedObject private var tabs = TabStore.shared

    /// (0.50.0) `overMap` went with the Friends sheet over the home map: Friends is its own tab, its faces on the Trips
    /// map (`FriendsOnMap`), and away from the tabs (over a ride) a sheet at full height.
    init(overMap: Bool = false, asTab: Bool = false) {
        self.asTab = asTab
    }

    enum Sheet: String, Identifiable {
        case myCode, scan, create, restore, backup, profile, travel, newGroup, timetable
        var id: String { rawValue }
    }

    /// The navigation stack's path, from `nav` (a link tapped or a swipe back goes through `FriendsNav`).
    private var path: Binding<[FriendsRoute]> {
        Binding(get: { nav.pages.compactMap(FriendsRoute.init(code:)) },
                set: { r in nav = FriendsNav.reduce(nav, .path(r.map(\.code))).state })
    }

    private func go(_ a: FriendsNav.Action) { nav = FriendsNav.reduce(nav, a).state }

    /// From the list (or a link): `code`'s page with nothing over it.
    private func open(_ code: String) {
        nav = FriendsNav.reduce(FriendsNav.State(), .push(code)).state
    }

    var body: some View {
        NavigationStack(path: path) {
            root
                .navigationDestination(for: FriendsRoute.self) { r in destination(r) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(DS.page)
        // a face tapped on the Trips map: their page (the tab switches to Friends)
        .onChange(of: onMap.tapped, initial: true) { _, id in
            guard let id else { return }
            onMap.tapped = nil
            if asTab { tabs.open(.friends) }
            open("friend:" + id)
        }
        .onChange(of: tabs.toTop[.friends] ?? 0) { _, _ in if asTab { go(.top) } }
        // a friend removed (or a group left): their pages go
        .onChange(of: store.book?.friends.map(\.id) ?? []) { _, ids in
            if let k = FriendsNav.personKey(nav), !FriendsNav.isGroup(k), !ids.contains(k) { go(.gone(k)) }
        }
        // the shapes of friends' rides, for the Trips map and their pages
        .task(id: tripIds.joined(separator: ",")) { await routes.load(tripIds) }
        // (0.27) a chat to open (a notification tapped, a friend's "Message")
        .onChange(of: chats.toOpen, initial: true) { _, k in openChat(k) }
        .tint(DS.accentText)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .followsSystemScheme()
        // while this is open and the app in front: a look at the relay every 30 s (nothing when it's closed); (power P3,
        // 2.7) every 60 s in Low Power Mode while no trip is docked, starting or riding (`QuietExtras.friendsEvery`)
        .task(id: scene == .active) {
            guard scene == .active else { return }
            await store.sync(.now)
            while !Task.isCancelled {
                let every: TimeInterval = QuietExtras.friendsEvery(quiet: PowerQuiet.now, every: 30)
                try? await Task.sleep(nanoseconds: UInt64(every * 1_000_000_000))
                if Task.isCancelled { break }
                await store.sync(.screen)
            }
        }
        .sheet(item: $sheet) { s in sheetView(s) }
        // (0.26) with the first friend, once: what friends see of your trips, and the switch
        .task(id: store.book?.friends.count ?? 0) { await askAboutTripsOnce() }
        // (0.28) then, once: what friends see of your timetable, and the switch
        .task(id: "\(store.book?.friends.count ?? 0)|\(store.travelAnswered)|\(sheet == nil)") { await askAboutTimetableOnce() }
        .sheet(item: $store.opened) { code in FriendAddSheet(code: code) }
        .confirmationDialog("Delete your friends account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete my friends account", role: .destructive) { Task { await store.deleteAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your friends are told, the relay forgets your account, and your backup code stops working.")
        }
    }

    private var root: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.s12) {
                if store.hasAccount {
                    sheetContent
                } else {
                    if store.movedAway { movedNote }
                    FriendsIntroCard(make: { sheet = .create }, restore: { sheet = .restore })
                }
            }
            .padding(.horizontal, DS.s16).padding(.top, DS.s8).padding(.bottom, DS.s24)
        }
        .refreshable { await store.sync(.now) }
        .background(DS.page.ignoresSafeArea())
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.hasAccount {
                ToolbarItem(placement: .topBarLeading) { accountMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { go(.push(FriendsPage.add.code)) } label: { Image(systemName: "person.badge.plus") }
                        .accessibilityLabel("Add a friend")
                }
            }
            if !asTab {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        switch s {
        case .myCode: MyFriendCodeSheet().presentationDetents([.large])
        case .scan: ScanFriendSheet(found: { code in openLater(code) })
        case .create: FriendCreateSheet()
        case .restore: FriendRestoreSheet()
        case .backup: FriendBackupSheet()
        case .profile: FriendProfileSheet()
        case .travel: TravelConsentSheet()
        case .newGroup: NewGroupSheet(made: { id in openLaterChat(ChatKey.group(id)) })
        case .timetable: TimetableConsentSheet()
        }
    }

    /// The part of the person's page in front (Chat · Trips · Timetable).
    private func part(_ key: String) -> Binding<String> {
        Binding(get: { FriendsNav.personKey(nav) == key ? (nav.part ?? FriendsNav.firstPart(key)) : FriendsNav.firstPart(key) },
                set: { p in withAnimation(DS.quick) { go(.part(p)) } })
    }

    @ViewBuilder private func destination(_ r: FriendsRoute) -> some View {
        switch r {
        case .person(let k): FriendPersonPage(key: k, part: part(k))
        case .friend(let id): FriendPersonPage(key: id, part: part(id))
        case .chat(let k), .compare(let k): FriendPersonPage(key: k, part: part(k))
        case .group(let id): GroupInfoView(id: id)
        case .compareDay(let key, let day): CompareDayView(key: key, dayKey: day)
        case .leaderboard: FriendsLeaderboardScreen()
        case .page(let p): page(p)
        }
    }

    @ViewBuilder private func page(_ p: FriendsPage) -> some View {
        switch p {
        case .add: FriendsSectionPage(title: "Add a friend") { addCard }
        case .trips: FriendsSectionPage(title: "Your trips") { MyTripsCard(explain: { sheet = .travel }) }
        case .timetable: FriendsSectionPage(title: "Your timetable") { MyTimetableCard(explain: { sheet = .timetable }) }
        case .extras: FriendsSectionPage(title: "Extras") { ExtrasSwitchesCard() }
        case .waiting: FriendsSectionPage(title: "Requests you sent") { waitingCard(store.book?.outgoing ?? []) }
        }
    }

    private func openChat(_ k: String?) {
        guard let k else { return }
        chats.toOpen = nil
        open("chat:" + k)
    }

    private func openLaterChat(_ k: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            open("chat:" + k)
        }
    }

    private func askAboutTripsOnce() async {
        guard store.hasFriends, !store.travelAnswered, !askedTrips else { return }
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard store.hasFriends, !store.travelAnswered, !askedTrips, sheet == nil, store.opened == nil else { return }
        askedTrips = true
        sheet = .travel
    }

    /// (0.40.2: the question can be swiped away or left with "Not now"; it comes back the next time Friends opens.)
    private func askAboutTimetableOnce() async {
        guard store.hasFriends, store.travelAnswered, !FriendTimetables.shared.answered, !askedTimetable, sheet == nil else { return }
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard store.hasFriends, store.travelAnswered, !FriendTimetables.shared.answered, !askedTimetable, sheet == nil, store.opened == nil else { return }
        askedTimetable = true
        sheet = .timetable
    }

    /// (after the scanner's sheet has gone, so the next one can come up)
    private func openLater(_ code: FriendStore.OpenedCode) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            store.opened = code
        }
    }

    private var movedNote: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            DSNote(icon: "iphone.slash", text: "Your friends account was restored on another phone, so this one was signed out. To use it here again, restore it with your backup code (that signs the other phone out).")
            DSQuietButton(title: "OK", action: { store.dismissMoved() })
        }
    }

    // MARK: the account

    private var tripIds: [String] { store.travelling().compactMap(\.state.trip) }

    private var accountMenu: some View {
        Menu {
            Button { sheet = .profile } label: { Label("Name and picture", systemImage: "person.crop.circle") }
            Button { sheet = .backup } label: { Label("Backup code", systemImage: "key") }
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete my friends account", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle").font(.body.weight(.semibold))
        }
        .accessibilityLabel("Your friends account")
    }

    // MARK: the sheet

    @ViewBuilder private var sheetContent: some View {
        let b: FriendBook? = store.book
        let friends: [Friend] = b?.sortedFriends ?? []
        VStack(alignment: .leading, spacing: DS.s12) {
            if store.movedAway { movedNote }
            if let b, !b.incoming.isEmpty { requestsCard(b.incoming) }
            // (0.50.0, overhaul 3.4) one list: who's on the way, then friends and groups, their chats as rows
            if friends.isEmpty { emptyCard } else { FriendsOneList(newGroup: { sheet = .newGroup }) }
            // (0.29) waits for you, your own wait, who's on campus, delays on rides you share
            WaitsForYouPanel()
            MyWaitCard(panel: true)
            CampusNowCard()
            SharedDelaysCard()
            // (0.30) free time together today, and the live link while a trip runs
            FreeTodayCard()
            LiveLinkCard()
            moreCard(b, friends: friends)
            // (0.35) today's fastest and slowest trip, when there's one
            if !friends.isEmpty { TodayRankCard(compact: true) }
            if !friends.isEmpty { FriendsTogetherCard() }
            LiveLinkCard(idleNote: true)
            statusLine
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            Text("No friends yet. Show a friend your code, or send them your link.")
                .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            DSQuietButton(title: "Add a friend", icon: "person.badge.plus", full: true) { go(.push(FriendsPage.add.code)) }
            // (0.30.1) a bot to try it all with
            TestFriendAddCard()
        }
        .dsPanel()
    }

    /// More: your name and picture, your trips, your timetable, extras, requests you sent.
    private func moreCard(_ b: FriendBook?, friends: [Friend]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DSHeader(title: "More").padding(.bottom, DS.s4)
            Button { sheet = .profile } label: {
                FriendRowLabel(name: (b?.myName ?? "").isEmpty ? "You" : (b?.myName ?? "You"), id: "me", picture: store.myPicture,
                               detail: "You · your name and picture") { chevron }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !friends.isEmpty {
                moreRow("Your trips", icon: "location.north.line.fill", detail: tripsDetail, to: .trips)
                moreRow("Your timetable", icon: "calendar", detail: FriendTimetables.shared.on ? "Shared with friends" : "Not shared", to: .timetable)
                moreRow("Extras", icon: "switch.2", detail: "On campus, the wake-up buddy and more", to: .extras)
            }
            if let out = b?.outgoing, !out.isEmpty {
                moreRow("Requests you sent", icon: "paperplane", detail: out.count == 1 ? "1 waiting for an answer" : "\(out.count) waiting for an answer", to: .waiting)
            }
        }
        .dsPanel(padding: DS.s12)
    }

    private var tripsDetail: String {
        if !store.travelAnswered { return "Off until you say yes" }
        if store.travelPaused { return "Paused for everyone" }
        return "Shown while a trip runs"
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary)
    }

    private func moreRow(_ title: String, icon: String, detail: String, to p: FriendsPage) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(DS.divider)
            NavigationLink(value: FriendsRoute.page(p)) {
                HStack(spacing: DS.s12) {
                    Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(DS.accentText)
                        .frame(width: 44, height: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(DS.bodyStrong).foregroundStyle(DS.text)
                        Text(detail).font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: DS.s8)
                    chevron
                }
                .padding(.vertical, DS.s8)
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: the cards (in the sheet, or on More's pages)

    private func requestsCard(_ list: [FriendRequest]) -> some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            DSHeader(title: "Want to be friends", sub: "\(list.count)")
            ForEach(list) { r in FriendRequestRow(request: r, picture: store.pictures[r.id]) }
        }
        .dsPanel()
    }

    private func waitingCard(_ list: [FriendRequest]) -> some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            DSHeader(title: "Waiting for an answer")
            if list.isEmpty {
                Text("Nothing waiting.").font(DS.sub).foregroundStyle(DS.secondary)
            }
            ForEach(list) { r in
                FriendRowLabel(name: r.name, id: r.id, picture: store.pictures[r.id],
                               detail: "Asked \(FriendDates.day(r.at)) · arrives when \(r.name) opens Haltewekker") {
                    Button("Cancel") { Task { await store.cancel(r.id) } }
                        .font(DS.subStrong).foregroundStyle(DS.accentText)
                        .frame(minWidth: DS.hit, minHeight: DS.hit)
                        .accessibilityLabel("Cancel the request to \(r.name)")
                }
            }
        }
        .dsPanel()
    }

    private var addCard: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            DSHeader(title: "Add a friend")
            Text("Together, show your code and let them scan it. Apart, send your link through any chat app.")
                .font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            DSQuietButton(title: "Show my code", icon: "qrcode", full: true) { sheet = .myCode }
            DSQuietButton(title: "Scan a code", icon: "qrcode.viewfinder", full: true) { sheet = .scan }
            if let link = store.shareLink {
                ShareLink(item: link, subject: Text("My Haltewekker friend code"), message: Text("Add me as a friend in Haltewekker")) {
                    shareLabel
                }
                .buttonStyle(DSPressStyle())
            }
            PasteButton(payloadType: String.self) { strings in
                Task { @MainActor in paste(strings.first ?? "") }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            .frame(maxWidth: .infinity, minHeight: DS.hit)
            .accessibilityHint("Adds a friend from a link you copied")
            if pasteWrong {
                Text("That isn’t a Haltewekker friend link.").font(DS.footnote).foregroundStyle(DS.warning)
            }
            // (0.30.1) a bot to try it all with
            if store.hasAccount { TestFriendAddCard() }
        }
        .dsPanel()
    }

    private var shareLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.and.arrow.up").font(.subheadline.weight(.semibold))
            Text("Send my link").font(DS.subStrong).lineLimit(2)
        }
        .foregroundStyle(DS.accentText)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: DS.hit)
        .background(DS.surface3, in: Capsule())
    }

    private func paste(_ text: String) {
        if let c = FriendLink.parse(text) {
            pasteWrong = false
            store.opened = FriendStore.OpenedCode(card: c.card, name: c.name)
        } else {
            pasteWrong = true
        }
    }

    private var statusLine: some View {
        let checked: String
        if store.offline { checked = "Can’t reach the relay right now." }
        else if let t = store.lastChecked { checked = "Checked at \(Fmt.hhmm(t))." }
        else { checked = "Checking…" }
        return Text("\(checked) There are no push notifications: requests, messages and friends’ trips come in when Haltewekker is open (it checks every 30 seconds while this screen is open, every few seconds in a chat, and every minute on your own trips) and now and then in the background.")
            .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.s4)
    }
}

/// (0.31) A page pushed from the Friends sheet (Chats, Groups, Compare, More's): its card on the page's colour.
struct FriendsSectionPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.s12) { content() }
                .padding(.horizontal, DS.s16).padding(.top, DS.s8).padding(.bottom, DS.s24)
        }
        .background(DS.page.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// No account yet: what Friends is, and the two ways in.
struct FriendsIntroCard: View {
    let make: () -> Void
    let restore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s16) {
            Image(systemName: "person.2.fill")
                .font(.title2.weight(.semibold)).foregroundStyle(DS.onAccent)
                .frame(width: 56, height: 56).background(DS.accent, in: Circle())
                .accessibilityHidden(true)
            Text("Travel with friends").font(DS.title).foregroundStyle(DS.text).accessibilityAddTraits(.isHeader)
            Text("Add friends with a code or a link, see when they’re on their way, chat (in groups too), send each other trips, compare timetables and meet halfway.")
                .font(DS.body).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
            point("lock.fill", "Locked end to end: only you and your friends can read what you share. Not even the Haltewekker relay can.")
            point("person.crop.circle", "Just a name and a picture you choose. No email, no phone number, nobody can search for you.")
            point("bell.slash", "No push notifications: requests and messages show up when you open the app, or on a trip.")
            DSPrimaryButton(title: "Make my friend code", icon: "qrcode", action: make)
            DSQuietButton(title: "I have a backup code", icon: "key", full: true, action: restore)
        }
        .dsPanel(padding: DS.s20)
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: DS.s12) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(DS.accentText)
                .frame(width: 22).accessibilityHidden(true)
            Text(text).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A request waiting for you: yes, or no (quietly, or blocking them).
struct FriendRequestRow: View {
    let request: FriendRequest
    let picture: Data?
    @ObservedObject private var store = FriendStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            FriendRowLabel(name: request.name, id: request.id, picture: picture, detail: "Asked \(FriendDates.day(request.at))") { EmptyView() }
            HStack(spacing: DS.s8) {
                Button { Task { await store.accept(request.id) } } label: {
                    Text("Accept").font(DS.subStrong).foregroundStyle(DS.onAccent)
                        .frame(maxWidth: .infinity, minHeight: DS.hit)
                        .background(DS.accent, in: Capsule())
                }
                .buttonStyle(DSPressStyle())
                .accessibilityLabel("Accept \(request.name)")
                Menu {
                    Button("Decline") { Task { await store.decline(request.id, block: false) } }
                    Button("Decline and block", role: .destructive) { Task { await store.decline(request.id, block: true) } }
                } label: {
                    Text("Decline").font(DS.subStrong).foregroundStyle(DS.accentText)
                        .frame(maxWidth: .infinity, minHeight: DS.hit)
                        .background(DS.surface3, in: Capsule())
                }
                .accessibilityLabel("Decline \(request.name)")
            }
            Text("\(request.name) isn’t told if you decline.").font(DS.footnote).foregroundStyle(DS.secondary)
        }
    }
}

/// A friend's page: what they see of you, and their "Show my trips" switch.
struct FriendSeesCard: View {
    let friend: Friend
    @ObservedObject private var store = FriendStore.shared
    @ObservedObject private var tt = FriendTimetables.shared

    private var timetableOn: Binding<Bool> {
        Binding(get: { !tt.off.contains(friend.id) }, set: { tt.setShares(friend.id, $0) })
    }

    private var timetableNote: String {
        if tt.off.contains(friend.id) { return "\(friend.name) doesn’t see your timetable." }
        if !tt.answered { return "Not shared with anyone until you say yes in Friends › Your timetable." }
        if !tt.on { return "Off for everyone in Friends › Your timetable." }
        return "Your classes for the next two weeks (when, what, which room), the stops and station nearest your home and your school. Never your address."
    }

    private var on: Binding<Bool> {
        Binding(get: { friend.showsTrips }, set: { store.setShowTrips(friend.id, $0) })
    }

    private var note: String {
        if !friend.showsTrips { return "\(friend.name) doesn’t see your trips." }
        if !store.travelAnswered { return "Your trips aren’t shown to anyone until you say yes in Friends › Your trips." }
        if store.travelPaused { return "Paused for everyone in Friends › Your trips." }
        return "While a trip runs and you’re on board: what you’re on, where you are, when you arrive and your coach. Nothing when no trip runs."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            DSHeader(title: "What \(friend.name) sees")
            Text("Your name and picture, and what you write to them.")
                .font(DS.sub).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: on) {
                Text("Show my trips to \(friend.name)").font(DS.bodyStrong).foregroundStyle(DS.text)
            }
            .tint(DS.accent)
            .frame(minHeight: DS.hit)
            Text(note).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            Divider().overlay(DS.divider)
            Toggle(isOn: timetableOn) {
                Text("Share my timetable with \(friend.name)").font(DS.bodyStrong).foregroundStyle(DS.text)
            }
            .tint(DS.accent)
            .frame(minHeight: DS.hit)
            Text(timetableNote).font(DS.sub).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
            Divider().overlay(DS.divider)
            // (0.29) the wake-up buddy: off by default, per friend
            BuddySwitch(friend: friend)
        }
        .dsPanel()
    }
}

/// Someone's code, opened (scanned, pasted or from a link): send them a friend request.
struct FriendAddSheet: View {
    let code: FriendStore.OpenedCode
    @ObservedObject private var store = FriendStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var result: FriendBook.Added?
    @State private var busy = false
    @State private var creating = false

    private var name: String { code.name.isEmpty ? "your friend" : code.name }

    var body: some View {
        NavigationStack {
            VStack(spacing: DS.s16) {
                FriendAvatar(name: code.name.isEmpty ? "?" : code.name, id: code.id, size: 96)
                Text(code.name.isEmpty ? "A friend code" : code.name)
                    .font(DS.title).foregroundStyle(DS.text).multilineTextAlignment(.center)
                Text(message).font(DS.body).foregroundStyle(DS.text).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if result == nil {
                    if store.hasAccount {
                        DSPrimaryButton(title: busy ? "Sending…" : "Send friend request", icon: "person.badge.plus") { send() }
                            .disabled(busy)
                    } else {
                        DSPrimaryButton(title: "Make my friend code first", icon: "qrcode") { creating = true }
                    }
                } else {
                    DSPrimaryButton(title: "Done") { dismiss() }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.s16).padding(.vertical, DS.s24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DS.page.ignoresSafeArea())
            .navigationTitle("Add a friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if result == nil { Button("Cancel") { dismiss() } } } }
        }
        .tint(DS.accentText)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $creating) { FriendCreateSheet(then: { send() }) }
    }

    private var message: String {
        switch result {
        case nil:
            return store.hasAccount
                ? "Haltewekker sends \(name) a friend request. \(name.capitalizedFirst) sees it the next time they open the app (there are no notifications)."
                : "To add \(name), first make your own friend code: a name and, if you like, a picture."
        case .sent?: return "Request sent. It arrives when \(name) opens Haltewekker."
        case .alreadyAsked?: return "Asked again. It arrives when \(name) opens Haltewekker."
        case .accepted?: return "\(name.capitalizedFirst) had asked you already: you’re friends now."
        case .alreadyFriends?: return "You’re already friends."
        case .yourself?: return "That’s your own code."
        }
    }

    private func send() {
        busy = true
        Task {
            result = await store.add(code)
            busy = false
        }
    }
}

/// Friends › Backup code.
struct FriendBackupSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                BackupCodeView().padding(.horizontal, DS.s16).padding(.vertical, DS.s24)
            }
            .background(DS.page.ignoresSafeArea())
            .navigationTitle("Backup code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(DS.accentText)
    }
}

/// Settings › Friends (in either look): opens the Friends screen.
struct FriendsSettingsSection: View {
    @ObservedObject private var store = FriendStore.shared
    @Environment(\.inTabs) private var inTabs
    @State private var open = false
    var body: some View {
        Section {
            // (0.46.0) with the tabs, Friends is a tab: this row goes there (no Friends sheet over the You tab)
            Button { if inTabs { TabStore.shared.open(.friends) } else { open = true } } label: {
                HStack {
                    Label("Friends", systemImage: "person.2")
                    Spacer()
                    if store.badge > 0 {
                        Text("\(store.badge)").font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.onAccent)
                            .padding(.horizontal, 8).padding(.vertical, 2).background(DS.accent, in: Capsule())
                            .accessibilityLabel("\(store.badge) new")
                    }
                }
            }
            .settingsAnchor("friends.open")
            .sheet(isPresented: $open) { FriendsScreen() }
            // (0.30.1) a bot to try Friends with
            if store.hasAccount { TestFriendSettingsRow().settingsAnchor("friends.test") }
        } footer: {
            Text(store.hasAccount
                 ? "Your friends, chats and groups, requests, your code and your backup code. A test friend is a bot on this phone to try every Friends feature with; it never goes in your backup."
                 : "Add friends with a code or a link. Locked end to end; nothing to sign up for.")
        }
    }
}

/// (0.50.0, overhaul 3.4) The Friends tab's one list (`FriendsList`): who's on the way now (travelling, then on
/// campus), then friends and groups together, the latest chat first; each row says where they are or the last line,
/// with what's new. A row opens the person's page (a friend's on Trips, a group's on its chat). It replaces the row of
/// cards and the Chats, Groups and Compare tiles (and their pages): a chat is a part of the person's page.
struct FriendsOneList: View {
    let newGroup: () -> Void
    @ObservedObject private var store = FriendStore.shared
    @ObservedObject private var chats = FriendChats.shared
    @ObservedObject private var extras = FriendExtrasStore.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            list(now: tl.date)
        }
    }

    private func list(now: Date) -> some View {
        let friends: [Friend] = store.book?.sortedFriends ?? []
        let groups: [FriendGroup] = store.groups.shown
        let moving: [String: FriendTravelSeen] = Dictionary(store.travelling(now: now).map { ($0.from, $0) }, uniquingKeysWith: { a, _ in a })
        let campus: [String: CampusState] = Dictionary(extras.onCampus(now: now).map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        var rows: [FriendsList.Row] = friends.map { f -> FriendsList.Row in
            FriendsList.Row(key: f.id, moving: moving[f.id]?.sent.timeIntervalSince1970, campus: campus[f.id] != nil,
                            last: chats.book.chat(f.id)?.last?.at.timeIntervalSince1970)
        }
        rows += groups.map { g -> FriendsList.Row in
            FriendsList.Row(key: ChatKey.group(g.id), last: chats.book.chat(ChatKey.group(g.id))?.last?.at.timeIntervalSince1970)
        }
        let sections: FriendsList.Sections = FriendsList.sections(rows)
        return VStack(alignment: .leading, spacing: DS.s8) {
            if !sections.now.isEmpty {
                header("On the way now")
                DS.RowGroup { rowsView(sections.now, moving: moving, campus: campus, now: now) }
            }
            header(sections.now.isEmpty ? "Friends and groups" : "Everyone")
            DS.RowGroup {
                rowsView(sections.rest, moving: moving, campus: campus, now: now)
                if !sections.rest.isEmpty { DS.Divider() }
                Button(action: newGroup) {
                    HStack(spacing: DS.s12) {
                        Image(systemName: "person.3").font(DS.icon(DS.iconM)).foregroundStyle(DS.accentText)
                            .frame(width: 40, height: 40).background(DS.surface3, in: Circle())
                            .accessibilityHidden(true)
                        Text("New group").font(DS.bodyStrong).foregroundStyle(DS.accentText)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, DS.s16).padding(.vertical, DS.s8)
                    .frame(maxWidth: .infinity, minHeight: DS.hit, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .accessibilityHint("To chat, compare timetables and meet halfway with a few friends at once")
            }
        }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(DS.footnoteStrong).foregroundStyle(DS.secondary).textCase(.uppercase)
            .padding(.horizontal, DS.s4).padding(.top, DS.s4)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func rowsView(_ keys: [String], moving: [String: FriendTravelSeen], campus: [String: CampusState], now: Date) -> some View {
        ForEach(keys, id: \.self) { k in
            NavigationLink(value: FriendsRoute.person(k)) {
                row(k, travel: moving[k], campus: campus[k], now: now)
                    .padding(.horizontal, DS.s16)
                    .background(DS.surface)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            if k != keys.last { DS.Divider() }
        }
    }

    private func row(_ k: String, travel: FriendTravelSeen?, campus: CampusState?, now: Date) -> some View {
        let n: Int = chats.unread(k)
        let gid: String? = ChatKey.groupId(k)
        let g: FriendGroup? = gid.flatMap { store.group($0) }
        let name: String = g?.name ?? store.name(k)
        let pic: Data? = gid.map { store.groupPictures[$0] } ?? store.pictures[k]
        let avatarId: String = gid.map { "g-\($0)" } ?? k
        let ring: Color = travel.map { DS.mode(train: $0.state.isTrain, mode: $0.state.mode, line: $0.state.line ?? "") }
            ?? (campus != nil ? DS.accent : Color.clear)
        let stale: Bool = travel.map { TravelAge.freshness($0, now: now) == .stale } ?? false
        return HStack(spacing: DS.s12) {
            FriendAvatar(name: name, id: avatarId, picture: pic)
                .overlay(Circle().stroke(ring, lineWidth: 2.5).padding(-2.5))
                .opacity(stale ? 0.7 : 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(2)
                    if TestFriendBot.shared.isBot(k) { TestFriendTag() }
                }
                Text(detail(k, group: g, travel: travel, campus: campus)).font(DS.footnote).monospacedDigit()
                    .foregroundStyle(DS.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: DS.s8)
            if n > 0 {
                Text("\(n)").font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.onAccent)
                    .padding(.horizontal, 8).padding(.vertical, 2).background(DS.accent, in: Capsule())
                    .accessibilityLabel("\(n) new")
            } else {
                Image(systemName: "chevron.right").font(DS.icon(DS.iconS)).foregroundStyle(DS.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, DS.s8)
        .frame(minHeight: 60)
    }

    /// Where they are (on the way, on campus), else the chat's last line, else who it is.
    private func detail(_ k: String, group g: FriendGroup?, travel: FriendTravelSeen?, campus: CampusState?) -> String {
        if let t = travel {
            let line: String = TravelWords.cardLine(t.state)
            return TravelWords.cardTime(t.state).map { line + " · " + $0 } ?? line
        }
        if let c = campus { return CampusWords.since(c) }
        let me: String = store.myAccount ?? ""
        if let last = chats.book.chat(k)?.last {
            let said: String = ChatWords.preview(last, me: me, name: { store.name($0) }, group: g != nil)
            let d: String = Fmt.hhmm(last.at) + " · " + said
            return g?.out == .removed ? "You’re no longer in it · " + d : d
        }
        if let g { return g.out == .removed ? "You’re no longer in it" : "\(g.roster.members.count) people" }
        if let f = store.book?.friend(k) { return "Friends since \(FriendDates.day(f.since))" }
        return ""
    }
}
