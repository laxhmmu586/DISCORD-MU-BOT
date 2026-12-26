import SwiftUI
import UIKit

// MARK: - Native Baggage
//
// Baggage only adds bags: Inbound, Outbound, No Tag and Departure Rush Bag, in a row at the top.
// Looking a bag up, updating and exchanging it are in LBS. A tag that is already known opens its
// case there (cbs.html?bag=…, LBSModel.openBag).
// Calls: GET /test-baggage/:tag, POST /test-baggage and POST /cbs-worldtracer-cases, with the bodies
// of the website's baggage.js and baggage-rush.js. The look is the dark glass of the Report page.

// MARK: Guide (baggage-guide.js)

struct BaggageGuideItem: Hashable {
    let code: String
    let en: String
    let group: String
    /// "01-…" codes show only the part before the dash.
    var short: String { code.components(separatedBy: "-").first ?? code }
}

enum BaggageGuide {
    /// /assets/baggage-guide-3d/<kind>-<code>.webp on the website.
    static func photo(_ kind: String, _ code: String) -> URL? {
        URL(string: AppScope.site + "/assets/baggage-guide-3d/\(kind)-\(code).webp")
    }

    static let colors: [BaggageGuideItem] = [
        BaggageGuideItem(code: "WT", en: "White / clear", group: ""),
        BaggageGuideItem(code: "BK", en: "Black", group: ""),
        BaggageGuideItem(code: "GY", en: "Grey", group: ""),
        BaggageGuideItem(code: "BU", en: "Blue", group: ""),
        BaggageGuideItem(code: "RD", en: "Red", group: ""),
        BaggageGuideItem(code: "YW", en: "Yellow", group: ""),
        BaggageGuideItem(code: "BE", en: "Beige", group: ""),
        BaggageGuideItem(code: "BN", en: "Brown", group: ""),
        BaggageGuideItem(code: "GN", en: "Green", group: ""),
        BaggageGuideItem(code: "MC", en: "Multi-coloured", group: ""),
        BaggageGuideItem(code: "PU", en: "Purple", group: ""),
        BaggageGuideItem(code: "PR", en: "Pattern", group: ""),
    ]
    static let types: [BaggageGuideItem] = [
        BaggageGuideItem(code: "01", en: "Horizontal hard shell", group: "unzipped"),
        BaggageGuideItem(code: "02", en: "Upright design", group: "unzipped"),
        BaggageGuideItem(code: "03", en: "Horizontal non-expandable suitcase", group: "unzipped"),
        BaggageGuideItem(code: "05", en: "Horizontal expandable suitcase", group: "unzipped"),
        BaggageGuideItem(code: "06", en: "Briefcase", group: "unzipped"),
        BaggageGuideItem(code: "07", en: "Document case", group: "unzipped"),
        BaggageGuideItem(code: "08", en: "Military-style bag", group: "unzipped"),
        BaggageGuideItem(code: "09", en: "Plastic / laundry bag", group: "unzipped"),
        BaggageGuideItem(code: "10", en: "Box", group: "unzipped"),
        BaggageGuideItem(code: "12", en: "Storage container", group: "unzipped"),
        BaggageGuideItem(code: "20", en: "Garment / suit carrier", group: "zipped"),
        BaggageGuideItem(code: "22", en: "Soft upright bag", group: "zipped"),
        BaggageGuideItem(code: "22D", en: "Hard/soft upright bag", group: "zipped"),
        BaggageGuideItem(code: "22R", en: "Hard upright bag", group: "zipped"),
        BaggageGuideItem(code: "23", en: "Horizontal suitcase", group: "zipped"),
        BaggageGuideItem(code: "25", en: "Duffel / sport bag", group: "zipped"),
        BaggageGuideItem(code: "26", en: "Laptop / overnight bag", group: "zipped"),
        BaggageGuideItem(code: "27", en: "Expandable upright bag", group: "zipped"),
        BaggageGuideItem(code: "28", en: "Matted woven bag", group: "zipped"),
        BaggageGuideItem(code: "29", en: "Backpack / rucksack", group: "zipped"),
        BaggageGuideItem(code: "50", en: "Hat box", group: "other"),
        BaggageGuideItem(code: "51", en: "Courier bag / package", group: "other"),
        BaggageGuideItem(code: "52", en: "Trunk / display case", group: "other"),
        BaggageGuideItem(code: "53", en: "Art portfolio", group: "other"),
        BaggageGuideItem(code: "54", en: "Tube", group: "other"),
        BaggageGuideItem(code: "55", en: "Duty-free articles", group: "other"),
        BaggageGuideItem(code: "56", en: "Cosmetic case", group: "other"),
        BaggageGuideItem(code: "57", en: "Pet container", group: "other"),
        BaggageGuideItem(code: "58", en: "Ice chest / cooler", group: "other"),
        BaggageGuideItem(code: "59", en: "Tool box", group: "other"),
        BaggageGuideItem(code: "60", en: "Fishing rods", group: "other"),
        BaggageGuideItem(code: "61", en: "Firearm case", group: "other"),
        BaggageGuideItem(code: "62", en: "Golf bag", group: "other"),
        BaggageGuideItem(code: "63", en: "Bicycle", group: "other"),
        BaggageGuideItem(code: "64", en: "Sleeping bag / tent", group: "other"),
        BaggageGuideItem(code: "65", en: "Surf equipment", group: "other"),
        BaggageGuideItem(code: "66", en: "Skis / ski poles", group: "other"),
        BaggageGuideItem(code: "67", en: "Snowboard / sled", group: "other"),
        BaggageGuideItem(code: "68", en: "Ski boots", group: "other"),
        BaggageGuideItem(code: "69", en: "Sporting equipment", group: "other"),
        BaggageGuideItem(code: "71", en: "Child car seat", group: "other"),
        BaggageGuideItem(code: "72", en: "Child equipment", group: "other"),
        BaggageGuideItem(code: "73", en: "Baby carriage", group: "other"),
        BaggageGuideItem(code: "74", en: "Umbrella stroller", group: "other"),
        BaggageGuideItem(code: "75", en: "Wheeled sporting item", group: "other"),
        BaggageGuideItem(code: "81", en: "Audio / video equipment", group: "other"),
        BaggageGuideItem(code: "82", en: "Computer equipment", group: "other"),
        BaggageGuideItem(code: "83", en: "Electrical appliance", group: "other"),
        BaggageGuideItem(code: "85", en: "Musical instrument", group: "other"),
        BaggageGuideItem(code: "89", en: "Folding chair", group: "other"),
        BaggageGuideItem(code: "90", en: "Baggage trolley", group: "other"),
        BaggageGuideItem(code: "92", en: "Security-removed item", group: "other"),
        BaggageGuideItem(code: "93", en: "Shopping bag", group: "other"),
        BaggageGuideItem(code: "94", en: "Wheelchair", group: "other"),
        BaggageGuideItem(code: "95", en: "Orthopaedic device", group: "other"),
        BaggageGuideItem(code: "96", en: "Bedding bag", group: "other"),
        BaggageGuideItem(code: "97", en: "Dive equipment", group: "other"),
        BaggageGuideItem(code: "98", en: "Umbrella", group: "other"),
        BaggageGuideItem(code: "99", en: "Article not shown", group: "other"),
    ]
    static let descriptors: [BaggageGuideItem] = [
        BaggageGuideItem(code: "D", en: "Dual soft / hard", group: "material"),
        BaggageGuideItem(code: "L", en: "Leather", group: "material"),
        BaggageGuideItem(code: "M", en: "Metal", group: "material"),
        BaggageGuideItem(code: "R", en: "Rigid / hard", group: "material"),
        BaggageGuideItem(code: "T", en: "Tweed / fabric", group: "material"),
        BaggageGuideItem(code: "X-M", en: "No material element", group: "material"),
        BaggageGuideItem(code: "B", en: "Single item in a box", group: "basic"),
        BaggageGuideItem(code: "K", en: "Cabin size", group: "basic"),
        BaggageGuideItem(code: "C", en: "Combination lock", group: "external"),
        BaggageGuideItem(code: "H", en: "Retractable handles", group: "external"),
        BaggageGuideItem(code: "S", en: "Straps to close / secure", group: "external"),
        BaggageGuideItem(code: "W", en: "Wheels / rollers", group: "external"),
        BaggageGuideItem(code: "X-E", en: "No external element", group: "external"),
    ]
}

// MARK: Helpers (service-common.js)

private func bagArial(_ size: CGFloat, bold: Bool = false) -> Font {
    .custom(bold ? "Arial-BoldMT" : "ArialMT", fixedSize: size)
}

private func bagAlpha(_ byte: UInt8) -> Double { Double(byte) / 255 }

/// normalizeTestBagTag.
private func bagNormalize(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().components(separatedBy: .whitespacesAndNewlines).joined()
}

/// isValidTestBagTag.
private func bagValid(_ value: String) -> Bool {
    bagNormalize(value).range(of: #"^[A-Z0-9]{2}\d{6}$"#, options: .regularExpression) != nil
}

/// encodeURIComponent.
private func bagEncode(_ value: String) -> String {
    var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    allowed.insert(charactersIn: "-_.!~*'()")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

/// ymdFromDate.
private func bagToday() -> String {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

private func bagText(_ value: ReportJSON?) -> String {
    guard let value = value, value.truthy else { return "" }
    return value.text
}

/// reviewerDisplayName(auth.currentUser.email): the email of the signed-in user before "@".
private func bagUserName() async -> String {
    guard let token = try? await NativeAuth.shared.token() else { return "MUFC" }
    let parts = token.split(separator: ".")
    guard parts.count > 1 else { return "MUFC" }
    var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while payload.count % 4 != 0 { payload += "=" }
    guard let data = Data(base64Encoded: payload),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let email = object["email"] as? String else { return "MUFC" }
    let name = email.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@.*$", with: "", options: .regularExpression)
    return name.isEmpty ? "MUFC" : name
}

// MARK: - Model

private struct BagEntry {
    var flight: String
    var date: String
    var bagType = "Passenger bag"
    var location = ""
    var status = "Not load bags"
    var comment = ""
    var rushTagNumber = ""
    var rushToWhere = ""
    var akeNumber = ""
    var worldTracerFileNumber = ""
    /// Inbound: one tag. Outbound: the tag rows (first one has the + button).
    var bagTags: [String] = [""]
    var noTag = false
    var color = ""
    var type = ""
    var descriptors = ""
}

private struct BagRushFlight: Identifiable {
    let id = UUID()
    var flightDate = ""
    var flightNumber = ""
    var from = ""
    var to = ""
}

@MainActor
private final class BaggageModel: ObservableObject {
    /// The part of the page chosen at the top.
    enum Section: Hashable { case inbound, outbound, noTag, rush }

    struct Saved {
        let title: String
        let text: String
        /// Opens its case in LBS; a bag without a tag has none.
        var tag = ""
    }

    @Published private(set) var section = Section.inbound
    @Published var entry = BaggageModel.newEntry(.inbound)
    @Published var saved: Saved?
    /// The tag that is being looked up while it is typed.
    @Published var checking = ""
    @Published var formStatus = ""
    @Published var submitting = false
    @Published var accountName = "Account"
    @Published var accountAvatar: String?
    @Published var profileAllowed = false

    // Departure Rush Bag (baggage-rush.js)
    @Published var rushWorldTracer = ""
    @Published var rushOriginal = ""
    @Published var rushTag = ""
    @Published var rushFlights: [BagRushFlight] = []
    @Published var rushStatus = ""
    @Published var rushStatusTone = 0 // 0 plain, 1 warn, 2 fail
    @Published var rushSaving = false

    private var started = false
    /// What was filled in in the other parts of the page.
    private var drafts: [Section: BagEntry] = [:]
    /// The bags still to add when one of several opened LBS; they are there again on the next visit.
    private static var kept: (section: Section, entry: BagEntry)?
    private var lookup: Task<Void, Never>?

    func start() {
        guard !started else { return }
        started = true
        let shot = ProcessInfo.processInfo.environment["MUFC_SHOT"] ?? ""
        if shot.hasPrefix("rush") { open(.rush) }
        if shot.hasPrefix("notag") { open(.noTag) }
        if shot.hasPrefix("inbound") { entry.bagTags = ["DL123456"]; checking = "DL123456" }
        if shot.hasPrefix("outbound") { open(.outbound); entry.bagTags = ["DL123456"] }
        if shot.hasPrefix("outrush") { open(.outbound); setOutboundStatus("Outbound rush"); entry.location = "Office"; entry.bagTags = ["DL123456"]; entry.rushTagNumber = "MU654321"; entry.rushToWhere = "PVG"; entry.akeNumber = "AKE12345MU" }
        if shot.hasPrefix("saved") { open(.outbound); saved = Saved(title: "DL123456", text: "Saved 1 bag to LBS. Added to LBS Rush Bag. Discord notification sent.", tag: "DL123456") }
        if !shot.isEmpty { return }
        if let kept = Self.kept {
            Self.kept = nil
            section = kept.section
            entry = kept.entry
        }
        Task { await loadProfile() }
    }

    private func loadProfile() async {
        do {
            let response = try await NativeAPI.request("/profile-api")
            guard response.ok, let result = ReportJSONParser.parse(response.body), let profile = result["profile"], case .object = profile else { return }
            accountName = bagText(profile["nickname"]).isEmpty ? (bagText(profile["name"]).isEmpty ? "Account" : bagText(profile["name"])) : bagText(profile["nickname"])
            accountAvatar = bagText(profile["avatar"]).isEmpty ? nil : bagText(profile["avatar"])
            let email = [bagText(profile["email"]), bagText(profile["companyEmail"]), bagText(profile["loginId"])].first { !$0.isEmpty }?
                .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            profileAllowed = !(email.hasSuffix("@mu.com") && !email.contains(" ")) || ["lax@mu.com", "lake@mu.com"].contains(email)
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {}
    }

    var accountInitials: String {
        accountName.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    // MARK: API (apiJson)

    private func api(_ path: String, body: [String: Any]? = nil) async throws -> ReportJSON {
        let response = try await NativeAPI.request(path, method: body == nil ? "GET" : "POST", json: body)
        let parsed = ReportJSONParser.parse(response.body)
        guard response.ok else {
            let detail = parsed?["error"].flatMap { $0.truthy ? ": " + $0.text : nil } ?? ""
            throw NativeAPI.Failure.message("HTTP \(response.status) \(detail)")
        }
        guard let value = parsed else { throw NativeAPI.Failure.message("API returned non-JSON from \(NativeAPI.host).") }
        return value
    }

    private func message(_ error: Error, _ fallback: String) -> String {
        if case NativeAPI.Failure.signedOut = error { WebNavigator.shared.nativeSignedOutLocally() }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return text.isEmpty ? fallback : text
    }

    // MARK: Parts of the page

    var busy: Bool { submitting || rushSaving }

    private static func newEntry(_ section: Section) -> BagEntry {
        var bag = BagEntry(flight: section == .outbound ? "MU578" : "MU583", date: bagToday())
        bag.location = section == .outbound ? "" : "Office"
        if section == .noTag {
            bag.noTag = true
            bag.bagTags = ["No Tag"]
        }
        return bag
    }

    func open(_ next: Section) {
        guard !busy, next != section else { return }
        lookup?.cancel()
        checking = ""
        if section != .rush, saved == nil { drafts[section] = entry }
        saved = nil
        formStatus = ""
        section = next
        if next == .rush {
            if rushFlights.isEmpty { resetRushFlights() }
        } else {
            entry = drafts[next] ?? Self.newEntry(next)
        }
    }

    /// Another bag of the same flight.
    func addAnother() {
        var bag = Self.newEntry(section)
        bag.flight = entry.flight
        bag.date = entry.date
        entry = bag
        saved = nil
        formStatus = ""
    }

    // MARK: A bag that is already there

    func setTag(_ index: Int, _ value: String) {
        guard entry.bagTags.indices.contains(index), entry.bagTags[index] != value else { return }
        entry.bagTags[index] = value
        formStatus = ""
        lookup?.cancel()
        checking = ""
        guard bagValid(value) else { return }
        checking = value
        lookup = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            // Without an answer the tag is looked up again on Submit.
            let known = (try? await exists(value)) ?? false
            guard !Task.isCancelled, checking == value else { return }
            checking = ""
            if known, !submitting { openInLBS(value) }
        }
    }

    private func exists(_ tag: String) async throws -> Bool {
        try await api("/test-baggage/\(bagEncode(tag))")["found"]?.truthy == true
    }

    /// Its case in LBS. The other tags of the form wait for the next visit.
    func openInLBS(_ tag: String) {
        if saved == nil {
            var rest = entry
            rest.bagTags.removeAll { $0 == tag || $0.isEmpty }
            if !rest.bagTags.isEmpty { Self.kept = (section, rest) }
        }
        WebNavigator.shared.load(path: "/cbs.html?bag=\(bagEncode(tag))")
    }

    // MARK: Create (renderTestAddForm)

    /// Outbound "Type" drives which fields show (updateOutboundFields).
    var needsLocation: Bool { entry.status != "Not load bags" }
    var rushMode: Bool { entry.status == "Outbound rush" }

    func setOutboundStatus(_ status: String) {
        entry.status = status
        if status == "Not load bags" { entry.location = "" }
    }

    /// The form's required / pattern checks (the browser's constraint validation).
    private func createProblem(outbound: Bool) -> String? {
        if !entry.noTag {
            for tag in entry.bagTags {
                if tag.trimmingCharacters(in: .whitespaces).isEmpty { return "Please fill out the bag tag number." }
                if tag.range(of: #"^[A-Z0-9]{2}[0-9]{6}$"#, options: .regularExpression) == nil { return "Use MU123456, B6123456, or 3U515289 format" }
            }
            if Set(entry.bagTags).count < entry.bagTags.count { return "The same bag tag is entered twice." }
        }
        if entry.date.isEmpty { return "Please fill out the date." }
        if outbound {
            if needsLocation, entry.location.trimmingCharacters(in: .whitespaces).isEmpty { return "Please fill out the current location." }
            if rushMode {
                if entry.rushTagNumber.isEmpty { return "Please fill out the rush tag number." }
                if entry.rushToWhere.isEmpty { return "Please fill out Rush To where?" }
                if entry.akeNumber.isEmpty { return "Please fill out the AKE number." }
                if entry.bagTags.count > 1 { return "Each bag has its own rush tag. Please save rush bags one at a time." }
            }
        } else if entry.location.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Please fill out the current location."
        }
        return nil
    }

    func submitCreate() {
        guard !submitting, section != .rush else { return }
        let outbound = section == .outbound
        if let problem = createProblem(outbound: outbound) { formStatus = problem; return }
        lookup?.cancel()
        checking = ""
        submitting = true
        formStatus = "Saving..."
        let bag = entry
        Task {
            defer { submitting = false }
            var done: [String] = []
            do {
                let user = await bagUserName()
                let tags = bag.bagTags.map(bagNormalize)
                if !bag.noTag {
                    for tag in tags where try await exists(tag) {
                        formStatus = ""
                        openInLBS(tag)
                        return
                    }
                }
                var rushNote = ""
                for tag in tags {
                    let isRush = outbound && bag.status == "Outbound rush"
                    var payload: [String: Any] = [
                        "direction": outbound ? "outbound" : "inbound",
                        "noTag": bag.noTag,
                        "bagTag": bag.noTag ? "No Tag" : tag,
                        "flight": bag.flight,
                        "date": bag.date,
                        "bagType": outbound ? "" : bag.bagType,
                        "location": outbound && !needsLocation ? "" : bag.location,
                        "status": outbound ? bag.status : "Bag location update",
                        "comment": outbound ? bag.comment : "",
                        "rushTagNumber": isRush ? bag.rushTagNumber : "",
                        "rushToWhere": isRush ? bag.rushToWhere : "",
                        "akeNumber": isRush ? bag.akeNumber : "",
                        "worldTracerFileNumber": isRush ? bag.worldTracerFileNumber : "",
                        "submittedBy": user,
                    ]
                    if bag.noTag {
                        payload["bagIdentification"] = ["color": bag.color, "type": bag.type, "descriptors": bag.descriptors]
                    }
                    let data = try await api("/test-baggage", body: payload)
                    done.append(tag)
                    if isRush { rushNote = rushBagNote(data) }
                }
                formStatus = ""
                drafts[section] = nil
                saved = bag.noTag ? Saved(title: "No Tag", text: "Saved to CBS On Hand.")
                    : Saved(title: tags.joined(separator: ", "), text: "Saved \(tags.count) bag\(tags.count == 1 ? "" : "s") to LBS." + rushNote, tag: tags.count == 1 ? tags[0] : "")
            } catch {
                // What was saved must not be sent again: it would count as a bag that is already there.
                if !bag.noTag { entry.bagTags.removeAll { done.contains($0) } }
                formStatus = (done.isEmpty ? "" : "Saved \(done.joined(separator: ", ")). ") + message(error, "Save failed.")
            }
        }
    }

    /// The server also makes the LBS Rush Bag case of an Outbound rush bag and tells Discord.
    private func rushBagNote(_ data: ReportJSON) -> String {
        if let failure = data["rushBagError"], failure.truthy { return " The LBS Rush Bag case was not saved: \(failure.text)" }
        guard let rush = data["rushBag"], rush.truthy else { return "" }
        return (rush["created"]?.truthy == true ? " Added to LBS Rush Bag." : "") + discordNote(rush)
    }

    private func discordNote(_ result: ReportJSON) -> String {
        if let failure = result["discordError"], failure.truthy { return " Discord notification failed: \(failure.text)" }
        if result["discord"]?["sent"]?.truthy == true { return " Discord notification sent." }
        if let reason = result["discord"]?["reason"], reason.truthy { return " \(reason.text)" }
        return ""
    }

    // MARK: Departure Rush Bag (baggage-rush.js)

    private func resetRushFlights() {
        rushFlights = [BagRushFlight(flightDate: bagToday(), flightNumber: "MU586", from: "LAX", to: "PVG")]
    }

    func addRushFlight() {
        guard !rushSaving, rushFlights.count < 20 else { return }
        rushFlights.append(BagRushFlight())
    }

    func removeRushFlight(_ id: UUID) {
        guard !rushSaving else { return }
        if rushFlights.count > 1 { rushFlights.removeAll { $0.id == id } }
        else if let index = rushFlights.indices.first { rushFlights[index] = BagRushFlight() }
    }

    /// The tag inputs keep only A–Z and 0–9, upper case.
    func rushTagInput(_ value: String) -> String {
        bagNormalize(value).replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
    }

    private var rushProblem: String? {
        let pattern = #"^[A-Za-z0-9]{2}[0-9]{6}$"#
        let hint = "Enter an airline code followed by 6 digits, for example DL123456, B6123456, or 3U515289"
        if rushOriginal.isEmpty { return "Please fill out Original Tag Number." }
        if rushOriginal.range(of: pattern, options: .regularExpression) == nil { return hint }
        if rushTag.isEmpty { return "Please fill out RUSH Tag Number." }
        if rushTag.range(of: pattern, options: .regularExpression) == nil { return hint }
        for flight in rushFlights where [flight.flightDate, flight.flightNumber, flight.from, flight.to].contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return "Please fill out every RUSH Itinerary field."
        }
        return nil
    }

    func submitRush() {
        guard !rushSaving else { return }
        if let problem = rushProblem {
            rushStatusTone = 2
            rushStatus = problem
            return
        }
        let payload: [String: Any] = [
            "worldTracerFileNumber": rushWorldTracer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            "originalTagNumber": bagNormalize(rushOriginal),
            "rushTagNumber": bagNormalize(rushTag),
            "flightRows": rushFlights.map { [
                "flightDate": $0.flightDate,
                "flightNumber": $0.flightNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                "from": $0.from.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                "to": $0.to.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            ] },
        ]
        rushSaving = true
        rushStatusTone = 0
        rushStatus = "Saving case…"
        Task {
            defer { rushSaving = false }
            do {
                // The shared CBS endpoint persists the case and sends its Discord notification.
                let result = try await api("/cbs-worldtracer-cases", body: payload)
                guard result["record"]?.truthy == true, result["created"]?.truthy == true || result["updated"]?.truthy == true else {
                    throw NativeAPI.Failure.message("Rush Bag save was not confirmed. Please check the case before trying again.")
                }
                rushWorldTracer = ""
                rushOriginal = ""
                rushTag = ""
                resetRushFlights()
                let text = (result["updated"]?.truthy == true ? "Rush Bag updated in LBS." : "Rush Bag saved to LBS.") + discordNote(result)
                if result["discordError"]?.truthy == true { rushStatusTone = 1 }
                rushStatus = text
            } catch {
                rushStatusTone = 2
                rushStatus = message(error, "Rush Bag save failed. Please try again.")
            }
        }
    }
}

// MARK: - Look

private enum BagStyle {
    static let muted = Color.css(0x9eb2d1)
    static let label = Color.css(0xb5c5df)
    static let white = Color.css(0xeff5ff)
    /// The chosen part and the main button.
    static let active = LinearGradient(colors: [.css(0x1668c4), .css(0x0b3f8c)], startPoint: .top, endPoint: .bottom)

    /// mufc-svc inputs and selects inside the card.
    static func inputBox(radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(Color.css(0x061325, bagAlpha(0x99)))
            .overlay(shape.strokeBorder(Color.css(0x9fc6ff, bagAlpha(0x33)), lineWidth: 1))
    }
}

/// .test-add-button / .test-back-button / .test-mode-actions button (report-admin.css).
private struct BagDarkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            Text(title.uppercased())
                .font(bagArial(16, bold: true))
                .foregroundColor(BagStyle.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: 40)
                .background(shape.fill(Color.css(0x1a2d4c)))
                .overlay(shape.strokeBorder(Color.css(0x6685b1, bagAlpha(0x66)), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

private struct BagPicker: Identifiable {
    let kind: String // color, type, descriptors
    var id: String { kind }
}

// MARK: - Page

struct NativeBaggageView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = BaggageModel()
    @State private var menuOpen = false
    @State private var picker: BagPicker?
    @State private var typeTab = "zipped"

    private static let background: UIImage? = {
        let css = AppStyle.css
        guard let anchor = css.range(of: "html.mufc-svc body.service-page"),
              let start = css.range(of: "data:image/webp;base64,", range: anchor.upperBound..<css.endIndex),
              let end = css.range(of: "'", range: start.upperBound..<css.endIndex),
              let data = Data(base64Encoded: String(css[start.upperBound..<end.lowerBound])) else { return nil }
        return UIImage(data: data)
    }()

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                header
                ChannelRow(channels: channels, theme: .dark)
                page
            }
            if menuOpen { accountMenu }
            if let picker = picker { pickerSheet(picker) }
        }
        .background(backdrop.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onAppear { model.start() }
        .onDisappear { if picker != nil { nav.setPageHidesTabs(false) } }
    }

    /// Behind the page, so that its size never changes how far the page scrolls.
    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack {
                Color.css(0x0a2233)
                if let image = Self.background {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                        .clipped()
                }
            }
        }
    }

    private var channels: [Channel] {
        func part(_ title: String, _ name: String, _ symbol: String, _ color: UInt32, _ section: BaggageModel.Section) -> Channel {
            Channel(title: title, symbol: symbol, color: color, selected: model.section == section, shortTitle: name) { model.open(section) }
        }
        return [
            part("Inbound", "Inbound", "airplane.arrival", 0x1f8fb8, .inbound), part("Outbound", "Outbound", "airplane.departure", 0x2e9a5e, .outbound),
            part("No Tag", "No Tag", "tag.slash.fill", 0x7a5af0, .noTag), part("Departure Rush Bag", "Rush Bag", "suitcase.fill", 0xe08a1e, .rush)
        ]
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                intro
                if model.section == .rush { rushPanel } else if let saved = model.saved { savedCard(saved) } else { addCard }
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            // The end of a form, with its button, scrolls clear of the tab bar.
            .padding(.bottom, Self.tabBar + 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .shotBottom()
    }

    // MARK: The form's button, the last thing in its card

    /// The height that the tab bar and its Scan button cover.
    private static let tabBar: CGFloat = 104

    private struct FormAction {
        let title: String
        var status = ""
        var tone = 0
        var busy = false
        let run: () -> Void
    }

    private var submitButton: some View {
        formButton(model.section == .rush
            ? FormAction(title: "Create Case", status: model.rushStatus, tone: model.rushStatusTone, busy: model.rushSaving) { model.submitRush() }
            : FormAction(title: "Submit", status: model.formStatus, busy: model.submitting) { model.submitCreate() })
            .padding(.top, 18)
    }

    private func formButton(_ action: FormAction) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            if !action.status.isEmpty {
                Text(action.status)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(action.tone == 2 ? .css(0xff9c93) : action.tone == 1 ? .css(0xf5c86b) : BagStyle.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: action.run) {
                HStack(spacing: 8) {
                    if action.busy { ProgressView().tint(.white) }
                    Text(action.title).font(.system(size: 17, weight: .bold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(shape.fill(BagStyle.active))
                .overlay(shape.strokeBorder(Color.css(0x6fc0ff), lineWidth: 1.2))
                .shadow(color: .css(0x3d9bff, 0.4), radius: 7)
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .disabled(action.busy)
            .opacity(action.busy ? 0.55 : 1)
        }
    }

    // MARK: Header (same as the native Report page)

    private var header: some View {
        HStack(spacing: 14) {
            Button { nav.load(path: "/flights.html") } label: {
                Text("MUFC")
                    .font(bagArial(21, bold: true))
                    .tracking(5)
                    .foregroundColor(.css(0xeff5ff))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Flights")
            Spacer(minLength: 0)
            Button { menuOpen.toggle() } label: {
                HStack(spacing: 12) {
                    avatar
                    Text(model.accountName)
                        .font(bagArial(13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(.css(0xf3f7ff))
                .frame(height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open login menu")
        }
        .padding(.horizontal, 19)
        .padding(.vertical, 12)
        .frame(minHeight: 60)
        .overlay(Rectangle().fill(Color.white.opacity(bagAlpha(0x1f))).frame(height: 1), alignment: .bottom)
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(Color.css(0x254965))
            if let link = model.accountAvatar, let url = URL(string: link) {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
            } else {
                Text(model.accountInitials)
                    .font(bagArial(13, bold: true))
                    .foregroundColor(.white)
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.css(0x84b1d4), lineWidth: 1))
    }

    private var accountMenu: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { menuOpen = false }
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("LOGGED IN AS")
                        .font(bagArial(11, bold: true))
                        .tracking(1)
                        .foregroundColor(.css(0x9aaab8))
                    Text(model.accountName)
                        .font(bagArial(14, bold: true))
                        .foregroundColor(.css(0xeff5ff))
                }
                .padding(18)
                if model.profileAllowed { menuItem("PROFILE") { nav.load(path: "/profile") } }
                menuItem("CHANGE PASSWORD") { AccountActions.shared.changingPassword = true }
                menuItem("Notifications") { AccountActions.shared.openNotificationSettings() }
                    .overlay(NotificationSwitch().padding(.trailing, 18), alignment: .trailing)
                menuItem("LOGOUT") { AccountActions.shared.confirmingSignOut = true }
            }
            .frame(width: 270, alignment: .leading)
            .background(Color.css(0x020e18))
            .overlay(Rectangle().strokeBorder(Color.css(0x72889d, bagAlpha(0x66)), lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 15, y: 12)
            .padding(.top, 12 + 44 + 6)
            .padding(.trailing, 19)
        }
    }

    private func menuItem(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            menuOpen = false
            action()
        } label: {
            Text(title)
                .font(bagArial(14, bold: true))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(Rectangle().fill(Color.css(0x72889d, bagAlpha(0x44))).frame(height: 1), alignment: .top)
    }

    // MARK: Title

    private var intro: some View {
        NativeTitle(nav: nav) {
            Text(channels.first { $0.selected }?.title ?? "Baggage")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(.css(0xf5f9ff))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Cards

    private func glassCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 0, content: content)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LinearGradient(colors: [.css(0x14304f, bagAlpha(0xb8)), .css(0x081a30, bagAlpha(0xcc))],
                                                  startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1))))
            .overlay(shape.strokeBorder(Color.css(0x9fc6ff, bagAlpha(0x2e)), lineWidth: 1))
            .overlay(shape.inset(by: 1).stroke(LinearGradient(colors: [Color.white.opacity(bagAlpha(0x14)), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.04)), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 5)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(bagArial(11, bold: true))
            .tracking(1)
            .foregroundColor(BagStyle.label)
    }

    // MARK: .test-report-card

    private func reportCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 0, content: content)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LinearGradient(colors: [.css(0x0c2442, bagAlpha(0xaa)), .css(0x06132d, bagAlpha(0xb8))],
                                                  startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1))))
            .overlay(shape.strokeBorder(Color.css(0x8eb9e7, bagAlpha(0x4d)), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 5)
    }

    private func cardTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(bagArial(24, bold: true))
                .foregroundColor(.white)
            Text(detail)
                .font(bagArial(13))
                .foregroundColor(BagStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 14)
    }

    private func savedCard(_ saved: BaggageModel.Saved) -> some View {
        reportCard {
            cardTitle(saved.title, saved.text)
            HStack(spacing: 10) {
                BagDarkButton(title: "Add another") { model.addAnother() }
                if !saved.tag.isEmpty { BagDarkButton(title: "Open in LBS") { model.openInLBS(saved.tag) } }
            }
        }
    }

    // MARK: Fields (.test-field)

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldLabel(label)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func input(_ placeholder: String = "", text: Binding<String>, characters: Bool = false, readOnly: Bool = false) -> some View {
        TextField(placeholder, text: text)
            .font(bagArial(16))
            .foregroundColor(.css(0xf2f6ff))
            .textInputAutocapitalization(characters ? .characters : .sentences)
            .autocorrectionDisabled()
            .disabled(readOnly)
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .background(BagStyle.inputBox())
    }

    private func tagInput(_ text: Binding<String>, readOnly: Bool = false) -> some View {
        input(text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String(bagNormalize($0).prefix(8)) }),
              characters: true, readOnly: readOnly)
    }

    /// <input list=…>: free text plus the list's suggestions.
    private func suggestInput(_ text: Binding<String>, options: [String], readOnly: Bool = false) -> some View {
        HStack(spacing: 0) {
            TextField("", text: text)
                .font(bagArial(16))
                .foregroundColor(.css(0xf2f6ff))
                .autocorrectionDisabled()
                .disabled(readOnly)
            if !readOnly {
                Menu {
                    ForEach(options, id: \.self) { option in
                        Button(option) { text.wrappedValue = option }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.css(0x9fc6ff))
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .background(BagStyle.inputBox())
    }

    private func select(_ value: String, options: [String], disabled: Bool = false, set: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button { set(option) } label: {
                    if option == value { Label(option, systemImage: "checkmark") } else { Text(option) }
                }
            }
        } label: {
            HStack {
                Text(value)
                    .font(bagArial(16))
                    .foregroundColor(.css(0xf2f6ff))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.css(0x9fc6ff))
            }
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(BagStyle.inputBox())
            .contentShape(Rectangle())
        }
        .disabled(disabled)
    }

    private func dateInput(_ text: Binding<String>) -> some View {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.dateFormat = "yyyy-MM-dd"
        let binding = Binding<Date>(get: { parser.date(from: text.wrappedValue) ?? Date() },
                                    set: { text.wrappedValue = parser.string(from: $0) })
        return HStack {
            DatePicker("", selection: binding, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(BagStyle.inputBox())
    }

    // MARK: Create (renderTestAddForm / renderTestBagEntry)

    private var addCard: some View {
        let entry = $model.entry
        let noTag = model.section == .noTag, outbound = model.section == .outbound
        let flights = outbound ? ["MU586", "MU578"] : ["MU583", "MU577"]
        return reportCard {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    field("Flight") { select(model.entry.flight, options: flights) { model.entry.flight = $0 } }
                    if outbound {
                        field("Date") { dateInput(entry.date) }
                        field("Type") {
                            select(model.entry.status, options: ["Not load bags", "Outbound rush", "Gate bag"]) { model.setOutboundStatus($0) }
                        }
                        if model.needsLocation {
                            field("Current location") { suggestInput(entry.location, options: ["Office", "Transfer", "CBS"]) }
                        }
                        ForEach(model.entry.bagTags.indices, id: \.self) { index in
                            HStack(alignment: .bottom, spacing: 8) {
                                field("Bag tag number") {
                                    bagTagInput(index)
                                }
                                squareButton(index == 0 ? "+" : "−") {
                                    if index == 0 { model.entry.bagTags.append("") } else if model.entry.bagTags.indices.contains(index) { model.entry.bagTags.remove(at: index) }
                                }
                                .accessibilityLabel(index == 0 ? "Add another bag tag" : "Remove bag tag")
                            }
                        }
                        if model.rushMode {
                            field("Rush tag number") { tagInput(entry.rushTagNumber) }
                            field("Rush To where?") { input("PVG", text: entry.rushToWhere, characters: true) }
                            field("AKE number?") { input(text: entry.akeNumber) }
                            field("Option: world tracer file #") { input(text: entry.worldTracerFileNumber) }
                        }
                        field("Comment") {
                            suggestInput(entry.comment, options: ["Expected", "Not Received", "Force loaded", "Gate Bag",
                                                                  "Bag Delete and Add back", "Passenger Showed Up, but baggage not received"])
                        }
                    } else {
                        field("Bag tag number") {
                            if noTag {
                                input(text: .constant("No Tag"), readOnly: true)
                            } else {
                                bagTagInput(0)
                            }
                        }
                        field("Date") { dateInput(entry.date) }
                        field("Bag type") {
                            select(model.entry.bagType, options: noTag ? ["Passenger bag", "Inbound rush"] : ["Passenger bag", "Inbound rush", "Co-mail"]) {
                                model.entry.bagType = $0
                            }
                        }
                        field("Current location") { suggestInput(entry.location, options: ["Office", "Transfer", "CBS"], readOnly: noTag) }
                        if noTag {
                            pickerField("color", "Color", value: model.entry.color, items: BaggageGuide.colors)
                            pickerField("type", "Baggage type", value: model.entry.type, items: BaggageGuide.types)
                            pickerField("descriptors", "Descriptive elements", value: model.entry.descriptors, items: BaggageGuide.descriptors)
                        }
                    }
                }
                submitButton
            }
        }
    }

    /// Looked up as soon as it is complete: a bag that is already there opens in LBS.
    private func bagTagInput(_ index: Int) -> some View {
        let tag = model.entry.bagTags.indices.contains(index) ? model.entry.bagTags[index] : ""
        return input("MU123456", text: Binding(get: { model.entry.bagTags.indices.contains(index) ? model.entry.bagTags[index] : "" },
                                               set: { model.setTag(index, String(bagNormalize($0).prefix(8))) }), characters: true)
            .overlay(alignment: .trailing) {
                if !tag.isEmpty, model.checking == tag { ProgressView().tint(.white).padding(.trailing, 13) }
            }
    }

    private func squareButton(_ title: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(bagArial(24, bold: true))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(shape.fill(Color.css(0x1a2d4c)))
                .overlay(shape.strokeBorder(Color.css(0x6685b1, bagAlpha(0x66)), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 2)
    }

    // MARK: No Tag identification (baggage-identification-picker.js)

    private func pickerField(_ kind: String, _ label: String, value: String, items: [BaggageGuideItem]) -> some View {
        let chosen = value.split(separator: ",").map(String.init).compactMap { code in items.first { $0.code == code } }
        let text = chosen.map { "\($0.short) · \($0.en)" }.joined(separator: ", ")
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return field(label) {
            Button { openPicker(kind) } label: {
                Text(text.isEmpty ? "Select" : text)
                    .font(bagArial(16))
                    .foregroundColor(BagStyle.white)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(shape.fill(Color.css(0x1a2d4c)))
                    .overlay(shape.strokeBorder(Color.css(0x6685b1, bagAlpha(0x66)), lineWidth: 1))
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
        }
    }

    private func openPicker(_ kind: String) {
        typeTab = "zipped"
        picker = BagPicker(kind: kind)
        nav.setPageHidesTabs(true)
    }

    private func closePicker() {
        picker = nil
        nav.setPageHidesTabs(false)
    }

    private func pickerValues(_ kind: String) -> [String] {
        let value = kind == "color" ? model.entry.color : kind == "type" ? model.entry.type : model.entry.descriptors
        return value.split(separator: ",").map(String.init)
    }

    private func pick(_ kind: String, _ code: String) {
        var values = pickerValues(kind)
        if kind == "descriptors" {
            let groupOf = { (value: String) in BaggageGuide.descriptors.first { $0.code == value }?.group ?? "" }
            if values.contains(code) {
                values.removeAll { $0 == code }
            } else {
                let group = groupOf(code)
                values = values.filter { value in
                    !(code == "X-M" && groupOf(value) == "material") &&
                    !(code == "X-E" && groupOf(value) == "external") &&
                    !(group == "material" && value == "X-M") &&
                    !(group == "external" && value == "X-E")
                }
                if values.count == 3 { return }
                values.append(code)
            }
        } else {
            values = [code]
        }
        let joined = values.joined(separator: ",")
        switch kind {
        case "color": model.entry.color = joined
        case "type": model.entry.type = joined
        default: model.entry.descriptors = joined
        }
        if kind != "descriptors" { closePicker() }
    }

    private func pickerSheet(_ picker: BagPicker) -> some View {
        let kind = picker.kind
        let selected = pickerValues(kind)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return ZStack {
            Color.css(0x17325a, bagAlpha(0x70))
                .background(.ultraThinMaterial)
                .ignoresSafeArea()
                .onTapGesture { closePicker() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button { closePicker() } label: {
                            Text("×")
                                .font(.system(size: 22))
                                .foregroundColor(.css(0x4875aa))
                                .frame(width: 42, height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xeef5ff)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                    }
                    .padding(.bottom, 12)
                    switch kind {
                    case "color":
                        grid(BaggageGuide.colors, photoKind: "color", kind: kind, selected: selected)
                    case "type":
                        HStack(spacing: 8) {
                            ForEach([("zipped", "Zippered bags"), ("unzipped", "Un-zippered bags"), ("other", "Miscellaneous")], id: \.0) { tab in
                                tabButton(tab.1, active: typeTab == tab.0) { typeTab = tab.0 }
                            }
                        }
                        .padding(.bottom, 14)
                        grid(BaggageGuide.types.filter { $0.group == typeTab }, photoKind: "type", kind: kind, selected: selected)
                    default:
                        Text("Select up to 3 elements")
                            .font(.system(size: 16))
                            .foregroundColor(.css(0x154581))
                        ForEach([("material", "Material"), ("basic", "Basic"), ("external", "External")], id: \.0) { group in
                            Text(group.1)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.css(0x154581))
                                .padding(.top, 18)
                                .padding(.bottom, 12)
                            grid(BaggageGuide.descriptors.filter { $0.group == group.0 }, photoKind: "descriptor", kind: kind, selected: selected)
                        }
                        Button { closePicker() } label: {
                            Text("Done")
                                .font(.system(size: 16))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(LinearGradient(colors: [.css(0x00bfdf), .css(0x0088ff)], startPoint: .leading, endPoint: .trailing)))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 16)
                    }
                }
                .padding(16)
            }
            .frame(maxHeight: UIScreen.main.bounds.height * 0.85)
            .fixedSize(horizontal: false, vertical: true)
            .background(shape.fill(Color.white))
            .overlay(shape.strokeBorder(Color.css(0xdbe7ff), lineWidth: 1))
            .shadow(color: .css(0x071b39, bagAlpha(0x40)), radius: 32, y: 20)
            .padding(.horizontal, 14)
        }
        .environment(\.colorScheme, .light)
        .accessibilityAddTraits(.isModal)
    }

    private func tabButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(active ? .white : .css(0x154581))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .background(Group {
                    if active { shape.fill(LinearGradient(colors: [.css(0x00bfdf), .css(0x0088ff)], startPoint: .leading, endPoint: .trailing)) }
                    else { shape.fill(Color.css(0xedf4ff)) }
                })
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func grid(_ items: [BaggageGuideItem], photoKind: String, kind: String, selected: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(items, id: \.code) { item in
                let on = selected.contains(item.code)
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Button { pick(kind, item.code) } label: {
                    VStack(spacing: 6) {
                        AsyncImage(url: BaggageGuide.photo(photoKind, item.code)) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Color.clear
                        }
                        .frame(width: 64, height: 64)
                        Text(item.short)
                            .font(.system(size: 16, weight: .bold))
                        Text(item.en)
                            .font(.system(size: 11))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.css(0x154581))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(shape.fill(on ? Color.css(0xeef8ff) : Color.css(0xf9fcff)))
                    .overlay(shape.strokeBorder(on ? Color.css(0x009aff) : Color.css(0xdbe7ff), lineWidth: on ? 2 : 1))
                    .shadow(color: .css(0x123d70, bagAlpha(0x10)), radius: 4, y: 3)
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    // MARK: Departure Rush Bag (#departure-rush-panel)

    private func rushLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(bagArial(12, bold: true))
            .tracking(0.6)
            .foregroundColor(BagStyle.label)
    }

    private func rushInput(_ label: String, _ text: Binding<String>, placeholder: String = "", tag: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            rushLabel(label)
            TextField(placeholder, text: tag ? Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String(model.rushTagInput($0).prefix(8)) }) : text)
                .font(bagArial(14, bold: true))
                .foregroundColor(.css(0xf2f6ff))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .disabled(model.rushSaving)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(BagStyle.inputBox())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rushPanel: some View {
        glassCard {
            VStack(alignment: .leading, spacing: 14) {
                rushInput("Original Tag Number", $model.rushOriginal, placeholder: "MU123456", tag: true)
                rushInput("RUSH Tag Number", $model.rushTag, placeholder: "MU123456", tag: true)
                rushInput("WorldTracer File Number (Optional)", $model.rushWorldTracer, placeholder: "Can be added later")
                itinerary
                submitButton
            }
        }
    }

    private var itinerary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RUSH Itinerary")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
            ForEach($model.rushFlights) { $flight in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        dateInput($flight.flightDate)
                        if model.rushFlights.count > 1 {
                            Button { model.removeRushFlight(flight.id) } label: {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.css(0xff9c93))
                                    .frame(width: 44, height: 44)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0xd8383d, 0.2)))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove flight")
                        }
                    }
                    HStack(alignment: .bottom, spacing: 8) {
                        rushInput("Flight", $flight.flightNumber, placeholder: "MU586").layoutPriority(1)
                        rushInput("From", $flight.from, placeholder: "LAX").frame(width: 84)
                        rushInput("To", $flight.to, placeholder: "PVG").frame(width: 84)
                    }
                }
                .disabled(model.rushSaving)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.css(0x061325, bagAlpha(0x55))))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.css(0x9fc6ff, bagAlpha(0x33)), lineWidth: 1))
            }
            Button { model.addRushFlight() } label: {
                Text("+ Add Flight")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(BagStyle.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().fill(Color.css(0x1a2d4c)))
                    .overlay(Capsule().strokeBorder(Color.css(0x6fc0ff, 0.6), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(model.rushSaving || model.rushFlights.count >= 20)
            .opacity(model.rushSaving || model.rushFlights.count >= 20 ? 0.55 : 1)
        }
    }
}
