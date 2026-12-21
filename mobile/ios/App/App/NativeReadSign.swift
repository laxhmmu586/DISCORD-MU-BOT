import SwiftUI
import QuickLook
import UIKit
import UniformTypeIdentifiers

// MARK: - Native Read & Sign

/// Read & Sign as it looks in the app (read-sign.css + portal-light / workspace-glass at phone
/// width, plus the app's own rules: no "All memos" button, opens on "To sign"). Same calls as
/// read-sign.js through people-api.js: GET /read-sign-api, GET /read-sign-api/:id, POST …/sign,
/// …/recipients, …/completion, GET …/attachments/:file, and POST /read-sign-api to publish a new
/// memo (ReadSignComposeSheet). Printing the register opens the web version.
struct NativeReadSignView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = ReadSignModel()

    var body: some View {
        ZStack(alignment: .top) {
            ReadSignStyle.page.ignoresSafeArea()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ReadSignHeader(model: model, nav: nav)
                        ReadSignContent(model: model, nav: nav)
                            .padding(.horizontal, 12)
                            .padding(.top, 16)
                            .padding(.bottom, 28 + 90)
                    }
                    .background(ReadSignStyle.frame)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.scrollTarget) { target in
                    guard let target = target else { return }
                    withAnimation(.easeInOut(duration: 0.3)) { reader.scrollTo("rs-card-" + target, anchor: .top) }
                    model.scrollTarget = nil
                }
            }
            // The band behind the time and battery: the top of the page's header.
            VStack(spacing: 0) {
                ReadSignStyle.statusBand.frame(height: 0).ignoresSafeArea(edges: .top)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .light)
        .sheet(isPresented: $model.composing) { ReadSignComposeSheet(model: model) }
        .onAppear { model.start(query: nav.nativeQuery) }
        .onDisappear { model.stop() }
    }
}

// MARK: - Look (values from the web CSS at 390 px)

private enum ReadSignStyle {
    static let page = Color.css(0xe3e9f5)
    static let frame = Color.css(0xeff3fa)
    static let statusBand = Color.css(0xf9fbfd)
    static let heading = Color.css(0x172645)
    static let text = Color.css(0x1c2b47)
    static let muted = Color.css(0x4f6083)
    static let status = Color.css(0x304a7e)
    static let eyebrow = Color.css(0x7b94c7)
    static let buttonFill = Color.css(0xf7f9fd)
    static let buttonBorder = Color.css(0xd5dce9)
    static let buttonText = Color.css(0x273b63)
    static let primary = Color.css(0x214fac)
    static let inputBorder = Color.css(0xd3d9e6)
    static let inputText = Color.css(0x1e2c48)
    static let tableText = Color.css(0x202f4e)
    static let tableHead = Color.css(0x48597c)
    static let tableHeadFill = Color.css(0xf7f9fc)
    static let tableLine = Color.css(0xe7eaf1)
    static let ink = Color.css(0x102c48)

    /// Inter / Segoe UI are not on iPhone, so the page falls back to Arial.
    static func font(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "Arial-BoldMT" : "ArialMT", fixedSize: size)
    }
}

private extension View {
    /// CSS line-height on a SwiftUI Text (Arial's own line is about 1.15 em).
    func rsLine(_ size: CGFloat, _ height: CGFloat) -> some View {
        let extra = max(0, size * height - size * 1.15)
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }

    /// The workspace-glass card (.profile-panel, .rs-sign-box).
    func rsGlass(radius: CGFloat = 21) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.72), Color.css(0xf1f4fb, 0.55)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Color.css(0x3c578d, 0.07), radius: 12, x: 0, y: 9)
        )
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.85)))
    }
}

/// `.rs-shell button` (portal-light) and `.rs-primary`.
private struct ReadSignButtonStyle: ButtonStyle {
    var primary = false
    var size: CGFloat = 12
    var padding = EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16)
    var radius: CGFloat = 8
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReadSignStyle.font(size))
            .foregroundColor(primary ? .white : ReadSignStyle.buttonText)
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(primary ? ReadSignStyle.primary : ReadSignStyle.buttonFill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(primary ? ReadSignStyle.primary : ReadSignStyle.buttonBorder))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
    }
}

/// flex-wrap rows (attachment buttons).
private struct ReadSignFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0, x + size.width > maxWidth { y += row + spacing; x = 0; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: subviews.isEmpty ? 0 : y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0, x + size.width > maxWidth { y += row + spacing; x = 0; row = 0 }
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - Data

private struct ReadSignMemo: Identifiable {
    let raw: [String: Any]

    var id: String { str("id") }
    var subject: String { str("subject") }
    var memoNumber: String { str("memoNumber") }
    var myStatus: String { str("myStatus") }
    var body: String { str("body") }

    func str(_ key: String) -> String { ReadSignMemo.string(raw[key]) }
    func int(_ key: String) -> Int? { (raw[key] as? NSNumber)?.intValue }
    func bool(_ key: String) -> Bool { (raw[key] as? NSNumber)?.boolValue ?? false }
    func list(_ key: String) -> [[String: Any]] { raw[key] as? [[String: Any]] ?? [] }
    func dict(_ key: String) -> [String: Any]? { raw[key] as? [String: Any] }

    static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }
}

/// date() in read-sign.js: en-US, America/Los_Angeles.
private enum ReadSignDate {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let plain = ISO8601DateFormatter()
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        formatter.dateFormat = format
        return formatter
    }
    private static let longFormat = formatter("MMM d, yyyy, h:mm a")
    private static let shortFormat = formatter("MMM d, yyyy")

    static func parse(_ text: String) -> Date? {
        fractional.date(from: text) ?? plain.date(from: text)
    }
    static func long(_ text: String) -> String {
        guard let date = parse(text) else { return "Invalid Date PT" }
        return longFormat.string(from: date) + " PT"
    }
    static func short(_ text: String) -> String {
        guard let date = parse(text) else { return "Invalid Date" }
        return shortFormat.string(from: date)
    }
}

/// The signature pad's strokes, kept apart from the page so drawing redraws only the pad.
@MainActor
private final class ReadSignPad: ObservableObject {
    @Published var strokes: [[CGPoint]] = []
    @Published var drawing = false

    var pointCount: Int { strokes.reduce(0) { $0 + $1.count } }

    func add(_ point: CGPoint) {
        if drawing, !strokes.isEmpty {
            strokes[strokes.count - 1].append(point)
        } else {
            drawing = true
            strokes.append([point])
        }
    }

    func end() {
        guard drawing else { return }
        if let last = strokes.last, last.count < 2 { strokes.removeLast() }
        drawing = false
    }

    func clear() {
        strokes = []
        drawing = false
    }
}

@MainActor
private final class ReadSignModel: ObservableObject {
    @Published var memos: [ReadSignMemo] = []
    @Published var canPublish = false
    /// Recipient choices of the publisher (#memo-account options) and the default one.
    @Published var publishOptions: [ReadSignPublishOption] = []
    @Published var defaultPublishTarget = ""
    @Published var composing = false
    @Published var subtitle = "Stay informed. Read, acknowledge and sign."
    @Published var loaded = false
    @Published var loadError: String?
    @Published var status = "Loading Read & Sign…"
    @Published var filter = "pending"
    @Published var search = ""
    @Published var selected: ReadSignMemo?
    @Published var expanded = false
    @Published var scrollTarget: String?
    @Published var busy = false
    @Published var acknowledged = false
    @Published var now = Date()
    @Published var reportStation = ""
    @Published var reportAccount: String?
    @Published var recipientSelection: Set<String> = []
    @Published var recipientStatus = ""
    @Published var downloading: Set<String> = []
    @Published var accountName = ""
    @Published var avatar: String?

    let pad = ReadSignPad()
    private var clockOffset: TimeInterval = 0
    private var revision = 0
    private var reportRefreshing = false
    private var reportMemoID: String?
    private var pendingScroll = false
    private var started = false
    private var ticker: Timer?
    private var refresher: Timer?
    private static let fallback = "Unable to reach the service. Please retry."

    // MARK: Lifecycle

    func start(query: [String: String]) {
        startTimers()
        guard !started else { return }
        started = true
        Task { await loadProfile() }
        Task { await initial(query: query) }
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        refresher?.invalidate(); refresher = nil
    }

    func retry() {
        Task { await initial(query: [:]) }
    }

    private func startTimers() {
        if ticker == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        }
        if refresher == nil {
            let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.refreshReports() }
            }
            RunLoop.main.add(timer, forMode: .common)
            refresher = timer
        }
    }

    /// firebase.auth().onAuthStateChanged in read-sign.js, plus the app's "To sign" default.
    private func initial(query: [String: String]) async {
        loadError = nil
        status = "Loading Read & Sign…"
        do {
            try await load()
            loaded = true
            let history = query["view"] == "history"
            let memoID = query["memo"].flatMap { $0.isEmpty ? nil : $0 }
            filter = history ? "signed" : (memoID == nil ? "pending" : "all")
            if let id = memoID {
                expanded = true
                pendingScroll = true
                try await open(id)
            } else if let first = history ? memos.first(where: { $0.myStatus == "signed" }) : memos.first {
                try await open(first.id)
            }
            status = ""
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            if loaded {
                status = error.localizedDescription
            } else {
                status = ""
                loadError = error.localizedDescription
            }
        }
    }

    private func report(_ error: Error) {
        if case NativeAPI.Failure.signedOut = error {
            WebNavigator.shared.nativeSignedOutLocally()
        } else {
            status = error.localizedDescription
        }
    }

    private static func path(_ id: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }

    // MARK: Reads

    private func load() async throws {
        let response = try await NativeAPI.request("/read-sign-api").check(Self.fallback)
        let object = response.object
        memos = (object["memos"] as? [[String: Any]] ?? []).map(ReadSignMemo.init)
        canPublish = (object["canPublish"] as? NSNumber)?.boolValue ?? false
        if let main = object["mainAccount"] as? [String: Any] {
            subtitle = ReadSignMemo.string(main["station"]) + " / " + ReadSignMemo.string(main["account"]) + " · Read, acknowledge and sign."
        }
        publishChoices(object)
    }

    static func accountJSON(_ station: String, _ account: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [station, account]),
              let text = String(data: data, encoding: .utf8) else { return "[\"\(station)\",\"\(account)\"]" }
        return text
    }

    /// read-sign.js load(): the #memo-account options.
    private func publishChoices(_ object: [String: Any]) {
        let main = object["mainAccount"] as? [String: Any] ?? [:]
        let mainStation = ReadSignMemo.string(main["station"]), mainAccount = ReadSignMemo.string(main["account"])
        let all = (object["canSelectAccounts"] as? NSNumber)?.boolValue ?? false
        var options: [ReadSignPublishOption] = all ? [ReadSignPublishOption(label: "All accounts", value: "ALL")] : []
        var scopes = object["recipientAccounts"] as? [[String: Any]] ?? []
        let isLaxMu = { (scope: [String: Any]) in ReadSignMemo.string(scope["station"]) == "LAX" && ReadSignMemo.string(scope["account"]) == "MU" }
        if mainStation == "LAX" && mainAccount == "MU" && !scopes.contains(where: isLaxMu) { scopes.append(main) }
        for scope in scopes {
            let station = ReadSignMemo.string(scope["station"]), account = ReadSignMemo.string(scope["account"])
            if isLaxMu(scope) { options.append(ReadSignPublishOption(label: "All LAX / MU (including Cross Account)", value: "LAX_MU_ALL")) }
            options.append(ReadSignPublishOption(label: isLaxMu(scope) ? "Main Account LAX / MU" : station + " / " + account,
                                                 value: Self.accountJSON(station, account)))
        }
        publishOptions = options
        let preferred = all ? "ALL" : Self.accountJSON(mainStation, mainAccount)
        defaultPublishTarget = options.contains(where: { $0.value == preferred }) ? preferred : (options.first?.value ?? preferred)
    }

    /// The publisher's Publish: POST /read-sign-api, then the new memo opens.
    func publish(_ body: [String: Any]) async throws {
        let response = try await NativeAPI.request("/read-sign-api", method: "POST", json: body).check(Self.fallback)
        let id = ReadSignMemo.string(response.object["id"])
        try await load()
        if !id.isEmpty {
            filter = "all"
            expanded = true
            pendingScroll = true
            try await open(id)
        }
        status = "Published. Email reminders are queued; delivery status appears beside each employee in the register."
    }

    private func open(_ id: String) async throws {
        revision += 1
        let mine = revision
        let response = try await NativeAPI.request("/read-sign-api/" + Self.path(id)).check(Self.fallback)
        guard mine == revision else { return }
        let memo = ReadSignMemo(raw: response.object)
        if let server = ReadSignDate.parse(memo.str("serverNow")) { clockOffset = server.timeIntervalSinceNow }
        selected = memo
        if reportMemoID != memo.id {
            reportMemoID = memo.id
            reportStation = Self.stations(memo).first ?? ""
            reportAccount = nil
        }
        recipientSelection = []
        recipientStatus = ""
        pad.clear()
        acknowledged = false
        now = Date()
        if pendingScroll, expanded {
            pendingScroll = false
            scrollTarget = memo.id
        }
    }

    private func loadProfile() async {
        guard let response = try? await NativeAPI.request("/profile-api"), response.ok,
              let profile = response.object["profile"] as? [String: Any] else { return }
        let nickname = ReadSignMemo.string(profile["nickname"])
        let name = ReadSignMemo.string(profile["name"])
        accountName = !nickname.isEmpty ? nickname : (!name.isEmpty ? name : "Account")
        let picture = ReadSignMemo.string(profile["avatar"])
        avatar = picture.isEmpty ? nil : picture
    }

    // MARK: List

    var visible: [ReadSignMemo] {
        let query = search.lowercased()
        return memos.filter { memo in
            let status = memo.myStatus
            let inView = filter == "all" || (filter == "signed" && status == "signed")
                || (filter == "pending" && (status == "pending" || status == "overdue"))
                || (filter == "overdue" && status == "overdue")
            return inView && (query.isEmpty || (memo.subject + " " + memo.memoNumber).lowercased().contains(query))
        }
    }

    func count(_ stat: String) -> Int {
        switch stat {
        case "pending": return memos.filter { $0.myStatus == "pending" || $0.myStatus == "overdue" }.count
        case "signed": return memos.filter { $0.myStatus == "signed" }.count
        default: return memos.filter { $0.myStatus == "overdue" }.count
        }
    }

    /// The memo opens right under its card, one at a time; tapping it again closes it.
    func tap(_ memo: ReadSignMemo) {
        if selected?.id == memo.id {
            expanded.toggle()
            if expanded { scrollTarget = memo.id }
            return
        }
        expanded = true
        pendingScroll = true
        Task {
            do { try await open(memo.id) } catch { report(error) }
        }
    }

    func refresh() {
        Task {
            do {
                try await load()
                if let id = selected?.id { try await open(id) }
                status = "Updated."
            } catch {
                report(error)
            }
        }
    }

    // MARK: Writes

    /// POST /read-sign-api/:id/sign {acknowledged, strokes} (strokes as 0…1 points, like the canvas).
    func sign() {
        guard !busy, let memo = selected else { return }
        if !acknowledged { status = "Confirm that you have read and understood the memo."; return }
        if pad.pointCount < 6 { status = "Draw your full handwritten signature."; return }
        busy = true
        let id = memo.id
        let strokes = pad.strokes.map { stroke in stroke.map { [Double($0.x), Double($0.y)] } }
        Task {
            defer { busy = false }
            do {
                try await NativeAPI.request("/read-sign-api/" + Self.path(id) + "/sign", method: "POST",
                                            json: ["acknowledged": true, "strokes": strokes]).check(Self.fallback)
                try await load()
                try await open(id)
                status = "Your signature and acknowledgement date have been saved."
            } catch {
                report(error)
            }
        }
    }

    /// POST /read-sign-api/:id/recipients {employeeIds}
    func addRecipients() {
        guard !busy, let memo = selected else { return }
        let ids = memo.list("availableRecipients").map { ReadSignMemo.string($0["id"]) }.filter { recipientSelection.contains($0) }
        if ids.isEmpty { recipientStatus = "Select at least one employee."; return }
        busy = true
        let id = memo.id
        Task {
            defer { busy = false }
            do {
                try await NativeAPI.request("/read-sign-api/" + Self.path(id) + "/recipients", method: "POST",
                                            json: ["employeeIds": ids]).check(Self.fallback)
                try await load()
                try await open(id)
                status = "Employees added. They can now sign this memo; email reminders are queued."
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
            } catch {
                recipientStatus = error.localizedDescription
            }
        }
    }

    /// POST /read-sign-api/:id/completion {action: send | cancel}
    func sendCompletion(_ action: String) {
        guard !busy, let id = selected?.id else { return }
        revision += 1
        busy = true
        Task {
            defer { busy = false }
            do {
                try await NativeAPI.request("/read-sign-api/" + Self.path(id) + "/completion", method: "POST",
                                            json: ["action": action]).check(Self.fallback)
                try await load()
                try await open(id)
                status = action == "cancel" ? "Completion sending cancelled." : "Completion scheduled. You have two minutes to cancel."
            } catch {
                report(error)
            }
        }
    }

    // MARK: Attachments

    /// GET /read-sign-api/:id/attachments/:file, then shown with Quick Look (share / save from there).
    func openAttachment(_ file: [String: Any]) {
        guard let memo = selected else { return }
        let fileID = ReadSignMemo.string(file["id"])
        let name = ReadSignMemo.string(file["name"])
        guard !downloading.contains(fileID) else { return }
        downloading.insert(fileID)
        Task {
            defer { downloading.remove(fileID) }
            do {
                let response = try await NativeAPI.request("/read-sign-api/" + Self.path(memo.id) + "/attachments/" + Self.path(fileID))
                    .check(Self.fallback)
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ReadSign", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                if safe.isEmpty { safe = "attachment" }
                let url = folder.appendingPathComponent(safe)
                try response.body.write(to: url, options: .atomic)
                ReadSignPreview.present(url)
            } catch {
                report(error)
            }
        }
    }

    // MARK: Completion countdown and live reports

    var completionSeconds: Int {
        guard let report = selected?.dict("completion"),
              let deliver = ReadSignDate.parse(ReadSignMemo.string(report["deliverAt"])) else { return 0 }
        return max(0, Int(ceil(deliver.timeIntervalSince(now) - clockOffset)))
    }

    private func tick() {
        now = Date()
        guard let memo = selected, let report = memo.dict("completion"),
              ReadSignMemo.string(report["status"]) == "queued",
              completionSeconds == 0, !busy, !reportRefreshing else { return }
        reportRefreshing = true
        Task {
            defer { reportRefreshing = false }
            do { try await open(memo.id) } catch { self.report(error) }
        }
    }

    /// Every 15 s an all-accounts memo is read again (the completion reports change as accounts send).
    private func refreshReports() async {
        guard let memo = selected, memo.bool("allAccounts"), !busy, !pad.drawing, pad.strokes.isEmpty,
              recipientSelection.isEmpty, !reportRefreshing else { return }
        let id = memo.id
        reportRefreshing = true
        defer { reportRefreshing = false }
        do {
            try await open(id)
            guard let fresh = selected, fresh.id == id else { return }
            memos = memos.map { $0.id == id ? fresh : $0 }
        } catch {
            report(error)
        }
    }

    static func stations(_ memo: ReadSignMemo) -> [String] {
        var seen: [String] = []
        for scope in memo.list("completionScopes") {
            let station = ReadSignMemo.string(scope["station"])
            if !seen.contains(station) { seen.append(station) }
        }
        return seen.sorted { a, b in
            if (a == "LAX") != (b == "LAX") { return a == "LAX" }
            return a.localizedCompare(b) == .orderedAscending
        }
    }
}

// MARK: - New Read & Sign (read-sign.js publisher)

/// A recipient choice of the publisher.
private struct ReadSignPublishOption: Identifiable {
    let label: String
    let value: String
    var id: String { value }
}

/// One attachment picked for a new memo.
private struct ReadSignDraftFile: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let data: Data
}

/// The publisher: recipients, subject, memo #, deadline, message and up to five attachments
/// (10 MB), then a review step, then POST /read-sign-api (same body as the web page).
private struct ReadSignComposeSheet: View {
    @ObservedObject var model: ReadSignModel
    @Environment(\.dismiss) private var dismiss
    @State private var target = ""
    @State private var subject = ""
    @State private var memoNumber = ""
    @State private var message = ""
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State private var files: [ReadSignDraftFile] = []
    @State private var picking = false
    @State private var reviewing = false
    @State private var busy = false
    @State private var status = ""
    @State private var requestId = UUID().uuidString.lowercased()

    private static let allowedTypes: [UTType] = [.pdf, .png, .jpeg, .webP, .plainText,
        UTType(filenameExtension: "docx") ?? .data, UTType(filenameExtension: "xlsx") ?? .data]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("New Read & Sign").font(ReadSignStyle.font(20, bold: true)).foregroundColor(ReadSignStyle.heading)
                Spacer()
                Button { if !busy { dismiss() } } label: {
                    Text("×").font(.system(size: 24, weight: .semibold)).foregroundColor(ReadSignStyle.buttonText).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close publisher")
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if reviewing { review } else { fields }
                    if !status.isEmpty {
                        Text(status).font(ReadSignStyle.font(13)).foregroundColor(ReadSignStyle.status)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(ReadSignStyle.frame.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .interactiveDismissDisabled(busy)
        .onAppear { if target.isEmpty { target = model.defaultPublishTarget } }
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.allowedTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            add(urls)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(ReadSignStyle.font(13, bold: true)).foregroundColor(ReadSignStyle.text)
    }

    private func box<V: View>(_ content: V) -> some View {
        content
            .font(ReadSignStyle.font(16))
            .foregroundColor(ReadSignStyle.inputText)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ReadSignStyle.inputBorder))
    }

    private var targetLabel: String {
        model.publishOptions.first { $0.value == target }?.label ?? "Main Account"
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                label("Recipients")
                Menu {
                    ForEach(model.publishOptions) { option in
                        Button(option.label) { target = option.value }
                    }
                } label: {
                    box(HStack {
                        Text(targetLabel).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    })
                }
                Text("From: your employee account · To: the selected account scope")
                    .font(ReadSignStyle.font(12)).foregroundColor(ReadSignStyle.muted)
            }
            VStack(alignment: .leading, spacing: 6) {
                label("Subject")
                box(TextField("What should everyone read and acknowledge?", text: limited($subject, 180)))
            }
            VStack(alignment: .leading, spacing: 6) {
                label("Memo #")
                box(TextField("e.g. SOP-2026-018", text: limited($memoNumber, 100)))
            }
            VStack(alignment: .leading, spacing: 6) {
                label("Deadline · your local time")
                DatePicker("Deadline", selection: $deadline, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 6) {
                label("Message")
                TextEditor(text: limited($message, 20000))
                    .font(ReadSignStyle.font(16))
                    .foregroundColor(ReadSignStyle.inputText)
                    .frame(minHeight: 180)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ReadSignStyle.inputBorder))
            }
            VStack(alignment: .leading, spacing: 8) {
                label("Attachments")
                ForEach(files) { file in
                    HStack {
                        Text(file.name).font(ReadSignStyle.font(14)).foregroundColor(ReadSignStyle.text).lineLimit(1)
                        Spacer()
                        Button("Remove") { files.removeAll { $0.id == file.id }; status = "" }
                            .font(ReadSignStyle.font(13, bold: true))
                            .disabled(busy)
                    }
                }
                Button("Add files") { picking = true }
                    .buttonStyle(ReadSignButtonStyle(primary: false, padding: EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)))
                    .disabled(busy || files.count >= 5)
                Text("Up to 5 files · 10 MB total · PDF, images, TXT, Word or Excel")
                    .font(ReadSignStyle.font(12)).foregroundColor(ReadSignStyle.muted)
            }
            Button("Review before publishing →") { startReview() }
                .buttonStyle(ReadSignButtonStyle(primary: true, padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)))
                .disabled(busy)
        }
    }

    private var reviewText: String {
        "To: \(targetLabel)\nSubject: \(subject)\nMemo #: \(memoNumber.isEmpty ? "—" : memoNumber)\nDeadline: \(ReadSignDate.long(Self.iso.string(from: deadline)))\n\n\(message)\n\nAttachments: \(files.isEmpty ? "None" : files.map { $0.name }.joined(separator: ", "))"
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(reviewText)
                .font(ReadSignStyle.font(14))
                .foregroundColor(ReadSignStyle.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .rsGlass(radius: 14)
            Text("Publishing will notify employees in the selected account scope and require their handwritten signature.")
                .font(ReadSignStyle.font(12)).foregroundColor(ReadSignStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Back to edit") { reviewing = false; status = "" }
                    .buttonStyle(ReadSignButtonStyle(primary: false, padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)))
                    .disabled(busy)
                Button(busy ? "Publishing…" : "Publish & notify recipients") { publish() }
                    .buttonStyle(ReadSignButtonStyle(primary: true, padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)))
                    .disabled(busy)
            }
        }
    }

    private func limited(_ text: Binding<String>, _ max: Int) -> Binding<String> {
        Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.prefix(max)) })
    }

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func add(_ urls: [URL]) {
        var next = files
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { status = "Could not read attachment."; return }
            let name = url.lastPathComponent
            if next.contains(where: { $0.name == name && $0.data.count == data.count }) { continue }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? (url.pathExtension.lowercased() == "txt" ? "text/plain" : "")
            next.append(ReadSignDraftFile(name: name, type: type, data: data))
        }
        if next.count > 5 || next.reduce(0, { $0 + $1.data.count }) > 10 * 1024 * 1024 {
            status = "Attach up to 5 files, totaling at most 10 MB."
            return
        }
        files = next
        status = ""
    }

    private func startReview() {
        if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { status = "Enter a subject."; return }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { status = "Enter a message."; return }
        if deadline <= Date() { status = "Choose a future deadline."; return }
        if target.isEmpty { status = "Choose the recipients."; return }
        status = ""
        reviewing = true
    }

    private func publish() {
        guard !busy else { return }
        if deadline <= Date() { status = "Choose a future deadline."; reviewing = false; return }
        let cross = target == "LAX_MU_ALL"
        let body: [String: Any] = [
            "requestId": requestId,
            "targetAccount": cross ? ReadSignModel.accountJSON("LAX", "MU") : target,
            "recipientMode": cross ? "all-memberships" : "main",
            "subject": subject,
            "memoNumber": memoNumber,
            "body": message,
            "deadline": Self.iso.string(from: deadline),
            "attachments": files.map { ["name": $0.name, "type": $0.type, "data": $0.data.base64EncodedString()] }
        ]
        busy = true
        status = ""
        Task {
            do {
                try await model.publish(body)
                requestId = UUID().uuidString.lowercased()
                busy = false
                dismiss()
            } catch {
                status = error.localizedDescription
                busy = false
            }
        }
    }
}

// MARK: - Header (MUFC logo, bell, account)

private struct ReadSignHeader: View {
    @ObservedObject var model: ReadSignModel
    @ObservedObject var nav: WebNavigator

    var body: some View {
        HStack(spacing: 0) {
            AsyncImage(url: URL(string: AppScope.site + "/has/assets/mufc-logo-v1.png")) { phase in
                if let image = phase.image { image.resizable().scaledToFit() } else { Color.clear }
            }
            .frame(width: 100, height: 38, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                // The notification panel is the web page's; the account menu is native.
                Button { nav.showWebVersion() } label: {
                    AsyncImage(url: URL(string: AppScope.site + "/has/assets/notification-bell-blue-v1.webp")) { phase in
                        if let image = phase.image { image.resizable().scaledToFit() } else { Color.clear }
                    }
                    .frame(width: 26, height: 29)
                    .shadow(color: Color.css(0x334c7f, 0.14), radius: 1.5, x: 0, y: 2)
                    .frame(width: 30, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Notifications")
                AccountMenu(nav: nav) { avatarButton }
            }
        }
        .frame(height: 64)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(LinearGradient(colors: [Color.white.opacity(0.72), Color.css(0xecf0f9, 0.5)],
                                   startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .bottom) { Color.white.opacity(0.77).frame(height: 1) }
    }

    private var initials: String {
        model.accountName.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).prefix(2)
            .compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    @ViewBuilder private var avatarImage: some View {
        if let avatar = model.avatar, avatar.hasPrefix("data:"),
           let comma = avatar.firstIndex(of: ","),
           let data = Data(base64Encoded: String(avatar[avatar.index(after: comma)...])),
           let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let avatar = model.avatar,
                  let url = URL(string: avatar.hasPrefix("/") ? AppScope.site + avatar : avatar) {
            AsyncImage(url: url) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.clear }
            }
        } else {
            Text(initials)
                .font(ReadSignStyle.font(13, bold: true))
                .foregroundColor(Color.css(0x2c477d))
        }
    }

    private var avatarButton: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color.white.opacity(0.81), Color.css(0xdee6f5, 0.64)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Color.css(0x3a5488, 0.14), radius: 6, x: 0, y: 4)
            Circle().strokeBorder(Color.white.opacity(0.93))
            ZStack {
                Circle().fill(LinearGradient(colors: [Color.css(0xfafbfe), Color.css(0xcbd7f0)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                avatarImage
            }
            .frame(width: 34, height: 34)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
            .shadow(color: Color.css(0x3e598f, 0.14), radius: 2.5, x: 0, y: 2)
        }
        .frame(width: 44, height: 44)
    }
}

// MARK: - Page content

private struct ReadSignContent: View {
    @ObservedObject var model: ReadSignModel
    @ObservedObject var nav: WebNavigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PEOPLE & OPERATIONS")
                .font(ReadSignStyle.font(9, bold: true))
                .tracking(2)
                .foregroundColor(ReadSignStyle.eyebrow)
                .rsLine(9, 1.5)
            heading
                .padding(.top, 8)
            if !model.status.isEmpty {
                Text(model.status)
                    .font(ReadSignStyle.font(13))
                    .foregroundColor(ReadSignStyle.status)
                    .rsLine(13, 1.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 26)
            }
            if let error = model.loadError {
                NativeErrorCard(title: "Read & Sign unavailable", message: error, dark: false,
                                retry: { model.retry() })
                    .padding(.top, 26)
            } else if model.loaded {
                stats
                    .padding(.top, model.status.isEmpty ? 26 : 13)
                toolbar
                    .padding(.top, 25)
                list
                    .padding(.top, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 20) {
            NativeTitle(nav: nav) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Read & Sign")
                        .font(ReadSignStyle.font(25, bold: true))
                        .foregroundColor(ReadSignStyle.heading)
                        .rsLine(25, 1.5)
                        .padding(.top, 5)
                    Text(model.subtitle)
                        .font(ReadSignStyle.font(12))
                        .foregroundColor(ReadSignStyle.muted)
                        .rsLine(12, 1.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 12)
                }
            }
            Spacer(minLength: 0)
            if model.canPublish {
                Button("＋ New Read & Sign") { model.composing = true }
                    .buttonStyle(ReadSignButtonStyle(primary: true, padding: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)))
            }
        }
    }

    // MARK: Stat boxes (filter the list; the selected one is highlighted)

    private var stats: some View {
        HStack(alignment: .top, spacing: 8) {
            stat("pending", "AWAITING MY SIGNATURE")
            stat("signed", "SIGNED BY ME")
            stat("overdue", "MY OVERDUE ITEMS")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stat(_ key: String, _ label: String) -> some View {
        let pressed = model.filter == key
        return Button { model.filter = key } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(model.count(key))")
                    .font(ReadSignStyle.font(23, bold: true))
                    .foregroundColor(ReadSignStyle.text)
                    .rsLine(23, 1.5)
                    .padding(.bottom, 5)
                Text(label)
                    .font(ReadSignStyle.font(10))
                    .foregroundColor(ReadSignStyle.muted)
                    .rsLine(10, 1.5)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(15)
            .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(ReadSignStyle.buttonFill))
            .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                .strokeBorder(pressed ? Color.css(0x2f79e6) : ReadSignStyle.buttonBorder))
            .background(RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(Color.css(0x2f79e6, 0.25))
                .padding(-2)
                .opacity(pressed ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }

    // MARK: Toolbar (Refresh + search; "All memos" is not in the app)

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Refresh") { model.refresh() }
                .buttonStyle(ReadSignButtonStyle())
            TextField("", text: $model.search)
                .font(ReadSignStyle.font(14))
                .foregroundColor(ReadSignStyle.inputText)
                .placeholder(when: model.search.isEmpty) {
                    Text("Search subject or memo #").font(ReadSignStyle.font(14)).foregroundColor(Color.css(0x8e8e93))
                }
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.search)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ReadSignStyle.inputBorder))
                .accessibilityLabel("Search memos")
        }
    }

    // MARK: Memo list, with the open memo under its card

    @ViewBuilder private var list: some View {
        let memos = model.visible
        VStack(alignment: .leading, spacing: 12) {
            ForEach(memos) { memo in
                card(memo)
                    .id("rs-card-" + memo.id)
                if model.expanded, let detail = model.selected, detail.id == memo.id {
                    ReadSignDetail(model: model, pad: model.pad, nav: nav, memo: detail)
                }
            }
            if memos.isEmpty {
                Text("No Read & Sign records in this view.")
                    .font(ReadSignStyle.font(13))
                    .foregroundColor(ReadSignStyle.muted)
                    .rsLine(13, 1.7)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 30 + 13)
            }
        }
    }

    private func card(_ memo: ReadSignMemo) -> some View {
        Button { model.tap(memo) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ReadSignBadge(status: memo.myStatus)
                Text(memo.subject)
                    .font(ReadSignStyle.font(14, bold: true))
                    .foregroundColor(ReadSignStyle.heading)
                    .rsLine(14, 1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                listLine("Deadline · " + ReadSignDate.short(memo.str("deadline")))
                    .padding(.top, 10)
                if model.canPublish {
                    let total = memo.int("total") ?? 0, signed = memo.int("signed") ?? 0
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.css(0x1f2c45))
                            Capsule()
                                .fill(LinearGradient(colors: [Color.css(0x385a9e), Color.css(0x799de5)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: total > 0 ? proxy.size.width * CGFloat(signed) / CGFloat(total) : 0)
                        }
                    }
                    .frame(height: 4)
                    .clipShape(Capsule())
                    .padding(.top, 13)
                    listLine("\(signed) / \(total) signed · \(total - signed) pending")
                        .padding(.top, 7)
                }
                if let reported = memo.int("reportedAccounts") {
                    listLine("\(reported) / \(memo.int("totalAccounts") ?? 0) accounts reported complete")
                        .padding(.top, 6)
                }
            }
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(ReadSignStyle.buttonFill))
            .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(ReadSignStyle.buttonBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func listLine(_ text: String) -> some View {
        Text(text)
            .font(ReadSignStyle.font(11))
            .foregroundColor(ReadSignStyle.muted)
            .rsLine(11, 1.7)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    func placeholder<Content: View>(when shown: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .leading) {
            content().opacity(shown ? 1 : 0).allowsHitTesting(false)
            self
        }
    }
}

private struct ReadSignBadge: View {
    let status: String
    var text: String? = nil

    var body: some View {
        let (fill, ink): (UInt32, UInt32) = {
            switch status {
            case "signed": return (0xe5f6ed, 0x23734c)
            case "overdue": return (0xfff0f1, 0xab3547)
            default: return (0xfff5d6, 0x8a6006)
            }
        }()
        let label = text ?? ["signed": "Signed", "pending": "Awaiting your signature", "overdue": "Overdue",
                             "not-required": "Not assigned"][status] ?? ""
        return Text(label)
            .font(ReadSignStyle.font(10))
            .foregroundColor(Color.css(ink))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.css(fill)))
    }
}

// MARK: - Memo detail (opened under its card)

private struct ReadSignDetail: View {
    @ObservedObject var model: ReadSignModel
    @ObservedObject var pad: ReadSignPad
    @ObservedObject var nav: WebNavigator
    let memo: ReadSignMemo
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReadSignBadge(status: memo.myStatus)
            Text(memo.subject)
                .font(ReadSignStyle.font(20, bold: true))
                .foregroundColor(ReadSignStyle.heading)
                .rsLine(20, 1.4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
            meta
            Text(memo.body)
                .font(ReadSignStyle.font(13))
                .foregroundColor(ReadSignStyle.text)
                .rsLine(13, 1.9)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.vertical, 18)
            files
            if memo.dict("completion") != nil {
                completion.padding(.top, 22)
            }
            if memo.raw["completionReports"] is [Any] {
                reports.padding(.top, 22)
            }
            if memo.bool("canManage"), !memo.list("availableRecipients").isEmpty {
                recipients.padding(.top, 24)
            }
            if memo.bool("required"), memo.myStatus != "signed" {
                signBox.padding(.vertical, 22)
            }
            if memo.myStatus == "signed" {
                receipt.padding(.top, 22).padding(.bottom, 10)
            }
            if memo.bool("canManage") {
                register.padding(.top, 30)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .rsGlass()
    }

    private var meta: some View {
        VStack(alignment: .leading, spacing: 0) {
            let number = memo.memoNumber.isEmpty ? "—" : memo.memoNumber
            let publisher = ReadSignMemo.string(memo.dict("publisher")?["name"])
            ForEach([
                "Memo # " + number,
                "Published " + ReadSignDate.short(memo.str("publishedAt")) + " · " + publisher,
                "Deadline " + ReadSignDate.long(memo.str("deadline"))
            ], id: \.self) { line in
                Text(line)
                    .font(ReadSignStyle.font(11))
                    .foregroundColor(ReadSignStyle.muted)
                    .rsLine(11, 1.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 22)
        .overlay(alignment: .bottom) { Color.css(0xe5e9f0).frame(height: 1) }
    }

    @ViewBuilder private var files: some View {
        let attachments = memo.list("attachments")
        if !attachments.isEmpty {
            ReadSignFlow(spacing: 8) {
                ForEach(Array(attachments.enumerated()), id: \.offset) { _, file in
                    let name = ReadSignMemo.string(file["name"])
                    if memo.bool("canDownload") {
                        let size = (file["size"] as? NSNumber)?.doubleValue ?? 0
                        Button { model.openAttachment(file) } label: {
                            Text("↓ \(name) · \(String(format: "%.0f", size / 1024)) KB")
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(ReadSignButtonStyle(size: 11))
                        .disabled(model.downloading.contains(ReadSignMemo.string(file["id"])))
                    } else {
                        Text(name)
                            .font(ReadSignStyle.font(11))
                            .foregroundColor(Color.css(0x8298c3))
                            .padding(.vertical, 8)
                    }
                }
            }
        }
    }

    // MARK: Account completion (Business Manager)

    @ViewBuilder private var completion: some View {
        if let report = memo.dict("completion") {
            let state = ReadSignMemo.string(report["status"])
            let queued = state == "queued", sent = state == "sent", supplement = state == "awaiting-signatures"
            let eligible = (report["eligible"] as? NSNumber)?.boolValue ?? false
            let seconds = model.completionSeconds
            let message = supplement
                ? "Additional signatures are pending. The existing report is kept and will update automatically as they sign."
                : sent ? "Completion sent to Safety."
                : queued ? "Sending to Safety in \(seconds / 60):\(String(format: "%02d", seconds % 60)). You can cancel during the countdown."
                : eligible ? "Everyone assigned in this account has signed. Send the completed register to Safety."
                : "All assigned employees in this account must sign before you can send completion."
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle("Account completion", size: 16.4)
                    .padding(.bottom, 10)
                Text(message)
                    .font(ReadSignStyle.font(12))
                    .foregroundColor(ReadSignStyle.text)
                    .rsLine(12, 1.6)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    if !(queued || sent || supplement) {
                        Button("Send completion to Safety") { model.sendCompletion("send") }
                            .buttonStyle(ReadSignButtonStyle(primary: true))
                            .disabled(model.busy || !eligible)
                    }
                    if queued {
                        Button("Cancel sending") { model.sendCompletion("cancel") }
                            .buttonStyle(ReadSignButtonStyle())
                            .disabled(model.busy || seconds == 0)
                    }
                }
                .padding(.top, 15)
            }
            .completionBox()
        }
    }

    // MARK: Account completion reports (Safety)

    private var reports: some View {
        let scopes = memo.list("completionScopes")
        let received = memo.list("completionReports")
        let station = model.reportStation
        let accounts = scopes.filter { ReadSignMemo.string($0["station"]) == station }
            .sorted { ReadSignMemo.string($0["account"]).localizedCompare(ReadSignMemo.string($1["account"])) == .orderedAscending }
        let names = accounts.map { ReadSignMemo.string($0["account"]) }
        let account: String? = {
            if let chosen = model.reportAccount, names.contains(chosen) { return chosen }
            if let targeted = accounts.first(where: { ($0["targeted"] as? NSNumber)?.boolValue ?? false }) {
                return ReadSignMemo.string(targeted["account"])
            }
            return names.first
        }()
        func reportFor(_ name: String?) -> [String: Any]? {
            received.first { ReadSignMemo.string($0["station"]) == station && ReadSignMemo.string($0["account"]) == name }
        }
        let current = reportFor(account)
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Account completion reports", size: 16.4)
                .padding(.bottom, 10)
            Text("\(memo.int("reportedAccounts") ?? 0) / \(memo.int("totalAccounts") ?? 0) accounts complete · \(memo.int("receivedAccounts") ?? 0) reports received")
                .font(ReadSignStyle.font(12))
                .foregroundColor(ReadSignStyle.text)
                .rsLine(12, 1.6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
            HStack(spacing: 10) {
                Text("Station")
                    .font(ReadSignStyle.font(12))
                    .foregroundColor(Color.css(0x374c78))
                Menu {
                    ForEach(ReadSignModel.stations(memo), id: \.self) { item in
                        Button(item) { model.reportStation = item; model.reportAccount = nil }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(station).font(ReadSignStyle.font(14)).foregroundColor(ReadSignStyle.inputText)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundColor(ReadSignStyle.muted)
                    }
                    .padding(12)
                    .frame(minWidth: 100)
                    .fixedSize()
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ReadSignStyle.inputBorder))
                }
                .accessibilityLabel("Completion report station")
            }
            .padding(.bottom, 12)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 6)], spacing: 6) {
                ForEach(names, id: \.self) { name in
                    let scope = accounts.first { ReadSignMemo.string($0["account"]) == name } ?? [:]
                    let report = reportFor(name)
                    let total = (report?["total"] as? NSNumber)?.intValue ?? 0
                    let signed = (report?["signed"] as? NSNumber)?.intValue ?? 0
                    let targeted = (scope["targeted"] as? NSNumber)?.boolValue ?? false
                    let rate: Int? = total > 0 ? Int((100 * Double(signed) / Double(total)).rounded()) : (targeted ? 0 : nil)
                    Button { model.reportAccount = name } label: {
                        VStack(spacing: 3) {
                            Text(name)
                                .font(ReadSignStyle.font(13, bold: true))
                                .foregroundColor(ReadSignStyle.buttonText)
                                .multilineTextAlignment(.center)
                            ReadSignRing(rate: rate)
                                .frame(width: 57, height: 57)
                        }
                        .frame(maxWidth: .infinity, minHeight: 86)
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ReadSignStyle.buttonFill))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ReadSignStyle.buttonBorder))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(station + " / " + name + " · " + (rate.map { "\($0)% completed" } ?? "No assigned memo"))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(station + " / " + (account ?? ""))
                    .font(ReadSignStyle.font(14, bold: true))
                    .foregroundColor(Color.css(0x2a3d63))
                    .padding(.bottom, 8)
                if let report = current {
                    let submitter = ReadSignMemo.string((report["submittedBy"] as? [String: Any])?["name"])
                    muted("\(ReadSignMemo.string(report["signed"])) / \(ReadSignMemo.string(report["total"])) completed · Sent by \(submitter) · \(ReadSignDate.long(ReadSignMemo.string(report["deliverAt"])))")
                    ReadSignTable(headers: ["Employee", "Signature", "Acknowledged"],
                                  rows: (report["roster"] as? [[String: Any]] ?? []).map { person in
                                      let signedAt = ReadSignMemo.string(person["signedAt"])
                                      return ReadSignRow(name: ReadSignMemo.string(person["name"]), note: nil,
                                                         signature: person["signature"] as? String,
                                                         unsigned: nil,
                                                         date: signedAt.isEmpty ? "Awaiting signature" : ReadSignDate.long(signedAt),
                                                         dateNote: nil)
                                  })
                        .padding(.top, 10)
                } else {
                    let targeted = accounts.first { ReadSignMemo.string($0["account"]) == account }
                        .flatMap { ($0["targeted"] as? NSNumber)?.boolValue } ?? false
                    muted(targeted ? "Awaiting the Business Manager’s completion report." : "No employees assigned to this memo in this account.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.52)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.css(0xd8deeb)))
            .padding(.top, 16)
        }
        .completionBox()
    }

    // MARK: Add employees (managers)

    private var recipients: some View {
        let candidates = memo.list("availableRecipients")
        let chosen = candidates.filter { model.recipientSelection.contains(ReadSignMemo.string($0["id"])) }
        let summary = chosen.count == 1 ? optionLabel(chosen[0]) : "\(chosen.count) Items"
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Add employees to this memo", size: 15)
                .padding(.bottom, 10)
            Text("Existing signatures are kept. Added employees must sign their own acknowledgement.")
                .font(ReadSignStyle.font(12))
                .foregroundColor(ReadSignStyle.text)
                .rsLine(12, 1.7)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
            Text("Employees")
                .font(ReadSignStyle.font(12))
                .foregroundColor(ReadSignStyle.text)
            Button { picking = true } label: {
                HStack {
                    Text(summary).font(ReadSignStyle.font(14)).foregroundColor(ReadSignStyle.inputText).lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundColor(ReadSignStyle.muted)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ReadSignStyle.inputBorder))
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .sheet(isPresented: $picking) {
                ReadSignRecipientPicker(model: model, candidates: candidates, label: optionLabel)
            }
            Button("Add selected employees") { model.addRecipients() }
                .buttonStyle(ReadSignButtonStyle(primary: true))
                .disabled(model.busy)
            if !model.recipientStatus.isEmpty {
                Text(model.recipientStatus)
                    .font(ReadSignStyle.font(12))
                    .foregroundColor(ReadSignStyle.text)
                    .rsLine(12, 1.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.css(0xe0e6f2)))
    }

    private func optionLabel(_ person: [String: Any]) -> String {
        let eid = ReadSignMemo.string(person["eid"])
        return ReadSignMemo.string(person["name"]) + (eid.isEmpty ? "" : " · " + eid)
    }

    // MARK: Your acknowledgement

    private var signBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your acknowledgement")
                .font(ReadSignStyle.font(14, bold: true))
                .foregroundColor(ReadSignStyle.heading)
                .rsLine(14, 1.5)
                .padding(.bottom, 14)
            Button { model.acknowledged.toggle() } label: {
                HStack(alignment: .top, spacing: 10) {
                    ReadSignCheckbox(checked: model.acknowledged)
                        .padding(.top, 3)
                    Text("I have read and understood this memo and its attachments, and agree to comply with these instructions.")
                        .font(ReadSignStyle.font(12))
                        .foregroundColor(Color.css(0x475879))
                        .rsLine(12, 1.6)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.acknowledged ? .isSelected : [])
            ReadSignPadView(pad: pad, disabled: model.busy)
                .padding(.vertical, 14)
            Text("Draw your signature above using your mouse, pen or finger. Late signatures remain accepted and are marked in the register.")
                .font(ReadSignStyle.font(12))
                .foregroundColor(ReadSignStyle.muted)
                .rsLine(12, 1.7)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Clear signature") { pad.clear() }
                    .buttonStyle(ReadSignButtonStyle())
                Button("Sign & acknowledge") { model.sign() }
                    .buttonStyle(ReadSignButtonStyle(primary: true))
                    .disabled(model.busy)
            }
            .padding(.top, 15)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .rsGlass()
    }

    @ViewBuilder private var receipt: some View {
        let at = memo.str("mySignedAt")
        if !at.isEmpty {
            Text("Your signed acknowledgement is saved · " + ReadSignDate.long(at))
                .font(ReadSignStyle.font(10))
                .foregroundColor(Color.css(0x23734c))
                .rsLine(10, 1.7)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.css(0xe5f6ed)))
        }
    }

    // MARK: Read and Sign Register (managers)

    private var register: some View {
        let total = memo.int("total") ?? 0, signed = memo.int("signed") ?? 0
        let deadlinePassed = (ReadSignDate.parse(memo.str("deadline")) ?? .distantFuture) < Date()
        let rows: [ReadSignRow] = memo.list("roster").map { person in
            let signature = person["signature"] as? String
            let emailStatus = ReadSignMemo.string(person["emailStatus"])
            let email = ["sent": "Sent", "pending": "Queued", "failed": "Retry pending", "missing-email": "Missing email address"][emailStatus] ?? "undefined"
            let late = (person["late"] as? NSNumber)?.boolValue ?? false
            return ReadSignRow(name: ReadSignMemo.string(person["name"]),
                               note: memo.bool("canPublish") ? "Email: " + email : nil,
                               signature: signature,
                               unsigned: signature == nil ? (deadlinePassed ? "overdue" : "") : nil,
                               date: signature == nil ? "—" : ReadSignDate.long(ReadSignMemo.string(person["signedAt"])),
                               dateNote: signature == nil ? nil : (late ? "Signed after deadline" : "Acknowledged"))
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    sectionTitle("Read and Sign Register", size: 15)
                        .padding(.vertical, 15)
                    Text("\(signed) signed · \(total - signed) pending")
                        .font(ReadSignStyle.font(12))
                        .foregroundColor(ReadSignStyle.muted)
                        .rsLine(12, 1.7)
                        .padding(.bottom, 12)
                }
                Spacer(minLength: 0)
                // Printing the register is the web page's (window.print with the print layout).
                Button("Print / Save PDF") { nav.showWebVersion() }
                    .buttonStyle(ReadSignButtonStyle())
            }
            ReadSignTable(headers: ["Employee name", "Signature / Initials", "Date of Ack"], rows: rows)
        }
    }

    // MARK: Pieces

    private func sectionTitle(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(ReadSignStyle.font(size, bold: true))
            .foregroundColor(ReadSignStyle.heading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func muted(_ text: String) -> some View {
        Text(text)
            .font(ReadSignStyle.font(12))
            .foregroundColor(ReadSignStyle.muted)
            .rsLine(12, 1.7)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    /// .rs-completion
    func completionBox() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.css(0xeff3fa, 0.7)))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.css(0xd3dbea)))
    }
}

private struct ReadSignCheckbox: View {
    let checked: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(checked ? Color.css(0x007aff) : Color.white)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(checked ? Color.css(0x007aff) : Color.css(0x8e8e93), lineWidth: 1)
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
            }
        }
        .frame(width: 16, height: 16)
    }
}

/// The completion ring of an account card (SVG in read-sign.js, 160 × 160 box).
private struct ReadSignRing: View {
    let rate: Int?

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / 160
            ZStack {
                Circle()
                    .stroke(Color.css(0xdbe8f5), lineWidth: 13 * scale)
                    .frame(width: 116 * scale, height: 116 * scale)
                if let rate = rate, rate > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(min(rate, 100)) / 100)
                        .stroke(Color.css(0x258be8), style: StrokeStyle(lineWidth: 13 * scale, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 116 * scale, height: 116 * scale)
                }
                Text(rate.map { "\($0)%" } ?? "—")
                    .font(ReadSignStyle.font(30 * scale, bold: true))
                    .foregroundColor(Color.css(0x205f9e))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

// MARK: - Register / report tables

private struct ReadSignRow {
    let name: String
    let note: String?
    let signature: String?
    /// Not signed: "overdue" or "" (badge class), nil when signed or not shown.
    let unsigned: String?
    let date: String
    let dateNote: String?
}

private struct ReadSignTable: View {
    let headers: [String]
    let rows: [ReadSignRow]

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                head(headers[0]).frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                head(headers[1]).frame(width: 100, alignment: .leading)
                head(headers[2]).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(ReadSignStyle.tableHeadFill)
            .overlay(alignment: .bottom) { ReadSignStyle.tableLine.frame(height: 1) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        cell(row.name)
                        if let note = row.note { small(note) }
                    }
                    .padding(.vertical, 10).padding(.horizontal, 5)
                    .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                    Group {
                        if let svg = row.signature {
                            ReadSignSignature(dataURL: svg)
                                .frame(width: 90, height: 38)
                                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.css(0xf7f9fd)))
                        } else if let unsigned = row.unsigned {
                            ReadSignBadge(status: unsigned, text: "Not signed")
                        }
                    }
                    .padding(.vertical, 10).padding(.horizontal, 5)
                    .frame(width: 100, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        cell(row.date)
                        if let note = row.dateNote { small(note) }
                    }
                    .padding(.vertical, 10).padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .overlay(alignment: .bottom) { ReadSignStyle.tableLine.frame(height: 1) }
            }
        }
    }

    private func head(_ text: String) -> some View {
        Text(text.uppercased())
            .font(ReadSignStyle.font(10))
            .tracking(0.7)
            .foregroundColor(ReadSignStyle.tableHead)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12).padding(.horizontal, 8)
    }

    private func cell(_ text: String) -> some View {
        Text(text)
            .font(ReadSignStyle.font(11))
            .foregroundColor(ReadSignStyle.tableText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .font(ReadSignStyle.font(9))
            .foregroundColor(ReadSignStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 5)
    }
}

/// A saved signature: the server's SVG (600 × 200, "M x,y L x,y …" paths) drawn natively.
private struct ReadSignSignature: View {
    let dataURL: String
    private static var cache: [String: [[CGPoint]]] = [:]

    var body: some View {
        let strokes = Self.strokes(dataURL)
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 600, proxy.size.height / 200)
            let ox = (proxy.size.width - 600 * scale) / 2, oy = (proxy.size.height - 200 * scale) / 2
            Path { path in
                for stroke in strokes {
                    guard let first = stroke.first else { continue }
                    path.move(to: CGPoint(x: ox + first.x * scale, y: oy + first.y * scale))
                    for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: ox + point.x * scale, y: oy + point.y * scale)) }
                }
            }
            .stroke(ReadSignStyle.ink, style: StrokeStyle(lineWidth: max(2.4 * scale, 0.5), lineCap: .round, lineJoin: .round))
        }
        .accessibilityLabel("Signature")
    }

    private static func strokes(_ dataURL: String) -> [[CGPoint]] {
        if let cached = cache[dataURL] { return cached }
        var result: [[CGPoint]] = []
        if let comma = dataURL.firstIndex(of: ","),
           let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
           let svg = String(data: data, encoding: .utf8),
           let regex = try? NSRegularExpression(pattern: "d=\"([^\"]*)\"") {
            let text = svg as NSString
            for match in regex.matches(in: svg, range: NSRange(location: 0, length: text.length)) {
                let d = text.substring(with: match.range(at: 1))
                var stroke: [CGPoint] = []
                for token in d.split(separator: " ") {
                    let body = token.drop(while: { $0 == "M" || $0 == "L" })
                    let parts = body.split(separator: ",")
                    guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { continue }
                    stroke.append(CGPoint(x: x, y: y))
                }
                if !stroke.isEmpty { result.append(stroke) }
            }
        }
        cache[dataURL] = result
        return result
    }
}

// MARK: - Signature pad (the web canvas: 600 × 200, 3:1, ink #102c48, 2.4 px)

private struct ReadSignPadView: View {
    @ObservedObject var pad: ReadSignPad
    let disabled: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, height = proxy.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.css(0xf6f8fb))
                Path { path in
                    for stroke in pad.strokes where stroke.count > 1 {
                        path.move(to: CGPoint(x: stroke[0].x * width, y: stroke[0].y * height))
                        for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x * width, y: point.y * height)) }
                    }
                }
                .stroke(ReadSignStyle.ink, style: StrokeStyle(lineWidth: 2.4 * width / 600, lineCap: .round, lineJoin: .round))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard !disabled, width > 0, height > 0 else { return }
                        pad.add(CGPoint(x: min(1, max(0, value.location.x / width)),
                                        y: min(1, max(0, value.location.y / height))))
                    }
                    .onEnded { _ in pad.end() }
            )
        }
        .aspectRatio(3, contentMode: .fit)
        .frame(maxWidth: 600)
        .accessibilityLabel("Draw your handwritten signature using a mouse, pen or finger")
    }
}

// MARK: - Employee picker (the multiple <select>, as iPhone Safari shows it)

private struct ReadSignRecipientPicker: View {
    @ObservedObject var model: ReadSignModel
    let candidates: [[String: Any]]
    let label: ([String: Any]) -> String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                ForEach(Array(candidates.enumerated()), id: \.offset) { _, person in
                    let id = ReadSignMemo.string(person["id"])
                    Button {
                        if model.recipientSelection.contains(id) { model.recipientSelection.remove(id) }
                        else { model.recipientSelection.insert(id) }
                    } label: {
                        HStack {
                            Text(label(person)).foregroundColor(.primary)
                            Spacer()
                            if model.recipientSelection.contains(id) {
                                Image(systemName: "checkmark").foregroundColor(.accentColor)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Employees")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Attachment viewer

/// Shows a downloaded attachment with Quick Look (PDF, images, Word, Excel, text), with its
/// own share button to save or send it.
private final class ReadSignPreview: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    private static var current: ReadSignPreview?
    private let url: URL

    private init(url: URL) {
        self.url = url
    }

    @MainActor
    static func present(_ url: URL) {
        let preview = ReadSignPreview(url: url)
        current = preview
        let controller = QLPreviewController()
        controller.dataSource = preview
        controller.delegate = preview
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(controller, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        url as NSURL
    }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        ReadSignPreview.current = nil
    }
}
