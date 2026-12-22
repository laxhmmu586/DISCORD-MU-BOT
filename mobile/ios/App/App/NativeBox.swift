import SwiftUI

// Native BOX (Boarding Pass Box, /box.html). Same look as the web page at phone width
// (public/public/box.css), same requests as box.js / box-live.js:
// GET /boarding-box, POST /boarding-box/confirm, POST /boarding-box/number and the
// /boarding-box/live-stream event stream, all with the selected flight's flightNo / flightDate.

// MARK: - Look (box.css)

private enum BoxLook {
    static let text = Color.css(0xedf6ff)
    static let page = Color.css(0x020c1b)

    static func arial(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "Arial-BoldMT" : "ArialMT", fixedSize: size)
    }

    /// CSS linear-gradient angle (deg) as SwiftUI start / end points.
    static func points(_ degrees: Double) -> (UnitPoint, UnitPoint) {
        let r = degrees * .pi / 180
        let dx = sin(r) / 2, dy = -cos(r) / 2
        return (UnitPoint(x: 0.5 - dx, y: 0.5 - dy), UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    static func gradient(_ degrees: Double, _ stops: [Gradient.Stop]) -> LinearGradient {
        let (start, end) = points(degrees)
        return LinearGradient(gradient: Gradient(stops: stops), startPoint: start, endPoint: end)
    }

    /// The dark panel of the number forms and Boarding Pass Details.
    static var panel: LinearGradient {
        gradient(130, [.init(color: .css(0x092546, 0x9c / 255), location: 0), .init(color: .css(0x021429), location: 1)])
    }
}

private struct BoxBackground: View {
    var body: some View {
        ZStack {
            BoxLook.page
            EllipticalGradient(gradient: Gradient(stops: [.init(color: .css(0x0b3567), location: 0),
                                                          .init(color: .css(0x0b3567, 0), location: 1)]),
                               center: UnitPoint(x: 0.3, y: 0), startRadiusFraction: 0, endRadiusFraction: 0.55)
            EllipticalGradient(gradient: Gradient(stops: [.init(color: .css(0x081f43), location: 0),
                                                          .init(color: .css(0x081f43, 0), location: 1)]),
                               center: UnitPoint(x: 0.95, y: 0.7), startRadiusFraction: 0, endRadiusFraction: 0.6)
        }
    }
}

/// `nav a, button` in box.css: a pill with a thin blue border.
private struct BoxPillStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        BoxPill(configuration: configuration, compact: compact)
    }

    private struct BoxPill: View {
        let configuration: ButtonStyleConfiguration
        let compact: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(BoxLook.arial(compact ? 11 : 12, bold: true))
                .foregroundColor(.css(0xcde5ff))
                .padding(.vertical, compact ? 10 : 11)
                .padding(.horizontal, compact ? 10 : 14)
                .background(Capsule().fill(Color.css(0x153556, 0x90 / 255)))
                .overlay(Capsule().strokeBorder(Color.css(0x396698)))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
        }
    }
}

/// `.number-fields button`: the blue Add / Restore button.
private struct BoxSubmitStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BoxSubmit(configuration: configuration)
    }

    private struct BoxSubmit: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(BoxLook.arial(14, bold: true))
                .foregroundColor(.white)
                .padding(.vertical, 11)
                .padding(.horizontal, 14)
                .frame(minWidth: 90, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.css(0x076be0)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.css(0x396698)))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
        }
    }
}

// MARK: - Data

private func boxInt(_ value: Any?) -> Int? {
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
    if let text = value as? String, let number = Int(text) { return number }
    return nil
}

private func boxText(_ value: Any?) -> String {
    if let number = boxInt(value) { return String(number) }
    if let text = value as? String { return text }
    return "—"
}

private func boxPad(_ bn: Int) -> String {
    bn < 10 ? "00\(bn)" : (bn < 100 ? "0\(bn)" : String(bn))
}

/// One 20-BN group (groupBns in box.js).
private struct BoxGroup {
    let start: Int
    let end: Int
    let count: Int
    let absent: [Int]
    let column: Int
    let row: Int
}

private func boxGroups(_ bns: [Int], _ maxBn: Int?) -> (groups: [BoxGroup], columns: Int) {
    let unique = Array(Set(bns.filter { $0 > 0 && $0 <= 999 })).sorted()
    let highest: Int
    if let max = maxBn, max >= 0, max <= 999 { highest = max } else { highest = unique.last ?? 0 }
    let columns = Swift.max(4, Int((Double(highest) / 100).rounded(.up)))
    var groups: [BoxGroup] = []
    var start = 1
    while start <= highest {
        let end = Swift.min(start + 19, highest)
        let values = Set(unique.filter { $0 >= start && $0 <= end })
        let absent = (start...end).filter { !values.contains($0) }
        groups.append(BoxGroup(start: start, end: end, count: values.count, absent: absent,
                               column: columns - (start - 1) / 100, row: ((start - 1) % 100) / 20 + 1))
        start += 20
    }
    return (groups, columns)
}

private struct BoxTile {
    enum Kind { case normal, low, infant }
    let id: String
    let label: String
    let count: String
    let kind: Kind
    let absent: [Int]
}

private enum BoxCell {
    case tile(BoxTile)
    case blank
    case none
}

private struct BoxSnapshot {
    let raw: [String: Any]

    var flightNo: String? { raw["flightNo"] as? String }
    var flightDate: String? { raw["flightDate"] as? String }
    var updatedAt: Int? { boxInt(raw["updatedAt"]) }
    var reset: Bool { (raw["reset"] as? Bool) == true }
    var confirmed: Set<String> { Set((raw["confirmedBoxes"] as? [Any] ?? []).compactMap { $0 as? String }) }

    /// "P + I = T", then " -deleted" in red and " = result" when BNs were deleted by hand.
    var total: (original: String, deleted: Int, result: String) {
        let deleted = boxInt(raw["manualDeletedCount"]) ?? 0
        let expected = boxInt(raw["expectedTotal"])
        return ("\(boxText(raw["expectedPassengers"])) + \(boxText(raw["expectedInfants"])) = \(boxText(raw["expectedTotal"]))",
                deleted, expected.map { String($0 - deleted) } ?? "—")
    }

    var sy: String {
        "SY: \(boxText(raw["expectedPassengers"])) passengers + \(boxText(raw["expectedInfants"])) Infant = \(boxText(raw["expectedTotal"]))"
    }
    var bnd: String { "BND: \(boxText(raw["passengers"])) passengers + \(boxText(raw["infants"])) Infant = \(boxText(raw["total"]))" }
    var highest: String { "Highest BN: \(boxText(raw["maxBn"]))" }

    /// The grid of render() in box.js: rows of four, the lowest BNs in the right column,
    /// INFANT bottom left, blank boxes filling the first five rows.
    var layout: (rows: [[BoxCell]], shortages: [BoxGroup]) {
        let bns = (raw["bns"] as? [Any] ?? []).compactMap(boxInt)
        let (groups, columns) = boxGroups(bns, boxInt(raw["maxBn"]))
        var cells: [String: BoxCell] = [:]
        var maxRow = 5
        func put(_ column: Int, _ row: Int, _ cell: BoxCell) {
            cells["\(column):\(row)"] = cell
            maxRow = Swift.max(maxRow, row)
        }
        for group in groups {
            let bank = (columns - group.column) / 4
            let column = 4 - ((columns - group.column) % 4)
            let row = group.row + bank * 5
            put(column, row, .tile(BoxTile(id: String(group.start), label: "\(group.start)–\(group.end)",
                                           count: String(group.count), kind: group.absent.isEmpty ? .normal : .low,
                                           absent: group.absent)))
        }
        let infantRow = cells["1:5"] != nil ? Int((Double(columns) / 4).rounded(.up)) * 5 + 1 : 5
        put(1, infantRow, .tile(BoxTile(id: "INFANT", label: "INFANT", count: boxText(raw["expectedInfants"]),
                                        kind: .infant, absent: [])))
        var rows: [[BoxCell]] = []
        for row in 1...maxRow {
            var line: [BoxCell] = []
            for column in 1...4 {
                if let cell = cells["\(column):\(row)"] { line.append(cell) }
                else { line.append(row <= 5 ? .blank : .none) }
            }
            // A row with nothing in it takes no room in the CSS grid.
            if line.contains(where: { if case .none = $0 { return false }; return true }) { rows.append(line) }
        }
        return (rows, groups.filter { !$0.absent.isEmpty })
    }
}

// MARK: - Live updates (box-live.js)

/// /boarding-box/live-stream (EventSource, event "box"); while it is not connected the box
/// is loaded again every 15 seconds, and a closed stream reconnects after 10 seconds.
@MainActor
private final class BoxLive {
    private let onData: @MainActor ([String: Any]) -> Void
    private let onFallback: @MainActor () async -> Void
    private var closed = false
    private var connected = false
    private var streamTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private let flightPath: String

    init(onData: @escaping @MainActor ([String: Any]) -> Void, onFallback: @escaping @MainActor () async -> Void) {
        self.onData = onData
        self.onFallback = onFallback
        flightPath = NativeSession.withFlight("/boarding-box/live-stream")
        streamTask = Task { @MainActor [weak self] in await self?.run() }
    }

    func close() {
        closed = true
        streamTask?.cancel()
        pollTask?.cancel()
    }

    private func poll() {
        guard !closed, pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self = self, !Task.isCancelled, !self.closed else { return }
                if self.connected { self.pollTask = nil; return }
                await self.onFallback()
            }
        }
    }

    private func run() async {
        while !closed && !Task.isCancelled {
            do {
                guard let url = URL(string: NativeAPI.host + flightPath) else { return }
                var request = URLRequest(url: url, timeoutInterval: 60)
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                let token = try await NativeAuth.shared.token()
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                if let scope = NativeAuth.shared.scope { request.setValue(scope, forHTTPHeaderField: "X-Workspace-Account") }
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    connected = true
                    pollTask?.cancel()
                    pollTask = nil
                    var event = ""
                    var data = ""
                    for try await line in bytes.lines {
                        if closed || Task.isCancelled { return }
                        if line.isEmpty || line.hasPrefix(":") {
                            if line.isEmpty, !data.isEmpty { dispatch(event, data) }
                            if line.isEmpty { event = ""; data = "" }
                            continue
                        }
                        var field = line
                        var value = ""
                        if let colon = line.firstIndex(of: ":") {
                            field = String(line[..<colon])
                            value = String(line[line.index(after: colon)...])
                            if value.hasPrefix(" ") { value.removeFirst() }
                        }
                        switch field {
                        case "event":
                            if !data.isEmpty { dispatch(event, data); data = "" }
                            event = value
                        case "data":
                            data += (data.isEmpty ? "" : "\n") + value
                            // Blank separator lines may not be delivered: a complete JSON value is one event.
                            if (try? JSONSerialization.jsonObject(with: Data(data.utf8))) != nil {
                                dispatch(event, data)
                                event = ""
                                data = ""
                            }
                        default:
                            break
                        }
                    }
                }
            } catch {
                if closed || Task.isCancelled { return }
            }
            if closed || Task.isCancelled { return }
            connected = false
            poll()
            try? await Task.sleep(nanoseconds: 10_000_000_000)
        }
    }

    private func dispatch(_ event: String, _ data: String) {
        guard event == "box" else { return }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            poll()
            return
        }
        onData(object)
    }
}

// MARK: - Model (box.js)

@MainActor
private final class BoxModel: ObservableObject {
    @Published var status = "Loading SY and BND…"
    @Published var statusHidden = false
    @Published var contentHidden = true
    @Published var snapshot: BoxSnapshot?
    @Published var loading = false
    @Published var pendingBoxes = Set<String>()
    @Published var numberSaving = false
    @Published var numberStatus = ""
    @Published var deleteNumber = ""
    @Published var restoreNumber = ""

    private var lastRevision = -1
    private var stopped = true
    private var live: BoxLive?

    var flightLine: String {
        guard let number = NativeSession.flightNo, let date = NativeSession.flightDate else { return "" }
        return number + " · " + date
    }

    func start(_ nav: WebNavigator) {
        guard stopped else { return }
        guard NativeSession.flight != nil else {
            Task { @MainActor in nav.load(path: "/flights.html") }
            return
        }
        stopped = false
        live?.close()
        live = BoxLive(onData: { [weak self] data in self?.apply(data) },
                       onFallback: { [weak self] in await self?.load() })
        Task { await load() }
    }

    func stop() {
        stopped = true
        live?.close()
        live = nil
    }

    private func sameFlight(_ data: BoxSnapshot) -> Bool {
        data.flightNo == NativeSession.flightNo && data.flightDate == NativeSession.flightDate
    }

    /// applySnapshot in box.js.
    func apply(_ raw: [String: Any]) {
        let data = BoxSnapshot(raw: raw)
        guard !stopped, sameFlight(data), let revision = data.updatedAt, revision >= lastRevision else { return }
        lastRevision = revision
        if data.reset {
            snapshot = nil
            contentHidden = true
            status = "BOX data cleared. Waiting for current flight data."
            statusHidden = false
            return
        }
        snapshot = data
        status = ""
        statusHidden = true
        contentHidden = false
    }

    func load(force: Bool = false) async {
        guard !loading, !stopped, NativeSession.flight != nil else { return }
        loading = true
        let startedAtRevision = lastRevision
        do {
            let response = try await NativeAPI.request(NativeSession.withFlight("/boarding-box" + (force ? "?refresh=1" : "")))
            let object = response.object
            guard response.json != nil else { throw NativeAPI.Failure.message("Unable to load BOX.") }
            if !response.ok { throw NativeAPI.Failure.message(object["error"] as? String ?? "Unable to load BOX.") }
            if !sameFlight(BoxSnapshot(raw: object)) { throw NativeAPI.Failure.message("Flight changed. Please refresh.") }
            apply(object)
        } catch {
            if !stopped, lastRevision <= startedAtRevision {
                contentHidden = true
                snapshot = nil
                status = error.localizedDescription + " Totals are unavailable. Please refresh."
                statusHidden = false
            }
        }
        loading = false
    }

    /// POST /boarding-box/confirm { boxId, confirmed }
    func toggle(_ boxId: String) async {
        guard !pendingBoxes.contains(boxId), let current = snapshot else { return }
        let checked = current.confirmed.contains(boxId)
        pendingBoxes.insert(boxId)
        do {
            let response = try await NativeAPI.request(NativeSession.withFlight("/boarding-box/confirm"), method: "POST",
                                                       json: ["boxId": boxId, "confirmed": !checked])
            if !response.ok { throw NativeAPI.Failure.message(response.object["error"] as? String ?? "Unable to save BOX selection.") }
            apply(response.object)
        } catch {
            if !stopped {
                status = error.localizedDescription
                statusHidden = false
            }
        }
        pendingBoxes.remove(boxId)
    }

    /// POST /boarding-box/number { bn, present }: ADD DELETE (present false) or Restore Number.
    func saveNumber(present: Bool) async {
        guard !numberSaving, !stopped else { return }
        let bn = (present ? restoreNumber : deleteNumber).trimmingCharacters(in: .whitespacesAndNewlines)
        guard bn.count >= 1, bn.count <= 4, bn.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(bn), value >= 1, value <= 999 else {
            numberStatus = "Enter a BN between 1 and 999."
            return
        }
        numberSaving = true
        numberStatus = "Saving…"
        let flight = (NativeSession.flightNo, NativeSession.flightDate)
        do {
            let response = try await NativeAPI.request(NativeSession.withFlight("/boarding-box/number"), method: "POST",
                                                       json: ["bn": bn, "present": present])
            if !response.ok { throw NativeAPI.Failure.message(response.object["error"] as? String ?? "Unable to save BOX number. Please retry.") }
            if stopped || flight.0 != NativeSession.flightNo || flight.1 != NativeSession.flightDate {
                numberSaving = false
                return
            }
            apply(response.object)
            if present { restoreNumber = "" } else { deleteNumber = "" }
            numberStatus = "BN \(boxPad(value)) \(present ? "restored to" : "deleted from") Box."
        } catch {
            numberStatus = error.localizedDescription
        }
        numberSaving = false
    }
}

// MARK: - Views

struct NativeBoxView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = BoxModel()

    var body: some View {
        BoxScreen(nav: nav, model: model)
            .onAppear { model.start(nav) }
            .onDisappear { model.stop() }
    }
}

private struct BoxScreen: View {
    @ObservedObject var nav: WebNavigator
    @ObservedObject var model: BoxModel

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width <= 360
            ZStack {
                BoxBackground().ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header(narrow: narrow)
                        HStack(spacing: 10) {
                            Text(model.flightLine)
                                .font(BoxLook.arial(13, bold: true))
                                .tracking(0.52)
                                .foregroundColor(.css(0x9cbde8))
                            Spacer(minLength: 0)
                            Button("Refresh") { Task { await model.load(force: true) } }
                                .buttonStyle(BoxPillStyle())
                                .disabled(model.loading)
                        }
                        .padding(.top, 24)
                        .padding(.bottom, 16)
                        if !model.statusHidden {
                            Text(model.status)
                                .font(BoxLook.arial(13))
                                .lineSpacing(6.5)
                                .foregroundColor(.css(0xafc9ed))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 20, alignment: .topLeading)
                                .padding(.horizontal, 2)
                                .padding(.vertical, 14)
                        }
                        if !model.contentHidden, let data = model.snapshot {
                            BoxContent(model: model, data: data, narrow: narrow)
                        }
                    }
                    .padding(.horizontal, narrow ? 10 : 18)
                    .padding(.top, narrow ? 18 : 24)
                    .padding(.bottom, (narrow ? 18 : 32) + 120)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .pullToRefresh { await model.load(force: true) }
            }
        }
        .foregroundColor(BoxLook.text)
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: 10) {
            Button { nav.load(path: "/flights.html") } label: {
                HStack(spacing: narrow ? 8 : 12) {
                    let size: CGFloat = narrow ? 39 : 50
                    AsyncImage(url: URL(string: AppScope.site + "/assets/box-brand-v2.png")) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { Color.clear }
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.css(0x398ee7)))
                        .shadow(color: .css(0x378de6, 0x30 / 255), radius: 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MUFC")
                            .font(BoxLook.arial(narrow ? 24 : 28, bold: true))
                            .tracking(-1)
                            .foregroundColor(.white)
                        Text("Boarding Pass Box")
                            .font(BoxLook.arial(11))
                            .tracking(0.275)
                            .foregroundColor(.css(0x94b7e7))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            HStack(spacing: narrow ? 5 : 10) {
                Button("Boarding") { nav.load(path: "/scan.html") }
                Button("BAB") { nav.load(path: "/m-board.html") }
            }
            .buttonStyle(BoxPillStyle(compact: narrow))
        }
    }
}

private struct BoxContent: View {
    @ObservedObject var model: BoxModel
    let data: BoxSnapshot
    let narrow: Bool
    @FocusState private var focused: Bool?

    var body: some View {
        let layout = data.layout
        VStack(alignment: .leading, spacing: 0) {
            totalCard
                .padding(.bottom, 20)
            VStack(spacing: narrow ? 7 : 10) {
                ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: narrow ? 7 : 10) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            cellView(cell)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            numberForm(title: "ADD DELETE", text: $model.deleteNumber, button: "Add", present: false)
            if !layout.shortages.isEmpty {
                details(layout.shortages)
            }
            numberForm(title: "Restore Number", text: $model.restoreNumber, button: "Restore", present: true)
            if !model.numberStatus.isEmpty {
                Text(model.numberStatus)
                    .font(BoxLook.arial(13))
                    .lineSpacing(6.5)
                    .foregroundColor(.css(0xb6d8ff))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 13)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(data.sy)
                Text(data.bnd)
                Text(data.highest)
            }
            .font(BoxLook.arial(13))
            .lineSpacing(8.5)
            .foregroundColor(.css(0xa6c8f6))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 22 + 5)
        }
    }

    private var totalCard: some View {
        let total = data.total
        return VStack(spacing: 9) {
            Text("Passengers + Infant = Total Passengers")
                .font(BoxLook.arial(13))
                .foregroundColor(.css(0xa6c8f6))
            (Text(total.original)
             + (total.deleted > 0 ? Text(" -\(total.deleted)").foregroundColor(.css(0xff6578)) : Text(""))
             + (total.deleted > 0 ? Text(" = \(total.result)") : Text("")))
                .font(BoxLook.arial(34, bold: true))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BoxLook.gradient(130, [.init(color: .css(0x103d6e, 0x8c / 255), location: 0),
                                              .init(color: .css(0x03152d), location: 1)]))
        )
        .overlay(BoxInsetGlow(radius: 20, color: .css(0x169dff, 0x40 / 255), blur: 10, y: 0))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.css(0x318ef0)))
    }

    @ViewBuilder
    private func cellView(_ cell: BoxCell) -> some View {
        switch cell {
        case .tile(let tile):
            BoxTileView(tile: tile, confirmed: data.confirmed.contains(tile.id),
                        pending: model.pendingBoxes.contains(tile.id), narrow: narrow) {
                Task { await model.toggle(tile.id) }
            }
        case .blank:
            RoundedRectangle(cornerRadius: narrow ? 13 : 17, style: .continuous)
                .fill(Color.css(0x06162b))
                .overlay(RoundedRectangle(cornerRadius: narrow ? 13 : 17, style: .continuous).strokeBorder(Color.css(0x173859)))
                .opacity(0.4)
                .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity)
                .accessibilityHidden(true)
        case .none:
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func details(_ shortages: [BoxGroup]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Boarding Pass Details")
                .font(BoxLook.arial(15, bold: true))
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            VStack(spacing: 0) {
                ForEach(Array(shortages.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Color.css(0x204b70).frame(height: 1) }
                    HStack(alignment: .center, spacing: 8) {
                        Text("\(group.start)–\(group.end)")
                            .font(BoxLook.arial(12, bold: true))
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: 66, alignment: .leading)
                        BoxAbsenceCount(count: group.absent.count, hPad: 7)
                            .frame(width: 44, alignment: .leading)
                        BoxFlow(spacing: 5) {
                            ForEach(group.absent, id: \.self) { bn in
                                Text(boxPad(bn))
                                    .font(BoxLook.arial(15, bold: true))
                                    .foregroundColor(BoxLook.text)
                                    .padding(.vertical, 3)
                                    .padding(.horizontal, 6)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.css(0x041b31)))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.css(0x315878)))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                    .padding(.leading, 14)
                    .padding(.trailing, 7)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.css(0xff365d))
                            .frame(width: 3)
                            .padding(.vertical, 9)
                            .padding(.leading, 6)
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.css(0x204b70)))
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BoxLook.panel))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.css(0x225b88)))
        .padding(.top, 22)
    }

    private func numberForm(title: String, text: Binding<String>, button: String, present: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(BoxLook.arial(15, bold: true))
            HStack(spacing: 10) {
                TextField("", text: text, prompt: Text("94 or 0094").foregroundColor(.css(0x94b7d8)))
                    .font(BoxLook.arial(16))
                    .foregroundColor(BoxLook.text)
                    .keyboardType(.numberPad)
                    .focused($focused, equals: present)
                    .onChange(of: text.wrappedValue) { value in
                        if value.count > 4 { text.wrappedValue = String(value.prefix(4)) }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.css(0x041b31)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(focused == present ? Color.css(0x8edbff) : Color.css(0x315878), lineWidth: focused == present ? 2 : 1))
                    .accessibilityLabel(present ? "BN to restore to Box" : "BN to delete from Box")
                Button(button) {
                    focused = nil
                    Task { await model.saveNumber(present: present) }
                }
                .buttonStyle(BoxSubmitStyle())
                .disabled(model.numberSaving)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BoxLook.panel))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.css(0x225b88)))
        .padding(.top, 22)
    }
}

/// An inner shadow along a rounded rectangle (CSS inset box-shadow).
private struct BoxInsetGlow: View {
    let radius: CGFloat
    let color: Color
    let blur: CGFloat
    let y: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(color, lineWidth: blur * 2)
            .blur(radius: blur / 2)
            .offset(y: y)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .allowsHitTesting(false)
    }
}

/// `.absence-count`: the red "⚠ N" badge.
private struct BoxAbsenceCount: View {
    let count: Int
    var hPad: CGFloat = 8

    var body: some View {
        Text("⚠ \(count)")
            .font(BoxLook.arial(12))
            .foregroundColor(.css(0xffbdca))
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 3)
            .padding(.horizontal, hPad)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(BoxLook.gradient(145, [.init(color: .css(0xa52c49, 0xa1 / 255), location: 0),
                                                  .init(color: .css(0x51132d), location: 1)]))
            )
            .overlay(BoxInsetGlow(radius: 8, color: .css(0xff5f79, 0x38 / 255), blur: 2.5, y: 1))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.css(0xff526e)))
            .shadow(color: .css(0xff315d, 0x2b / 255), radius: 3.5)
            .accessibilityLabel("\(count) BN numbers")
    }
}

/// One box of the grid (a 20-BN range or INFANT); tapping it marks it checked (green).
private struct BoxTileView: View {
    let tile: BoxTile
    let confirmed: Bool
    let pending: Bool
    let narrow: Bool
    let action: () -> Void

    private var stops: [Gradient.Stop] {
        if confirmed {
            return [.init(color: .css(0x126252), location: 0), .init(color: .css(0x073a38), location: 0.62),
                    .init(color: .css(0x061e2e), location: 1)]
        }
        switch tile.kind {
        case .low: return [.init(color: .css(0x702735, 0xb0 / 255), location: 0), .init(color: .css(0x220d21), location: 0.7)]
        case .infant: return [.init(color: .css(0x125ba1), location: 0), .init(color: .css(0x071e3b), location: 1)]
        case .normal: return [.init(color: .css(0x153c66), location: 0), .init(color: .css(0x06162c), location: 0.65)]
        }
    }

    private var border: Color {
        if confirmed { return .css(0x45d8b0) }
        switch tile.kind {
        case .low: return .css(0xff6578)
        case .infant: return .css(0x59b6ff)
        case .normal: return .css(0x2b86da)
        }
    }

    private var inner: (Color, CGFloat, CGFloat) {
        if confirmed { return (.css(0x4cf4b8, 0x3b / 255), 14, 2) }
        if tile.kind == .low { return (.css(0xff385f, 0x40 / 255), 16, 0) }
        return (.css(0x4bb7ff, 0x35 / 255), 12, 2)
    }

    private var outer: (Color, CGFloat) {
        if confirmed { return (.css(0x22c997, 0x36 / 255), 13) }
        if tile.kind == .low { return (.css(0xff315d, 0x35 / 255), 13) }
        return (.css(0x0077ff, 0x15 / 255), 10)
    }

    var body: some View {
        let radius: CGFloat = narrow ? 13 : 17
        Button(action: action) {
            VStack(spacing: 0) {
                Text(tile.label)
                    .font(BoxLook.arial(narrow ? 11 : 12, bold: true))
                    .foregroundColor(confirmed ? .css(0xb9f5df) : .css(0xafcdf5))
                    .lineLimit(1)
                    .fixedSize()
                Text(tile.count)
                    .font(BoxLook.arial(32, bold: true))
                    .foregroundColor(confirmed ? .css(0xeffff9) : BoxLook.text)
                    .shadow(color: confirmed ? .css(0x58efbf, 0x4d / 255) : .css(0xc8e3ff, 0x35 / 255), radius: confirmed ? 6 : 5, y: 2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 4)
                    .padding(.bottom, 2)
                if tile.absent.count > 2 {
                    BoxAbsenceCount(count: tile.absent.count)
                        .padding(.top, 9 - 2)
                } else if !tile.absent.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(tile.absent, id: \.self) { bn in
                            Text(boxPad(bn))
                                .font(BoxLook.arial(10))
                                .foregroundColor(.css(0xf7eaf0))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.vertical, 3)
                                .padding(.horizontal, 7)
                                .background(Capsule().fill(BoxLook.gradient(145, [.init(color: .css(0x481b30), location: 0),
                                                                                  .init(color: .css(0x291226), location: 1)])))
                                .overlay(Capsule().strokeBorder(Color.css(0xff526e)))
                                .shadow(color: .css(0xff315d, 0x2b / 255), radius: 3.5)
                        }
                    }
                    .padding(.top, 9 - 2)
                }
            }
            .padding(.top, 13)
            .padding(.bottom, 12)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .top)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(BoxLook.gradient(145, stops)))
            .overlay(BoxInsetGlow(radius: radius, color: inner.0, blur: inner.1, y: inner.2))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: outer.0, radius: outer.1 / 2)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(pending)
        .opacity(pending ? 0.5 : 1)
        .accessibilityLabel("\(tile.label): \(tile.count) passes")
        .accessibilityAddTraits(confirmed ? .isSelected : [])
    }
}

/// Lays children out in rows that wrap (CSS flex-wrap).
private struct BoxFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
