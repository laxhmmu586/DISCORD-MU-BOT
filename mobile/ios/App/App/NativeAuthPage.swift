import SwiftUI

// AUTH (home > Auth, only in the app), in the look of LBS: the submitted DENIED forms, to read. The
// form itself is under Form (NativeRefuse.swift). The second icon is the place of Report's
// Authorization Report, which moves here later; until then it opens Report.
// Every signed-in employee may read them (/refuse-list), without the approved device Report needs.

private enum AuthKind: String, CaseIterable {
    case counter, late, gate
    /// Forms of an app that did not ask for a type yet. Shown only when a month has some.
    case other

    static let buttons: [AuthKind] = [.counter, .late, .gate]

    init(_ row: ReportJSON) { self = AuthKind(rawValue: reportText(row, "kind") ?? "") ?? .other }

    var title: String { self == .other ? "No type" : rawValue.capitalized }
    /// Pictures of the app itself (LBSArt).
    var art: String { self == .other ? "FormDenied" : "Auth" + rawValue.capitalized }
}

@MainActor
private final class AuthModel: ObservableObject {
    enum Load: Equatable { case loading, failed(String), ready }

    @Published var load = Load.loading
    @Published private(set) var rows: [ReportJSON] = []
    @Published var month = String(ReportDates.today.prefix(7))
    @Published var search = ""
    @Published var kind = AuthKind.counter
    @Published var expanded = Set<String>()
    @Published private(set) var refreshing = false
    private var generation = 0

    func choose(_ next: String) async {
        guard next != month else { return }
        month = next
        rows = []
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
        do {
            let answer = try await NativeAPI.request("/refuse-list?from=\(month)-01&to=\(Self.lastDay(of: month))").check("The DENIED forms could not be loaded.")
            guard run == generation else { return }
            guard let list = ReportJSONParser.parse(answer.body)?["rows"] else { throw NativeAPI.Failure.message("The DENIED forms could not be read.") }
            rows = list.list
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

    static func lastDay(of month: String) -> String {
        guard let first = ReportDates.parse(month + "-01"), let days = ReportDates.calendar.range(of: .day, in: .month, for: first) else { return month + "-28" }
        return month + String(format: "-%02d", days.count)
    }

    /// This month and the 23 before it.
    static var months: [String] {
        guard let first = ReportDates.parse(ReportDates.today.prefix(7) + "-01") else { return [] }
        return (0..<24).compactMap { ReportDates.calendar.date(byAdding: .month, value: -$0, to: first) }.map { String(ReportDates.ymd($0).prefix(7)) }
    }

    /// The forms of the month that match the search, whatever their type.
    var found: [ReportJSON] {
        let needle = search.trimmingCharacters(in: .whitespaces).uppercased()
        guard !needle.isEmpty else { return rows }
        return rows.filter { row in
            ["passenger", "ticketNumber", "passportNumber", "flightNo"].contains { (reportText(row, $0) ?? "").uppercased().contains(needle) }
        }
    }
}

struct NativeAuthPageView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = AuthModel()
    @FocusState private var searchFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color.css(0xeef4ff), Color.css(0xe3ecfb)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                header
                ChannelRow(channels: [
                    Channel(title: "DENIED", symbol: "", color: 0x2f79e6, selected: true, shortTitle: "DENIED", art: "FormDenied") {},
                    Channel(title: "Authorization Report", symbol: "", color: 0x2f79e6, shortTitle: "Auth", art: "HomeAuth") { nav.load(path: "/report.html?mode=psm") }
                ], theme: .light)
                ScrollView(showsIndicators: false) {
                    card
                        .padding(.horizontal, 12)
                        .padding(.bottom, 110)
                }
                .scrollDismissesKeyboard(.interactively)
                .pullToRefresh { await model.refresh() }
            }
        }
        .environment(\.colorScheme, .light)
        .task { await model.refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.refresh() } }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("AUTH").font(LBSStyle.font(18, .black)).tracking(1.5).foregroundColor(.css(0x123662))
                .accessibilityAddTraits(.isHeader)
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
        let found = model.found
        let shown = found.filter { AuthKind($0) == model.kind }
        return VStack(alignment: .leading, spacing: 0) {
            NativeTitle(nav: nav) {
                Text("DENIED").font(LBSStyle.font(30, .heavy)).foregroundColor(LBSStyle.ink)
            }
            .padding(.bottom, 14)
            monthMenu.padding(.bottom, 10)
            searchBox
            HStack(spacing: 10) {
                ForEach(AuthKind.buttons, id: \.self) { kind in stat(kind, count: found.filter { AuthKind($0) == kind }.count) }
            }
            .padding(.top, 16)
            if model.rows.contains(where: { AuthKind($0) == .other }) {
                earlier(count: found.filter { AuthKind($0) == .other }.count).padding(.top, 10)
            }
            HStack(spacing: 8) {
                LBSArt(name: model.kind.art, size: 28)
                Text(model.kind.title + " (\(shown.count))").font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink)
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 18, leading: 2, bottom: 12, trailing: 2))
            .overlay(alignment: .bottom) { Color.css(0xdfe7f3).frame(height: 1) }
            list(shown).padding(.top, 14)
        }
        .padding(EdgeInsets(top: 18, leading: 14, bottom: 20, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.88), Color.css(0xf3f7fe, 0.88)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.11), radius: 13, x: 0, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
        .padding(.top, 12)
    }

    @ViewBuilder private func list(_ rows: [ReportJSON]) -> some View {
        // A refresh that fails keeps the forms that are there.
        if case .failed(let message) = model.load {
            NativeErrorCard(title: "DENIED could not load", message: message, dark: false, retry: { Task { await model.refresh() } })
                .padding(.bottom, 14)
        }
        if model.load == .loading {
            muted("Loading DENIED forms...")
        } else if rows.isEmpty {
            if model.load == .ready { muted("No matching forms.") }
        } else {
            LazyVStack(spacing: 14) {
                ForEach(rows, id: \.authKey) { row in AuthDeniedCard(row: row, open: model.expanded.contains(row.authKey)) { toggle(row.authKey) } }
            }
        }
    }

    private func toggle(_ key: String) {
        searchFocused = false
        if model.expanded.contains(key) { model.expanded.remove(key) } else { model.expanded.insert(key) }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(LBSStyle.font(15)).foregroundColor(LBSStyle.muted).padding(.vertical, 8)
    }

    private var monthMenu: some View {
        Menu {
            ForEach(AuthModel.months, id: \.self) { month in Button(LBSDate.monthName(month)) { Task { await model.choose(month) } } }
        } label: {
            HStack {
                Image(systemName: "calendar")
                Text(LBSDate.monthName(model.month))
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(LBSStyle.font(15, .semibold)).foregroundColor(.css(0x142f59))
            .padding(.horizontal, 14).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xcfdaea)))
        }
    }

    private var searchBox: some View {
        HStack {
            TextField("Search name / ticket...", text: $model.search)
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

/// One submitted form: the ticket of LBS, and what was filled in when it is open.
private struct AuthDeniedCard: View {
    let row: ReportJSON
    let open: Bool
    let toggle: () -> Void

    /// LAKE wants the station manager's review only; Report still shows everyone's.
    private var review: ReportJSON? { row["reviews"]?.list.first { reportText($0, "role") == "Station Manager" } }

    var body: some View {
        VStack(spacing: 12) {
            LBSTicket(open: open) {
                LBSCardHead(art: AuthKind(row).art, type: reportShow(row, "flightNo"), open: open, toggle: toggle) {
                    Text(reportShow(row, "passenger")).font(LBSStyle.font(19, .heavy)).foregroundColor(LBSStyle.blue)
                        .lineLimit(open ? nil : 1).minimumScaleFactor(0.7)
                    Text(reportDay(row)).font(LBSStyle.font(12)).foregroundColor(LBSStyle.muted)
                }
            } rows: { summary }
            if open { details }
        }
    }

    @ViewBuilder private var summary: some View {
        // Reason, or the time at the counter of a late passenger. The type is the button above.
        ForEach(refuseFacts(row).filter { $0.label != "Type" }, id: \.label) { fact in line(fact.label, fact.value) }
        line("Ticket No.", reportShow(row, "ticketNumber"))
        line("Remark", reportShow(row, "remark"))
        line("Submitted by", reportShow(row, "submittedBy"))
        line("Submitted at", reportText(row, "submittedAt").map(ReportDates.dayTime) ?? "-", last: true)
    }

    private func line(_ label: String, _ value: String, last: Bool = false) -> some View {
        LBSSummaryRow(label: label, last: last) { Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }

    @ViewBuilder private var details: some View {
        panel("Passenger information") {
            LBSFieldGrid(fields: [("Passport No.", reportShow(row, "passportNumber")), ("Nationality", reportShow(row, "nationality")),
                                  ("Date of birth", reportShow(row, "birthDate")), ("Expiry", reportShow(row, "passportExpiry"))], columns: 2)
        }
        let record = reportText(row, "recordText"), ticket = reportText(row, "ticketText")
        if record != nil || ticket != nil {
            LBSPanel(radius: 12, border: .css(0xdce8f8)) {
                if let text = record { ReportScreenText(label: "Record", text: text, tint: .css(0x17467c)) }
                if let text = ticket { ReportScreenText(label: "Ticket", text: text, tint: .css(0x17467c)) }
            }
        }
        let photos = Int(row["photos"]?.amount ?? 0)
        if photos > 0 {
            panel("Attachments (\(photos))") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<photos, id: \.self) { ReportPhoto(path: "/refuse-list/\(row.authKey)/photo/\($0)") }
                    }
                }
            }
        }
        if let review = review { panel("Review") { reviewLine(review) } }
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
