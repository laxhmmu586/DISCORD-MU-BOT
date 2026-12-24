import SwiftUI
import UIKit

// MARK: - Native Baggage
//
// The app's Baggage page (public/public/baggage.html with baggage.js, baggage-rush.js,
// baggage-identification-picker.js and baggage-guide.js), drawn natively. Same calls and
// bodies: GET /test-baggage/:tag, POST /test-baggage, POST /test-baggage/:tag/update,
// GET /cbs-unresolved-baggage, POST /cbs-unresolved-baggage/:row/update and
// POST /cbs-worldtracer-cases. The look is services.css + report-admin.css +
// baggage-rush.css + baggage-identification-picker.css at 390 px with the app's mufc-svc
// overrides (the same dark glass as the native Report page).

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

/// titleCaseTestLabel.
private func bagTitleCase(_ value: String) -> String {
    if value.lowercased() == "status" { return "Type" }
    let spaced = value.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
    return bagCapitalize(spaced)
}

/// capitalizeTestType: upper-case the first letter of every word (\b\w).
private func bagCapitalize(_ value: String) -> String {
    var out = ""
    var previousWord = false
    for char in value {
        let word = char.isLetter || char.isNumber || char == "_"
        out += (word && !previousWord) ? char.uppercased() : String(char)
        previousWord = word
    }
    return out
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

private struct BagOnHand: Hashable {
    let rowNumber: String
    let label: String
}

private enum BagUpdateMode: String, CaseIterable {
    case rush, location, shipping, exchange
    var title: String {
        switch self {
        case .rush: return "Rush"
        case .location: return "Bag location update"
        case .shipping: return "Shipping"
        case .exchange: return "Exchange"
        }
    }
}

@MainActor
private final class BaggageModel: ObservableObject {
    enum Output {
        case hint
        case muted(String)
        case failure(String)
        case record(ReportJSON, BagUpdateMode?, String)
        case choice(String)
        case add(String, outbound: Bool)
        case exchange(String, [BagOnHand])
        case exchanged(String, old: String)
        case noTagSaved
    }

    @Published var search = ""
    @Published var searching = false
    @Published var output: Output = .hint
    @Published var entry = BagEntry(flight: "MU583", date: "")
    @Published var formStatus = ""
    @Published var submitting = false
    @Published var update: [String: String] = [:]
    @Published var exchangeRow = ""
    @Published var accountName = "Account"
    @Published var accountAvatar: String?
    @Published var profileAllowed = false

    // Departure Rush Bag (baggage-rush.js)
    @Published var rushOpen = false
    @Published var rushWorldTracer = ""
    @Published var rushOriginal = ""
    @Published var rushTag = ""
    @Published var rushFlights: [BagRushFlight] = []
    @Published var rushStatus = ""
    @Published var rushStatusTone = 0 // 0 plain, 1 warn, 2 fail
    @Published var rushSaving = false

    private var started = false

    func start() {
        guard !started else { return }
        started = true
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

    // MARK: Search (searchTestBag)

    func setSearch(_ value: String) {
        let normalized = bagNormalize(value)
        if normalized != search { search = normalized }
    }

    func runSearch() {
        guard !searching else { return }
        let tag = bagNormalize(search)
        guard bagValid(tag) else {
            output = .failure("Bag tag must match MU123456, B6123456, or 3U515289 format.")
            return
        }
        search = tag
        output = .muted("Searching \(tag)...")
        searching = true
        Task {
            defer { searching = false }
            do {
                let data = try await api("/test-baggage/\(bagEncode(tag))")
                if data["found"]?.truthy == true, let record = data["record"], record.truthy {
                    showRecord(record)
                } else {
                    output = .choice(tag)
                }
            } catch {
                output = .failure(message(error, "Baggage lookup failed."))
            }
        }
    }

    // MARK: Record (renderTestRecord)

    func showRecord(_ record: ReportJSON, mode: BagUpdateMode? = nil, message: String = "") {
        output = .record(record, mode, message)
        formStatus = ""
        if let mode = mode {
            var values: [String: String] = [:]
            switch mode {
            case .rush:
                for key in ["rushTagNumber", "rushToWhere", "akeNumber", "worldTracerFileNumber", "comment"] { values[key] = bagText(record[key]) }
            case .location: values["location"] = bagText(record["location"])
            case .shipping:
                values["trackingNumber"] = bagText(record["trackingNumber"])
                values["shippingFee"] = bagText(record["shippingFee"])
            case .exchange: values["newTagNumber"] = ""
            }
            update = values
        }
    }

    // MARK: Create (renderTestAddForm)

    func openNoTag() {
        guard !searching else { return }
        var bag = BagEntry(flight: "MU583", date: bagToday())
        bag.noTag = true
        bag.bagTags = ["No Tag"]
        bag.location = "Office"
        entry = bag
        formStatus = ""
        output = .add("No Tag", outbound: false)
    }

    func chooseCreate(_ outbound: Bool) {
        var bag = BagEntry(flight: outbound ? "MU578" : "MU583", date: bagToday())
        bag.bagTags = [bagNormalize(search)]
        bag.location = outbound ? "" : "Office"
        entry = bag
        formStatus = ""
        output = .add(bagNormalize(search), outbound: outbound)
    }

    func back() {
        if case .add = output, entry.noTag { output = .hint; return }
        output = .choice(bagNormalize(search))
    }

    func openExchange() {
        let tag = bagNormalize(search)
        output = .muted("Loading Open On-hand cases...")
        Task {
            do {
                let data = try await api("/cbs-unresolved-baggage")
                let rows = (data["rows"]?.list ?? []).filter { !($0["resolvedAt"]?.truthy ?? false) }.map { row -> BagOnHand in
                    let kind = [bagText(row["bagType"]), bagText(row["status"])].first { !$0.isEmpty } ?? "On-hand"
                    let place = bagText(row["location"]).isEmpty ? "-" : bagText(row["location"])
                    return BagOnHand(rowNumber: row["rowNumber"]?.text ?? "", label: "\(row["bagTag"]?.text ?? "") · \(kind) · \(place)")
                }
                exchangeRow = ""
                formStatus = ""
                output = .exchange(tag, rows)
            } catch {
                output = .failure(message(error, "Open On-hand lookup failed."))
            }
        }
    }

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
        }
        if entry.date.isEmpty { return "Please fill out the date." }
        if outbound {
            if needsLocation, entry.location.trimmingCharacters(in: .whitespaces).isEmpty { return "Please fill out the current location." }
            if rushMode {
                if entry.rushTagNumber.isEmpty { return "Please fill out the rush tag number." }
                if entry.rushToWhere.isEmpty { return "Please fill out Rush To where?" }
                if entry.akeNumber.isEmpty { return "Please fill out the AKE number." }
            }
        } else if entry.location.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Please fill out the current location."
        }
        return nil
    }

    func submitCreate(outbound: Bool) {
        guard !submitting else { return }
        if let problem = createProblem(outbound: outbound) { formStatus = problem; return }
        submitting = true
        formStatus = "Saving..."
        let bag = entry
        Task {
            defer { submitting = false }
            do {
                let user = await bagUserName()
                let tags = outbound ? bag.bagTags.map(bagNormalize) : [bagNormalize(bag.bagTags.first ?? "")]
                if tags.isEmpty { throw NativeAPI.Failure.message("Please add at least one bag.") }
                var saved: [ReportJSON] = []
                for tag in tags {
                    if !bag.noTag, !bagValid(tag) {
                        throw NativeAPI.Failure.message("Each bag tag must match MU123456, B6123456, or 3U515289 format.")
                    }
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
                    if let record = data["record"], record.truthy { saved.append(record) }
                }
                if bag.noTag, !saved.isEmpty { output = .noTagSaved; return }
                if let last = saved.last {
                    showRecord(last, message: "Saved \(saved.count) bag\(saved.count == 1 ? "" : "s").")
                } else {
                    formStatus = ""
                }
            } catch {
                formStatus = message(error, "Save failed.")
            }
        }
    }

    // MARK: Update (submitTestUpdate)

    func submitUpdate(record: ReportJSON, mode: BagUpdateMode) {
        guard !submitting else { return }
        let required: [String: String]
        switch mode {
        case .rush: required = ["rushTagNumber": "the rush tag number", "rushToWhere": "Rush To where?", "akeNumber": "the AKE number"]
        case .location: required = ["location": "the current location"]
        case .shipping: required = ["trackingNumber": "the tracking number", "shippingFee": "the shipping fee"]
        case .exchange: required = ["newTagNumber": "the new tag number"]
        }
        for key in ["rushTagNumber", "rushToWhere", "akeNumber", "location", "trackingNumber", "shippingFee", "newTagNumber"] {
            if let name = required[key], (update[key] ?? "").isEmpty { formStatus = "Please fill out \(name)."; return }
        }
        if mode == .exchange, (update["newTagNumber"] ?? "").range(of: #"^[A-Z0-9]{2}[0-9]{6}$"#, options: .regularExpression) == nil {
            formStatus = "Please match the requested format."
            return
        }
        submitting = true
        formStatus = "Updating..."
        let bagTag = record["bagTag"]?.text ?? ""
        let values = update
        Task {
            defer { submitting = false }
            do {
                let user = await bagUserName()
                if mode == .exchange {
                    let newTag = bagNormalize(values["newTagNumber"] ?? "")
                    if !bagValid(newTag) { throw NativeAPI.Failure.message("New tag must match MU123456, B6123456, or 3U515289 format.") }
                    let unresolved = try await api("/cbs-unresolved-baggage")
                    guard let onHand = (unresolved["rows"]?.list ?? []).first(where: {
                        !($0["resolvedAt"]?.truthy ?? false) && bagNormalize($0["bagTag"]?.text ?? "") == bagNormalize(bagTag)
                    }) else { throw NativeAPI.Failure.message("This bag does not have an Open On-hand case.") }
                    _ = try await api("/cbs-unresolved-baggage/\(bagEncode(onHand["rowNumber"]?.text ?? ""))/update",
                                      body: ["action": "exchange", "newTagNumber": newTag, "updatedBy": user])
                    let baggage = try await api("/test-baggage/\(bagEncode(newTag))")
                    if let next = baggage["record"], next.truthy { showRecord(next, message: "Exchange completed.") } else { formStatus = "" }
                    return
                }
                var payload: [String: Any] = ["type": mode.rawValue, "updatedBy": user]
                for key in ["rushTagNumber", "rushToWhere", "akeNumber", "worldTracerFileNumber", "comment", "location", "trackingNumber", "shippingFee"] {
                    payload[key] = values[key] ?? ""
                }
                let data = try await api("/test-baggage/\(bagEncode(bagTag))/update", body: payload)
                if let next = data["record"], next.truthy { showRecord(next, message: "Updated.") } else { formStatus = "" }
            } catch {
                formStatus = message(error, "Save failed.")
            }
        }
    }

    // MARK: Exchange from the choice cards (submitTestExchange)

    func submitExchange(newTag: String) {
        guard !submitting else { return }
        if exchangeRow.isEmpty { formStatus = "Select an Open On-hand tag."; return }
        submitting = true
        formStatus = "Exchanging..."
        let row = exchangeRow
        Task {
            defer { submitting = false }
            do {
                let tag = bagNormalize(newTag)
                if !bagValid(tag) { throw NativeAPI.Failure.message("New tag must match MU123456, B6123456, or 3U515289 format.") }
                let user = await bagUserName()
                let data = try await api("/cbs-unresolved-baggage/\(bagEncode(row))/update",
                                         body: ["action": "exchange", "newTagNumber": tag, "updatedBy": user])
                let old = data["record"]?["exchangeHistory"]?.list.last?["oldTag"]
                let baggage = try await api("/test-baggage/\(bagEncode(tag))")
                if let record = baggage["record"], record.truthy {
                    showRecord(record, message: "Exchange completed.")
                } else {
                    output = .exchanged(tag, old: old?.truthy == true ? old!.text : "-")
                }
            } catch {
                formStatus = message(error, "Save failed.")
            }
        }
    }

    // MARK: Departure Rush Bag (baggage-rush.js)

    private func resetRushFlights() {
        rushFlights = [BagRushFlight(flightDate: bagToday(), flightNumber: "MU586", from: "LAX", to: "PVG")]
    }

    func toggleRush(_ open: Bool) {
        guard !rushSaving else { return }
        if open, rushFlights.isEmpty { resetRushFlights() }
        rushOpen = open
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
                var text = result["updated"]?.truthy == true ? "Rush Bag updated in CBS." : "Rush Bag saved to CBS."
                if let failure = result["discordError"], failure.truthy {
                    rushStatusTone = 1
                    text += " Discord notification failed: \(failure.text)"
                } else if result["discord"]?["sent"]?.truthy == true {
                    text += " Discord notification sent."
                } else if let reason = result["discord"]?["reason"], reason.truthy {
                    text += " \(reason.text)"
                }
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

/// The glowing submit / .report-run button (mufc-svc).
private struct BagGlowButton: View {
    let title: String
    var height: CGFloat = 40
    var size: CGFloat = 13
    var bold = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(bagArial(size, bold: bold))
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(shape.fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)], startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(Color.css(0x6fc0ff), lineWidth: 1.5))
                .overlay(shape.inset(by: 1.5).stroke(LinearGradient(colors: [Color.white.opacity(0.12), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.1)), lineWidth: 1))
                .shadow(color: .css(0x3d9bff, bagAlpha(0x59)), radius: 8)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }
}

/// .test-add-button / .test-back-button / .test-mode-actions button (report-admin.css).
private struct BagDarkButton: View {
    let title: String
    var selected = false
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
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// flex-wrap rows.
private struct BagFlow: Layout {
    var spacing: CGFloat = 10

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
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > 0, x + size.width > bounds.width { y += row + spacing; x = 0; row = 0 }
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// The bag icon of the Departure Rush Bag tile and the Flights BAGGAGE tile.
private struct BagIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2, oy = rect.minY + (rect.height - 24 * s) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        path.addRoundedRect(in: CGRect(x: ox + 5 * s, y: oy + 7 * s, width: 14 * s, height: 13 * s), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.move(to: p(9, 7)); path.addLine(to: p(9, 3)); path.addLine(to: p(15, 3)); path.addLine(to: p(15, 7))
        path.move(to: p(9, 10)); path.addLine(to: p(9, 17))
        path.move(to: p(15, 10)); path.addLine(to: p(15, 17))
        path.move(to: p(8, 20)); path.addLine(to: p(8, 22))
        path.move(to: p(16, 20)); path.addLine(to: p(16, 22))
        return path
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
    @FocusState private var searchFocused: Bool

    private static let background: UIImage? = {
        let css = AppStyle.css
        guard let anchor = css.range(of: "html.mufc-svc body.service-page"),
              let start = css.range(of: "data:image/webp;base64,", range: anchor.upperBound..<css.endIndex),
              let end = css.range(of: "'", range: start.upperBound..<css.endIndex),
              let data = Data(base64Encoded: String(css[start.upperBound..<end.lowerBound])) else { return nil }
        return UIImage(data: data)
    }()

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.css(0x0a2233).ignoresSafeArea()
                if let image = Self.background {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom, alignment: .top)
                        .clipped()
                        .ignoresSafeArea()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        VStack(alignment: .leading, spacing: 18) {
                            intro
                            sections
                            if model.rushOpen {
                                rushPanel
                            } else {
                                searchCard
                                output
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 110)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                if menuOpen { accountMenu }
                if let picker = picker { pickerSheet(picker) }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { model.start() }
        .onDisappear { if picker != nil { nav.setPageHidesTabs(false) } }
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

    // MARK: Title and the two parts of the page

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { nav.load(path: "/flights.html") } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.left").font(.system(size: 13, weight: .medium))
                    Text("Flight services").font(.system(size: 14))
                }
                .foregroundColor(.css(0xdbe7f7))
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            NativeTitle(nav: nav) {
                Text("Baggage")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.css(0xf5f9ff))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var sections: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 0) {
            sectionButton("Bag Tag Search", selected: !model.rushOpen) {
                Image(systemName: "tag").font(.system(size: 19, weight: .medium)).scaleEffect(x: -1, y: 1)
            } action: { model.toggleRush(false) }
            sectionButton("Departure Rush Bag", selected: model.rushOpen) {
                BagIcon().stroke(Color.white, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)).frame(width: 23, height: 23)
            } action: { model.toggleRush(true) }
        }
        .background(shape.fill(Color.css(0x0a2540, 0.6)))
        .overlay(shape.strokeBorder(Color.css(0x9fc6ff, 0.28), lineWidth: 1).allowsHitTesting(false))
        .disabled(model.rushSaving)
    }

    private func sectionButton<Icon: View>(_ title: String, selected: Bool, @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            searchFocused = false
            withAnimation(.easeOut(duration: 0.18)) { action() }
        } label: {
            HStack(spacing: 7) {
                icon()
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(shape.fill(BagStyle.active).opacity(selected ? 1 : 0))
            .overlay(shape.strokeBorder(Color.css(0x6fc0ff), lineWidth: 1.2).opacity(selected ? 1 : 0))
            .shadow(color: .css(0x3d9bff, selected ? 0.45 : 0), radius: 7)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Bag Tag Search

    private func glassCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(alignment: .leading, spacing: 0, content: content)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LinearGradient(colors: [.css(0x14304f, bagAlpha(0xb8)), .css(0x081a30, bagAlpha(0xcc))],
                                                  startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1))))
            .overlay(shape.strokeBorder(Color.css(0x9fc6ff, bagAlpha(0x2e)), lineWidth: 1))
            .overlay(shape.inset(by: 1).stroke(LinearGradient(colors: [Color.white.opacity(bagAlpha(0x14)), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.04)), lineWidth: 1))
            .shadow(color: .black.opacity(bagAlpha(0x59)), radius: 22, y: 22)
    }

    private var searchCard: some View {
        glassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("BAG TAG NUMBER").font(.system(size: 12, weight: .semibold)).tracking(1.2).foregroundColor(.css(0xe3edfb))
                    Spacer(minLength: 8)
                    Text("Format: MU123456").font(.system(size: 13)).foregroundColor(.css(0xb9c8de))
                }
                .lineLimit(1)
                TextField("MU123456", text: Binding(get: { model.search }, set: { model.setSearch($0) }))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(.css(0xf2f6ff))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit { model.runSearch() }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(BagStyle.inputBox())
                    .accessibilityLabel("Bag tag number")
                HStack(spacing: 14) {
                    searchButton("Search", main: true) { model.runSearch() }
                        .disabled(model.searching)
                        .opacity(model.searching ? 0.55 : 1)
                    searchButton("No Tag", main: false) { model.openNoTag() }
                        .frame(width: 122)
                }
            }
        }
    }

    private func searchButton(_ title: String, main: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            searchFocused = false
            action()
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(shape.fill(BagStyle.active).opacity(main ? 1 : 0))
                .overlay(shape.strokeBorder(main ? Color.css(0x6fc0ff) : Color.css(0x9cc8ea, 0.7), lineWidth: 1.2))
                .shadow(color: .css(0x3d9bff, main ? 0.45 : 0), radius: 7)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    /// Where the result comes: nothing searched yet, searching, or why there is none.
    private func notice(_ text: String, symbol: String) -> some View {
        glassCard {
            VStack(spacing: 14) {
                if model.searching {
                    ProgressView().tint(.white).frame(height: 32)
                } else {
                    Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundColor(.css(0xc9d9ee)).frame(height: 32)
                }
                Text(text)
                    .font(.system(size: 15))
                    .foregroundColor(.css(0xc3d2e8))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(bagArial(11, bold: true))
            .tracking(1)
            .foregroundColor(BagStyle.label)
    }

    private func muted(_ text: String) -> some View {
        Text(text)
            .font(bagArial(13))
            .lineSpacing(13 * 1.6 - 15)
            .foregroundColor(BagStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var output: some View {
        switch model.output {
        case .hint:
            notice("No search yet.", symbol: "magnifyingglass")
        case .muted(let text):
            notice(text, symbol: "magnifyingglass")
        case .failure(let text):
            notice(text, symbol: "exclamationmark.circle")
        case let .record(record, mode, message):
            recordCard(record, mode: mode, message: message)
        case .choice(let tag):
            choiceCard(tag)
        case let .add(tag, outbound):
            addCard(tag, outbound: outbound)
        case let .exchange(tag, rows):
            exchangeCard(tag, rows: rows)
        case let .exchanged(tag, old):
            reportCard {
                cardTitle(tag, "Exchange completed.")
                exchangeSummary(old: old, new: tag, wide: false)
            }
        case .noTagSaved:
            reportCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No Tag").font(bagArial(24, bold: true)).foregroundColor(.white)
                    Text("Saved to CBS On Hand.").font(bagArial(16)).foregroundColor(BagStyle.white)
                }
                HStack {
                    BagDarkButton(title: "Register another No Tag bag") { model.openNoTag() }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: .test-report-card

    private func reportCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 0, content: content)
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LinearGradient(colors: [.css(0x0c2442, bagAlpha(0xaa)), .css(0x06132d, bagAlpha(0xb8))],
                                                  startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1))))
            .overlay(shape.strokeBorder(Color.css(0x8eb9e7, bagAlpha(0x4d)), lineWidth: 1))
            .shadow(color: .black.opacity(0.36), radius: 30, y: 28)
            .shadow(color: .css(0x47c4ff, 0.13), radius: 17)
            .padding(.bottom, 16)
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

    private func recordCard(_ record: ReportJSON, mode: BagUpdateMode?, message: String) -> some View {
        reportCard {
            cardTitle(record["bagTag"]?.text ?? "", bagText(record["direction"]).isEmpty ? "Baggage report" : bagText(record["direction"]))
            if !message.isEmpty {
                muted(message).padding(.vertical, 13)
            }
            timeline(record["history"]?.list ?? [])
            if let mode = mode {
                Text("Update")
                    .font(bagArial(18.72, bold: true))
                    .foregroundColor(BagStyle.white)
                    .padding(.bottom, 10)
                updateForm(record, mode: mode)
            } else {
                HStack {
                    Spacer(minLength: 0)
                    BagDarkButton(title: "Update") { model.showRecord(record, mode: .rush) }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: Timeline (renderTestTimeline)

    private static func historyDate(_ value: ReportJSON?) -> Date? {
        guard let value = value, value.truthy else { return nil }
        if case .number(let raw) = value, let ms = Double(raw) { return Date(timeIntervalSince1970: ms / 1000) }
        let text = value.text
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }

    private static func format(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    @ViewBuilder private func timeline(_ history: [ReportJSON]) -> some View {
        let rows = Array(history.reversed())
        if rows.isEmpty {
            muted("No updates yet.").padding(.vertical, 13)
        } else {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(rows.indices, id: \.self) { index in
                    timelineItem(rows[index], latest: index == 0)
                }
            }
            .padding(.leading, 40)
            .background(alignment: .topLeading) {
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: [Color(red: 235 / 255, green: 246 / 255, blue: 1, opacity: 0.98),
                                                      Color(red: 205 / 255, green: 229 / 255, blue: 247 / 255, opacity: 0.88)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 5, height: max(0, proxy.size.height - 28 - 18))
                        .shadow(color: Color(red: 163 / 255, green: 224 / 255, blue: 1, opacity: 0.18), radius: 6)
                        .offset(x: 20 - 2.5, y: 28)
                }
            }
            .padding(.top, 18)
            .padding(.bottom, 20)
        }
    }

    private func timelineItem(_ item: ReportJSON, latest: Bool) -> some View {
        let stamp = Self.historyDate(item["at"])
        let time = stamp.map { Self.format($0, "jjmm") } ?? ""
        let date = stamp.map { Self.format($0, "yMd") } ?? ""
        let raw = (item["type"]?.truthy == true ? item["type"]!.text : "update").trimmingCharacters(in: .whitespacesAndNewlines)
        let created = raw.range(of: "created", options: .caseInsensitive) != nil
            || raw.range(of: #"^update\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        let display = bagCapitalize(created ? raw : "Update \(raw)")
        let by = bagText(item["by"])
        let details = (item["details"]?.pairs ?? []).filter { !$0.value.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.value.truthy }
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(time.isEmpty ? date : time)
                    .font(bagArial(16, bold: true))
                    .foregroundColor(.white)
                if !time.isEmpty, !date.isEmpty {
                    Text(date)
                        .font(bagArial(11, bold: true))
                        .foregroundColor(BagStyle.muted)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .frame(width: 72, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(display + (by.isEmpty ? "" : " by \(by)"))
                    .font(bagArial(16, bold: true))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                if details.isEmpty {
                    Text(date.isEmpty ? "Saved" : date)
                        .font(bagArial(16))
                        .foregroundColor(.white.opacity(0.76))
                        .padding(.top, 3)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(details.indices, id: \.self) { index in
                            HStack(alignment: .top, spacing: 12) {
                                Text(bagTitleCase(details[index].key).uppercased())
                                    .font(bagArial(12, bold: true))
                                    .foregroundColor(Color(red: 210 / 255, green: 231 / 255, blue: 1, opacity: 0.72))
                                    .frame(width: 100, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(details[index].value.text)
                                    .font(bagArial(16))
                                    .foregroundColor(.white.opacity(0.88))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 239 / 255, green: 245 / 255, blue: 1, opacity: 0.1)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(red: 210 / 255, green: 231 / 255, blue: 1, opacity: 0.16)))
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(latest ? Color.css(0x5fe276) : Color.css(0x0b3447))
                .frame(width: 6, height: 6)
                .overlay(Circle().strokeBorder(Color(red: 226 / 255, green: 239 / 255, blue: 251 / 255, opacity: 0.97), lineWidth: 6).frame(width: 18, height: 18))
                .frame(width: 18, height: 18)
                .shadow(color: latest ? .css(0x5fe276, 0.34) : Color(red: 2 / 255, green: 16 / 255, blue: 28 / 255, opacity: 0.28), radius: latest ? 9 : 5, y: 2)
                .offset(x: -29, y: 6)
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

    private func textArea(_ text: Binding<String>) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return TextField("", text: text, axis: .vertical)
            .font(bagArial(16))
            .foregroundColor(.css(0xf0f4ff))
            .lineLimit(3...8)
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .frame(minHeight: 88, alignment: .topLeading)
            .background(shape.fill(Color.css(0x041124, bagAlpha(0xa8))))
            .overlay(shape.strokeBorder(Color.css(0x98c4ef, bagAlpha(0x48)), lineWidth: 1))
    }

    private func actions(_ title: String, action: @escaping () -> Void) -> some View {
        actions(title, action: action) { EmptyView() }
    }

    private func actions<Extra: View>(_ title: String, action: @escaping () -> Void, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BagGlowButton(title: title.uppercased(), size: 16, bold: true, disabled: model.submitting, action: action)
                    .fixedSize(horizontal: true, vertical: false)
                extra()
            }
            if !model.formStatus.isEmpty { muted(model.formStatus) }
        }
        .padding(.top, 4)
    }

    // MARK: Update form (renderTestUpdateForm)

    private func updateBinding(_ key: String) -> Binding<String> {
        Binding(get: { model.update[key] ?? "" }, set: { model.update[key] = $0 })
    }

    private func updateForm(_ record: ReportJSON, mode: BagUpdateMode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            BagFlow(spacing: 10) {
                ForEach(BagUpdateMode.allCases, id: \.self) { option in
                    BagDarkButton(title: option.title, selected: option == mode) { model.showRecord(record, mode: option) }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 12) {
                switch mode {
                case .rush:
                    field("Rush tag number") { input(text: updateBinding("rushTagNumber")) }
                    field("Rush To where?") { input(text: updateBinding("rushToWhere")) }
                    field("AKE number?") { input(text: updateBinding("akeNumber")) }
                    field("Option: world tracer file #") { input(text: updateBinding("worldTracerFileNumber")) }
                    field("Comment") { textArea(updateBinding("comment")) }
                case .location:
                    field("Current location") { input(text: updateBinding("location")) }
                case .shipping:
                    field("Tracking number") { input(text: updateBinding("trackingNumber")) }
                    field("Shipping fee") { input(text: updateBinding("shippingFee")) }
                case .exchange:
                    exchangeSummary(old: record["bagTag"]?.text ?? "", new: "New tag", wide: true)
                    field("New tag number") { tagInput(updateBinding("newTagNumber")) }
                }
                actions("Update", action: { model.submitUpdate(record: record, mode: mode) }) {
                    BagDarkButton(title: "Close") { model.showRecord(record) }
                }
            }
            .padding(.top, 12)
        }
    }

    // MARK: Exchange summary (.test-exchange-summary)

    private func exchangeSummary(old: String, new: String, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(wide ? "CURRENT TAG" : "EXCHANGE")
                .font(bagArial(11, bold: true))
                .tracking(1)
                .foregroundColor(.css(0xbcd8ff))
            HStack(spacing: 0) {
                pill(old, fill: .css(0xedf2f8), ink: .css(0x667085))
                ZStack {
                    HStack(spacing: 0) {
                        dots.frame(width: 27)
                        Spacer(minLength: 0)
                        dots.frame(width: 27)
                    }
                    .padding(.horizontal, -27 + 18)
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().strokeBorder(Color.css(0xb9d7ff), lineWidth: 1))
                        .overlay(Text("→").font(.system(size: 20, weight: .bold)).foregroundColor(.css(0x2878dc)))
                        .frame(width: 28, height: 28)
                        .shadow(color: Color(red: 40 / 255, green: 120 / 255, blue: 220 / 255, opacity: 0.1), radius: 3.5, y: 2)
                    Text("EXCHANGE")
                        .font(.system(size: 8, weight: .black))
                        .tracking(0.3)
                        .foregroundColor(.css(0x69a8ff))
                        .offset(y: 31 - 14 + 4)
                }
                .frame(width: 74, height: 30)
                pill(new, fill: .css(0xedf8f0), ink: .css(0x288843))
            }
            .padding(.top, 3)
            .padding(.bottom, 15)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 105 / 255, green: 168 / 255, blue: 1, opacity: 0.13))
        .overlay(alignment: .leading) { Rectangle().fill(Color.css(0x69a8ff)).frame(width: 4) }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var dots: some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
            }
            .stroke(Color.css(0xa9c8ef), style: StrokeStyle(lineWidth: 2, dash: [2, 2]))
        }
        .frame(height: 2)
    }

    private func pill(_ text: String, fill: Color, ink: Color) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .black))
            .tracking(0.26)
            .foregroundColor(ink)
            .lineLimit(1)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .frame(minWidth: 96, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
            .fixedSize()
    }

    // MARK: Choice (renderTestAddChoice)

    private func choiceCard(_ tag: String) -> some View {
        reportCard {
            cardTitle(tag, "No matching bag found.")
            VStack(spacing: 14) {
                choice("🛬", "Inbound", color: .css(0xbaf6ff)) { model.chooseCreate(false) }
                choice("🛫", "Outbound", color: .css(0xc8ffd7)) { model.chooseCreate(true) }
                choice("⇄", "Exchange", color: .css(0xc9dcff)) { model.openExchange() }
            }
            .padding(.top, 28)
            .padding(.bottom, 10)
        }
    }

    private func choice(_ icon: String, _ title: String, color: Color, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 12) {
                Text(icon)
                    .font(.system(size: 64))
                    .frame(width: 150, height: 96)
                    .shadow(color: Color(red: 175 / 255, green: 246 / 255, blue: 1, opacity: 0.18), radius: 10, y: 12)
                Text(title.uppercased())
                    .font(bagArial(22, bold: true))
                    .tracking(1)
                    .foregroundColor(color)
            }
            .padding(28)
            .frame(maxWidth: .infinity, minHeight: 230)
            .background(shape.fill(LinearGradient(colors: [Color(red: 229 / 255, green: 247 / 255, blue: 1, opacity: 0.12),
                                                           Color(red: 10 / 255, green: 58 / 255, blue: 75 / 255, opacity: 0.32)],
                                                  startPoint: UnitPoint(x: 0.3, y: 0), endPoint: UnitPoint(x: 0.7, y: 1))))
            .background(shape.fill(RadialGradient(colors: [Color(red: 102 / 255, green: 218 / 255, blue: 1, opacity: 0.22), .clear],
                                                  center: UnitPoint(x: 0.5, y: 0.2), startRadius: 0, endRadius: 192)))
            .overlay(shape.strokeBorder(Color(red: 106 / 255, green: 225 / 255, blue: 1, opacity: 0.52), lineWidth: 1))
            .shadow(color: Color(red: 4 / 255, green: 20 / 255, blue: 34 / 255, opacity: 0.24), radius: 23, y: 18)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    // MARK: Create (renderTestAddForm / renderTestBagEntry)

    private func addCard(_ tag: String, outbound: Bool) -> some View {
        let entry = $model.entry
        let noTag = model.entry.noTag
        let flights = outbound ? ["MU586", "MU578"] : ["MU583", "MU577"]
        return reportCard {
            cardTitle(noTag ? "NO TAG BAGS" : (tag.isEmpty ? "New bag" : tag),
                      noTag ? "Register an inbound bag without a tag." : "No matching bag found.")
            HStack {
                BagDarkButton(title: "Back") { model.back() }
            }
            .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(outbound ? "OUTBOUND BAG" : "INBOUND BAG")
                    .font(bagArial(12, bold: true))
                    .tracking(1)
                    .foregroundColor(BagStyle.muted)
                    .frame(minHeight: 34)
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
                                    tagInput(Binding(get: { model.entry.bagTags.indices.contains(index) ? model.entry.bagTags[index] : "" },
                                                     set: { if model.entry.bagTags.indices.contains(index) { model.entry.bagTags[index] = $0 } }))
                                }
                                .frame(maxWidth: 320)
                                squareButton(index == 0 ? "+" : "−") {
                                    if index == 0 { model.entry.bagTags.append("") } else { model.entry.bagTags.remove(at: index) }
                                }
                                .accessibilityLabel(index == 0 ? "Add another bag tag" : "Remove bag tag")
                            }
                        }
                        if model.rushMode {
                            field("Rush tag number") { input(text: entry.rushTagNumber) }
                            field("Rush To where?") { input(text: entry.rushToWhere) }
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
                                tagInput(Binding(get: { model.entry.bagTags.first ?? "" }, set: { model.entry.bagTags = [$0] }))
                            }
                        }
                        .frame(maxWidth: 320, alignment: .leading)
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
                .padding(.top, 12)
            }
            .padding(.top, 16)
            .overlay(Rectangle().fill(Color(red: 210 / 255, green: 231 / 255, blue: 1, opacity: 0.14)).frame(height: 1), alignment: .top)
            .padding(.top, 18)
            actions("Submit", action: { model.submitCreate(outbound: outbound) })
                .padding(.top, 12)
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

    // MARK: Exchange form (renderTestExchangeForm)

    private func exchangeCard(_ tag: String, rows: [BagOnHand]) -> some View {
        reportCard {
            cardTitle(tag, "Exchange with an existing Open On-hand bag.")
            HStack {
                BagDarkButton(title: "Back") { model.back() }
            }
            .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 12) {
                field("New tag number") { input(text: .constant(tag), readOnly: true) }
                field("Select current Open On-hand") {
                    let current = rows.first { $0.rowNumber == model.exchangeRow }?.label ?? "Select an On-hand tag"
                    select(current, options: ["Select an On-hand tag"] + rows.map(\.label), disabled: rows.isEmpty) { label in
                        model.exchangeRow = rows.first { $0.label == label }?.rowNumber ?? ""
                    }
                }
                if rows.isEmpty {
                    muted("There are no Open On-hand cases available to exchange.")
                }
                VStack(alignment: .leading, spacing: 10) {
                    BagGlowButton(title: "EXCHANGE", size: 16, bold: true, disabled: rows.isEmpty || model.submitting) { model.submitExchange(newTag: tag) }
                        .fixedSize(horizontal: true, vertical: false)
                    if !model.formStatus.isEmpty { muted(model.formStatus) }
                }
                .padding(.top, 4)
            }
            .padding(.top, 12)
        }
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
            VStack(alignment: .leading, spacing: 16) {
                rushInput("WorldTracer File Number (Optional)", $model.rushWorldTracer, placeholder: "Can be added later")
                rushInput("Original Tag Number", $model.rushOriginal, tag: true)
                rushInput("RUSH Tag Number", $model.rushTag, tag: true)
                itinerary
                if !model.rushStatus.isEmpty {
                    Text(model.rushStatus)
                        .font(bagArial(16))
                        .lineSpacing(16 * 0.45)
                        .foregroundColor(model.rushStatusTone == 2 ? .css(0xff9c93) : model.rushStatusTone == 1 ? .css(0xf5c86b) : BagStyle.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                BagGlowButton(title: "Create Case", size: 16, bold: true, disabled: model.rushSaving) { model.submitRush() }
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private var itinerary: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 12) {
                Text("RUSH Itinerary")
                    .font(bagArial(18, bold: true))
                    .foregroundColor(.white)
                Button { model.addRushFlight() } label: {
                    Text("+ Add Flight")
                        .font(bagArial(16, bold: true))
                        .foregroundColor(BagStyle.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.css(0x1a2d4c)))
                        .overlay(Capsule().strokeBorder(Color.css(0x6fc0ff, 0.7), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.rushSaving || model.rushFlights.count >= 20)
                .opacity(model.rushSaving || model.rushFlights.count >= 20 ? 0.55 : 1)
            }
            ForEach($model.rushFlights) { $flight in
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 7) {
                        rushLabel("Date")
                        dateInput($flight.flightDate)
                            .frame(minHeight: 52)
                    }
                    rushInput("Flight Number", $flight.flightNumber, placeholder: "MU586")
                    rushInput("From", $flight.from, placeholder: "LAX")
                    rushInput("To", $flight.to, placeholder: "PVG")
                    Button { model.removeRushFlight(flight.id) } label: {
                        Text("Remove")
                            .font(bagArial(16, bold: true))
                            .foregroundColor(.css(0xff9c93))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.css(0xd8383d, 0.16)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.css(0xff9c93, 0.4), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.rushSaving)
                    .accessibilityLabel("Remove flight")
                }
                .padding(.top, flight.id == model.rushFlights.first?.id ? 0 : 6)
            }
        }
        .padding(12)
        .background(shape.fill(Color.css(0x061325, bagAlpha(0x55))))
        .overlay(shape.strokeBorder(Color.css(0x9fc6ff, bagAlpha(0x33)), lineWidth: 1))
    }
}
