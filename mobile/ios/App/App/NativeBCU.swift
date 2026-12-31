import SwiftUI
import AVFoundation
import Vision
import UniformTypeIdentifiers

// MARK: - Bag Room: BCU (Baggage Container Utilization)
//
// The sheet that LAXOPS mails every day as a PDF. The server reads it (bcu.js) and keeps the ticks
// and counts, so every phone shows the same: GET /cbs-bcu and POST /cbs-bcu/mark.
// What is typed saves by itself; without a connection it waits on this phone. The rows stand in groups
// that open and close (LAKE's picture, 2026-12-30). The paper's LINE#
// column is Bag here, a button to tick. The look is that of LBS (LBSStyle).
// A container is dragged by its AKE to another place or kind (LAKE, 2026-12-30): POST /cbs-bcu/move.
// The paper plane posts the sheet to Discord as a picture that looks like the paper: POST /cbs-bcu/send.
// The icons at the top also open Add Rush and Unload Bag (NativeBagRoomForms.swift).

private struct BCURow: Decodable, Identifiable {
    let key: String
    let description: String
    let type: String
    let uld: String
    let dest: String
    let note: String
    let checked: Bool
    let count: Int?
    /// Its BCUKind; none for BULK and GATE ITEMS.
    let group: String?
    var id: String { key }
}

private struct BCUSheet: Decodable {
    let date: String
    let flight: String
    let totalText: String
    let preparedBy: String
    let notes: [String]
    let revision: Int
    /// When it was last posted to Discord.
    let sent: String?
    let groups: [BCUKind]
    let rows: [BCURow]
    var ref: BCURef { BCURef(date: date, flight: flight) }

    /// BULK, GATE ITEMS.
    var others: [BCURow] { rows.filter { $0.type.isEmpty } }
    /// "14 AKE'S" as "14 AKEs".
    var containers: String { totalText.replacingOccurrences(of: "'S", with: "s") }
    /// "PVG", or both when the containers go to different places.
    var dest: String {
        var found: [String] = []
        for row in rows where !row.dest.isEmpty && !found.contains(row.dest) { found.append(row.dest) }
        return found.joined(separator: " / ")
    }
}

/// A kind of container: "BY", "BT INT OVR FLOW".
private struct BCUKind: Decodable {
    let id: String
    let title: String
}

private struct BCUGroup: Identifiable {
    let kind: BCUKind
    var rows: [BCURow]
    var id: String { kind.id }
}

private struct BCURef: Codable, Hashable {
    let date: String
    let flight: String

    /// "30 DEC"
    var day: String {
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        let parts = date.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), (1...12).contains(month) else { return date }
        return "\(parts[2]) \(months[month - 1])"
    }
}

private struct BCUAnswer: Decodable {
    let sheet: BCUSheet?
    let list: [BCURef]
    let warning: String
}

/// A tick, a container number or a count that the server does not have yet.
private struct BCUChange: Codable {
    enum Value: Codable { case tick(Bool), uld(String), count(Int?), move(group: String, before: String?) }
    enum Field { case tick, uld, count, move }
    var id = UUID()
    let sheet: BCURef
    let key: String
    let value: Value

    var field: Field {
        switch value {
        case .tick: return .tick
        case .uld: return .uld
        case .count: return .count
        case .move: return .move
        }
    }
    var path: String { field == .move ? "/cbs-bcu/move" : "/cbs-bcu/mark" }
    var body: [String: Any] {
        var body: [String: Any] = ["date": sheet.date, "flight": sheet.flight, "key": key]
        switch value {
        case .tick(let on): body["checked"] = on
        case .uld(let number): body["uld"] = number
        case .count(let number): body["count"] = number.map { $0 as Any } ?? NSNull()
        case .move(let group, let before):
            body["group"] = group
            if let before = before { body["before"] = before }
        }
        return body
    }
}

/// What is not on the server yet, kept on this phone: closing the app does not lose it.
private enum BCUPending {
    private static var key: String { "mufc.bcu.pending." + (NativeAuth.shared.uid ?? "") }

    static func read() -> [BCUChange] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([BCUChange].self, from: $0) } ?? []
    }

    static func write(_ changes: [BCUChange]) {
        if changes.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(try? JSONEncoder().encode(changes), forKey: key) }
    }
}

@MainActor
private final class BCUModel: ObservableObject {
    @Published private(set) var sheet: BCUSheet?
    @Published private(set) var list: [BCURef] = []
    @Published private(set) var warning = ""
    @Published private(set) var loaded = false
    @Published private(set) var loadError: String?
    @Published private(set) var saveError: String?
    @Published private(set) var refreshing = false
    @Published private(set) var sendingToDiscord = false
    @Published var sendError: String?
    /// Shown over the server's values until they are saved.
    @Published private var changes = BCUPending.read() { didSet { BCUPending.write(changes) } }
    /// The sheet on screen, or on its way there.
    private var current: BCURef?
    /// Another day than the newest was chosen: it stays when the app is opened again.
    private var pinned = false
    private var sending = false
    private var saveTask: Task<Void, Never>?

    var saving: Bool { !changes.isEmpty }

    // MARK: Values

    private func change(_ key: String, _ field: BCUChange.Field) -> BCUChange? {
        guard let ref = sheet?.ref else { return nil }
        return changes.last { $0.sheet == ref && $0.key == key && $0.field == field }
    }

    func checked(_ row: BCURow) -> Bool {
        if case .tick(let on)? = change(row.key, .tick)?.value { return on }
        return row.checked
    }

    func count(_ row: BCURow) -> Int? {
        if case .count(let number)? = change(row.key, .count)?.value { return number }
        return row.count
    }

    func uld(_ row: BCURow) -> String {
        if case .uld(let number)? = change(row.key, .uld)?.value { return number }
        return row.uld
    }
    /// What stands in front of the number and in its field: AKE, unless a whole label of another type
    /// (AKH40148MU) was scanned or typed.
    func label(_ row: BCURow) -> (type: String, number: String) {
        let text = uld(row)
        guard text.range(of: "^[A-Z]{3}[0-9]{5}[A-Z]{2}$", options: .regularExpression) != nil else { return (row.type, text) }
        return (String(text.prefix(3)), String(text.dropFirst(3)))
    }

    func sum(_ rows: [BCURow]) -> Int { rows.reduce(0) { $0 + (count($1) ?? 0) } }
    var total: Int { sum(sheet?.rows ?? []) }

    /// The containers of each kind, with what was dragged and is not saved yet.
    var groups: [BCUGroup] {
        guard let sheet = sheet else { return [] }
        var groups = sheet.groups.map { kind in BCUGroup(kind: kind, rows: sheet.rows.filter { $0.group == kind.id }) }
        for change in changes where change.sheet == sheet.ref {
            guard case .move(let group, let before) = change.value,
                  let from = groups.firstIndex(where: { $0.rows.contains { $0.key == change.key } }),
                  let to = groups.firstIndex(where: { $0.id == group }),
                  let at = groups[from].rows.firstIndex(where: { $0.key == change.key }) else { continue }
            let row = groups[from].rows.remove(at: at)
            groups[to].rows.insert(row, at: groups[to].rows.firstIndex { $0.key == before } ?? groups[to].rows.count)
        }
        return groups
    }

    /// Puts a container in front of the row at `index` of a group, as the rows stand now. False when it is there already.
    @discardableResult
    func move(_ key: String, to group: String, at index: Int) -> Bool {
        let groups = self.groups
        guard let row = groups.flatMap(\.rows).first(where: { $0.key == key }), let target = groups.first(where: { $0.id == group }) else { return false }
        let before = target.rows.dropFirst(index).first { $0.key != key }?.key
        if let at = target.rows.firstIndex(where: { $0.key == key }), target.rows.dropFirst(at + 1).first?.key == before { return false }
        put(row, .move(group: group, before: before), after: 0)
        return true
    }

    func started(_ row: BCURow) -> Bool { checked(row) || count(row) != nil || !uld(row).isEmpty }

    /// The newest sheet is from before today; not when that day was chosen in the list.
    var old: Bool {
        guard !pinned, let date = sheet?.date else { return false }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "America/Los_Angeles")
        format.dateFormat = "yyyy-MM-dd"
        return date < format.string(from: Date())
    }

    func toggle(_ row: BCURow) { put(row, .tick(!checked(row)), after: 0) }

    func enter(_ text: String, in row: BCURow) {
        let number = Int(String(text.filter { $0.isASCII && $0.isNumber }.prefix(4)))
        if number != count(row) { put(row, .count(number), after: 0.6) }
    }

    func enterULD(_ text: String, in row: BCURow) {
        var number = String(text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12))
        let type = label(row).type
        if type != row.type, number.first?.isNumber == true { number = type + number } // a correction keeps the other type
        if number.range(of: "^\(row.type)[0-9]{5}[A-Z]{2}$", options: .regularExpression) != nil { number.removeFirst(row.type.count) }
        if number != uld(row) { put(row, .uld(number), after: 0.6) }
    }

    /// What the camera read. Another type than the sheet's (AKH for AKE) stays in front of the number.
    func scanned(_ label: BCULabel, in row: BCURow) {
        let number = (label.type.isEmpty || label.type == row.type ? "" : label.type) + label.number
        put(row, .uld(number), after: 0)
    }

    private func put(_ row: BCURow, _ value: BCUChange.Value, after seconds: Double) {
        guard let ref = sheet?.ref else { return }
        let next = BCUChange(sheet: ref, key: row.key, value: value)
        changes.removeAll { $0.sheet == ref && $0.key == row.key && $0.field == next.field }
        changes.append(next)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            if !Task.isCancelled { self?.startSaving() }
        }
    }

    /// Not a child of `saveTask`: the next key must not cancel a call that is on its way.
    func startSaving() { Task { await save() } }

    /// Goes on when the page is closed meanwhile.
    private func saveAll() async {
        if saving { await Task { await save() }.value }
    }

    // MARK: Calls

    private func save() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        while let next = changes.first {
            do {
                let response = try await NativeAPI.request(next.path, method: "POST", json: next.body, timeout: 20)
                if [400, 409].contains(response.status) {
                    // The server will never take this one: show what it has instead.
                    changes.removeAll { $0.id == next.id }
                    saveError = response.errorMessage ?? "This change was not saved."
                    await load()
                    return
                }
                try response.check("The change was not saved.")
                let answer = try JSONDecoder().decode(BCUAnswer.self, from: response.body)
                changes.removeAll { $0.id == next.id }
                saveError = nil
                show(answer)
            } catch {
                if signedOut(error) { return }
                saveError = "No connection. What you typed is kept on this phone and saved by itself later."
                return
            }
        }
    }

    func load(newest: Bool = false, readMail: Bool = false) async {
        let asked = newest ? nil : current
        do {
            var query = asked.map { ["date=" + $0.date, "flight=" + $0.flight] } ?? []
            if readMail { query.append("check=1") }
            let path = "/cbs-bcu" + (query.isEmpty ? "" : "?" + query.joined(separator: "&"))
            let response = try await NativeAPI.request(path, timeout: readMail ? 60 : 20).check("BCU could not load.")
            show(try JSONDecoder().decode(BCUAnswer.self, from: response.body), newest: newest)
            loadError = nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled || signedOut(error) { return }
            loadError = error.localizedDescription
        }
    }

    private func show(_ answer: BCUAnswer, newest: Bool = false) {
        list = answer.list
        warning = answer.warning
        // Another day was chosen while this answer was on its way.
        if newest ? pinned : (current != nil && answer.sheet?.ref != current) { return }
        loaded = true
        // Older than what is on screen: a tick was saved meanwhile.
        if let old = sheet, let new = answer.sheet, old.ref == new.ref, new.revision < old.revision { return }
        sheet = answer.sheet
        current = answer.sheet?.ref
    }

    // MARK: Discord

    /// What is still empty on the containers, for the question before it is sent.
    var missing: String {
        let containers = (sheet?.rows ?? []).filter { !$0.type.isEmpty }
        let parts = [("not ticked", containers.filter { !checked($0) }.count), ("without a number", containers.filter { uld($0).isEmpty }.count),
                     ("without a count", containers.filter { count($0) == nil }.count)]
        return parts.filter { $0.1 > 0 }.map { "\($0.1) \($0.0)" }.joined(separator: ", ")
    }

    func sendToDiscord() async {
        guard let ref = sheet?.ref, !sendingToDiscord else { return }
        sendingToDiscord = true
        defer { sendingToDiscord = false }
        // The server draws what it has: the last ticks and counts must be there first.
        saveTask?.cancel()
        while sending { try? await Task.sleep(nanoseconds: 100_000_000) }
        await saveAll()
        guard !saving else { sendError = "The last changes are not saved yet, so it was not sent. Try again."; return }
        do {
            let response = try await NativeAPI.request("/cbs-bcu/send", method: "POST", json: ["date": ref.date, "flight": ref.flight], timeout: 60)
                .check("BCU could not be sent.")
            show(try JSONDecoder().decode(BCUAnswer.self, from: response.body))
        } catch {
            if !signedOut(error) { sendError = error.localizedDescription }
        }
    }

    private func signedOut(_ error: Error) -> Bool {
        guard case NativeAPI.Failure.signedOut = error else { return false }
        WebNavigator.shared.nativeSignedOutLocally()
        return true
    }

    /// While the page is open: what others ticked and counted, and what could not be sent before.
    func run() async {
        // Back on the page: the newest sheet, unless another day was chosen.
        var newest = !pinned
        while !Task.isCancelled {
            await saveAll()
            await load(newest: newest)
            newest = false
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
    }

    /// The server reads its mailbox three times a day; this also looks for a newer email now.
    func refresh() async {
        refreshing = true
        await saveAll()
        await load(newest: !pinned, readMail: true)
        refreshing = false
    }

    func choose(_ ref: BCURef) {
        pinned = ref != list.first
        guard current != ref else { return }
        current = ref
        sheet = nil
        loaded = false
        Task { await load() }
    }
}

// MARK: - Page

/// The fields that take the keyboard.
private enum BCUInput: Hashable {
    case uld(String), count(String)

    var key: String {
        switch self {
        case .uld(let key), .count(let key): return key
        }
    }
}

private struct BCUInputBox: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.css(0x2f79e6) : Color.css(0xcfdaea), lineWidth: on ? 2 : 1))
    }
}

struct NativeBCUView: View {
    private enum Part { case bcu, rush, unload }

    @ObservedObject var nav: WebNavigator
    @StateObject private var model = BCUModel()
    // Here, so that a form keeps what was typed while another part is open.
    @StateObject private var rush = BagRoomRushModel()
    @StateObject private var unload = BagRoomUnloadModel()
    @State private var part = Part.bcu
    @FocusState private var focus: BCUInput?
    @State private var scanning: BCURow?
    /// The question before the sheet goes to Discord.
    @State private var asking = false
    /// The container that is being dragged, and where it would land.
    @State private var dragged: String?
    @State private var landing: BCULanding?
    /// The groups that are open.
    @State private var open = Set<String>()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            header
            ChannelRow(channels: parts, theme: .light)
            switch part {
            case .bcu: sheetPage
            case .rush: BagRoomRushForm(model: rush)
            case .unload: BagRoomUnloadForm(model: unload)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if focus != nil { keyBar } }
        .background(LinearGradient(colors: [Color.css(0xeef4ff), Color.css(0xe3ecfb)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .fullScreenCover(item: $scanning) { row in
            BCUScanView(title: row.description) { model.scanned($0, in: row) }
        }
        .onAppear { if unload.restore() { part = .unload } }
        .onChange(of: model.sheet?.ref) { ref in
            // Another sheet: open what was begun, or the first group when nothing was.
            guard ref != nil else { return }
            let groups = model.groups
            let begun = groups.filter { $0.rows.contains { model.started($0) } }
            open = Set((begun.isEmpty ? Array(groups.prefix(1)) : begun).map(\.id))
        }
        .task(id: scenePhase) { if scenePhase == .active { await model.run() } }
        .onDisappear {
            model.startSaving()
            nav.pageHidesTabs = false
        }
    }

    private var parts: [Channel] {
        func icon(_ title: String, _ art: String, _ to: Part) -> Channel {
            Channel(title: title, symbol: "", color: 0x2f79e6, selected: part == to, shortTitle: title, art: art) {
                // The page with the fields is gone before it can answer to the focus.
                focus = nil
                nav.pageHidesTabs = false
                model.startSaving()
                part = to
            }
        }
        // The pictures of Rush and Unload in LBS.
        return [icon("BCU", "HomeBagRoom", .bcu), icon("Add Rush", "worldtracer-tab", .rush), icon("Unload Bag", "bag-room", .unload)]
    }

    private var sheetPage: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if !model.warning.isEmpty { notice(model.warning) }
                    if let error = model.saveError { notice(error) }
                    content
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, focus == nil ? 110 : 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .pullToRefresh { await model.refresh() }
            .onChange(of: focus) { input in
                nav.pageHidesTabs = input != nil
                guard let input = input else { model.startSaving(); return }
                withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(input.key, anchor: .center) }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button { nav.load(path: "/flights.html") } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left").font(.system(size: 14, weight: .bold))
                    Text("Bag Room").font(LBSStyle.font(18, .black))
                }
                .foregroundColor(.css(0x123662))
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Flights")
            Spacer(minLength: 4)
            if part == .bcu, model.sheet != nil {
                Label(model.saving ? (model.saveError == nil ? "Saving…" : "Not saved") : "Saved",
                      systemImage: model.saving ? "arrow.up.circle" : "checkmark.circle.fill")
                    .font(LBSStyle.font(12, .bold))
                    .foregroundColor(model.saving ? (model.saveError == nil ? LBSStyle.muted : .css(0xb42318)) : .css(0x067647))
            }
            if part == .bcu {
                Button { Task { await model.refresh() } } label: {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 16, weight: .medium)).foregroundColor(.css(0x345780))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.refreshing)
                .accessibilityLabel("Refresh")
            }
            AccountAvatarButton(nav: nav).padding(.horizontal, 2)
        }
        .padding(.leading, 4)
        .frame(height: 60)
        .padding(.top, 4)
        .padding(.horizontal, 12)
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14, weight: .semibold))
            Text(text).font(LBSStyle.font(14, .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(.css(0x8a4b08))
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0xfff1d6)))
    }

    @ViewBuilder private var content: some View {
        if let sheet = model.sheet {
            if let error = model.loadError { notice("This may be out of date. " + error) }
            flight(sheet)
            if model.old { notice("This is the BCU of \(sheet.ref.day). There is none for today yet. Tap refresh to look in the mailbox now.") }
            table(sheet)
            if !sheet.notes.isEmpty || !sheet.preparedBy.isEmpty { panel { notes(sheet) } }
        } else if let error = model.loadError {
            NativeErrorCard(title: "BCU could not load", message: error, dark: false, retry: { Task { await model.refresh() } })
        } else {
            panel {
                Text("BCU").font(LBSStyle.font(30, .heavy)).foregroundColor(LBSStyle.ink)
                Text(model.loaded ? "No BCU yet. The server reads the daily email at 7:00, 14:00 and 21:00. Tap refresh to look for it now." : "Loading BCU…")
                    .font(LBSStyle.font(15)).foregroundColor(LBSStyle.muted).padding(.top, 8)
            }
        }
    }

    /// The white card of LBS.
    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.94))
                .shadow(color: Color.css(0x3a5a9a, 0.1), radius: 10, x: 0, y: 7))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white))
    }

    // MARK: Flight

    private func flight(_ sheet: BCUSheet) -> some View {
        HStack {
            Menu {
                ForEach(model.list, id: \.self) { ref in
                    Button(ref.flight + " · " + ref.day) { focus = nil; model.choose(ref) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(sheet.flight + " · " + sheet.ref.day)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                }
                .font(LBSStyle.font(15, .bold)).foregroundColor(LBSStyle.blue)
                .padding(.horizontal, 14).frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xcfdaea)))
            }
            Spacer(minLength: 0)
            if let sent = sheet.sent.flatMap(Self.time) {
                Label("Sent " + sent, systemImage: "checkmark.circle.fill")
                    .font(LBSStyle.font(12, .semibold)).foregroundColor(.css(0x067647)).lineLimit(1).minimumScaleFactor(0.7)
            }
            sendButton
        }
        .alert("Send BCU to Discord?", isPresented: $asking) {
            Button("Send") { Task { await model.sendToDiscord() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.missing.isEmpty ? "All containers are filled in." : "Containers: " + model.missing + ".")
        }
        .background(Color.clear.alert("Not sent", isPresented: Binding(get: { model.sendError != nil }, set: { if !$0 { model.sendError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.sendError ?? "")
        })
    }

    /// The paper plane (LAKE, 2026-12-30): the sheet as a picture to Discord.
    private var sendButton: some View {
        Button { focus = nil; asking = true } label: {
            ZStack {
                if model.sendingToDiscord {
                    ProgressView()
                } else {
                    Image(systemName: "paperplane.fill").font(.system(size: 18, weight: .semibold)).foregroundColor(LBSStyle.blue)
                }
            }
            .frame(width: 48, height: 42)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xcfdaea)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.sendingToDiscord)
        .accessibilityLabel(model.sheet?.sent == nil ? "Send to Discord" : "Send to Discord again")
    }

    /// "Dec 30, 11:52 AM"
    private static func time(_ iso: String) -> String? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, h:mm a"
        return parser.date(from: iso).map { formatter.string(from: $0) }
    }

    // MARK: Table

    @ViewBuilder private func table(_ sheet: BCUSheet) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text("BCU").font(LBSStyle.font(26, .heavy)).accessibilityAddTraits(.isHeader)
            (Text("Dest: ").foregroundColor(LBSStyle.ink) + Text(sheet.dest).fontWeight(.heavy).foregroundColor(LBSStyle.blue)).font(LBSStyle.font(16))
            Spacer(minLength: 0)
            Text(sheet.containers).font(LBSStyle.font(15, .semibold))
        }
        .foregroundColor(LBSStyle.ink)
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        ForEach(model.groups) { group in card(group) }
        if !sheet.others.isEmpty {
            box {
                ForEach(sheet.others) { row in
                    if row.key != sheet.others.first?.key { divider }
                    other(row).id(row.key)
                }
            }
        }
        HStack(spacing: 14) {
            Text("TOTAL").font(LBSStyle.font(19, .heavy))
            Text(sheet.containers).font(LBSStyle.font(15, .semibold))
            Spacer(minLength: 0)
            Text(String(model.total)).font(LBSStyle.font(32, .heavy)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundColor(LBSStyle.ink)
        .padding(.horizontal, 16).frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0xcfe0fb)))
        .accessibilityElement(children: .combine)
    }

    private var divider: some View { Color.css(0xdbe5f3).frame(height: 1).padding(.horizontal, 10) }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color.white.opacity(0.9))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xc3d3ea)))
            .shadow(color: Color.css(0x3a5a9a, 0.1), radius: 6, x: 0, y: 4)
    }

    /// One kind of container: the bar with the subtotal, and its rows when it is open.
    private func card(_ group: BCUGroup) -> some View {
        let shown = open.contains(group.id), sum = model.sum(group.rows)
        return box {
            Button {
                focus = nil
                withAnimation(.easeOut(duration: 0.2)) { if shown { open.remove(group.id) } else { open.insert(group.id) } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold))
                        .rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 24)
                    Text(group.kind.title).font(LBSStyle.font(17, .heavy))
                    Text("(\(group.rows.count))").font(LBSStyle.font(16))
                    Spacer(minLength: 0)
                    if shown || sum > 0 { Text(String(sum)).font(LBSStyle.font(18, .heavy)) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(LBSStyle.ink)
                .padding(.leading, 10).padding(.trailing, 16)
                .frame(height: BCUDrop.header)
                .background(LinearGradient(colors: [Color.css(0xd9e5f8), Color.css(0xc9d9f1)], startPoint: .top, endPoint: .bottom))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(shown ? "Expanded" : "Collapsed")
            if shown {
                ForEach(group.rows) { row in
                    if row.key != group.rows.first?.key { divider }
                    container(row).id(row.key)
                }
            }
        }
        .overlay(alignment: .top) {
            if let landing = landing, landing.group == group.id {
                if shown, !group.rows.isEmpty {
                    // The line where it lands, between two rows.
                    Capsule().fill(Color.css(0x2f79e6)).frame(height: 4).padding(.horizontal, 6)
                        .offset(y: BCUDrop.header + CGFloat(landing.index) * BCUDrop.row - 2)
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0x2f79e6), lineWidth: 3)
                }
            }
        }
        .onDrop(of: [BCUDrop.type], delegate: BCUDrop(group: group.id, count: group.rows.count, open: shown, dragged: $dragged, landing: $landing) { key, index in
            withAnimation(.easeOut(duration: 0.2)) {
                if model.move(key, to: group.id, at: index) { open.insert(group.id) }
            }
        })
    }

    /// Held down, the AKE of a row lifts the container.
    private func handle(_ row: BCURow) -> some View {
        Text(model.label(row).type)
            .font(LBSStyle.font(15, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 34).padding(.leading, 12).padding(.trailing, 6)
            .frame(height: 50)
            .contentShape(Rectangle())
            .onDrag {
                focus = nil
                dragged = row.key
                // Not a text: the number fields would take that.
                let item = NSItemProvider(), data = Data(row.key.utf8)
                item.registerDataRepresentation(forTypeIdentifier: BCUDrop.type.identifier, visibility: .ownProcess) { done in
                    done(data, nil)
                    return nil
                }
                return item
            } preview: {
                HStack(spacing: 12) {
                    Text(model.label(row).type)
                    Text(model.uld(row).isEmpty ? row.description : model.label(row).number)
                    if let count = model.count(row) { Text(String(count)).foregroundColor(LBSStyle.blue) }
                }
                .font(LBSStyle.font(17, .heavy)).foregroundColor(LBSStyle.ink)
                .padding(.horizontal, 18).frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
            }
            .accessibilityLabel("\(model.label(row).type) \(model.label(row).number), \(row.description)")
            .accessibilityHint("Hold and drag to move it")
            .accessibilityActions {
                ForEach(model.groups) { group in
                    Button("Move to " + group.kind.title) { model.move(row.key, to: group.id, at: group.rows.count) }
                }
            }
    }

    private func tick(_ row: BCURow) -> some View {
        let on = model.checked(row)
        return Button { model.toggle(row) } label: {
            RoundedRectangle(cornerRadius: on ? 13 : 7, style: .continuous)
                .fill(on ? Color.css(0x12b328) : Color.white)
                .overlay(RoundedRectangle(cornerRadius: on ? 13 : 7, style: .continuous).strokeBorder(on ? Color.clear : Color.css(0x6b84ab), lineWidth: 1.5))
                .overlay { if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundColor(.white) } }
                .frame(width: 26, height: 26)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bag, " + row.description)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func countField(_ row: BCURow) -> some View {
        TextField("", text: Binding(get: { model.count(row).map(String.init) ?? "" }, set: { model.enter($0, in: row) }))
            .font(LBSStyle.font(17, .heavy))
            .multilineTextAlignment(.center)
            .keyboardType(.numberPad)
            .focused($focus, equals: .count(row.key))
            .frame(width: 72, height: 40)
            .modifier(BCUInputBox(on: focus == .count(row.key)))
            .accessibilityLabel("Count, " + row.description)
    }

    /// The container number with the scan icon in it, the count, and Bag at the end (LAKE, 2026-12-30).
    private func container(_ row: BCURow) -> some View {
        HStack(spacing: 10) {
            handle(row).padding(.trailing, -10)
            HStack(spacing: 0) {
                TextField("Number", text: Binding(get: { model.label(row).number }, set: { model.enterULD($0, in: row) }))
                    .font(LBSStyle.font(17, .heavy))
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focus, equals: .uld(row.key))
                    .padding(.leading, 12)
                    .frame(height: 40)
                    .accessibilityLabel("\(row.type) number, \(row.description)")
                Button { focus = nil; scanning = row } label: {
                    Image(systemName: "barcode.viewfinder").font(.system(size: 21, weight: .semibold)).foregroundColor(LBSStyle.blue)
                        .frame(width: 48, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Scan \(row.type) number, \(row.description)")
            }
            .modifier(BCUInputBox(on: focus == .uld(row.key)))
            countField(row)
            tick(row).padding(.leading, -10)
        }
        .foregroundColor(LBSStyle.ink)
        .padding(.trailing, 6)
        .frame(height: 50)
        .overlay(alignment: .trailing) { if model.checked(row) { Color.css(0x12b328).frame(width: 5) } }
    }

    /// BULK and GATE ITEMS have no container.
    private func other(_ row: BCURow) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.description).font(LBSStyle.font(17, .heavy))
                let remark = [row.uld, row.note].filter { !$0.isEmpty }.joined(separator: " · ")
                if !remark.isEmpty { Text(remark).font(LBSStyle.font(13)).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            countField(row)
            tick(row).padding(.leading, -6)
        }
        .foregroundColor(LBSStyle.ink)
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4)
        .frame(minHeight: 52)
        .overlay(alignment: .trailing) { if model.checked(row) { Color.css(0x12b328).frame(width: 5) } }
    }

    @ViewBuilder private func notes(_ sheet: BCUSheet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sheet.notes.indices, id: \.self) { index in
                Text(sheet.notes[index]).font(LBSStyle.font(14, .bold)).foregroundColor(.css(0xb42318)).fixedSize(horizontal: false, vertical: true)
            }
            if !sheet.preparedBy.isEmpty {
                Text("Prepared by " + sheet.preparedBy).font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
            }
        }
    }

    // MARK: Keys

    /// The number pad has no return key: this bar goes up and down the column, or closes the keyboard.
    private var keyBar: some View {
        // The order on the page.
        let containers = model.groups.flatMap(\.rows)
        let column: [BCUInput]
        if case .uld = focus { column = containers.map { .uld($0.key) } } else { column = (containers + (model.sheet?.others ?? [])).map { .count($0.key) } }
        let at = focus.flatMap { column.firstIndex(of: $0) }
        return HStack(spacing: 4) {
            step("chevron.up", "Previous", to: at.flatMap { $0 > 0 ? column[$0 - 1] : nil })
            step("chevron.down", "Next", to: at.flatMap { $0 + 1 < column.count ? column[$0 + 1] : nil })
            Spacer()
            Text("Total " + String(model.total)).font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.ink)
            Spacer()
            Button { focus = nil } label: {
                Text("Done").font(LBSStyle.font(16, .bold)).foregroundColor(LBSStyle.blue).frame(minWidth: 60, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(Color.css(0xf4f8ff))
        .overlay(alignment: .top) { Color.css(0xcfdaea).frame(height: 1) }
    }

    /// A closed group opens first: its fields are not there before.
    private func go(to input: BCUInput?) {
        guard let input = input, let group = model.groups.first(where: { $0.rows.contains { $0.key == input.key } }), !open.contains(group.id) else {
            focus = input
            return
        }
        open.insert(group.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = input }
    }

    private func step(_ icon: String, _ label: String, to input: BCUInput?) -> some View {
        Button { go(to: input) } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .bold)).foregroundColor(LBSStyle.blue)
                .frame(width: 48, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(input == nil)
        .opacity(input == nil ? 0.35 : 1)
        .accessibilityLabel(label)
    }
}

// MARK: - Drag

/// In front of the row at `index` of a group.
private struct BCULanding: Equatable {
    let group: String
    let index: Int
}

/// A card takes a container at the height of the finger; closed or empty, it takes it at the end.
private struct BCUDrop: DropDelegate {
    static let type = UTType.data
    static let header: CGFloat = 44
    /// A row with its line.
    static let row: CGFloat = 51

    let group: String
    let count: Int
    let open: Bool
    @Binding var dragged: String?
    @Binding var landing: BCULanding?
    let drop: (String, Int) -> Void

    private func index(_ info: DropInfo) -> Int {
        open ? min(max(Int(((info.location.y - Self.header) / Self.row).rounded()), 0), count) : count
    }

    func validateDrop(info: DropInfo) -> Bool { dragged != nil }

    func dropEntered(info: DropInfo) { show(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        show(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if landing?.group == group { landing = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragged = nil; landing = nil }
        guard let key = dragged else { return false }
        drop(key, index(info))
        return true
    }

    private func show(_ info: DropInfo) {
        let next = BCULanding(group: group, index: index(info))
        if landing != next { landing = next }
    }
}

// MARK: - Scan

/// The label on a container: "AKE 40148 MU" and a barcode with the same.
private struct BCULabel: Equatable {
    let type: String
    let number: String

    /// A barcode holds the whole label, or only its number.
    static func barcode(_ text: String) -> BCULabel? {
        let code = text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return find("^([A-Z]{3})([0-9]{4,5}[A-Z0-9]{2})$", code) ?? find("^()([0-9]{5}(?:[A-Z]{2})?)$", code)
    }

    /// Printed text needs all three parts, so the flight, the serial number and the plate are not taken for it.
    static func printed(_ text: String) -> BCULabel? {
        find("(?<![A-Z0-9])([ADPQR][A-Z]{2}) ?([0-9]{5} ?[A-Z]{2})(?![A-Z0-9])", text.uppercased())
    }

    private static func find(_ pattern: String, _ text: String) -> BCULabel? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let type = Range(match.range(at: 1), in: text), let number = Range(match.range(at: 2), in: text) else { return nil }
        return BCULabel(type: String(text[type]), number: text[number].replacingOccurrences(of: " ", with: ""))
    }
}

private struct BCUCameraError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Reads the barcode, or the printed number when the barcode is scratched.
private final class BCUCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onLabel: (@MainActor (BCULabel) -> Void)?
    private let queue = DispatchQueue(label: "net.mufcapp.bcu.camera")
    /// Both outputs report here, one after the other.
    private let frames = DispatchQueue(label: "net.mufcapp.bcu.frames")
    private var configured = false
    private var last: BCULabel?
    private var done = false

    func start() async throws {
        let refused = BCUCameraError(message: "Camera permission denied. Allow camera access for MUFC in Settings.")
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined: if await !AVCaptureDevice.requestAccess(for: .video) { throw refused }
        default: throw refused
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configure() throws {
        if configured { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw BCUCameraError(message: "No camera available.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        let codes = AVCaptureMetadataOutput()
        let video = AVCaptureVideoDataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard session.canAddInput(input), session.canAddOutput(codes) else { throw BCUCameraError(message: "Unable to start the camera.") }
        session.addInput(input)
        session.addOutput(codes)
        codes.setMetadataObjectsDelegate(self, queue: frames)
        let wanted: [AVMetadataObject.ObjectType] = [.code39, .code39Mod43, .code93, .code128, .interleaved2of5, .itf14, .qr, .dataMatrix]
        codes.metadataObjectTypes = wanted.filter { codes.availableMetadataObjectTypes.contains($0) }
        if session.canAddOutput(video) {
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(self, queue: frames)
            session.addOutput(video)
        }
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }
        configured = true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        if let label = texts.compactMap({ BCULabel.barcode($0) }).first { finish(label) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // The sensor is landscape; the phone is held upright.
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:]).perform([request])
        let texts = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        guard let label = texts.compactMap({ BCULabel.printed($0) }).first else { return }
        // Print has no check digit: two pictures must read the same.
        if label == last { finish(label) } else { last = label }
    }

    private func finish(_ label: BCULabel) {
        guard !done else { return }
        done = true
        let handler = onLabel
        Task { @MainActor in handler?(label) }
    }
}

private struct BCUScanView: View {
    let title: String
    let onLabel: (BCULabel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = BCUCamera()
    @State private var problem: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PassportPreview(session: camera.session).ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    Text(title).font(LBSStyle.font(20, .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(Capsule().fill(Color.black.opacity(0.5)))
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .accessibilityLabel("Close")
                }
                Spacer()
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white, lineWidth: 2).frame(height: 110)
                Text(problem ?? "Hold the label with AKE and the barcode in the frame.\n把箱子上有 AKE 号码和条码的标签放进框里。")
                    .font(LBSStyle.font(15, .semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.6)))
                Spacer()
            }
            .padding(16)
        }
        .task {
            camera.onLabel = { label in
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onLabel(label)
                dismiss()
            }
            do { try await camera.start() } catch { problem = error.localizedDescription }
        }
        .onDisappear { camera.stop() }
    }
}
