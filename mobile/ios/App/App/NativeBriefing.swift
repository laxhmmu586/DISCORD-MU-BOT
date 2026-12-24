import SwiftUI
import UIKit
import WebKit
import PDFKit

// MARK: - Native Briefing

/// Briefing as it looks in the app: briefing.css at phone width plus the app's own rules
/// (AppStyle `mufc-briefing`, the same look as briefing-app.css on phone browsers):
/// Default / Clear row (status only as a red "Not saved"), the reference row, Arrival / Departure,
/// Flight / Duty / Time tabs, navy flight banner, the Team bar and its sheet from the bottom,
/// long press + drag of people onto assignments.
/// Same calls as briefing.js / briefing-reference.js / briefing-defaults.js / briefing-live.js
/// through people-api.js. Live updates use the /updates poll (the web's fallback for the stream).
/// Opened from Flights with ?quick=arrival|gate it shows only that task, like the Flights pop-up.
/// Express is native too (BriefingExpressDialog); Checklist was removed.
struct NativeBriefingView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = BriefingModel()
    @StateObject private var drag = BriefingDrag()
    @FocusState private var focus: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { root in
            ZStack(alignment: .topLeading) {
                if let quick = model.quick {
                    BriefingQuickPage(model: model, nav: nav, drag: drag, focus: $focus, quick: quick)
                } else {
                    BriefingMainPage(model: model, nav: nav, drag: drag, focus: $focus)
                }
                if model.quick == nil {
                    BriefingTeamSheet(model: model, drag: drag)
                }
                BriefingDialogs(model: model, nav: nav, focus: $focus)
                if let ghost = drag.ghost {
                    Text(ghost.text)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color.css(0x1b315d))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                            .shadow(color: Color.css(0x1b2f5a, 0.33), radius: 14, x: 0, y: 10))
                        .fixedSize()
                        .position(x: ghost.location.x - root.frame(in: .global).minX,
                                  y: ghost.location.y - root.frame(in: .global).minY - 30)
                        .allowsHitTesting(false)
                }
            }
        }
        .environment(\.colorScheme, .light)
        .onPreferenceChange(BriefingFrameKey.self) { frames in drag.frames = frames }
        .onAppear {
            model.onSignedOut = { [weak nav] in nav?.nativeSignedOutLocally() }
            model.onQuickClose = { [weak nav] in nav?.load(path: "/flights.html") }
            model.onHidesTabs = { [weak nav] hide in nav?.setPageHidesTabs(hide) }
            model.start(query: nav.nativeQuery)
        }
        .onDisappear { model.stop() }
        .onChange(of: focus) { value in
            model.focusChanged(value)
            // The keyboard needs the room of the team sheet.
            if value != nil { model.rosterOpen = false }
        }
        .onChange(of: model.rosterOpen) { open in if open { focus = nil } }
        .onChange(of: scenePhase) { phase in if phase == .active { model.becameActive() } }
    }
}

// MARK: - Look (briefing.css at 390 px + AppStyle mufc-briefing)

private enum BriefingStyle {
    static let page = Color.css(0xe3e9f5)
    static let frame = Color.css(0xeff3fa)
    static let ink = Color.css(0x162543)
    static let cardTitle = Color.css(0x162a53)
    static let accent = Color.css(0x204da7)
    static let appBlue = Color.css(0x1d5fb4)
    static let inputFill = Color.css(0xf7f9fd)
    static let inputBorder = Color.css(0xdfe6f1)
    static let inputText = Color.css(0x14233d)
    static let cardBorder = Color.css(0xe3eaf5)
    static let rowLine = Color.css(0xedf1f7)
    static let red = Color.css(0xd43c3c)
    static let invalid = Color.css(0xdf3545)
    static let yellow = Color.css(0xfff9d8)
    static let yellowBorder = Color.css(0xeee4ad)

    /// Arial (the page's font; Segoe UI is not on iPhone).
    static func arial(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "Arial-BoldMT" : "ArialMT", fixedSize: size)
    }
    /// -apple-system (the app's own rules).
    static func system(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

private extension View {
    /// `.briefing-panel .briefing-card` in the app: white, 18 px corners, soft shadow.
    func briefingCard(padding: EdgeInsets = EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 10)) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white)
                .shadow(color: Color.css(0x1d3c6a, 0.07), radius: 8, x: 0, y: 4))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BriefingStyle.cardBorder))
    }

    /// The small white action buttons (.briefing-actions > button, .mufc-ref-row > button).
    func briefingChip() -> some View {
        self.frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white)
                .shadow(color: Color.css(0x1d3c6a, 0.07), radius: 4, x: 0, y: 2))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0xdfe7f2)))
    }
}

// MARK: - Field lists (briefing-fields.js)

private enum BriefingFields {
    static let arrivalRoles: [(String, String)] = [
        ("arrivalLead", "Arrival Lead"), ("announcement", "Announcement"), ("carousel", "Carousel"),
        ("phoneCall", "Phone Call"), ("jetBridge", "Jet-Bridge"), ("finishEverything", "Finish everything"),
        ("gShift", "G - Shift")
    ]
    static var arrival: [String] { arrivalRoles.map { $0.0 } }
    static let counter: [(String, String)] = [
        ("counterSupervisor", "On Duty / Supervisor / Lead"), ("flightControl", "Flight Control"),
        ("bagroom", "Bagroom"), ("lostFound", "Lost & Found")
    ] + (59...68).map { ("counterA\($0)", "A\($0)") }
    static let gate: [(String, String)] = [
        ("gateLead", "Gate Lead"), ("gateAssist", "Gate Assist"), ("preBoard", "Pre-board / Manual Line"),
        ("boarding1", "Boarding 1"), ("boarding2", "Boarding 2"), ("passport1", "Passport Check 1"),
        ("passport2", "Passport Check 2"), ("gateBag", "Gate Bag / Boxcount"), ("spotter", "Spotter / Boxcount"),
        ("gateAnnouncement", "Announcement"), ("lounge", "Lounge / Wheelchair"), ("departureJetBridge", "Jet-Bridge")
    ]
    static let gateControlTimes: [(String, String)] = [
        ("gateCrewOnboard", "Crew on bus / on plane"), ("gatePreboardingStart", "Pre-boarding start"),
        ("gateCabinClosed", "Cabin door closed"), ("gatePushback", "Push back")
    ]
    static let specials: [(String, String)] = [
        ("wchr", "WCHR"), ("wchc", "WCHC"), ("um", "UM"), ("interline", "Interline"), ("blnd", "BLND"),
        ("edi", "EDI"), ("deaf", "DEAF"), ("stcr", "STCR"), ("avih", "AVIH"), ("petc", "PETC"),
        ("vip", "VIP/CIP"), ("inad", "INAD"), ("maas", "MAAS"), ("dep", "DEP")
    ]
    /// Departure specials in page order: the list without UM / AVIH / VIP, then the shared three.
    static var departureSpecials: [(String, String)] {
        specials.filter { !["um", "avih", "vip"].contains($0.0) } + [("um", "UM"), ("vip", "VIP/CIP"), ("avih", "AVIH")]
    }
    static let timeFields: [(String, String)] = [
        ("blockTime", "Block Time"), ("firstPax", "1st PAX"), ("lastPax", "Last PAX"),
        ("firstBag", "First Bag"), ("lastBag", "Last Bag")
    ]
    static let employeeEditable: Set<String> = ["blockTime", "firstPax", "lastPax", "firstBag", "lastBag", "notes"]
    static let etabFields = ["registration", "eta", "gate", "pax", "crew", "etd"]

    static var duties: Set<String> {
        Set(arrival + counter.map { $0.0 } + gate.map { $0.0 })
    }
    static var gateControlFields: Set<String> {
        var set = Set(gateControlTimes.map { $0.0 })
        for cabin in ["F", "J", "Y", "Inf"] { set.insert("gateFinal" + cabin) }
        for i in 1...5 { set.insert("gateDelayTime\(i)"); set.insert("gateDelayText\(i)") }
        return set
    }
    static var gateLabelFields: Set<String> { Set(gate.map { $0.0 + "Label" }) }

    /// BriefingFields.defaults (labels and counter settings the page falls back to).
    static let defaults: [String: String] = {
        var values: [String: String] = ["std": "1130", "configF": "6", "configJ": "52", "configY": "258"]
        for (field, label) in arrivalRoles + gate { values[field + "Label"] = label }
        for i in 59...68 {
            values["counterA\(i)Number"] = "A\(i)"
            values["counterA\(i)Service"] = i <= 63 ? "SKY PRIORITY" : i <= 66 ? "ECONOMY" : i == 67 ? "Arrival Card Assistant" : "MU"
        }
        return values
    }()

    static func assignmentNames(_ value: Any?) -> [String] {
        var seen = Set<String>(), names: [String] = []
        for part in BriefingJSON.string(value).components(separatedBy: "\n") {
            let name = part.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !seen.contains(name) { seen.insert(name); names.append(name) }
        }
        return names
    }

    static func hasSpecial(_ value: Any?) -> Bool {
        let text = BriefingJSON.string(value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text.allSatisfy({ "-–—".contains($0) }) { return false }
        if text.range(of: "^0+(\\.0+)?$", options: .regularExpression) != nil { return false }
        return true
    }

    /// ETD minus 45 minutes, "HHMML".
    static func boardingTime(_ etd: String) -> String {
        let text = etd.trimmingCharacters(in: .whitespaces)
        guard let match = text.range(of: "^\\d{1,2}:?\\d{2}\\s*[Ll]?$", options: .regularExpression) else { return "" }
        let digits = text[match].filter { $0.isNumber }
        guard digits.count >= 3 else { return "" }
        let hours = Int(digits.dropLast(2)) ?? 99, minutes = Int(digits.suffix(2)) ?? 99
        guard hours <= 23, minutes <= 59 else { return "" }
        let time = (hours * 60 + minutes - 45 + 1440) % 1440
        return String(format: "%02d%02dL", time / 60, time % 60)
    }

    /// `shares`: F, J and Y passengers, each as a part of all 313 seats.
    static func booking(_ value: (String) -> String) -> (pax: Int, infants: Int, shares: [Double]) {
        func number(_ field: String) -> Int {
            Int(Double(value(field).trimmingCharacters(in: .whitespaces)) ?? 0)
        }
        let cabins = ["F", "J", "Y"]
        let pax = cabins.map { number("booking" + $0) }
        return (pax.reduce(0, +), cabins.reduce(0) { $0 + number("infant" + $1) }, pax.map { Double($0) / 313 })
    }

    /// 24 HR Transit, 240 Last Day, 21 YRS OLD (timeChecks in briefing-fields.js).
    static func timeChecks(_ date: String) -> [(String, String)] {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        func add(_ days: Int) -> String {
            guard let base = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
                  let next = calendar.date(byAdding: .day, value: days, to: base) else { return "" }
            let c = calendar.dateComponents([.month, .day], from: next)
            return "\(c.month ?? 0)/\(c.day ?? 0)"
        }
        let pastYear = parts[0] - 21
        let lastDay = calendar.range(of: .day, in: .month,
                                     for: calendar.date(from: DateComponents(year: pastYear, month: parts[1], day: 1)) ?? Date())?.count ?? 28
        return [("24 HR Transit", add(2)), ("240 Last Day", add(11)),
                ("21 YRS OLD", "\(parts[1])/\(min(parts[2], lastDay))/\(pastYear)")]
    }
}

// MARK: - Reference data (briefing-membership.js, briefing-prices.js, briefing-reference.js)

private enum BriefingReference {
    struct Tier { let key: String; let button: String; let name: String; let sky: String; let cabins: [String: [String]] }
    static let tiers: [Tier] = [
        Tier(key: "platinum", button: "Platinum", name: "Platinum / V", sky: "SkyTeam Elite Plus",
             cabins: ["all": ["1 × 32 kg", "Yellow + Purple", "Yes", "1 guest", "Free"]]),
        Tier(key: "gold", button: "Gold", name: "Gold / G", sky: "SkyTeam Elite Plus",
             cabins: ["business": ["1 × 32 kg", "Yellow", "Yes", "1 guest", "Pay"], "economy": ["1 × 32 kg", "Yellow", "Yes", "No", "Pay"]]),
        Tier(key: "silver", button: "Silver", name: "Silver / S", sky: "SkyTeam Elite",
             cabins: ["business": ["1 × 32 kg", "Yellow", "Yes", "No", "Pay"], "economy": ["1 × 23 kg", "Purple", "Yes", "No", "Pay"]]),
        Tier(key: "elitePlus", button: "Elite+", name: "Elite Plus / *2", sky: "SkyTeam Elite Plus",
             cabins: ["business": ["1 × 32 kg", "Yellow", "Yes", "1 guest", "Pay"], "economy": ["1 × 23 kg", "Yellow", "Yes", "1 guest", "Pay"]]),
        Tier(key: "elite", button: "Elite", name: "Elite / *1", sky: "SkyTeam Elite",
             cabins: ["business": ["1 × 32 kg", "—", "No", "—", "Pay"], "economy": ["1 × 23 kg", "—", "No", "—", "Pay"]])
    ]
    static let benefitLabels = ["Extra bags", "Priority tag", "Lounge", "Guest", "Seat"]
    static let legacyLabels: [String: String] = [
        "白金卡 · Platinum / V": "Platinum / V", "金卡 · Gold / G": "Gold / G", "银卡 · Silver / S": "Silver / S",
        "超级精英 · Elite Plus / *2": "Elite Plus / *2", "普通精英 · Elite / *1": "Elite / *1",
        "额外行李 · Extra bags": "Extra bags", "优先行李牌 · Priority tag": "Priority tag", "贵宾室 · Lounge": "Lounge",
        "同行宾客 · Guest": "Guest", "座位 · Seat": "Seat"
    ]
    static func englishLabel(_ value: String) -> String {
        legacyLabels[value.trimmingCharacters(in: .whitespaces)] ?? value
    }

    static let important: [(String, [(String, String)])] = [
        ("Name check", [("First name does not match", "Not OK"), ("Last name does not match", "Not OK"),
                        ("Middle name does not match", "Release form"), ("EDI name minor issue", "Release form"),
                        ("Name swap", "Contact SD"), ("Name wrong / missing letter", "Contact SD")]),
        ("Documents & itinerary", [("Any passport + Mainland Travel Permit for Taiwan Residents (TBZ card)", "Swipe passport"),
                                   ("Any passport + Exit-entry Permit (Pink card)", "Swipe passport"),
                                   ("To HKG · same-day transit, no Pink card", "Release form"),
                                   ("To HKG → SZX by bus, no Pink card", "Release form"),
                                   ("240 · itinerary booked separately", "Release form"),
                                   ("240 · last-minute ticket", "Release form"),
                                   ("Travel with children but no seats together", "Release form")])
    ]
    static let prices: [(String, [(String, String)])] = [
        ("US–China", [("1st extra bag · 23 kg", "$195"), ("2nd extra bag · 23 kg", "$300"), ("Economy overweight · 24–32 kg", "$150"),
                      ("Business overweight · 33–45 kg", "$405"), ("Oversize · 159–202 cm", "$150"), ("Oversize · 203–302 cm", "$405"),
                      ("Exit seat / first row", "$135"), ("Platinum card · exit seat / first row", "Free")]),
        ("US–China–International", [("1st extra bag · 23 kg", "$180"), ("2nd extra bag · 23 kg", "$300"),
                                     ("Economy overweight · 24–32 kg", "$150"), ("Oversize · 159–202 cm", "$150"), ("Oversize · 203–302 cm", "$300")]),
        ("Economy → Business (I)", [("Y / B / M / E", "$1,100"), ("H / K / L", "$2,200"), ("N / R / S", "$2,700"), ("V", "$3,020")]),
        ("Business → First (F)", [("J", "$1,000"), ("C / D / Q / I", "$2,500")]),
        ("Special baggage", [("1,000 CNY", "$150"), ("3,500 CNY", "$525"), ("2,000 CNY", "$300"), ("4,500 CNY", "$674")])
    ]
    static let priceFootnote = "Special baggage USD amounts follow the supplied reference (exchange rate 0.14988089). All paid extra bags are limited to 23 kg."
    /// Upgrade amounts come from the Charge Form quote for the flight.
    static let flightPriceFields = ["price.30": "biz0", "price.32": "biz1", "price.34": "biz2", "price.36": "biz3",
                                    "price.39": "first0", "price.41": "first1"]

    /// One text of a reference card, numbered in page order (h3, dt, dd …).
    struct Node: Identifiable { let key: String; let text: String; var id: String { key } }
    struct Row: Identifiable { let label: Node; let value: Node; var id: String { label.key } }
    struct Card: Identifiable { let title: Node; let rows: [Row]; var id: String { title.key } }

    static func cards(_ prefix: String, _ source: [(String, [(String, String)])]) -> [Card] {
        var index = 0
        func node(_ text: String) -> Node { defer { index += 1 }; return Node(key: prefix + ".\(index)", text: text) }
        return source.map { title, rows in
            let head = node(title)
            return Card(title: head, rows: rows.map { Row(label: node($0.0), value: node($0.1)) })
        }
    }

    struct LostFoundTab { let key: String; let title: String }
    static let lostFoundTabs = [LostFoundTab(key: "ahl", title: "Delay Bag (AHL)"), LostFoundTab(key: "dpr", title: "Damage Bag (DPR)"),
                                LostFoundTab(key: "pickup", title: "Baggage Pick-up Info")]
}

// MARK: - JSON helpers

private enum BriefingJSON {
    static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }
    static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? Int(string(value)) ?? 0 }
    static func double(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
    static func bool(_ value: Any?) -> Bool { (value as? NSNumber)?.boolValue ?? false }
    static func isNull(_ value: Any?) -> Bool { value == nil || value is NSNull }
    /// Same value as the web's strict comparison (strings, or both null).
    static func same(_ a: Any?, _ b: Any?) -> Bool {
        if isNull(a) || isNull(b) { return isNull(a) && isNull(b) }
        if let x = a as? String, let y = b as? String { return x == y }
        return string(a) == string(b)
    }
    static func query(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

private enum BriefingDates {
    static var losAngeles: TimeZone { TimeZone(identifier: "America/Los_Angeles") ?? .current }
    static func today() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = losAngeles
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
    /// "Dec 20, 2026"
    static func heading(_ date: String) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "UTC")
        parse.dateFormat = "yyyy-MM-dd"
        guard let value = parse.date(from: date) else { return date }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = TimeZone(identifier: "UTC")
        out.dateFormat = "MMM d, yyyy"
        return out.string(from: value)
    }
    /// toLocaleString('en-US', {timeZone: 'America/Los_Angeles'}) for an ISO string or epoch ms.
    static func local(_ value: Any?) -> String {
        var date: Date?
        if let number = value as? NSNumber { date = Date(timeIntervalSince1970: number.doubleValue / 1000) }
        else if let text = value as? String {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            date = iso.date(from: text) ?? ISO8601DateFormatter().date(from: text)
        }
        guard let when = date else { return "Invalid Date" }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = losAngeles
        out.dateFormat = "M/d/yyyy, h:mm:ss a"
        return out.string(from: when)
    }
}

// MARK: - Data

private struct BriefingPerson: Identifiable {
    let raw: [String: Any]
    var id: String { BriefingJSON.string(raw["id"]) }
    var name: String { BriefingJSON.string(raw["name"]) }
    var nickname: String { BriefingJSON.string(raw["nickname"]) }
    var display: String { nickname.isEmpty ? name : nickname }
    var avatar: String { BriefingJSON.string(raw["avatar"]) }
    var shift: String { BriefingJSON.string(raw["shift"]) }
    var shiftColor: String { BriefingJSON.string(raw["shiftColor"]) }
    var initials: String {
        let words = (name.isEmpty ? "?" : name).split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" || $0 == "\t" })
        return words.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

private struct BriefingBox: Identifiable {
    var id: String
    var title: String
    var text: String
    var json: [String: Any] { ["id": id, "title": title, "text": text] }
}

private struct BriefingDefaultsItem {
    var section: String
    var revision: Any
    var values: [String: String]
    var updatedAt: Any?
    var updatedBy: String
    var dirty = false
}

/// The drag of a person onto an assignment (long press, then move).
private final class BriefingDrag: ObservableObject {
    struct Ghost { var text: String; var location: CGPoint }
    @Published var ghost: Ghost?
    @Published var over: String?
    var employeeId: String?
    var fromField: String?
    /// Global frames of the drop targets: duty fields and "roster" (the Today's Team sheet).
    var frames: [String: CGRect] = [:]

    func target(at point: CGPoint) -> String? {
        // Only someone taken off an assignment can be put back in the team.
        if fromField != nil, let roster = frames["roster"], roster.contains(point) { return "roster" }
        return frames.first { $0.key != "roster" && $0.value.contains(point) }?.key
    }
}

private struct BriefingFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    /// Reports this view's global frame as a drop target.
    func briefingDropTarget(_ key: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: BriefingFrameKey.self, value: [key: proxy.frame(in: .global)])
        })
    }
}

// MARK: - Model

@MainActor
private final class BriefingModel: ObservableObject {
    // Page state
    @Published var direction = "arrival"
    @Published var date = BriefingDates.today()
    @Published var flight = "MU583"
    @Published var flightDraft = "MU583"
    @Published var loaded = false
    @Published var contentVisible = false
    @Published var loadError: String?
    @Published var status = "Checking access…"
    @Published var quick: String?
    @Published var tab = "flight"
    @Published var assignmentTab = "counter"
    @Published var now = Date()

    // The record (current in briefing.js)
    @Published var recordDate = ""
    @Published var recordFlight = ""
    @Published var recordDirection = "arrival"
    @Published var fields: [String: Any] = [:]
    @Published var revision = 0
    @Published var drafts: [String: String] = [:]
    @Published var invalid: Set<String> = []
    @Published var canEditBriefing = false
    @Published var canClear = false
    @Published var canEditContacts = false
    @Published var canEditDepartureDefaults = false
    @Published var canEditGateControl = false
    @Published var canEditConfig = false
    @Published var quickPermissions: [String: Bool] = [:]
    @Published var etab: [String: Any]?
    @Published var booking: [String: Any]?
    @Published var finish: [String: Any] = [:]
    @Published var finishBusy = false

    // Team
    @Published var people: [BriefingPerson] = []
    @Published var directory: [BriefingPerson] = []
    @Published var selectedPerson: String?
    @Published var rosterStatus = ""
    @Published var rosterOpen = false { didSet { if rosterOpen != oldValue { hideTabs() } } }
    @Published var search: [String: String] = [:]
    @Published var moving = false
    @Published var clearing = false
    @Published var takingPhoto = false
    @Published var confirmClear = false

    // Contacts
    @Published var contactRows: [(name: String, phone: String)] = []
    @Published var contactRevision: Any = 0
    @Published var contactDrafts: [String: String] = [:]
    @Published var contactStatus = ""
    @Published var savingContacts = false

    // Employee sheet (non-editors at phone width)
    @Published var employeeHTML: String?
    @Published var employeeError: String?
    @Published var employeeTeam = "counter"

    // Reference dialogs
    @Published var dialog: String? { didSet { hideTabs() } }
    @Published var refValues: [String: String] = [:]
    @Published var refBoxes: [String: [BriefingBox]] = [:]
    @Published var refCanEdit = false
    @Published var refDirty = false
    @Published var refSaving = false
    @Published var refStatus = ""
    @Published var selectedTier = "platinum"
    @Published var selectedCabin = "business"
    @Published var lostFoundTab = "ahl"
    @Published var controlTab = "entry"
    @Published var flightQuote: [String: Any]?
    @Published var controlPreview: UIImage?
    @Published var controlPreviewStatus = ""

    // Defaults dialog
    @Published var defaultsDirection = "departure"
    @Published var defaultsSection = "counter"
    @Published var defaultsItems: [String: BriefingDefaultsItem] = [:]
    @Published var defaultsBusy = false
    @Published var defaultsStatus = ""

    var onSignedOut: (() -> Void)?
    var onQuickClose: (() -> Void)?
    var onHidesTabs: ((Bool) -> Void)?
    private func hideTabs() { onHidesTabs?(dialog != nil || confirmClear || rosterOpen) }

    private var refRevision: Any = 0
    private var refLoaded = false
    private var generation = 0
    private var session = 0
    private var started = false
    private var focused: String?
    private var latestRemote: [String: Any]?
    private var saveWork: DispatchWorkItem?
    private var flushing = false
    private var finishOffset: Double = 0
    private var poll: Timer?
    private var ticker: Timer?
    private var priceTimer: Timer?
    private var employeeKey = ""
    private var employeeRun = 0
    private var defaultsGeneration = 0
    private static let fallback = "Unable to reach the service. Please retry."

    var hasRecord: Bool { loaded }
    var statusIsError: Bool {
        let t = status.trimmingCharacters(in: .whitespaces)
        if t.range(of: "^all changes saved", options: [.regularExpression, .caseInsensitive]) != nil { return false }
        if t.range(of: "^saved", options: [.regularExpression, .caseInsensitive]) != nil { return false }
        if t.range(of: "^saving", options: [.regularExpression, .caseInsensitive]) != nil { return false }
        return t.range(of: "^not saved|error|failed|could not", options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// People who cannot edit see the same native sheet as editors, read-only (LAKE 2026-12-21:
    /// "改成一样"); the server's employee-sheet HTML is no longer shown in the app.
    var employeeView: Bool { false }

    // MARK: Lifecycle

    func start(query: [String: String]) {
        if ticker == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.now = Date() }
            }
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        }
        if started { startPolling(); return }
        started = true
        let task = query["quick"].flatMap { ["arrival", "gate"].contains($0) ? $0 : nil }
        quick = task
        if let task = task {
            direction = task == "gate" ? "departure" : "arrival"
            flight = task == "gate" ? "MU586" : "MU583"
        }
        flightDraft = flight
        date = BriefingDates.today()
        Task { await load(chooseDirection: true) }
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        poll?.invalidate(); poll = nil
        priceTimer?.invalidate(); priceTimer = nil
        if !drafts.isEmpty { Task { await flush() } }
    }

    func retry() {
        loadError = nil
        Task { await load(chooseDirection: !loaded) }
    }

    /// visibilitychange: a new day reloads, else merge the latest state.
    func becameActive() {
        guard loaded else { return }
        if recordDate != BriefingDates.today() {
            date = BriefingDates.today()
            Task { await load() }
        } else {
            Task { await check() }
        }
    }

    private func failed(_ error: Error) -> String {
        if case NativeAPI.Failure.signedOut = error { onSignedOut?() }
        return error.localizedDescription
    }

    // MARK: API (peopleApi + the page's api() wrapper)

    private func request(_ path: String, _ body: [String: Any]?) async throws -> NativeAPI.Response {
        let response = try await NativeAPI.request(path, method: body == nil ? "GET" : "POST", json: body)
        guard response.ok else { throw NativeAPI.Failure.message(response.errorMessage ?? Self.fallback) }
        return response
    }

    /// /briefing-api + path; bodies carry the direction like the page's api().
    private func api(_ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        var json = body
        if var value = json {
            if value["direction"] == nil { value["direction"] = loaded ? recordDirection : direction }
            json = value
        }
        return try await request("/briefing-api" + path, json).object
    }

    private func keyPath(date: String, flight: String, direction: String) -> String {
        "?direction=" + BriefingJSON.query(direction) + "&date=" + BriefingJSON.query(date) + "&flight=" + BriefingJSON.query(flight)
    }
    private var currentKeyPath: String { keyPath(date: recordDate, flight: recordFlight, direction: recordDirection) }

    // MARK: Load

    func load(chooseDirection: Bool = false, discard: Bool = false) async {
        if clearing { return }
        if !drafts.isEmpty, !discard, !(await flush()) {
            if loaded { date = recordDate; flight = recordFlight; flightDraft = recordFlight }
            return
        }
        poll?.invalidate(); poll = nil
        latestRemote = nil
        if discard { drafts = [:] }
        generation += 1
        let run = generation
        let requestDate = date, requestFlight = flight.trimmingCharacters(in: .whitespaces).uppercased()
        status = "Loading briefing…"
        contentVisible = false
        rosterOpen = false
        do {
            var path = keyPath(date: requestDate, flight: requestFlight, direction: direction) + "&deferFlightSources=1"
            if chooseDirection && quick == nil { path += "&useDefaultDirection=1" }
            let result = try await api(path)
            guard run == generation else { return }
            if chooseDirection, quick == nil, let preferred = result["defaultDirection"] as? String,
               ["arrival", "departure"].contains(preferred), preferred != direction {
                direction = preferred
                flight = preferred == "departure" ? "MU586" : "MU583"
                flightDraft = flight
                tab = "flight"
                if BriefingJSON.string(result["direction"]) != direction { await load(); return }
            }
            if let task = quick, !BriefingJSON.bool((result["quickPermissions"] as? [String: Any])?[task]) {
                status = "This task is no longer assigned to you."
                onQuickClose?()
                return
            }
            apply(result)
            if quick == nil {
                if tab == "time" && recordDirection == "departure" { tab = "flight" }
            } else {
                tab = "time"
                if quick == "gate" { openDialog("gatelead") }
            }
            selectedPerson = nil
            people = ((result["assignedPeople"] as? [[String: Any]]) ?? []).map(BriefingPerson.init)
            rosterStatus = "Loading team…"
            startPolling()
            Task { await check() }
            if !refLoaded { refLoaded = true; Task { await loadReference() } }
            refreshEmployeeSheet()
            guard canEditBriefing else { rosterStatus = ""; return }
            do {
                let roster = try await api("/roster?date=" + BriefingJSON.query(requestDate))
                guard run == generation else { return }
                var team = ((roster["employees"] as? [[String: Any]]) ?? []).map(BriefingPerson.init)
                directory = ((roster["directory"] as? [[String: Any]]) ?? (roster["employees"] as? [[String: Any]]) ?? []).map(BriefingPerson.init)
                for person in ((result["assignedPeople"] as? [[String: Any]]) ?? []).map(BriefingPerson.init)
                where !team.contains(where: { $0.id == person.id }) { team.append(person) }
                people = team
                rosterStatus = team.isEmpty ? "No working staff scheduled for this date." : ""
            } catch {
                if run == generation { rosterStatus = failed(error) }
            }
        } catch {
            guard run == generation else { return }
            let message = failed(error)
            status = message
            if loaded {
                date = recordDate; flight = recordFlight; flightDraft = recordFlight
                direction = recordDirection
                contentVisible = true
            } else {
                loadError = message
            }
        }
    }

    /// Fills the page from a GET /briefing-api answer.
    private func apply(_ result: [String: Any]) {
        recordDate = BriefingJSON.string(result["date"])
        recordFlight = BriefingJSON.string(result["flight"])
        recordDirection = BriefingJSON.string(result["direction"]).isEmpty ? direction : BriefingJSON.string(result["direction"])
        direction = recordDirection
        flight = recordFlight
        flightDraft = recordFlight
        fields = result["fields"] as? [String: Any] ?? [:]
        revision = BriefingJSON.int(result["revision"])
        invalid = []
        search = [:]
        applyPermissions(result)
        finish = [:]
        receiveFinish(result["finish"] as? [String: Any])
        etab = result["etab"] as? [String: Any]
        booking = result["booking"] as? [String: Any]
        applyContacts(result["contacts"] as? [String: Any])
        contactStatus = canEditContacts ? "Contact changes can be saved by Lead and above." : "Contact information · Lead and above can edit."
        loaded = true
        loadError = nil
        contentVisible = true
        status = "All changes saved."
        if dialog == "defaults" && !defaultsAllowed { dialog = nil }
    }

    private func applyPermissions(_ result: [String: Any]) {
        canEditBriefing = BriefingJSON.bool(result["canEditBriefing"])
        canClear = BriefingJSON.bool(result["canClear"])
        canEditContacts = BriefingJSON.bool(result["canEditContacts"])
        canEditDepartureDefaults = BriefingJSON.bool(result["canEditDepartureDefaults"])
        canEditGateControl = BriefingJSON.bool(result["canEditGateControl"])
        canEditConfig = BriefingJSON.bool(result["canEditConfig"])
        var quickAccess: [String: Bool] = [:]
        for (key, value) in (result["quickPermissions"] as? [String: Any]) ?? [:] { quickAccess[key] = BriefingJSON.bool(value) }
        quickPermissions = quickAccess
        if !refLoaded || refCanEdit != canEditBriefing { refCanEdit = canEditBriefing && refCanEdit }
    }

    private func applyContacts(_ data: [String: Any]?) {
        guard let data = data else { return }
        contactRevision = data["revision"] ?? 0
        contactRows = ((data["rows"] as? [[String: Any]]) ?? []).map { (BriefingJSON.string($0["name"]), BriefingJSON.string($0["phone"])) }
        contactDrafts = [:]
    }

    // MARK: Live updates (briefing-live.js fallback: /updates every 10 s)

    private func startPolling() {
        poll?.invalidate()
        guard loaded else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    private func check() async {
        guard loaded else { return }
        let run = generation
        guard let result = try? await api("/updates" + currentKeyPath), run == generation else { return }
        mergeRemote(result)
    }

    func mergeRemote(_ result: [String: Any]) {
        guard loaded, BriefingJSON.string(result["date"]) == recordDate, BriefingJSON.string(result["flight"]) == recordFlight,
              BriefingJSON.int(result["revision"]) >= revision else { return }
        if let task = quick, !BriefingJSON.bool((result["quickPermissions"] as? [String: Any])?[task]) {
            onQuickClose?()
            return
        }
        latestRemote = result
        if moving || clearing { return }
        let contactDirty = savingContacts || !contactDrafts.isEmpty
        var next = fields
        for (field, value) in (result["fields"] as? [String: Any]) ?? [:] {
            if drafts[field] != nil || focused == field || invalid.contains(field) { continue }
            if !BriefingJSON.same(next[field], value) { next[field] = value }
        }
        fields = next
        booking = result["booking"] as? [String: Any]
        receiveFinish(result["finish"] as? [String: Any])
        revision = BriefingJSON.int(result["revision"])
        let wasEditor = canEditBriefing
        applyPermissions(result)
        for person in ((result["assignedPeople"] as? [[String: Any]]) ?? []).map(BriefingPerson.init)
        where !people.contains(where: { $0.id == person.id }) { people.append(person) }
        if let contactsData = result["contacts"] as? [String: Any], !contactDirty,
           !BriefingJSON.same(contactRevision, contactsData["revision"]) {
            applyContacts(contactsData)
        }
        if let source = result["etab"] as? [String: Any] { etab = source } else if result["etab"] is NSNull { etab = nil }
        if wasEditor != canEditBriefing, canEditBriefing { Task { await load() } }
        refreshEmployeeSheet()
    }

    // MARK: Fields

    func focusChanged(_ field: String?) {
        let previous = focused
        focused = field
        if let previous = previous, previous != field {
            if previous.hasPrefix("duty:") {
                let duty = String(previous.dropFirst(5))
                if !(search[duty] ?? "").trimmingCharacters(in: .whitespaces).isEmpty { invalid.insert(duty) }
            } else if drafts[previous] != nil {
                Task { await flush() }   // input.onchange
            }
            if field == nil, let remote = latestRemote {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.mergeRemote(remote) }
            }
        }
    }

    func isReadOnly(_ field: String) -> Bool {
        if field == "boardingTime" { return true }
        if BriefingFields.gateControlFields.contains(field) { return !canEditGateControl }
        if ["configF", "configJ", "configY"].contains(field) { return !canEditConfig }
        return !canEditBriefing && !BriefingFields.employeeEditable.contains(field)
    }

    /// What the input for a field shows (displayField + ETAB + booking fallbacks).
    func value(_ field: String) -> String {
        if let draft = drafts[field] { return draft }
        if field == "boardingTime" { return BriefingFields.boardingTime(value("etd")) }
        let raw = fields[field]
        if BriefingFields.etabFields.contains(field) {
            if BriefingJSON.isNull(raw) {
                if let source = etab, BriefingJSON.string(source["status"]) == "available" { return BriefingJSON.string(source[field]) }
                return ""
            }
            return BriefingJSON.string(raw)
        }
        if ["bookingF", "bookingJ", "bookingY"].contains(field) {
            let own = BriefingJSON.string(raw)
            if !own.isEmpty { return own }
            return BriefingJSON.string((booking?["fields"] as? [String: Any])?[field])
        }
        let text = BriefingJSON.string(raw)
        if BriefingFields.gateLabelFields.contains(field), text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return BriefingFields.defaults[field] ?? ""
        }
        return text
    }

    func binding(_ field: String) -> Binding<String> {
        Binding(get: { [weak self] in self?.value(field) ?? "" },
                set: { [weak self] in self?.dirty(field, $0) })
    }

    func dirty(_ field: String, _ text: String) {
        guard loaded, !isReadOnly(field), text != value(field) else { return }
        drafts[field] = text
        invalid.remove(field)
        status = "Unsaved changes…"
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in await self?.flush() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Saves every draft, one POST /briefing-api per field (same body as the web).
    @discardableResult
    func flush() async -> Bool {
        saveWork?.cancel()
        while flushing { try? await Task.sleep(nanoseconds: 60_000_000) }
        flushing = true
        defer { flushing = false }
        let run = generation
        var rounds = 0
        while !drafts.isEmpty && rounds < 4 {
            rounds += 1
            for field in Array(drafts.keys).sorted() {
                guard run == generation, let text = drafts[field] else { continue }
                let previous = fields[field]
                if let old = previous as? String, old == text { drafts[field] = nil; continue }
                status = "Saving…"
                var body: [String: Any] = ["date": recordDate, "flight": recordFlight, "field": field, "value": text]
                if previous != nil { body["previous"] = previous is NSNull ? NSNull() : BriefingJSON.string(previous) }
                do {
                    let result = try await api("", body)
                    guard run == generation else { return false }
                    fields[field] = (result["fields"] as? [String: Any])?[field] ?? NSNull()
                    revision = max(revision, BriefingJSON.int(result["revision"]))
                    if drafts[field] == text { drafts[field] = nil }
                    invalid.remove(field)
                } catch {
                    if run == generation { invalid.insert(field); status = "Not saved: " + failed(error) }
                    return false
                }
            }
        }
        if drafts.isEmpty { status = "All changes saved." }
        return drafts.isEmpty
    }

    func submitFlight() {
        let text = flightDraft.trimmingCharacters(in: .whitespaces).uppercased()
        guard canEditBriefing, text != recordFlight else { flightDraft = recordFlight; return }
        flight = text
        Task { await load() }
    }

    func switchDirection(_ name: String) {
        guard name != direction, !moving, !clearing else { return }
        Task {
            if !drafts.isEmpty, !(await flush()) { return }
            direction = name
            flight = name == "departure" ? "MU586" : "MU583"
            flightDraft = flight
            tab = "flight"
            await load()
        }
    }

    // MARK: Assignments

    func person(named name: String) -> BriefingPerson {
        (people + directory).first { $0.name == name } ?? BriefingPerson(raw: ["name": name])
    }

    func suggestions(_ field: String) -> [BriefingPerson] {
        let q = (search[field] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return Array(directory.filter { ($0.name + " " + $0.nickname).lowercased().contains(q) }.prefix(20))
    }

    func searchBinding(_ field: String) -> Binding<String> {
        Binding(get: { [weak self] in self?.search[field] ?? "" },
                set: { [weak self] text in
                    guard let self = self else { return }
                    self.search[field] = text
                    self.selectedPerson = nil
                    if text.trimmingCharacters(in: .whitespaces).isEmpty { self.invalid.remove(field) } else { self.invalid.insert(field) }
                })
    }

    /// Tap on a person in Today's Team, then on an assignment.
    func selectedToSlot(_ field: String) {
        guard let id = selectedPerson, canEditBriefing else { return }
        selectedPerson = nil
        Task { await move(employeeId: id, from: nil, to: field) }
    }

    func move(employeeId: String?, from: String?, to: String?) async {
        guard canEditBriefing, !moving, loaded else { return }
        if !drafts.isEmpty, !(await flush()) { return }
        if from == to { return }
        let run = generation
        moving = true
        status = "Saving assignment…"
        var body: [String: Any] = ["date": recordDate, "flight": recordFlight]
        body["employeeId"] = (employeeId?.isEmpty == false ? employeeId : nil) ?? NSNull()
        body["fromField"] = from ?? NSNull()
        body["toField"] = to ?? NSNull()
        body["fromValue"] = from.map { fields[$0] ?? NSNull() } ?? NSNull()
        body["toValue"] = to.map { fields[$0] ?? NSNull() } ?? NSNull()
        do {
            let result = try await api("/assign", body)
            if run == generation {
                revision = max(revision, BriefingJSON.int(result["revision"]))
                if let id = employeeId, let added = directory.first(where: { $0.id == id }), !people.contains(where: { $0.id == id }) {
                    people.append(added)
                }
                let resultFields = result["fields"] as? [String: Any] ?? [:]
                for field in [from, to].compactMap({ $0 }) {
                    fields[field] = resultFields[field] ?? NSNull()
                    search[field] = nil
                    invalid.remove(field)
                }
                status = "All changes saved."
            }
        } catch {
            if run == generation { status = "Assignment not saved: " + failed(error) }
        }
        moving = false
        if let remote = latestRemote { mergeRemote(remote) }
    }

    func drop(_ drag: BriefingDrag, at point: CGPoint) {
        guard let target = drag.target(at: point) else { return }
        let id = drag.employeeId, from = drag.fromField
        if target == "roster" {
            if from != nil { Task { await move(employeeId: id, from: from, to: nil) } }
        } else {
            Task { await move(employeeId: id, from: from, to: target) }
        }
    }

    // MARK: Clear, photo, Finish

    func clear() async {
        guard canClear, !moving, !savingContacts, loaded else { return }
        if !drafts.isEmpty, !(await flush()) { return }
        let run = generation
        clearing = true
        status = "Clearing briefing…"
        do {
            let result = try await api("/clear", ["date": recordDate, "flight": recordFlight, "expected": fields])
            if run == generation {
                fields = result["fields"] as? [String: Any] ?? [:]
                revision = BriefingJSON.int(result["revision"])
                drafts = [:]
                invalid = []
                search = [:]
                status = "Briefing cleared."
            }
        } catch {
            if run == generation { status = "Not cleared: " + failed(error) }
        }
        clearing = false
    }

    func takePhoto() async {
        guard loaded, !takingPhoto, !moving, !clearing else { return }
        takingPhoto = true
        defer { takingPhoto = false }
        if !drafts.isEmpty, !(await flush()) { return }
        let run = generation
        status = "Creating briefing image…"
        do {
            let response = try await request("/briefing-api/photo" + currentKeyPath, nil)
            guard run == generation else { return }
            guard let image = UIImage(data: response.body) else { throw NativeAPI.Failure.message("Briefing image could not be generated.") }
            let name = recordDate + " " + recordFlight + " " + recordDirection.uppercased() + " BRIEFING.png"
            BriefingShare.present(image: image, data: response.body, name: name) { [weak self] completed in
                self?.status = completed ? "Choose Save Image / Add to Photos in your device menu." : "Image save cancelled."
            }
        } catch {
            if run == generation { status = "Image not saved: " + failed(error) }
        }
    }

    private func receiveFinish(_ value: [String: Any]?) {
        guard let value = value, BriefingJSON.int(value["revision"]) >= BriefingJSON.int(finish["revision"]) else { return }
        finish = value
        if value["serverTime"] != nil { finishOffset = BriefingJSON.double(value["serverTime"]) - Date().timeIntervalSince1970 * 1000 }
    }

    var finishState: String { BriefingJSON.string(finish["state"]) }
    var finishLeft: Int {
        let due = BriefingJSON.double(finish["dueAt"])
        return max(0, Int(ceil((due - now.timeIntervalSince1970 * 1000 - finishOffset) / 1000)))
    }
    var finishTitle: String {
        let state = finishState, left = finishLeft
        if state == "completed" { return "✓ Completed" }
        if state == "processing" || (state == "pending" && left == 0) { return "Completing…" }
        if state == "pending" { return "Finish in \(left / 60):" + String(format: "%02d", left % 60) }
        return "Finish"
    }
    var finishMessage: String {
        let state = finishState
        if finish["error"] != nil && !BriefingJSON.isNull(finish["error"]) && !BriefingJSON.string(finish["error"]).isEmpty {
            return "Completion or delivery needs retry."
        }
        if state == "completed" {
            return BriefingJSON.bool(finish["driveSent"]) && BriefingJSON.string(finish["discordState"]) == "sent"
                ? "Archived and sent." : "Saving PDF and sending image…"
        }
        return state == "pending" ? "You can cancel during the countdown." : ""
    }

    func finishAction(cancel: Bool) async {
        guard loaded, !finishBusy, !moving, !clearing else { return }
        if !drafts.isEmpty, !(await flush()) { return }
        let run = generation
        finishBusy = true
        do {
            let result = try await api(cancel ? "/finish/cancel" : "/finish",
                                       ["date": recordDate, "flight": recordFlight, "expected": fields])
            if run == generation { receiveFinish(result["finish"] as? [String: Any]) }
        } catch {
            status = failed(error)
        }
        finishBusy = false
    }

    /// Quick task: Save button.
    func quickSave() async {
        if await flush() { status = "All changes saved." }
    }

    /// Quick task: × (flush first, like closeQuick).
    func closeQuick() async {
        if !drafts.isEmpty, !(await flush()) { return }
        onQuickClose?()
    }

    // MARK: Contacts

    func saveContacts() async {
        guard !savingContacts, canEditContacts else { return }
        savingContacts = true
        let rows: [[String: Any]] = contactRows.map { ["name": $0.name, "phone": contactDrafts[$0.name] ?? $0.phone] }
        do {
            let result = try await api("/contacts", ["revision": contactRevision, "rows": rows])
            applyContacts(result)
            contactStatus = "Contacts saved."
        } catch {
            contactStatus = "Not saved: " + failed(error)
        }
        savingContacts = false
    }

    // MARK: Employee sheet

    func refreshEmployeeSheet() {
        guard employeeView, quick == nil else { employeeHTML = nil; employeeKey = ""; return }
        let key = recordDate + "|" + recordFlight + "|" + recordDirection
        if key != employeeKey { employeeKey = key; employeeHTML = nil; employeeError = nil; employeeTeam = "counter" }
        employeeRun += 1
        let run = employeeRun
        let membership = recordDirection == "departure" ? "membership-elite-short-v1" : ""
        let path = "/briefing-api/employee-sheet?date=" + BriefingJSON.query(recordDate) + "&flight=" + BriefingJSON.query(recordFlight)
            + "&direction=" + BriefingJSON.query(recordDirection) + "&membershipUi=" + BriefingJSON.query(membership)
        Task {
            do {
                let data = try await request(path, nil).object
                guard run == employeeRun else { return }
                let html = BriefingJSON.string(data["html"])
                if html != employeeHTML { employeeHTML = html }
                employeeError = nil
            } catch {
                if run == employeeRun { employeeHTML = nil; employeeError = "Briefing could not be loaded: " + failed(error) }
            }
        }
    }

    // MARK: Reference

    private func loadReference() async {
        do {
            let result = try await request("/briefing-api/reference", nil).object
            if !refDirty { applyReference(result) }
            refCanEdit = BriefingJSON.bool(result["canEdit"])
        } catch {
            refLoaded = false
        }
    }

    private func applyReference(_ result: [String: Any]) {
        refRevision = result["revision"] ?? 0
        var values: [String: String] = [:]
        for (key, value) in (result["values"] as? [String: Any]) ?? [:] { values[key] = BriefingReference.englishLabel(BriefingJSON.string(value)) }
        refValues = values
        var boxes: [String: [BriefingBox]] = [:]
        for (key, list) in (result["boxes"] as? [String: Any]) ?? [:] {
            boxes[key] = ((list as? [[String: Any]]) ?? []).map {
                BriefingBox(id: BriefingJSON.string($0["id"]), title: BriefingJSON.string($0["title"]), text: BriefingJSON.string($0["text"]))
            }
        }
        refBoxes = boxes
    }

    func referenceText(_ node: BriefingReference.Node) -> String { refValues[node.key] ?? node.text }

    func referenceBinding(_ node: BriefingReference.Node) -> Binding<String> {
        Binding(get: { [weak self] in self?.referenceText(node) ?? node.text },
                set: { [weak self] text in
                    guard let self = self, self.refCanEdit, text != self.referenceText(node) else { return }
                    self.refValues[node.key] = text
                    self.refDirty = true
                    self.refStatus = "Unsaved changes"
                })
    }

    func boxBinding(_ section: String, _ id: String, title: Bool) -> Binding<String> {
        Binding(get: { [weak self] in
                    let box = self?.refBoxes[section]?.first { $0.id == id }
                    return (title ? box?.title : box?.text) ?? ""
                },
                set: { [weak self] text in
                    guard let self = self, self.refCanEdit, var list = self.refBoxes[section],
                          let index = list.firstIndex(where: { $0.id == id }) else { return }
                    if title { if list[index].title == text { return }; list[index].title = text }
                    else { if list[index].text == text { return }; list[index].text = text }
                    self.refBoxes[section] = list
                    self.refDirty = true
                    self.refStatus = "Unsaved changes"
                })
    }

    func addBox(_ section: String) {
        guard refCanEdit else { return }
        var list = refBoxes[section] ?? []
        list.append(BriefingBox(id: "card-" + UUID().uuidString.lowercased(), title: "New information", text: "Enter details…"))
        refBoxes[section] = list
        refDirty = true
        refStatus = "Unsaved changes"
    }

    func saveReference() async {
        guard !refSaving, refCanEdit else { return }
        refSaving = true
        var boxes: [String: Any] = [:]
        for (key, list) in refBoxes { boxes[key] = list.map { $0.json } }
        do {
            let result = try await request("/briefing-api/reference", ["revision": refRevision, "values": refValues, "boxes": boxes]).object
            applyReference(result)
            refDirty = false
            refStatus = "Changes saved."
        } catch {
            refStatus = failed(error)
        }
        refSaving = false
    }

    func openDialog(_ key: String) {
        dialog = key
        if key == "price" { flightQuote = nil; loadFlightPrices() }
        if key == "gatelead" { controlTab = "entry" }
    }

    func closeDialog() {
        priceTimer?.invalidate(); priceTimer = nil
        let wasGate = dialog == "gatelead"
        dialog = nil
        if wasGate && quick == "gate" { Task { await closeQuick() } }
    }

    /// Upgrade prices for the flight (Charge Form quote), refreshed every 5 s while Price is open.
    private func loadFlightPrices() {
        priceTimer?.invalidate()
        guard dialog == "price", loaded, recordDirection == "departure" else { return }
        let path = "/briefing-api/charge-form?date=" + BriefingJSON.query(recordDate) + "&flight=" + BriefingJSON.query(recordFlight) + "&direction=departure"
        Task {
            let quote = try? await request(path, nil).object
            guard dialog == "price" else { return }
            flightQuote = quote ?? ["prices": [String: Any](), "pricing": [String: Any]()]
            let timer = Timer(timeInterval: 5, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.loadFlightPrices() }
            }
            RunLoop.main.add(timer, forMode: .common)
            priceTimer = timer
        }
    }

    func priceText(_ id: String) -> String {
        guard let quote = flightQuote else { return "Loading…" }
        let prices = quote["prices"] as? [String: Any]
        if let amount = prices?[id] as? NSNumber, amount.doubleValue.isFinite {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = Locale(identifier: "en_US")
            formatter.maximumFractionDigits = 0
            return "$" + (formatter.string(from: NSNumber(value: amount.doubleValue.rounded())) ?? amount.stringValue)
        }
        if prices != nil, id.hasPrefix("biz"), let pricing = quote["pricing"] as? [String: Any], pricing["pax"] is NSNull {
            return "PAX unavailable"
        }
        return "Price unavailable"
    }

    // MARK: Gate Lead preview

    func loadControlPreview() async {
        controlPreviewStatus = "Loading preview…"
        do {
            if !drafts.isEmpty, !(await flush()) { throw NativeAPI.Failure.message("Save pending changes first.") }
            let run = generation
            let response = try await request("/briefing-api/control-preview" + currentKeyPath, nil)
            guard run == generation else { return }
            controlPreview = UIImage(data: response.body)
            controlPreviewStatus = ""
        } catch {
            controlPreviewStatus = failed(error)
        }
    }

    // MARK: Defaults (briefing-defaults.js)

    var defaultsAllowed: Bool {
        canEditDepartureDefaults && ["arrival", "departure"].contains(recordDirection) && direction == recordDirection && quick == nil
    }

    static func defaultsKeys(_ section: String) -> [String] {
        switch section {
        case "counter": return (59...68).flatMap { ["counterA\($0)Number", "counterA\($0)Service"] }
        case "gate": return BriefingFields.gate.map { $0.0 + "Label" }
        default: return BriefingFields.arrival.map { $0 + "Label" }
        }
    }

    func openDefaults() async {
        guard defaultsAllowed, !defaultsBusy, !moving, !clearing else { return }
        if !(await flush()) || !defaultsAllowed { return }
        defaultsGeneration += 1
        let run = defaultsGeneration
        defaultsDirection = recordDirection
        defaultsSection = defaultsDirection == "arrival" ? "arrival" : "counter"
        defaultsItems = [:]
        dialog = "defaults"
        defaultsStatus = "Loading defaults…"
        defaultsBusy = true
        do {
            var items: [String: BriefingDefaultsItem] = [:]
            for section in (defaultsDirection == "arrival" ? ["arrival"] : ["counter", "gate"]) {
                let data = try await api("/" + defaultsDirection + "-defaults?section=" + section)
                let item = defaultsItem(data, fallback: section)
                items[item.section] = item
            }
            guard run == defaultsGeneration, dialog == "defaults", defaultsAllowed else { defaultsBusy = false; return }
            defaultsItems = items
            defaultsStatus = defaultsDescription
        } catch {
            if run == defaultsGeneration { defaultsStatus = failed(error) }
        }
        defaultsBusy = false
    }

    private func defaultsItem(_ data: [String: Any], fallback: String) -> BriefingDefaultsItem {
        var values: [String: String] = [:]
        for (key, value) in (data["values"] as? [String: Any]) ?? [:] { values[key] = BriefingJSON.string(value) }
        let section = BriefingJSON.string(data["section"]).isEmpty ? fallback : BriefingJSON.string(data["section"])
        return BriefingDefaultsItem(section: section, revision: data["revision"] ?? 0, values: values,
                                    updatedAt: data["updatedAt"], updatedBy: BriefingJSON.string(data["updatedBy"]))
    }

    var defaultsDescription: String {
        guard let item = defaultsItems[defaultsSection] else { return defaultsStatus }
        if item.dirty { return "Unsaved \(defaultsSection) defaults." }
        if !BriefingJSON.isNull(item.updatedAt) { return "Saved by " + item.updatedBy + " · " + BriefingDates.local(item.updatedAt) }
        return "Edit these settings, then save this section."
    }

    func defaultsTitle(_ section: String) -> String {
        section == "arrival" ? "Arrival" : section == "counter" ? "Counter" : "Gate"
    }

    func defaultsBinding(_ key: String) -> Binding<String> {
        Binding(get: { [weak self] in
                    guard let self = self else { return "" }
                    return self.defaultsItems[self.defaultsSection]?.values[key] ?? ""
                },
                set: { [weak self] text in
                    guard let self = self, var item = self.defaultsItems[self.defaultsSection], item.values[key] != text else { return }
                    item.values[key] = text
                    item.dirty = true
                    self.defaultsItems[self.defaultsSection] = item
                    self.defaultsStatus = "Unsaved \(self.defaultsSection) defaults."
                })
    }

    func useCurrentDefaults() {
        guard defaultsAllowed, var item = defaultsItems[defaultsSection] else { return }
        for key in Self.defaultsKeys(defaultsSection) {
            item.values[key] = BriefingJSON.isNull(fields[key]) ? (BriefingFields.defaults[key] ?? "") : BriefingJSON.string(fields[key])
        }
        item.dirty = true
        defaultsItems[defaultsSection] = item
        defaultsStatus = defaultsDescription
    }

    func saveDefaults() async {
        guard !defaultsBusy, defaultsAllowed, !moving, !clearing, let item = defaultsItems[defaultsSection] else { return }
        let run = defaultsGeneration, section = defaultsSection
        defaultsBusy = true
        defaultsStatus = "Saving defaults…"
        do {
            let result = try await api("/" + defaultsDirection + "-defaults",
                                       ["section": section, "revision": item.revision, "values": item.values])
            guard run == defaultsGeneration, defaultsAllowed else { defaultsBusy = false; return }
            defaultsItems[section] = defaultsItem(result, fallback: section)
            if let fresh = try? await api(currentKeyPath) { mergeRemote(fresh) }
            defaultsStatus = defaultsTitle(section) + " defaults saved. " + (defaultsDirection == "arrival" ? "Arrival" : "Departure")
                + " briefings now use these settings."
        } catch {
            if run == defaultsGeneration { defaultsStatus = failed(error) }
        }
        defaultsBusy = false
    }

    func closeDefaults() {
        guard !defaultsBusy else { return }
        defaultsGeneration += 1
        defaultsItems = [:]
        dialog = nil
    }
}

// MARK: - Share sheet (save-briefing-photo.js: the device menu saves to Photos)

@MainActor
private enum BriefingShare {
    static func present(image: UIImage, data: Data, name: String, done: @escaping (Bool) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return }
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = window
        sheet.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1)
        sheet.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        top?.present(sheet, animated: true)
    }
}

// MARK: - Shared pieces

/// flex-wrap rows (assignment chips).
private struct BriefingFlow: Layout {
    var spacing: CGFloat = 6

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
        var rows: [[(Int, CGSize, CGFloat)]] = [[]]
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0, x + size.width > maxWidth { y += row + spacing; x = 0; row = 0; rows.append([]) }
            rows[rows.count - 1].append((index, size, x))
            x += size.width + spacing
            row = max(row, size.height)
        }
        var top: CGFloat = 0
        for line in rows {
            let height = line.map { $0.1.height }.max() ?? 0
            for (index, size, left) in line {
                subviews[index].place(at: CGPoint(x: bounds.minX + left, y: bounds.minY + top + (height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
            }
            top += height + spacing
        }
    }
}

/// .briefing-person-avatar: initials, photo on top when there is one.
private struct BriefingAvatar: View {
    let person: BriefingPerson
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().fill(Color.css(0xe4eaf7))
            Text(person.initials)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Color.css(0x213661))
            image
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.css(0xd3dbeb)))
    }

    @ViewBuilder private var image: some View {
        let avatar = person.avatar
        if avatar.hasPrefix("data:"), let comma = avatar.firstIndex(of: ","),
           let data = Data(base64Encoded: String(avatar[avatar.index(after: comma)...])), let picture = UIImage(data: data) {
            Image(uiImage: picture).resizable().scaledToFill()
        } else if !avatar.isEmpty, let url = URL(string: avatar.hasPrefix("/") ? AppScope.site + avatar : avatar) {
            AsyncImage(url: url) { phase in
                if let picture = phase.image { picture.resizable().scaledToFill() } else { Color.clear }
            }
        }
    }
}

/// An input of the page in the app's look (.briefing-panel input): light fill, 10 px corners, bold.
private struct BriefingInput: View {
    @ObservedObject var model: BriefingModel
    let field: String
    var focus: FocusState<String?>.Binding
    var placeholder = "—"
    var font: Font = BriefingStyle.arial(17, bold: true)
    var alignment: TextAlignment = .leading
    var height: CGFloat = 30
    var padding = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
    var fill = BriefingStyle.inputFill
    var border = BriefingStyle.inputBorder
    var radius: CGFloat = 10
    var color = BriefingStyle.inputText
    var keyboard: UIKeyboardType = .default

    var body: some View {
        let readOnly = model.isReadOnly(field)
        let invalid = model.invalid.contains(field)
        TextField(placeholder, text: model.binding(field))
            .font(font)
            .foregroundColor(color)
            .multilineTextAlignment(alignment)
            .keyboardType(keyboard)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .focused(focus, equals: field)
            .disabled(readOnly)
            .padding(padding)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(invalid ? BriefingStyle.invalid : border, lineWidth: invalid ? 2 : 1))
    }
}

/// A multi-line field (textarea).
private struct BriefingTextArea: View {
    @ObservedObject var model: BriefingModel
    let field: String
    var focus: FocusState<String?>.Binding
    var placeholder = ""
    var font: Font = BriefingStyle.arial(17, bold: true)
    var minHeight: CGFloat = 34
    var lines: ClosedRange<Int> = 1...20
    var fill = BriefingStyle.inputFill
    var border = BriefingStyle.inputBorder
    var color = BriefingStyle.inputText
    var radius: CGFloat = 10
    var alignment: TextAlignment = .leading
    var padding = EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)

    var body: some View {
        let invalid = model.invalid.contains(field)
        TextField(placeholder, text: model.binding(field), axis: .vertical)
            .lineLimit(lines)
            .font(font)
            .foregroundColor(color)
            .multilineTextAlignment(alignment)
            .focused(focus, equals: field)
            .disabled(model.isReadOnly(field))
            .padding(padding)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(invalid ? BriefingStyle.invalid : border, lineWidth: invalid ? 2 : 1))
    }
}

/// .briefing-notepaper: yellow lined paper, 23 px lines.
private struct BriefingNotepaper: View {
    @ObservedObject var model: BriefingModel
    let field: String
    var focus: FocusState<String?>.Binding
    let placeholder: String

    var body: some View {
        let invalid = model.invalid.contains(field)
        TextField(placeholder, text: model.binding(field), axis: .vertical)
            .lineLimit(5...40)
            .font(BriefingStyle.arial(17, bold: true))
            .lineSpacing(23 - 17 * 1.15)
            .foregroundColor(BriefingStyle.inputText)
            .focused(focus, equals: field)
            .disabled(model.isReadOnly(field))
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(
                GeometryReader { proxy in
                    Path { path in
                        var y: CGFloat = 22
                        while y < proxy.size.height {
                            path.addRect(CGRect(x: 0, y: y, width: proxy.size.width, height: 1))
                            y += 23
                        }
                    }
                    .fill(Color.css(0xe6e5ce))
                    .background(Color.css(0xfffce2))
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            )
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(invalid ? BriefingStyle.invalid : BriefingStyle.inputBorder, lineWidth: invalid ? 2 : 1))
    }
}

/// .briefing-card h2: icon in the page blue, 16 px title.
private struct BriefingCardTitle: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(BriefingStyle.accent)
                .frame(width: 20, height: 18)
            Text(title)
                .font(BriefingStyle.arial(16, bold: true))
                .foregroundColor(BriefingStyle.cardTitle)
        }
        .padding(.bottom, 12)
    }
}

/// Long press a person, then drag onto an assignment (briefing-app.js touch drag).
private struct BriefingDraggable: ViewModifier {
    let drag: BriefingDrag
    let enabled: Bool
    let text: String
    let employeeId: String?
    let fromField: String?
    let onDrop: (CGPoint) -> Void

    func body(content: Content) -> some View {
        content.gesture(gesture, including: enabled ? .all : .subviews)
    }

    private var gesture: some Gesture {
        LongPressGesture(minimumDuration: 0.28)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                guard case .second(true, let moved) = value, let location = moved?.location else { return }
                if drag.ghost == nil {
                    drag.employeeId = employeeId
                    drag.fromField = fromField
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                drag.ghost = BriefingDrag.Ghost(text: text, location: location)
                let over = drag.target(at: location)
                if drag.over != over { drag.over = over }
            }
            .onEnded { value in
                if case .second(true, let moved) = value, let location = moved?.location, drag.ghost != nil {
                    onDrop(location)
                }
                drag.ghost = nil
                drag.over = nil
            }
    }
}

// MARK: - Main page

private struct BriefingMainPage: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var nav: WebNavigator
    let drag: BriefingDrag
    var focus: FocusState<String?>.Binding

    var body: some View {
        ZStack(alignment: .top) {
            BriefingStyle.page.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    BriefingTopBar(nav: nav)
                    VStack(alignment: .leading, spacing: 0) {
                        BriefingHeading(model: model, nav: nav)
                        if let error = model.loadError, !model.loaded {
                            NativeErrorCard(title: "Briefing could not load", message: error, dark: false,
                                            retry: { model.retry() })
                                .padding(.top, 12)
                        } else if !model.loaded {
                            Text(model.status)
                                .font(BriefingStyle.arial(14))
                                .foregroundColor(Color.css(0x455473))
                                .padding(.top, 12)
                        }
                        BriefingActions(model: model, nav: nav)
                        BriefingReferenceRow(model: model)
                        if model.contentVisible {
                            if model.employeeView {
                                BriefingEmployeeSheet(model: model, focus: focus)
                                    .padding(.top, 12)
                            } else {
                                BriefingSheet(model: model, drag: drag, focus: focus)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    // Room to scroll the last assignments above the tab bar or the team sheet.
                    .padding(.bottom, model.rosterOpen ? 400 : 28 + 90)
                }
                .background(BriefingStyle.frame)
            }
            .scrollDismissesKeyboard(.interactively)
            VStack(spacing: 0) {
                Color.css(0xf9fbfd).frame(height: 0).ignoresSafeArea(edges: .top)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
        }
        .alert("Clear briefing?", isPresented: $model.confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { Task { await model.clear() } }
        } message: {
            Text("Clear all input values and assignments for \(model.recordFlight) on \(model.recordDate)? Date, flight number and contact information will stay.")
        }
    }
}

/// The workspace top bar (MUFC logo, notifications, account) as on the other workspace pages.
private struct BriefingTopBar: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var profile = BriefingProfile()

    var body: some View {
        HStack(spacing: 0) {
            AsyncImage(url: URL(string: AppScope.site + "/has/assets/mufc-logo-v1.png")) { phase in
                if let image = phase.image { image.resizable().scaledToFit() } else { Color.clear }
            }
            .frame(width: 100, height: 38, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                NotificationBell(nav: nav)
                AccountMenu(nav: nav) { avatar }
            }
        }
        .frame(height: 64)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(LinearGradient(colors: [Color.white.opacity(0.72), Color.css(0xecf0f9, 0.5)],
                                   startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .bottom) { Color.white.opacity(0.77).frame(height: 1) }
        .onAppear { profile.load() }
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color.white.opacity(0.81), Color.css(0xdee6f5, 0.64)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Color.css(0x3a5488, 0.14), radius: 6, x: 0, y: 4)
            Circle().strokeBorder(Color.white.opacity(0.93))
            ZStack {
                Circle().fill(LinearGradient(colors: [Color.css(0xfafbfe), Color.css(0xcbd7f0)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                BriefingAvatar(person: BriefingPerson(raw: ["name": profile.name, "avatar": profile.avatar]), size: 34)
            }
            .frame(width: 34, height: 34)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
            .shadow(color: Color.css(0x3e598f, 0.14), radius: 2.5, x: 0, y: 2)
        }
        .frame(width: 44, height: 44)
    }
}

@MainActor
private final class BriefingProfile: ObservableObject {
    @Published var name = ""
    @Published var avatar = ""
    private var loaded = false

    func load() {
        guard !loaded else { return }
        loaded = true
        Task {
            guard let response = try? await NativeAPI.request("/profile-api"), response.ok,
                  let profile = response.object["profile"] as? [String: Any] else { loaded = false; return }
            let nickname = BriefingJSON.string(profile["nickname"]), full = BriefingJSON.string(profile["name"])
            name = !nickname.isEmpty ? nickname : (!full.isEmpty ? full : "Account")
            avatar = BriefingJSON.string(profile["avatar"])
        }
    }
}

/// .briefing-heading: eyebrow, date, photo button, Arrival / Departure.
private struct BriefingHeading: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var nav: WebNavigator

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text("LAX / MU · OPERATIONS")
                    .font(BriefingStyle.arial(8))
                    .tracking(1)
                    .foregroundColor(Color.css(0x516283))
                    .padding(.bottom, 6)
                NativeTitle(nav: nav) {
                    Text(BriefingDates.heading(model.date))
                        .font(BriefingStyle.arial(20, bold: true))
                        .tracking(-0.8)
                        .foregroundColor(BriefingStyle.ink)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            Spacer(minLength: 0)
            if model.loaded {
                Button { Task { await model.takePhoto() } } label: {
                    AsyncImage(url: URL(string: AppScope.site + "/assets/request/camera-glossy-v1.webp")) { phase in
                        if let image = phase.image { image.resizable().scaledToFit() } else { Color.clear }
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(model.takingPhoto)
                .opacity(model.takingPhoto ? 0.55 : 1)
                .accessibilityLabel("Save briefing photo")
            }
            direction
        }
        .padding(.bottom, 2)
    }

    private var direction: some View {
        HStack(spacing: 0) {
            ForEach(["arrival", "departure"], id: \.self) { name in
                let on = model.direction == name
                Button { model.switchDirection(name) } label: {
                    Text(name == "arrival" ? "Arrival" : "Departure")
                        .font(BriefingStyle.arial(12, bold: true))
                        .foregroundColor(on ? .white : Color.css(0x44577d))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .background(
                            Group {
                                if on {
                                    Capsule().fill(LinearGradient(stops: [.init(color: Color.css(0x5684df), location: 0),
                                                                          .init(color: Color.css(0x204da7), location: 0.75)],
                                                                  startPoint: .top, endPoint: .bottom))
                                        .overlay(Capsule().strokeBorder(Color.css(0x7398e4)))
                                        .shadow(color: Color.css(0x204ca4, 0.25), radius: 4, x: 0, y: 3)
                                }
                            }
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.css(0xf2f4f9)))
        .overlay(Capsule().strokeBorder(Color.css(0xe3e8f1)))
        .fixedSize()
    }
}

/// .briefing-actions in the app: Default / Express / Clear, and a red "Not saved" (Checklist removed 2026-12-21).
private struct BriefingActions: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var nav: WebNavigator

    private var express: Bool { model.loaded && model.quick == nil && model.direction == "arrival" }
    private var anyButton: Bool { model.defaultsAllowed || express || (model.loaded && model.canClear) }

    var body: some View {
        if anyButton || (model.loaded && model.statusIsError) {
            HStack(spacing: 8) {
                if model.loaded && model.defaultsAllowed {
                    button("Default") { Task { await model.openDefaults() } }
                        .disabled(model.defaultsBusy)
                }
                if express { button("Express") { model.openDialog("express") } }
                if model.loaded && model.canClear {
                    button("Clear", color: BriefingStyle.red) {
                        guard !model.moving, !model.savingContacts, !model.clearing else { return }
                        model.confirmClear = true
                    }
                    .disabled(model.clearing)
                }
                if model.loaded && model.statusIsError {
                    Text("Not saved")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(BriefingStyle.red)
                        .lineLimit(1)
                        .briefingChip()
                        .accessibilityLabel(model.status)
                }
            }
            .padding(.top, 12)
        }
    }

    private func button(_ title: String, color: Color = Color.css(0x24365a), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(color)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .briefingChip()
        }
        .buttonStyle(.plain)
    }
}

/// The reference row (.mufc-ref-row): Membership / Important Info / Price on Departure,
/// Contact Info / Instructions / Lost and Found on Arrival.
private struct BriefingReferenceRow: View {
    @ObservedObject var model: BriefingModel

    private var items: [(key: String, title: String, icon: String, color: UInt32)] {
        model.direction == "departure"
            ? [("membership", "Membership", "person.text.rectangle", 0x2563c9), ("important", "Important Info", "info.circle", 0xe08a1e),
               ("price", "Price", "tag", 0x2e9a5e)]
            : [("contacts", "Contact Info", "phone", 0x2563c9)]
    }

    var body: some View {
        if model.loaded && model.contentVisible {
            HStack(spacing: 8) {
                ForEach(items, id: \.key) { item in
                    Button { model.openDialog(item.key) } label: {
                        // The glass pill of the Schedule page (schedPill / schedGlass).
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Color.css(item.color))
                                .frame(width: 16, height: 16)
                            Text(item.title)
                                .font(SchedStyle.font(13, .semibold))
                                .foregroundColor(SchedStyle.heading)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
                        .schedGlass(radius: 19, opacity: 0.7)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        }
    }
}

// MARK: - Sheet (tabs and panels)

private struct BriefingSheet: View {
    @ObservedObject var model: BriefingModel
    let drag: BriefingDrag
    var focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BriefingTabs(model: model)
            if model.canEditBriefing { BriefingTeamBar(model: model) }
            switch model.tab {
            case "duty": BriefingDutyPanel(model: model, drag: drag, focus: focus)
            case "time" where model.direction == "arrival": BriefingTimePanel(model: model, focus: focus)
            default: BriefingFlightPanel(model: model, focus: focus)
            }
        }
        .padding(.top, 12)
    }
}

private struct BriefingTabs: View {
    @ObservedObject var model: BriefingModel

    var body: some View {
        HStack(spacing: 0) {
            tab("flight", "Flight", icon: "airplane")
            tab("duty", "Duty", icon: "person.2.fill")
            if model.direction == "arrival" {
                tab("time", "Time", icon: "clock")
            } else {
                Button { model.openDialog("gatelead") } label: { tabLabel("GATE LEAD", icon: "list.bullet.rectangle", on: false) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white)
            .shadow(color: Color.css(0x1d3c6a, 0.06), radius: 5, x: 0, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BriefingStyle.cardBorder))
    }

    private func tab(_ name: String, _ title: String, icon: String) -> some View {
        Button { model.tab = name } label: { tabLabel(title, icon: icon, on: model.tab == name) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.tab == name ? .isSelected : [])
    }

    private func tabLabel(_ title: String, icon: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: on ? .heavy : .semibold))
            Text(title).font(.system(size: 14, weight: on ? .heavy : .semibold)).lineLimit(1)
        }
        .foregroundColor(on ? BriefingStyle.appBlue : Color.css(0x5b6e8c))
        .frame(maxWidth: .infinity, minHeight: 41, maxHeight: 41)
        .overlay(alignment: .bottom) { (on ? BriefingStyle.appBlue : Color.clear).frame(height: 3) }
        .contentShape(Rectangle())
    }
}

// MARK: - Layout helpers

/// Two grid columns in a ratio (grid-template-columns a fr b fr), both cells as tall as the row.
private struct BriefingTwoColumns: Layout {
    var first: CGFloat = 1
    var second: CGFloat = 1
    var spacing: CGFloat = 10

    private func widths(_ total: CGFloat) -> (CGFloat, CGFloat) {
        let room = max(0, total - spacing)
        let a = room * first / (first + second)
        return (a, room - a)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 340
        let (a, b) = widths(total)
        var height: CGFloat = 0
        for (index, view) in subviews.prefix(2).enumerated() {
            height = max(height, view.sizeThatFits(ProposedViewSize(width: index == 0 ? a : b, height: nil)).height)
        }
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (a, b) = widths(bounds.width)
        for (index, view) in subviews.prefix(2).enumerated() {
            let x = index == 0 ? bounds.minX : bounds.minX + a + spacing
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: index == 0 ? a : b, height: bounds.height))
        }
    }
}

/// A label column and a value column (duty rows): a share of the width, a fixed width, or at least a minimum.
private struct BriefingSplit: Layout {
    var fraction: CGFloat? = nil
    var fixed: CGFloat? = nil
    var minimum: CGFloat = 0
    var spacing: CGFloat = 8

    private func firstWidth(_ total: CGFloat) -> CGFloat {
        if let fixed = fixed { return fixed }
        if let fraction = fraction { return total * fraction }
        return max(minimum, (total - spacing) / 2)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 340
        let a = firstWidth(total), b = max(0, total - a - spacing)
        var height: CGFloat = 0
        for (index, view) in subviews.prefix(2).enumerated() {
            height = max(height, view.sizeThatFits(ProposedViewSize(width: index == 0 ? a : b, height: nil)).height)
        }
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = firstWidth(bounds.width), b = max(0, bounds.width - a - spacing)
        for (index, view) in subviews.prefix(2).enumerated() {
            let width = index == 0 ? a : b
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let x = index == 0 ? bounds.minX : bounds.minX + a + spacing
            view.place(at: CGPoint(x: x, y: bounds.midY - size.height / 2), proposal: ProposedViewSize(width: width, height: size.height))
        }
    }
}

/// Buttons keep their own colours when disabled (.finish-button:disabled{opacity:1}).
private struct BriefingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.82 : 1)
    }
}

// MARK: - Flight panel

private struct BriefingFlightPanel: View {
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            flightInformation
            passengerCard
            if model.direction == "departure" { timeChecks }
            VStack(alignment: .leading, spacing: 0) {
                BriefingCardTitle(icon: "list.bullet.rectangle", title: "Details")
                BriefingNotepaper(model: model, field: "details", focus: focus, placeholder: "Enter passenger or operational details…")
            }
            .briefingCard()
            specialCard
            etabFooter
        }
    }

    @ViewBuilder private var etabFooter: some View {
        if let source = model.etab, BriefingJSON.string(source["status"]) == "available" {
            Text("ETAB · " + BriefingDates.local(source["receivedAt"]) + " PT")
                .font(BriefingStyle.arial(14))
                .foregroundColor(Color.css(0x495a7a))
                .padding(.top, 4)
                .padding(.bottom, 10)
        }
    }

    /// Sapphire glass card: flight and gate, then four panes.
    private var flightInformation: some View {
        let departure = model.direction == "departure"
        return VStack(spacing: 7) {
            BriefingTwoColumns(first: 1.27, second: 1, spacing: 0) {
                flightCell
                gateCell
            }
            .padding(.horizontal, 4)
            BriefingTwoColumns(spacing: 7) {
                pane(departure ? "boardingTime" : "sta", departure ? "Boarding" : "STA")
                pane(departure ? "etd" : "eta", departure ? "ETD" : "ETA")
            }
            BriefingTwoColumns(spacing: 7) {
                pane("registration", "A/C Registration")
                pane("aircraftType", "A/C Type")
            }
        }
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 14, trailing: 14))
        .background(BriefingSapphire())
        .tint(.white)
    }

    private var flightCell: some View {
        HStack(spacing: 10) {
            Image(systemName: "airplane").font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                .accessibilityHidden(true)
            TextField("", text: $model.flightDraft)
                .font(.system(size: 29, weight: .heavy))
                .foregroundColor(.white)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled(true)
                .focused(focus, equals: "flight")
                .disabled(!model.canEditBriefing)
                .onSubmit { model.submitFlight() }
                .accessibilityLabel("Flight Number")
        }
        .padding(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity, alignment: .leading)
    }

    private var gateCell: some View {
        HStack(spacing: 10) {
            Text("Gate").font(.system(size: 16, weight: .semibold)).foregroundColor(Color.css(0xdfe8f7)).fixedSize()
            TextField("", text: model.binding("gate"), prompt: BriefingSapphire.prompt)
                .font(.system(size: 29, weight: .heavy))
                .foregroundColor(Color.css(0xf5d99a))
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.characters)
                .focused(focus, equals: "gate")
                .disabled(model.isReadOnly("gate"))
                .accessibilityLabel("Gate")
        }
        .padding(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 4))
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            LinearGradient(stops: [.init(color: Color.css(0xc1e4ff, 0.03), location: 0), .init(color: Color.css(0xc1e4ff, 0.46), location: 0.22),
                                   .init(color: Color.css(0xc1e4ff, 0.4), location: 0.8), .init(color: Color.css(0xc1e4ff, 0.03), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 1.5, height: 34)
        }
    }

    private func pane(_ field: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color.css(0xdfe8f7))
                .lineLimit(1)
                .accessibilityHidden(true)
            TextField("", text: model.binding(field), prompt: BriefingSapphire.prompt)
                .font(.system(size: 21, weight: .bold))
                .foregroundColor(.white)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .focused(focus, equals: field)
                .disabled(model.isReadOnly(field))
                .accessibilityLabel(label)
        }
        .padding(.vertical, 8)
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(BriefingSapphire.Pane(invalid: model.invalid.contains(field)))
        .contentShape(Rectangle())
        .onTapGesture { if !model.isReadOnly(field) { focus.wrappedValue = field } }
    }

    // .briefing-info: Passenger Information (Arrival) or PAX Booking (Departure).
    @ViewBuilder private var passengerCard: some View {
        if model.direction == "departure" {
            VStack(alignment: .leading, spacing: 0) {
                BriefingCardTitle(icon: "info.circle", title: "PAX Booking")
                BriefingBookingTable(model: model, focus: focus)
            }
            .briefingCard()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                BriefingCardTitle(icon: "info.circle", title: "Passenger Information")
                HStack(alignment: .top, spacing: 5) {
                    infoField("pax", "TTL PAX")
                    infoField("crew", "Crew")
                    infoField("rushBags", "Rush Bags")
                }
            }
            .briefingCard()
        }
    }

    private func infoField(_ field: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(BriefingStyle.arial(14)).foregroundColor(BriefingStyle.ink).lineLimit(1)
            BriefingInput(model: model, field: field, focus: focus, alignment: .trailing, height: 27,
                          padding: EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 12))
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.css(0xf3f5fa)))
    }

    private var timeChecks: some View {
        let checks = BriefingFields.timeChecks(model.recordDate.isEmpty ? model.date : model.recordDate)
        return HStack(alignment: .top, spacing: 8) {
            ForEach(checks, id: \.0) { check in
                VStack(alignment: .leading, spacing: 7) {
                    Text(check.0)
                        .font(BriefingStyle.arial(11))
                        .foregroundColor(Color.css(0x45577a))
                        .frame(minHeight: 24, alignment: .topLeading)
                    Text(check.1)
                        .font(BriefingStyle.arial(15, bold: true))
                        .foregroundColor(Color.css(0x193265))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .briefingCard(padding: EdgeInsets(top: 10, leading: 7, bottom: 10, trailing: 7))
            }
        }
    }

    // .passenger-information: Special Information (editors; employees see the summary sheet).
    @ViewBuilder private var specialCard: some View {
        if model.canEditBriefing {
            VStack(alignment: .leading, spacing: 0) {
                BriefingCardTitle(icon: "figure.roll", title: "Special Information")
                if model.direction == "departure" {
                    departureSpecials
                } else {
                    arrivalSpecials
                }
            }
            .briefingCard()
        }
    }

    private var arrivalSpecials: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    Color.clear.frame(width: 54, height: 20)
                    Text("Business").frame(maxWidth: .infinity)
                    Text("Economy").frame(maxWidth: .infinity)
                }
                .font(BriefingStyle.arial(13))
                .foregroundColor(Color.css(0x4a5b7f))
                ForEach(["wchr", "wchc"], id: \.self) { code in
                    HStack(spacing: 3) {
                        Text(code.uppercased())
                            .font(BriefingStyle.arial(14))
                            .foregroundColor(Color.css(0x293b5f))
                            .padding(.leading, 5)
                            .frame(width: 54, alignment: .leading)
                        BriefingInput(model: model, field: code + "Business", focus: focus, alignment: .center, height: 30)
                        BriefingInput(model: model, field: code + "Economy", focus: focus, alignment: .center, height: 30)
                    }
                    .frame(minHeight: 38)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.css(0xf4f6fb)))
                }
            }
            VStack(spacing: 5) {
                ForEach([("um", "UM"), ("vip", "VIP/CIP"), ("avih", "AVIH")], id: \.0) { item in
                    HStack(spacing: 5) {
                        Text(item.1).font(BriefingStyle.arial(14)).foregroundColor(BriefingStyle.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        BriefingInput(model: model, field: item.0, focus: focus, alignment: .center, height: 30)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.leading, 5)
                    .frame(minHeight: 38)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.css(0xf4f6fb)))
                }
            }
        }
    }

    private var departureSpecials: some View {
        let items = BriefingFields.departureSpecials
        let starts = Array(stride(from: 0, to: items.count, by: 2))
        return VStack(spacing: 5) {
            ForEach(starts, id: \.self) { start in
                BriefingTwoColumns(spacing: 12) {
                    specialCell(items[start])
                    if start + 1 < items.count { specialCell(items[start + 1]) } else { Color.clear.frame(height: 1) }
                }
            }
        }
    }

    private func specialCell(_ item: (String, String)) -> some View {
        HStack(spacing: 4) {
            Text(item.1).font(BriefingStyle.arial(14)).foregroundColor(BriefingStyle.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            BriefingInput(model: model, field: item.0, focus: focus, alignment: .center, height: 30)
                .frame(minWidth: 45, maxWidth: .infinity)
        }
    }
}

/// The flight card's sapphire glass background (colours and stops from the design's SVG, 560 x 310).
private struct BriefingSapphire: View {
    static let prompt = Text("—").foregroundColor(Color.white.opacity(0.5))

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack {
            LinearGradient(stops: Self.stops([(0x07336b, 1, 0), (0x102d54, 1, 0.42), (0x154c93, 1, 0.72), (0x216fc0, 1, 1)]),
                           startPoint: .bottomLeading, endPoint: .topTrailing)
            EllipticalGradient(stops: Self.stops([(0x061c3c, 0.4, 0), (0x102d54, 0.18, 0.7), (0x112e56, 0, 1)]),
                               center: UnitPoint(x: 0.17, y: 0.49), startRadiusFraction: 0, endRadiusFraction: 0.73)
            EllipticalGradient(stops: Self.stops([(0x35b4ff, 0.85, 0), (0x277ce0, 0.48, 0.28), (0x1777c9, 0.08, 0.72), (0x176bc0, 0, 1)]),
                               center: .bottomTrailing, startRadiusFraction: 0, endRadiusFraction: 0.8)
                .scaleEffect(x: 1, y: 0.76, anchor: .bottom)
            LinearGradient(stops: Self.stops([(0x75c8ff, 0.45, 0), (0x429deb, 0.12, 0.12), (0x255b96, 0, 0.42), (0x0a294d, 0.11, 1)]),
                           startPoint: .top, endPoint: .bottom)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(stops: Self.stops([(0xd2eeff, 0.64, 0), (0x92c0ee, 0.24, 0.24), (0xbfe2ff, 0.09, 0.68), (0xa1dcff, 0.42, 1)]),
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.3))
        .background(shape.fill(Color.css(0x102d54)).shadow(color: Color.css(0x0f2a5a, 0.22), radius: 9, x: 0, y: 5))
        .accessibilityHidden(true)
    }

    private static func stops(_ list: [(UInt32, Double, CGFloat)]) -> [Gradient.Stop] {
        list.map { Gradient.Stop(color: Color.css($0.0, $0.1), location: $0.2) }
    }

    /// One glass pane.
    struct Pane: View {
        let invalid: Bool

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            let edge = LinearGradient(stops: BriefingSapphire.stops([(0xa6d5ff, 0.37, 0), (0x8cbcf2, 0.22, 0.25), (0xd9eeff, 0.1, 0.75), (0x91c8ff, 0.24, 1)]),
                                      startPoint: .top, endPoint: .bottom)
            shape.fill(LinearGradient(stops: BriefingSapphire.stops([(0x80b3dc, 0.27, 0), (0x79a6d7, 0.18, 0.42), (0x659ce2, 0.16, 0.81), (0x81c3ff, 0.24, 1)]),
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(edge, lineWidth: 1.3))
                .overlay(shape.strokeBorder(invalid ? Color.css(0xff8a94) : Color.clear, lineWidth: 2))
        }
    }
}

/// .booking-table (PAX Booking): F / J / Y rows, TTL PAX and the load factor ring.
private struct BriefingBookingTable: View {
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding

    var body: some View {
        let totals = BriefingFields.booking { model.value($0) }
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Cabin").frame(width: 48)
                Text("Config").frame(maxWidth: .infinity)
                Text("PAX").frame(maxWidth: .infinity)
                Text("INF").frame(maxWidth: .infinity)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Color.css(0x6b7a92))
            .padding(.horizontal, 6)
            ForEach(["F", "J", "Y"], id: \.self) { cabin in
                HStack(spacing: 8) {
                    Text(cabin)
                        .font(BriefingStyle.arial(18, bold: true))
                        .foregroundColor(Color.css(0x1d3c6a))
                        .frame(width: 48, height: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.css(0xe3eefc)))
                    ForEach(["config", "booking", "infant"], id: \.self) { prefix in
                        BriefingInput(model: model, field: prefix + cabin, focus: focus, font: BriefingStyle.arial(18, bold: true),
                                      alignment: .center, height: 32, keyboard: .numberPad)
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xfbfcff)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0xe8eef7)))
            }
            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    Text("TTL PAX").font(.system(size: 13, weight: .semibold))
                    Text("\(totals.pax) + \(totals.infants)")
                        .font(.system(size: 23, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundColor(BriefingStyle.ink)
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                Rectangle().fill(Color.css(0xb4c2d8)).frame(width: 1, height: 40)
                BriefingLoadRing(shares: totals.shares)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 8)
        }
        .padding(.top, 8)
    }
}

/// Passengers as a share of the seats, in 20 blocks coloured by cabin: First red, Business blue,
/// Economy dark grey. It fills each time it scrolls into view, and moves when a number changes.
private struct BriefingLoadRing: View {
    let shares: [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    private static let colors: [Color] = [.css(0xd8383d), .css(0x2488ee), .css(0x47505e)]
    private static let size: CGFloat = 76, width: CGFloat = 9, gap: CGFloat = 2.4

    private var text: String { String(format: "%.1f%%", shares.reduce(0, +) * 100) }

    /// The blocks: gaps are cut out of the ring. The ring starts with a block, so that a cabin with
    /// only a few passengers is not hidden by a gap.
    private var blocks: some View {
        let step = CGFloat.pi * (Self.size - Self.width) / 20
        return Circle()
            .stroke(style: StrokeStyle(lineWidth: Self.width, dash: [step - Self.gap, Self.gap]))
    }

    /// Where a cabin's part of the ring starts and ends (a full flight is one turn). First is small:
    /// even one passenger gets a stripe that can be seen.
    private func edge(_ index: Int) -> CGFloat {
        let total = shares.reduce(0, +)
        var end = shares.prefix(index).reduce(0, +)
        if index == 1, end > 0 { end = min(total, max(end, 0.016)) }
        return CGFloat(min(1, max(0, end)) * progress)
    }

    var body: some View {
        ZStack {
            ZStack {
                Circle().stroke(Color.css(0xdfe7f3), lineWidth: Self.width)
                ForEach(0..<3, id: \.self) { index in
                    Circle().trim(from: edge(index), to: edge(index + 1))
                        .stroke(Self.colors[index], lineWidth: Self.width)
                }
            }
            .mask(blocks)
            // Half a gap further, so that the last gap is at the top.
            .rotationEffect(.degrees(-90 + Double(Self.gap / (Self.size - Self.width)) * 180 / .pi))
            .padding(Self.width / 2)
            Text(text)
                .font(.system(size: 14, weight: .heavy))
                .foregroundColor(Color.css(0x1f5fae))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
        }
        .frame(width: Self.size, height: Self.size)
        .animation(reduceMotion ? nil : .easeOut(duration: 1), value: progress)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: shares)
        .background(GeometryReader { proxy in
            // Above the tab bar: the page lays out the ring before it is scrolled to.
            let seen = proxy.frame(in: .global).midY < UIScreen.main.bounds.height - 90
            Color.clear
                .onAppear { progress = seen ? 1 : 0 }
                .onChange(of: seen) { progress = $0 ? 1 : 0 }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Load factor \(text)")
    }
}

// MARK: - Duty panel

private struct BriefingDutyPanel: View {
    @ObservedObject var model: BriefingModel
    let drag: BriefingDrag
    var focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BriefingCardTitle(icon: "person.2.fill", title: "Team Assignment")
            if model.direction == "arrival" {
                ForEach(BriefingFields.arrivalRoles, id: \.0) { role in
                    BriefingDutyRow(model: model, drag: drag, focus: focus, field: role.0, kind: .plain(arrivalLabel(role)))
                }
            } else {
                switcher
                if model.assignmentTab == "counter" {
                    ForEach(BriefingFields.counter, id: \.0) { item in
                        BriefingDutyRow(model: model, drag: drag, focus: focus, field: item.0, kind: counterKind(item))
                    }
                } else {
                    ForEach(Array(BriefingFields.gate.enumerated()), id: \.element.0) { index, item in
                        BriefingDutyRow(model: model, drag: drag, focus: focus, field: item.0, kind: .gate(index + 1))
                    }
                }
            }
        }
        .briefingCard()
    }

    private func arrivalLabel(_ role: (String, String)) -> String {
        let custom = BriefingJSON.string(model.fields[role.0 + "Label"])
        return custom.isEmpty ? role.1 : custom
    }

    private func counterKind(_ item: (String, String)) -> BriefingDutyKind {
        if item.0.hasPrefix("counterA") { return .counter }
        return .plain(item.0 == "counterSupervisor" ? "On Duty" : item.1)
    }

    private var switcher: some View {
        HStack(spacing: 4) {
            ForEach(["counter", "gate"], id: \.self) { name in
                switchButton(name)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0xeef2f8)))
        .padding(.bottom, 14)
    }

    private func switchButton(_ name: String) -> some View {
        let on = model.assignmentTab == name
        return Button { model.assignmentTab = name } label: {
            Text(name == "counter" ? "Counter" : "Gate")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(on ? .white : Color.css(0x4a5b78))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? BriefingStyle.appBlue : Color.clear)
                    .shadow(color: on ? Color.css(0x1d5fb4, 0.25) : .clear, radius: 5, x: 0, y: 4))
        }
        .buttonStyle(.plain)
    }
}

private enum BriefingDutyKind {
    case plain(String)
    case counter
    case gate(Int)
}

/// One duty: its name, the assigned people (chips), and the search field / add button.
private struct BriefingDutyRow: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var drag: BriefingDrag
    var focus: FocusState<String?>.Binding
    let field: String
    let kind: BriefingDutyKind
    @State private var adding = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 38)
            .overlay(alignment: .bottom) { BriefingStyle.rowLine.frame(height: 1) }
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.css(0x3a72c9), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .padding(-2)
                    .opacity(drag.over == field ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .onTapGesture { if model.selectedPerson != nil { model.selectedToSlot(field) } }
            .modifier(BriefingDropMarker(field: field, enabled: model.canEditBriefing))
            .onChange(of: names.count) { _ in adding = false }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .plain(let label):
            BriefingSplit(fraction: 0.38, spacing: 8) {
                Text(label)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color.css(0x1c2b45))
                    .frame(maxWidth: .infinity, alignment: .leading)
                cell
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 4)
        case .counter:
            BriefingSplit(minimum: 125, spacing: 8) {
                counterEditors
                cell
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 4)
        case .gate(let index):
            BriefingSplit(fixed: 118, spacing: 8) {
                gateRole(index)
                cell
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
    }

    private var names: [String] { BriefingFields.assignmentNames(model.fields[field]) }

    private var cell: some View {
        let editable = model.canEditBriefing
        let list = names
        let single = BriefingFields.arrival.contains(field)
        return VStack(alignment: .leading, spacing: 4) {
            if !list.isEmpty {
                BriefingFlow(spacing: 6) {
                    ForEach(list, id: \.self) { name in chip(name, editable: editable) }
                    if editable {
                        Button { adding = true; focus.wrappedValue = "duty:" + field } label: {
                            Text(single ? "↔" : "+")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(Color.css(0x2b3d5c))
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(Color.white))
                                .overlay(Circle().strokeBorder(Color.css(0xcfd9e8)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel((single ? "Replace employee in " : "Add employee to ") + field)
                    }
                }
            }
            if editable && (list.isEmpty || adding) {
                search
            }
            if focus.wrappedValue == "duty:" + field {
                suggestions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ name: String, editable: Bool) -> some View {
        let person = model.person(named: name)
        let shown = person.nickname.isEmpty ? name : person.nickname
        let id: String? = person.id.isEmpty ? nil : person.id
        return HStack(spacing: 6) {
            BriefingAvatar(person: person, size: 26)
            Text(shown)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(BriefingStyle.inputText)
                .lineLimit(1)
                .fixedSize()
            if editable {
                Button { Task { await model.move(employeeId: id, from: field, to: nil) } } label: {
                    Text("×")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color.css(0x3a4f7a))
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.css(0xf0f3f9)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove " + name)
            }
        }
        .padding(.leading, 3)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(Capsule().fill(Color.white).shadow(color: Color.css(0x1d3c6a, 0.08), radius: 2, x: 0, y: 1))
        .overlay(Capsule().strokeBorder(BriefingStyle.inputBorder))
        .modifier(BriefingDraggable(drag: drag, enabled: editable, text: shown, employeeId: id, fromField: field,
                                    onDrop: { point in model.drop(drag, at: point) }))
    }

    private var search: some View {
        let invalid = model.invalid.contains(field)
        return TextField("Search or drag employee", text: model.searchBinding(field))
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(BriefingStyle.inputText)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .focused(focus, equals: "duty:" + field)
            .onSubmit { if model.selectedPerson != nil { model.selectedToSlot(field) } }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(BriefingStyle.inputFill))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(invalid ? BriefingStyle.invalid : BriefingStyle.inputBorder, lineWidth: invalid ? 2 : 1))
    }

    @ViewBuilder private var suggestions: some View {
        let query = (model.search[field] ?? "").trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            let found = model.suggestions(field)
            VStack(alignment: .leading, spacing: 0) {
                if found.isEmpty {
                    Text("No matching employee. Select an existing employee.")
                        .font(BriefingStyle.arial(14))
                        .foregroundColor(Color.css(0x172644))
                        .padding(9)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(found) { person in
                                suggestion(person)
                            }
                        }
                    }
                    .frame(maxHeight: 190)
                }
            }
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.css(0xbcccec)))
        }
    }

    private func suggestion(_ person: BriefingPerson) -> some View {
        Button {
            focus.wrappedValue = nil
            Task { await model.move(employeeId: person.id, from: nil, to: field) }
        } label: {
            Text(person.name)
                .font(BriefingStyle.arial(15))
                .foregroundColor(Color.css(0x172644))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // Counter: the counter number badge and the service type.
    private var counterEditors: some View {
        let number = Int(field.dropFirst("counterA".count)) ?? 59
        let colors: [UInt32]
        switch number {
        case 64...66: colors = [0x2cbd85, 0x077043, 0x85dfb5]
        case 67: colors = [0xac5aff, 0x6221ac, 0xd4a5ff]
        case 68: colors = [0x283248, 0x111725, 0x5a6d93]
        default: colors = [0x2354b5, 0x193c83, 0x6a92e2]
        }
        return HStack(alignment: .center, spacing: 4) {
            TextField("", text: model.binding(field + "Number"))
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .autocorrectionDisabled(true)
                .focused(focus, equals: field + "Number")
                .disabled(model.isReadOnly(field + "Number"))
                .frame(width: 43, height: 34)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(LinearGradient(colors: [Color.css(colors[0]), Color.css(colors[1])], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: Color.css(0x2558be, 0.3), radius: 2.5))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.css(colors[2])))
            BriefingTextArea(model: model, field: field + "Service", focus: focus, font: BriefingStyle.arial(14, bold: true),
                             minHeight: 34, lines: 1...3, padding: EdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5))
        }
    }

    // Gate: coloured dot and the position name.
    private func gateRole(_ index: Int) -> some View {
        let color: UInt32
        switch index {
        case 3, 10: color = 0x8b5cf6
        case 4, 5, 6, 7, 12: color = 0x2e9a5e
        case 8, 9: color = 0xf59e0b
        default: color = 0x2f79e6
        }
        return HStack(spacing: 8) {
            Circle().fill(Color.css(color)).frame(width: 10, height: 10)
            TextField(BriefingFields.defaults[field + "Label"] ?? "", text: model.binding(field + "Label"), axis: .vertical)
                .lineLimit(1...3)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color.css(0x1c2b45))
                .focused(focus, equals: field + "Label")
                .disabled(model.isReadOnly(field + "Label"))
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
    }
}

/// Reports a duty row as a drop target (editors only).
private struct BriefingDropMarker: ViewModifier {
    let field: String
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.briefingDropTarget(field) } else { content }
    }
}

// MARK: - Time panel (Arrival)

private struct BriefingTimePanel: View {
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                BriefingCardTitle(icon: "clock", title: "Time Record")
                BriefingTimeFields(model: model, focus: focus)
            }
            .briefingCard()
            VStack(alignment: .leading, spacing: 0) {
                Text("Notes")
                    .font(BriefingStyle.arial(16, bold: true))
                    .foregroundColor(BriefingStyle.cardTitle)
                    .padding(.bottom, 12)
                BriefingNotepaper(model: model, field: "notes", focus: focus, placeholder: "Enter arrival notes…")
            }
            .briefingCard()
            BriefingFinishBar(model: model)
                .padding(.top, 16)
        }
    }
}

private struct BriefingTimeFields: View {
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding
    var labelColor = Color.css(0x42506c)

    var body: some View {
        let items = BriefingFields.timeFields
        let starts = Array(stride(from: 0, to: items.count, by: 2))
        VStack(spacing: 12) {
            ForEach(starts, id: \.self) { start in
                BriefingTwoColumns(spacing: 12) {
                    cell(items[start])
                    if start + 1 < items.count { cell(items[start + 1]) } else { Color.clear.frame(height: 1) }
                }
            }
        }
    }

    private func cell(_ item: (String, String)) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.1).font(BriefingStyle.arial(14)).foregroundColor(labelColor)
            BriefingInput(model: model, field: item.0, focus: focus, height: 40)
        }
    }
}

/// .briefing-finish: Finish (countdown, Completed), Cancel, status; Save in a quick task.
private struct BriefingFinishBar: View {
    @ObservedObject var model: BriefingModel

    var body: some View {
        let state = model.finishState
        let pending = state == "pending", processing = state == "processing", complete = state == "completed"
        let left = model.finishLeft
        BriefingFlow(spacing: 12) {
            if model.quick != nil {
                Button { Task { await model.quickSave() } } label: {
                    Text("Save")
                        .font(BriefingStyle.arial(15))
                        .foregroundColor(Color.css(0x1c3668))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 20)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0x82a0da)))
                }
                .buttonStyle(BriefingPressStyle())
            }
            Button { Task { await model.finishAction(cancel: false) } } label: {
                finishLabel(complete: complete)
            }
            .buttonStyle(BriefingPressStyle())
            .disabled(model.finishBusy || pending || processing || complete)
            if pending && left > 0 {
                Button { Task { await model.finishAction(cancel: true) } } label: {
                    Text("Cancel")
                        .font(BriefingStyle.arial(15))
                        .foregroundColor(Color.css(0x1b3260))
                        .padding(.vertical, 9)
                        .padding(.horizontal, 16)
                        .background(Capsule().fill(Color.white))
                        .overlay(Capsule().strokeBorder(Color.css(0xd2d7e2)))
                }
                .buttonStyle(BriefingPressStyle())
                .disabled(model.finishBusy)
            }
            if !model.finishMessage.isEmpty {
                Text(model.finishMessage)
                    .font(BriefingStyle.arial(12))
                    .foregroundColor(Color.css(0x415273))
            }
        }
    }

    private func finishLabel(complete: Bool) -> some View {
        let fill = complete
            ? LinearGradient(colors: [Color.css(0x68d99a), Color.css(0x16a45c)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(stops: [.init(color: Color.css(0x6d94e3), location: 0), .init(color: Color.css(0x204da7), location: 0.48),
                                     .init(color: Color.css(0x1d4697), location: 1)], startPoint: .top, endPoint: .bottom)
        return Text(model.finishTitle)
            .font(BriefingStyle.arial(15, bold: true))
            .foregroundColor(.white)
            .padding(.vertical, 12)
            .padding(.horizontal, 28)
            .frame(minWidth: 112)
            .background(Capsule().fill(fill).shadow(color: Color.css(0x1b408b, 0.19), radius: 4, x: 0, y: 3))
            .overlay(Capsule().strokeBorder(complete ? Color.css(0x9be3b9) : Color.css(0x86a7e8)))
    }
}

// MARK: - Today's Team (the bar under the tabs and the sheet from the bottom)

private extension BriefingModel {
    func toggleTeam() { withAnimation(.easeOut(duration: 0.25)) { rosterOpen.toggle() } }
}

/// Team (13), the first faces and an arrow: opens the sheet.
private struct BriefingTeamBar: View {
    @ObservedObject var model: BriefingModel

    var body: some View {
        Button { model.toggleTeam() } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill").font(.system(size: 17, weight: .semibold)).foregroundColor(BriefingStyle.accent)
                Text("Team (\(model.people.count))").font(BriefingStyle.system(16, .bold)).foregroundColor(BriefingStyle.ink)
                Spacer(minLength: 8)
                HStack(spacing: -9) {
                    ForEach(model.people.prefix(4)) { person in
                        BriefingAvatar(person: person, size: 30).overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                    }
                }
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundColor(BriefingStyle.ink)
                    .rotationEffect(.degrees(model.rosterOpen ? 180 : 0))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.css(0xf0f4fb)))
                    .overlay(Circle().strokeBorder(Color.css(0xdfe7f2)))
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                .shadow(color: Color.css(0x1d3c6a, 0.07), radius: 6, x: 0, y: 3))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BriefingStyle.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Team, \(model.people.count) people")
        .accessibilityValue(model.rosterOpen ? "Expanded" : "Collapsed")
    }
}

/// The team in two columns with shifts. The page behind stays usable: tap a person and then an
/// assignment, or long press and drag. It stays open while the page scrolls.
private struct BriefingTeamSheet: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var drag: BriefingDrag
    private let rowHeight: CGFloat = 38
    private let rowGap: CGFloat = 5

    /// A person is being dragged out of the sheet: it moves away, so every assignment can be reached.
    private var draggingOut: Bool { drag.ghost != nil && drag.fromField == nil }

    var body: some View {
        if model.canEditBriefing && model.contentVisible {
            GeometryReader { proxy in
                ZStack(alignment: .bottom) {
                    Color.clear.allowsHitTesting(false)
                    if model.rosterOpen {
                        sheet(maxList: proxy.size.height * 0.42)
                            .offset(y: draggingOut ? proxy.size.height * 0.75 : 0)
                            .animation(.easeOut(duration: 0.2), value: draggingOut)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private func sheet(maxList: CGFloat) -> some View {
        // Down the left column first, then the right one.
        let half = (model.people.count + 1) / 2
        let list = CGFloat(half) * (rowHeight + rowGap) + (model.rosterStatus.isEmpty ? 0 : 40)
        let today = model.recordDate == BriefingDates.today()
        return VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(Color.css(0x9fb0cc)).frame(width: 44, height: 5).padding(.top, 8).padding(.bottom, 6)
                HStack(spacing: 9) {
                    Image(systemName: "person.2.fill").font(.system(size: 17, weight: .semibold)).foregroundColor(BriefingStyle.accent)
                    Text((today ? "Today’s Team" : "Working Team") + " (\(model.people.count))")
                        .font(BriefingStyle.system(17, .bold)).foregroundColor(BriefingStyle.ink)
                    if !today { Text(model.recordDate).font(BriefingStyle.system(12)).foregroundColor(Color.css(0x505f7e)) }
                    Spacer(minLength: 0)
                    Button { model.toggleTeam() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(BriefingStyle.ink)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white))
                            .overlay(Circle().strokeBorder(Color.css(0xdfe7f2)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
            }
            .padding(.bottom, 10)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.height > 40, model.rosterOpen { model.toggleTeam() } })
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: rowGap) {
                    HStack(alignment: .top, spacing: 10) {
                        column(Array(model.people.prefix(half)))
                        column(Array(model.people.dropFirst(half)))
                    }
                    if !model.rosterStatus.isEmpty {
                        Text(model.rosterStatus)
                            .font(BriefingStyle.system(13))
                            .foregroundColor(Color.css(0x505f7e))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(height: min(max(list, 40), maxList))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.css(0x204da7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .opacity(drag.over == "roster" ? 1 : 0)
                    .allowsHitTesting(false)
            )
        }
        .padding(EdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16))
        .frame(maxWidth: .infinity)
        .background(
            BriefingSheetTop(radius: 28)
                .fill(LinearGradient(colors: [Color.css(0xf7f9fe), Color.css(0xe8eef9)], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.css(0x1b2f5a, 0.25), radius: 18, x: 0, y: -6)
                .ignoresSafeArea(edges: .bottom)
        )
        .briefingDropTarget("roster")
    }

    private func column(_ people: [BriefingPerson]) -> some View {
        VStack(spacing: rowGap) { ForEach(people) { person in row(person) } }
            .frame(maxWidth: .infinity, alignment: .top)
    }

    private func row(_ person: BriefingPerson) -> some View {
        let on = model.selectedPerson == person.id
        return HStack(spacing: 8) {
            BriefingAvatar(person: person, size: 28)
            Text(person.display)
                .font(BriefingStyle.system(15, .medium))
                .foregroundColor(BriefingStyle.ink)
                .lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            shift(person)
        }
        .padding(.horizontal, 6)
        .frame(height: rowHeight)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(on ? Color.css(0xe3edfd) : Color.white.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(on ? Color.css(0x204da7) : Color.css(0xe4e9f4)))
        .contentShape(Rectangle())
        // The long press must be the inner gesture: an inner tap takes priority over an outer
        // gesture, so with the tap inside, a long press only selected the person and never dragged.
        .modifier(BriefingDraggable(drag: drag, enabled: true, text: person.display, employeeId: person.id, fromField: nil,
                                    onDrop: { point in model.drop(drag, at: point) }))
        .onTapGesture { model.selectedPerson = person.id; model.rosterStatus = "" }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func shift(_ person: BriefingPerson) -> some View {
        let hex = person.shiftColor.hasPrefix("#") ? String(person.shiftColor.dropFirst()) : ""
        let value = UInt32(hex, radix: 16) ?? 0xeeeeee
        let light = (Double((value >> 16) & 0xff) * 299 + Double((value >> 8) & 0xff) * 587 + Double(value & 0xff) * 114) / 1000 > 145
        return Text(person.shift.isEmpty ? "—" : person.shift)
            .font(BriefingStyle.arial(12, bold: true))
            .foregroundColor(light ? Color.css(0x17202d) : .white)
            .padding(.horizontal, 4)
            .frame(minWidth: 34, minHeight: 26, maxHeight: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.css(value)))
            .accessibilityLabel(person.name + " shift " + (person.shift.isEmpty ? "Not scheduled" : person.shift))
    }
}

/// Rounded at the top only; the bottom runs to the edge of the screen.
private struct BriefingSheetTop: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

// MARK: - Quick task (opened from Flights with ?quick=arrival|gate)

private struct BriefingQuickPage: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var nav: WebNavigator
    let drag: BriefingDrag
    var focus: FocusState<String?>.Binding
    let quick: String

    var body: some View {
        ZStack(alignment: .top) {
            Color.css(0xf7f9fd).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    NativeTitle(nav: nav) {
                        Text(quick == "gate" ? "GATE LEAD" : "Arrival · " + model.flight)
                            .font(BriefingStyle.arial(19, bold: true))
                            .foregroundColor(BriefingStyle.ink)
                    }
                    Spacer()
                    BriefingCloseButton { Task { await model.closeQuick() } }
                }
                .padding(14)
                .background(Color.white)
                .overlay(alignment: .bottom) { Color.css(0xe2e7f1).frame(height: 1) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let error = model.loadError, !model.loaded {
                            NativeErrorCard(title: "Briefing could not load", message: error, dark: false,
                                            retry: { model.retry() })
                        } else if !model.loaded || model.statusIsError {
                            Text(model.status)
                                .font(BriefingStyle.arial(14))
                                .foregroundColor(model.statusIsError ? BriefingStyle.red : Color.css(0x455473))
                        }
                        if model.contentVisible && quick == "arrival" {
                            BriefingTimePanel(model: model, focus: focus)
                        }
                    }
                    .padding(10)
                    .padding(.bottom, 90)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }
}

private struct BriefingCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("×")
                .font(.system(size: 24))
                .foregroundColor(Color.css(0x344a77))
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.css(0xf0f3f9)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}

// MARK: - Employee sheet (people who cannot edit)

private struct BriefingEmployeeSheet: View {
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding
    @State private var height: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let html = model.employeeHTML {
                BriefingSheetWeb(html: html, height: $height)
                    .frame(height: height)
                    .id(model.recordDate + model.recordFlight + model.recordDirection)
                if model.recordDirection == "arrival" {
                    VStack(alignment: .leading, spacing: 0) {
                        heading("TIME RECORD")
                        BriefingTimeFields(model: model, focus: focus)
                            .padding(.bottom, 20)
                        heading("NOTES")
                        BriefingNotepaper(model: model, field: "notes", focus: focus, placeholder: "Enter arrival notes…")
                        BriefingFinishBar(model: model).padding(.top, 16)
                    }
                    .padding(16)
                    .background(Color.white)
                    .overlay(Rectangle().strokeBorder(Color.css(0xdce0e9)))
                }
            } else if let error = model.employeeError {
                Text(error)
                    .font(BriefingStyle.arial(14))
                    .foregroundColor(Color.css(0x455473))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry") { model.refreshEmployeeSheet() }
                    .font(BriefingStyle.arial(14))
                    .padding(.top, 10)
            } else {
                Text("Loading briefing…")
                    .font(BriefingStyle.arial(14))
                    .foregroundColor(Color.css(0x455473))
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(BriefingStyle.arial(13, bold: true))
            .foregroundColor(Color.css(0x183b80))
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.css(0xf0f3f9))
            .padding(.bottom, 12)
    }
}

/// Draws the sheet the server returns (HTML with an SVG price table) with the website's own
/// style sheet. Only that answer is shown: no page of the site is loaded.
private struct BriefingSheetWeb: UIViewRepresentable {
    let html: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(BriefingWeakHandler(context.coordinator), name: "height")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = context.coordinator
        context.coordinator.html = html
        view.loadHTMLString(Self.page, baseURL: URL(string: AppScope.site))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        context.coordinator.show(in: view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var html = ""
        private var ready = false
        private let height: Binding<CGFloat>

        init(height: Binding<CGFloat>) { self.height = height }

        func show(in view: WKWebView) {
            guard ready, let data = try? JSONSerialization.data(withJSONObject: [html]), let text = String(data: data, encoding: .utf8) else { return }
            view.evaluateJavaScript("show(" + text + "[0])", completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            show(in: webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = message.body as? NSNumber else { return }
            let next = CGFloat(value.doubleValue.rounded(.up))
            let binding = height
            DispatchQueue.main.async { if next > 0, abs(binding.wrappedValue - next) > 0.5 { binding.wrappedValue = next } }
        }
    }

    /// The tab handling of briefing-employee-sheet.js.
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
    <link rel="stylesheet" href="/briefing-employee-sheet.css">
    <style>body{margin:0;background:transparent;-webkit-text-size-adjust:100%}*{-webkit-tap-highlight-color:transparent}</style></head>
    <body><div id="host"></div><script>
    var host=document.getElementById('host'),team='counter',tier='platinum',cabin='business';
    function all(s,r){return [].slice.call((r||host).querySelectorAll(s));}
    function paint(){
      all('[data-employee-team]').forEach(function(b){b.setAttribute('aria-selected',String(b.dataset.employeeTeam===team));});
      all('[data-employee-team-panel]').forEach(function(p){p.hidden=p.dataset.employeeTeamPanel!==team;});
      all('[data-employee-tier]').forEach(function(b){b.setAttribute('aria-selected',String(b.dataset.employeeTier===tier));});
      all('[data-employee-tier-panel]').forEach(function(p){p.hidden=p.dataset.employeeTierPanel!==tier;
        all('[data-employee-cabin]',p).forEach(function(b){b.setAttribute('aria-pressed',String(b.dataset.employeeCabin===cabin));});
        all('[data-employee-benefits]',p).forEach(function(r){r.hidden=['all',cabin].indexOf(r.dataset.employeeBenefits)<0;});});
      size();
    }
    function size(){window.webkit.messageHandlers.height.postMessage(host.getBoundingClientRect().height);}
    function show(html){host.innerHTML=html;paint();}
    host.addEventListener('click',function(e){
      var t=e.target.closest('[data-employee-team]'),r=e.target.closest('[data-employee-tier]'),c=e.target.closest('[data-employee-cabin]');
      if(t)team=t.dataset.employeeTeam;else if(r){tier=r.dataset.employeeTier;cabin='business';}else if(c)cabin=c.dataset.employeeCabin;else return;
      paint();
    });
    new ResizeObserver(size).observe(host);
    </script></body></html>
    """
}

/// WKUserContentController keeps its handler: hold the coordinator weakly.
private final class BriefingWeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

// MARK: - Express (arrival-express.js)

/// The shared Short Connection list for an arrival: GET/POST /briefing-api/express,
/// /posters (print preview PDF), /preview + /previews/:id/pdf (email preview), /send.
@MainActor
private final class BriefingExpressModel: ObservableObject {
    struct Row: Identifiable {
        var raw: [String: Any]
        var id: String
        var name: String
        var destination: String
        var json: [String: Any] {
            var value = raw
            value["id"] = id
            value["name"] = name
            value["destination"] = destination
            return value
        }
    }

    @Published var rows: [Row] = []
    @Published var canEdit = false
    @Published var loaded = false
    @Published var eta: String?
    @Published var dirty = false
    @Published var busy = false
    @Published var status = ""
    @Published var isError = false
    @Published var mode = "list"
    @Published var pdf: Data?
    @Published var preview: [String: Any]?
    @Published var sent = false
    var onSignedOut: (() -> Void)?

    private(set) var date = ""
    private(set) var flight = ""
    private var revision: Any = 0
    private var generation = 0

    private var key: [String: Any] { ["date": date, "flight": flight] }
    private var query: String { "?date=" + BriefingJSON.query(date) + "&flight=" + BriefingJSON.query(flight) }

    func start(date: String, flight: String) {
        guard self.date != date || self.flight != flight || !loaded else { return }
        self.date = date
        self.flight = flight
        Task { await refresh() }
    }

    private func say(_ text: String, error: Bool = false) { status = text; isError = error }

    private func failed(_ error: Error) -> String {
        if case NativeAPI.Failure.signedOut = error { onSignedOut?() }
        return error.localizedDescription
    }

    private func call(_ suffix: String, _ body: [String: Any]?) async throws -> NativeAPI.Response {
        let response = try await NativeAPI.request("/briefing-api/express" + suffix, method: body == nil ? "GET" : "POST", json: body)
        guard response.ok else { throw NativeAPI.Failure.message(response.errorMessage ?? "Unable to reach the service. Please retry.") }
        return response
    }

    private func apply(_ result: [String: Any]) {
        canEdit = BriefingJSON.bool(result["canEdit"])
        revision = result["revision"] ?? 0
        eta = (result["eta"] as? [String: Any]).map { BriefingJSON.string($0["clock"]) }
        rows = (result["passengers"] as? [[String: Any]] ?? []).map {
            Row(raw: $0, id: BriefingJSON.string($0["id"]).isEmpty ? UUID().uuidString.lowercased() : BriefingJSON.string($0["id"]),
                name: BriefingJSON.string($0["name"]), destination: BriefingJSON.string($0["destination"]))
        }
        dirty = false
        loaded = true
        say(canEdit ? "Shared Arrival list · Save changes before printing or sending." : "View only · You can view and print this Arrival list.")
    }

    func refresh() async {
        generation += 1
        let run = generation
        busy = true
        say("Loading Express…")
        do {
            let result = try await call(query, nil).object
            if run == generation { apply(result) }
        } catch {
            if run == generation { say(failed(error), error: true) }
        }
        if run == generation { busy = false }
    }

    func add() {
        rows.append(Row(raw: ["seat": "", "flight": flight], id: UUID().uuidString.lowercased(), name: "", destination: ""))
        dirty = true
        say("Unsaved changes.")
    }

    func remove(_ id: String) {
        rows.removeAll { $0.id == id }
        dirty = true
        say("Unsaved changes.")
    }

    func edited() {
        dirty = true
        say("Unsaved changes.")
    }

    /// Saves unsaved changes; true when the list on the server is the one shown.
    func save() async -> Bool {
        if !dirty { return true }
        guard canEdit else { return false }
        if rows.contains(where: { $0.name.trimmingCharacters(in: .whitespaces).isEmpty || $0.destination.trimmingCharacters(in: .whitespaces).isEmpty }) {
            say("Fill in the name and destination of every passenger.", error: true)
            return false
        }
        let run = generation
        busy = true
        say("Saving Express list…")
        defer { if run == generation { busy = false } }
        do {
            var body = key
            body["revision"] = revision
            body["passengers"] = rows.map { $0.json }
            let result = try await call("", body).object
            guard run == generation else { return false }
            apply(result)
            say("Changes saved.")
            return true
        } catch {
            if run == generation { say(failed(error), error: true) }
            return false
        }
    }

    func posters() async {
        guard await save() else { return }
        let run = generation
        busy = true
        say("Preparing all passenger posters…")
        do {
            var body = key
            body["revision"] = revision
            let data = try await call("/posters", body).body
            if run == generation { pdf = data; mode = "posters"; say("Print preview ready.") }
        } catch {
            if run == generation { say(failed(error), error: true) }
        }
        if run == generation { busy = false }
    }

    func emailPreview() async {
        guard await save() else { return }
        let run = generation
        busy = true
        say("Preparing email and attachment preview…")
        do {
            var body = key
            body["revision"] = revision
            let result = try await call("/preview", body).object
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let id = BriefingJSON.string(result["id"])
            let data = try await call("/previews/" + (id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id) + "/pdf", nil).body
            guard run == generation else { return }
            preview = result
            if let next = result["eta"] as? [String: Any] { eta = BriefingJSON.string(next["clock"]) }
            sent = false
            pdf = data
            mode = "email"
            say("Email preview ready.")
        } catch {
            if run == generation { preview = nil; say(failed(error), error: true) }
        }
        if run == generation { busy = false }
    }

    func send() async {
        guard let prepared = preview, !busy, !sent else { return }
        let run = generation
        busy = true
        say("Sending email. Please wait…")
        do {
            var body = key
            body["previewId"] = prepared["id"] ?? NSNull()
            body["confirm"] = true
            let result = try await call("/send", body).object
            guard run == generation else { return }
            sent = true
            say(BriefingJSON.bool(result["alreadySent"]) ? "This application email has already been sent."
                : "Email sent to " + BriefingJSON.string(prepared["recipient"]) + ".")
        } catch {
            if run == generation { say(failed(error), error: true) }
        }
        if run == generation { busy = false }
    }

    func showList() {
        mode = "list"
        pdf = nil
        preview = nil
        sent = false
        say(canEdit ? "Shared Arrival list · Save changes before printing or sending." : "View only · You can view and print this Arrival list.")
    }

    var total: Int {
        if mode == "email", let preview = preview { return BriefingJSON.int(preview["total"]) }
        return rows.count
    }
}

/// The Express dialog (arrival only), in the Schedule glass style of the other Briefing pop-ups.
private struct BriefingExpressDialog: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var nav: WebNavigator
    let close: () -> Void
    @StateObject private var express = BriefingExpressModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ARRIVAL").font(BriefingStyle.arial(10, bold: true)).tracking(1.2).foregroundColor(Color.css(0x6a7fa6))
                    Text("Express").font(BriefingStyle.arial(20, bold: true)).foregroundColor(BriefingStyle.cardTitle)
                }
                Spacer()
                Button { if !express.busy { close() } } label: {
                    Text("×").font(.system(size: 24, weight: .semibold)).foregroundColor(Color.css(0x3a4f7a))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Express")
            }
            HStack(spacing: 8) {
                summary("Short Connection PAX", String(express.total))
                summary("Arrival", model.recordFlight + " · " + model.recordDate)
                summary("ETA · ETAB", express.eta.map { $0.isEmpty ? "Waiting for ETAB" : $0 + "L" } ?? "Waiting for ETAB")
            }
            if !express.status.isEmpty {
                Text(express.status)
                    .font(BriefingStyle.arial(12))
                    .foregroundColor(express.isError ? BriefingStyle.invalid : Color.css(0x455473))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if express.mode == "list" { list } else { previewView }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            express.onSignedOut = { [weak nav] in nav?.nativeSignedOutLocally() }
            express.start(date: model.recordDate, flight: model.recordFlight)
        }
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(BriefingStyle.arial(10)).foregroundColor(Color.css(0x5d6f92)).lineLimit(2)
            Text(value).font(BriefingStyle.arial(14, bold: true)).foregroundColor(BriefingStyle.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.8)))
    }

    private func action(_ title: String, primary: Bool = false, disabled: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(BriefingStyle.arial(13, bold: true))
                .foregroundColor(primary ? .white : BriefingStyle.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(primary ? BriefingStyle.accent : Color.white))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(primary ? Color.clear : Color.css(0xd5dce9)))
        }
        .buttonStyle(.plain)
        .disabled(disabled || express.busy)
        .opacity(disabled || express.busy ? 0.5 : 1)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if express.canEdit {
                        action("Add passenger") { express.add() }
                        action("Save changes", primary: true, disabled: !express.dirty) { Task { _ = await express.save() } }
                    }
                    action("Reload list") { Task { await express.refresh() } }
                    action("Print preview", disabled: express.rows.isEmpty) { Task { await express.posters() } }
                    if express.canEdit {
                        action("Email", disabled: express.rows.isEmpty || (express.eta ?? "").isEmpty) { Task { await express.emailPreview() } }
                    }
                }
            }
            Text("Add the passengers who need Express Connection. Destination can include the onward flight, for example DL555/JFK.")
                .font(BriefingStyle.arial(12))
                .foregroundColor(Color.css(0x5d6f92))
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(express.rows.enumerated()), id: \.element.id) { index, row in
                        passenger(index, row)
                    }
                    if express.loaded && express.rows.isEmpty {
                        Text("No Short Connection passengers have been added.")
                            .font(BriefingStyle.arial(13))
                            .foregroundColor(Color.css(0x5d6f92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func binding(_ id: String, _ key: WritableKeyPath<BriefingExpressModel.Row, String>) -> Binding<String> {
        Binding(
            get: { express.rows.first { $0.id == id }?[keyPath: key] ?? "" },
            set: { value in
                guard let index = express.rows.firstIndex(where: { $0.id == id }) else { return }
                express.rows[index][keyPath: key] = String(value.prefix(120))
                express.edited()
            }
        )
    }

    private func passenger(_ index: Int, _ row: BriefingExpressModel.Row) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(String(index + 1))
                .font(BriefingStyle.arial(13, bold: true))
                .foregroundColor(BriefingStyle.accent)
                .frame(width: 22)
            VStack(spacing: 6) {
                field("Passenger name", binding(row.id, \.name))
                field("DL555/JFK", binding(row.id, \.destination))
            }
            if express.canEdit {
                Button { express.remove(row.id) } label: {
                    Text("Remove").font(BriefingStyle.arial(12, bold: true)).foregroundColor(BriefingStyle.red)
                }
                .buttonStyle(.plain)
                .disabled(express.busy)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.85)))
    }

    private func field(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(BriefingStyle.arial(15))
            .foregroundColor(BriefingStyle.inputText)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.characters)
            .disabled(!express.canEdit || express.busy)
            .padding(.horizontal, 8)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BriefingStyle.inputFill))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(BriefingStyle.inputBorder))
    }

    private var previewView: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    action("Back to list") { express.showList() }
                    if express.mode == "posters" {
                        action("Print all", primary: true, disabled: express.pdf == nil) { if let pdf = express.pdf { BriefingPDF.print(pdf, name: "Express posters") } }
                    } else {
                        action("Send email", primary: true, disabled: express.preview == nil || express.sent) { Task { await express.send() } }
                    }
                    action("Share PDF", disabled: express.pdf == nil) {
                        if let pdf = express.pdf { BriefingPDF.share(pdf, name: "Express \(model.recordFlight) \(model.recordDate).pdf") }
                    }
                }
            }
            if express.mode == "email", let preview = express.preview {
                VStack(alignment: .leading, spacing: 4) {
                    detail("To", BriefingJSON.string(preview["recipient"]))
                    detail("Subject", BriefingJSON.string(preview["subject"]))
                    Text(BriefingJSON.string(preview["text"]))
                        .font(BriefingStyle.arial(12))
                        .foregroundColor(BriefingStyle.inputText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.85)))
            } else {
                Text("\(express.rows.count) passengers · One Letter sheet per person, printed sideways · Name and destination only.")
                    .font(BriefingStyle.arial(12))
                    .foregroundColor(Color.css(0x5d6f92))
            }
            if let pdf = express.pdf {
                BriefingPDFView(data: pdf)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(BriefingStyle.arial(12, bold: true)).foregroundColor(Color.css(0x5d6f92))
            Text(value).font(BriefingStyle.arial(12)).foregroundColor(BriefingStyle.inputText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A PDF answer from the server, shown with PDFKit.
private struct BriefingPDFView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = UIColor(white: 0.93, alpha: 1)
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.dataRepresentation() != data { view.document = PDFDocument(data: data) }
    }
}

@MainActor
private enum BriefingPDF {
    private static var top: UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        var top = (windows.first(where: { $0.isKeyWindow }) ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    static func print(_ data: Data, name: String) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = name
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true)
    }

    static func share(_ data: Data, name: String) {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        do { try data.write(to: url, options: .atomic) } catch { return }
        guard let top = top else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(sheet, animated: true)
    }
}

// MARK: - Dialogs (briefing-reference.js, briefing-defaults.js)

private struct BriefingDialogs: View {
    @ObservedObject var model: BriefingModel
    @ObservedObject var nav: WebNavigator
    var focus: FocusState<String?>.Binding

    var body: some View {
        if let key = model.dialog {
            if key == "express" {
                ZStack {
                    Color.css(0x0c162a, 0.35).ignoresSafeArea()
                    BriefingExpressDialog(model: model, nav: nav, close: close)
                        .schedGlass(radius: 24, opacity: 0.85)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 20)
                }
            } else if key == "defaults" {
                ZStack {
                    Color.css(0x152139, 0.4).ignoresSafeArea()
                    BriefingDefaultsDialog(model: model)
                        .padding(12)
                }
            } else {
                let full = model.quick == "gate"
                let glass = !full && BriefingReferenceDialog.glassKeys.contains(key)
                ZStack {
                    (full ? Color.css(0xf7f9fd) : glass ? Color.css(0x0c162a, 0.35) : Color.css(0x14213d, 0.21))
                        .ignoresSafeArea()
                        .onTapGesture { if !full { close() } }
                    if glass {
                        // Membership, Important Info and Price: the Schedule glass dialog.
                        BriefingReferenceDialog(model: model, focus: focus, key: key, close: close)
                            .environment(\.briefingGlass, true)
                            .schedGlass(radius: 24, opacity: 0.85)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 24)
                    } else {
                    BriefingReferenceDialog(model: model, focus: focus, key: key, close: close)
                        .background(Color.css(0xf7f9fd))
                        .clipShape(RoundedRectangle(cornerRadius: full ? 0 : 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: full ? 0 : 15, style: .continuous)
                            .strokeBorder(full ? Color.clear : Color.css(0xd4dbea)))
                        .shadow(color: Color.css(0x192a4e, full ? 0 : 0.15), radius: 22, x: -6, y: 0)
                        .padding(full ? 0 : 8)
                    }
                }
            }
        }
    }

    private func close() {
        focus.wrappedValue = nil
        model.closeDialog()
    }
}

private struct BriefingGlassKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Set inside the glass reference dialogs (Membership, Important Info, Price).
    var briefingGlass: Bool {
        get { self[BriefingGlassKey.self] }
        set { self[BriefingGlassKey.self] = newValue }
    }
}

private struct BriefingReferenceDialog: View {
    static let glassKeys: Set<String> = ["membership", "important", "price"]
    @Environment(\.briefingGlass) private var glass
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding
    let key: String
    let close: () -> Void

    private var title: String {
        switch key {
        case "membership": return "Membership"
        case "important": return "Important Info"
        case "price": return "Price"
        case "contacts": return "Contact Information"
        case "gatelead": return "GATE LEAD"
        case "lostfound": return "Lost and Found"
        default: return "Instructions"
        }
    }
    private var editable: Bool { model.refCanEdit && ["membership", "important", "price", "lostfound"].contains(key) }

    var body: some View {
        VStack(spacing: 0) {
            if glass {
                SchedDialogTitle(title: title, close: close)
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 8)
            } else {
            HStack(spacing: 15) {
                Text(title)
                    .font(BriefingStyle.arial(19, bold: true))
                    .foregroundColor(Color.css(0x18284a))
                Spacer(minLength: 0)
                BriefingCloseButton(action: close)
            }
            .padding(14)
            .background(Color.white)
            .overlay(alignment: .bottom) { Color.css(0xe2e7f1).frame(height: 1) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(glass ? 16 : 13)
            }
            .scrollDismissesKeyboard(.interactively)
            if editable { editor }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var content: some View {
        switch key {
        case "membership": BriefingMembershipView(model: model)
        case "important":
            ForEach(BriefingReference.cards("important", BriefingReference.important)) { card($0) }
            boxes
        case "price":
            (Text("No Cash").font(BriefingStyle.arial(14, bold: true)).foregroundColor(Color.css(0xbd3050))
                + Text(" · All amounts in USD unless marked CNY.").font(BriefingStyle.arial(14)).foregroundColor(Color.css(0x485a7d)))
            ForEach(BriefingReference.cards("price", BriefingReference.prices)) { card($0) }
            Text(BriefingReference.priceFootnote)
                .font(BriefingStyle.arial(11))
                .lineSpacing(4)
                .foregroundColor(Color.css(0x52658a))
            boxes
        case "lostfound": BriefingLostFoundView(model: model)
        case "contacts": contacts
        case "gatelead": BriefingGateControl(model: model, focus: focus)
        default:
            BriefingTextArea(model: model, field: "instructions", focus: focus, placeholder: "Enter instructions…", minHeight: 280)
        }
    }

    private func card(_ card: BriefingReference.Card) -> some View {
        BriefingReferenceCard {
            BriefingReferenceText(model: model, node: card.title, font: BriefingStyle.arial(15, bold: true), color: Color.css(0x193367))
                .padding(.bottom, 12)
            ForEach(Array(card.rows.enumerated()), id: \.element.id) { index, row in
                BriefingReferenceRowView(last: index == card.rows.count - 1) {
                    BriefingReferenceText(model: model, node: row.label, font: BriefingStyle.arial(12), color: Color.css(0x465779))
                } value: {
                    if let price = BriefingReference.flightPriceFields[row.value.key] {
                        Text(model.priceText(price)).font(BriefingStyle.arial(12, bold: true)).foregroundColor(Color.css(0x18284a))
                    } else {
                        BriefingReferenceText(model: model, node: row.value, font: BriefingStyle.arial(12, bold: true), color: Color.css(0x18284a))
                    }
                }
            }
        }
    }

    private var boxes: some View {
        ForEach(model.refBoxes[key] ?? []) { box in
            BriefingReferenceCard {
                BriefingEditableText(text: model.boxBinding(key, box.id, title: true), editable: model.refCanEdit,
                                     font: BriefingStyle.arial(15, bold: true), color: Color.css(0x193367))
                    .padding(.bottom, 12)
                BriefingEditableText(text: model.boxBinding(key, box.id, title: false), editable: model.refCanEdit,
                                     font: BriefingStyle.arial(13), color: Color.css(0x18284a))
                    .frame(minHeight: 60, alignment: .topLeading)
            }
        }
    }

    private var contacts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.contactRows, id: \.name) { row in
                HStack(alignment: .center, spacing: 10) {
                    Text(row.name)
                        .font(BriefingStyle.arial(14))
                        .foregroundColor(BriefingStyle.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TextField("", text: contactBinding(row.name, row.phone), axis: .vertical)
                        .lineLimit(1...4)
                        .font(BriefingStyle.arial(14, bold: true))
                        .foregroundColor(model.canEditContacts ? BriefingStyle.inputText : Color.css(0x2f3c58))
                        .disabled(!model.canEditContacts || model.savingContacts)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(RoundedRectangle(cornerRadius: 10).fill(BriefingStyle.inputFill))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(model.canEditContacts ? BriefingStyle.inputBorder : Color.clear))
                }
            }
            Text(model.contactStatus)
                .font(BriefingStyle.arial(13))
                .foregroundColor(Color.css(0x455473))
                .padding(.top, 8)
            if model.canEditContacts {
                Button { Task { await model.saveContacts() } } label: {
                    Text("Save contacts")
                        .font(BriefingStyle.arial(14))
                        .foregroundColor(Color.css(0x1c376e))
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.css(0xe1e6ef)))
                }
                .buttonStyle(.plain)
                .disabled(model.savingContacts)
            }
        }
    }

    private func contactBinding(_ name: String, _ phone: String) -> Binding<String> {
        Binding(get: { model.contactDrafts[name] ?? phone },
                set: { text in if text != (model.contactDrafts[name] ?? phone) { model.contactDrafts[name] = text } })
    }

    private var editor: some View {
        HStack(spacing: 10) {
            Text(model.refStatus)
                .font(BriefingStyle.arial(12))
                .foregroundColor(Color.css(0x485a7d))
                .frame(maxWidth: .infinity, alignment: .leading)
            if key == "important" || key == "price" {
                Button { model.addBox(key) } label: { editorLabel("Add box", dark: false) }.buttonStyle(.plain)
            }
            Button { Task { await model.saveReference() } } label: { editorLabel("Save changes", dark: true) }
                .buttonStyle(.plain)
                .disabled(model.refSaving)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 20)
        .background(glass ? Color.clear : Color.white)
        .overlay(alignment: .top) { (glass ? Color.white.opacity(0.9) : Color.css(0xe2e7f0)).frame(height: 1) }
    }

    @ViewBuilder
    private func editorLabel(_ text: String, dark: Bool) -> some View {
        if glass {
            if dark {
                Text(text).font(SchedStyle.font(14, .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(Capsule().fill(SchedStyle.blue))
            } else {
                Text(text).schedPill(height: 36)
            }
        } else {
            plainEditorLabel(text, dark: dark)
        }
    }

    private func plainEditorLabel(_ text: String, dark: Bool) -> some View {
        Text(text)
            .font(BriefingStyle.arial(13))
            .foregroundColor(dark ? .white : Color.css(0x1e3e7e))
            .padding(.vertical, 9)
            .padding(.horizontal, 13)
            .background(RoundedRectangle(cornerRadius: 7).fill(dark ? Color.css(0x1f4ba2) : Color.css(0xf1f4fb)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.css(0xcbd5e9)))
            .fixedSize()
    }
}

// MARK: Reference pieces

private struct BriefingReferenceCard<Content: View>: View {
    @Environment(\.briefingGlass) private var glass
    @ViewBuilder var content: () -> Content

    var body: some View {
        if glass {
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .schedGlass(radius: 18, opacity: 0.7)
        } else {
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xe2e7f0)))
        }
    }
}

/// .reference-rows > div: label 1.5fr, value 1fr.
private struct BriefingReferenceRowView<Label: View, Value: View>: View {
    var last = false
    var padding: CGFloat = 9
    @ViewBuilder var label: () -> Label
    @ViewBuilder var value: () -> Value

    var body: some View {
        BriefingTwoColumns(first: 1.5, second: 1, spacing: 10) {
            label().frame(maxWidth: .infinity, alignment: .topLeading)
            value().frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .padding(.vertical, padding)
        .overlay(alignment: .bottom) { (last ? Color.clear : Color.css(0xf1f3f7)).frame(height: 1) }
    }
}

/// contenteditable text: yellow while it can be edited.
private struct BriefingEditableText: View {
    let text: Binding<String>
    let editable: Bool
    let font: Font
    let color: Color

    var body: some View {
        if editable {
            TextField("", text: text, axis: .vertical)
                .font(font)
                .foregroundColor(color)
                .padding(3)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.css(0xfff9d8)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.css(0xf0e4b7)))
        } else {
            Text(text.wrappedValue)
                .font(font)
                .foregroundColor(color)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct BriefingReferenceText: View {
    @ObservedObject var model: BriefingModel
    let node: BriefingReference.Node
    let font: Font
    let color: Color

    var body: some View {
        BriefingEditableText(text: model.referenceBinding(node), editable: model.refCanEdit, font: font, color: color)
    }
}

/// .membership-tabs button (pill, blue when chosen).
private struct BriefingPill: View {
    let title: String
    let on: Bool
    var stretch = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BriefingStyle.arial(11))
                .foregroundColor(on ? .white : Color.css(0x42557c))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.vertical, 8)
                .padding(.horizontal, stretch ? 2 : 11)
                .frame(maxWidth: stretch ? .infinity : nil, minHeight: stretch ? 40 : 30)
                .background(Capsule().fill(on ? Color.css(0x1f4ba2) : Color.white)
                    .shadow(color: on ? Color.css(0x1b408b, 0.16) : .clear, radius: 4, x: 0, y: 3))
                .overlay(Capsule().strokeBorder(on ? Color.css(0x1f4ba2) : Color.css(0xdae0ed)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct BriefingMembershipView: View {
    @ObservedObject var model: BriefingModel

    var body: some View {
        let tier = BriefingReference.tiers.first { $0.key == model.selectedTier } ?? BriefingReference.tiers[0]
        let all = tier.cabins["all"]
        let values = all ?? tier.cabins[model.selectedCabin] ?? []
        let base = "membership." + tier.key + "." + model.selectedCabin + "."
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 5) {
                ForEach(BriefingReference.tiers, id: \.key) { item in
                    BriefingPill(title: item.button, on: item.key == tier.key, stretch: true) {
                        model.selectedTier = item.key
                        model.selectedCabin = "business"
                    }
                }
            }
            BriefingReferenceCard {
                text(base + "0", tier.name, BriefingStyle.arial(17, bold: true), Color.css(0x193367))
                    .padding(.bottom, 12)
                text(base + "1", tier.sky, BriefingStyle.arial(13), Color.css(0x2d4575))
                    .padding(.vertical, 3)
                    .padding(.horizontal, 8)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.css(0xeff3fa)))
                if all == nil { cabins }
                VStack(spacing: 0) {
                    ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                        BriefingReferenceRowView(last: index == values.count - 1, padding: 11) {
                            text(base + String(2 + index * 2), BriefingReference.benefitLabels[index], BriefingStyle.arial(12), Color.css(0x465779))
                        } value: {
                            text(base + String(3 + index * 2), value, BriefingStyle.arial(12, bold: true), Color.css(0x18284a))
                        }
                    }
                }
                .padding(.top, 10)
                if tier.key == "elite" {
                    Text("SkyTeam Elite cards do not include lounge access.")
                        .font(BriefingStyle.arial(13))
                        .foregroundColor(Color.css(0xbd3050))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.css(0xfff3f5)))
                }
            }
        }
    }

    private func text(_ key: String, _ value: String, _ font: Font, _ color: Color) -> some View {
        BriefingReferenceText(model: model, node: BriefingReference.Node(key: key, text: value), font: font, color: color)
    }

    private var cabins: some View {
        HStack(spacing: 4) {
            ForEach(["business", "economy"], id: \.self) { key in
                let on = model.selectedCabin == key
                Button { model.selectedCabin = key } label: {
                    Text(key == "business" ? "Business" : "Economy")
                        .font(BriefingStyle.arial(12))
                        .foregroundColor(on ? Color.css(0x1d4595) : Color.css(0x4d6085))
                        .padding(9)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.white : Color.clear)
                            .shadow(color: on ? Color.css(0x3b527f, 0.11) : .clear, radius: 2.5, x: 0, y: 2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.css(0xf0f3f9)))
        .padding(.top, 15)
    }
}

private struct BriefingLostFoundView: View {
    @ObservedObject var model: BriefingModel

    var body: some View {
        let tab = model.lostFoundTab
        VStack(alignment: .leading, spacing: 16) {
            BriefingFlow(spacing: 6) {
                ForEach(BriefingReference.lostFoundTabs, id: \.key) { item in
                    BriefingPill(title: item.title, on: item.key == tab) { model.lostFoundTab = item.key }
                }
            }
            BriefingReferenceCard {
                node(0, BriefingReference.lostFoundTabs.first { $0.key == tab }?.title ?? "", BriefingStyle.arial(15, bold: true), Color.css(0x193367))
                    .padding(.bottom, 12)
                if tab == "pickup" {
                    row(1, "Pick-up Location", "LAX TBIT, Counter A68 Office", last: false)
                    row(3, "Pick-up Hours", "8:00 AM – 2:00 PM", last: true)
                } else {
                    let bullets = tab == "ahl"
                        ? ["Baggage Receipt", "If the passenger has a photo of their baggage", "Boarding Pass Picture"]
                        : ["Baggage Receipt", "Photo of the baggage tag attached to the baggage", "Damaged area", "Boarding Pass Picture"]
                    let paragraphs = tab == "ahl"
                        ? ["Please ask PAX to provide an address where they will be available to receive the baggage for at least the next 7 days.",
                           "If the passenger is traveling, please also indicate the last date this address will be valid for delivery."]
                        : ["Damage cases will be handled directly by MU after submission.", "Contact Info\nlaxllmu@chinaeastern-usa.com"]
                    ForEach(Array(bullets.enumerated()), id: \.element) { index, text in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundColor(Color.css(0x2753ac))
                            node(1 + index, text, BriefingStyle.arial(14), Color.css(0x2a3e65))
                        }
                        .padding(.leading, 6)
                        .padding(.vertical, 4)
                    }
                    ForEach(Array(paragraphs.enumerated()), id: \.element) { index, text in
                        node(1 + bullets.count + index, text, BriefingStyle.arial(13), Color.css(0x18284a))
                            .padding(.top, 14)
                    }
                }
            }
        }
    }

    private func node(_ index: Int, _ text: String, _ font: Font, _ color: Color) -> some View {
        BriefingReferenceText(model: model, node: BriefingReference.Node(key: "lostfound." + model.lostFoundTab + "." + String(index), text: text),
                              font: font, color: color)
    }

    private func row(_ index: Int, _ label: String, _ value: String, last: Bool) -> some View {
        BriefingReferenceRowView(last: last) {
            node(index, label, BriefingStyle.arial(12), Color.css(0x465779))
        } value: {
            node(index + 1, value, BriefingStyle.arial(12, bold: true), Color.css(0x18284a))
        }
    }
}

// MARK: Gate Lead

private struct BriefingGateControl: View {
    @ObservedObject var model: BriefingModel
    var focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 20) {
                summary("Gate Lead", people("gateLead"))
                summary("Gate Assist", people("gateAssist"))
                summary("Final PAX", String(total))
            }
            .padding(.bottom, 16)
            BriefingFlow(spacing: 6) {
                pill("entry", "Control Entries")
                pill("information", "Information / Instructions")
                pill("contacts", "Common Contacts")
                pill("preview", "Preview")
            }
            .padding(.bottom, 18)
            switch model.controlTab {
            case "information": information
            case "contacts": contacts
            case "preview": preview
            default: entry
            }
            if model.canEditGateControl { BriefingFinishBar(model: model).padding(.top, 16) }
        }
    }

    private var total: Int {
        ["F", "J", "Y", "Inf"].reduce(0) { $0 + (Int(model.value("gateFinal" + $1).trimmingCharacters(in: .whitespaces)) ?? 0) }
    }

    private func people(_ field: String) -> String {
        BriefingFields.assignmentNames(model.fields[field]).map { model.person(named: $0).nickname.isEmpty ? $0 : model.person(named: $0).nickname }
            .joined(separator: " / ")
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(BriefingStyle.arial(10)).foregroundColor(Color.css(0x536485))
            Text(value).font(BriefingStyle.arial(15, bold: true)).foregroundColor(Color.css(0x203660))
        }
    }

    private func pill(_ key: String, _ title: String) -> some View {
        BriefingPill(title: title, on: model.controlTab == key) {
            focus.wrappedValue = nil
            model.controlTab = key
            if key == "preview" { Task { await model.loadControlPreview() } }
        }
    }

    // Control Entries: Operational Times (a time line) and Final PAX / Delay Announcements.
    private var entry: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                heading("Operational Times")
                ForEach(Array(BriefingFields.gateControlTimes.enumerated()), id: \.element.0) { index, item in
                    timeRow(item, last: index == BriefingFields.gateControlTimes.count - 1)
                }
            }
            .briefingCard()
            VStack(alignment: .leading, spacing: 0) {
                heading("Final PAX / Delay Announcements")
                HStack(spacing: 8) {
                    ForEach(["F", "J", "Y", "Inf"], id: \.self) { cabin in
                        VStack(spacing: 2) {
                            Text(cabin == "Inf" ? "INF" : cabin)
                                .font(.system(size: 14, weight: .heavy))
                                .foregroundColor(Color.css(0x33425c))
                            BriefingInput(model: model, field: "gateFinal" + cabin, focus: focus, font: .system(size: 24, weight: .heavy),
                                          alignment: .center, height: 34, padding: EdgeInsets(), fill: .clear, border: .clear, keyboard: .numberPad)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xf1f6fd)))
                    }
                }
                Text("Delay announcements")
                    .font(BriefingStyle.arial(12, bold: true))
                    .foregroundColor(BriefingStyle.ink)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                VStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { index in
                        HStack(alignment: .top, spacing: 8) {
                            delay("gateDelayTime\(index)", "Time").frame(width: 110)
                            delay("gateDelayText\(index)", "Announcement")
                        }
                    }
                }
            }
            .briefingCard()
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(BriefingStyle.arial(15, bold: true))
            .foregroundColor(BriefingStyle.ink)
            .padding(.bottom, 14)
    }

    private func timeRow(_ item: (String, String), last: Bool) -> some View {
        HStack(spacing: 10) {
            Text(item.1)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Color.css(0x1c2b45))
                .frame(maxWidth: .infinity, alignment: .leading)
            entryInput(item.0, size: 16, weight: .heavy, alignment: .center).frame(width: 112)
        }
        .padding(EdgeInsets(top: 10, leading: 28, bottom: 10, trailing: 0))
        .background(alignment: .topLeading) {
            GeometryReader { proxy in
                if !last {
                    Color.css(0xbcd3f3)
                        .frame(width: 2, height: max(0, proxy.size.height - 14))
                        .offset(x: 11, y: proxy.size.height / 2 + 8)
                }
                Circle().strokeBorder(Color.css(0x2f79e6), lineWidth: 2.5)
                    .background(Circle().fill(Color.white))
                    .frame(width: 16, height: 16)
                    .offset(x: 4, y: proxy.size.height / 2 - 8)
            }
        }
    }

    private func delay(_ field: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(BriefingStyle.arial(10)).foregroundColor(BriefingStyle.ink)
            entryInput(field, size: 16, weight: .semibold, alignment: .leading)
        }
    }

    private func entryInput(_ field: String, size: CGFloat, weight: Font.Weight, alignment: TextAlignment) -> some View {
        BriefingInput(model: model, field: field, focus: focus, font: .system(size: size, weight: weight), alignment: alignment, height: 38,
                      padding: EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 28), fill: .white, border: Color.css(0xcfd9e8))
            .overlay(alignment: .trailing) {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.css(0x6b7a92))
                    .padding(.trailing, 9)
                    .allowsHitTesting(false)
            }
    }

    private var information: some View {
        let manifest = "JL:N/" + model.flight + "/*LAX/135048"
        return BriefingReferenceCard {
            table("Document Preparation", [["EDI", "NAPI, EDI, ACC"], ["Interline", "NAPI, ACC"], ["PAX count on board", "CKIN / NBRD"],
                                           ["Document on board / Print", "PT"], ["PAX manifest ×2", manifest]])
            table("Boarding Checklist", [["11:00", "Ask MU when the crew can board"], ["11:15", "Ask MU boarding time"], ["11:30", "Pre-board"],
                                         ["After boarding time is known", "Call WCHR / call lounge"], ["5 mins before pre-boarding", "Line up"],
                                         ["12:10", "Start to locate no-show PAX baggage (EDI / WEB)"], ["12:10", "Contact bagroom to offload no-show PAX"],
                                         ["12:20", "Offload passenger"]])
            table("Document to Office File", [["PAX manifest ×1", manifest], ["Signed special service", ""]])
            Text("Repeat delay announcements every 30 minutes if the delay is extended by more than 30 minutes.")
                .font(BriefingStyle.arial(12))
                .foregroundColor(Color.css(0x213256))
                .lineSpacing(4)
                .padding(.top, 12)
        }
    }

    private var contacts: some View {
        BriefingReferenceCard {
            table("Common Contacts", [["ATM WHEELCHAIR", "310-417-0710"], ["LAWA", "310-646-6258"], ["PARAMEDICS / PD", "310-646-7911"],
                                      ["FIRST AID", "310-215-6000"], ["DUTY FREE", "310-348-2685"], ["ALARM", "424-646-9023"]])
        }
    }

    private func table(_ title: String, _ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(BriefingStyle.arial(14, bold: true))
                .foregroundColor(Color.css(0x193367))
                .padding(.top, 14)
                .padding(.bottom, 9)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    BriefingTwoColumns(spacing: 0) {
                        tableCell(row[0])
                        tableCell(row[1])
                    }
                }
            }
            .overlay(Rectangle().strokeBorder(Color.css(0xdde2ec), lineWidth: 0.5))
        }
    }

    private func tableCell(_ text: String) -> some View {
        Text(text)
            .font(BriefingStyle.arial(12))
            .foregroundColor(Color.css(0x213256))
            .lineSpacing(3)
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(Rectangle().strokeBorder(Color.css(0xdde2ec), lineWidth: 0.5))
    }

    @ViewBuilder private var preview: some View {
        if !model.controlPreviewStatus.isEmpty {
            Text(model.controlPreviewStatus).font(BriefingStyle.arial(14)).foregroundColor(Color.css(0x455473)).padding(.bottom, 8)
        }
        if let image = model.controlPreview {
            Image(uiImage: image).resizable().scaledToFit()
                .accessibilityLabel("Gate Lead Control Sheet preview")
        }
    }
}

// MARK: Defaults

private struct BriefingDefaultsDialog: View {
    @ObservedObject var model: BriefingModel

    var body: some View {
        let ready = model.defaultsItems[model.defaultsSection] != nil
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text((model.defaultsDirection == "arrival" ? "Arrival" : "Departure") + " Defaults")
                    .font(BriefingStyle.arial(20, bold: true))
                Spacer()
                button("Close") { model.closeDefaults() }.disabled(model.defaultsBusy)
            }
            if model.defaultsDirection != "arrival" { tabs }
            Text("Saving updates labels immediately across " + model.defaultsDirection + " briefings.")
                .font(BriefingStyle.arial(14))
                .padding(.top, 12)
                .fixedSize(horizontal: false, vertical: true)
            Text(model.defaultsStatus)
                .font(BriefingStyle.arial(14))
                .padding(.vertical, 10)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 6) {
                    if ready { fields }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            HStack(spacing: 10) {
                button("Use current settings") { model.useCurrentDefaults() }
                    .disabled(model.defaultsBusy || !ready)
                button("Save " + model.defaultsTitle(model.defaultsSection) + " defaults", primary: true) { Task { await model.saveDefaults() } }
                    .disabled(model.defaultsBusy || !ready)
            }
            .padding(.top, 14)
        }
        .foregroundColor(Color.css(0x2b3e63))
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(LinearGradient(colors: [Color.css(0xfafbfd), Color.css(0xf1f4fb)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: Color.css(0x1e2e4d, 0.25), radius: 35, x: 0, y: 20))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.css(0xdde3ef)))
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(["counter", "gate"], id: \.self) { name in
                let on = model.defaultsSection == name
                Button {
                    model.defaultsSection = name
                    model.defaultsStatus = model.defaultsDescription
                } label: {
                    Text(name == "counter" ? "Counter" : "Gate")
                        .font(BriefingStyle.arial(15, bold: true))
                        .foregroundColor(on ? .white : Color.css(0x496295))
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .background(Capsule().fill(LinearGradient(colors: on ? [Color.css(0x84a5e7), Color.css(0x5482de)] : [.clear, .clear],
                                                                  startPoint: .top, endPoint: .bottom)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.defaultsBusy)
            }
        }
        .padding(5)
        .frame(width: 260)
        .background(Capsule().fill(Color.css(0xecf0f8)))
        .padding(.top, 20)
    }

    @ViewBuilder private var fields: some View {
        if model.defaultsSection == "counter" {
            ForEach(59...68, id: \.self) { number in
                HStack(spacing: 8) {
                    input("counterA\(number)Number", colors: counterColors(number), width: 64)
                    TextField("", text: model.defaultsBinding("counterA\(number)Service"), axis: .vertical)
                        .lineLimit(1...3)
                        .font(BriefingStyle.arial(14))
                        .foregroundColor(Color.css(0x3f5787))
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.css(0xfffddb)))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.css(0xd8dee9)))
                }
                .modifier(BriefingDefaultRow())
            }
        } else {
            let keys = BriefingModel.defaultsKeys(model.defaultsSection)
            ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                input(key, colors: roleColors(index), width: 170, height: 48)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(BriefingDefaultRow())
            }
        }
    }

    private func input(_ key: String, colors: [UInt32], width: CGFloat, height: CGFloat = 40) -> some View {
        TextField("", text: model.defaultsBinding(key), axis: .vertical)
            .lineLimit(1...3)
            .font(BriefingStyle.arial(14, bold: true))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
            .padding(.horizontal, 2)
            .frame(width: width)
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: 9)
                .fill(LinearGradient(colors: colors.map { Color.css($0) }, startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.css(0xd8dee9)))
            .disabled(model.defaultsBusy)
    }

    private func counterColors(_ number: Int) -> [UInt32] {
        switch number {
        case 64...66: return [0x3bd7a2, 0x0b8e6d]
        case 67: return [0xbb66ff, 0x7832ce]
        case 68: return [0x475571, 0x1e273a]
        default: return [0x2559c2, 0x1a3e87]
        }
    }

    private func roleColors(_ index: Int) -> [UInt32] {
        switch index {
        case 0: return [0xffe592, 0xad7b12]
        case 2, 7, 8: return [0x52d2dd, 0x132e64]
        case 3...6: return [0xc17bff, 0x7533c4]
        case 9: return [0xffcd86, 0xdb8c27]
        default: return [0x265bc5, 0x1d4597]
        }
    }

    private func button(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BriefingStyle.arial(13, bold: true))
                .foregroundColor(primary ? .white : Color.css(0x304671))
                .multilineTextAlignment(.center)
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: primary ? [Color.css(0x769be5), Color.css(0x5783dc)] : [.white, .white],
                                         startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(primary ? Color.css(0x6891e2) : Color.css(0xd2dae9)))
        }
        .buttonStyle(.plain)
    }
}

private struct BriefingDefaultRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.css(0xe5ebf8)))
    }
}
