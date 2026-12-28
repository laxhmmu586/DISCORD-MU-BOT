import SwiftUI
import JavaScriptCore

// The Flight Control page: the website's index.html (Operations Overview) as a native page, opened
// by "Flight Control Dashboard" on a flight card. The look is the owner's "4×4 Glass Matrix"
// design (2026-12-21), without its bottom bar and its Telex Checklist.
//
// Data: the same calls as index.html, sent by NativeAPI. The rules that turn the flight data into
// tiles, warnings and panels are index.html's own functions in dashboard-core.js (DashCore).

// MARK: - Rules

/// Runs dashboard-core.js off the main thread.
private actor DashCore {
    private let context = JSContext()
    private let dash: JSValue?

    init() {
        if let url = Bundle.main.url(forResource: "dashboard-core", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            context?.evaluateScript(source)
        }
        dash = context?.objectForKeyedSubscript("dash")
    }

    /// Calls one function of `dash`; its answer as text ("" when it returns nothing).
    @discardableResult
    func call(_ name: String, _ arguments: [String] = []) throws -> String {
        guard let context = context, let dash = dash, dash.isObject else {
            throw NativeAPI.Failure.message("Flight Control could not start.")
        }
        context.exception = nil
        let value = dash.invokeMethod(name, withArguments: arguments)
        if let problem = context.exception {
            context.exception = nil
            throw NativeAPI.Failure.message("Unable to read the flight data. (\(problem.toString() ?? "unknown"))")
        }
        guard let value = value, value.isString else { return "" }
        return value.toString() ?? ""
    }
}

private struct DashTile: Decodable, Identifiable {
    let key: String
    let label: String
    /// done, issue, pending
    let status: String
    let value: String
    let count: String
    var id: String { key }
}

private struct DashView: Decodable {
    let ready: Bool
    var kicker: String?
    var flight: String?
    var gate: String?
    var bdt: String?
    var etd: String?
    var warnings: Int?
    var openWarnings: Int?
    var tiles: [DashTile]?
    let saved: String
}

private struct DashItem: Decodable {
    var text: String?
    var tone: String?
    var label: String?
    var value: String?
    var bn: String?
    var name: String?
    var seat: String?
    var lines: [String]?
    var badge: String?
    var key: String?
    var own: Bool?
    var button: String?
    var note: String?
}

private struct DashMeal: Decodable {
    let cabin: String
    let tone: String
    let mismatch: Bool
    let reservation: String
    let ordered: String
    let spml: String
    let pd: String
}

private struct DashBlock: Decodable {
    let type: String
    var text: String?
    var title: String?
    var items: [DashItem]?
    var columns: [String]?
    var rows: [[String]]?
    var date: String?
    var meals: [DashMeal]?
    var key: String?
    var label: String?
    var note: String?
    var own: Bool?
}

private struct DashPanel: Decodable {
    let title: String
    let blocks: [DashBlock]
}

private struct DashOpen: Identifiable {
    let key: String
    var id: String { key }
}

// MARK: - Model

@MainActor
private final class DashboardModel: ObservableObject {
    @Published var view: DashView?
    @Published var panel: DashPanel?
    @Published var open: DashOpen?
    @Published var message: String?
    @Published var refreshing = false
    @Published var sending = false
    @Published var saving = Set<String>()
    @Published var panelError: String?

    private let core = DashCore()
    private var flightNo = ""
    private var flightDate = ""
    private var prepared = false
    private var reading = false
    private var again = false
    private var syncKey = ""
    private var tasks: [Task<Void, Never>] = []

    private static let savedKey = "mufc.dashboard.completed"

    func start(_ nav: WebNavigator) {
        if let shot = ProcessInfo.processInfo.environment["MUFC_SHOT"] {
            let names = [("CREW_APIS", "CREW APIS"), ("GD_CHECK", "GD CHECK"), ("MEAL_ORDER", "MEAL ORDER"), ("FSC", "FSC"), ("NEXTDAY_INFO", "NEXTDAY INFO"), ("NET", "NET"), ("TKT", "TKT"), ("INF_TKT", "INF TKT"), ("MISSING_BAG", "MISSING BAG"), ("CHD", "CHD LIST"), ("GOV", "GOV/AQQ"), ("WEBEDI", "WEB/EDI/RS"), ("DUP_NAME", "DUP NAME"), ("DUP_BAG", "DUP BAG"), ("NBRD", "CKIN/NBRD"), ("WCH", "WCH"), ("CCL", "CCL"), ("CC", "CC"), ("INITIAL_FLIGHT", "INITIAL FLIGHT"), ("BDT_CHG", "BDT CHG")]
            let red = shot == "fc-red"
            view = DashView(ready: true, kicker: "777-773L | B2020", flight: "MU586 / 27DEC26", gate: "154", bdt: "1045", etd: "1130", warnings: 1, openWarnings: 1, tiles: names.enumerated().map { i, n in
                let issue = n.0 == "MEAL_ORDER" || n.0 == "INF_TKT", open = red && i > 7 && i % 2 == 0
                return DashTile(key: n.0, label: n.1, status: issue ? "issue" : open ? "pending" : "done", value: red && n.0 == "NEXTDAY_INFO" ? "SENDING" : "1", count: n.0 == "INF_TKT" ? "1" : n.0 == "WCH" && !open ? "4" : "")
            }, saved: "")
            return
        }
        guard let number = NativeSession.flightNo, let date = NativeSession.flightDate else {
            Task { @MainActor in nav.load(path: "/flights.html") }
            return
        }
        stop()
        if number != flightNo || date != flightDate { prepared = false }
        flightNo = number
        flightDate = date
        tasks = [
            Task { [weak self] in
                await self?.prepare()
                Task { await self?.readMissingBags() }
                while !Task.isCancelled {
                    await self?.refresh()
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                }
            },
            Task { [weak self] in await self?.listen() }
        ]
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
    }

    /// The saved picture of today's flight first, so the page is not empty while the logs are read.
    private func prepare() async {
        guard !prepared else { return }
        prepared = true
        _ = try? await core.call("reset", ["SY " + flightNo, UserDefaults.standard.string(forKey: Self.savedKey) ?? "{}"])
        view = nil
        message = nil
        Task { await self.setUser() }
        if let response = try? await NativeAPI.request("/dashboard-snapshot?flightNo=\(flightNo)&flightDate=\(flightDate)"),
           response.ok, response.object["sy"] is [String: Any] {
            await take(response.text)
        }
    }

    @discardableResult
    private func setUser() async -> Bool {
        await AccountAvatarStore.shared.load()
        let name = AccountAvatarStore.shared.name
        guard !name.isEmpty else { return false }
        _ = try? await core.call("setUser", [name])
        await publish()
        return true
    }

    func pull() async {
        refreshing = true
        await readMissingBags()
        await refresh()
        refreshing = false
    }

    /// GET /search?q=SY <flight>, as the dashboard page does every 30 s and after a live update.
    func refresh() async {
        guard !flightNo.isEmpty else { return }
        if reading { again = true; return }
        reading = true
        defer { reading = false }
        repeat {
            again = false
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            do {
                // The first answer may be the server's saved copy (core=1); the full one follows.
                if view == nil {
                    let first = try await NativeAPI.request("/search?q=SY%20\(flightNo)&core=1&_=\(stamp)").check("Unable to load the flight.")
                    await take(first.text)
                }
                let full = try await NativeAPI.request("/search?q=SY%20\(flightNo)&_=\(stamp + 1)").check("Unable to load the flight.")
                await take(full.text)
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
                return
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        } while again && !Task.isCancelled
    }

    private func take(_ text: String) async {
        do {
            let result = try await core.call("load", [text])
            if result.hasPrefix("error:") {
                message = String(result.dropFirst(6))
                return
            }
            message = nil
            if result == "changed" || view == nil {
                await publish()
                await readAcknowledgements()
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Draws the page (and the open panel) from the rules' current state.
    private func publish() async {
        guard let text = try? await core.call("view"), !text.isEmpty else { return }
        let data = Data(text.utf8)
        guard let next = try? JSONDecoder().decode(DashView.self, from: data) else { return }
        UserDefaults.standard.set(next.saved, forKey: Self.savedKey)
        guard next.ready else { return }
        view = next
        if let key = open?.key { await loadPanel(key) }
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let sync = object["nbrdSync"] as? [String: Any] {
            sendNBRD(sync)
        }
    }

    /// The CKIN/NBRD list goes to the boarding database, as from the dashboard page.
    private func sendNBRD(_ sync: [String: Any]) {
        guard let key = sync["key"] as? String, key != syncKey, let body = sync["body"] as? [String: Any] else { return }
        syncKey = key
        Task {
            let response = try? await NativeAPI.request(NativeSession.withFlight("/cbs-scan/nbrd-bns"), method: "POST", json: body)
            if response?.ok != true, syncKey == key { syncKey = "" }
        }
    }

    private func readMissingBags() async {
        guard let response = try? await NativeAPI.request("/cbs-missing-bags"), response.ok else { return }
        _ = try? await core.call("setMissingBags", [response.text])
        await publish()
    }

    private func readAcknowledgements() async {
        guard let response = try? await NativeAPI.request("/warning-acknowledgements?flightNo=\(flightNo)&flightDate=\(flightDate)"), response.ok else { return }
        _ = try? await core.call("setAcknowledgements", [response.text])
        await publish()
    }

    // MARK: Live updates

    /// /sy-live-stream says when the server has read a newer log.
    private func listen() async {
        while !Task.isCancelled {
            do {
                guard let url = URL(string: NativeAPI.host + "/sy-live-stream") else { return }
                var headers = ["Accept": "text/event-stream", "Cache-Control": "no-cache",
                               "Authorization": "Bearer " + (try await NativeAuth.shared.token())]
                if let scope = NativeAuth.shared.scope { headers["X-Workspace-Account"] = scope }
                let (lines, response) = try await MUFCDevice.shared.stream(url: url, headers: headers)
                // Not allowed on this iPhone: the 30 s reading goes on without it.
                guard response.statusCode == 200 else { return }
                var event = ""
                for try await line in lines.lines {
                    if Task.isCancelled { return }
                    if line.hasPrefix("event:") {
                        event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    } else if line.hasPrefix("data:"), event == "refresh" {
                        event = ""
                        let object = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any]
                        let query = object?["query"] as? String ?? ""
                        if query == "SY \(flightNo)" || query == "SY" || query == "SY+" { Task { await self.refresh() } }
                    }
                }
            } catch {
                if Task.isCancelled { return }
            }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    // MARK: Panels

    func show(_ key: String) {
        panelError = nil
        panel = nil
        Task {
            await loadPanel(key)
            if panel != nil { open = DashOpen(key: key) }
        }
    }

    private func loadPanel(_ key: String) async {
        do {
            let text = try await core.call("panel", [key])
            guard !text.isEmpty else { return }
            panel = try JSONDecoder().decode(DashPanel.self, from: Data(text.utf8))
        } catch {
            message = error.localizedDescription
        }
    }

    /// POST /warning-acknowledgements, for warnings, CKIN/NBRD and verified exceptions.
    func acknowledge(_ key: String) {
        guard !key.isEmpty, !saving.contains(key) else { return }
        saving.insert(key)
        panelError = nil
        Task {
            defer { saving.remove(key) }
            do {
                // Acknowledgements carry the person's name, so it must be known first.
                guard await setUser() else { throw NativeAPI.Failure.message("Your profile could not be loaded. Please try again.") }
                let reviewer = try await core.call("reviewer")
                let response = try await NativeAPI.request("/warning-acknowledgements", method: "POST", json: [
                    "flightNo": flightNo, "flightDate": flightDate, "warningKey": key, "reviewer": reviewer
                ]).check("Acknowledgement was not saved")
                try await core.call("acknowledged", [key, response.text])
                await publish()
            } catch NativeAPI.Failure.signedOut {
                open = nil
                WebNavigator.shared.nativeSignedOutLocally()
            } catch {
                panelError = error.localizedDescription
            }
        }
    }

    /// POST /nextday-info/send: the server reads tomorrow's SY/JCSY and sends the email.
    func sendNextDay() {
        guard !sending else { return }
        sending = true
        panelError = nil
        Task {
            _ = try? await core.call("nextDayStarted")
            await publish()
            do {
                let response = try await NativeAPI.request("/nextday-info/send", method: "POST", json: ["flightNo": flightNo])
                guard response.json is [String: Any] else { throw NativeAPI.Failure.message("NEXTDAY INFO email send failed. (\(response.status))") }
                let problem = try await core.call("nextDayFinished", [response.text])
                if !problem.isEmpty { panelError = problem }
            } catch {
                _ = try? await core.call("nextDayFailed", [error.localizedDescription])
                panelError = error.localizedDescription + "\nPlease check email and Discord before retrying."
            }
            sending = false
            await publish()
        }
    }
}

// MARK: - Page

private enum DashStyle {
    static let done = Color.css(0x56f5a0)
    static let issue = Color.css(0xffdc24)
    static let fail = Color.css(0xff6474)
    static let cyan = Color.css(0x7fe3f5)
    static let muted = Color.css(0xa9c3d8)

    static func tone(_ name: String?) -> Color {
        switch name {
        case "ok": return done
        case "warn": return issue
        case "fail": return fail
        default: return .css(0xd8e8f5)
        }
    }

    /// Not done yet is red, like the desktop client; grey is left for NEXTDAY INFO while it is being sent.
    static func tile(_ tile: DashTile) -> Color {
        switch tile.status {
        case "done": return done
        case "issue": return issue
        default: return tile.value == "SENDING" ? .css(0x729bbd) : .css(0xfe6683)
        }
    }

    /// An SF Symbol this iOS version has, else a plain square.
    static func symbol(_ key: String) -> String {
        let names = [
            "CREW_APIS": "person.crop.circle.badge.checkmark", "GD_CHECK": "doc.text", "FSC": "arrow.left.arrow.right",
            "NEXTDAY_INFO": "calendar.badge.plus", "NET": "globe", "MISSING_BAG": "suitcase", "CHD": "figure.and.child.holdinghands",
            "GOV": "checkmark.shield", "WEBEDI": "laptopcomputer", "CCL": "doc.badge.arrow.up", "CC": "door.left.hand.closed",
            "INITIAL_FLIGHT": "airplane", "BDT_CHG": "clock.arrow.circlepath", "MEAL_ORDER": "fork.knife", "INF_TKT": "ticket",
            "TKT": "ticket", "NBRD": "person.text.rectangle", "DUP_BAG": "square.on.square", "DUP_NAME": "person.2",
            "WCH": "figure.roll"
        ]
        let name = names[key] ?? "square"
        return UIImage(systemName: name) == nil ? "square" : name
    }
}

struct NativeDashboardView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = DashboardModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.css(0x000618).ignoresSafeArea()
                Image("DashboardBackground")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
                    .clipped()
                    .ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        content(proxy.size)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 120)
                }
                .pullToRefresh { await model.pull() }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { model.start(nav) }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.start(nav) } else if phase == .background { model.stop() }
        }
        .sheet(item: $model.open) { open in DashPanelView(key: open.key, model: model, nav: nav) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image("DashboardLogo")
                .resizable()
                .aspectRatio(344.0 / 142.0, contentMode: .fit)
                .frame(width: 75)
                .accessibilityLabel("MUFC")
            Text("/ Flight Control")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 5)
                .layoutPriority(1)
            Spacer(minLength: 4)
                .layoutPriority(-1)
            if let view = model.view, (view.openWarnings ?? 0) > 0 {
                warning(view.warnings ?? 0)
                    .padding(.top, 5)
                    .layoutPriority(1)
                // Up to 36 points further left of the account photo; less where the title needs the room.
                Spacer(minLength: 0)
                    .frame(maxWidth: 36)
            }
            AccountAvatarButton(nav: nav)
        }
        .frame(height: 60)
        .padding(.top, 4)
        .padding(.leading, 6)
    }

    @ViewBuilder private func content(_ size: CGSize) -> some View {
        if let view = model.view {
            flight(view)
                .zIndex(1)
            // The ribbon rises behind the flight line and runs to both edges of the screen.
            DashGlassHeader(gate: view.gate, bdt: view.bdt, etd: view.etd)
                .padding(.horizontal, -14)
                .padding(.top, size.width < 370 ? 0 : -14)
            if let message = model.message {
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DashStyle.issue)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .padding(.horizontal, 6)
            }
            grid(view.tiles ?? [], size)
                .padding(.top, 8)
        } else if let message = model.message {
            NativeErrorCard(title: "Flight Control unavailable", message: message) {
                model.message = nil
                Task { await model.refresh() }
            }
            .padding(.top, 60)
        } else {
            VStack(spacing: 14) {
                ProgressView().tint(DashStyle.cyan).scaleEffect(1.3)
                Text("Loading \(NativeSession.flightNo ?? "flight")…")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(DashStyle.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 190)
        }
    }

    private func flight(_ view: DashView) -> some View {
        Button { nav.load(path: "/flights.html") } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(view.kicker ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(0.6)
                    .foregroundColor(.css(0xd3e2ee))
                    .padding(.leading, 29)
                HStack(spacing: 7) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 22)
                    Text(view.flight ?? "")
                        .font(.system(size: 26, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundColor(.white)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 4)
        .accessibilityLabel("\(view.flight ?? ""), switch flight")
    }

    /// The page's WARNING button, beside the page title: shown while this person has warnings to
    /// acknowledge. The pill (150 x 64) and its triangle are pictures of the design; only the
    /// count is drawn here.
    private func warning(_ count: Int) -> some View {
        let unit: CGFloat = 76.0 / 150.0
        return Button { model.show("WARNING") } label: {
            HStack(spacing: 7) {
                Image("DashboardWarningIcon")
                    .resizable()
                    .frame(width: 36 * unit, height: 36 * unit)
                Text("\(count)")
                    .font(.system(size: 17.5, weight: .bold))
                    .tracking(-0.4)
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 7)
            .frame(width: 150 * unit, height: 64 * unit)
            .background(Image("DashboardWarningBadge").resizable())
            // The glass is 32 points high; the touch area is the full 44.
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(count) warnings")
    }

    /// Five rows of four tiles, always all of them; the last row stays above the tab bar and its
    /// raised SCAN button. Very small iPhones scroll.
    private func grid(_ tiles: [DashTile], _ size: CGSize) -> some View {
        let gap: CGFloat = 7
        // Title row, flight line and ribbon above; tab bar (83), SCAN's raised part (18) and air below.
        let above = 64 + 50 + size.width * 260 / 862 - (size.width < 370 ? 0 : 14) + 8
        let room = size.height - above - 107
        let height = min(max((room - gap * 4) / 5, 74), 122)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 4), spacing: gap) {
            ForEach(tiles) { tile in
                Button { tap(tile) } label: { DashTileView(tile: tile, height: height) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(tile.label): \(tile.value == "----" ? "Not done" : tile.value)")
            }
        }
    }

    private func tap(_ tile: DashTile) {
        // Missing Bag opens the LBS report, like the web dashboard.
        if tile.key == "MISSING_BAG" { nav.load(path: "/cbs.html?section=missing") } else { model.show(tile.key) }
    }
}

/// The ribbon of light and the sapphire GATE lens. The picture is the 862 x 260 design without its
/// labels; the labels sit at the design's own coordinates.
struct DashGlassHeader: View {
    let gate: String?
    let bdt: String?
    let etd: String?

    var body: some View {
        Image("DashboardGlassHeader")
            .resizable()
            .aspectRatio(862.0 / 260.0, contentMode: .fit)
            .overlay(GeometryReader { proxy in
                let unit = proxy.size.width / 862
                ZStack {
                    label("BDT", bdt ?? "----", x: 183, title: (27, 105), value: (52, 146), width: 240, unit)
                    label("ETD", etd ?? "----", x: 449, title: (27, 105), value: (52, 146), width: 240, unit)
                    label("GATE", gate ?? "---", x: 686, title: (30, 95), value: (74, 147), width: 186, unit)
                }
            })
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
    }

    /// `title` and `value` are (font size, vertical centre) in the design's units.
    private func label(_ name: String, _ text: String, x: CGFloat, title: (CGFloat, CGFloat), value: (CGFloat, CGFloat),
                       width: CGFloat, _ unit: CGFloat) -> some View {
        ZStack {
            Text(name)
                .font(.system(size: max(title.0 * unit, 11), weight: .semibold))
                .tracking(0.8 * unit)
                .position(x: x * unit, y: title.1 * unit)
            Text(text)
                .font(.system(size: value.0 * unit, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: width * unit)
                .position(x: x * unit, y: value.1 * unit)
        }
        .foregroundColor(.css(0xf3faff))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(text)")
    }
}

private struct DashTileView: View {
    let tile: DashTile
    let height: CGFloat

    /// Between the low tile of a small iPhone and the full-size one.
    private func fit(_ low: CGFloat, _ full: CGFloat) -> CGFloat {
        low + (full - low) * min(max((height - 76) / 20, 0), 1)
    }

    var body: some View {
        let color = DashStyle.tile(tile)
        let sending = tile.value == "SENDING"
        let glass: DashGlass = tile.status == "issue" ? .amber : tile.status == "done" || sending ? .sapphire : .red
        VStack(spacing: 0) {
            Image(systemName: DashStyle.symbol(tile.key))
                .font(.system(size: fit(17, 21), weight: .regular))
                .frame(height: fit(20, 27))
                .padding(.top, fit(6, 9))
            Text(tile.label)
                .font(.system(size: fit(10.5, 11.5), weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(height < 104 ? 1 : 2)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 3)
            mark(color)
                .scaleEffect(fit(0.8, 1))
                .frame(height: fit(19, 24))
                .padding(.bottom, fit(9, 13))
        }
        .foregroundColor(.white)
        .frame(height: height)
        .background(DashCardGlass(glass: glass))
        .overlay(alignment: .bottom) {
            Capsule().fill(color).frame(height: 2).padding(.horizontal, 17).padding(.bottom, fit(3.5, 5))
                .shadow(color: color.opacity(0.7), radius: 3)
                .opacity(sending ? 0.5 : 1)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func mark(_ color: Color) -> some View {
        if tile.value == "SENDING" {
            ProgressView().tint(.white)
        } else if tile.status == "done" && !tile.count.isEmpty {
            number(DashStyle.done)
        } else if tile.status == "done" {
            badge("DashboardDone", DashStyle.done)
        } else if tile.status == "issue" {
            if tile.count.isEmpty {
                badge("DashboardIssue", DashStyle.issue)
            } else {
                number(DashStyle.issue)
            }
        } else {
            Circle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [2.5, 3])).frame(width: 21, height: 21)
        }
    }

    private func number(_ color: Color) -> some View {
        Text(tile.count)
            .font(.system(size: 22, weight: .bold).monospacedDigit())
            .foregroundColor(color)
            .shadow(color: color.opacity(0.6), radius: 5)
    }

    private func badge(_ picture: String, _ color: Color) -> some View {
        Image(picture)
            .resizable()
            .frame(width: 24, height: 24)
            .shadow(color: color.opacity(0.45), radius: 4)
    }
}

/// The colours of a tile's glass: done (blue), a problem (amber), not done yet (red).
private struct DashGlass {
    let corner: Color, middle: Color, end: Color
    let edge: [Color]
    let shine: Color, glow: Color

    static let sapphire = DashGlass(corner: .css(0x2e597b), middle: .css(0x09223d), end: .css(0x174260),
                                    edge: [.css(0xbdddf5), .css(0x5483ba)], shine: .css(0xb3e2ff), glow: .css(0x709ebd))
    static let amber = DashGlass(corner: .css(0x665b33), middle: .css(0x1d201c), end: .css(0x3d351d),
                                 edge: [.css(0xf9dc8a), .css(0xb38a25)], shine: .css(0xffde81), glow: .css(0xa89547))
    static let red = DashGlass(corner: .css(0x613246), middle: .css(0x29131f), end: .css(0x4d1c32),
                               edge: [.css(0xf89fac), .css(0xb52a55)], shine: .css(0xff8ba0), glow: .css(0xbc6d81))
}

/// The glass of a tile, drawn as in the design's 200 x 180 cards so that it keeps its corners at any size.
private struct DashCardGlass: View {
    let glass: DashGlass

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let shape = RoundedRectangle(cornerRadius: w * 0.13, style: .continuous)
            ZStack {
                LinearGradient(stops: [
                    .init(color: glass.corner, location: 0), .init(color: glass.middle, location: 0.32),
                    .init(color: glass.middle, location: 0.68), .init(color: glass.end, location: 1)
                ], startPoint: UnitPoint(x: 0.08, y: 0), endPoint: .bottomTrailing)
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: w * 0.69, y: 0))
                    path.addQuadCurve(to: CGPoint(x: 0, y: h * 0.52), control: CGPoint(x: w * 0.395, y: h * 0.1))
                    path.closeSubpath()
                }
                .fill(LinearGradient(stops: [
                    .init(color: glass.shine.opacity(0.24), location: 0), .init(color: glass.shine.opacity(0.05), location: 0.5),
                    .init(color: glass.shine.opacity(0), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
                RadialGradient(colors: [glass.glow.opacity(0.22), glass.glow.opacity(0)], center: UnitPoint(x: 0.86, y: 0.97),
                               startRadius: 0, endRadius: w * 0.69)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: glass.edge, startPoint: .leading, endPoint: .trailing), lineWidth: 0.9))
        }
    }
}

// MARK: - Panel (what a tile opens)

private struct DashPanelView: View {
    let key: String
    @ObservedObject var model: DashboardModel
    @ObservedObject var nav: WebNavigator
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.view?.flight ?? "")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DashStyle.cyan)
                    Text(model.panel?.title ?? "")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.13)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let problem = model.panelError {
                        Text(problem)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(DashStyle.fail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let blocks = model.panel?.blocks ?? []
                    ForEach(blocks.indices, id: \.self) { index in block(blocks[index]) }
                    if key == "NEXTDAY_INFO" { sendButton }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
        }
        .background(LinearGradient(colors: [.css(0x0b2438), .css(0x020b18)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .alert("确认发送 NEXTDAY INFO 邮件？", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Send") { model.sendNextDay() }
        } message: {
            Text("发送到 LAXHMXH@hallmark-aviation.com 和 dg-lax-lounge@qantas.com.au")
        }
    }

    private var sendButton: some View {
        Button { confirming = true } label: {
            Text(model.sending ? "Sending…" : "Send NEXTDAY INFO")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0x1d6fc4)))
        }
        .buttonStyle(.plain)
        .disabled(model.sending)
        .opacity(model.sending ? 0.6 : 1)
    }

    @ViewBuilder private func block(_ block: DashBlock) -> some View {
        switch block.type {
        case "stats": stats(block.items ?? [])
        case "bns": numbers(block)
        case "summary": summary(block.items ?? [])
        case "ack": exception(block)
        case "cards": cards(block.items ?? [])
        case "rows": pairs(block.rows ?? [])
        case "table": table(block)
        case "meal": meal(block)
        default:
            Text(block.text ?? "")
                .font(.system(size: 14))
                .foregroundColor(.css(0xc9dbea))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func stats(_ items: [DashItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(items.indices, id: \.self) { index in
                Text(items[index].text ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DashStyle.tone(items[index].tone))
            }
        }
    }

    private func numbers(_ block: DashBlock) -> some View {
        let items = block.items ?? []
        return VStack(alignment: .leading, spacing: 9) {
            if let title = block.title {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 9)], alignment: .leading, spacing: 9) {
                ForEach(items.indices, id: \.self) { index in number(items[index].label ?? "", items[index].tone) }
            }
        }
    }

    private func number(_ label: String, _ tone: String?) -> some View {
        let color = DashStyle.tone(tone)
        return Text(label)
            .font(.system(size: 16, weight: .bold).monospacedDigit())
            .foregroundColor(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
            .frame(width: 50, height: 50)
            .background(Circle().fill(color.opacity(0.13)))
            .overlay(Circle().strokeBorder(color.opacity(0.8), lineWidth: 1.5))
    }

    private func summary(_ items: [DashItem]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: 9) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 4) {
                    Text(items[index].label ?? "").font(.system(size: 12, weight: .semibold)).foregroundColor(DashStyle.muted)
                    Text(items[index].value ?? "").font(.system(size: 16, weight: .bold)).foregroundColor(DashStyle.tone(items[index].tone))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .dashCard()
            }
        }
    }

    private func acknowledgeButton(_ key: String, _ title: String, _ own: Bool) -> some View {
        let saving = model.saving.contains(key)
        return Button { model.acknowledge(key) } label: {
            Text(saving ? "Saving..." : title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(own ? DashStyle.done : .white)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(own ? DashStyle.done.opacity(0.12) : Color.css(0x1d6fc4)))
                .overlay(Capsule().strokeBorder(own ? DashStyle.done.opacity(0.5) : Color.css(0x7fc4ff, 0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(own || saving)
    }

    private func exception(_ block: DashBlock) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(block.label ?? "").font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
            Text(block.note ?? "").font(.system(size: 12)).foregroundColor(DashStyle.muted)
            acknowledgeButton(block.key ?? "", block.own == true ? "Acknowledged" : "Acknowledge", block.own == true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .dashCard()
    }

    private func cards(_ items: [DashItem]) -> some View {
        LazyVStack(spacing: 10) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                HStack(alignment: .top, spacing: 12) {
                    number(item.bn ?? "---", item.own == true ? "ok" : "warn")
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.name ?? "").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Spacer(minLength: 6)
                            Text(item.seat ?? "").font(.system(size: 12, weight: .semibold)).foregroundColor(DashStyle.muted)
                        }
                        Text(item.badge ?? "").font(.system(size: 11, weight: .heavy)).foregroundColor(DashStyle.issue)
                        Text((item.lines ?? []).joined(separator: "\n")).font(.system(size: 14)).foregroundColor(.css(0xd3e2ee))
                            .fixedSize(horizontal: false, vertical: true)
                        acknowledgeButton(item.key ?? "", item.button ?? "Acknowledge", item.own == true)
                        Text(item.note ?? "").font(.system(size: 12)).foregroundColor(DashStyle.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(13)
                .dashCard()
            }
        }
    }

    private func pairs(_ rows: [[String]]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(rows[index].first ?? "").font(.system(size: 13, weight: .semibold)).foregroundColor(DashStyle.muted)
                    Spacer(minLength: 8)
                    Text(rows[index].last ?? "").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                if index < rows.count - 1 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
            }
        }
        .padding(.horizontal, 13)
        .dashCard()
    }

    private func table(_ block: DashBlock) -> some View {
        let columns = block.columns ?? []
        let rows = block.rows ?? []
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                GridRow {
                    ForEach(columns.indices, id: \.self) { index in
                        Text(columns[index]).font(.system(size: 12, weight: .bold)).foregroundColor(DashStyle.cyan)
                    }
                }
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { index in
                            Text(rows[row][index]).font(.system(size: 13)).foregroundColor(.white).lineLimit(1)
                        }
                    }
                }
            }
            .padding(13)
        }
        .dashCard()
    }

    private func meal(_ block: DashBlock) -> some View {
        let meals = block.meals ?? []
        return VStack(alignment: .leading, spacing: 11) {
            Text(block.date ?? "").font(.system(size: 14, weight: .bold)).foregroundColor(DashStyle.cyan)
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 11) {
                GridRow {
                    ForEach(["", "RES", "ORDERED", "SPML", "PD"], id: \.self) { title in
                        Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(DashStyle.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ForEach(meals.indices, id: \.self) { index in
                    let meal = meals[index]
                    GridRow {
                        Text(meal.cabin).font(.system(size: 17, weight: .heavy)).foregroundColor(DashStyle.cyan)
                        Text(meal.reservation).foregroundColor(DashStyle.tone(meal.tone))
                        Text(meal.ordered).foregroundColor(.white)
                        Text(meal.spml).foregroundColor(meal.mismatch ? DashStyle.fail : .white)
                        Text(meal.pd).foregroundColor(meal.mismatch ? DashStyle.fail : .white)
                    }
                }
            }
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
        }
        .padding(13)
        .dashCard()
    }
}

private extension View {
    func dashCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background(shape.fill(LinearGradient(colors: [.css(0x8bbbdc, 0.14), .css(0x03112a, 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(Color.css(0xa9d7f5, 0.22), lineWidth: 1))
    }
}
