import AVFoundation
import SwiftUI
import UIKit

// Request (home page, only in the app): Seat Request. Scan the boarding pass, choose or type a seat, and
// Flight Control decides in the Windows client. Only the BN and the seat are read from the boarding
// pass: the passenger's name is never kept, shown or sent. The server (seatRequests.js) keeps every
// request, so closing the page loses nothing; all of them are in Report, under More > S-REQ.

// MARK: - Data

/// What the boarding pass says, without the name.
struct SeatPass: Equatable {
    /// One seat map for all four.
    static let flights = ["MU586", "MU9586", "MU578", "MU9578"]

    let flight: String
    let date: String
    let bn: String
    let seat: String

    /// The fixed fields of a boarding pass barcode: MU 0586 001Y040C0128 (flight, day of the year, class, seat, BN).
    init?(barcode: String, now: Date = Date()) {
        let text = barcode as NSString
        guard let regex = try? NSRegularExpression(pattern: "MU\\s*0*(\\d{3,4})[A-Z]?\\s*(\\d{3})[A-Z](\\d{3}[A-Z])(\\d{4})"),
              let match = regex.firstMatch(in: barcode, range: NSRange(location: 0, length: text.length)),
              let day = Int(text.substring(with: match.range(at: 2))), (1...366).contains(day),
              let number = Int(text.substring(with: match.range(at: 4))), number > 0,
              let date = Self.date(day: day, now: now) else { return nil }
        flight = "MU" + text.substring(with: match.range(at: 1))
        self.date = date
        seat = Self.seat(text.substring(with: match.range(at: 3)))
        bn = String(format: "%03d", number)
    }

    init(_ request: SeatRequest) {
        flight = request.flight
        date = request.date
        bn = request.bn
        seat = request.from
    }

    /// The day of the year, in the year that is nearest to today in Los Angeles.
    private static func date(day: Int, now: Date) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let year = calendar.component(.year, from: now)
        let days = [year - 1, year, year + 1].compactMap { calendar.date(from: DateComponents(year: $0, month: 1, day: day, hour: 12)) }
        guard let nearest = days.min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: nearest)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "061f" → "61F"; empty when the text is not a seat.
    static func seat(_ text: String) -> String {
        let value = text.uppercased().filter { !$0.isWhitespace }
        guard value.range(of: "^0*[1-9][0-9]{0,2}[A-Z]$", options: .regularExpression) != nil else { return "" }
        return String(value.drop { $0 == "0" })
    }

    /// "31hgfd" → "31DFGH": seats of one row for a party, in one request (LAKE). Empty when the text is not that.
    static func group(_ text: String) -> String {
        let value = text.uppercased().filter { !$0.isWhitespace }
        guard value.range(of: "^0*[1-9][0-9]{0,2}[A-Z]{1,12}$", options: .regularExpression) != nil else { return "" }
        let row = value.drop { $0 == "0" }.prefix { $0.isNumber }
        return String(row) + String(Set(value.filter { $0.isLetter }).sorted())
    }

    /// "31DFGH" → 31D, 31F, 31G, 31H.
    static func seats(_ group: String) -> [String] {
        let row = group.prefix { $0.isNumber }
        return group.dropFirst(row.count).map { "\(row)\($0)" }
    }
}

/// A passenger asks only for seats of the own cabin (LAKE): rows 1-2, 6-20, and 31-44 with 61-74.
enum SeatCabin: String {
    case first = "First Class", business = "Business Class", economy = "Economy Class"

    init?(seat: String) {
        switch Int(seat.prefix { $0.isNumber }) ?? 0 {
        case 1...2: self = .first
        case 6...20: self = .business
        case 31...44, 61...74: self = .economy
        default: return nil
        }
    }
}

enum SeatTag: String, CaseIterable, Identifiable {
    case pay = "PAY", platinum = "PLATINUM"
    var id: String { rawValue }
    var title: String { self == .pay ? "PAY" : "Platinum" }
}

struct SeatRequest: Identifiable, Equatable {
    let id, flight, date, bn, from, to, wish, tag, status, seat, offer: String
    /// Flight Control offers another seat and waits for the answer. The status is still "pending" then.
    let offered: Bool
    let offerId: Int

    init?(_ raw: [String: Any]) {
        func text(_ key: String) -> String { raw[key] as? String ?? "" }
        id = text("id")
        flight = text("flight")
        date = text("date")
        bn = text("bn")
        from = text("from")
        to = text("to")
        wish = text("wish")
        tag = text("tag")
        status = text("status")
        seat = text("seat")
        offer = text("offer")
        offered = status == "pending" && text("offerState") == "open" && !offer.isEmpty
        offerId = raw["offerId"] as? Int ?? 0
        if id.isEmpty || status.isEmpty { return nil }
    }

    /// The seat that was given or is offered, else the one asked for, or the words of an old request ("Window").
    var target: String { offered ? offer : !seat.isEmpty ? seat : !to.isEmpty ? to : wish }
}

/// Profile photos by sign-in id, for this page and S-REQ. The server sends a photo once.
@MainActor
final class SeatPhotos: ObservableObject {
    static let shared = SeatPhotos()
    @Published private var images: [String: UIImage] = [:]
    private var seen: Set<String> = []

    var known: String { seen.sorted().joined(separator: ",") }

    func image(_ uid: String) -> UIImage? { images[uid] }

    func add(_ photos: [String: String]) {
        for (uid, value) in photos {
            seen.insert(uid)
            guard let comma = value.firstIndex(of: ","), let data = Data(base64Encoded: String(value[value.index(after: comma)...])),
                  let image = UIImage(data: data) else { continue }
            images[uid] = image
        }
    }
}

// MARK: - Model

@MainActor
private final class SeatRequestModel: ObservableObject {
    enum Step: Equatable { case scan, seats, result }

    /// The seats on the page (the server opens these by default, First Class not); any other seat is typed.
    static let first: [(Int, String)] = [(1, "AL"), (2, "ADHL")]
    static let business: [(Int, String)] = [(6, "ADHL"), (7, "ADHL"), (8, "ADHL")]
    static let economy: [(Int, String)] = [(31, "DFGH"), (32, "ABCJKL"), (61, "ABCDFGHJKL")]
    private static let shown = Set((first + business + economy).flatMap { row, letters in letters.map { "\(row)\($0)" } })

    @Published private(set) var step = Step.scan
    @Published private(set) var pass: SeatPass?
    @Published var tag: SeatTag?
    @Published private(set) var text = ""
    @Published private(set) var open: Set<String> = []
    /// Seat → who asked for it.
    @Published private(set) var requested: [String: String] = [:]
    @Published private(set) var loaded = false
    @Published private(set) var request: SeatRequest?
    @Published private(set) var mine: [SeatRequest] = []
    @Published private(set) var sending = false
    @Published private(set) var scanNote: String?
    @Published private(set) var cameraNote: String?
    @Published var error: String?

    let camera = BoardingCamera()
    /// The waiting request that the next one takes the place of.
    private var replacing: SeatRequest?
    /// The same id when the same request is sent again after a lost answer, so that it is saved once.
    private var draft: (key: String, id: String)?
    private var opening: String?

    var subtitle: String {
        let flight = pass?.flight ?? NativeSession.flightNo.flatMap { SeatPass.flights.contains($0) ? $0 : nil } ?? "MU586"
        return flight + " · Boeing 777-300ER"
    }
    /// One seat, or several of one row ("31DFGH").
    var chosen: String { SeatPass.group(text) }

    enum Note: Equatable { case none, ok(String), bad(String) }
    /// What the typed seat is. A chosen green seat of the page needs no words.
    var note: Note {
        let seats = SeatPass.seats(chosen)
        guard loaded, !seats.isEmpty else { return .none }
        for seat in seats {
            if let own = pass.flatMap({ SeatCabin(seat: $0.seat) }), let cabin = SeatCabin(seat: seat), cabin != own {
                return .bad("Seat \(seat) is in \(cabin.rawValue). Only \(own.rawValue) seats can be requested")
            }
            if seat == pass?.seat { return .bad("Seat \(seat) is the current seat") }
            if requested[seat] != nil { return .bad("Seat \(seat) is already requested") }
            if !open.contains(seat) { return .bad("Seat \(seat) is closed and cannot be requested") }
        }
        if seats.count > 1 { return .ok("\(seats.count) seats can be requested: \(seats.joined(separator: ", "))") }
        return Self.shown.contains(seats[0]) ? .none : .ok("Seat \(seats[0]) can be requested")
    }
    /// Whether the page shows this cabin: the passenger's own. A current seat that is not on the map hides none.
    func shows(_ cabin: SeatCabin) -> Bool {
        guard let own = pass.flatMap({ SeatCabin(seat: $0.seat) }) else { return true }
        return own == cabin
    }
    var canSend: Bool {
        if case .bad = note { return false }
        return loaded && !sending && !chosen.isEmpty
    }

    // MARK: Scan

    func startCamera() async {
        camera.onCode = { [weak self] in self?.scanned($0) }
        do {
            try await camera.start()
            cameraNote = nil
        } catch {
            cameraNote = error.localizedDescription
        }
    }

    private func scanned(_ code: String) {
        guard step == .scan, WebNavigator.shared.nativePath == "/app-seat.html" else { return }
        guard let pass = SeatPass(barcode: code) else {
            scanNote = "This barcode has no seat. Scan the passenger's boarding pass."
            return
        }
        guard SeatPass.flights.contains(pass.flight) else {
            scanNote = "\(pass.flight): seat requests are not set up for this flight."
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        choose(pass)
    }

    private func choose(_ next: SeatPass, tag: SeatTag? = nil, replacing old: SeatRequest? = nil) {
        camera.stop()
        pass = next
        self.tag = tag
        replacing = old
        text = ""
        open = []
        requested = [:]
        loaded = false
        scanNote = nil
        step = .seats
    }

    func toScan() {
        step = .scan
        pass = nil
        request = nil
        replacing = nil
        scanNote = nil
    }

    /// The arrow at the top: from the seats back to the waiting request they would change, else to the scan page.
    func back() {
        if step == .seats, let old = replacing { show(old) } else { toScan() }
    }

    // MARK: Seats

    /// Only a seat number (LAKE): up to three digits, then its letter, or several for a party (31DFGH). Anything else typed disappears again.
    func type(_ value: String) {
        var seat = ""
        for character in value.uppercased() {
            let hasLetter = seat.last?.isLetter ?? false
            if !hasLetter, seat.count < 3, ("0"..."9").contains(character) { seat.append(character) }
            if !seat.isEmpty, seat.count < 15, ("A"..."Z").contains(character), !seat.contains(character) { seat.append(character) }
        }
        text = value
        // The field takes a shortened text only as a change of its own.
        if seat != value { Task { if text == value { text = seat } } }
    }

    func tap(_ seat: String) { text = chosen == seat ? "" : seat }

    func loadSeats() async {
        guard let pass = pass else { return }
        let photos = SeatPhotos.shared
        do {
            let path = "/seat-requests?flight=\(pass.flight)&date=\(pass.date)&known=\(photos.known)"
            let data = try await NativeAPI.request(path, timeout: 20).check("The seats could not be loaded.").object
            guard step == .seats, self.pass == pass else { return }
            photos.add(data["photos"] as? [String: String] ?? [:])
            open = Set(data["open"] as? [String] ?? [])
            let rows = data["requested"] as? [[String: Any]] ?? []
            requested = Dictionary(rows.map { ($0["seat"] as? String ?? "", $0["uid"] as? String ?? "") }, uniquingKeysWith: { a, _ in a })
            loaded = true
        } catch {
            // Once the seats are there, a missed refresh is tried again in a few seconds.
            if !loaded { fail(error) }
        }
    }

    func send() async {
        guard canSend, let pass = pass else { return }
        sending = true
        defer { sending = false }
        let wanted = chosen
        let key = [pass.flight, pass.date, pass.bn, wanted, tag?.rawValue ?? "", replacing?.id ?? ""].joined(separator: "|")
        let id = draft?.key == key ? draft?.id ?? "" : UUID().uuidString.lowercased()
        draft = (key, id)
        var body: [String: Any] = ["id": id, "flight": pass.flight, "date": pass.date, "bn": pass.bn, "from": pass.seat,
                                   "request": wanted, "tag": tag?.rawValue ?? ""]
        if let old = replacing { body["replaces"] = old.id }
        do {
            let data = try await NativeAPI.request("/seat-requests", method: "POST", json: body, timeout: 30).check("The request could not be sent.").object
            draft = nil
            if let saved = SeatRequest(data) { show(saved) } else { toScan() }
        } catch {
            fail(error)
            await loadSeats()
        }
    }

    // MARK: Waiting and result

    func show(_ next: SeatRequest) {
        camera.stop()
        request = next
        pass = SeatPass(next)
        replacing = nil
        step = .result
    }

    /// From a tapped notification.
    func open(id: String?) async {
        guard let id = id, id.range(of: "^[a-f0-9-]{36}$", options: .regularExpression) != nil, request?.id != id, opening != id else { return }
        opening = id
        defer { opening = nil }
        do {
            let data = try await NativeAPI.request("/seat-requests/\(id)", timeout: 20).check("The request could not be loaded.").object
            if let found = SeatRequest(data) { show(found) }
        } catch {
            fail(error)
        }
    }

    func loadRequest() async {
        guard let id = request?.id, let response = try? await NativeAPI.request("/seat-requests/\(id)", timeout: 20), response.ok,
              let next = SeatRequest(response.object), step == .result, request?.id == id, next != request else { return }
        request = next
        if next.offered || ["approved", "rejected"].contains(next.status) {
            UINotificationFeedbackGenerator().notificationOccurred(next.status == "approved" ? .success : .warning)
        }
    }

    /// Accept gives the seat at once; Decline closes the request and goes back to the seats for the same passenger.
    func answer(accept: Bool) async {
        guard let asked = request, asked.offered, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            let data = try await NativeAPI.request("/seat-requests/\(asked.id)/offer", method: "POST", json: ["accept": accept, "offerId": asked.offerId], timeout: 30)
                .check("The answer could not be sent.").object
            guard let next = SeatRequest(data), step == .result, request?.id == asked.id else { return }
            request = next
            if accept { UINotificationFeedbackGenerator().notificationOccurred(.success) } else { chooseAnother() }
        } catch {
            fail(error)
            // The offer may have been withdrawn a moment earlier.
            await loadRequest()
        }
    }

    func cancel() async {
        guard let id = request?.id, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            try await NativeAPI.request("/seat-requests/\(id)/cancel", method: "POST", json: [String: Any](), timeout: 30).check("The request could not be cancelled.")
            toScan()
        } catch {
            fail(error)
            // It may have been decided a moment earlier.
            await loadRequest()
        }
    }

    /// Another seat for the same passenger. A waiting request stays valid until the new one is sent.
    func chooseAnother() {
        guard let request = request else { return }
        choose(SeatPass(request), tag: SeatTag(rawValue: request.tag), replacing: request.status == "pending" ? request : nil)
    }

    func loadMine() async {
        guard let response = try? await NativeAPI.request("/seat-requests/mine", timeout: 20), response.ok else { return }
        mine = (response.object["rows"] as? [[String: Any]] ?? []).compactMap { SeatRequest($0) }
            .filter { ["pending", "approved", "rejected"].contains($0.status) }
    }

    private func fail(_ problem: Error) {
        if case NativeAPI.Failure.signedOut = problem {
            WebNavigator.shared.nativeSignedOutLocally()
        } else {
            error = problem.localizedDescription
        }
    }

    /// Keeps the open page fresh until it is left.
    func refresh() async {
        while !Task.isCancelled {
            switch step {
            case .scan: await loadMine()
            case .seats: await loadSeats()
            case .result: if request?.status == "pending" { await loadRequest() }
            }
            try? await Task.sleep(nanoseconds: step == .scan ? 8_000_000_000 : 4_000_000_000)
        }
    }
}

// MARK: - Look

enum SeatStyle {
    static let ink = Color.css(0x0d1a4a)
    static let muted = Color.css(0x67739a)
    static let blue = Color.css(0x1767c4)
    static let green = Color.css(0x12894b)
    static let red = Color.css(0xd3263b)
    static let amber = Color.css(0xa86400)

    static func color(_ status: String) -> Color {
        switch status {
        case "approved": return green
        case "rejected": return red
        case "pending": return blue
        default: return muted
        }
    }
}

/// A cut gem, for Platinum.
private struct GemShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 12) * s, y: rect.midY + (y - 12) * s) }
        var path = Path()
        path.addLines([p(7, 4), p(17, 4), p(21.5, 10), p(12, 20.5), p(2.5, 10)])
        path.closeSubpath()
        path.move(to: p(2.5, 10))
        path.addLine(to: p(21.5, 10))
        path.addLines([p(12, 20.5), p(8.5, 10), p(12, 4), p(15.5, 10)])
        path.closeSubpath()
        return path
    }
}

/// An aircraft seat, drawn on the tile of S-REQ. Its parts touch but do not overlap (even-odd fill).
struct SeatGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 12) * s, y: rect.midY + (y - 12) * s) }
        var path = Path()
        let parts: [[(CGFloat, CGFloat)]] = [
            [(8.2, 3.5), (13.6, 3.5), (15.4, 13.6), (10, 13.6)],
            [(4.8, 7.6), (7, 7.6), (8.6, 15.2), (19, 15.2), (19, 17.6), (6.7, 17.6)],
            [(8.6, 17.6), (10.6, 17.6), (10.6, 21), (8.6, 21)],
            [(16, 17.6), (18, 17.6), (18, 21), (16, 21)]
        ]
        for part in parts {
            path.addLines(part.map { p($0.0, $0.1) })
            path.closeSubpath()
        }
        return path
    }
}

struct SeatTagIcon: View {
    let tag: SeatTag
    var size: CGFloat = 18

    var body: some View {
        switch tag {
        case .pay: Image(systemName: "creditcard").font(.system(size: size * 0.82, weight: .semibold))
        case .platinum: GemShape().stroke(style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round)).frame(width: size, height: size)
        }
    }
}

/// PAY or Platinum as a small label; nothing when neither was chosen.
struct SeatTagBadge: View {
    let value: String
    var size: CGFloat = 12

    var body: some View {
        if let tag = SeatTag(rawValue: value) {
            let pay = tag == .pay
            HStack(spacing: 5) {
                SeatTagIcon(tag: tag, size: size * 1.2)
                Text(tag.title).font(.system(size: size, weight: .bold)).lineLimit(1)
            }
            .foregroundColor(.css(pay ? 0xa86400 : 0x1a55b8))
            .padding(.horizontal, size * 0.8)
            .frame(height: size * 2)
            .background(Capsule().fill(Color.css(pay ? 0xfff3dc : 0xe3eeff)))
            .overlay(Capsule().strokeBorder(Color.css(pay ? 0xf0c777 : 0xa9c8f7)))
            .fixedSize()
        }
    }
}

/// A person's profile photo, cut to the frame it is given.
struct SeatPhoto: View {
    let uid: String
    @ObservedObject private var photos = SeatPhotos.shared

    var body: some View {
        Color.css(0xdbe7fa).overlay(alignment: .top) {
            if let image = photos.image(uid) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill").resizable().scaledToFit().padding(5).foregroundColor(.css(0x7f97c4))
            }
        }
        .clipped()
    }
}

private struct SeatCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LinearGradient(colors: [.css(0xf5f8ff), .css(0xecf2fe)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .css(0x6f8fd0, 0.15), radius: 6, x: 0, y: 3))
            .overlay(shape.strokeBorder(Color.white.opacity(0.75)))
    }
}

private struct SeatButton: View {
    let title: String
    var main = true
    var ink = SeatStyle.ink
    var enabled = true
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Button(action: action) {
            Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(main ? .white : ink)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(shape.fill(LinearGradient(colors: !main ? [.white, .css(0xf0f5ff)] : enabled ? [.css(0x318bff), .css(0x0650d4)] : [.css(0xc3cde0), .css(0xc3cde0)],
                                                      startPoint: .top, endPoint: .bottom))
                    .shadow(color: .css(0x0650d4, main && enabled ? 0.33 : 0.1), radius: 6, x: 0, y: 4))
                .overlay(shape.strokeBorder(Color.css(0xd2ddf2, main ? 0 : 1)))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

// MARK: - Page

struct NativeSeatRequestView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = SeatRequestModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var typing: Bool
    @State private var cancelling = false
    @State private var declining = false

    var body: some View {
        VStack(spacing: 0) {
            header
            switch model.step {
            case .scan: scanPage
            case .seats: seatsPage
            case .result: resultPage
            }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LinearGradient(colors: [.css(0xe6edfd), .css(0xdde8fb)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .onAppear { nav.setPageHidesTabs(true) }
        .onDisappear {
            model.camera.stop()
            nav.setPageHidesTabs(false)
        }
        .task(id: Watch(step: model.step, active: scenePhase == .active)) {
            guard scenePhase == .active else {
                model.camera.stop()
                return
            }
            if model.step == .scan { Task { await model.startCamera() } }
            await model.refresh()
        }
        .task(id: nav.nativeQuery["request"]) {
            nav.setPageHidesTabs(true)
            await model.open(id: nav.nativeQuery["request"])
        }
        .alert("Seat Request", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
        .confirmationDialog("Cancel this request?", isPresented: $cancelling, titleVisibility: .visible) {
            Button("Cancel Request", role: .destructive) { Task { await model.cancel() } }
            Button("Keep", role: .cancel) {}
        }
        .confirmationDialog("Decline \(model.request?.target ?? "")?", isPresented: $declining, titleVisibility: .visible) {
            Button("Decline", role: .destructive) { Task { await model.answer(accept: false) } }
            Button("Back", role: .cancel) {}
        }
    }

    private struct Watch: Equatable {
        let step: SeatRequestModel.Step
        let active: Bool
    }

    private var header: some View {
        let centered = model.step == .result
        return HStack(spacing: 4) {
            Button {
                typing = false
                if model.step == .scan { nav.load(path: "/flights.html") } else { model.back() }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 21, weight: .medium)).foregroundColor(.css(0x131f4d))
                    .frame(width: 44, height: 50).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            VStack(alignment: centered ? .center : .leading, spacing: 2) {
                Text(model.step == .scan ? "Scan Boarding Pass" : "Seat Request")
                    .font(.system(size: 25, weight: .heavy)).foregroundColor(SeatStyle.ink).lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Text(model.subtitle).font(.system(size: 13.5, weight: .medium)).foregroundColor(SeatStyle.muted)
            }
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            if centered { Color.clear.frame(width: 44, height: 1) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    // MARK: 1. Scan

    private var scanPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                SeatCard {
                    VStack(spacing: 14) {
                        HStack(spacing: 9) {
                            Circle().fill(model.cameraNote == nil ? Color.css(0x1377f5) : SeatStyle.red).frame(width: 11, height: 11)
                            Text(model.cameraNote == nil ? "Ready to scan" : "Camera is off")
                                .font(.system(size: 15, weight: .semibold)).foregroundColor(.css(0x4b5a80))
                        }
                        cameraBox
                        Text(model.scanNote ?? "Align the boarding pass barcode within the frame.")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(model.scanNote == nil ? .css(0x5e6885) : SeatStyle.red)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 12)
                    }
                    .padding(.vertical, 16)
                    .padding(.horizontal, 7)
                }
                if !model.mine.isEmpty {
                    Text("My Requests").font(.system(size: 15, weight: .heavy)).foregroundColor(SeatStyle.ink)
                        .padding(.leading, 8).padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(model.mine) { requestRow($0) }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 24)
        }
    }

    private var cameraBox: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return BoardingCameraPreview(session: model.camera.session)
            .background(Color.css(0x101a33))
            .frame(maxWidth: .infinity)
            .frame(height: 380)
            .overlay {
                if let note = model.cameraNote {
                    Text(note).font(.system(size: 15, weight: .semibold)).foregroundColor(.white).multilineTextAlignment(.center).padding(24)
                } else {
                    SeatFrameCorners().stroke(Color.css(0x1f83ff), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .frame(height: 130).padding(.horizontal, 26)
                }
            }
            .clipShape(shape)
            .accessibilityLabel("Camera")
    }

    private func requestRow(_ row: SeatRequest) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let title = row.offered ? "Offer" : row.status == "pending" ? "Waiting" : row.status == "approved" ? "Approved" : "Not available"
        let color = row.offered ? SeatStyle.amber : SeatStyle.color(row.status)
        return Button { model.show(row) } label: {
            HStack(spacing: 12) {
                Text("BN " + row.bn).foregroundColor(SeatStyle.ink)
                Text(row.from + " → " + row.target).foregroundColor(.css(0x2f5db0))
                Spacer(minLength: 0)
                Text(title).font(.system(size: 12, weight: .bold)).foregroundColor(color)
                    .padding(.horizontal, 11).frame(height: 24)
                    .background(Capsule().fill(color.opacity(0.11)))
                    .fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundColor(.css(0x8d99b8))
            }
            .font(.system(size: 14.5, weight: .bold)).lineLimit(1)
            .padding(.horizontal, 15)
            .frame(minHeight: 52)
            .background(shape.fill(Color.css(0xfafcff)).shadow(color: .css(0x6f8fd0, 0.19), radius: 5, x: 0, y: 2))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: 2. Seats

    private var seatsPage: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    passCard
                    SeatCard { textBox.padding(.horizontal, 12).padding(.vertical, 10) }
                    noteLine
                    legend
                    if model.shows(.first) { SeatCard { cabin(.first, SeatRequestModel.first, groups: ["A", "DH", "L"]) } }
                    if model.shows(.business) { SeatCard { cabin(.business, SeatRequestModel.business, groups: ["A", "DH", "L"]) } }
                    if model.shows(.economy) { SeatCard { cabin(.economy, SeatRequestModel.economy, groups: ["ABC", "DFGH", "JKL"]) } }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            SeatButton(title: model.sending ? "Sending…" : model.chosen.isEmpty || !model.canSend ? "Send Request" : "Send Request (\(model.chosen))",
                       enabled: model.canSend) {
                typing = false
                Task { await model.send() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    private func field(_ title: String, _ value: String, size: CGFloat = 23) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundColor(.css(0x67718f)).lineLimit(1)
            Text(value).font(.system(size: size, weight: .bold)).foregroundColor(SeatStyle.ink).lineLimit(1).minimumScaleFactor(0.45)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var passCard: some View {
        SeatCard {
            VStack(spacing: 11) {
                HStack(spacing: 20) {
                    field("BN", model.pass?.bn ?? "")
                    Rectangle().fill(Color.css(0xb9c3dd)).frame(width: 1, height: 44)
                    field("CURRENT SEAT", model.pass?.seat ?? "")
                }
                .padding(.horizontal, 8)
                HStack(spacing: 9) { ForEach(SeatTag.allCases) { tagButton($0) } }
            }
            .padding(12)
        }
    }

    /// Optional, one of the two at most; a second tap clears it.
    private func tagButton(_ tag: SeatTag) -> some View {
        let on = model.tag == tag, shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button { model.tag = on ? nil : tag } label: {
            HStack(spacing: 8) {
                SeatTagIcon(tag: tag).foregroundColor(on ? .white : .css(0x3d82ee))
                Text(tag.title).font(.system(size: 14, weight: .bold)).foregroundColor(on ? .white : .css(0x2b4377))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(alignment: .trailing) {
                if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Color.css(0x0b5fe0), Color.white).padding(.trailing, 10) }
            }
            .background(shape.fill(LinearGradient(colors: on ? [.css(0x56a6ff), .css(0x1464e4)] : [.white, .css(0xf0f5ff)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .css(on ? 0x1464e4 : 0x6f8fd0, on ? 0.3 : 0.18), radius: 4, x: 0, y: 2))
            .overlay(shape.strokeBorder(Color.css(0xd2ddf2, on ? 0 : 1)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var textBox: some View {
        let edge: Color
        switch model.note {
        case .none: edge = .css(0xc2cadc)
        case .ok: edge = .css(0x15a75f)
        case .bad: edge = .css(0xe5384c)
        }
        return HStack {
            TextField("Enter seat number...", text: Binding(get: { model.text }, set: { model.type($0) }))
                .font(.system(size: 16, weight: model.text.isEmpty ? .regular : .bold))
                .foregroundColor(SeatStyle.ink)
                .keyboardType(.asciiCapable)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .submitLabel(.done)
                .focused($typing)
            if model.text.isEmpty {
                Image(systemName: "pencil").font(.system(size: 18, weight: .medium)).foregroundColor(.css(0x4b5675)).accessibilityHidden(true)
            } else {
                Button { model.type("") } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundColor(.css(0x9aa6c0)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.css(0xf9fbff)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(edge, lineWidth: model.note == .none ? 1.2 : 1.8))
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
    }

    @ViewBuilder private var noteLine: some View {
        switch model.note {
        case .none: EmptyView()
        case .ok(let text): noteText(text, symbol: "checkmark", color: .css(0x0f8a4d))
        case .bad(let text): noteText(text, symbol: "xmark", color: SeatStyle.red)
        }
    }

    private func noteText(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .heavy))
            Text(text).font(.system(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(color)
        .padding(.horizontal, 14)
    }

    private var legend: some View {
        HStack(spacing: 20) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5).fill(Self.openFill).frame(width: 17, height: 17)
                Text("Available")
            }
            HStack(spacing: 6) {
                SeatPhoto(uid: model.requested.values.first ?? NativeAuth.shared.uid ?? "").frame(width: 17, height: 17).clipShape(RoundedRectangle(cornerRadius: 5))
                Text("Requested")
            }
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5).fill(Color.css(0xdde3ef)).frame(width: 17, height: 17)
                Text("Closed")
            }
            Spacer(minLength: 0)
            if !model.loaded { ProgressView() }
        }
        .font(.system(size: 12.5, weight: .semibold)).foregroundColor(.css(0x465275))
        .padding(.horizontal, 14)
    }

    /// Light green with dark green letters (LAKE).
    private static let openFill = LinearGradient(colors: [.css(0xd9f8e7), .css(0xb4ebcc)], startPoint: .top, endPoint: .bottom)

    private func cabin(_ kind: SeatCabin, _ rows: [(Int, String)], groups: [String]) -> some View {
        let wide = groups[0].count == 1
        return VStack(alignment: .leading, spacing: 8) {
            Text(kind.rawValue).font(.system(size: 19, weight: .heavy)).foregroundColor(SeatStyle.ink).padding(.leading, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows, id: \.0) { row, letters in
                HStack(spacing: wide ? 4 : 2.5) {
                    ForEach(groups.indices, id: \.self) { index in
                        if index > 0 { aisle(wide) }
                        ForEach(groups[index].map(String.init), id: \.self) { letter in
                            if letters.contains(letter) { seat("\(row)\(letter)", wide: wide) } else { Color.clear.frame(maxWidth: wide ? 58 : .infinity).frame(height: 38) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
    }

    private func aisle(_ wide: Bool) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0.6, y: 0))
            path.addLine(to: CGPoint(x: 0.6, y: 38))
        }
        .stroke(Color.css(0xa9b4d2), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
        .frame(width: 1.2, height: 38)
        .padding(.horizontal, wide ? 14 : 3)
        .accessibilityHidden(true)
    }

    private func seat(_ name: String, wide: Bool) -> some View {
        let chosen = SeatPass.seats(model.chosen)
        let holder = model.requested[name], isOpen = model.open.contains(name), isChosen = chosen.contains(name) && isOpen && holder == nil
        let shape = RoundedRectangle(cornerRadius: wide ? 9 : 8, style: .continuous)
        return Button { model.tap(name) } label: {
            ZStack(alignment: .bottom) {
                if let holder = holder {
                    SeatPhoto(uid: holder)
                    Text(name).font(.system(size: 9.5, weight: .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 12).background(Color.css(0x0d1a4a, 0.85))
                } else {
                    if isChosen { Color.css(0xcfe4ff) } else if isOpen { Self.openFill } else { Color.css(0xdde3ef) }
                    Text(name).font(.system(size: wide ? 15 : 11, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundColor(isChosen ? .css(0x0b3f9c) : isOpen ? .css(0x0b6b3d) : .css(0x8d98b3))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: wide ? 58 : .infinity)
            .frame(height: wide ? 42 : 40)
            .clipShape(shape)
            .overlay {
                if holder != nil { shape.strokeBorder(Color.css(0xf2a51c), lineWidth: 1.5) } else if isChosen { shape.strokeBorder(Color.css(0x1377f5), lineWidth: 2) } else if isOpen { shape.strokeBorder(Color.css(0x86d4aa), lineWidth: 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(holder != nil || !isOpen || name == model.pass?.seat)
        .accessibilityLabel(name + (holder != nil ? ", requested" : isOpen ? ", available" : ", closed"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: 3. Waiting and result

    @ViewBuilder private var resultPage: some View {
        if let request = model.request {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    orb(request).frame(maxWidth: 300).padding(.top, 20)
                    Text(words(request)).font(.system(size: 15, weight: .medium)).foregroundColor(.css(0x4b5a80)).multilineTextAlignment(.center)
                    resultCard(request)
                    buttons(request)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 24)
            }
        }
    }

    private func words(_ request: SeatRequest) -> String {
        if request.offered { return SeatPass.seats(request.target).count > 1 ? "Flight Control offers other seats" : "Flight Control offers another seat" }
        switch request.status {
        case "pending": return "Awaiting Flight Control approval"
        case "approved": return "Flight Control approved your request"
        case "rejected": return SeatPass.seats(request.target).count > 1 ? "These seats are not available" : "This seat is not available"
        case "changed": return "This request was changed to another seat"
        case "declined": return "You declined the offered seat"
        default: return "This request was cancelled"
        }
    }

    /// WAITING and NOT AVAILABLE are words in the picture; an approval shows the approved seat under the check, an
    /// offer the word Offer above the offered seat (LAKE).
    private func orb(_ request: SeatRequest) -> some View {
        let status = request.status, offered = request.offered, waiting = status == "pending" && !offered
        return Image(offered ? "SeatOffer" : waiting ? "SeatWaiting" : status == "approved" ? "SeatApproved" : "SeatNotAvailable")
            .resizable().scaledToFit()
            .overlay {
                // The bright arc of LAKE's WAITING picture, one turn in 2.4 seconds.
                if waiting {
                    GeometryReader { proxy in
                        let size = min(proxy.size.width, proxy.size.height)
                        TimelineView(.animation(paused: reduceMotion)) { time in
                            let turn = reduceMotion ? 0 : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 * 360
                            Circle().trim(from: 0, to: 0.207)
                                .stroke(LinearGradient(colors: [.css(0x41f4ff), .css(0x006bed)], startPoint: .bottomLeading, endPoint: .topTrailing),
                                        style: StrokeStyle(lineWidth: size * 10 / 512, lineCap: .round))
                                .frame(width: size * 470 / 512, height: size * 470 / 512)
                                .rotationEffect(.degrees(turn - 90))
                                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        }
                    }
                }
            }
            .overlay {
                if status == "approved" || offered {
                    GeometryReader { proxy in
                        let size = min(proxy.size.width, proxy.size.height)
                        if offered { orbText("Offer", 72, size).position(x: proxy.size.width / 2, y: proxy.size.height / 2 - size * 56 / 512) }
                        orbText(request.target, 96, size).position(x: proxy.size.width / 2, y: proxy.size.height / 2 + size * 61 / 512)
                    }
                }
            }
            .accessibilityHidden(true)
    }

    /// Sizes are those of LAKE's pictures, 512 wide.
    private func orbText(_ text: String, _ points: CGFloat, _ size: CGFloat) -> some View {
        Text(text).font(.system(size: size * points / 512, weight: .bold)).foregroundColor(.white)
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: size * 0.74)
    }

    private func resultCard(_ request: SeatRequest) -> some View {
        SeatCard {
            VStack(spacing: 12) {
                HStack {
                    field("BN", request.bn)
                    SeatTagBadge(value: request.tag, size: 13)
                }
                Rectangle().fill(Color.css(0xc9d3e8)).frame(height: 1)
                HStack(spacing: 14) {
                    field("CURRENT SEAT", request.from, size: 32)
                    Image("SeatArrow").resizable().frame(width: 34, height: 34).padding(.top, 14).accessibilityHidden(true)
                    field((request.offered ? "OFFERED SEAT" : request.status == "approved" ? "APPROVED SEAT" : "REQUESTED SEAT") + (SeatPass.seats(request.target).count > 1 ? "S" : ""), request.target, size: 32)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func buttons(_ request: SeatRequest) -> some View {
        HStack(spacing: 10) {
            if request.offered {
                SeatButton(title: "Decline", main: false, ink: SeatStyle.red, enabled: !model.sending) { declining = true }
                SeatButton(title: model.sending ? "Sending…" : "Accept", enabled: !model.sending) { Task { await model.answer(accept: true) } }
            } else if request.status == "pending" {
                SeatButton(title: model.sending ? "Cancelling…" : "Cancel Request", main: false, ink: SeatStyle.red, enabled: !model.sending) { cancelling = true }
                SeatButton(title: "Change Seat", enabled: !model.sending) { model.chooseAnother() }
            } else {
                SeatButton(title: "Done", main: false) { nav.load(path: "/flights.html") }
                if ["rejected", "declined"].contains(request.status) {
                    SeatButton(title: "Choose Another") { model.chooseAnother() }
                } else {
                    SeatButton(title: "Scan Next") { model.toScan() }
                }
            }
        }
    }
}

/// The four corners around the barcode.
private struct SeatFrameCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let length: CGFloat = 20, radius: CGFloat = 9
        var path = Path()
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0), (rect.maxX, rect.maxY, -1.0, -1.0), (rect.minX, rect.maxY, 1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            path.move(to: CGPoint(x: x, y: y + dy * length))
            path.addLine(to: CGPoint(x: x, y: y + dy * radius))
            path.addQuadCurve(to: CGPoint(x: x + dx * radius, y: y), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + dx * length, y: y))
        }
        return path
    }
}
