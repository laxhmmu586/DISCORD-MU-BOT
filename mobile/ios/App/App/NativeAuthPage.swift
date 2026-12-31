import PhotosUI
import SwiftUI

// AUTH (home > Auth, only in the app), in the look of LBS: the submitted DENIED forms and
// authorizations, to read. The forms themselves are under Form (NativeRefuse.swift). Beside it the three groups of Report's Authorization
// Report: INVOL, SEAT/PDUG and PSM/MSG. Report itself no longer has these two.
// Every signed-in employee may read them (/refuse-list, /authorization-list, /auth-list), and add the record or
// the ticket that an authorization was submitted without. Writing a remark, adding photos and the
// PDF keep the rule they had in Report: only on an approved device (/desktop-access).

/// The icons on top.
private enum AuthSection: String, CaseIterable {
    case denied = "DENIED", authorization = "AUTH", invol = "INVOL", asvc = "SEAT/PDUG", psm = "PSM/MSG"

    var art: String {
        switch self {
        case .denied: return "AuthDenied"
        case .authorization: return "AuthGranted"
        case .invol: return "AuthInvol"
        case .asvc: return "AuthAsvc"
        case .psm: return "AuthMessage"
        }
    }

    /// The group of ReportAuthorization.
    var group: String {
        switch self {
        case .denied, .authorization: return ""
        case .invol: return "Involuntary Upgrade"
        case .asvc: return "ASVC SEAT/PDUG"
        case .psm: return "PSM / MSG"
        }
    }

    /// The submitted forms of this icon; nil for the Authorization Report.
    var form: PassengerForm? {
        switch self {
        case .denied: return .denied
        case .authorization: return .authorization
        default: return nil
        }
    }

    var hint: String { form != nil ? "Search name / ticket..." : "Search name / seat..." }
}

private enum AuthKind: String, CaseIterable {
    case counter, late, gate
    /// Forms of an app that did not ask for a type yet. Shown only when there are some.
    case other

    static let buttons: [AuthKind] = [.counter, .late, .gate]

    init(_ row: ReportJSON) { self = AuthKind(rawValue: reportText(row, "kind") ?? "") ?? .other }

    var title: String { self == .other ? "No type" : rawValue.capitalized }
    /// Pictures of the app itself (LBSArt).
    var art: String { self == .other ? "FormDenied" : "Auth" + rawValue.capitalized }
}

/// Where a remark is saved: the report it belongs to and the key of its row.
private struct AuthRemark: Hashable {
    let path: String
    let key: String

    static func form(_ form: PassengerForm, _ row: ReportJSON) -> AuthRemark? { reportText(row, "key").map { AuthRemark(path: form.base + "-report/remark", key: $0) } }
    static func authorization(_ row: ReportJSON) -> AuthRemark? { reportText(row, "key").map { AuthRemark(path: "/psm-report/remark", key: $0) } }
}

/// The record or the ticket of an authorization that has none yet.
private struct AuthMissingText: Hashable {
    let key: String
    /// recordText or ticketText.
    let field: String

    var label: String { field == "recordText" ? "Record" : "Ticket" }
}

@MainActor
private final class AuthModel: ObservableObject {
    enum Load: Equatable { case loading, failed(String), ready }

    @Published var load = Load.loading
    @Published private(set) var rows: [ReportJSON] = []
    /// The submitted authorizations. They have no type.
    @Published private(set) var granted: [ReportJSON] = []
    /// The Authorization Report of these days, the newest flight first.
    @Published private(set) var authorizations: [ReportJSON] = []
    @Published var section = AuthSection.denied
    /// The days that are shown (YYYY-MM-DD), at first the whole month.
    @Published private(set) var from = String(ReportDates.today.prefix(7)) + "-01"
    @Published private(set) var to = AuthModel.lastDay(of: String(ReportDates.today.prefix(7)))
    @Published var search = ""
    @Published var kind = AuthKind.counter
    @Published var expanded = Set<String>()
    @Published private(set) var refreshing = false
    /// This iPhone is approved for Report: remarks, more photos and the PDF.
    @Published private(set) var canEdit = false
    /// Remarks as typed here, until a refresh brings the saved ones.
    @Published private(set) var remarks: [AuthRemark: String] = [:]
    @Published private(set) var savingRemarks = Set<AuthRemark>()
    @Published private(set) var failedRemarks = Set<AuthRemark>()
    /// Photos of a DENIED form after some were added, by its key.
    @Published private(set) var photoCounts: [String: Int] = [:]
    @Published private(set) var addingPhotos = Set<String>()
    /// What /refuse-review or /authorization-review says of an open form, by its key. Only the station manager gets an answer.
    @Published private(set) var reviews: [String: ReportJSON] = [:]
    /// Comments that are not sent yet: closing the card keeps them.
    @Published var comments: [String: String] = [:]
    @Published private(set) var acknowledging = Set<String>()
    private var isReviewer = true
    /// Texts read from a photo that are not saved yet: closing the card keeps them.
    @Published var drafts: [AuthMissingText: String] = [:]
    @Published private(set) var readingTexts = Set<AuthMissingText>()
    @Published private(set) var savingTexts = Set<AuthMissingText>()
    @Published var alert: String?
    private var remarkTimers: [AuthRemark: Task<Void, Never>] = [:]
    private var remarkQueues: [AuthRemark: Task<Void, Never>] = [:]
    private var generation = 0

    func choose(_ first: String, _ last: String) async {
        guard first != from || last != to else { return }
        from = first
        to = last
        rows = []
        granted = []
        authorizations = []
        expanded = []
        kind = .counter
        load = .loading
        await refresh()
    }

    func refresh() async {
        generation += 1
        let run = generation
        refreshing = true
        defer { if run == generation { refreshing = false } }
        // What was saved before this refresh comes back with it.
        let settled = remarks.filter { !savingRemarks.contains($0.key) && !failedRemarks.contains($0.key) }
        do {
            async let forms = Self.read("/refuse-list", from, to)
            async let permits = Self.read("/authorization-list", from, to)
            async let report = Self.read("/auth-list", from, to)
            let (denied, allowed, authorized) = try await (forms, permits, report)
            guard run == generation else { return }
            rows = denied
            granted = allowed
            authorizations = authorized.reversed()
            for (id, text) in settled where remarks[id] == text && !savingRemarks.contains(id) { remarks[id] = nil }
            // The button of the forms without a type is gone when there are none.
            if kind == .other, !rows.contains(where: { AuthKind($0) == .other }) { kind = .counter }
            load = .ready
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            guard run == generation else { return }
            load = .failed(error.localizedDescription)
        }
    }

    /// Asked apart from the lists: everybody may read those.
    func checkAccess() async {
        guard !canEdit, let answer = try? await NativeAPI.request("/desktop-access"), answer.ok else { return }
        canEdit = answer.object["approved"] as? Bool == true
    }

    // MARK: Remarks (saved 0.6 s after typing, and when the field is left)

    func remark(_ id: AuthRemark?, _ row: ReportJSON) -> String {
        id.flatMap { remarks[$0] } ?? reportText(row, "remark") ?? ""
    }

    func editRemark(_ id: AuthRemark, _ row: ReportJSON, _ text: String) {
        let value = String(text.prefix(1000))
        guard remark(id, row) != value else { return }
        remarks[id] = value
        failedRemarks.remove(id)
        savingRemarks.insert(id)
        remarkTimers[id]?.cancel()
        remarkTimers[id] = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            saveRemark(id)
        }
    }

    /// Only what still waits for its 0.6 s: a remark on its way is not sent twice.
    func leaveRemark(_ id: AuthRemark) {
        if remarkTimers[id] != nil { saveRemark(id) }
    }

    func leaveRemarks() { for id in Array(remarkTimers.keys) { leaveRemark(id) } }

    private func saveRemark(_ id: AuthRemark) {
        remarkTimers[id]?.cancel()
        remarkTimers[id] = nil
        let value = remarks[id] ?? ""
        let prior = remarkQueues[id]
        // Holds the model, so that a remark is saved when the page is left.
        remarkQueues[id] = Task {
            await prior?.value
            do {
                try await NativeAPI.request(id.path, method: "POST", json: ["key": id.key, "remark": value]).check("The remark was not saved.")
                if remarks[id] == value { savingRemarks.remove(id); failedRemarks.remove(id) }
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
            } catch {
                guard remarks[id] == value else { return }
                savingRemarks.remove(id)
                failedRemarks.insert(id)
            }
        }
    }

    // MARK: Review by the station manager, as on the page of the notification (NativeRefuseReviewView)

    /// The station manager's review: nobody else reviews a form.
    func review(_ row: ReportJSON) -> ReportJSON? {
        let known = [row["reviews"], reviews[row.authKey]?["reviews"]].compactMap { list in
            list?.list.first { reportText($0, "role") == "Station Manager" }
        }
        // The list may be older or newer than the answer: an acknowledged one is the last word.
        return known.first { reportText($0, "acknowledgedAt") != nil } ?? known.first
    }

    func canAcknowledge(_ row: ReportJSON) -> Bool {
        reviews[row.authKey]?["canAcknowledge"]?.truthy == true && review(row).flatMap { reportText($0, "acknowledgedAt") } == nil
    }

    /// The server decides who reviews: it refuses everybody else, who are not asked for again.
    func checkReview(_ row: ReportJSON, _ form: PassengerForm) async {
        let key = row.authKey
        guard isReviewer, reviews[key] == nil, review(row).flatMap({ reportText($0, "acknowledgedAt") }) == nil,
              let answer = try? await NativeAPI.request(form.base + "-review/" + key) else { return }
        if answer.status == 403 { isReviewer = false }
        if answer.ok, let read = ReportJSONParser.parse(answer.body) { reviews[key] = read }
    }

    func acknowledge(_ key: String, _ form: PassengerForm) async {
        guard !acknowledging.contains(key) else { return }
        acknowledging.insert(key)
        defer { acknowledging.remove(key) }
        do {
            let answer = try await NativeAPI.request("\(form.base)-review/\(key)/acknowledge", method: "POST", json: ["comment": comments[key] ?? ""]).check("The review was not saved.")
            guard let read = ReportJSONParser.parse(answer.body) else { throw NativeAPI.Failure.message("The review could not be read.") }
            reviews[key] = read
            comments[key] = nil
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            alert = error.localizedDescription
        }
    }

    // MARK: Record and ticket of an authorization, added later

    /// A second photo, of the next page of the screen, goes below the first.
    func readText(_ image: UIImage, for missing: AuthMissingText) async {
        guard !readingTexts.contains(missing) else { return }
        readingTexts.insert(missing)
        let found = await ScreenText.read(image)
        readingTexts.remove(missing)
        guard !found.isEmpty else {
            alert = "No text could be read. Hold the phone straight in front of the screen and take the photo again."
            return
        }
        let before = drafts[missing] ?? ""
        setDraft(missing, before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? found : before + "\n\n" + found)
    }

    func setDraft(_ missing: AuthMissingText, _ text: String) { drafts[missing] = String(text.prefix(8000)) }

    func saveText(_ missing: AuthMissingText) async {
        guard !savingTexts.contains(missing) else { return }
        savingTexts.insert(missing)
        defer { savingTexts.remove(missing) }
        do {
            let text = ScreenText.hideCards(drafts[missing] ?? "")
            let answer = try await NativeAPI.request("/authorization-list/\(missing.key)/texts", method: "POST", json: [missing.field: text]).check("The \(missing.label.lowercased()) was not saved.")
            if let row = ReportJSONParser.parse(answer.body)?["row"], let index = granted.firstIndex(where: { $0.authKey == missing.key }) { granted[index] = row }
            drafts[missing] = nil
            // An answer that was already on its way does not have the text.
            await refresh()
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            alert = error.localizedDescription
        }
    }

    // MARK: Photos of a form

    static let maxPhotos = 10

    func photos(_ row: ReportJSON) -> Int { max(Int(row["photos"]?.amount ?? 0), photoCounts[row.authKey] ?? 0) }

    func addPhotos(_ images: [UIImage], to key: String, _ form: PassengerForm) async {
        let photos = images.compactMap { RefuseImage.jpeg($0) }.map { ["contentBase64": $0.base64EncodedString()] }
        guard !photos.isEmpty, !addingPhotos.contains(key) else { return }
        addingPhotos.insert(key)
        defer { addingPhotos.remove(key) }
        do {
            let answer = try await NativeAPI.request(form.base + "-report/photos", method: "POST", json: ["key": key, "photos": photos]).check("The photos were not saved.")
            if let count = answer.object["photos"] as? Int { photoCounts[key] = count }
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            alert = error.localizedDescription
        }
    }

    // MARK: Authorization Report PDF

    /// Returns what went wrong, or nil when the share sheet is open.
    func downloadPDF(from: String, to: String, flight: String) async -> String? {
        if let problem = ReportDates.rangeError(from, to) { return problem }
        do {
            let answer = try await NativeAPI.request("/psm-report?from=\(from)&to=\(to)&flight=\(flight)").check("The report could not be loaded.")
            guard let list = ReportJSONParser.parse(answer.body)?["rows"] else { return "The report could not be read." }
            let rows = list.list.filter { flight.isEmpty || (reportText($0, "flightNo", "flight") ?? "").trimmingCharacters(in: .whitespaces).uppercased() == flight }
            guard !rows.isEmpty else { return "No Authorization Report rows found." }
            let data = ReportPDF.build(rows: rows, remarks: rows.map { remark(AuthRemark.authorization($0), $0) }, from: from, to: to)
            ReportShare.present(data, name: "authorization-report-\(from)" + (from == to ? "" : "-to-\(to)") + ".pdf")
            return nil
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private static func read(_ path: String, _ from: String, _ to: String) async throws -> [ReportJSON] {
        let answer = try await NativeAPI.request("\(path)?from=\(from)&to=\(to)").check("AUTH could not be loaded.")
        guard let list = ReportJSONParser.parse(answer.body)?["rows"] else { throw NativeAPI.Failure.message("AUTH could not be read.") }
        return list.list
    }

    static func lastDay(of month: String) -> String {
        guard let first = ReportDates.parse(month + "-01"), let days = ReportDates.calendar.range(of: .day, in: .month, for: first) else { return month + "-28" }
        return month + String(format: "-%02d", days.count)
    }

    /// The forms of these days that match the search, whatever their type.
    var found: [ReportJSON] { matching(rows, Self.formKeys) }
    var foundGranted: [ReportJSON] { matching(granted, Self.formKeys) }
    private static let formKeys = ["passenger", "ticketNumber", "passportNumber", "flightNo"]

    /// The passengers of one group of the Authorization Report that match the search.
    func passengers(_ section: AuthSection) -> [AuthPassenger] {
        let rows = matching(authorizations, ["passenger", "seat", "flightNo", "flight"])
        let indices = ReportAuthorization.groups(rows).first { $0.label == section.group }?.indices ?? []
        return ReportPassenger.list(rows, indices, prefix: section.group).map { passenger in
            AuthPassenger(id: passenger.id, row: passenger.row, entries: passenger.indices.map { rows[$0] })
        }
    }

    private func matching(_ rows: [ReportJSON], _ keys: [String]) -> [ReportJSON] {
        let needle = search.trimmingCharacters(in: .whitespaces).uppercased()
        guard !needle.isEmpty else { return rows }
        return rows.filter { row in keys.contains { (reportText(row, $0) ?? "").uppercased().contains(needle) } }
    }
}

/// One passenger of the Authorization Report on one flight, with everything reported of them.
private struct AuthPassenger: Identifiable {
    let id: String
    let row: ReportJSON
    let entries: [ReportJSON]
}

struct NativeAuthPageView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = AuthModel()
    @State private var choosingPDF = false
    @State private var choosingDates = false
    @FocusState private var searchFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color.css(0xeef4ff), Color.css(0xe3ecfb)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                header
                ChannelRow(channels: AuthSection.allCases.map { section in
                    Channel(title: section.rawValue, symbol: "", color: 0x2f79e6, selected: model.section == section, shortTitle: section.rawValue, art: section.art) {
                        searchFocused = false
                        model.section = section
                    }
                }, theme: .light)
                ScrollView(showsIndicators: false) {
                    card
                        .id(model.section)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 110)
                }
                .scrollDismissesKeyboard(.interactively)
                .pullToRefresh { await model.refresh() }
            }
            if choosingDates {
                DateRangeSheet(from: model.from, to: model.to, confirm: { from, to in Task { await model.choose(from, to) } }, close: { showDates(false) })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .environment(\.colorScheme, .light)
        .task { await model.refresh() }
        .task { await model.checkAccess() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.refresh() } } else { model.leaveRemarks() }
        }
        .onDisappear {
            model.leaveRemarks()
            if choosingDates { nav.setPageHidesTabs(false) }
        }
        .sheet(isPresented: $choosingPDF) { AuthPDFSheet(model: model) }
        .alert("AUTH", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alert ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            // The arrow of Bag Room (LAKE).
            Button { nav.load(path: "/flights.html") } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left").font(.system(size: 14, weight: .bold))
                    Text("AUTH").font(LBSStyle.font(18, .black)).tracking(1.5)
                }
                .foregroundColor(.css(0x123662))
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Flights")
            Spacer(minLength: 4)
            Button { Task { await model.refresh() } } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 16, weight: .medium)).foregroundColor(.css(0x345780))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.refreshing)
            .opacity(model.refreshing ? 0.45 : 1)
            .accessibilityLabel("Refresh")
            AccountAvatarButton(nav: nav).padding(.horizontal, 2)
        }
        .padding(.leading, 4)
        .frame(height: 60)
        .padding(.top, 4)
        .padding(.horizontal, 12)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            NativeTitle(nav: nav) {
                Text(model.section.rawValue).font(LBSStyle.font(30, .heavy)).foregroundColor(LBSStyle.ink)
            }
            .padding(.bottom, 14)
            HStack(spacing: 10) {
                DateRangeField(from: model.from, to: model.to) { showDates(true) }
                if model.section.form == nil, model.canEdit { pdfButton }
            }
            .padding(.bottom, 10)
            searchBox
            switch model.section {
            case .denied: denied
            case .authorization: granted
            default: authorized
            }
        }
        .padding(EdgeInsets(top: 18, leading: 14, bottom: 20, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.88), Color.css(0xf3f7fe, 0.88)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.11), radius: 13, x: 0, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
        .padding(.top, 12)
    }

    private var denied: some View {
        let found = model.found
        let shown = found.filter { AuthKind($0) == model.kind }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ForEach(AuthKind.buttons, id: \.self) { kind in stat(kind, count: found.filter { AuthKind($0) == kind }.count) }
            }
            .padding(.top, 16)
            if model.rows.contains(where: { AuthKind($0) == .other }) {
                earlier(count: found.filter { AuthKind($0) == .other }.count).padding(.top, 10)
            }
            groupHead(model.kind.art, model.kind.title, shown.count)
            list(isEmpty: shown.isEmpty) {
                ForEach(shown, id: \.authKey) { row in AuthFormCard(model: model, form: .denied, row: row, open: model.expanded.contains(row.authKey)) { toggle(row.authKey) } }
            }
        }
    }

    /// The authorizations right away: they have no type (LAKE).
    private var granted: some View {
        let shown = model.foundGranted
        return VStack(alignment: .leading, spacing: 0) {
            groupHead(model.section.art, model.section.rawValue, shown.count)
            list(isEmpty: shown.isEmpty) {
                ForEach(shown, id: \.authKey) { row in AuthFormCard(model: model, form: .authorization, row: row, open: model.expanded.contains(row.authKey)) { toggle(row.authKey) } }
            }
        }
    }

    /// INVOL, SEAT/PDUG and PSM/MSG: the passengers right away, without the buttons (LAKE).
    private var authorized: some View {
        let passengers = model.passengers(model.section)
        return VStack(alignment: .leading, spacing: 0) {
            groupHead(model.section.art, model.section.rawValue, passengers.count)
            list(isEmpty: passengers.isEmpty) {
                ForEach(passengers) { passenger in
                    AuthPassengerCard(model: model, passenger: passenger, section: model.section, open: model.expanded.contains(passenger.id)) { toggle(passenger.id) }
                }
            }
        }
    }

    private func groupHead(_ art: String, _ title: String, _ count: Int) -> some View {
        HStack(spacing: 8) {
            LBSArt(name: art, size: 28)
            Text(title + " (\(count))").font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink)
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 18, leading: 2, bottom: 12, trailing: 2))
        .overlay(alignment: .bottom) { Color.css(0xdfe7f3).frame(height: 1) }
        .padding(.bottom, 14)
    }

    @ViewBuilder private func list<Cards: View>(isEmpty: Bool, @ViewBuilder cards: () -> Cards) -> some View {
        // A refresh that fails keeps the forms that are there.
        if case .failed(let message) = model.load {
            NativeErrorCard(title: "AUTH could not load", message: message, dark: false, retry: { Task { await model.refresh() } })
                .padding(.bottom, 14)
        }
        if model.load == .loading {
            muted("Loading...")
        } else if isEmpty {
            if model.load == .ready { muted("Nothing found on these dates.") }
        } else {
            LazyVStack(spacing: 14) { cards() }
        }
    }

    private func toggle(_ key: String) {
        searchFocused = false
        if model.expanded.contains(key) { model.expanded.remove(key) } else { model.expanded.insert(key) }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(LBSStyle.font(15)).foregroundColor(LBSStyle.muted).padding(.vertical, 8)
    }

    private func showDates(_ show: Bool) {
        searchFocused = false
        withAnimation(.easeOut(duration: 0.2)) { choosingDates = show }
        nav.setPageHidesTabs(show)
    }

    private var pdfButton: some View {
        Button { searchFocused = false; choosingPDF = true } label: {
            Label("PDF", systemImage: "arrow.down.doc")
                .font(LBSStyle.font(15, .semibold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 14).frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 12).fill(LBSStyle.blue))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Download PDF")
    }

    private var searchBox: some View {
        HStack {
            TextField(model.section.hint, text: $model.search)
                .font(LBSStyle.font(16)).foregroundColor(.css(0x142f59))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($searchFocused).submitLabel(.search)
            if model.search.isEmpty {
                Image(systemName: "magnifyingglass").foregroundColor(.css(0x526e93))
            } else {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.css(0x9bb0cc)) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0xcfdaea)))
    }

    /// The tall buttons of LBS.
    private func stat(_ kind: AuthKind, count: Int) -> some View {
        Button { searchFocused = false; model.kind = kind } label: {
            VStack(spacing: 6) {
                LBSArt(name: kind.art, size: 38)
                Text(kind.title).font(LBSStyle.arial(15)).lineLimit(1).minimumScaleFactor(0.7).frame(height: 17)
                Text(String(count)).font(LBSStyle.arial(34)).lineLimit(1).minimumScaleFactor(0.5).frame(height: 34)
            }
            .foregroundColor(LBSStyle.ink)
            .padding(.vertical, 16).padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(plate(on: model.kind == kind))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.kind == kind ? .isSelected : [])
    }

    private func earlier(count: Int) -> some View {
        Button { searchFocused = false; model.kind = .other } label: {
            HStack {
                Text(AuthKind.other.title).font(LBSStyle.arial(15))
                Spacer(minLength: 8)
                Text(String(count)).font(LBSStyle.arial(20))
            }
            .foregroundColor(LBSStyle.ink)
            .padding(.horizontal, 16).frame(height: 48)
            .background(plate(on: model.kind == .other))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.kind == .other ? .isSelected : [])
    }

    private func plate(on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return shape
            .fill(LinearGradient(colors: on ? [Color.css(0xf3f8ff), Color.css(0xd9e8ff)] : [.white, Color.css(0xf2f6fd)], startPoint: .top, endPoint: .bottom))
            .shadow(color: on ? Color.css(0x2f79e6, 0.18) : Color.css(0x3a5a9a, 0.1), radius: 8, x: 0, y: 6)
            .overlay(shape.strokeBorder(on ? Color.css(0x2f79e6) : Color.white.opacity(0.9), lineWidth: on ? 2 : 1))
    }
}

private extension ReportJSON {
    var authKey: String { reportShow(self, "key") }
}

/// The label column of a card, as narrow as its longest label ("Remark", "Submitted by"): LAKE wants no wide gap before the values.
private enum AuthLabel {
    static let passenger: CGFloat = 66
    static let denied: CGFloat = 92
}

/// A passenger of the Authorization Report: the date at the right (LAKE), the flight and seat below the name, then every entry with its remark.
private struct AuthPassengerCard: View {
    @ObservedObject var model: AuthModel
    let passenger: AuthPassenger
    let section: AuthSection
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        let row = passenger.row
        LBSTicket(open: open) {
            LBSCardHead(art: section.art, type: reportDay(row), open: open, toggle: toggle) {
                Text(reportShow(row, "passenger")).font(LBSStyle.font(19, .heavy)).foregroundColor(LBSStyle.blue)
                    .lineLimit(open ? nil : 1).minimumScaleFactor(0.7)
                Text(reportShow(row, "flightNo", "flight") + " · Seat " + reportShow(row, "seat")).font(LBSStyle.font(12)).foregroundColor(LBSStyle.muted)
            }
        } rows: {
            line("BN", reportShow(row, "bn"))
            line("Bags", reportShow(row, "bags"))
            ForEach(passenger.entries.indices, id: \.self) { index in
                line(section == .psm ? "MSG" : "Detail", reportShow(passenger.entries[index], "detail"))
                AuthRemarkRow(model: model, row: passenger.entries[index], id: AuthRemark.authorization(passenger.entries[index]),
                              labelWidth: AuthLabel.passenger, last: index == passenger.entries.count - 1)
            }
        }
    }

    private func line(_ label: String, _ value: String, last: Bool = false) -> some View {
        LBSSummaryRow(label: label, last: last, labelWidth: AuthLabel.passenger) { Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}

/// One submitted form: the ticket of LBS, and what was filled in when it is open.
private struct AuthFormCard: View {
    @ObservedObject var model: AuthModel
    let form: PassengerForm
    let row: ReportJSON
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            LBSTicket(open: open) {
                LBSCardHead(art: form == .denied ? AuthKind(row).art : AuthSection.authorization.art, type: reportShow(row, "flightNo"), open: open, toggle: toggle) {
                    Text(reportShow(row, "passenger")).font(LBSStyle.font(19, .heavy)).foregroundColor(LBSStyle.blue)
                        .lineLimit(open ? nil : 1).minimumScaleFactor(0.7)
                    Text(reportDay(row)).font(LBSStyle.font(12)).foregroundColor(LBSStyle.muted)
                }
            } rows: { summary }
            if open { details }
        }
        .task(id: open) { if open { await model.checkReview(row, form) } }
    }

    @ViewBuilder private var summary: some View {
        // Reason, or the time at the counter of a late passenger. The type is the button above.
        ForEach(refuseFacts(row).filter { $0.label != "Type" }, id: \.label) { fact in line(fact.label, fact.value) }
        AuthRemarkRow(model: model, row: row, id: AuthRemark.form(form, row), labelWidth: AuthLabel.denied)
        line("Submitted by", reportShow(row, "submittedBy"))
        line("Submitted at", reportText(row, "submittedAt").map(ReportDates.dayTime) ?? "-", last: true)
    }

    private func line(_ label: String, _ value: String, last: Bool = false) -> some View {
        LBSSummaryRow(label: label, last: last, labelWidth: AuthLabel.denied) { Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }

    @ViewBuilder private var details: some View {
        panel("Passenger information") {
            LBSFieldGrid(fields: [("Passport No.", reportShow(row, "passportNumber")), ("Nationality", reportShow(row, "nationality")),
                                  ("Date of birth", reportShow(row, "birthDate")), ("Expiry", reportShow(row, "passportExpiry"))], columns: 2)
        }
        let record = reportText(row, "recordText"), ticket = reportText(row, "ticketText")
        if form == .authorization {
            LBSPanel(radius: 12, border: .css(0xdce8f8)) { AuthScreens(model: model, key: row.authKey, record: record, ticket: ticket) }
        } else if record != nil || ticket != nil {
            LBSPanel(radius: 12, border: .css(0xdce8f8)) {
                if let record = record, let ticket = ticket {
                    AuthScreens(model: model, key: row.authKey, record: record, ticket: ticket)
                } else {
                    ReportScreenText(label: record == nil ? "Ticket" : "Record", text: record ?? ticket ?? "", tint: .css(0x17467c))
                }
            }
        }
        let photos = model.photos(row)
        if photos > 0 || model.canEdit {
            panel("Attachments (\(photos))") { AuthPhotos(model: model, form: form, key: row.authKey, count: photos) }
        }
        let review = model.review(row), canAcknowledge = model.canAcknowledge(row)
        if review != nil || canAcknowledge {
            panel("Review") {
                if let review = review { reviewLine(review) }
                if canAcknowledge { AuthAcknowledge(model: model, form: form, key: row.authKey).padding(.top, review == nil ? 0 : 14) }
            }
        }
    }

    private func reviewLine(_ review: ReportJSON) -> some View {
        let at = reportText(review, "acknowledgedAt")
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: at == nil ? "clock" : "checkmark.circle.fill")
                .font(.system(size: 21, weight: .semibold)).foregroundColor(.css(at == nil ? 0xb54708 : 0x12b76a))
            VStack(alignment: .leading, spacing: 3) {
                Text("Station Manager").font(LBSStyle.font(15, .bold)).foregroundColor(LBSStyle.ink)
                Text(at.map { "Acknowledged · " + ReportDates.dayTime($0) } ?? "Not acknowledged yet").font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
                if let comment = reportText(review, "comment") {
                    Text(comment).font(LBSStyle.font(14)).foregroundColor(LBSStyle.ink)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 3)
                }
            }
        }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder _ content: @escaping () -> Content) -> some View {
        LBSPanel(radius: 12, border: .css(0xdce8f8)) {
            Text(title).font(LBSStyle.font(15.2, .bold)).foregroundColor(.css(0x17467c)).padding(.bottom, 12)
            content()
        }
    }
}

/// Only the station manager sees this (LAKE): a comment, if wanted, and Acknowledge. It counts once.
private struct AuthAcknowledge: View {
    @ObservedObject var model: AuthModel
    let form: PassengerForm
    let key: String
    @FocusState private var writing: Bool

    var body: some View {
        let sending = model.acknowledging.contains(key)
        VStack(alignment: .leading, spacing: 10) {
            TextField("Comment (optional)", text: Binding(get: { model.comments[key] ?? "" }, set: { model.comments[key] = String($0.prefix(500)) }), axis: .vertical)
                .lineLimit(3...8)
                .font(LBSStyle.font(15)).foregroundColor(LBSStyle.ink)
                .focused($writing)
                .disabled(sending)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.css(0xf7faff)))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xcfdaea)))
                .accessibilityLabel("Comment")
            Button {
                writing = false
                Task { await model.acknowledge(key, form) }
            } label: {
                Text(sending ? "Saving…" : "Acknowledge").font(LBSStyle.font(16, .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 12).fill(LBSStyle.blue))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(sending)
            .opacity(sending ? 0.55 : 1)
        }
    }
}

/// The remark of a row: a field on an approved device, text for everybody else.
private struct AuthRemarkRow: View {
    @ObservedObject var model: AuthModel
    let row: ReportJSON
    let id: AuthRemark?
    let labelWidth: CGFloat
    var last = false

    var body: some View {
        LBSSummaryRow(label: "Remark", last: last, labelWidth: labelWidth) {
            if model.canEdit, let id = id {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Enter remark", text: Binding(get: { model.remark(id, row) }, set: { model.editRemark(id, row, $0) }),
                              onEditingChanged: { editing in if !editing { model.leaveRemark(id) } })
                        .font(LBSStyle.font(15, .semibold)).foregroundColor(LBSStyle.ink)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Color.css(0xf7faff)))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xcfdaea)))
                        .opacity(model.savingRemarks.contains(id) ? 0.65 : 1)
                        .accessibilityLabel("Remark for " + reportShow(row, "passenger"))
                    if model.failedRemarks.contains(id) {
                        Text("Not saved. Please change it again.").font(LBSStyle.font(12, .semibold)).foregroundColor(.css(0xb42318))
                    }
                }
            } else {
                let text = model.remark(id, row)
                Text(text.isEmpty ? "-" : text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Record and Ticket in one box, with a tab at the left and at the right (LAKE). The one that an
/// authorization does not have yet is added there.
private struct AuthScreens: View {
    @ObservedObject var model: AuthModel
    let key: String
    let record: String?
    let ticket: String?
    @State private var showsTicket = false
    @State private var copied = false

    private var text: String? { showsTicket ? ticket : record }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                tab("Record", ticket: false)
                tab("Ticket", ticket: true)
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.css(0xe6eefa)))
            // Each text starts at its own left edge.
            if let text = text { screen(text) } else { AuthAddText(model: model, missing: AuthMissingText(key: key, field: showsTicket ? "ticketText" : "recordText")).id(showsTicket) }
        }
    }

    @ViewBuilder private func screen(_ text: String) -> some View {
        ReportScreen(text: text).id(showsTicket)
        HStack {
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = text
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(LBSStyle.font(13, .semibold)).foregroundColor(.css(0x17467c))
                    .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsTicket ? "Copy Ticket text" : "Copy Record text")
        }
    }

    private func tab(_ title: String, ticket: Bool) -> some View {
        let on = showsTicket == ticket
        return Button {
            showsTicket = ticket
            copied = false
        } label: {
            Text(title).font(LBSStyle.font(15, .bold)).foregroundColor(on ? .white : .css(0x17467c))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? LBSStyle.blue : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Take photo, correct the text, Save: as on the pages of the form.
private struct AuthAddText: View {
    @ObservedObject var model: AuthModel
    let missing: AuthMissingText
    @State private var showCamera = false

    var body: some View {
        let draft = model.drafts[missing] ?? ""
        let isEmpty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let saving = model.savingTexts.contains(missing)
        VStack(alignment: .leading, spacing: 10) {
            if model.readingTexts.contains(missing) {
                ProgressView("Reading…").frame(maxWidth: .infinity, minHeight: 48)
            } else {
                Button { showCamera = true } label: {
                    Label(isEmpty ? "Take photo" : "Add another photo", systemImage: "camera.fill")
                        .font(LBSStyle.font(15, .bold)).foregroundColor(.css(0x17467c))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xe3edfb)))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0x92b3e0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(saving || !UIImagePickerController.isSourceTypeAvailable(.camera))
                if !isEmpty {
                    ScreenTextEditor(text: Binding(get: { model.drafts[missing] ?? "" }, set: { model.setDraft(missing, $0) }), label: missing.label)
                        .disabled(saving)
                    Button { Task { await model.saveText(missing) } } label: {
                        Text(saving ? "Saving…" : "Save").font(LBSStyle.font(16, .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(RoundedRectangle(cornerRadius: 12).fill(LBSStyle.blue))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(saving)
                    .opacity(saving ? 0.55 : 1)
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            MissFlightCameraPicker(onImage: { image in Task { await model.readText(image, for: missing) } }, onDone: { showCamera = false })
                .ignoresSafeArea()
        }
    }
}

/// The photos of a form, and on an approved device the camera and photo library to add more.
private struct AuthPhotos: View {
    @ObservedObject var model: AuthModel
    let form: PassengerForm
    let key: String
    let count: Int
    @State private var showCamera = false
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        // The server takes six at a time.
        let left = min(6, AuthModel.maxPhotos - count)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<count, id: \.self) { ReportPhoto(path: "\(form.base)-list/\(key)/photo/\($0)") }
                if model.addingPhotos.contains(key) {
                    ProgressView().frame(width: 84, height: 84)
                } else if model.canEdit, left > 0 {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { tile("camera.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Take photo")
                    }
                    PhotosPicker(selection: $picked, maxSelectionCount: left, matching: .images, preferredItemEncoding: .compatible) {
                        tile("photo.on.rectangle")
                    }
                    .buttonStyle(.plain).accessibilityLabel("Choose photos")
                }
            }
        }
        .onChange(of: picked) { items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await model.addPhotos(await RefuseImage.load(items), to: key, form) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            MissFlightCameraPicker(onImage: { image in Task { await model.addPhotos([image], to: key, form) } }, onDone: { showCamera = false })
                .ignoresSafeArea()
        }
    }

    private func tile(_ symbol: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Image(systemName: symbol).font(.system(size: 22)).foregroundColor(.css(0x526e93))
            .frame(width: 84, height: 84)
            .background(shape.fill(Color.css(0xf2f6fd)))
            .overlay(shape.strokeBorder(Color.css(0xcfdaea), lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// The dates and flight of the Authorization Report PDF. It holds INVOL, SEAT/PDUG and PSM/MSG together, as in Report.
private struct AuthPDFSheet: View {
    @ObservedObject var model: AuthModel
    @Environment(\.dismiss) private var dismiss
    @State private var from: Date
    @State private var to: Date
    @State private var flight = ""
    @State private var problem: String?
    @State private var working = false

    init(model: AuthModel) {
        self.model = model
        let first = ReportDates.parse(model.from) ?? Date()
        let last = ReportDates.parse(max(model.from, min(model.to, ReportDates.today))) ?? first
        _from = State(initialValue: first)
        _to = State(initialValue: last)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Authorization Report").font(LBSStyle.font(20, .heavy)).foregroundColor(LBSStyle.ink)
                Spacer(minLength: 8)
                Button("Cancel") { dismiss() }.font(LBSStyle.font(15, .semibold)).foregroundColor(LBSStyle.blue)
            }
            DatePicker("From", selection: $from, displayedComponents: .date)
            DatePicker("To", selection: $to, displayedComponents: .date)
            HStack {
                Text("Flight")
                Spacer(minLength: 8)
                Picker("Flight", selection: $flight) {
                    Text("All flights").tag("")
                    ForEach(reportFlights, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            if let problem = problem {
                Text(problem).font(LBSStyle.font(14)).foregroundColor(.css(0xb42318)).fixedSize(horizontal: false, vertical: true)
            }
            Button { download() } label: {
                Text(working ? "Loading..." : "Download PDF").font(LBSStyle.font(16, .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(RoundedRectangle(cornerRadius: 14).fill(LBSStyle.blue))
            }
            .buttonStyle(.plain)
            .disabled(working)
            .opacity(working ? 0.6 : 1)
            Spacer(minLength: 0)
        }
        .font(LBSStyle.font(16)).foregroundColor(LBSStyle.ink)
        .padding(20)
        .environment(\.calendar, ReportDates.calendar)
        .environment(\.timeZone, ReportDates.calendar.timeZone)
        .environment(\.colorScheme, .light)
        .background(Color.css(0xf3f7fe).ignoresSafeArea())
        .presentationDetents([.medium])
    }

    private func download() {
        working = true
        problem = nil
        Task {
            problem = await model.downloadPDF(from: ReportDates.ymd(from), to: ReportDates.ymd(to), flight: flight)
            working = false
        }
    }
}
