import SwiftUI
import PhotosUI
import UIKit
import WebKit
import UniformTypeIdentifiers

// MARK: - Native LBS (Lake Baggage System)
//
// The app's LBS page (mobile/pages/cbs.html, bundled like MUFC Desktop), drawn natively:
// Open Case and Closed Case (AHL, DPR, On-hand, Bag Room Unload Bag) with search,
// counts, collapsible ticket cards, Case Progress with the emails, Update (Current Stage /
// Resolution), comments as a chat, delivery information, History and Records. Same calls, bodies and headers as the
// page (NativeAPI adds the employee token and the device signature, like the page's fetch
// shim): GET /cbs-revision, /cbs-cases, /cbs-unresolved-baggage, /cbs-avatars,
// /cbs-email-preview, /test-baggage/:tag and the POST writes listed in each action. The look
// is cbs.html's CSS + cbs-report.css at 390 px with the app's mufc-lbs overrides
// (CapacitorView.swift AppStyle): case cards with a bag icon and a blue bag tag number.
// The sections are a row of icons with names below the header, also while a case is open.
// Shipment, Rush Bag, Add Baggage, Missing Bag Report, Email and Baggage Chart open the web
// version (long press the title also does).

private typealias LBSRow = [String: Any]

// MARK: Values (JavaScript semantics)

/// String(value) for JSON values; null / undefined become "".
private func lbsText(_ value: Any?) -> String {
    guard let value = value else { return "" }
    if value is NSNull { return "" }
    if let text = value as? String { return text }
    if let number = value as? NSNumber {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        let double = number.doubleValue
        if double.isFinite, double == double.rounded(), abs(double) < 1e15 { return String(Int64(double)) }
        return String(double)
    }
    if let list = value as? [Any] { return list.map { lbsText($0) }.joined(separator: ",") }
    if value is [String: Any] { return "[object Object]" }
    return String(describing: value)
}

private func lbsTrim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

/// hasValue: not null and not blank.
private func lbsHas(_ value: Any?) -> Bool { !lbsTrim(lbsText(value)).isEmpty }

/// `row.a || row.b || …` (first non-empty string).
private func lbsFirst(_ row: LBSRow?, _ keys: String...) -> String {
    for key in keys {
        let text = lbsText(row?[key])
        if !text.isEmpty { return text }
    }
    return ""
}

private func lbsRegex(_ pattern: String, _ options: NSRegularExpression.Options) -> NSRegularExpression? {
    try? NSRegularExpression(pattern: pattern, options: options)
}

private func lbsMatch(_ text: String, _ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) -> Bool {
    guard let regex = lbsRegex(pattern, options) else { return false }
    return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
}

/// The capture groups of the first match (0 = whole match); "" for groups that did not take part.
private func lbsGroups(_ text: String, _ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) -> [String]? {
    guard let regex = lbsRegex(pattern, options),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    return (0..<match.numberOfRanges).map { index in
        guard let range = Range(match.range(at: index), in: text) else { return "" }
        return String(text[range])
    }
}

/// Every match's capture groups.
private func lbsAllGroups(_ text: String, _ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) -> [[String]] {
    guard let regex = lbsRegex(pattern, options) else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
        (0..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }
}

/// text.replace(/pattern/g, template) — or only the first match when `all` is false.
private func lbsReplace(_ text: String, _ pattern: String, _ template: String,
                        _ options: NSRegularExpression.Options = [.caseInsensitive], all: Bool = true) -> String {
    guard let regex = lbsRegex(pattern, options) else { return text }
    let range = NSRange(text.startIndex..., in: text)
    if all { return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template) }
    guard let first = regex.firstMatch(in: text, range: range) else { return text }
    let replacement = regex.replacementString(for: first, in: text, offset: 0, template: template)
    return (text as NSString).replacingCharacters(in: first.range, with: replacement)
}

/// text.replace(/pattern/g, fn) with the capture groups.
private func lbsReplaceEach(_ text: String, _ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive],
                            _ transform: ([String]) -> String) -> String {
    guard let regex = lbsRegex(pattern, options) else { return text }
    var output = text as NSString
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        let groups = (0..<match.numberOfRanges).map { index -> String in
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : (text as NSString).substring(with: range)
        }
        output = output.replacingCharacters(in: match.range, with: transform(groups)) as NSString
    }
    return output as String
}

/// text.split(/pattern/).
private func lbsSplit(_ text: String, _ pattern: String) -> [String] {
    guard let regex = lbsRegex(pattern, []) else { return [text] }
    var parts: [String] = []
    var start = text.startIndex
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let range = Range(match.range, in: text) else { continue }
        if range.isEmpty { continue }
        parts.append(String(text[start..<range.lowerBound]))
        start = range.upperBound
    }
    parts.append(String(text[start...]))
    return parts
}

/// encodeURIComponent.
private func lbsEncode(_ value: String) -> String {
    var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    allowed.insert(charactersIn: "-_.!~*'()")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

/// /\b\w/g → upper case.
private func lbsCapitalizeWords(_ value: String) -> String {
    var out = ""
    var previousWord = false
    for char in value {
        let word = (char.isASCII && (char.isLetter || char.isNumber)) || char == "_"
        out += (word && !previousWord) ? char.uppercased() : String(char)
        previousWord = word
    }
    return out
}

/// Map(fields).get(key): the last value wins.
private func lbsFieldMap(_ fields: [(String, String)]) -> [String: String] {
    var map: [String: String] = [:]
    for (key, value) in fields { map[key] = value }
    return map
}

/// event.fields ([[key, value], …]) of a stored event.
private func lbsFields(_ value: Any?) -> [(String, String)] {
    guard let list = value as? [Any] else { return [] }
    return list.compactMap { item in
        guard let pair = item as? [Any], !pair.isEmpty else { return nil }
        return (lbsText(pair[0]), pair.count > 1 ? lbsText(pair[1]) : "")
    }
}

private func lbsDicts(_ value: Any?) -> [LBSRow] {
    (value as? [Any] ?? []).compactMap { $0 as? LBSRow }
}

/// normalizeShippingMethodLabel + renderValue.
private func lbsRender(_ value: String) -> String {
    guard lbsHas(value) else { return "-" }
    return lbsMatch(lbsTrim(value), "^MBI\\b") ? "MBI DELIVERY" : value
}

private func lbsNormalizeTag(_ value: String) -> String {
    lbsReplace(lbsTrim(value).uppercased(), "\\s+", "", [])
}

/// rushBagTagNumber.
private func lbsRushTag(_ value: String) -> String {
    let tag = lbsReplace(lbsNormalizeTag(value), "[^A-Z0-9]", "", [])
    if lbsMatch(tag, "^[A-Z0-9]{2}[0-9]{6}$", []) { return tag }
    return tag
}

private func lbsNormalizedRushTag(_ value: String) -> String {
    lbsReplace(lbsTrim(value).uppercased(), "[\\s-]+", "", [])
}

// MARK: Names (updaterDisplayName / nickname)

private func lbsUpdaterName(_ value: String) -> String {
    let updater = lbsTrim(value)
    guard updater.contains("@") else { return updater }
    let local = updater.components(separatedBy: "@").first ?? ""
    return lbsCapitalizeWords(lbsReplace(local, "[._-]+", " ", []))
}

private func lbsUpdaterText(_ value: String) -> String {
    lbsReplaceEach(value, "(Updated by:\\s*)([^\\s|]+@[^\\s|]+)") { groups in
        groups[1] + lbsUpdaterName(groups[2])
    }
}

private func lbsUpdaterFromText(_ value: String) -> String {
    lbsTrim(lbsGroups(value, "(?:^|\\|)\\s*Updated by:\\s*([^|]+)")?[1] ?? "")
}

private func lbsWithoutUpdater(_ value: String) -> String {
    lbsTrim(lbsReplace(value, "\\s*\\|?\\s*Updated by:\\s*[^|]+", "", all: false))
}

/// The signed-in employee's email (or name) from the Firebase ID token, as currentUpdater().
private func lbsCurrentUpdater() async -> String {
    guard let token = try? await NativeAuth.shared.token() else { return "" }
    let parts = token.split(separator: ".")
    guard parts.count > 1 else { return "" }
    var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while payload.count % 4 != 0 { payload += "=" }
    guard let data = Data(base64Encoded: payload),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
    let email = lbsText(object["email"])
    return lbsUpdaterName(email.isEmpty ? lbsText(object["name"]) : email)
}

// MARK: Dates (new Date(value) and toLocale… in en-US)

enum LBSDate {
    private static func formatter(_ format: String, utc: Bool = false) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = utc ? TimeZone(identifier: "UTC") : TimeZone.current
        formatter.dateFormat = format
        return formatter
    }

    private static let isoFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let iso = ISO8601DateFormatter()
    private static let dateOnly = formatter("yyyy-MM-dd", utc: true)
    private static let localFormats = ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm",
                                       "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "M/d/yyyy, h:mm:ss a",
                                       "M/d/yyyy h:mm:ss a", "M/d/yyyy, HH:mm:ss", "M/d/yyyy HH:mm", "M/d/yyyy",
                                       "MMM d, yyyy, h:mm:ss a", "MMM d, yyyy"].map { formatter($0) }
    private static let timeOut = formatter("HH:mm")
    private static let dateOut = formatter("M/d/yyyy")
    private static let fullOut = formatter("M/d/yyyy, h:mm:ss a")
    private static let shortDay = formatter("MMM d")
    private static let shortDayYear = formatter("MMM d, yyyy")
    private static let monthYear = formatter("MMMM yyyy")
    private static let monthKeyOut = formatter("yyyy-MM")
    private static let ymd = formatter("yyyy-MM-dd")

    static func parse(_ raw: String) -> Date? {
        let text = lbsTrim(raw)
        guard !text.isEmpty else { return nil }
        if let date = isoFraction.date(from: text) ?? iso.date(from: text) { return date }
        if text.count == 10, let date = dateOnly.date(from: text) { return date }
        for format in localFormats { if let date = format.date(from: text) { return date } }
        return nil
    }

    /// Date.parse(value) || 0.
    static func millis(_ raw: String) -> Double { (parse(raw)?.timeIntervalSince1970 ?? 0) * 1000 }

    /// formatEventTime.
    static func event(_ raw: String) -> (time: String, date: String) {
        guard let date = parse(raw) else { return ("--:--", "") }
        return (timeOut.string(from: date), dateOut.string(from: date))
    }

    /// new Date(value).toLocaleString().
    static func full(_ raw: String) -> String {
        guard let date = parse(raw) else { return "Invalid Date" }
        return fullOut.string(from: date)
    }

    /// activityDayLabel.
    static func day(_ raw: String) -> String {
        guard let date = parse(raw) else { return "Earlier" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return calendar.component(.year, from: date) == calendar.component(.year, from: Date())
            ? shortDay.string(from: date) : shortDayYear.string(from: date)
    }

    /// monthKeyForDate.
    static func monthKey(_ raw: String) -> String {
        guard let date = parse(raw) else { return "" }
        return monthKeyOut.string(from: date)
    }

    static func monthKey(_ date: Date) -> String { monthKeyOut.string(from: date) }

    /// "December 2026" for a yyyy-MM key.
    static func monthName(_ key: String) -> String {
        guard let date = formatter("yyyy-MM").date(from: key) else { return key }
        return monthYear.string(from: date)
    }

    /// Today in the device's time zone (yyyy-MM-dd).
    static var localToday: String { ymd.string(from: Date()) }

    /// toLocaleDateString('en-CA', { timeZone: 'America/Los_Angeles' }).
    static var laToday: String {
        let formatter = Self.formatter("yyyy-MM-dd")
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        return formatter.string(from: Date())
    }

    static func ymdDate(_ text: String) -> Date? { ymd.date(from: text) }
    static func ymdText(_ date: Date) -> String { ymd.string(from: date) }
}

// MARK: Case events (parseUpdateNoteEvents)

private struct LBSEvent {
    var key: String
    var title: String
    var at: String
    var by: String
    var fields: [(String, String)]
    var note = ""
    var planned = false
}

private let lbsStages: [(key: String, text: String)] = [
    ("create", "Create"), ("worldtracer", "WorldTracer"), ("requested_bags", "Request Bags"),
    ("upcoming_rush", "Upcoming Rush"), ("baggage_transfer_status_eta", "Baggage Transfer Status Update - ETA"),
    ("on_hand_match", "On-hand Match"), ("ready_for_pickup", "Ready for Pickup"), ("email", "Email"),
    ("comment", "Comment"), ("record-pnr", "Record - PNR"), ("record-tkt", "Record - TKT"), ("rush", "Rush"),
    ("location", "Location"), ("shipping", "Shipping"), ("airport_pickup", "Pick up at airport"), ("lost", "Lost"),
    ("final_destination", "Final Destination make Report"), ("closed", "Closed"), ("reopen", "Reopened"),
]

private func lbsStageText(_ key: String) -> String? { lbsStages.first { $0.key == key }?.text }

/// Events of an edited card. They are no step of their own and no second "Create".
private let lbsEditKeys = ["delivery", "passenger", "baggage"]

/// trackingKeyFromText.
private func lbsTrackingKey(_ value: String) -> String {
    let text = value.lowercased()
    if lbsEditKeys.contains(text) { return text }
    let checks: [(String, String)] = [
        ("^final[\\s_-]*destination", "final_destination"), ("close", "closed"), ("reopen", "reopen"), ("ship", "shipping"), ("lost", "lost"), ("location", "location"),
        ("on[\\s_-]*hand[\\s_-]*match", "on_hand_match"), ("upcoming[\\s_-]*rush", "upcoming_rush"), ("rush", "rush"),
        ("world\\s*tracer|worldtracer", "worldtracer"), ("requested[\\s_-]*bags?", "requested_bags"),
        ("open[\\s_-]*bag[\\s_-]*authorization|authorization.*pvg", "email"),
        ("sent open bag authorization to pvg|^email$", "email"), ("comment", "comment"),
        ("record[\\s_-]*pnr", "record-pnr"), ("record[\\s_-]*tkt", "record-tkt"), ("information", "email"),
        ("update", "update"),
    ]
    for (pattern, key) in checks where lbsMatch(text, pattern, []) { return key }
    return "create"
}

private func lbsStoredEvents(_ row: LBSRow) -> [LBSEvent] {
    lbsDicts(row["updateEvents"]).map { event in
        let status = lbsText(event["status"])
        return LBSEvent(key: lbsTrackingKey(lbsFirst(event, "key", "status", "title")),
                        title: lbsFirst(event, "title").isEmpty ? "Update \(status.isEmpty ? "Case" : status)" : lbsFirst(event, "title"),
                        at: [lbsFirst(event, "at", "updatedAt"), lbsFirst(row, "updatedAt", "submittedAt")].first { !$0.isEmpty } ?? "",
                        by: lbsFirst(event, "by", "updatedBy").isEmpty ? "System" : lbsFirst(event, "by", "updatedBy"),
                        fields: lbsFields(event["fields"]),
                        note: lbsText(event["note"]))
    }
}

private func lbsEventFromText(_ text: String, at: String) -> LBSEvent {
    var pieces = text.components(separatedBy: "|").map { lbsTrim($0) }.filter { !$0.isEmpty }
    let type = pieces.isEmpty ? "Update" : lbsTrim(pieces.removeFirst())
    let key = lbsTrackingKey(type)
    let stageName = lbsStageText(key) ?? type
    let title = key == "create" ? type : "Update \(stageName)"
    let fields: [(String, String)] = pieces.map { piece in
        var split = lbsSplit(piece, ":\\s*")
        if split.count > 1 {
            let first = split.removeFirst()
            return (first, split.joined(separator: ": "))
        }
        return ("Detail", piece)
    }
    let by = lbsUpdaterFromText(text)
    let visible = fields.filter { !lbsMatch($0.0, "^Updated by$") }
    return LBSEvent(key: key, title: title, at: at, by: by.isEmpty ? "System" : by,
                    fields: visible.isEmpty ? [("Detail", lbsWithoutUpdater(text))] : visible)
}

/// parseUpdateNoteEvents.
private func lbsEvents(_ row: LBSRow) -> [LBSEvent] {
    let note = lbsTrim(lbsText(row["updateNote"]))
    var events: [LBSEvent] = []
    if lbsHas(row["rowNumber"]) || lbsHas(row["submittedAt"]) || lbsHas(row["createdAt"]) {
        let by = lbsFirst(row, "submittedBy", "createdBy")
        events.append(LBSEvent(key: "create", title: "Create Case", at: lbsFirst(row, "submittedAt", "issueDate"),
                               by: by.isEmpty ? "System" : by, fields: []))
    }
    let stored = lbsStoredEvents(row)
    if !stored.isEmpty { return events + stored }
    if note.isEmpty || lbsMatch(note, "^case created$") {
        let statusKey = lbsTrackingKey(lbsText(row["status"]))
        if statusKey != "create" {
            let title = lbsStageText(statusKey) ?? (lbsHas(row["status"]) ? lbsText(row["status"]) : "Update")
            events.append(LBSEvent(key: statusKey, title: "Update \(title)", at: lbsFirst(row, "updatedAt", "submittedAt"),
                                   by: "", fields: [("Status", lbsText(row["status"]))]))
        }
        return events
    }
    let stamped = lbsAllGroups(note, "\\[[^\\]]+\\]\\s*[^\\[]+", []).map { $0[0] }
    let parts = (stamped.isEmpty ? lbsSplit(note, "\\s*\\|\\|\\s*|\\n+") : stamped).map { lbsTrim($0) }.filter { !$0.isEmpty }
    for part in parts {
        let match = lbsGroups(part, "^\\[([^\\]]+)\\]\\s*([\\s\\S]*)$", [])
        let at = match?[1] ?? lbsFirst(row, "updatedAt", "submittedAt")
        let body = match?[2] ?? part
        if lbsMatch(body, "^case created$") || lbsMatch(body, "^Created from Missing Bag Report row\\b") { continue }
        events.append(lbsEventFromText(body, at: at))
    }
    return events
}

// MARK: Passenger cases

private func lbsCaseType(_ row: LBSRow) -> String {
    let explicit = lbsTrim(lbsText(row["caseType"])).uppercased()
    if !explicit.isEmpty { return explicit }
    if lbsHas(row["dprDamageLevel"]) || lbsHas(row["dprBagInfo"]) || lbsHas(row["dprInnerDamage"]) { return "DPR" }
    if lbsHas(row["ahlBagDescription"]) || lbsHas(row["ahlBagBrandTag"]) || lbsHas(row["ahlFeatures"]) || lbsHas(row["ahlOtherFeatures"]) { return "AHL" }
    return ""
}

private func lbsIsClosedCase(_ row: LBSRow) -> Bool { lbsMatch(lbsText(row["status"]), "close|forward\\s+to\\s+mu") }

private func lbsDisplayBagTag(_ row: LBSRow) -> String {
    let tag = lbsText(row["bagTag"])
    if !tag.isEmpty { return tag }
    return lbsTrim(lbsGroups(lbsText(row["updateNote"]), "\\bBag tag:\\s*([^|]+)")?[1] ?? "")
}

private func lbsDisplayWorldTracer(_ row: LBSRow) -> String {
    if lbsHas(row["worldTracerFileNumber"]) { return lbsText(row["worldTracerFileNumber"]) }
    for event in lbsEvents(row).reversed() {
        if let field = event.fields.first(where: { lbsHas($0.1) && (lbsMatch($0.0, "world\\s*tracer") || (event.key == "worldtracer" && lbsMatch($0.0, "file\\s*number"))) }) {
            return field.1
        }
    }
    return ""
}

private struct LBSUpcomingRush {
    var exists = false
    var flight = ""
    var date = ""
    var tag = ""
}

private func lbsUpcomingRush(_ row: LBSRow) -> LBSUpcomingRush {
    guard let event = lbsEvents(row).filter({ $0.key == "upcoming_rush" }).last else { return LBSUpcomingRush() }
    let fields = lbsFieldMap(event.fields)
    return LBSUpcomingRush(exists: true, flight: fields["Rush Flight"] ?? "", date: fields["Rush Date"] ?? "",
                           tag: [fields["Rush Tag"] ?? "", fields["Rush Tag Number"] ?? ""].first { !$0.isEmpty } ?? "")
}

/// savedPassengerRecord / savedOnHandRecord: the last saved PNR or TKT record of raw update events.
private func lbsSavedRecord(_ events: [LBSRow], _ type: String) -> String {
    let kind = type == "record" ? "record-pnr" : type
    if kind == "pvg" {
        let fields = lbsFieldMap(lbsFields(events.filter { lbsText($0["key"]) == "pvg" }.last?["fields"]))
        return [fields["PVG Filed"] ?? "", fields["PVG"] ?? ""].first { !$0.isEmpty } ?? ""
    }
    let event = events.filter { lbsText($0["key"]) == kind || (kind == "record-pnr" && lbsText($0["key"]) == "record") }.last
    let fields = lbsFieldMap(lbsFields(event?["fields"]))
    let primary = fields[kind == "record-tkt" ? "Record - TKT" : "Record - PNR"] ?? ""
    return primary.isEmpty ? (fields["Record"] ?? "") : primary
}

private struct LBSRecord {
    let type: String
    let text: String
    let at: String
    let by: String
    let exists: Bool
}

/// recordTabsHtml.
private func lbsRecords(_ events: [LBSRow]) -> (records: [LBSRecord], active: String) {
    let records = ["pnr", "tkt"].map { type -> LBSRecord in
        let event = events.filter { lbsText($0["key"]) == "record-\(type)" || (type == "pnr" && lbsText($0["key"]) == "record") }.last
        let fields = lbsFieldMap(lbsFields(event?["fields"]))
        let primary = fields["Record - \(type.uppercased())"] ?? ""
        return LBSRecord(type: type, text: primary.isEmpty ? (fields["Record"] ?? "") : primary,
                         at: lbsText(event?["at"]), by: lbsText(event?["by"]), exists: event != nil)
    }
    return (records, records.first { !$0.text.isEmpty }?.type ?? "pnr")
}

/// mergedPassengerRow / fullPassengerFileHtml: the original form under the row's own values.
private func lbsMerged(_ row: LBSRow) -> LBSRow {
    guard let data = lbsText(row["originalFormData"]).data(using: .utf8),
          let original = try? JSONSerialization.jsonObject(with: data) as? LBSRow else { return row }
    var merged = original
    for (key, value) in row where lbsHas(value) { merged[key] = value }
    return merged
}

/// PirDelivery.fields(record, 'en') without the Instructions row.
private func lbsDeliveryFields(_ record: LBSRow) -> [(String, String)] {
    let method = lbsText(record["deliveryPreference"])
    let methods = ["permanent": "Delivery to a permanent address", "temporary": "Delivery to a temporary address", "pickup": "Airport Self-Pickup"]
    var rows: [(String, String)] = [("Collection / delivery method", methods[method] ?? "Not provided (legacy report)")]
    if method != "pickup" {
        if lbsHas(record["permanentAddress"]) && method != "temporary" { rows.append(("Permanent address", lbsText(record["permanentAddress"]))) }
        if lbsHas(record["temporaryAddress"]) && method != "permanent" { rows.append(("Temporary address", lbsText(record["temporaryAddress"]))) }
        if lbsHas(record["temporaryAddressValidUntil"]) && method != "permanent" {
            rows.append(("Temporary address valid until", lbsText(record["temporaryAddressValidUntil"])))
        }
    }
    return rows
}

private func lbsFlightText(_ row: LBSRow) -> String {
    let flights = lbsDicts(row["flightRows"])
    if !flights.isEmpty {
        return flights.map { [lbsText($0["flightNo"]), lbsText($0["flightDate"])].filter { !$0.isEmpty }.joined(separator: " · ") }.joined(separator: " / ")
    }
    return lbsText(row["flightRoute"])
}

/// detailRows (cases that did not come from the passenger form).
private func lbsDetailRows(_ row: LBSRow) -> [(String, String)] {
    var rows: [(String, String)] = [
        ("Case Type", lbsCaseType(row)), ("Status", lbsText(row["status"])), ("Passenger Name", lbsText(row["passengerName"])),
        ("Email", lbsText(row["email"])), ("Phone", lbsText(row["phone"])), ("Ticket Number", lbsText(row["ticketNumber"])),
        ("Class Of Travel", lbsText(row["classOfTravel"])), ("Origin", lbsText(row["departureOrigin"])),
        ("Flight", lbsFlightText(row)), ("Bag Tag", lbsText(row["bagTag"])), ("Destination on Bags", lbsText(row["destinationOnBags"])),
    ]
    rows += lbsDeliveryFields(row)
    rows += [
        ("AHL Bag Description", lbsText(row["ahlBagDescription"])), ("AHL Bag Brand Tag", lbsText(row["ahlBagBrandTag"])),
        ("AHL Bag Type", lbsText(row["ahlBagType"])), ("AHL Features", lbsText(row["ahlFeatures"])),
        ("AHL Other Features", lbsText(row["ahlOtherFeatures"])), ("AHL Contents", lbsText(row["ahlContents"])),
        ("DPR Bag Info", lbsText(row["dprBagInfo"])), ("DPR Bag Type", lbsText(row["dprBagType"])),
        ("Contents Details", lbsText(row["contentsDetails"])), ("Issue Date", lbsText(row["issueDate"])),
        ("Passenger Signature", lbsText(row["passengerSignature"])), ("Updated At", lbsText(row["updatedAt"])),
    ]
    return rows.filter { lbsHas($0.1) }.map { ($0.0, lbsRender($0.1)) }
}

private func lbsIsOriginalForm(_ row: LBSRow) -> Bool {
    !lbsMatch(lbsText(row["updateNote"]), "^Created from Missing Bag Report row\\b")
        && (lbsHas(row["email"]) || lbsHas(row["phone"]) || lbsHas(row["passengerSignature"]))
}

// MARK: Baggage identification (BaggageGuide.bagsFromRecord / cards)

private struct LBSBag {
    var tag = ""
    var color = ""
    var type = ""
    var descriptors = ""
    var description = ""
    var otherFeatures = ""
    var contents: [String] = []
}

private func lbsBag(_ object: LBSRow) -> LBSBag {
    LBSBag(tag: lbsText(object["tag"]), color: lbsText(object["color"]), type: lbsText(object["type"]),
           descriptors: lbsText(object["descriptors"]), description: lbsText(object["description"]),
           otherFeatures: lbsText(object["otherFeatures"]),
           contents: lbsDicts(object["contentsRows"]).map { [lbsText($0["category"]), lbsText($0["description"])].filter { !$0.isEmpty }.joined(separator: ": ") })
}

private func lbsBags(_ record: LBSRow) -> [LBSBag] {
    var original: LBSRow = [:]
    if let data = lbsText(record["originalFormData"]).data(using: .utf8),
       let object = try? JSONSerialization.jsonObject(with: data) as? LBSRow { original = object }
    var row = original
    for (key, value) in record { row[key] = value }
    let structured = (row["bagIdentifications"] as? [Any]) ?? (original["bagIdentifications"] as? [Any] ?? [])
    if !structured.isEmpty { return structured.compactMap { ($0 as? LBSRow).map(lbsBag) } }
    let source = lbsFirst(row, "ahlBagDescription", "dprBagInfo", "baggageDetails")
    var bags: [(number: Int, bag: LBSBag)] = []
    let pattern = "Bag\\s+(\\d+)\\s+Tag\\s+([^,]+),\\s*([A-Z]{2})-([0-9]{2}[DR]?),\\s*elements\\s+([\\s\\S]*?)(?=\\s*/\\s*Bag\\s+\\d+\\s+Tag\\b|\\s*\\||$)"
    for match in lbsAllGroups(source, pattern) {
        let color = match[3].uppercased(), type = match[4].uppercased()
        let elements = lbsTrim(match[5]).uppercased().components(separatedBy: ",").map { lbsTrim($0) }.filter { !$0.isEmpty && $0 != "-" }
        guard BaggageGuide.colors.contains(where: { $0.code == color }), BaggageGuide.types.contains(where: { $0.code == type }),
              elements.allSatisfy({ code in BaggageGuide.descriptors.contains { $0.code == code } }) else { continue }
        bags.append((Int(match[1]) ?? 0, LBSBag(tag: lbsTrim(match[2]).uppercased(), color: color, type: type, descriptors: elements.joined(separator: ","))))
    }
    let narrative = source.components(separatedBy: "|").dropFirst().map { lbsTrim($0) }.filter { !$0.isEmpty }
    for index in bags.indices {
        let number = bags[index].number
        if let specific = narrative.first(where: { lbsMatch($0, "^Bag \(number):") }) {
            bags[index].bag.description = lbsReplace(specific, "^Bag \\d+:\\s*", "", all: false)
        } else {
            bags[index].bag.description = bags.count == 1 ? narrative.joined(separator: " | ") : ""
        }
        if bags.count == 1 { bags[index].bag.otherFeatures = lbsReplace(lbsText(row["ahlOtherFeatures"]), "^Bag \\d+:\\s*", "", all: false) }
    }
    return bags.map { $0.bag }
}

private struct LBSDamage {
    let tag: String
    let url: URL?
    let image: UIImage?
}

private struct LBSPassengerFile {
    var caseType = ""
    var passengerFields: [(String, String)] = []
    var summary: [(String, String)] = []
    var bags: [LBSBag] = []
    var details: [(String, String)] = []
    var damage: [LBSDamage] = []
}

/// fullPassengerFileHtml.
private func lbsPassengerFile(_ source: LBSRow) -> LBSPassengerFile {
    let row = lbsMerged(source)
    var file = LBSPassengerFile()
    let required: [(String, String)] = [
        ("Passenger Name", lbsText(row["passengerName"])), ("Email", lbsText(row["email"])),
        ("Phone", lbsFirst(row, "phoneNumber", "phone")), ("Ticket Number", lbsText(row["ticketNumber"])), ("Flight", lbsFlightText(row)),
    ]
    let caseType = lbsCaseType(row)
    let bags = lbsBags(row)
    file.caseType = caseType
    file.bags = bags
    let version = Double(lbsText(row["formVersion"])) ?? 0
    file.passengerFields = (version >= 3 ? required.filter { $0.0 != "Flight" } : required).map { ($0.0, lbsRender($0.1)) }
    let bagTag = lbsHas(row["bagTag"]) ? lbsText(row["bagTag"]) : bags.map { $0.tag }.filter { !$0.isEmpty }.joined(separator: " / ")
    file.summary = [("Case Type", caseType), ("Bag Tag", bagTag), ("Quantity", bags.isEmpty ? "" : String(bags.count))].filter { lbsHas($0.1) }
    var details: [(String, String)] = [("Other useful information", lbsText(row["additionalInformation"]))]
    let hasDescription = bags.contains { !lbsTrim($0.description).isEmpty }
    if caseType == "DPR" {
        let raw = lbsTrim(lbsFirst(row, "baggageDetails", "dprBagInfo"))
        if !raw.isEmpty && bags.isEmpty { details.append(("Baggage Details", raw)) }
        else if !raw.isEmpty && !lbsMatch(raw, "IATA identification:") && !hasDescription { details.append(("Damage description", raw)) }
        let baggageDetails = lbsText(row["baggageDetails"]), dprInfo = lbsText(row["dprBagInfo"])
        if !hasDescription && !baggageDetails.isEmpty && !dprInfo.isEmpty && baggageDetails != dprInfo && !lbsMatch(dprInfo, "IATA identification:") {
            details.append(("Damage description", dprInfo))
        }
    } else {
        if bags.isEmpty {
            details += [("Baggage Details", lbsFirst(row, "baggageDetails", "ahlBagDescription")), ("Bag type", lbsText(row["ahlBagType"])),
                        ("Other features", lbsText(row["ahlOtherFeatures"]))]
        }
        details += [("Bag brand", lbsText(row["ahlBagBrandTag"])), ("Features", lbsText(row["ahlFeatures"]))]
    }
    if !bags.contains(where: { !$0.contents.isEmpty }) { details.append(("Contents", lbsFirst(row, "contentsDetails", "ahlContents"))) }
    var seen = Set<String>()
    for (key, value) in details where lbsHas(value) {
        let signature = lbsTrim(value)
        if seen.contains(signature) { continue }
        seen.insert(signature)
        file.details.append((key, value))
    }
    if caseType == "DPR" {
        let damaged = lbsDicts(row["damagedBags"])
        let list: [LBSRow] = damaged.isEmpty ? [["tag": lbsText(row["bagTag"]), "damageSketch": lbsText(row["damageSketch"]), "damageSketchRef": lbsText(row["damageSketchRef"])]] : damaged
        file.damage = list.map { damage in
            let ref = lbsText(damage["damageSketchRef"]), inline = lbsText(damage["damageSketch"])
            if lbsMatch(ref, "^[1-9]\\d{0,7}-[1-9]\\d{0,2}-[a-f0-9]{64}$", []) {
                return LBSDamage(tag: lbsText(damage["tag"]), url: URL(string: NativeAPI.host + "/cbs-damage-images/" + ref), image: nil)
            }
            if lbsMatch(inline, "^data:image/jpeg;base64,[A-Za-z0-9+/=]+$", []),
               let data = Data(base64Encoded: String(inline.dropFirst("data:image/jpeg;base64,".count))) {
                return LBSDamage(tag: lbsText(damage["tag"]), url: nil, image: UIImage(data: data))
            }
            return LBSDamage(tag: lbsText(damage["tag"]), url: nil, image: nil)
        }
    }
    return file
}

// MARK: Case Progress (trackingControlHtml / unresolvedProgressHtml)

private enum LBSChipTone { case normal, email, pvg, comment }

private struct LBSChip {
    var title: String
    var small: String
    var details: [String] = []
    var repeats: [String] = []
    var latest = false
    var closed = false
    var pending = false
    var tone: LBSChipTone = .normal
}

/// orderedCaseProgressEvents.
private func lbsOrderedEvents(_ row: LBSRow, _ source: [LBSEvent]) -> [LBSEvent] {
    let caseType = lbsCaseType(row)
    let chronological = source.enumerated().sorted { a, b in
        let ta = LBSDate.millis(a.element.at), tb = LBSDate.millis(b.element.at)
        return ta == tb ? a.offset < b.offset : ta < tb
    }.map { $0.element }
    func pending(_ key: String, _ title: String) -> LBSEvent { LBSEvent(key: key, title: title, at: "", by: "", fields: [], planned: true) }
    if caseType == "DPR" {
        let created = chronological.first { $0.key == "create" }
        let worldTracer = chronological.filter { $0.key == "worldtracer" }.last
        if let finalReport = chronological.last(where: { $0.key == "final_destination" }) {
            let done = lbsIsClosedCase(row) ? chronological.last { $0.key == "closed" } : nil
            return [created ?? pending("create", "Create Case")] + (worldTracer.map { [$0] } ?? []) + [finalReport, done ?? pending("closed", "Case Close")]
        }
        var closed: LBSEvent?
        if let worldTracer = worldTracer, lbsIsClosedCase(row) {
            closed = LBSEvent(key: "closed", title: "Case Closed", at: worldTracer.at, by: worldTracer.by.isEmpty ? "System" : worldTracer.by,
                              fields: [("Comment", "Closed automatically after WorldTracer update")])
        }
        return [created ?? pending("create", "Create Case"), worldTracer ?? pending("worldtracer", "Update WorldTracer"), closed ?? pending("closed", "Case Close")]
    }
    if caseType != "AHL" { return chronological }
    var used = Set<Int>()
    func take(_ predicate: (LBSEvent) -> Bool) -> [LBSEvent] {
        var out: [LBSEvent] = []
        for (index, event) in chronological.enumerated() where predicate(event) {
            out.append(event)
            used.insert(index)
        }
        return out
    }
    let create = take { $0.key == "create" || lbsEditKeys.contains($0.key) }
    let worldTracer = take { $0.key == "worldtracer" }
    let passengerAuthorization = take { $0.key == "email" && ["Sent authorization form to passenger", "Require Open Bag Authorization at PVG"].contains($0.title) }
    let pvgAuthorization = take { $0.key == "email" && $0.title == "Sent Open Bag Authorization to PVG" }
    let requestedBags = take { $0.key == "requested_bags" }
    let transferEta = take { $0.key == "email" && $0.title == "Baggage transfer status update - ETA" }
    let closed = take { $0.key == "closed" }
    let operational = chronological.enumerated().filter { !used.contains($0.offset) }.map { $0.element }
    func stage(_ events: [LBSEvent], _ key: String, _ title: String) -> [LBSEvent] { events.isEmpty ? [pending(key, title)] : events }
    let afterAuthorization = !requestedBags.isEmpty || !transferEta.isEmpty || !operational.isEmpty || !closed.isEmpty
    var out = stage(create, "create", "Create Case") + stage(worldTracer, "worldtracer", "Update WorldTracer")
    if !passengerAuthorization.isEmpty || (pvgAuthorization.isEmpty && !afterAuthorization) {
        out += stage(passengerAuthorization, "email", "Sent authorization form to passenger")
    }
    if !pvgAuthorization.isEmpty || !afterAuthorization { out += stage(pvgAuthorization, "email", "Sent Open Bag Authorization to PVG") }
    out += stage(requestedBags, "requested_bags", "Request Bags")
    out += stage(transferEta, "email", "Baggage transfer status update - ETA")
    out += stage(operational, "update", "Shipping / Pick-up Bags / Other Update")
    out += stage(closed, "closed", "Case Close")
    return out
}

private func lbsOrdinal(_ number: Int) -> String {
    let suffix = number % 10 == 1 && number % 100 != 11 ? "st" : number % 10 == 2 && number % 100 != 12 ? "nd"
        : number % 10 == 3 && number % 100 != 13 ? "rd" : "th"
    return "\(number)\(suffix)"
}

/// The passenger case progress: header time and chips (newest first). `names` maps a person.
private func lbsPassengerProgress(_ row: LBSRow, name: (String) -> String) -> (lastUpdate: String, chips: [LBSChip]) {
    var events = lbsEvents(row)
    let isDpr = lbsCaseType(row) == "DPR"
    if isDpr && lbsIsClosedCase(row), let last = events.last, last.key == "worldtracer" {
        events.append(LBSEvent(key: "closed", title: "Case Closed", at: last.at, by: last.by.isEmpty ? "System" : last.by,
                               fields: [("Comment", "Closed automatically after WorldTracer update")]))
    }
    let latest = events.last
    let latestTime: (time: String, date: String) = latest.map { LBSDate.event($0.at) } ?? (time: "--:--", date: "")
    let lastUpdate = "Last update: \(latestTime.date.isEmpty ? "-" : latestTime.date) \(latestTime.time)"
    if lbsText(row["source"]) == "wrongBaggage" {
        let chips = events.reversed().enumerated().map { index, event -> LBSChip in
            let time = LBSDate.event(event.at)
            return LBSChip(title: event.title.isEmpty ? "Update" : event.title,
                           small: "\(time.date) \(time.time)\(event.by.isEmpty ? "" : " · Updated by: \(name(event.by))")",
                           details: event.fields.filter { lbsHas($0.1) }.map { "\($0.0): \(lbsRender($0.1))" },
                           latest: index == 0, closed: event.key == "closed")
        }
        return (lastUpdate, chips)
    }
    var groups: [(event: LBSEvent, repeats: [LBSEvent])] = []
    for event in lbsOrderedEvents(row, events.filter { !["comment", "location"].contains($0.key) }) {
        if event.key == "email", let index = groups.firstIndex(where: { $0.event.key == "email" && $0.event.title == event.title }) {
            groups[index].repeats.append(event)
        } else {
            groups.append((event, []))
        }
    }
    let reversed = Array(groups.reversed())
    let current = reversed.firstIndex { !$0.event.planned }
    let chips = reversed.enumerated().map { index, group -> LBSChip in
        let event = group.event
        let time = LBSDate.event(event.at)
        let pickup = event.key == "email" && ["Pick-up Bags - available", "Pick-up Bags - future available"].contains(event.title)
        let title: String
        if event.planned || event.title == "WorldTracer - Internal" { title = event.title }
        else if pickup { title = event.title == "Pick-up Bags - available" ? "Ready for Pickup Email Sent" : "Pick-up Bags Email Sent" }
        else if event.key == "email" { title = event.title }
        else { title = lbsStageText(event.key) ?? (event.title.isEmpty ? "Update" : event.title) }
        // FedEx has no BDO; older shipments were saved with a placeholder such as 0000.
        let fedex = event.fields.contains { $0.0 == "Shipping Method" && $0.1 == "FedEx Delivery" }
        let detailFields = event.fields.filter { lbsHas($0.1) && !(fedex && $0.0 == "BDO") }
        var details = event.key.hasPrefix("record-") ? ["Record saved — use the PNR/TKT tabs to view it."]
            : detailFields.map { "\($0.0): \(lbsRender($0.1))" }
        let repeats = group.repeats.enumerated().map { offset, repeatEvent -> String in
            let repeatTime = LBSDate.event(repeatEvent.at)
            return "\(lbsOrdinal(offset + 2)) email sent: \(repeatTime.date) \(repeatTime.time)\(repeatEvent.by.isEmpty ? "" : " · Updated by: \(name(repeatEvent.by))")"
        }
        if detailFields.isEmpty && lbsHas(event.note) { details.append(event.note) }
        let tone: LBSChipTone = event.key == "email" && event.title == "Sent Open Bag Authorization to PVG" ? .pvg
            : event.key == "email" ? .email : event.key == "comment" ? .comment : .normal
        return LBSChip(title: title,
                       small: event.planned ? "Not started" : "\(time.date) \(time.time)\(event.by.isEmpty ? "" : " · Updated by: \(name(event.by))")",
                       details: details, repeats: repeats, latest: index == current, closed: event.key == "closed",
                       pending: event.planned, tone: tone)
    }
    return (lastUpdate, chips)
}

/// unresolvedProgressHtml.
private func lbsOnHandProgress(_ row: LBSRow, name: (String) -> String) -> [LBSChip] {
    struct Item { var title: String; var at: String; var by: String; var detail: String; var key: String }
    let resolution = lbsText(row["resolution"]).lowercased()
    let resolutionNote = lbsText(row["resolutionNote"])
    let resolutionTitle = resolution == "email" ? (resolutionNote.hasPrefix("Pick up Wrong bags") ? "Pick up Wrong bags" : "Ready for Pickup")
        : (lbsHas(row["resolution"]) ? lbsText(row["resolution"]) : "Resolved")
    let createdBy = lbsFirst(row, "createdBy", "submittedBy")
    var items = [Item(title: "On-hand created", at: lbsText(row["createdAt"]), by: createdBy.isEmpty ? "System" : createdBy,
                      detail: lbsHas(row["location"]) ? "Location: \(lbsText(row["location"]))" : "", key: "")]
    for exchange in lbsDicts(row["exchangeHistory"]) {
        let by = lbsText(exchange["updatedBy"])
        items.append(Item(title: "Exchange", at: lbsText(exchange["exchangedAt"]), by: by.isEmpty ? "System" : by,
                          detail: "\(lbsText(exchange["oldTag"])) → \(lbsText(exchange["newTag"]))", key: ""))
    }
    if lbsHas(row["worldTracerFileNumber"]) {
        let by = lbsText(row["worldTracerUpdatedBy"])
        items.append(Item(title: "WorldTracer", at: "", by: by.isEmpty ? "System" : by, detail: "File: \(lbsText(row["worldTracerFileNumber"]))", key: ""))
    }
    for event in lbsDicts(row["updateEvents"]) where !["comment", "location"].contains(lbsText(event["key"])) {
        let key = lbsText(event["key"])
        items.append(Item(title: lbsText(event["title"]), at: lbsText(event["at"]), by: lbsText(event["by"]),
                          detail: key.hasPrefix("record") ? "Record saved — view the original layout in History"
                            : lbsFields(event["fields"]).map { "\($0.0): \($0.1)" }.joined(separator: " | "), key: key))
    }
    if lbsHas(row["resolvedAt"]) {
        let by = [lbsText(row["resolvedBy"]), lbsUpdaterFromText(resolutionNote)].first { !$0.isEmpty } ?? "System"
        items.append(Item(title: resolutionTitle, at: lbsText(row["resolvedAt"]), by: by, detail: lbsWithoutUpdater(resolutionNote), key: ""))
    }
    let sorted = items.enumerated().sorted { a, b in
        let ta = LBSDate.parse(a.element.at), tb = LBSDate.parse(b.element.at)
        switch (ta, tb) {
        case let (x?, y?): return x == y ? a.offset < b.offset : x < y
        case (nil, .some): return true
        case (.some, nil): return false
        default: return a.offset < b.offset
        }
    }.map { $0.element }
    let resolved = lbsHas(row["resolvedAt"])
    return sorted.reversed().enumerated().map { index, item in
        var small = ""
        if !item.at.isEmpty || !item.by.isEmpty {
            small = (item.at.isEmpty ? "" : LBSDate.full(item.at)) + (item.by.isEmpty ? "" : " · Updated by: \(name(item.by))")
        }
        return LBSChip(title: item.title, small: small, details: item.detail.isEmpty ? [] : [lbsUpdaterText(item.detail)],
                       latest: index == 0, closed: resolved && index == 0, tone: item.key == "comment" ? .comment : .normal)
    }
}

// MARK: Case Activity

private struct LBSCommentDelete {
    let onHand: Bool
    let caseId: String
    let at: String
    let comment: String
}

private struct LBSActivity {
    var kind: String
    var title = ""
    var text = ""
    var lines: [(String, String)]?
    var meta = ""
    var who = ""
    var at = ""
    var failed = false
    var delete: LBSCommentDelete?
    /// In the chat: a photo of the case, where it was added.
    var photo: LBSPhoto?
    /// In the chat: a photo that is still on its way to the server.
    var sending: LBSPhotoDraft?
    /// In the chat: a comment that is still on its way to the server.
    var draft: LBSCommentDraft?
}

/// A comment shows in the chat as soon as it is sent. One that fails stays, to be sent again or removed.
private struct LBSCommentDraft: Identifiable {
    let id = UUID()
    let at = ISO8601DateFormatter().string(from: Date())
    let text: String
    var failed = false
}

private let lbsShippingEmailTitles = [
    "ADC - All Day Courier": "Shipping - ADC Delivery", "MBI DELIVERY": "Shipping - MBI Delivery",
    "FedEx Delivery": "Shipping - FedEx Delivery", "Pick Up at Airport": "Shipping - Pick Up at Airport",
    "Passenger Pay for Shipping": "Shipping - Passenger Pay for Shipping",
]

private func lbsEmailDisplayTitle(_ title: String) -> String { title == "Pick-up Bags - available" ? "Ready for Pickup" : title }

private func lbsCaseEmailTitle(_ event: LBSEvent, _ row: LBSRow) -> String {
    switch event.key {
    case "email": return event.title
    case "create": return lbsMatch(lbsText(row["ahlBagDescription"]), "^Created from ") ? "" : "Case Created Confirmation"
    case "worldtracer": return lbsMatch(event.title, "internal") ? "" : "WorldTracer File Number"
    case "requested_bags": return "Requested Bags"
    case "lost": return "Lost Baggage - Case Closed"
    case "final_destination": return "Final Destination make Report"
    case "shipping":
        let fields = lbsFieldMap(event.fields)
        let method = [fields["Shipping Method"] ?? "", fields["Method"] ?? ""].first { !$0.isEmpty } ?? ""
        return lbsShippingEmailTitles[method] ?? ""
    default: return ""
    }
}

private func lbsCaseEmailItem(_ title: String, text: String = "", who: String = "", at: String = "", log: LBSRow?) -> LBSActivity {
    let meta: String
    if let log = log {
        meta = (log["sent"] as? Bool ?? false) || lbsText(log["sent"]) == "true" ? "Email sent" : "Email failed: \(lbsText(log["error"]))"
    } else {
        meta = "Send result not recorded"
    }
    let sent = log.map { ($0["sent"] as? Bool ?? false) || lbsText($0["sent"]) == "true" } ?? true
    let to = lbsText(log?["to"])
    return LBSActivity(kind: "email", title: title, text: [to.isEmpty ? "" : "To: \(to)", text].filter { !$0.isEmpty }.joined(separator: "\n"),
                       meta: meta, who: who, at: at, failed: log != nil && !sent)
}

/// passengerActivityItems.
private func lbsPassengerActivity(_ row: LBSRow) -> [LBSActivity] {
    let rowNumber = lbsText(row["rowNumber"])
    let canDelete = !rowNumber.isEmpty && lbsText(row["source"]) != "wrongBaggage"
    var unmatched = lbsDicts(row["emailLog"])
    var items: [LBSActivity] = []
    for event in lbsEvents(row) {
        let fields = event.fields.filter { lbsHas($0.1) }
        let joined = fields.map { "\($0.0): \(lbsRender($0.1))" }.joined(separator: "\n")
        let text = joined.isEmpty ? event.note : joined
        if event.key == "comment" {
            let comment = fields.first { lbsMatch($0.0, "^comment$") }?.1 ?? (event.note.isEmpty ? "" : event.note)
            items.append(LBSActivity(kind: "comment", text: comment, who: event.by.isEmpty ? "System" : event.by, at: event.at,
                                     delete: canDelete ? LBSCommentDelete(onHand: false, caseId: rowNumber, at: event.at, comment: comment) : nil))
            continue
        }
        if event.key == "location" {
            items.append(LBSActivity(kind: "comment", text: text, who: event.by.isEmpty ? "System" : event.by, at: event.at))
            continue
        }
        let title = lbsCaseEmailTitle(event, row)
        if title.isEmpty { continue }
        var log: LBSRow?
        if let index = unmatched.firstIndex(where: { lbsText($0["title"]) == title && lbsText($0["eventAt"]) == event.at }) {
            log = unmatched.remove(at: index)
        } else if event.key != "email" && !lbsHas(row["email"]) {
            continue
        }
        items.append(lbsCaseEmailItem(title, text: text, who: event.by, at: event.at, log: log))
    }
    for log in unmatched {
        items.append(lbsCaseEmailItem(lbsText(log["title"]), who: lbsText(log["by"]), at: lbsText(log["at"]), log: log))
    }
    return items
}

/// passengerDeliveryItem.
private func lbsPassengerDelivery(_ row: LBSRow) -> LBSActivity? {
    if lbsCaseType(row) == "DPR" { return nil }
    let record = lbsMerged(row)
    let addresses: [String] = [lbsText(record["permanentAddress"]), lbsText(record["temporaryAddress"])].filter { lbsHas($0) }
    let fields = lbsDeliveryFields(record).filter { lbsHas($0.1) }
    if fields.isEmpty { return nil }
    return LBSActivity(kind: "delivery", title: "Delivery Information",
                       lines: fields.map { ("\($0.0): \($0.1)", addresses.contains($0.1) ? $0.1 : "") })
}

/// onHandActivityItems.
private func lbsOnHandActivity(_ row: LBSRow, history: [LBSRow], events: [LBSRow], active: LBSRow?) -> [LBSActivity] {
    var items: [LBSActivity] = []
    let owner = active.map { lbsText($0["rowNumber"]) } ?? lbsText(row["rowNumber"])
    for record in history where lbsHas(record["resolvedAt"]) {
        guard lbsText(record["resolution"]).lowercased() == "email" else { continue }
        let raw = lbsText(record["resolutionNote"])
        let note = lbsWithoutUpdater(raw)
        let who = [lbsText(record["resolvedBy"]), lbsUpdaterFromText(raw)].first { !$0.isEmpty } ?? "System"
        var parts = note.components(separatedBy: "|").map { lbsTrim($0) }.filter { !$0.isEmpty }
        let title = parts.isEmpty ? "Email" : parts.removeFirst()
        items.append(LBSActivity(kind: "email", title: title, text: parts.joined(separator: "\n"), meta: "Email notification sent",
                                 who: who, at: lbsText(record["resolvedAt"])))
    }
    for event in events where lbsText(event["key"]) == "comment" {
        let comment = lbsFieldMap(lbsFields(event["fields"]))["Comment"].flatMap { $0.isEmpty ? nil : $0 } ?? lbsText(event["note"])
        let by = lbsText(event["by"])
        items.append(LBSActivity(kind: "comment", text: comment, who: by.isEmpty ? "System" : by, at: lbsText(event["at"]),
                                 delete: active != nil ? LBSCommentDelete(onHand: true, caseId: owner, at: lbsText(event["at"]), comment: comment) : nil))
    }
    return items
}

/// caseActivityHtml: newest first, grouped by day.
private func lbsActivityGroups(_ items: [LBSActivity]) -> [(day: String, items: [LBSActivity])] {
    let sorted = items.enumerated().sorted { a, b in
        let ta = LBSDate.parse(a.element.at)?.timeIntervalSince1970 ?? -Double.infinity
        let tb = LBSDate.parse(b.element.at)?.timeIntervalSince1970 ?? -Double.infinity
        return ta == tb ? a.offset > b.offset : ta > tb
    }.map { $0.element }
    var groups: [(day: String, items: [LBSActivity])] = []
    for item in sorted {
        let day = LBSDate.day(item.at)
        if groups.last?.day != day { groups.append((day, [])) }
        groups[groups.count - 1].items.append(item)
    }
    return groups
}

// MARK: - Forms (Current Stage, Resolution)

private enum LBSInputType { case text, date, email }

struct LBSOption: Hashable {
    let value: String
    let label: String
}

private enum LBSFieldKind {
    case input(LBSInputType)
    case textarea(mono: Bool)
    case select([LBSOption])
    case hidden(String)
    case note(String)
    case paragraph(String)
    case recordToggle
    case file
    case flights
    case exchange(String)
    case deleteRush
}

private struct LBSField {
    var name: String
    var label: String?
    var icon = false
    var kind: LBSFieldKind
    var placeholder = ""
    var required = false
    var pattern = false
    var initial = ""
    var maxLength: Int?
}

private struct LBSFlight: Identifiable {
    let id = UUID()
    var date = ""
    var number = ""
    var from = ""
    var to = ""

    /// defaultRushFlight.
    static var standard: LBSFlight { LBSFlight(date: LBSDate.localToday, number: "MU586", from: "LAX", to: "PVG") }
}

private struct LBSForm {
    var mode: String
    var values: [String: String] = [:]
    var flights: [LBSFlight] = [LBSFlight.standard]
    var fileName = ""
    var fileType = ""
    var fileData: Data?
    var status = ""
}

private struct LBSComposer {
    var text = ""
}

private let lbsTagPatternTitle = "Enter an airline code followed by 6 digits, for example DL123456, B6123456, or 3U515289"

private let lbsEmailOptions: [LBSOption] = [
    LBSOption(value: "sent_open_bag_authorization_to_pvg", label: "Sent Open Bag Authorization to PVG"),
    LBSOption(value: "contact_pax_pickup_bags", label: "Ready for Pickup"),
    LBSOption(value: "pickup_wrong_bags", label: "Pick up Wrong bags"),
    LBSOption(value: "baggage_picked_up_by_another_passenger", label: "Reason: Baggage Picked Up by Another Passenger"),
    LBSOption(value: "pickup_bags_future_available", label: "Pick-up Bags - future available"),
    LBSOption(value: "baggage_transfer_status_eta", label: "Baggage transfer status update - ETA"),
    LBSOption(value: "require_open_bag_authorization_pvg", label: "Sent authorization form to passenger"),
    LBSOption(value: "baggage_open_by_customs", label: "Explanation - Baggage Open by Custom"),
]

private let lbsPvgOptions = [LBSOption(value: "pd-bag-intl@ceair.com", label: "pd-bag-intl@ceair.com"),
                             LBSOption(value: "pd-bag-dom@ceair.com", label: "pd-bag-dom@ceair.com")]
private let lbsLanguageOptions = [LBSOption(value: "en", label: "English"), LBSOption(value: "zh", label: "中文")]

private func lbsPlainOptions(_ first: String?, _ values: [String]) -> [LBSOption] {
    (first.map { [LBSOption(value: "", label: $0)] } ?? []) + values.map { LBSOption(value: $0, label: $0) }
}

/// The shipping fields shared by the passenger stage and the Bag Room resolution.
private func lbsShippingFields(_ form: LBSForm, labelled: Bool) -> [LBSField] {
    let methods = ["ADC - All Day Courier", "MBI DELIVERY", "FedEx Delivery", "Passenger Pay for Shipping"]
    let method = form.values["shippingMethod"] ?? ""
    var fields = [LBSField(name: "shippingMethod", label: labelled ? "Delivery method" : nil,
                           kind: .select(lbsPlainOptions("Select delivery method", methods)), required: true)]
    if method == "FedEx Delivery" {
        fields.append(LBSField(name: "trackingNumber", label: labelled ? "Tracking number" : nil, kind: .input(.text),
                               placeholder: labelled ? "" : "Tracking number", required: true))
    }
    if ["ADC - All Day Courier", "MBI DELIVERY"].contains(method) {
        fields.append(LBSField(name: "shippingTo", label: labelled ? "Shipping to where?" : nil, kind: .input(.text),
                               placeholder: labelled ? "" : "Shipping to where?"))
        fields.append(LBSField(name: "bdo", label: labelled ? "BDO" : nil, kind: .input(.text), placeholder: labelled ? "" : "BDO", required: true))
    }
    return fields
}

/// inlineUpdateFieldsHtml (passenger Current Stage).
private func lbsStageFields(_ form: LBSForm, upcoming: LBSUpcomingRush, savedRecord: (String) -> String) -> [LBSField] {
    let comment = LBSField(name: "comment", kind: .textarea(mono: false), placeholder: "Comment")
    switch form.mode {
    case "upcoming_rush":
        var fields = [
            LBSField(name: "rushFlight", label: "Rush Flight", kind: .input(.text), placeholder: "Rush flight", required: true,
                     initial: upcoming.flight.isEmpty ? "MU583" : upcoming.flight),
            LBSField(name: "rushDate", label: "Rush Date", kind: .input(.date), required: true, initial: upcoming.date),
            LBSField(name: "rushTagNumber", label: "Rush Tag", kind: .input(.text), placeholder: "Rush tag", required: true, pattern: true,
                     initial: upcoming.tag, maxLength: 8),
            LBSField(name: "", kind: .note("Saving Upcoming Rush automatically sends the passenger an ETA email using Rush Date.")),
        ]
        if upcoming.exists { fields.append(LBSField(name: "", kind: .deleteRush)) }
        return fields
    case "baggage_transfer_status_eta":
        return [LBSField(name: "type", kind: .hidden("email")), LBSField(name: "emailAction", kind: .hidden("baggage_transfer_status_eta")),
                LBSField(name: "estimatedArrivalTime", label: "Estimated arrival date", kind: .input(.date), required: true, initial: upcoming.date)]
    case "ready_for_pickup":
        return [LBSField(name: "type", kind: .hidden("email")), LBSField(name: "emailAction", kind: .hidden("contact_pax_pickup_bags")),
                LBSField(name: "", kind: .note("Emails the passenger that the baggage is ready for pickup at LAX."))]
    case "worldtracer", "worldtracer_internal":
        return [LBSField(name: "fileNumber", label: "File Number", icon: true, kind: .input(.text), placeholder: "Enter file number", required: true)]
    case "requested_bags":
        return [LBSField(name: "fromStation", kind: .input(.text), placeholder: "From which station?", required: true)]
    case "email":
        let action = form.values["emailAction"] ?? lbsEmailOptions[0].value
        var fields = [LBSField(name: "emailAction", kind: .select(lbsEmailOptions), required: true)]
        if action == "sent_open_bag_authorization_to_pvg" {
            fields.append(LBSField(name: "emailTo", label: "Email To", kind: .select(lbsPvgOptions), required: true))
            fields.append(LBSField(name: "authorizationFile", kind: .file, required: true))
        }
        if action == "baggage_transfer_status_eta" {
            fields.append(LBSField(name: "estimatedArrivalTime", label: "Estimated arrival date", kind: .input(.date), required: true))
        }
        if action == "pickup_bags_future_available" {
            fields.append(LBSField(name: "availableDate", label: "Available starting date", kind: .input(.date), required: true))
        }
        return fields
    case "record-pnr", "record-tkt":
        let type = form.values["recordType"] ?? (form.mode == "record-tkt" ? "tkt" : "pnr")
        return [LBSField(name: "recordType", kind: .recordToggle, initial: form.mode == "record-tkt" ? "tkt" : "pnr"),
                LBSField(name: "record", kind: .textarea(mono: true), placeholder: "Paste the original formatted record", required: true,
                         initial: savedRecord("record-\(type)"), maxLength: 5000)]
    case "rush":
        return [LBSField(name: "rushTagNumber", label: "Rush tag number", kind: .input(.text), required: true, pattern: true, maxLength: 8),
                LBSField(name: "rushToWhere", kind: .input(.text), placeholder: "Rush to where?", required: true),
                LBSField(name: "worldTracerFileNumber", kind: .input(.text), placeholder: "World Tracer file # (optional)"),
                comment]
    case "airport_pickup":
        return [LBSField(name: "type", kind: .hidden("shipping")), LBSField(name: "shippingMethod", kind: .hidden("Pick Up at Airport")), comment]
    case "shipping":
        return lbsShippingFields(form, labelled: false) + [comment]
    case "final_destination":
        return [LBSField(name: "", kind: .note("Emails the passenger to file the report at the final destination, then closes the case."))]
    case "closed":
        return [LBSField(name: "comment", kind: .textarea(mono: false), placeholder: "Close note (optional)")]
    default:
        return []
    }
}

/// unresolvedUpdateFieldsHtml (On-hand / Bag Room Resolution).
private func lbsOnHandFields(_ form: LBSForm, bagTag: String, worldTracer: String, savedRecord: (String) -> String) -> [LBSField] {
    switch form.mode {
    case "worldtracer":
        return [LBSField(name: "worldTracerFileNumber", label: "File Number", icon: true, kind: .input(.text), required: true, initial: worldTracer)]
    case "pvg":
        return [LBSField(name: "pvg", label: "PVG Filed", kind: .input(.text), placeholder: "Enter PVG Filed", required: true, initial: savedRecord("pvg"))]
    case "record", "record-pnr", "record-tkt":
        let type = form.values["recordType"] ?? (form.mode == "record-tkt" ? "tkt" : "pnr")
        let saved = savedRecord("record-\(type)")
        return [LBSField(name: "recordType", kind: .recordToggle, initial: form.mode == "record-tkt" ? "tkt" : "pnr"),
                LBSField(name: "record", label: "Record", kind: .textarea(mono: true), placeholder: "Paste the original formatted record",
                         required: true, initial: saved, maxLength: 5000),
                LBSField(name: "", kind: .note(saved.isEmpty ? "One Record is kept for PNR and one for TKT." : "Updating will replace this existing Record."))]
    case "close-for-shipping":
        return [LBSField(name: "", kind: .paragraph("Closes this On-hand case and moves it to Passenger Filed as a new AHL case for shipping. The WorldTracer # (\(worldTracer.isEmpty ? "none" : worldTracer)) is cleared — a new WorldTracer file must be created for the AHL case.")),
                LBSField(name: "comment", label: "Comment", kind: .textarea(mono: false), placeholder: "Optional")]
    case "change-type":
        return [LBSField(name: "bagType", label: "Change Type", kind: .select(lbsPlainOptions("Select new type", ["Rush bag", "Gate Bag"])), required: true),
                LBSField(name: "", kind: .note("This will close the Bag Room case and remove it from Open Case."))]
    case "exchange":
        return [LBSField(name: "", kind: .exchange(bagTag)),
                LBSField(name: "newTagNumber", label: "New Tag Number", kind: .input(.text), placeholder: "MU123456", required: true, pattern: true)]
    case "reopen":
        return [LBSField(name: "", kind: .paragraph("Reopen this case and return it to Open Case."))]
    case "case-close":
        return [LBSField(name: "note", label: "Notes", kind: .textarea(mono: false), placeholder: "Enter case close notes", required: true)]
    case "on-hand-rush":
        var fields: [LBSField] = []
        if worldTracer.isEmpty {
            fields.append(LBSField(name: "worldTracerFileNumber", label: "WorldTracer File Number (Optional)", kind: .input(.text), placeholder: "Can be added later"))
        } else {
            fields.append(LBSField(name: "worldTracerFileNumber", kind: .hidden(worldTracer)))
        }
        fields.append(LBSField(name: "originalTagNumber", label: "Original Tag Number", kind: .input(.text), required: true, pattern: true, initial: bagTag, maxLength: 8))
        fields.append(LBSField(name: "rushTagNumber", label: "RUSH Tag Number", kind: .input(.text), required: true, pattern: true, maxLength: 8))
        fields.append(LBSField(name: "", kind: .flights))
        return fields
    case "email":
        let action = form.values["emailAction"] ?? lbsEmailOptions[0].value
        let pvg = action == "sent_open_bag_authorization_to_pvg"
        let caseDetails = ["pickup_bags_future_available", "baggage_transfer_status_eta", "address_confirm_request", "require_open_bag_authorization_pvg"].contains(action)
        var fields = [LBSField(name: "emailAction", label: "Email", kind: .select(lbsEmailOptions), required: true)]
        if pvg {
            fields.append(LBSField(name: "emailTo", label: "Email To", kind: .select(lbsPvgOptions), required: true))
            fields.append(LBSField(name: "authorizationFile", kind: .file, required: true))
        } else {
            fields.append(LBSField(name: "emailTo", label: "Email To", kind: .input(.email), placeholder: "Passenger email address", required: true))
        }
        if caseDetails {
            fields.append(LBSField(name: "worldTracerFileNumber", label: "WorldTracer File Number", kind: .input(.text), placeholder: "WorldTracer file number",
                                   required: true, initial: worldTracer))
        }
        if action == "baggage_transfer_status_eta" {
            fields.append(LBSField(name: "estimatedArrivalTime", label: "Estimated arrival date", kind: .input(.date), required: true))
        }
        if caseDetails { fields.append(LBSField(name: "language", label: "Language", kind: .select(lbsLanguageOptions), required: true)) }
        if action == "pickup_bags_future_available" {
            fields.append(LBSField(name: "availableDate", label: "Available starting date", kind: .input(.date), required: true))
        }
        if ["baggage_open_by_customs", "pickup_wrong_bags", "baggage_picked_up_by_another_passenger"].contains(action) {
            fields.append(LBSField(name: "language", label: "Language", kind: .select(lbsLanguageOptions), required: true))
        }
        return fields
    case "airport-pickup":
        return [LBSField(name: "action", kind: .hidden("shipped")), LBSField(name: "shippingMethod", kind: .hidden("Pick Up at Airport")),
                LBSField(name: "comment", label: "Comment", kind: .textarea(mono: false))]
    case "shipped":
        return lbsShippingFields(form, labelled: true) + [LBSField(name: "comment", label: "Comment", kind: .textarea(mono: false))]
    default:
        return [LBSField(name: "note", label: "Resolution Note", kind: .textarea(mono: false), placeholder: "Describe how this case was resolved", required: true)]
    }
}

/// The value a field holds now.
private func lbsValue(_ field: LBSField, _ form: LBSForm) -> String {
    if case .hidden(let value) = field.kind { return value }
    if let value = form.values[field.name] { return value }
    if case .select(let options) = field.kind, field.initial.isEmpty { return options.first?.value ?? "" }
    return field.initial
}

/// Object.fromEntries(new FormData(form)) with the browser's required / pattern checks.
private func lbsPayload(_ fields: [LBSField], _ form: LBSForm, validate: Bool) -> (payload: [String: Any], error: String?) {
    var payload: [String: Any] = [:]
    var error: String?
    for field in fields {
        let value = lbsValue(field, form)
        switch field.kind {
        case .note, .paragraph, .exchange, .deleteRush:
            continue
        case .flights:
            if validate && error == nil && form.flights.contains(where: { $0.date.isEmpty || lbsTrim($0.number).isEmpty || lbsTrim($0.from).isEmpty || lbsTrim($0.to).isEmpty }) {
                error = "Please fill in every RUSH Itinerary flight (date, flight number, from and to)."
            }
            continue
        case .file:
            if validate && error == nil && field.required && form.fileData == nil { error = "Please attach the signed Letter of Authorization file." }
            payload[field.name] = [String: Any]()
            continue
        case .recordToggle:
            payload[field.name] = value
            continue
        default:
            payload[field.name] = value
        }
        guard validate, error == nil else { continue }
        let name = field.label ?? (field.placeholder.isEmpty ? field.name : field.placeholder)
        if field.required && lbsTrim(value).isEmpty {
            error = "Please fill out this field: \(name)."
        } else if field.pattern && !value.isEmpty && !lbsMatch(value, "^[A-Za-z0-9]{2}[0-9]{6}$", []) {
            error = lbsTagPatternTitle
        } else if case .input(.email) = field.kind, !value.isEmpty, !lbsMatch(value, "^[^@\\s]+@[^@\\s]+$", []) {
            error = "Please enter an email address."
        }
    }
    return (payload, error)
}

// MARK: - Case lists (AHL, DPR, On-hand, Bag Room Unload Bag)

private enum LBSGroup: String, CaseIterable {
    case passenger
    case onHand = "on-hand"
    case bagRoom = "bag-room"
}

/// The two buttons of the passenger list. Anything that is not DPR (Wrong Baggage Pickup too) is under AHL.
private enum LBSCaseType: String, CaseIterable {
    case ahl = "AHL"
    case dpr = "DPR"

    static func of(_ row: LBSRow) -> LBSCaseType { lbsCaseType(row) == "DPR" ? .dpr : .ahl }
}

/// The places of `times`, newest first; equal times keep their order.
private func lbsNewestFirst(_ times: [Double]) -> [Int] {
    let places: [Int] = Array(times.indices)
    return places.sorted { (a: Int, b: Int) -> Bool in
        if times[a] == times[b] { return a < b }
        return times[a] > times[b]
    }
}

private enum LBSSection: String {
    case open, closed
}

private enum LBSLoad: Equatable {
    case loading(String)
    case ready
    case failed(String)
}

private struct LBSPagination {
    let page: Int
    let pageCount: Int
    let total: Int
}

/// One On-hand / Bag Room card (rows grouped by bag tag, newest first).
private struct LBSOnHandCase {
    let key: String
    let row: LBSRow
    let history: [LBSRow]
    let active: LBSRow?
    let closed: LBSRow?
    let events: [LBSRow]
    let matched: LBSRow?
    let pvg: String
}

private func lbsIsNotLoadBag(_ row: LBSRow) -> Bool {
    [row["status"], row["bagType"]].contains { lbsTrim(lbsText($0)).lowercased() == "not load bags" }
}

private func lbsRowSearchText(_ row: LBSRow) -> String {
    row.values.map { lbsText($0) }.joined(separator: " ").lowercased()
}

private struct LBSBaggageSearch {
    var bagTag: String
    var loading = false
    var error: String?
    var found = false
    var record: LBSRow?
}

private struct LBSPreview: Identifiable {
    let id = UUID()
    let title: String
    var subject = ""
    var html: String?
    var error: String?
}

private struct LBSPassengerEdit: Identifiable {
    let id = UUID()
    let rowNumber: String
    var passengerName: String
    var email: String
    var phone: String
    var ticketNumber: String
    var error = ""
    var busy = false
}

/// Delivery Information of a passenger case: the choices of the PIR form.
private struct LBSDeliveryEdit: Identifiable {
    static let methods = [("permanent", "Delivery to a permanent address"), ("temporary", "Delivery to a temporary address"), ("pickup", "Airport Self-Pickup")]

    let id = UUID()
    let rowNumber: String
    var method: String
    var permanentAddress: String
    var temporaryAddress: String
    var validUntil: String
    var error = ""
    var busy = false

    /// What is missing, or nil when it can be saved.
    var problem: String? {
        switch method {
        case "permanent": return lbsTrim(permanentAddress).isEmpty ? "Please enter the permanent address." : nil
        case "temporary": return lbsTrim(temporaryAddress).isEmpty ? "Please enter the temporary address." : nil
        case "pickup": return nil
        default: return "Please select a collection / delivery method."
        }
    }

    /// Only what belongs to the chosen method is sent.
    var body: [String: Any] {
        ["type": "delivery", "deliveryPreference": method,
         "permanentAddress": method == "permanent" ? lbsTrim(permanentAddress) : "",
         "temporaryAddress": method == "temporary" ? lbsTrim(temporaryAddress) : "",
         "temporaryAddressValidUntil": method == "temporary" ? validUntil : ""]
    }
}

private struct LBSConfirm: Identifiable {
    let id = UUID()
    let message: String
    let action: () -> Void
}

private struct LBSAlert: Identifiable {
    let id = UUID()
    let message: String
}

// MARK: - Model

@MainActor
private final class LBSModel: ObservableObject {
    @Published var section: LBSSection = .open
    @Published var group: LBSGroup = .passenger
    @Published var caseType: LBSCaseType = .ahl
    /// Cases of each type in the list `typeCountsScope`: the server only counts AHL and DPR together.
    @Published private var typeCounts: [LBSCaseType: Int] = [:]
    private var typeCountsScope = ""
    private var typeCountsRequest: String?
    @Published var search = ""
    @Published var closedMonth = ""
    private var closedMonthChosen = false

    @Published var passengerRows: [LBSRow] = []
    @Published var passengerLoad: LBSLoad = .loading("Loading passenger files...")
    @Published var unresolvedRows: [LBSRow] = []
    @Published var unresolvedLoad: LBSLoad = .loading("Loading On-hand cases...")
    private var unresolvedLoaded = false
    private var onHandMatches: [String: LBSRow] = [:]
    private var passengerMatches: [String: LBSRow] = [:]
    @Published var bagRoomNoticeSent = false
    @Published var noticeStatus = ""
    @Published var noticeError = false
    @Published var noticeBusy = false

    @Published var summary: LBSRow?
    @Published var liveText = "Sync every 1 min"
    @Published var liveConnected = false
    @Published var liveReconnecting = false
    private var revision: String?
    private var modules: [String: String]?

    @Published var expanded = Set<String>()
    /// The open cases, the one opened last at the end: its progress is in the bar at the right.
    @Published var openOrder: [String] = []
    @Published var progressOpen = false
    /// The choices of Update, from the four squares at the left of a case.
    @Published var updating = false
    @Published var photos: [String: [LBSPhoto]] = [:]
    @Published var photoFailed = Set<String>()
    @Published var photoDrafts: [String: [LBSPhotoDraft]] = [:]
    private var photoSending = Set<String>()
    /// Go up with every photo / comment saved here: a list read before that is read again.
    private var photoSaves = 0
    private var commentSaves = 0
    @Published var commentDrafts: [String: [LBSCommentDraft]] = [:]
    private var commentSending = Set<String>()
    private var chatWantsRows = false
    private var chatWantsPhotos = false
    private var chatReading = false
    @Published var photoThumbs: [String: UIImage] = [:]
    /// Goes up with every refresh, so that open cases read their photos again.
    @Published var photoRound = 0
    private let photoFiles = NSCache<NSString, NSData>()
    @Published var pages: [String: Int] = [:]
    @Published var forms: [String: LBSForm] = [:]
    @Published var composers: [String: LBSComposer] = [:]
    @Published var recordTabs: [String: String] = [:]
    /// What to show for a person (nickname, else full name). Two people can share one: compare `fullNames` instead.
    @Published var names: [String: String] = [:]
    /// The full name behind a "by" value.
    @Published var fullNames: [String: String] = [:]
    @Published var avatars: [String: UIImage] = [:]
    private var askedNames = Set<String>()
    /// The signed-in user, as comments name their writer.
    @Published var me = ""
    /// The case whose comments fill the screen.
    @Published var chatKey: String?
    /// Goes up when the newest comment should come into sight.
    @Published var chatJump = 0
    @Published var baggageSearch: LBSBaggageSearch?
    @Published var busyForms = Set<String>()

    @Published var alert: LBSAlert?
    @Published var confirm: LBSConfirm?
    @Published var writing = 0
    @Published var preview: LBSPreview?
    @Published var passengerEdit: LBSPassengerEdit?
    @Published var deliveryEdit: LBSDeliveryEdit?
    @Published var refreshing = false

    // Rush Bag, Missing Bag Report, Add Baggage, Baggage Chart (nil: the case lists)
    @Published var tool: LBSTool?
    @Published var toolBusy = false
    @Published var rushRows: [LBSRow] = []
    /// Only the Rush Bag cases of this tag (openBag); empty: all, with the form for a new one.
    @Published var rushTag = ""
    /// Why the page opened here by itself.
    @Published var notice = ""
    @Published var rushLoad: LBSLoad = .loading("Loading cases...")
    @Published var rushForm = LBSRushForm()
    /// The form for a new case (its draft stays when the sheet is closed), or for the case being updated.
    @Published var rushSheet: LBSRushSheetItem?
    @Published var rushEdit = LBSRushForm()
    @Published var rushStatus = ""
    @Published var rushFailed = false
    /// What was saved, over the list; rushStatus is in the form.
    @Published var rushNotice = ""
    @Published var rushNoticeFailed = false
    @Published var missingRows: [LBSRow] = []
    @Published var missingLoad: LBSLoad = .loading("Loading missing bags...")
    var missingSynced = false
    @Published var addSearch = ""
    @Published var addForm = LBSAddForm()
    @Published var addStatus = ""
    @Published var addFailed = false
    @Published var openOnHand: [LBSRow] = []
    @Published var emailForm = LBSEmailForm()
    @Published var emailStatus = ""
    @Published var emailFailed = false
    @Published var shipments: [LBSShipment] = []
    @Published var shipmentLoad: LBSLoad = .loading("Loading shipments...")
    @Published var shipmentSearch = ""
    @Published var bagEdit: LBSBagEdit?

    var onSignedOut: (() -> Void)?
    private var started = false
    private var poll: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var recordSync: Task<Void, Never>?
    private var scopeKey: String { "\(section.rawValue)|\(group.rawValue)|\(closedMonth)" }

    static let pageSize = 20

    // MARK: Start, polling (cbs-data.js: one revision check every minute)

    func start() {
        guard !started else { return }
        started = true
        Task { await identify() }
        Task { await checkRevision(announce: false) }
        loadActive()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let self = self, !Task.isCancelled else { return }
                await self.checkRevision(announce: true)
            }
        }
    }

    /// Who is signed in: the chat puts this person's comments at the right.
    private func identify() async {
        guard me.isEmpty else { return }
        me = await lbsCurrentUpdater()
        fetchNames()
    }

    func stop() {
        poll?.cancel()
        poll = nil
        started = false
    }

    private var moduleName: String { "\(group.rawValue):\(section.rawValue)" }

    func checkRevision(announce: Bool) async {
        do {
            let response = try await NativeAPI.request("/cbs-revision")
            guard response.ok, let data = response.json as? LBSRow else { throw NativeAPI.Failure.message("Revision unavailable") }
            let previous = revision
            let next = lbsText(data["revision"])
            let nextModules = (data["modules"] as? LBSRow)?.mapValues { lbsText($0) }
            var changed: [String]?
            if let nextModules = nextModules, let old = modules {
                changed = nextModules.keys.filter { nextModules[$0] != old[$0] }
            }
            revision = next
            modules = nextModules
            summary = data["summary"] as? LBSRow
            liveText = "Updated · change checks"
            liveConnected = true
            liveReconnecting = false
            if announce, let previous = previous, previous != next, changed?.contains(tool?.module ?? moduleName) ?? true {
                if busyForms.isEmpty && writing == 0 { loadActive(force: true, silent: true) }
            }
            let passengers = changed?.contains("passenger:\(section.rawValue)") ?? true
            countTypes(changed: previous != nil && previous != next && passengers)
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            liveText = "Offline · showing cached data"
            liveConnected = false
            liveReconnecting = true
        }
    }

    // MARK: Sections and groups

    func show(_ next: LBSSection) {
        tool = nil
        notice = ""
        if next != section {
            unresolvedLoaded = false
            passengerRows = []
            unresolvedRows = []
            passengerLoad = .loading("Loading cases...")
            unresolvedLoad = .loading("Loading cases...")
        }
        section = next
        loadActive()
    }

    func select(_ next: LBSGroup, _ type: LBSCaseType? = nil) {
        notice = ""
        group = next
        if let type = type { caseType = type }
        loadActive()
    }

    func chooseMonth(_ month: String) {
        closedMonthChosen = true
        closedMonth = month
        for key in ["closed-AHL", "closed-DPR", "closed-on-hand", "closed-bag-room"] { pages[key] = 1 }
        loadActive()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        photoRound += 1
        await load(force: true, silent: false)
        refreshing = false
    }

    func loadActive(force: Bool = false, silent: Bool = false) {
        Task { await load(force: force, silent: silent) }
    }

    private func load(force: Bool, silent: Bool) async {
        if tool != nil { await loadTool(force: force, silent: silent); return }
        if group == .passenger { await loadCases(force: force, silent: silent) } else { await loadUnresolved(force: force, silent: silent) }
    }

    /// cbsListParams.
    private func params(_ group: String?, force: Bool) -> String {
        var items = ["view=\(section.rawValue)"]
        if let group = group { items.append("group=\(lbsEncode(group))") }
        if section == .closed && closedMonthChosen && !closedMonth.isEmpty { items.append("month=\(lbsEncode(closedMonth))") }
        if force { items.append("refresh=1") }
        return "?" + items.joined(separator: "&")
    }

    private func readJSON(_ path: String, fallback: String) async throws -> LBSRow {
        let response = try await NativeAPI.request(path)
        guard let data = response.json as? LBSRow else {
            throw NativeAPI.Failure.message("API returned non-JSON (\(response.status)). Please check API base: \(NativeAPI.host)")
        }
        guard response.ok else { throw NativeAPI.Failure.message(lbsHas(data["error"]) ? lbsText(data["error"]) : fallback) }
        return data
    }

    /// `records`: also let the server look for new PNR / TKT records.
    func loadCases(force: Bool = false, silent: Bool = false, records: Bool = true) async {
        if tool == .shipment { await loadShipments(silent: true); return } // a case changed from the Shipment list
        guard group == .passenger else { return }
        let scope = scopeKey
        if !silent && passengerRows.isEmpty { passengerLoad = .loading("Loading cases...") }
        do {
            let saves = commentSaves
            let data = try await readJSON("/cbs-cases" + params(nil, force: force), fallback: "Case loading failed")
            guard scope == scopeKey else { return }
            // Read before a comment sent meanwhile was saved: it would vanish from the chat.
            if saves != commentSaves { await loadCases(force: force, silent: silent, records: records); return }
            if lbsHas(data["month"]) { closedMonth = lbsText(data["month"]); closedMonthChosen = true }
            onHandMatches = (data["onHandMatches"] as? [String: Any] ?? [:]).compactMapValues { $0 as? LBSRow }
            passengerRows = lbsDicts(data["rows"])
            setTypeCounts(passengerRows)
            passengerLoad = .ready
            if records { syncRecords(force: force) }
            fetchNames()
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            if !silent { passengerLoad = .failed(error.localizedDescription) }
        }
    }

    func loadUnresolved(force: Bool = false, silent: Bool = false, records: Bool = true) async {
        guard tool != .shipment, group != .passenger else { return }
        let scope = scopeKey
        if !silent && !unresolvedLoaded { unresolvedLoad = .loading("Loading cases...") }
        do {
            let saves = commentSaves
            let data = try await readJSON("/cbs-unresolved-baggage" + params(group.rawValue, force: force), fallback: "On-hand baggage lookup failed")
            guard scope == scopeKey else { return }
            // Read before a comment sent meanwhile was saved: it would vanish from the chat.
            if saves != commentSaves { await loadUnresolved(force: force, silent: silent, records: records); return }
            if lbsHas(data["month"]) { closedMonth = lbsText(data["month"]); closedMonthChosen = true }
            passengerMatches = (data["passengerMatches"] as? [String: Any] ?? [:]).compactMapValues { $0 as? LBSRow }
            unresolvedRows = lbsDicts(data["rows"])
            if (data["bagRoomUnloadNoticeSent"] as? Bool) == true { bagRoomNoticeSent = true }
            unresolvedLoaded = true
            unresolvedLoad = .ready
            countTypes()
            if records { syncRecords(force: force) }
            fetchNames()
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            if !silent { unresolvedLoad = .failed(error.localizedDescription) }
        }
    }

    /// syncCbsPnrRecords: the server picks up PNR / TKT records in the background.
    private func syncRecords(force: Bool) {
        guard recordSync == nil else { return }
        recordSync = Task { [weak self] in
            guard let self = self else { return }
            let updatedBy = await lbsCurrentUpdater()
            let response = try? await NativeAPI.request("/cbs-record-sync", method: "POST", json: ["updatedBy": updatedBy, "forceRefresh": force])
            self.recordSync = nil
            guard let response = response, response.ok, let data = response.json as? LBSRow else { return }
            if (data["skipped"] as? Bool) != true, (Double(lbsText(data["updated"])) ?? 0) > 0 {
                await self.load(force: false, silent: true)
            }
        }
    }

    // MARK: Counts

    func count(_ target: LBSGroup) -> Int {
        if let counts = summary?["caseCounts"] as? LBSRow {
            if section == .closed {
                let closed = counts["closed"] as? LBSRow ?? [:]
                let key = closedMonth.isEmpty ? (closed.keys.sorted().last ?? "") : closedMonth
                return Int(lbsText((closed[key] as? LBSRow)?[target.rawValue])) ?? 0
            }
            return Int(lbsText((counts["open"] as? LBSRow)?[target.rawValue])) ?? 0
        }
        guard target == group else { return 0 }
        return target == .passenger ? passengerRows.count : onHandCases(target).count
    }

    /// The list the AHL and DPR numbers belong to.
    private var typeScope: String { section == .closed ? "closed|" + closedMonth : "open" }

    private func setTypeCounts(_ rows: [LBSRow]) {
        typeCountsScope = typeScope
        typeCounts = Dictionary(grouping: rows, by: { LBSCaseType.of($0) }).mapValues { $0.count }
    }

    /// nil: not known yet.
    func count(_ type: LBSCaseType) -> Int? {
        if typeCountsScope == typeScope { return typeCounts[type] ?? 0 }
        return summary != nil && count(.passenger) == 0 ? 0 : nil
    }

    /// On OHL and Unload the passenger list is not loaded: read it once, to count AHL and DPR apart.
    /// Again when the server's total no longer fits, or `changed`: a passenger case changed.
    private func countTypes(changed: Bool = false) {
        guard tool == nil, group != .passenger, section == .open || closedMonthChosen else { return }
        let scope = typeScope
        let known = typeCountsScope == scope ? typeCounts.values.reduce(0, +) : nil
        if !changed, let known = known, summary == nil || known == count(.passenger) { return }
        let request = scope + "|" + (summary == nil ? "" : String(count(.passenger)))
        guard changed || typeCountsRequest != request else { return }
        typeCountsRequest = request
        Task {
            do {
                let data = try await readJSON("/cbs-cases" + params(nil, force: false), fallback: "Case loading failed")
                if scope == typeScope { setTypeCounts(lbsDicts(data["rows"])) }
            } catch { if typeCountsRequest == request { typeCountsRequest = nil } } // the next check tries again
        }
    }

    // MARK: Passenger Filed list (renderCases)

    private func closedCaseDate(_ row: LBSRow) -> String {
        if let event = lbsEvents(row).filter({ $0.key == "closed" }).last, !event.at.isEmpty { return event.at }
        return lbsFirst(row, "resolvedAt", "updatedAt", "submittedAt")
    }

    /// When the case was closed: the last Case Close, Lost or Final Destination; without one, the shipment or
    /// DPR WorldTracer number that closed it; for old records without either, closedCaseDate.
    private func closedMillis(_ row: LBSRow) -> Double {
        let dpr = LBSCaseType.of(row) == .dpr
        var at = ""
        for event in lbsEvents(row) {
            if event.key == "reopen" { at = "" }
            else if ["closed", "lost", "final_destination"].contains(event.key) { if !event.at.isEmpty { at = event.at } }
            else if at.isEmpty, event.key == "shipping" || (dpr && event.key == "worldtracer") { at = event.at }
        }
        let time: Double = LBSDate.millis(at)
        return time > 0 ? time : LBSDate.millis(closedCaseDate(row))
    }

    /// ensureClosedMonth.
    var effectiveClosedMonth: String {
        if !closedMonth.isEmpty { return closedMonth }
        let keys = (passengerRows + unresolvedRows).filter { lbsIsClosedCase($0) || lbsHas($0["resolvedAt"]) }
            .map { LBSDate.monthKey(closedCaseDate($0)) }.filter { !$0.isEmpty }.sorted()
        return keys.last ?? LBSDate.monthKey(Date())
    }

    var query: String { lbsTrim(search).lowercased() }

    /// The cases of the chosen type: Open Case by submit time, Closed Case by closing time, newest first.
    var passengerList: [LBSRow] {
        let rows = matchingPassengers.filter { LBSCaseType.of($0) == caseType }
        guard section == .closed else { return rows }
        let times: [Double] = rows.map { closedMillis($0) }
        return lbsNewestFirst(times).map { rows[$0] }
    }

    /// Both types.
    var matchingPassengers: [LBSRow] {
        let closed = section == .closed
        let month = closed ? effectiveClosedMonth : ""
        let query = self.query
        return passengerRows.enumerated().sorted { a, b in
            let ca = lbsIsClosedCase(a.element) ? 1 : 0, cb = lbsIsClosedCase(b.element) ? 1 : 0
            if ca != cb { return ca < cb }
            let ta = LBSDate.millis(lbsFirst(a.element, "submittedAt", "submitDate")), tb = LBSDate.millis(lbsFirst(b.element, "submittedAt", "submitDate"))
            return ta == tb ? a.offset < b.offset : ta > tb
        }.map { $0.element }
            .filter { lbsIsClosedCase($0) == closed }
            .filter { !closed || LBSDate.monthKey(closedCaseDate($0)) == month }
            .filter { query.isEmpty || lbsRowSearchText($0).contains(query) }
    }

    func paginate<T>(_ rows: [T], key: String) -> (rows: [T], pagination: LBSPagination) {
        let pageCount = max(1, Int(ceil(Double(rows.count) / Double(Self.pageSize))))
        let page = min(max(1, pages[key] ?? 1), pageCount)
        let start = (page - 1) * Self.pageSize
        let slice = start < rows.count ? Array(rows[start..<min(rows.count, start + Self.pageSize)]) : []
        return (slice, LBSPagination(page: page, pageCount: pageCount, total: rows.count))
    }

    func turnPage(_ key: String, by delta: Int, pageCount: Int) {
        pages[key] = min(pageCount, max(1, (pages[key] ?? 1) + delta))
    }

    func matchingOnHand(_ row: LBSRow) -> LBSRow? {
        let tag = lbsNormalizedRushTag(lbsUpcomingRush(row).tag)
        guard !tag.isEmpty else { return nil }
        if let match = onHandMatches[lbsText(row["rowNumber"])] { return match }
        return unresolvedRows.first { !lbsHas($0["resolvedAt"]) && lbsNormalizedRushTag(lbsText($0["bagTag"])) == tag }
    }

    func matchingPassenger(_ row: LBSRow) -> LBSRow? {
        if let match = passengerMatches[lbsText(row["rowNumber"])] { return match }
        let tag = lbsNormalizedRushTag(lbsText(row["bagTag"]))
        guard !tag.isEmpty else { return nil }
        return passengerRows.first { lbsNormalizedRushTag(lbsUpcomingRush($0).tag) == tag }
    }

    // MARK: On-hand / Bag Room list (renderUnresolvedBaggageGroup)

    private static let archivedResolutions: Set<String> = ["on-hand-rush", "shipped", "passenger-collected", "case-close", "linked-passenger-file", "change-type", "expired", "close-for-shipping"]

    func onHandCases(_ target: LBSGroup) -> [LBSOnHandCase] {
        let showClosed = section == .closed
        let month = showClosed ? effectiveClosedMonth : ""
        let query = self.query
        var rows = unresolvedRows
        if !query.isEmpty { rows = rows.filter { lbsRowSearchText($0).contains(query) } }
        rows = rows.filter { target == .bagRoom ? lbsIsNotLoadBag($0) : !lbsIsNotLoadBag($0) }
        rows = rows.filter { row in
            let archived = Self.archived(row)
            return showClosed ? archived && LBSDate.monthKey(lbsText(row["resolvedAt"])) == month : !archived && !Self.rushed(row)
        }
        var order: [String] = []
        var byTag: [String: [LBSRow]] = [:]
        for row in rows {
            let tag = lbsTrim(lbsText(row["bagTag"])).uppercased()
            guard !tag.isEmpty else { continue }
            let key = tag == "NO TAG" ? "no-tag-row-\(lbsText(row["rowNumber"]))" : tag
            if byTag[key] == nil { order.append(key) }
            byTag[key, default: []].append(row)
        }
        let grouped: [LBSOnHandCase] = order.map { key in
            let history = (byTag[key] ?? []).enumerated().sorted { a, b in
                let ta = LBSDate.millis(lbsText(a.element["createdAt"])), tb = LBSDate.millis(lbsText(b.element["createdAt"]))
                return ta == tb ? a.offset < b.offset : ta > tb
            }.map { $0.element }
            let row = history[0]
            let active = history.first { !lbsHas($0["resolvedAt"]) || ["other", "email"].contains(lbsText($0["resolution"]).lowercased()) }
            let events = history.flatMap { lbsDicts($0["updateEvents"]) }
            let pvgFields = lbsFieldMap(lbsFields(events.filter { lbsText($0["key"]) == "pvg" }.last?["fields"]))
            let pvg = [pvgFields["PVG Filed"] ?? "", pvgFields["PVG"] ?? ""].first { !$0.isEmpty } ?? "-"
            return LBSOnHandCase(key: "unresolved-\(lbsText(row["rowNumber"]))", row: row, history: history, active: active,
                                 closed: active == nil && showClosed ? row : nil, events: events,
                                 matched: active.flatMap { matchingPassenger($0) }, pvg: pvg)
        }
        if showClosed { // newest closed first; a tag with several closed records counts by its latest one
            let times: [Double] = grouped.map { item -> Double in
                let resolved: [Double] = item.history.map { LBSDate.millis(lbsText($0["resolvedAt"])) }
                return resolved.max() ?? 0
            }
            return lbsNewestFirst(times).map { grouped[$0] }
        }
        let open = grouped.filter { item in item.history.contains { !lbsHas($0["resolvedAt"]) } }
        let rest = grouped.filter { item in !item.history.contains { !lbsHas($0["resolvedAt"]) } }
        return open + rest
    }

    /// Today's Bag Room tags (more than five offers the unload notice email).
    var todayBagRoomTags: Int {
        let today = LBSDate.laToday
        return Set(unresolvedRows.filter { row in
            lbsIsNotLoadBag(row) && lbsText(row["flightDate"]) == today
                && (!lbsHas(row["resolvedAt"]) || ["other", "email"].contains(lbsText(row["resolution"]).lowercased()))
        }.map { lbsTrim(lbsText($0["bagTag"])).uppercased() }.filter { !$0.isEmpty }).count
    }

    // MARK: Names (nickname, else full name, from /cbs-avatars)

    /// The name shown for a "by" value.
    func name(_ raw: String) -> String {
        let display = lbsUpdaterName(raw)
        if let nick = names[raw], !nick.isEmpty { return nick }
        if let nick = names[display], !nick.isEmpty { return nick }
        return display
    }

    /// "Updated by: X" / "Comment by: X" inside free text.
    func nickText(_ text: String) -> String {
        lbsReplaceEach(lbsUpdaterText(text), "((?:Updated by|Comment by|更新人|留言人)\\s*[:：]\\s*)([^|·\\n]+?)(\\s*(?:[|·]|$))") { groups in
            let who = lbsTrim(groups[2])
            if let nick = self.names[who], !nick.isEmpty { return groups[1] + nick + groups[3] }
            return groups[0]
        }
    }

    private func fetchNames() {
        var wanted = Set<String>()
        func add(_ raw: String) {
            let value = lbsTrim(raw)
            guard !value.isEmpty, !lbsMatch(value, "^system$"), !lbsMatch(value, "^\\d", []) else { return }
            wanted.insert(value)
            wanted.insert(lbsUpdaterName(value))
        }
        func scan(_ text: String) {
            for groups in lbsAllGroups(text, "(?:Updated by|Comment by)\\s*[:：]\\s*([^|·\\n]+?)(?:\\s*(?:[|·]|$))") { add(groups[1]) }
        }
        for row in passengerRows + unresolvedRows {
            for key in ["createdBy", "submittedBy", "resolvedBy", "worldTracerUpdatedBy"] { add(lbsText(row[key])) }
            for event in lbsDicts(row["updateEvents"]) { add(lbsFirst(event, "by", "updatedBy")) }
            for exchange in lbsDicts(row["exchangeHistory"]) { add(lbsText(exchange["updatedBy"])) }
            for log in lbsDicts(row["emailLog"]) { add(lbsText(log["by"])) }
            scan(lbsText(row["resolutionNote"]))
            scan(lbsText(row["updateNote"]))
        }
        add(me)
        let missing = Array(wanted.subtracting(askedNames)).sorted()
        guard !missing.isEmpty else { return }
        askedNames.formUnion(missing)
        Task {
            var start = 0
            while start < missing.count {
                let batch = Array(missing[start..<min(missing.count, start + 60)])
                start += 60
                let query = batch.map { "who=" + lbsEncode($0) }.joined(separator: "&")
                guard let response = try? await NativeAPI.request("/cbs-avatars?" + query), response.ok,
                      let people = response.json as? LBSRow else {
                    askedNames.subtract(batch)
                    continue
                }
                for (who, value) in people["names"] as? LBSRow ?? [:] {
                    let nick = lbsText(value)
                    names[who] = nick
                    if !nick.isEmpty { names[nick] = nick }
                }
                for (who, value) in people["fullNames"] as? LBSRow ?? [:] { fullNames[who] = lbsText(value) }
                for (who, value) in people["avatars"] as? LBSRow ?? [:] {
                    let photo = lbsText(value)
                    guard lbsMatch(photo, "^data:image/(png|jpeg|webp);base64,", []),
                          let comma = photo.firstIndex(of: ","),
                          let data = Data(base64Encoded: String(photo[photo.index(after: comma)...])),
                          let image = UIImage(data: data) else { continue }
                    avatars[who] = image
                }
            }
        }
    }

    // MARK: Search (case list filter + bag tag lookup, loadBaggageSearch)

    func searchChanged() {
        searchTask?.cancel()
        let bagTag = lbsNormalizeTag(search)
        guard lbsMatch(bagTag, "^[A-Z0-9]{2}\\d{6}$", []) else {
            baggageSearch = nil
            return
        }
        baggageSearch = LBSBaggageSearch(bagTag: bagTag, loading: true)
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                let data = try await readJSON("/test-baggage/" + lbsEncode(bagTag), fallback: "Baggage lookup failed")
                guard !Task.isCancelled, baggageSearch?.bagTag == bagTag else { return }
                baggageSearch = LBSBaggageSearch(bagTag: bagTag, found: (data["found"] as? Bool) == true, record: data["record"] as? LBSRow)
            } catch {
                guard !Task.isCancelled, baggageSearch?.bagTag == bagTag else { return }
                baggageSearch = LBSBaggageSearch(bagTag: bagTag, error: error.localizedDescription)
            }
        }
    }

    // MARK: A bag from Baggage (cbs.html?bag=…)

    /// Opens the case of a bag that Baggage found to be there already: an open case first, then its
    /// Rush Bag case, then a closed one. Without a case the search shows the bag.
    func openBag(_ value: String) async {
        let tag = lbsNormalizeTag(value)
        guard lbsMatch(tag, "^[A-Z0-9]{2}\\d{6}$", []) else { return }
        notice = "Looking for \(tag)..."
        func same(_ value: Any?) -> Bool {
            lbsText(value).components(separatedBy: CharacterSet(charactersIn: "/,;")).contains { lbsNormalizedRushTag($0) == tag }
        }
        // Without a view the server sends open and closed cases.
        async let bagData = try? readJSON("/cbs-unresolved-baggage", fallback: "")
        async let caseData = try? readJSON("/cbs-cases", fallback: "")
        async let rushData = try? readJSON("/cbs-worldtracer-cases", fallback: "")
        let (bags, cases, rush) = await (bagData, caseData, rushData)
        guard notice == "Looking for \(tag)..." else { return } // something else was opened meanwhile
        let own = lbsDicts(bags?["rows"]).filter { row in
            same(row["bagTag"]) || same(row["rushTagNumber"]) || lbsDicts(row["exchangeHistory"]).contains { same($0["oldTag"]) }
        }.sorted { LBSDate.millis(lbsText($0["createdAt"])) > LBSDate.millis(lbsText($1["createdAt"])) }
        let filed = lbsDicts(cases?["rows"]).filter { same($0["bagTag"]) }
            .sorted { LBSDate.millis(lbsFirst($0, "submittedAt", "submitDate")) > LBSDate.millis(lbsFirst($1, "submittedAt", "submitDate")) }
        let found = "\(tag) is already in LBS."
        if let row = own.first(where: { !Self.archived($0) && !Self.rushed($0) }) {
            await open(row, closed: false, notice: found)
        } else if let row = filed.first(where: { !lbsIsClosedCase($0) }) {
            await openPassenger(row, tag: tag, notice: found)
        } else if lbsDicts(rush?["rows"]).contains(where: { same($0["originalTagNumber"]) || same($0["rushTagNumber"]) }) {
            openTool(.rush)
            rushTag = tag
            notice = found
        } else if let row = own.first(where: { Self.archived($0) }) {
            await open(row, closed: true, notice: found)
        } else if let row = filed.first {
            await openPassenger(row, tag: tag, notice: found)
        } else {
            show(.open)
            select(.passenger)
            search = tag
            notice = found
        }
    }

    /// The same rules as onHandCases: these rows are under Closed Case …
    private static func archived(_ row: LBSRow) -> Bool {
        lbsHas(row["resolvedAt"]) && archivedResolutions.contains(lbsText(row["resolution"]).lowercased())
    }

    /// … and these are only in Rush Bag.
    private static func rushed(_ row: LBSRow) -> Bool {
        !lbsHas(row["resolvedAt"]) && lbsIsNotLoadBag(row) && lbsHas(row["rushTagNumber"])
    }

    private func open(_ row: LBSRow, closed: Bool, notice text: String) async {
        let target: LBSGroup = lbsIsNotLoadBag(row) ? .bagRoom : .onHand
        await go(closed ? .closed : .open, target, month: LBSDate.monthKey(lbsText(row["resolvedAt"])), search: lbsText(row["bagTag"]), notice: text)
        if let item = onHandCases(target).first { expanded.insert(item.key) }
    }

    private func openPassenger(_ row: LBSRow, tag: String, notice text: String) async {
        let closed = lbsIsClosedCase(row)
        caseType = LBSCaseType.of(row)
        let query = lbsRowSearchText(row).contains(tag.lowercased()) ? tag : lbsText(row["bagTag"])
        await go(closed ? .closed : .open, .passenger, month: LBSDate.monthKey(closedCaseDate(row)), search: query, notice: text)
        expanded.insert("row-\(lbsText(row["rowNumber"]))")
    }

    private func go(_ next: LBSSection, _ target: LBSGroup, month: String, search text: String, notice message: String) async {
        tool = nil
        section = next
        group = target
        passengerRows = []
        unresolvedRows = []
        unresolvedLoaded = false
        passengerLoad = .loading("Loading cases...")
        unresolvedLoad = .loading("Loading cases...")
        pages = [:]
        if next == .closed {
            closedMonthChosen = true
            closedMonth = month
        }
        search = text
        notice = message
        await load(force: false, silent: false)
    }

    // MARK: Writes

    /// A write the page sends: the "Submitting" dialog stays up until the answer arrives.
    // MARK: Progress of the open case

    /// The case opened last that is in the list on screen.
    var openCase: LBSOpenCase? {
        guard tool == nil || tool == .shipment else { return nil }
        for key in openOrder.reversed() where expanded.contains(key) {
            if tool == .shipment || group == .passenger {
                let rows = tool == .shipment ? shipments.filter { !$0.onHand }.map { $0.row } : passengerRows.filter { LBSCaseType.of($0) == caseType }
                if let row = rows.first(where: { "row-" + lbsText($0["rowNumber"]) == key }) { return .passenger(row) }
            } else if let item = onHandCases(group).first(where: { $0.key == key }) {
                return .onHand(item)
            }
        }
        return nil
    }

    var chatCase: LBSOpenCase? { chatKey == nil ? nil : openCase.flatMap { $0.key == chatKey ? $0 : nil } }

    func progress(_ open: LBSOpenCase) -> LBSOpenProgress {
        switch open {
        case .passenger(let row):
            let progress = lbsPassengerProgress(row, name: { name($0) })
            return LBSOpenProgress(tag: lbsDisplayBagTag(row), lastUpdate: lbsText(row["source"]) == "wrongBaggage" ? nil : progress.lastUpdate,
                                   chips: progress.chips)
        case .onHand(let item):
            return LBSOpenProgress(tag: lbsText(item.row["bagTag"]), lastUpdate: nil, chips: lbsOnHandProgress(item.active ?? item.row, name: { name($0) }))
        }
    }

    // MARK: Photos of a case (cbsCasePhotos.js)

    func loadPhotos(_ place: LBSPhotoCase) async {
        do {
            let rows = place.rows.map { lbsEncode($0) }.joined(separator: ","), saves = photoSaves
            let response = try await NativeAPI.request("/cbs-case-photos?kind=\(place.kind)&rows=\(rows)").check("Photos could not load.")
            let list = lbsDicts(response.object["photos"]).filter { (lbsText($0["place"]) == "record") != place.chat }.map { LBSPhoto(id: lbsText($0["id"]), at: lbsText($0["at"]), by: lbsText($0["by"])) }
            if saves != photoSaves { await loadPhotos(place); return }
            photos[place.key] = list
            photoFailed.remove(place.key)
            for photo in list where photoThumbs[photo.id] == nil {
                if Task.isCancelled { return }
                guard let data = try? await photoData(photo.id) else { continue }
                photoThumbs[photo.id] = await LBSPhotoFile.thumbnail(data)
            }
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            // Leaving the case while it loads is not a failure.
            if !Task.isCancelled { photoFailed.insert(place.key) }
        }
    }

    func photoData(_ id: String) async throws -> Data {
        if let kept = photoFiles.object(forKey: id as NSString) { return kept as Data }
        let data = try await NativeAPI.request("/cbs-case-photos/" + lbsEncode(id)).check("The photo could not load.").body
        photoFiles.setObject(data as NSData, forKey: id as NSString)
        return data
    }

    /// The photos show at once and go to the server one at a time. One that fails stays, to be sent again or removed.
    func addPhotos(_ place: LBSPhotoCase, count: Int, _ load: @escaping (Int) async -> UIImage?) {
        guard count > 0 else { return }
        let drafts = (0..<count).map { _ in LBSPhotoDraft() }
        photoDrafts[place.key, default: []] += drafts
        Task {
            var unread = 0
            for (index, draft) in drafts.enumerated() {
                if let image = await load(index), let jpeg = await LBSPhotoFile.jpeg(image) {
                    let thumb = await LBSPhotoFile.thumbnail(jpeg)
                    editDraft(place, draft.id) { $0.jpeg = jpeg; $0.thumb = thumb }
                    chatJump += 1
                } else {
                    removeDraft(place, draft.id)
                    unread += 1
                }
            }
            if unread > 0 { alert = LBSAlert(message: unread == 1 ? "A photo could not be read." : "\(unread) photos could not be read.") }
            await sendPhotos(place)
        }
    }

    func retryPhoto(_ place: LBSPhotoCase, _ id: UUID) {
        editDraft(place, id) { $0.failed = false }
        Task { await sendPhotos(place) }
    }

    func removeDraft(_ place: LBSPhotoCase, _ id: UUID) { photoDrafts[place.key]?.removeAll { $0.id == id } }

    private func editDraft(_ place: LBSPhotoCase, _ id: UUID, _ change: (inout LBSPhotoDraft) -> Void) {
        guard let index = photoDrafts[place.key]?.firstIndex(where: { $0.id == id }) else { return }
        change(&photoDrafts[place.key]![index])
    }

    private func sendPhotos(_ place: LBSPhotoCase) async {
        guard photoSending.insert(place.key).inserted else { return }
        defer {
            photoSending.remove(place.key)
            if place.chat { refreshChat(photos: true) }
        }
        var failure: Error?
        while let draft = photoDrafts[place.key]?.first(where: { !$0.failed && $0.jpeg != nil }), let jpeg = draft.jpeg {
            do {
                let updatedBy = await lbsCurrentUpdater()
                guard !updatedBy.isEmpty else {
                    throw NativeAPI.Failure.message("Your signed-in account could not be identified. Refresh the page and try again.")
                }
                let body: [String: Any] = ["kind": place.kind, "rowNumber": place.row, "place": place.chat ? "chat" : "record",
                                           "photo": jpeg.base64EncodedString(), "updatedBy": updatedBy]
                let response = try await NativeAPI.request("/cbs-case-photos", method: "POST", json: body).check("The photo could not be saved.")
                guard let saved = response.object["photo"] as? LBSRow else { throw NativeAPI.Failure.message("The photo could not be saved.") }
                let photo = LBSPhoto(id: lbsText(saved["id"]), at: lbsText(saved["at"]), by: lbsText(saved["by"]))
                photoFiles.setObject(jpeg as NSData, forKey: photo.id as NSString)
                photoThumbs[photo.id] = draft.thumb
                photoSaves += 1
                if !(photos[place.key] ?? []).contains(where: { $0.id == photo.id }) { photos[place.key, default: []].append(photo) }
                removeDraft(place, draft.id)
            } catch {
                editDraft(place, draft.id) { $0.failed = true }
                failure = error
            }
        }
        if let failure = failure { fail(failure) }
    }

    func askDeletePhoto(_ photo: LBSPhoto, _ place: LBSPhotoCase) {
        confirm = LBSConfirm(message: "Delete this photo?") { [weak self] in
            guard let self = self else { return }
            Task { do { try await self.deletePhoto(photo, place) } catch { self.fail(error) } }
        }
    }

    func deletePhoto(_ photo: LBSPhoto, _ place: LBSPhotoCase) async throws {
        try await NativeAPI.request("/cbs-case-photos/\(lbsEncode(photo.id))/delete", method: "POST", json: [String: Any]()).check("The photo could not be deleted.")
        photos[place.key]?.removeAll { $0.id == photo.id }
        photoThumbs[photo.id] = nil
        photoFiles.removeObject(forKey: photo.id as NSString)
    }

    private func post(_ path: String, _ body: Any?, fallback: String) async throws -> LBSRow {
        writing += 1
        defer { writing -= 1 }
        let response = try await NativeAPI.request(path, method: "POST", json: body)
        guard let data = response.json as? LBSRow else {
            throw NativeAPI.Failure.message("API returned non-JSON (\(response.status)). Please check API base: \(NativeAPI.host)")
        }
        guard response.ok else { throw NativeAPI.Failure.message(lbsHas(data["error"]) ? lbsText(data["error"]) : fallback) }
        await checkRevision(announce: false)
        return data
    }

    private func fail(_ error: Error) {
        if case NativeAPI.Failure.signedOut = error { onSignedOut?(); return }
        alert = LBSAlert(message: error.localizedDescription)
    }

    /// updateCase: POST /cbs-cases/:row/update (or /wrong-baggage-submissions/:row/update).
    private func updateCase(_ rowNumber: String, _ payload: [String: Any], source: String = "pir", formKey: String? = nil) async -> Bool {
        let endpoint = source == "wrongBaggage" ? "/wrong-baggage-submissions/\(lbsEncode(rowNumber))/update" : "/cbs-cases/\(lbsEncode(rowNumber))/update"
        do {
            let data = try await post(endpoint, payload, fallback: "Update failed")
            if lbsHas(data["emailError"]) { alert = LBSAlert(message: "Case updated, but the passenger email failed: \(lbsText(data["emailError"]))") }
            if lbsHas(data["emailHistoryError"]) { alert = LBSAlert(message: lbsText(data["emailHistoryError"])) }
            expanded.insert("row-\(rowNumber)")
            let type = lbsText(payload["type"])
            if source == "pir", ["upcoming_rush", "upcoming_rush_delete"].contains(type), let record = data["record"] as? LBSRow {
                passengerRows = passengerRows.map { lbsText($0["rowNumber"]) == rowNumber ? record : $0 }
                if tool == .shipment { await loadShipments(silent: true) }
                var status = (data["followUpPending"] as? Bool) == true ? "Saved. On-hand matching or Discord notification is still processing."
                    : (lbsHas(data["email"]) && lbsText(data["email"]) != "false" ? "Saved. ETA email sent to the passenger." : "Saved.")
                if lbsHas(data["emailError"]) { status = "Saved, but the ETA email failed: " + lbsText(data["emailError"]) }
                if lbsHas(data["onHandMatchError"]) || lbsHas(data["discordError"]) {
                    status = "Saved, but a follow-up failed: " + [lbsText(data["onHandMatchError"]), lbsText(data["discordError"])].filter { !$0.isEmpty }.joined(separator: "; ")
                }
                if let key = formKey {
                    var cleared = LBSForm(mode: "upcoming_rush")
                    cleared.status = status
                    forms[key] = cleared
                }
                return true
            }
            if let key = formKey { forms[key] = nil }
            await loadCases()
            await loadUnresolved()
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// The passenger Current Stage form (and the wrong-bag / reopen forms).
    func submitStage(row: LBSRow, key: String, form: LBSForm, fields: [LBSField], type submitType: String?, validate: Bool) {
        guard !busyForms.contains(key) else { return }
        var (payload, error) = lbsPayload(fields, form, validate: validate)
        if let error = error { alert = LBSAlert(message: error); return }
        busyForms.insert(key)
        Task {
            defer { busyForms.remove(key) }
            if let submitType = submitType { payload["type"] = submitType }
            if let tag = payload["rushTagNumber"] as? String, !tag.isEmpty { payload["rushTagNumber"] = lbsRushTag(tag) }
            if lbsText(payload["type"]).isEmpty { payload["type"] = form.mode }
            if ["record-pnr", "record-tkt"].contains(lbsText(payload["type"])), let recordType = payload["recordType"] as? String, !recordType.isEmpty {
                payload["type"] = recordType == "tkt" ? "record-tkt" : "record-pnr"
            }
            payload["recordType"] = nil
            let updatedBy = await lbsCurrentUpdater()
            guard !updatedBy.isEmpty else {
                alert = LBSAlert(message: "Your signed-in account could not be identified. Refresh the page and try again.")
                return
            }
            payload["updatedBy"] = updatedBy
            if lbsText(payload["type"]) == "email" && lbsText(payload["emailAction"]) == "sent_open_bag_authorization_to_pvg" {
                guard let data = form.fileData else {
                    alert = LBSAlert(message: "Please attach the signed Letter of Authorization file.")
                    return
                }
                payload["authorizationFile"] = nil
                payload["attachments"] = [["filename": form.fileName, "mimeType": form.fileType.isEmpty ? "application/octet-stream" : form.fileType,
                                           "contentBase64": data.base64EncodedString(), "attachmentType": "letterOfAuthorization"]]
            }
            _ = await updateCase(lbsText(row["rowNumber"]), payload, source: lbsText(row["source"]) == "wrongBaggage" ? "wrongBaggage" : "pir", formKey: key)
        }
    }

    /// The On-hand / Bag Room Resolution form: POST /cbs-unresolved-baggage/:row/update.
    func submitOnHand(rowNumber: String, key: String, form: LBSForm, fields: [LBSField]) {
        guard !busyForms.contains(key) else { return }
        var (payload, error) = lbsPayload([LBSField(name: "action", kind: .hidden(form.mode))] + fields, form, validate: true)
        if let error = error { alert = LBSAlert(message: error); return }
        if lbsText(payload["action"]) == "record" { payload["action"] = lbsText(payload["recordType"]) == "tkt" ? "record-tkt" : "record-pnr" }
        payload["recordType"] = nil
        let run = { [weak self] in
            guard let self = self else { return }
            self.busyForms.insert(key)
            Task {
                defer { self.busyForms.remove(key) }
                let updatedBy = await lbsCurrentUpdater()
                guard !updatedBy.isEmpty else {
                    self.alert = LBSAlert(message: "Your signed-in account could not be identified. Refresh the page and try again.")
                    return
                }
                payload["updatedBy"] = updatedBy
                if lbsText(payload["action"]) == "on-hand-rush" {
                    payload["flightRows"] = form.flights.map { ["flightDate": $0.date, "flightNumber": $0.number, "from": $0.from, "to": $0.to] }
                }
                do {
                    let data = try await self.post("/cbs-unresolved-baggage/\(lbsEncode(rowNumber))/update", payload, fallback: "On-hand baggage update failed")
                    self.forms[key] = nil
                    await self.loadUnresolved()
                    if lbsHas(data["linkedAhl"]) && lbsText(data["linkedAhl"]) != "false" { await self.loadCases() }
                } catch {
                    self.fail(error)
                }
            }
        }
        if lbsText(payload["action"]) == "close-for-shipping" {
            confirm = LBSConfirm(message: "Close this On-hand case for shipping?\n\nA new AHL passenger case will be created and the WorldTracer # cleared. Create a new WorldTracer file for it afterwards.", action: run)
        } else {
            run()
        }
    }

    /// The comment shows in the chat at once and goes to the server behind it, one at a time and in order.
    func addComment(kind: String, id: String) {
        let key = "\(kind):\(id)"
        let text = lbsTrim(composers[key]?.text ?? "")
        guard !text.isEmpty else { return }
        composers[key] = LBSComposer()
        commentDrafts[key, default: []].append(LBSCommentDraft(text: text))
        chatJump += 1
        Task { await sendComments(kind: kind, id: id) }
    }

    func retryComment(kind: String, id: String, _ draft: UUID) {
        editComment("\(kind):\(id)", draft) { $0.failed = false }
        Task { await sendComments(kind: kind, id: id) }
    }

    func removeComment(kind: String, id: String, _ draft: UUID) { commentDrafts["\(kind):\(id)"]?.removeAll { $0.id == draft } }

    private func editComment(_ key: String, _ id: UUID, _ change: (inout LBSCommentDraft) -> Void) {
        guard let index = commentDrafts[key]?.firstIndex(where: { $0.id == id }) else { return }
        change(&commentDrafts[key]![index])
    }

    private func sendComments(kind: String, id: String) async {
        let key = "\(kind):\(id)", passenger = kind == "passenger"
        guard commentSending.insert(key).inserted else { return }
        defer {
            commentSending.remove(key)
            refreshChat(rows: true)
        }
        while let draft = commentDrafts[key]?.first(where: { !$0.failed }) {
            do {
                let updatedBy = await lbsCurrentUpdater()
                guard !updatedBy.isEmpty else {
                    throw NativeAPI.Failure.message("Your signed-in account could not be identified. Refresh the page and try again.")
                }
                // Not through post(): that covers the chat with the "Submitting" dialog.
                let path = (passenger ? "/cbs-cases/" : "/cbs-unresolved-baggage/") + lbsEncode(id) + "/update"
                let body = [(passenger ? "type" : "action"): "comment", "comment": draft.text, "updatedBy": updatedBy]
                let response = try await NativeAPI.request(path, method: "POST", json: body).check("Comment save failed")
                commentSaves += 1
                if !showSaved(response.object["record"] as? LBSRow, passenger: passenger, id: id) {
                    if passenger || tool == .shipment { await loadCases(silent: true, records: false) } else { await loadUnresolved(silent: true, records: false) }
                }
                removeComment(kind: kind, id: id, draft.id)
            } catch {
                editComment(key, draft.id) { $0.failed = true }
                fail(error)
            }
        }
    }

    /// Puts a saved case into the list on screen; false when it is not there.
    private func showSaved(_ record: LBSRow?, passenger: Bool, id: String) -> Bool {
        guard let record = record, tool != .shipment else { return false }
        let same: (LBSRow) -> Bool = { lbsText($0["rowNumber"]) == id && lbsText($0["source"]) != "wrongBaggage" }
        if passenger {
            guard let index = passengerRows.firstIndex(where: same) else { return false }
            passengerRows[index].merge(record) { _, new in new }
        } else {
            guard let index = unresolvedRows.firstIndex(where: same) else { return false }
            unresolvedRows[index].merge(record) { _, new in new }
        }
        return true
    }

    // MARK: Live chat

    /// While the chat is open: /cbs-live-stream names every case that changes, so what others send shows at once.
    func followChat() async {
        await identify()
        while !Task.isCancelled {
            do {
                guard let url = URL(string: NativeAPI.host + "/cbs-live-stream") else { return }
                var headers = ["Accept": "text/event-stream", "Cache-Control": "no-cache",
                               "Authorization": "Bearer " + (try await NativeAuth.shared.token())]
                if let scope = NativeAuth.shared.scope { headers["X-Workspace-Account"] = scope }
                let (stream, response) = try await MUFCDevice.shared.stream(url: url, headers: headers)
                if response.statusCode == 200 {
                    refreshChat(rows: true, photos: true) // what came while it was not connected
                    var event = ""
                    for try await line in stream.lines {
                        if Task.isCancelled { return }
                        if line.hasPrefix("event:") {
                            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:"), event == "refresh" {
                            event = ""
                            let object = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any]
                            chatChanged(object?["path"] as? String ?? "")
                        }
                    }
                }
            } catch {
                if Task.isCancelled { return }
            }
            // No live connection: ask for changes until it is back.
            await checkRevision(announce: true)
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    private func chatChanged(_ path: String) {
        guard let place = chatCase?.chatPhotos else { return }
        if path.hasPrefix("/cbs-case-photos") { refreshChat(photos: true); return }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1, ["cbs-cases", "cbs-unresolved-baggage", "wrong-baggage-submissions"].contains(parts[0]),
              place.rows.contains(parts[1]) else { return }
        refreshChat(rows: true)
    }

    /// One read at a time; a change that comes during a read is read after it.
    private func refreshChat(rows: Bool = false, photos: Bool = false) {
        guard chatKey != nil else { return }
        chatWantsRows = chatWantsRows || rows
        chatWantsPhotos = chatWantsPhotos || photos
        guard !chatReading else { return }
        chatReading = true
        Task {
            defer { chatReading = false }
            try? await Task.sleep(nanoseconds: 80_000_000)
            while chatWantsRows || chatWantsPhotos {
                let rows = chatWantsRows, photos = chatWantsPhotos
                chatWantsRows = false
                chatWantsPhotos = false
                // While something is being sent it would show twice; the end of sending reads again.
                if rows, commentSending.isEmpty {
                    if group == .passenger || tool == .shipment { await loadCases(silent: true, records: false) } else { await loadUnresolved(silent: true, records: false) }
                }
                if photos, let place = chatCase?.chatPhotos, !photoSending.contains(place.key) { await loadPhotos(place) }
            }
        }
    }

    /// The same sign-in name, or the same full name when older comments spell the person differently. Never the nickname.
    func isMine(_ who: String) -> Bool {
        guard !me.isEmpty, !who.isEmpty else { return false }
        func plain(_ text: String) -> String { lbsReplace(lbsUpdaterName(text), "[._\\s-]+", " ", []).lowercased() }
        if plain(who) == plain(me) { return true }
        guard let mine = fullNames[me], !mine.isEmpty else { return false }
        return (fullNames[who] ?? fullNames[lbsUpdaterName(who)]) == mine
    }

    func deleteComment(_ target: LBSCommentDelete) {
        confirm = LBSConfirm(message: "Delete this comment?\n\n\(target.comment)") { [weak self] in
            guard let self = self else { return }
            Task {
                let path = target.onHand ? "/cbs-unresolved-baggage/\(lbsEncode(target.caseId))/comments/delete"
                    : "/cbs-cases/\(lbsEncode(target.caseId))/comments/delete"
                do {
                    _ = try await self.post(path, ["at": target.at, "comment": target.comment], fallback: "Comment delete failed")
                    if target.onHand { await self.loadUnresolved() } else { await self.loadCases() }
                } catch {
                    self.fail(error)
                }
            }
        }
    }

    func link(onHand: String, caseId: String) {
        Task {
            let updatedBy = await lbsCurrentUpdater()
            do {
                _ = try await post("/cbs-cases/\(lbsEncode(caseId))/link-on-hand", ["onHandId": onHand, "updatedBy": updatedBy], fallback: "On-hand link failed")
                await loadCases()
                await loadUnresolved()
            } catch {
                fail(error)
            }
        }
    }

    func sendNotice() {
        let count = todayBagRoomTags
        confirm = LBSConfirm(message: "Send the MU586 unload notice email with today's \(count) baggage tags?") { [weak self] in
            guard let self = self else { return }
            Task {
                self.noticeBusy = true
                self.noticeError = false
                self.noticeStatus = "Sending..."
                defer { self.noticeBusy = false }
                do {
                    let data = try await self.post("/cbs-bag-room-unload-notice", [String: Any](), fallback: "Email send failed")
                    self.bagRoomNoticeSent = true
                    self.noticeStatus = "Sent (\(lbsText(data["count"])) bags)"
                } catch {
                    if case NativeAPI.Failure.signedOut = error { self.onSignedOut?(); return }
                    self.noticeError = true
                    self.noticeStatus = error.localizedDescription
                }
            }
        }
    }

    func createCase(_ bagTag: String) {
        Task {
            do {
                _ = try await post("/cbs-cases/from-baggage/\(lbsEncode(bagTag))", nil, fallback: "Create case failed")
                baggageSearch = nil
                search = ""
                await loadCases()
            } catch {
                fail(error)
            }
        }
    }

    func editPassenger(_ row: LBSRow) {
        passengerEdit = LBSPassengerEdit(rowNumber: lbsText(row["rowNumber"]), passengerName: lbsText(row["passengerName"]),
                                         email: lbsText(row["email"]), phone: lbsFirst(row, "phoneNumber", "phone"),
                                         ticketNumber: lbsText(row["ticketNumber"]))
    }

    func savePassengerEdit() {
        guard var edit = passengerEdit, !edit.busy else { return }
        if lbsTrim(edit.passengerName).isEmpty || lbsTrim(edit.email).isEmpty || lbsTrim(edit.phone).isEmpty {
            edit.error = "Please fill out Passenger Name, Email and Phone."
            passengerEdit = edit
            return
        }
        if !lbsMatch(edit.email, "^[^@\\s]+@[^@\\s]+$", []) {
            edit.error = "Please enter an email address."
            passengerEdit = edit
            return
        }
        edit.busy = true
        edit.error = ""
        passengerEdit = edit
        Task {
            let updatedBy = await lbsCurrentUpdater()
            do {
                _ = try await post("/cbs-cases/\(lbsEncode(edit.rowNumber))/update",
                                   ["passengerName": edit.passengerName, "email": edit.email, "phone": edit.phone, "ticketNumber": edit.ticketNumber,
                                    "type": "passenger", "updatedBy": updatedBy], fallback: "Save failed")
                passengerEdit = nil
                await loadCases()
            } catch NativeAPI.Failure.signedOut {
                onSignedOut?()
            } catch {
                passengerEdit?.busy = false
                passengerEdit?.error = error.localizedDescription
            }
        }
    }

    func editDelivery(_ row: LBSRow) {
        let record = lbsMerged(row)
        deliveryEdit = LBSDeliveryEdit(rowNumber: lbsText(row["rowNumber"]), method: lbsText(record["deliveryPreference"]),
                                       permanentAddress: lbsText(record["permanentAddress"]), temporaryAddress: lbsText(record["temporaryAddress"]),
                                       validUntil: lbsText(record["temporaryAddressValidUntil"]))
    }

    func saveDeliveryEdit() {
        guard var edit = deliveryEdit, !edit.busy else { return }
        edit.error = edit.problem ?? ""
        edit.busy = edit.error.isEmpty
        deliveryEdit = edit
        guard edit.busy else { return }
        Task {
            var body = edit.body
            body["updatedBy"] = await lbsCurrentUpdater()
            do {
                _ = try await post("/cbs-cases/\(lbsEncode(edit.rowNumber))/update", body, fallback: "Save failed")
                deliveryEdit = nil
                await loadCases()
            } catch NativeAPI.Failure.signedOut {
                onSignedOut?()
            } catch {
                deliveryEdit?.busy = false
                deliveryEdit?.error = error.localizedDescription
            }
        }
    }

    /// Email preview: GET /cbs-email-preview.
    func openPreview(kind: String, row: String, title: String, text: String) {
        preview = LBSPreview(title: lbsEmailDisplayTitle(title))
        Task {
            let query = "kind=\(kind == "onhand" ? "onhand" : "passenger")&row=\(lbsEncode(row))&title=\(lbsEncode(title))&text=\(lbsEncode(text))"
            do {
                let response = try await NativeAPI.request("/cbs-email-preview?" + query)
                let data = response.json as? LBSRow ?? [:]
                guard response.ok, lbsHas(data["html"]) else {
                    throw NativeAPI.Failure.message(lbsHas(data["error"]) ? lbsText(data["error"]) : "Preview unavailable.")
                }
                preview?.subject = lbsText(data["subject"])
                preview?.html = lbsText(data["html"])
            } catch {
                preview?.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Look (cbs.html + cbs-report.css + the app's mufc-lbs rules at 390 px)

enum LBSStyle {
    static func arial(_ size: CGFloat) -> Font { .custom("Arial-BoldMT", fixedSize: size) }
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static let ink = Color.css(0x0f1f44)
    static let blue = Color.css(0x1d5fb4)
    static let muted = Color.css(0x526e93)
    static let purpleInk = Color.css(0x1e1b4b)
    static let purple = LinearGradient(colors: [Color.css(0x7c3aed), Color.css(0x5b21b6)], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func icon(_ name: String) -> URL? { URL(string: AppScope.site + "/assets/cbs-icons/" + name + ".webp") }
}

struct LBSArt: View {
    let name: String
    var size: CGFloat

    var body: some View {
        Group {
            // A capital letter: a picture in the app itself (AUTH). The icons of LBS are on the site.
            if name.first?.isUppercase == true {
                Image(name).resizable().scaledToFit()
            } else {
                // Cached (SchedImages), so the icons of the row are there at once.
                SchedImage(url: LBSStyle.icon(name))
            }
        }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct LBSPanel<Content: View>: View {
    var padding: CGFloat = 16
    var radius: CGFloat = 20
    var border: Color = .css(0xe6ecf7)
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white)
                .shadow(color: Color.css(0x3a5a9a, 0.08), radius: 8, x: 0, y: 6))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border))
    }
}

private struct LBSCopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        let value = lbsTrim(text)
        if !value.isEmpty && value != "-" {
            Button {
                UIPasteboard.general.string = value
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "square.on.square")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(copied ? .css(0x12b76a) : .css(0x7f9ccb))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy " + value)
        }
    }
}

struct LBSPurpleButton: View {
    let title: String
    var icon: String?
    var size: CGFloat = 14
    var height: CGFloat = 44
    var fill = false
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) } else if let icon = icon { Image(systemName: icon).font(.system(size: size - 1, weight: .bold)) }
                Text(title).font(LBSStyle.arial(size))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 18)
            .frame(maxWidth: fill ? .infinity : nil)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LBSStyle.purple)
                .shadow(color: Color.css(0x5b21b6, 0.26), radius: 8, x: 0, y: 7))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy ? 0.7 : 1)
    }
}

private struct LBSFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(bounds.width, subviews).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
}

// MARK: - Page

/// One place in the row of sections.
private struct LBSChannel: Identifiable {
    let title: String
    let short: String
    let art: String
    var section: LBSSection = .open
    var tool: LBSTool?
    var id: String { title }

    /// In the order, and with the names, that the row shows: the first four, the others behind the grid.
    static let shown = 4
    static let all = [
        LBSChannel(title: "Open Case", short: "Open", art: "open-cases-tab"),
        LBSChannel(title: "Rush Bag", short: "Rush", art: "worldtracer-tab", tool: .rush),
        LBSChannel(title: "Shipment", short: "Shipment", art: "shipment-tab", tool: .shipment),
        LBSChannel(title: "Closed Case", short: "Close", art: "closed-cases-tab", section: .closed),
        LBSChannel(title: "Add Baggage", short: "Add Bag", art: "add-baggage-tab", tool: .add),
        LBSChannel(title: "Missing Bag Report", short: "Miss Bag", art: "missing-report-alert", tool: .missing),
        LBSChannel(title: "Email", short: "Email", art: "email-tab", tool: .email),
        LBSChannel(title: "Baggage Chart", short: "Chart", art: "baggage-chart-tab", tool: .chart)
    ]
}

/// True beside the progress bar of a case, where the cards are narrower.
private struct LBSCompactKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var lbsCompact: Bool {
        get { self[LBSCompactKey.self] }
        set { self[LBSCompactKey.self] = newValue }
    }
}

/// Lake Baggage System, native (no web version; Logout removed 2026-12-21).
struct NativeLBSView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = LBSModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The cases that were open at the last change.
    @State private var openCases = Set<String>()
    /// The case just opened while another one above it closed.
    @State private var scrollTo: String?
    @State private var openedBag = false
    /// The height beside an open case, without the keyboard.
    @State private var sideRoom: CGFloat = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color.css(0xeef4ff), Color.css(0xe3ecfb)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 0) {
                    header
                    ChannelRow(channels: channels, theme: .light, first: LBSChannel.shown)
                    let open = model.openCase
                    let progress = open.map { model.progress($0) }
                    ZStack(alignment: .topLeading) {
                        HStack(alignment: .top, spacing: 0) {
                            if let progress = progress {
                                side(progress)
                                    .contentShape(Rectangle())
                                    .simultaneousGesture(pullOut)
                                    .transition(.move(edge: .leading).combined(with: .opacity))
                            }
                            page(inCase: open != nil)
                        }
                        .accessibilityHidden(progress != nil && model.progressOpen)
                        if let open = open, let progress = progress, model.progressOpen {
                            Color.css(0xdbe6f7, 0.72).ignoresSafeArea()
                                .onTapGesture { showProgress(false) }
                                .accessibilityHidden(true)
                                .transition(.opacity)
                            LBSProgressPanel(model: model, open: open, progress: progress) { showProgress(false) }
                                .padding(EdgeInsets(top: 12, leading: 12, bottom: Self.tabs, trailing: 12))
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                    }
                    // Above the keyboard or the update panel the side bar is longer than the room: it goes
                    // on behind them, and does not push the panel (or the chat's bar) under the keys.
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    if let open = open, model.updating {
                        LBSCaseBar(model: model, open: open, chat: false, room: proxy.size.height * 0.6) { showUpdate(false) }
                            .id(open.key)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .accessibilityHidden(model.chatCase != nil)
                if let open = model.chatCase {
                    LBSChatPage(model: model, open: open, room: proxy.size.height * 0.6) { showChat(nil) }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .transition(.move(edge: .trailing))
                }
                if model.writing > 0 { submitting }
            }
            .simultaneousGesture(swipe)
        }
        .environment(\.colorScheme, .light)
        .onAppear {
            model.onSignedOut = { nav.nativeSignedOutLocally() }
            model.start()
            // Flight Control's MISSING BAG tile opens the report (cbs.html?section=missing).
            if nav.nativeQuery["section"] == "missing" { model.openTool(.missing) }
            // Baggage opens the case of a bag that is already there (cbs.html?bag=…).
            if let bag = nav.nativeQuery["bag"], !openedBag {
                openedBag = true
                Task { await model.openBag(bag) }
            }
        }
        .onDisappear {
            model.stop()
            if hidesTabs { nav.pageHidesTabs = false }
        }
        // The chat and the update panel stand at the bottom in place of the tabs.
        .onChange(of: hidesTabs) { nav.pageHidesTabs = $0 }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.checkRevision(announce: true) } }
        }
        .onChange(of: model.expanded) { casesChanged($0) }
        .alert(item: $model.alert) { alert in Alert(title: Text(alert.message)) }
        .background(EmptyView().alert(item: $model.confirm) { confirm in
            Alert(title: Text(confirm.message), primaryButton: .default(Text("OK"), action: confirm.action), secondaryButton: .cancel())
        })
        .sheet(item: $model.preview) { _ in LBSPreviewSheet(model: model) }
        .background(EmptyView().sheet(item: $model.passengerEdit) { _ in LBSPassengerSheet(model: model) })
        .background(EmptyView().sheet(item: $model.deliveryEdit) { _ in LBSDeliverySheet(model: model) })
        .background(EmptyView().sheet(item: $model.bagEdit) { _ in LBSBaggageSheet(model: model) })
        .background(EmptyView().sheet(item: $model.rushSheet) { item in LBSRushSheet(model: model, row: item.row) })
    }

    private var hidesTabs: Bool { model.chatCase != nil || (model.updating && model.openCase != nil) }

    /// The room that the tab bar takes at the bottom.
    private static let tabs: CGFloat = 104

    /// At the left of an open case: its steps, and below them the chat and the updates.
    private func side(_ progress: LBSOpenProgress) -> some View {
        GeometryReader { proxy in
            let height = sideRoom > 0 ? sideRoom : proxy.size.height
            VStack(spacing: 10) {
                LBSProgressBar(progress: progress, room: height - 12 - Self.tabs - 2 * 58) { showProgress(true) }
                if let open = model.openCase {
                    Button { showChat(open.key) } label: {
                        Image("CaseChat").resizable().scaledToFit().foregroundColor(.white).frame(width: 32, height: 24)
                            .frame(width: 44, height: 48)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(LinearGradient(colors: [Color.css(0x2f74dc), Color.css(0x1a56a6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Comments")
                    if !open.stages.isEmpty {
                        Button { showUpdate(!model.updating) } label: {
                            Image(systemName: "square.grid.2x2.fill").font(.system(size: 22, weight: .semibold)).foregroundColor(LBSStyle.blue)
                                .frame(width: 44, height: 48)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xbfd7f6), lineWidth: 1.5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Update case")
                    }
                }
            }
            .padding(EdgeInsets(top: 12, leading: 7, bottom: 0, trailing: 0))
            .onAppear { sideRoom = proxy.size.height }
            // The keyboard and the update panel cover the lower part; the dots stay where they are.
            .onChange(of: proxy.size.height) { height in
                if height > sideRoom || !(model.updating || searchFocused) { sideRoom = height }
            }
        }
        .frame(width: 51)
    }

    /// Back to where they came from: the chat to the right (from the left edge), the progress of the case to the left.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { value in
            let dx = value.translation.width, dy = value.translation.height
            guard abs(dx) >= 60, abs(dy) <= abs(dx) * 0.6 else { return }
            if model.chatCase != nil {
                if dx > 0, value.startLocation.x < 40 { showChat(nil) }
            } else if dx < 0, model.progressOpen, model.openCase != nil {
                showProgress(false)
            }
        }
    }

    /// To the right from the progress bar, or the space below it: all steps. `swipe` closes them again.
    private var pullOut: some Gesture {
        DragGesture(minimumDistance: 15).onEnded { value in
            let dx = value.translation.width, dy = value.translation.height
            if dx >= 40, abs(dy) <= dx * 0.6 { showProgress(true) }
        }
    }

    /// LAKE at the top left: the first page of LBS, with every case closed.
    private func goHome() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        model.expanded = []
        model.search = ""
        model.pages = [:]
        model.group = .passenger
        model.caseType = .ahl
        searchFocused = false
        model.progressOpen = false
        model.updating = false
        model.show(.open)
        scrollTo = "top"
    }

    private func showChat(_ key: String?) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            model.progressOpen = false
            model.updating = false
            model.chatKey = key
        }
    }

    private func showProgress(_ open: Bool) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            model.progressOpen = open
            if open { model.updating = false }
        }
    }

    private func showUpdate(_ open: Bool) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { model.updating = open }
    }

    /// One case is open at a time, so that the bar at the side is always that of the case in sight.
    private func casesChanged(_ cases: Set<String>) {
        let new = cases.subtracting(openCases)
        if let latest = new.sorted().last, cases.count > 1 {
            model.expanded = [latest] // comes back here with only this one
            scrollTo = latest
            return
        }
        openCases = cases
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            model.openOrder = model.openOrder.filter { cases.contains($0) && !new.contains($0) } + new.sorted()
            model.progressOpen = false
            model.updating = false
            model.chatKey = nil
        }
    }

    /// `inCase`: a case is open, with its progress at the left.
    private func page(inCase: Bool) -> some View {
        ScrollViewReader { reader in
            scroll(inCase: inCase).onChange(of: scrollTo) { key in
                guard let key = key else { return }
                scrollTo = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo("case-" + key, anchor: .top) }
                }
            }
        }
    }

    private func scroll(inCase: Bool) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0).id("case-top")
                if !model.notice.isEmpty { noticeBar }
                if let tool = model.tool { LBSToolCard(model: model, tool: tool) } else { card(narrow: inCase) }
            }
            .padding(.leading, inCase ? 6 : 12)
            .padding(.trailing, inCase ? 10 : 12)
            .padding(.bottom, model.updating ? 24 : 110)
        }
        .scrollDismissesKeyboard(.interactively)
        .pullToRefresh { await model.refresh() }
        .environment(\.lbsCompact, inCase)
    }

    private var noticeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "suitcase.fill").font(.system(size: 14, weight: .semibold))
            Text(model.notice).font(LBSStyle.font(15, .bold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { model.notice = "" } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .foregroundColor(.css(0x17467c))
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0xdbe8fc)))
        .padding(.top, 12)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button(action: goHome) {
                Text("LAKE").font(LBSStyle.font(18, .black)).tracking(1.5).foregroundColor(.css(0x123662))
                    .frame(minWidth: 44, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("LAKE, back to Open Case")
            liveStatus.padding(.leading, 22)
            Spacer(minLength: 4)
            headerButton("arrow.triangle.2.circlepath", "Refresh") { Task { await model.refresh() } }
                .disabled(model.refreshing)
            // The account photo sits where Schedule, Briefing and Memo have it.
            AccountAvatarButton(nav: nav)
                .padding(.leading, 6)
                .padding(.trailing, 2)
        }
        .padding(.leading, 4)
        .frame(height: 60)
        .padding(.top, 4)
        .padding(.horizontal, 12)
    }

    private var liveStatus: some View {
        HStack(spacing: 8) {
            Circle().fill(model.liveReconnecting ? Color.css(0xf59e0b) : model.liveConnected ? Color.css(0x34c98a) : Color.css(0x9bb0cc)).frame(width: 8, height: 8)
            Text(model.liveText).font(LBSStyle.font(11, .heavy)).foregroundColor(LBSStyle.muted).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headerButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundColor(.css(0x345780))
                .frame(width: 37, height: 37).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func card(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NativeTitle(nav: nav) {
                Text(model.section == .closed ? "Closed Case" : "Open Case")
                    .font(LBSStyle.font(30, .heavy)).foregroundColor(LBSStyle.ink)
            }
            .padding(.bottom, 14)
            if model.section == .closed { monthMenu.padding(.bottom, 10) }
            searchBox
            HStack(spacing: narrow ? 5 : 8) {
                stat(.passenger, "AHL", "passenger", type: .ahl)
                stat(.passenger, "DPR", "passenger", type: .dpr)
                stat(.onHand, "OHL", "on-hand")
                stat(.bagRoom, "Unload", "bag-room")
            }
            .padding(.top, 16)
            groupHead.padding(.top, 8)
            list.padding(.top, 14)
        }
        .padding(EdgeInsets(top: 18, leading: narrow ? 10 : 14, bottom: 20, trailing: narrow ? 10 : 14))
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.88), Color.css(0xf3f7fe, 0.88)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.11), radius: 13, x: 0, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
        .padding(.top, 12)
    }

    private var searchBox: some View {
        HStack {
            TextField("Search case / bag tag...", text: $model.search)
                .font(LBSStyle.font(16)).foregroundColor(.css(0x142f59))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($searchFocused).submitLabel(.search)
                .onChange(of: model.search) { _ in model.searchChanged() }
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

    private var monthMenu: some View {
        let months = Self.months
        return Menu {
            ForEach(months, id: \.self) { month in Button(LBSDate.monthName(month)) { model.chooseMonth(month) } }
        } label: {
            HStack {
                Image(systemName: "calendar")
                Text(LBSDate.monthName(model.effectiveClosedMonth))
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(LBSStyle.font(15, .semibold)).foregroundColor(.css(0x142f59))
            .padding(.horizontal, 14).frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xcfdaea)))
        }
    }

    private static var months: [String] {
        (0..<24).compactMap { Calendar.current.date(byAdding: .month, value: -$0, to: Date()) }.map { LBSDate.monthKey($0) }
    }

    private func countText(_ group: LBSGroup, _ type: LBSCaseType?) -> String {
        guard let type = type else { return String(model.count(group)) }
        guard let count = model.count(type) else { return "…" }
        return String(count)
    }

    /// One line per label, so the four counts stay level.
    private func stat(_ group: LBSGroup, _ title: String, _ art: String, type: LBSCaseType? = nil) -> some View {
        let on = model.group == group && (type == nil || type == model.caseType)
        return Button { searchFocused = false; model.select(group, type) } label: {
            VStack(spacing: 6) {
                LBSArt(name: art, size: 38)
                Text(title).font(LBSStyle.arial(15)).lineLimit(1).minimumScaleFactor(0.7).frame(height: 17)
                Text(countText(group, type)).font(LBSStyle.arial(34)).lineLimit(1).minimumScaleFactor(0.5).frame(height: 34)
            }
            .foregroundColor(LBSStyle.ink)
            .padding(.vertical, 16).padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: on ? [Color.css(0xf3f8ff), Color.css(0xd9e8ff)] : [.white, Color.css(0xf2f6fd)], startPoint: .top, endPoint: .bottom))
                .shadow(color: on ? Color.css(0x2f79e6, 0.18) : Color.css(0x3a5a9a, 0.1), radius: 8, x: 0, y: 6))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Color.css(0x2f79e6) : Color.white.opacity(0.9), lineWidth: on ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var groupHead: some View {
        let titles: [LBSGroup: String] = [.passenger: model.caseType.rawValue, .onHand: "On-hand", .bagRoom: "Bag Room Unload Bag"]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                LBSArt(name: model.group.rawValue, size: 28)
                Text((titles[model.group] ?? "") + " (" + countText(model.group, model.group == .passenger ? model.caseType : nil) + ")")
                    .font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            if model.group == .bagRoom && model.section == .open && !model.bagRoomNoticeSent && model.todayBagRoomTags > 5 {
                LBSPurpleButton(title: "Send Unload Notice", icon: "paperplane", height: 38, busy: model.noticeBusy) { model.sendNotice() }
            }
            if model.group == .bagRoom && !model.noticeStatus.isEmpty {
                Text(model.noticeStatus).font(LBSStyle.font(13, .semibold)).foregroundColor(model.noticeError ? .css(0xb42318) : .css(0x067647))
            }
        }
        .padding(EdgeInsets(top: 10, leading: 2, bottom: 12, trailing: 2))
        .overlay(alignment: .bottom) { Color.css(0xdfe7f3).frame(height: 1) }
    }

    // MARK: Lists

    @ViewBuilder private var list: some View {
        switch model.group == .passenger ? model.passengerLoad : model.unresolvedLoad {
        case .loading(let text): muted(text)
        case .failed(let message):
            NativeErrorCard(title: "Cases could not load", message: message, dark: false,
                            retry: { model.loadActive(force: true) })
        case .ready:
            if model.group == .passenger { passengerList } else { onHandList }
        }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(LBSStyle.font(15)).foregroundColor(LBSStyle.muted).padding(.vertical, 8)
    }

    @ViewBuilder private var passengerList: some View {
        let key = (model.section == .closed ? "closed" : "open") + "-" + model.caseType.rawValue
        let page = model.paginate(model.passengerList, key: key)
        let rows = page.rows
        if rows.isEmpty {
            let other: LBSCaseType = model.caseType == .ahl ? .dpr : .ahl, found = model.query.isEmpty ? 0 : model.matchingPassengers.count
            muted("No matching cases." + (found > 0 ? " \(found) found under \(other.rawValue)." : ""))
        }
        LazyVStack(spacing: 14) {
            ForEach(rows.indices, id: \.self) { index in
                LBSPassengerCard(model: model, row: rows[index], editBaggage: { model.editBaggage(rows[index]) })
                    .id(lbsText(rows[index]["rowNumber"]))
            }
        }
        pages(key, page.pagination)
        baggageResult
    }

    @ViewBuilder private var onHandList: some View {
        let target = model.group
        let key = (model.section == .closed ? "closed" : "open") + "-" + target.rawValue
        let page = model.paginate(model.onHandCases(target), key: key)
        let cases = page.rows
        if cases.isEmpty { muted((model.section == .closed ? "No closed " : "No ") + (target == .onHand ? "On-hand" : "Bag Room Unload Bag") + " cases.") }
        LazyVStack(spacing: 14) {
            ForEach(cases, id: \.key) { item in LBSOnHandCard(model: model, item: item, bagRoom: target == .bagRoom) }
        }
        pages(key, page.pagination)
    }

    @ViewBuilder private func pages(_ key: String, _ info: LBSPagination) -> some View {
        if info.pageCount > 1 {
            VStack(spacing: 10) {
                Text("Page \(info.page) of \(info.pageCount) · \(info.total) records").font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
                HStack(spacing: 10) {
                    pageButton("Previous", disabled: info.page == 1) { model.turnPage(key, by: -1, pageCount: info.pageCount) }
                    pageButton("Next", disabled: info.page == info.pageCount) { model.turnPage(key, by: 1, pageCount: info.pageCount) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
        }
    }

    private func pageButton(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(LBSStyle.font(14, .bold)).foregroundColor(LBSStyle.blue)
                .padding(.horizontal, 18).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xbfd7f6)))
        }
        .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.45 : 1)
    }

    /// baggageSearchHtml: a full bag tag number also looks the bag up.
    @ViewBuilder private var baggageResult: some View {
        if let result = model.baggageSearch {
            if result.loading {
                muted("Searching baggage \(result.bagTag)...")
            } else if let error = result.error {
                Text(error).font(LBSStyle.font(14, .semibold)).foregroundColor(.css(0xb42318)).padding(.top, 12)
            } else if result.found, let record = result.record {
                let hasCase = model.passengerRows.contains { row in
                    lbsText(row["bagTag"]).components(separatedBy: "/").contains { lbsNormalizeTag($0) == result.bagTag }
                }
                LBSPanel {
                    Text("Baggage Result").font(LBSStyle.font(16, .bold)).foregroundColor(.css(0x17467c)).padding(.bottom, 10)
                    LBSFieldGrid(fields: [("Bag Tag", lbsFirst(record, "bagTag").isEmpty ? result.bagTag : lbsFirst(record, "bagTag")),
                                          ("Status", dash(lbsFirst(record, "currentStatus", "status"))), ("Flight", dash(lbsFirst(record, "flight"))),
                                          ("Date", dash(lbsFirst(record, "date", "submitDate"))), ("Direction", dash(lbsFirst(record, "direction"))),
                                          ("Location", dash(lbsFirst(record, "location")))], columns: 2)
                    if hasCase { muted("A CBS case already exists for this bag tag.") } else {
                        LBSPurpleButton(title: "Create CASE") { model.createCase(result.bagTag) }.padding(.top, 12)
                    }
                }
                .padding(.top, 16)
            }
        }
    }

    private func dash(_ text: String) -> String { text.isEmpty ? "-" : text }

    // MARK: Sections

    private func isCurrent(_ channel: LBSChannel) -> Bool {
        model.tool == channel.tool && (channel.tool != nil || model.section == channel.section)
    }

    /// The section that shows already: closes its open case.
    private func go(_ channel: LBSChannel) {
        searchFocused = false
        model.progressOpen = false
        model.updating = false
        if isCurrent(channel), model.openCase != nil {
            model.expanded = []
        } else if let tool = channel.tool {
            model.openTool(tool)
        } else {
            model.show(channel.section)
        }
    }

    private var channels: [Channel] {
        LBSChannel.all.map { channel in
            Channel(title: channel.title, symbol: "", color: 0x2f79e6, selected: isCurrent(channel), shortTitle: channel.short, art: channel.art) { go(channel) }
        }
    }

    private var submitting: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("Submitting...").font(LBSStyle.font(16, .bold)).foregroundColor(LBSStyle.ink)
            }
            .padding(26)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
        }
    }
}

// MARK: - Case cards

/// The ticket header: icon, bag tag(s), case type and the arrow; tap opens the case.
struct LBSCardHead<Tags: View>: View {
    let art: String
    var type = ""
    /// Report: its coloured tile, in place of the picture.
    var tile: ChannelIcon?
    let open: Bool
    let toggle: () -> Void
    @ViewBuilder var tags: () -> Tags
    @Environment(\.lbsCompact) private var compact

    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            if let tile = tile { tile.accessibilityHidden(true) } else { LBSArt(name: art, size: 26) }
            VStack(alignment: .leading, spacing: 5) { tags() }
                .frame(maxWidth: .infinity, alignment: .leading)
            if !type.isEmpty {
                Text(type).font(LBSStyle.font(17, .heavy)).tracking(0.3).foregroundColor(LBSStyle.blue)
            }
            Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).foregroundColor(.css(0x526e93))
                .rotationEffect(.degrees(open ? 180 : 0))
        }
        .padding(.leading, compact ? 10 : 20).padding(.trailing, compact ? 12 : 18).padding(.vertical, 14)
        .background(LinearGradient(colors: [Color.css(0xf7faff), Color.css(0xeef4fd)], startPoint: .top, endPoint: .bottom))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { toggle() } }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }
}

private struct LBSTagText: View {
    let tag: String
    var copy = false

    var body: some View {
        HStack(spacing: 6) {
            Text(tag).font(LBSStyle.font(21, .heavy)).foregroundColor(LBSStyle.blue).lineLimit(1).minimumScaleFactor(0.6)
            if copy { LBSCopyButton(text: tag) }
        }
    }
}

/// The rows under the header (label | value).
struct LBSSummaryRow<Value: View>: View {
    let label: String
    var last = false
    /// Narrower than the column of LBS, for pages with short labels.
    var labelWidth: CGFloat?
    @ViewBuilder var value: () -> Value
    @Environment(\.lbsCompact) private var compact

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(LBSStyle.font(14)).foregroundColor(.css(0x33445f)).frame(width: labelWidth ?? (compact ? 104 : 138), alignment: .leading)
            value().font(LBSStyle.font(15, .heavy)).foregroundColor(LBSStyle.ink).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 46)
        .overlay(alignment: .bottom) { (last ? Color.clear : Color.css(0xe8edf6)).frame(height: 1) }
    }
}

struct LBSTicket<Head: View, Rows: View>: View {
    let open: Bool
    @ViewBuilder var head: () -> Head
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        VStack(spacing: 0) {
            head()
            if open { VStack(spacing: 0) { rows() }.padding(.horizontal, 18).background(Color.white) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.css(0xe3eaf5)))
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white)
            .shadow(color: Color.css(0x3a5a9a, 0.09), radius: 9, x: 0, y: 6))
    }
}

private struct LBSBadge: View {
    let text: String
    var ink: Color = .css(0x067647)
    var fill: Color = .css(0xdcfae6)

    var body: some View {
        Text(text).font(LBSStyle.arial(12)).foregroundColor(ink)
            .padding(.horizontal, 11).frame(height: 26).background(Capsule().fill(fill)).fixedSize()
    }
}

private struct LBSPassengerCard: View {
    @ObservedObject var model: LBSModel
    let row: LBSRow
    let editBaggage: () -> Void
    /// In the FedEx shipment list the price stands where the case type is elsewhere.
    var price: String?

    private var id: String { lbsText(row["rowNumber"]) }
    private var key: String { "row-" + id }

    private var tags: [String] {
        lbsDisplayBagTag(row).components(separatedBy: "/").map { lbsTrim($0) }.filter { !$0.isEmpty }
    }

    private var photoNote: String? {
        guard !lbsHas(row["bagTag"]), let photos = Int(lbsText(row["tagPhotoCount"])), photos > 0 else { return nil }
        return lbsText(row["passengerName"]) + " · Tag photos × \(photos)"
    }

    var body: some View {
        let open = model.expanded.contains(key)
        VStack(spacing: 12) {
            LBSTicket(open: open) {
                LBSCardHead(art: "passenger", type: price ?? lbsCaseType(row), open: open, toggle: { toggle() }) {
                    if tags.isEmpty { LBSTagText(tag: "-") }
                    ForEach(tags, id: \.self) { tag in LBSTagText(tag: tag, copy: true) }
                    if let note = photoNote {
                        Text(note).font(LBSStyle.font(12)).foregroundColor(LBSStyle.muted)
                    }
                }
            } rows: { summary }
            .id("case-" + key)
            if open { details }
        }
    }

    private func toggle() {
        if model.expanded.contains(key) { model.expanded.remove(key) } else { model.expanded.insert(key) }
    }

    @ViewBuilder private var summary: some View {
        let file = lbsDisplayWorldTracer(row)
        let rush = lbsUpcomingRush(row)
        LBSSummaryRow(label: "WorldTracer #") { HStack(spacing: 6) { Text(file.isEmpty ? "-" : file); LBSCopyButton(text: file) } }
        LBSSummaryRow(label: "Case Type", last: !rush.exists) { Text(lbsCaseType(row).isEmpty ? "-" : lbsCaseType(row)) }
        if rush.exists {
            LBSSummaryRow(label: "Rush Flight / Date") {
                LBSFlow(spacing: 6) {
                    if rush.date == LBSDate.localToday { LBSBadge(text: "Today", ink: .white, fill: .css(0xf04438)) }
                    Text(lbsReplace(rush.flight, "^([A-Z]{2})\\s*(\\d+)$", "$1 $2") + "/ " + Self.shortDate(rush.date)).fixedSize()
                }
            }
            LBSSummaryRow(label: "Rush Tag", last: true) {
                HStack(spacing: 6) {
                    Text(rush.tag)
                    LBSCopyButton(text: rush.tag)
                    if model.matchingOnHand(row) != nil { LBSBadge(text: "Match") }
                }
            }
        }
    }

    private static func shortDate(_ text: String) -> String {
        guard let parts = lbsGroups(text, "^(\\d{4})-(\\d{2})-(\\d{2})$", []), let month = Int(parts[2]), (1...12).contains(month) else { return text }
        let names = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        return parts[3] + names[month - 1] + String(parts[1].suffix(2))
    }

    @ViewBuilder private var details: some View {
        let original = lbsIsOriginalForm(row)
        let file = original ? lbsPassengerFile(row) : LBSPassengerFile()
        let rows = original ? [] : lbsDetailRows(row)
        if let delivery = lbsPassengerDelivery(row) { LBSActivityEntry(model: model, item: delivery, edit: id.isEmpty ? nil : { model.editDelivery(row) }) }
        if original {
            LBSPanel(padding: 20, radius: 16, border: .css(0xdce8f8)) {
                sectionTitle("Passenger information") { model.editPassenger(row) }
                LBSFieldGrid(fields: file.passengerFields, columns: 1)
            }
        }
        LBSPanel(radius: 12, border: .css(0xdce8f8)) {
            if original {
                sectionTitle("Baggage information", edit: editBaggage)
                LBSBaggageFile(file: file)
            } else {
                if rows.isEmpty { Text("No extra details.").font(LBSStyle.font(14)).foregroundColor(LBSStyle.muted) }
                LBSFieldGrid(fields: rows, columns: 2)
            }
        }
        LBSRecordsCard(model: model, key: key, events: lbsDicts(row["updateEvents"]),
                       photos: LBSOpenCase.passenger(row).photos)
    }

    private func sectionTitle(_ title: String, edit: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(LBSStyle.font(15.2, .bold)).foregroundColor(.css(0x17467c))
            Spacer()
            if !id.isEmpty {
                Button(action: edit) {
                    Text("Edit").font(LBSStyle.arial(12)).foregroundColor(.css(0x1369c8))
                        .padding(.horizontal, 13).frame(height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.css(0xbfd7f6)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 14)
    }
}

private struct LBSOnHandCard: View {
    @ObservedObject var model: LBSModel
    let item: LBSOnHandCase
    let bagRoom: Bool

    var body: some View {
        let open = model.expanded.contains(item.key)
        VStack(spacing: 12) {
            LBSTicket(open: open) {
                LBSCardHead(art: bagRoom ? "bag-room" : "on-hand", type: bagRoom ? "" : "OHL", open: open, toggle: { toggle() }) { tagLines }
            } rows: { summary }
            .id("case-" + item.key)
            if open { details }
        }
    }

    /// The current tag, "Exchanged from …" under it, then Match and Link.
    @ViewBuilder private var tagLines: some View {
        LBSTagText(tag: lbsText(item.row["bagTag"]), copy: true)
        if let exchange = lbsDicts(item.row["exchangeHistory"]).last {
            Text("Exchanged from " + lbsText(exchange["oldTag"])).font(LBSStyle.font(13, .semibold)).foregroundColor(.css(0x6b7c98))
        }
        if let matched = item.matched, let active = item.active {
            HStack(spacing: 8) {
                LBSBadge(text: "Match")
                Button { model.link(onHand: lbsText(active["rowNumber"]), caseId: lbsText(matched["rowNumber"])) } label: {
                    LBSBadge(text: "Link", ink: .white, fill: .css(0x2f79e6))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggle() {
        if model.expanded.contains(item.key) { model.expanded.remove(item.key) } else { model.expanded.insert(item.key) }
    }

    private func dash(_ value: Any?) -> String { lbsHas(value) ? lbsText(value) : "-" }

    private var status: String {
        lbsHas(item.row["resolvedAt"]) ? "Closed" : lbsHas(item.row["rushTagNumber"]) ? "Rush" : "Open"
    }

    @ViewBuilder private var summary: some View {
        LBSSummaryRow(label: "WorldTracer #") { Text(dash(item.row["worldTracerFileNumber"])) }
        LBSSummaryRow(label: "PVG Filed") { Text(item.pvg) }
        if lbsHas(item.row["rushTagNumber"]) { LBSSummaryRow(label: "Rush Tag") { Text(dash(item.row["rushTagNumber"])) } }
        if bagRoom {
            LBSSummaryRow(label: "Flight") { flight }
            LBSSummaryRow(label: "Date") { Text(dash(item.row["flightDate"])) }
            LBSSummaryRow(label: "Status") { Text(status) }
            LBSSummaryRow(label: "Timer", last: true) { timer }
        } else {
            LBSSummaryRow(label: "Date") { Text(dash(item.row["flightDate"])) }
            LBSSummaryRow(label: "Type / Status", last: true) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lbsHas(item.row["bagType"]) ? lbsText(item.row["bagType"]) : dash(item.row["status"]))
                    if overdue {
                        Text("Overdue baggage – Rush back to PVG.").font(LBSStyle.font(11, .heavy)).foregroundColor(.css(0xd92d20))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var overdue: Bool {
        let row = item.active ?? item.row
        guard model.section == .open, !lbsHas(row["resolvedAt"]), let created = LBSDate.parse(lbsText(row["createdAt"])) else { return false }
        return Date().timeIntervalSince(created) >= 7 * 86400
    }

    private var flightNumber: String {
        lbsTrim(lbsFirst(item.active ?? item.row, "flightNumber", "flightNo", "flight")).uppercased()
    }

    private var flightColors: (Color, Color) {
        switch flightNumber {
        case "MU586": return (.css(0x174fa3), .css(0xe4efff))
        case "MU578": return (.css(0x6d28d9), .css(0xf1e9ff))
        case "MU9586": return (.css(0x0f766e), .css(0xdff7f4))
        case "MU583": return (.css(0x087443), .css(0xe0f8ea))
        case "MU577": return (.css(0xb54708), .css(0xfff0dc))
        default: return (.css(0x526e93), .css(0xeef2f8))
        }
    }

    private var flight: some View {
        let colors = flightColors
        return Text(flightNumber.isEmpty ? "Not recorded" : flightNumber)
            .font(LBSStyle.font(15, .heavy)).foregroundColor(colors.0)
            .padding(.horizontal, 10).frame(height: 32)
            .background(Capsule().fill(colors.1)).overlay(Capsule().strokeBorder(colors.0))
    }

    /// bagRoomTimerHtml.
    private var timer: some View {
        let state = timerState
        return Text(state.0).foregroundColor(state.1)
    }

    private var timerState: (String, Color) {
        let row = item.row
        if lbsHas(row["resolvedAt"]) { return ("◷ Closed", .css(0x667085)) }
        let released = lbsHas(row["worldTracerFileNumber"]) || lbsHas(row["rushTagNumber"])
            || lbsTrim(lbsText(row["resolution"])).lowercased() == "on-hand-rush"
            || lbsDicts(row["updateEvents"]).contains { ["worldtracer", "pvg", "on-hand-rush"].contains(lbsTrim(lbsText($0["key"])).lowercased()) }
        guard !released, let today = LBSDate.ymdDate(LBSDate.laToday), let date = LBSDate.ymdDate(lbsText(row["flightDate"])) else { return ("-", LBSStyle.ink) }
        let passed = Int((today.timeIntervalSince(date) / 86400).rounded())
        let left = max(0, 3 - max(0, passed))
        if left == 0 { return ("◷ Closing soon", .css(0xd92d20)) }
        return ("◷ \(left) day\(left == 1 ? "" : "s") left", left == 1 ? .css(0xb54708) : .css(0x087443))
    }

    @ViewBuilder private var details: some View {
        let bags = lbsDicts(item.row["bagIdentifications"]).map { lbsBag($0) }
        if !bags.isEmpty { LBSPanel(radius: 12, border: .css(0xdce8f8)) { LBSBagCards(bags: bags) } }
        history
        LBSRecordsCard(model: model, key: item.key, events: item.events, photos: LBSOpenCase.onHand(item).photos)
    }

    @ViewBuilder private var history: some View {
        let resolved = item.history.filter { lbsHas($0["resolvedAt"]) }
        if !resolved.isEmpty {
            LBSPanel {
                Text("History").font(LBSStyle.font(15.2, .bold)).foregroundColor(.css(0x1c5eaf)).padding(.bottom, 8)
                ForEach(resolved.indices, id: \.self) { index in historyRow(resolved[index]) }
            }
        }
    }

    private func historyRow(_ record: LBSRow) -> some View {
        let notes = lbsText(record["resolutionNote"]).components(separatedBy: "|").map { lbsTrim($0) }.filter { !$0.isEmpty }
        let title = lbsHas(record["resolution"]) ? lbsText(record["resolution"]) : "Completed"
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).bold() + Text(" · " + LBSDate.full(lbsText(record["resolvedAt"])))
            ForEach(notes, id: \.self) { note in Text(model.nickText(note)) }
        }
        .font(LBSStyle.font(13)).foregroundColor(.css(0x153c69))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }
}

// MARK: - Case Progress

private struct LBSOpenProgress {
    let tag: String
    let lastUpdate: String?
    let chips: [LBSChip]
}

/// The bar at the left of an open case: one dot for each step, in the order of the panel.
private struct LBSProgressBar: View {
    let progress: LBSOpenProgress
    /// The most it may take, so that the buttons below it stay in sight.
    let room: CGFloat
    let open: () -> Void

    /// More steps move closer together; the panel has them all.
    private static let most = 14

    var body: some View {
        // A dot is 21 points high, with 16 above the first and below the last.
        let fits = max(3, Int((room - 32 + 4) / 25))
        let chips = Array(progress.chips.prefix(min(Self.most, fits)))
        let wide: CGFloat = chips.count <= 6 ? 30 : chips.count <= 9 ? 18 : 9
        let gap = min(wide, max(4, (room - 32 - 21 * CGFloat(chips.count)) / CGFloat(max(1, chips.count - 1))))
        Button(action: open) {
            VStack(spacing: 0) {
                ForEach(chips.indices, id: \.self) { index in
                    let color = Self.color(chips[index])
                    if index > 0 {
                        LinearGradient(colors: [Self.color(chips[index - 1]), color], startPoint: .top, endPoint: .bottom)
                            .frame(width: 2.5, height: gap)
                    }
                    Circle().fill(color).frame(width: 15, height: 15)
                        .padding(3)
                        .background(Circle().fill(Color.white)
                            .shadow(color: chips[index].latest ? Color.css(0x12b76a, 0.55) : Color.css(0x3a5a9a, 0.16), radius: chips[index].latest ? 5 : 2))
                }
                if chips.isEmpty { Circle().fill(Color.css(0xa9c1e2)).frame(width: 15, height: 15) }
            }
            .padding(.vertical, 16)
            .frame(width: 42)
            .background(RoundedRectangle(cornerRadius: 21, style: .continuous)
                .fill(LinearGradient(colors: [Color.css(0xf8fbff), Color.css(0xeaf2fd)], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.css(0x3a5a9a, 0.12), radius: 10, x: 0, y: 6))
            .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Case Progress")
        .accessibilityValue(progress.chips.first { $0.latest }?.title ?? "")
        .accessibilityHint("Shows all steps")
    }

    /// Solid, so that the line does not shine through a step that has not started.
    private static func color(_ chip: LBSChip) -> Color {
        if chip.pending { return .css(chip.closed ? 0x9fdcbb : chip.tone == .normal ? 0xa9c1e2 : 0xc4b3ee) }
        return LBSProgressPanel.look(chip).dot
    }
}

private struct LBSProgressPanel: View {
    @ObservedObject var model: LBSModel
    let open: LBSOpenCase
    let progress: LBSOpenProgress
    let close: () -> Void

    fileprivate struct Look {
        let ink: Color
        let dot: Color
        let fill: Color
        let line: Color
    }

    @State private var emails = false

    private var chips: [LBSChip] { progress.chips }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Case Progress").font(LBSStyle.font(18, .heavy)).foregroundColor(.css(0x1c5eaf)).fixedSize()
                        Text(progress.tag).font(LBSStyle.arial(14)).foregroundColor(LBSStyle.ink).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    if let lastUpdate = progress.lastUpdate {
                        Text(lastUpdate).font(LBSStyle.font(12, .bold)).foregroundColor(LBSStyle.muted).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundColor(.css(0x345780))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(EdgeInsets(top: 10, leading: 18, bottom: 6, trailing: 8))
            let mails = open.emails
            HStack(spacing: 4) {
                tab("Progress", on: !emails) { emails = false }
                tab(mails.isEmpty ? "Email" : "Email (\(mails.count))", on: emails) { emails = true }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xeaf1fb)))
            .padding(.horizontal, 18).padding(.bottom, 4)
            ScrollView {
                Group { if emails { mailList(mails) } else { steps } }.padding(EdgeInsets(top: 14, leading: 14, bottom: 18, trailing: 14))
            }
            .id(emails) // each tab starts at its top
        }
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white)
            .shadow(color: Color.css(0x3a5a9a, 0.2), radius: 16, x: 0, y: 8))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private func tab(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(LBSStyle.font(15, .bold)).foregroundColor(on ? LBSStyle.blue : LBSStyle.muted)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 9).fill(on ? Color.white : Color.clear)
                    .shadow(color: on ? Color.css(0x3a5a9a, 0.16) : .clear, radius: 4, x: 0, y: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Newest first, by day.
    private func mailList(_ list: [LBSActivity]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if list.isEmpty { Text("No emails yet.").font(LBSStyle.font(14)).foregroundColor(LBSStyle.muted) }
            ForEach(Array(lbsActivityGroups(list).enumerated()), id: \.offset) { index, group in
                Text(group.day).font(LBSStyle.font(13, .bold)).foregroundColor(LBSStyle.muted).padding(.top, index > 0 ? 10 : 0)
                ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                    LBSActivityEntry(model: model, item: item, source: open.mailSource)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            if chips.isEmpty { Text("No tracking updates yet").font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted) }
            VStack(spacing: 22) {
                ForEach(chips.indices, id: \.self) { index in chipView(chips[index], style: Self.look(chips[index])) }
            }
            .background(alignment: .topLeading) {
                Color.css(0xa9c8e8).frame(width: 2).frame(maxHeight: .infinity).padding(.vertical, 20).offset(x: 29)
            }
            .padding(.horizontal, 4)
        }
    }

    private func chipView(_ chip: LBSChip, style: Look) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Circle().fill(style.dot).frame(width: 12, height: 12)
                .background(Circle().fill(Color.white.opacity(0.9)).frame(width: 20, height: 20)).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(chip.title).font(LBSStyle.font(13, .heavy)).foregroundColor(style.ink)
                Text(chip.small).font(LBSStyle.font(10.8, .bold)).italic(chip.pending).foregroundColor(LBSStyle.muted)
                ForEach(Array((chip.details + chip.repeats).enumerated()), id: \.offset) { _, text in
                    Text(text).font(LBSStyle.font(11, .bold)).foregroundColor(.css(0x344054))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 16))
        .opacity(chip.pending ? 0.62 : 1)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(style.fill))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(style.line, lineWidth: chip.latest ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if chip.latest {
                Text("CURRENT").font(LBSStyle.arial(10)).tracking(0.4).foregroundColor(.white)
                    .padding(.horizontal, 9).frame(height: 18).background(Capsule().fill(Color.css(0x12b76a))).offset(x: -10, y: -11)
            }
        }
    }

    fileprivate static func look(_ chip: LBSChip) -> Look {
        if chip.latest { return Look(ink: .css(0x067647), dot: .css(0x12b76a), fill: .css(0xe8f8ee), line: .css(0x75d8a0)) }
        if chip.closed { return Look(ink: .css(0x067647), dot: .css(0x12b76a), fill: .css(0xdcfae6), line: .css(0x067647, chip.pending ? 0.6 : 1)) }
        switch chip.tone {
        case .email, .pvg: return Look(ink: .css(0x6941c6), dot: .css(0x7f56d9), fill: .css(0xf4f0ff), line: .css(0xb9a4ec))
        case .comment: return Look(ink: .css(0xb54708), dot: .css(0xf79009), fill: .css(0xfff8eb), line: .css(0xfedf89))
        case .normal: return Look(ink: .css(0x1c5eaf), dot: .css(0x1c5eaf), fill: .css(chip.pending ? 0xf3f8ff : 0xebf3ff), line: .css(chip.pending ? 0x8fb4de : 0xdbe8fa))
        }
    }
}

// MARK: - Forms

private struct LBSStageLabel: View {
    let title: String
    var icon: String?

    var body: some View {
        HStack(spacing: 7) {
            if let icon = icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundColor(.css(0x7c3aed)) }
            Text(title).font(LBSStyle.font(13, .heavy)).foregroundColor(LBSStyle.purpleInk)
        }
        .padding(.bottom, 6)
    }
}

struct LBSMenuField: View {
    let options: [LBSOption]
    let value: String
    let choose: (String) -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in Button(option.label) { choose(option.value) } }
        } label: {
            HStack {
                Text(options.first { $0.value == value }?.label ?? options.first?.label ?? "")
                    .font(LBSStyle.font(16, .heavy)).foregroundColor(.css(0x142f59)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundColor(LBSStyle.purpleInk)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xcdddf3)))
        }
    }
}

private struct LBSFormFields: View {
    @ObservedObject var model: LBSModel
    let key: String
    let mode: String
    let fields: [LBSField]
    var deleteRush: (() -> Void)?
    @State private var importing = false

    private var form: LBSForm { model.forms[key] ?? LBSForm(mode: mode) }

    private func change(_ edit: (inout LBSForm) -> Void) {
        var next = form
        edit(&next)
        model.forms[key] = next
    }

    private func binding(_ field: LBSField) -> Binding<String> {
        Binding(get: { lbsValue(field, form) }, set: { text in
            let value = field.maxLength.map { String(text.prefix($0)) } ?? text
            change { $0.values[field.name] = value }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in fieldView(field) }
        }
        .padding(.bottom, fields.isEmpty ? 0 : 12)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in attach(result) }
    }

    @ViewBuilder private func fieldView(_ field: LBSField) -> some View {
        switch field.kind {
        case .hidden: EmptyView()
        case .note(let text): Text(text).font(LBSStyle.font(12)).foregroundColor(.css(0x4b4a6b)).fixedSize(horizontal: false, vertical: true)
        case .paragraph(let text): Text(text).font(LBSStyle.font(14)).foregroundColor(.css(0x3f3d64)).fixedSize(horizontal: false, vertical: true)
        case .exchange(let tag):
            HStack(spacing: 8) {
                Text("Current tag").font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
                Text(tag).font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.blue)
            }
        case .deleteRush: deleteRushButton
        case .recordToggle: recordToggle(field)
        case .file: filePicker
        case .flights: flightRows
        case .select(let options):
            labelled(field) { LBSMenuField(options: options, value: lbsValue(field, form)) { value in change { $0.values[field.name] = value } } }
        case .textarea(let mono): labelled(field) { textArea(field, mono: mono) }
        case .input(let type): labelled(field) { textInput(field, type: type) }
        }
    }

    private func labelled<Content: View>(_ field: LBSField, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label = field.label { LBSStageLabel(title: label, icon: field.icon ? "doc.text" : nil) }
            content()
        }
    }

    private func textArea(_ field: LBSField, mono: Bool) -> some View {
        TextField(field.placeholder, text: binding(field), axis: .vertical)
            .lineLimit(mono ? 8...16 : 2...10)
            .font(mono ? .system(size: 13, design: .monospaced) : LBSStyle.font(16))
            .autocorrectionDisabled(mono)
            .textInputAutocapitalization(mono ? .never : .sentences)
            .modifier(LBSInputBox())
    }

    @ViewBuilder private func textInput(_ field: LBSField, type: LBSInputType) -> some View {
        if type == .date {
            LBSDateField(text: binding(field))
        } else {
            TextField(field.placeholder, text: binding(field))
                .font(LBSStyle.font(16, .bold))
                .keyboardType(type == .email ? .emailAddress : .default)
                .autocorrectionDisabled()
                .textInputAutocapitalization(field.pattern ? .characters : .never)
                .modifier(LBSInputBox())
        }
    }

    private var deleteRushButton: some View {
        Button { deleteRush?() } label: {
            Text("Delete Upcoming Rush").font(LBSStyle.arial(13)).foregroundColor(.css(0xb42318))
                .padding(.horizontal, 14).frame(height: 36)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.css(0xfda29b)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func recordToggle(_ field: LBSField) -> some View {
        HStack(spacing: 8) {
            ForEach(["pnr", "tkt"], id: \.self) { type in
                let on = lbsValue(field, form) == type
                Button {
                    change { $0.values[field.name] = type; $0.values["record"] = nil }
                } label: {
                    Text(type.uppercased()).font(LBSStyle.arial(13)).foregroundColor(on ? .white : .css(0x4b4a6b))
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.css(0x6d28d9) : Color.css(0xf1effb)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var filePicker: some View {
        Button { importing = true } label: {
            VStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 20, weight: .bold))
                Text("Letter of Authorization").font(LBSStyle.font(14, .bold))
                Text(form.fileName.isEmpty ? "Select the signed file" : form.fileName).font(LBSStyle.font(12)).lineLimit(2)
            }
            .foregroundColor(.css(0x5b21b6))
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xfaf9ff)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xc4b5fd), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain)
    }

    private func attach(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            model.alert = LBSAlert(message: "The file could not be read.")
            return
        }
        change {
            $0.fileName = url.lastPathComponent
            $0.fileType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? ""
            $0.fileData = data
        }
    }

    private var flightRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("RUSH Itinerary").font(LBSStyle.font(14, .heavy)).foregroundColor(LBSStyle.purpleInk)
                Spacer()
                Button("+ Add Flight") { change { $0.flights.append(LBSFlight(date: LBSDate.localToday)) } }
                    .font(LBSStyle.font(13, .bold)).foregroundColor(.css(0x5b21b6))
            }
            ForEach(form.flights) { flight in flightRow(flight.id) }
        }
    }

    private func flightRow(_ id: UUID) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                LBSDateField(text: flightBinding(id, \.date))
                if form.flights.count > 1 {
                    Button { change { $0.flights.removeAll { $0.id == id } } } label: { Image(systemName: "trash").foregroundColor(.css(0xb42318)) }
                        .buttonStyle(.plain).accessibilityLabel("Remove flight")
                }
            }
            HStack(spacing: 8) {
                flightInput("Flight", flightBinding(id, \.number))
                flightInput("From", flightBinding(id, \.from))
                flightInput("To", flightBinding(id, \.to))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xfaf9ff)))
    }

    private func flightInput(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text).font(LBSStyle.font(15, .bold)).autocorrectionDisabled().textInputAutocapitalization(.characters)
            .modifier(LBSInputBox())
    }

    private func flightBinding(_ id: UUID, _ path: WritableKeyPath<LBSFlight, String>) -> Binding<String> {
        Binding(get: { form.flights.first { $0.id == id }?[keyPath: path] ?? "" }, set: { value in
            change { form in
                guard let index = form.flights.firstIndex(where: { $0.id == id }) else { return }
                form.flights[index][keyPath: path] = value
            }
        })
    }
}

private struct LBSInputBox: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundColor(LBSStyle.purpleInk)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xd9d3fb)))
    }
}

/// A yyyy-MM-dd date that can be empty.
struct LBSDateField: View {
    @Binding var text: String

    var body: some View {
        HStack {
            if let date = LBSDate.ymdDate(text) {
                DatePicker("", selection: Binding(get: { date }, set: { text = LBSDate.ymdText($0) }), displayedComponents: .date)
                    .labelsHidden()
                Spacer(minLength: 0)
            } else {
                Button { text = LBSDate.localToday } label: {
                    HStack { Text("Select date").font(LBSStyle.font(16)); Spacer(); Image(systemName: "calendar") }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .modifier(LBSInputBox())
    }
}

// MARK: - The bar at the bottom of an open case

/// The case the progress bar and the bottom bar belong to.
private enum LBSOpenCase {
    case passenger(LBSRow)
    case onHand(LBSOnHandCase)

    var key: String {
        switch self {
        case .passenger(let row): return "row-" + lbsText(row["rowNumber"])
        case .onHand(let item): return item.key
        }
    }

    var tag: String {
        switch self {
        case .passenger(let row): return lbsDisplayBagTag(row)
        case .onHand(let item): return lbsText(item.row["bagTag"])
        }
    }

    /// The row that updates are saved to.
    var row: LBSRow? {
        switch self {
        case .passenger(let row): return lbsText(row["rowNumber"]).isEmpty ? nil : row
        case .onHand(let item): return item.active ?? item.closed
        }
    }

    var type: String {
        switch self {
        case .passenger(let row): return lbsCaseType(row)
        case .onHand(let item): return lbsIsNotLoadBag(item.row) ? "Bag Room" : "OHL"
        }
    }

    private var activity: [LBSActivity] {
        switch self {
        case .passenger(let row): return lbsPassengerActivity(row)
        case .onHand(let item): return lbsOnHandActivity(item.row, history: item.history, events: item.events, active: item.active)
        }
    }

    /// Oldest first.
    var comments: [LBSActivity] { lbsActivityGroups(activity.filter { $0.kind == "comment" }).flatMap { $0.items }.reversed() }

    var emails: [LBSActivity] { activity.filter { $0.kind == "email" } }

    /// The row an email preview is made from; nil: no preview.
    var mailSource: (kind: String, id: String)? {
        switch self {
        case .passenger(let row):
            let id = lbsText(row["rowNumber"])
            return id.isEmpty || wrongBaggage ? nil : ("passenger", id)
        case .onHand(let item):
            let id = lbsText(item.active?["rowNumber"])
            return id.isEmpty ? nil : ("onhand", id)
        }
    }

    /// Where a comment goes; nil: this case takes none (closed, or a wrong bag).
    var target: (kind: String, id: String)? {
        switch self {
        case .passenger(let row):
            let id = lbsText(row["rowNumber"])
            return id.isEmpty || wrongBaggage || lbsIsClosedCase(row) ? nil : ("passenger", id)
        case .onHand(let item):
            let id = lbsText(item.active?["rowNumber"])
            return id.isEmpty ? nil : ("onhand", id)
        }
    }

    var photos: LBSPhotoCase? {
        switch self {
        case .passenger(let row):
            let id = lbsText(row["rowNumber"])
            return id.isEmpty ? nil : LBSPhotoCase(key: key, kind: wrongBaggage ? "wrong" : "passenger", row: id, rows: [id])
        case .onHand(let item):
            let id = lbsText((item.active ?? item.row)["rowNumber"])
            return id.isEmpty ? nil : LBSPhotoCase(key: key, kind: "onhand", row: id, rows: Array(item.history.map { lbsText($0["rowNumber"]) }.prefix(50)))
        }
    }

    var chatPhotos: LBSPhotoCase? { photos?.ofChat }

    private var wrongBaggage: Bool {
        if case .passenger(let row) = self { return lbsText(row["source"]) == "wrongBaggage" }
        return false
    }

    /// Current Stage of a passenger case, Resolution of an On-hand / Bag Room case.
    var stages: [LBSOption] {
        switch self {
        case .passenger(let row):
            if lbsIsClosedCase(row) { return [LBSOption(value: "reopen", label: "Reopen")] }
            if wrongBaggage { return [LBSOption(value: "update", label: "Update")] }
            let hidden = ["create", "reopen", "on_hand_match", "comment", "location", "record-tkt"]
            var options = lbsStages.filter { !hidden.contains($0.key) }
                .map { LBSOption(value: $0.key, label: $0.key == "record-pnr" ? "Record" : $0.text) }
            if lbsCaseType(row) == "DPR", let index = options.firstIndex(where: { $0.value == "worldtracer" }) {
                options.insert(LBSOption(value: "worldtracer_internal", label: "WorldTracer - Internal"), at: index + 1)
            }
            return options
        case .onHand(let item):
            guard let active = item.active else {
                if item.closed == nil { return [] }
                return [LBSOption(value: "worldtracer", label: "Update WorldTracer"), LBSOption(value: "reopen", label: "Reopen")]
            }
            let bagRoom = lbsIsNotLoadBag(active)
            var list: [(String, String)] = [("worldtracer", "WorldTracer"), ("pvg", "PVG Filed"), ("record", "Record")]
            if bagRoom { list.append(("change-type", "Change Type")) }
            list += [("exchange", "Exchange"), ("email", "Email"), ("on-hand-rush", "Create Rush"), ("airport-pickup", "Passenger collected / Pick up at airport")]
            list.append(bagRoom ? ("shipped", "Shipping") : ("close-for-shipping", "Close for Shipping"))
            list.append(("case-close", "Case Close"))
            return list.map { LBSOption(value: $0.0, label: $0.1) }
        }
    }

    /// nextTrackingKey: the step that usually comes next, marked among the tiles.
    var next: String? {
        guard case .passenger(let row) = self, target != nil else { return nil }
        switch lbsEvents(row).last(where: { !lbsEditKeys.contains($0.key) })?.key ?? "create" {
        case "worldtracer": return "rush"
        case "rush", "location": return "shipping"
        case "shipping": return "closed"
        default: return "worldtracer"
        }
    }
}

/// At the bottom. In a case: every way to update it, from the four squares at the left. In the chat: write a
/// comment, or the four squares for photos and the same updates.
private struct LBSCaseBar: View {
    @ObservedObject var model: LBSModel
    let open: LBSOpenCase
    let chat: Bool
    /// The most the panel may take, less while the keyboard is up.
    let room: CGFloat
    /// In a case: closes the panel.
    var close: () -> Void = {}

    private enum Panel: Equatable {
        case none, tiles
        case form(String)
    }

    private struct Tile: Identifiable {
        let id: String
        let title: String
        let icon: String
        var next = false
        let action: () -> Void
    }

    @State private var panel = Panel.none
    @State private var panelHeight: CGFloat = 0
    @State private var showCamera = false
    @State private var showLibrary = false
    @FocusState private var writing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: String { open.key }
    private var busy: Bool { model.busyForms.contains(key) }
    private var composerKey: String { open.target.map { $0.kind + ":" + $0.id } ?? "" }
    private var composer: LBSComposer { model.composers[composerKey] ?? LBSComposer() }

    var body: some View {
        VStack(spacing: 0) {
            Color.css(0xd3deee).frame(height: 1)
            if case .form(let mode) = panel {
                formHead(mode)
                scroller { form(mode).padding(EdgeInsets(top: 6, leading: 16, bottom: 14, trailing: 16)) }
            } else {
                if chat { inputRow } else { caseHead }
                if panel == .tiles || !chat {
                    if chat { Color.css(0xdfe7f3).frame(height: 1) }
                    scroller { tiles }
                }
            }
        }
        .background(Color.css(0xf3f7fd).ignoresSafeArea(edges: .bottom))
        .modifier(LBSPhotoAdder(model: model, place: open.chatPhotos, showCamera: $showCamera, showLibrary: $showLibrary))
        .onChange(of: writing) { on in
            guard on else { return }
            show(.none)
        }
        // A saved form is cleared by the model; one that failed keeps what was typed.
        .onChange(of: busy) { busy in
            if !busy, case .form = panel, model.forms[key] == nil { show(.none) }
        }
    }

    private func show(_ next: Panel) {
        if !chat, next == .none { close(); return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { panel = next }
        if chat { model.chatJump += 1 }
    }

    private func leaveKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// As high as its content, up to `room`; then it scrolls.
    private func scroller<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content().background(GeometryReader { proxy in
                Color.clear.onAppear { panelHeight = proxy.size.height }.onChange(of: proxy.size.height) { panelHeight = $0 }
            })
        }
        .frame(height: min(max(panelHeight, 60), room))
    }

    // MARK: Update, in the case

    /// Above the choices. No heading: the four squares at the left say what this is.
    private var caseHead: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 44, height: 44)
            Text(open.type.isEmpty ? open.tag : open.tag + " · " + open.type).font(LBSStyle.font(14, .bold)).foregroundColor(LBSStyle.muted).lineLimit(1)
                .frame(maxWidth: .infinity)
            headButton("xmark", "Close", action: close)
        }
        .padding(.horizontal, 6).padding(.top, 5)
    }

    // MARK: Comment

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if open.target != nil {
                TextField("Write a comment...", text: Binding(get: { composer.text }, set: typed), axis: .vertical)
                    .submitLabel(.send)
                    .lineLimit(1...5).font(LBSStyle.font(16)).foregroundColor(LBSStyle.ink)
                    .focused($writing)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                    .contentShape(Rectangle())
                    .onTapGesture { writing = true }
            } else if let first = open.stages.first(where: { $0.value == "reopen" }) ?? open.stages.first {
                Button { openForm(first.value) } label: {
                    Text(first.label + " " + open.tag).font(LBSStyle.font(16, .semibold)).foregroundColor(LBSStyle.blue).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                }
                .buttonStyle(.plain)
            } else {
                Text("This case is closed.").font(LBSStyle.font(15)).foregroundColor(LBSStyle.muted).frame(maxWidth: .infinity, minHeight: 44)
            }
            Button {
                leaveKeyboard()
                show(panel == .tiles ? .none : .tiles)
            } label: {
                Image(systemName: panel == .tiles ? "xmark" : "square.grid.2x2.fill").font(.system(size: 25, weight: .semibold)).foregroundColor(LBSStyle.blue)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(panel == .tiles ? "Close the panel" : "Photos and Update")
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 8))
    }

    /// The keyboard's blue key sends, like in WeChat. In a field of several lines iOS types a new line for
    /// that key and calls no onSubmit, so the new line is what tells that it was pressed.
    private func typed(_ text: String) {
        let old = composer.text
        guard let sent = LBSReturnKey.removed(from: text, after: old) else {
            edit { $0.text = String(text.prefix(480)) }
            return
        }
        edit { $0.text = String(text.prefix(480)) } // the field shows the new line; the next step takes it out again
        DispatchQueue.main.async {
            edit { $0.text = String(sent.prefix(480)) }
            if let place = open.target { model.addComment(kind: place.kind, id: place.id) }
        }
    }

    private func edit(_ change: (inout LBSComposer) -> Void) {
        guard !composerKey.isEmpty else { return }
        var next = composer
        change(&next)
        model.composers[composerKey] = next
    }

    // MARK: Tiles

    private var tiles: some View {
        grid((chat ? photoTiles : []) + open.stages.map { stage in
            Tile(id: stage.value, title: Self.short[stage.value] ?? stage.label, icon: Self.icons[stage.value] ?? "square.and.pencil",
                 next: stage.value == open.next) { openForm(stage.value) }
        })
        .padding(EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12))
    }

    private var photoTiles: [Tile] {
        var list: [Tile] = []
        if open.chatPhotos != nil {
            list.append(Tile(id: "album", title: "Album", icon: "photo.fill") { show(.none); showLibrary = true })
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                list.append(Tile(id: "camera", title: "Camera", icon: "camera.fill") { show(.none); showCamera = true })
            }
        }
        return list
    }

    private func grid(_ list: [Tile]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 5), spacing: 10) {
            ForEach(list) { tile in
                Button(action: tile.action) {
                    VStack(spacing: 5) {
                        Image(systemName: tile.icon).font(.system(size: 21, weight: .medium))
                            .foregroundColor(tile.next ? .white : .css(0x3b4a63))
                            .frame(width: 54, height: 54)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tile.next ? LBSStyle.blue : Color.white))
                        Text(tile.title).font(LBSStyle.font(11, .medium)).foregroundColor(.css(0x4a5b77))
                            .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(tile.next ? "Next step" : "")
            }
        }
    }

    private static let short = [
        "baggage_transfer_status_eta": "Transfer ETA", "final_destination": "Final Dest. Report", "airport_pickup": "Airport Pickup", "airport-pickup": "Airport Pickup",
        "worldtracer_internal": "WT Internal",
    ]

    private static let icons = [
        "worldtracer": "globe", "worldtracer_internal": "globe", "requested_bags": "suitcase.fill", "upcoming_rush": "calendar",
        "baggage_transfer_status_eta": "airplane.arrival", "ready_for_pickup": "checkmark.circle.fill", "email": "envelope.fill",
        "record-pnr": "doc.text.fill", "record": "doc.text.fill", "rush": "bolt.fill", "on-hand-rush": "bolt.fill",
        "shipping": "shippingbox.fill", "shipped": "shippingbox.fill", "close-for-shipping": "shippingbox.fill",
        "airport_pickup": "figure.walk", "airport-pickup": "figure.walk", "lost": "questionmark.circle.fill", "final_destination": "flag.fill",
        "closed": "lock.fill", "case-close": "lock.fill", "reopen": "lock.open.fill", "pvg": "building.2.fill",
        "change-type": "arrow.left.arrow.right", "exchange": "arrow.triangle.2.circlepath",
    ]

    // MARK: Update Tracking

    private func openForm(_ mode: String) {
        leaveKeyboard()
        if model.forms[key]?.mode != mode { model.forms[key] = LBSForm(mode: mode) }
        show(.form(mode))
    }

    private func formHead(_ mode: String) -> some View {
        HStack(spacing: 0) {
            headButton("chevron.left", "Back") { show(.tiles) }
            VStack(spacing: 1) {
                Text(open.stages.first { $0.value == mode }?.label ?? "Update").font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(open.tag).font(LBSStyle.font(12, .semibold)).foregroundColor(LBSStyle.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            headButton("xmark", "Close") { show(.none) }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
    }

    private func headButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { leaveKeyboard(); action() } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundColor(LBSStyle.blue)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func form(_ mode: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch open {
            case .passenger(let row): passengerForm(row, mode)
            case .onHand: onHandForm(mode)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func passengerForm(_ row: LBSRow, _ mode: String) -> some View {
        switch mode {
        case "reopen":
            let fields = [LBSField(name: "comment", kind: .textarea(mono: false), placeholder: "Reopen note (optional)")]
            LBSFormFields(model: model, key: key, mode: mode, fields: fields)
            button("Reopen") { submit(row, mode, fields, type: "reopen") }
        case "update":
            let fields = [LBSField(name: "comment", kind: .textarea(mono: false), placeholder: "Enter any update", required: true)]
            LBSFormFields(model: model, key: key, mode: mode, fields: fields)
            HStack(spacing: 10) {
                button("Save Update") { submit(row, mode, fields, type: "update") }
                button("Case Close") { submit(row, mode, fields, type: "closed", validate: false) }
            }
        default:
            let form = model.forms[key] ?? LBSForm(mode: mode)
            let fields = lbsStageFields(form, upcoming: lbsUpcomingRush(row), savedRecord: { lbsSavedRecord(lbsDicts(row["updateEvents"]), $0) })
            LBSFormFields(model: model, key: key, mode: mode, fields: fields, deleteRush: {
                submit(row, mode, [], type: "upcoming_rush_delete", validate: false)
            })
            button(["email", "ready_for_pickup", "baggage_transfer_status_eta"].contains(mode) ? "Send" : "Update") { submit(row, mode, fields, type: nil) }
            if !form.status.isEmpty {
                Text(form.status).font(LBSStyle.font(13, .semibold))
                    .foregroundColor(form.status.contains("failed") ? .css(0xb42318) : .css(0x067647)).padding(.top, 10)
            }
        }
    }

    @ViewBuilder private func onHandForm(_ mode: String) -> some View {
        let row = open.row ?? [:]
        let form = model.forms[key] ?? LBSForm(mode: mode)
        let fields = lbsOnHandFields(form, bagTag: lbsText(row["bagTag"]), worldTracer: lbsText(row["worldTracerFileNumber"]),
                                     savedRecord: { lbsSavedRecord(lbsDicts(row["updateEvents"]), $0) })
        LBSFormFields(model: model, key: key, mode: mode, fields: fields)
        button("Update") {
            model.submitOnHand(rowNumber: lbsText(row["rowNumber"]), key: key, form: model.forms[key] ?? LBSForm(mode: mode), fields: fields)
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        LBSPurpleButton(title: title, icon: title == "Send" ? "paperplane.fill" : "arrow.clockwise", size: 16, height: 48, fill: true, busy: busy) {
            leaveKeyboard()
            action()
        }
    }

    private func submit(_ row: LBSRow, _ mode: String, _ fields: [LBSField], type: String?, validate: Bool = true) {
        model.submitStage(row: row, key: key, form: model.forms[key] ?? LBSForm(mode: mode), fields: fields, type: type, validate: validate)
    }
}

/// The comments of a case as a chat, over the whole screen: oldest first, one's own at the right.
private struct LBSChatPage: View {
    @ObservedObject var model: LBSModel
    let open: LBSOpenCase
    let room: CGFloat
    let close: () -> Void
    @State private var viewing: LBSPhoto?
    /// Whether the newest message is in sight; if not, a new one does not move what is being read.
    @State private var atEnd = true
    @State private var unseen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// Comments, and the photos sent in the chat. Those of Records are not here.
    private var items: [LBSActivity] {
        let place = open.chatPhotos?.key ?? ""
        let photos = (model.photos[place] ?? []).map { LBSActivity(kind: "photo", who: $0.by, at: $0.at, photo: $0) }
        let saved = photos.isEmpty ? open.comments : (open.comments + photos).enumerated().sorted { a, b in
            let ta = LBSDate.millis(a.element.at), tb = LBSDate.millis(b.element.at)
            return ta == tb ? a.offset < b.offset : ta < tb
        }.map { $0.element }
        let comments = (open.target.flatMap { model.commentDrafts[$0.kind + ":" + $0.id] } ?? []).map {
            LBSActivity(kind: "comment", text: $0.text, who: model.me, at: $0.at, draft: $0)
        }
        return saved + comments + (model.photoDrafts[place] ?? []).map { LBSActivity(kind: "photo", who: model.me, at: $0.at, sending: $0) }
    }

    /// Tells a new message from a change, and whether it is one's own.
    private struct Tail: Equatable {
        let count: Int
        let mine: Bool
    }

    private func isMine(_ item: LBSActivity) -> Bool { item.sending != nil || item.draft != nil || model.isMine(item.who) }

    var body: some View {
        let list = items
        let tail = Tail(count: list.count, mine: list.last.map { isMine($0) } ?? false)
        VStack(spacing: 0) {
            head
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if list.isEmpty {
                            Text("No comments yet.").font(LBSStyle.font(14)).foregroundColor(.css(0x65728a)).padding(.top, 40)
                        }
                        ForEach(Array(list.enumerated()), id: \.offset) { index, item in
                            if let time = Self.time(item, after: index > 0 ? list[index - 1] : nil) {
                                Text(time).font(LBSStyle.font(12, .medium)).foregroundColor(.css(0x65728a)).padding(.top, index > 0 ? 4 : 0)
                            }
                            message(item)
                        }
                        Color.clear.frame(height: 1).id("end")
                            .onAppear { atEnd = true; unseen = false }
                            .onDisappear { atEnd = false }
                    }
                    .padding(.horizontal, 12).padding(.top, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onAppear {
                    DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) }
                }
                // What the action captures is from before the change; `next` is the new value.
                .onChange(of: tail) { [tail] next in
                    guard next.count > tail.count else { return }
                    guard atEnd || next.mine else { unseen = true; return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) }
                }
                .overlay(alignment: .bottom) {
                    if unseen {
                        Button {
                            unseen = false
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) }
                        } label: {
                            Label("New message", systemImage: "arrow.down").font(LBSStyle.font(13, .semibold)).foregroundColor(.white)
                                .padding(.horizontal, 14).frame(height: 34).background(Capsule().fill(LBSStyle.blue))
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 10)
                    }
                }
                .onChange(of: model.chatJump) { _ in
                    // After the bar and the keyboard have moved.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
            LBSCaseBar(model: model, open: open, chat: true, room: room)
        }
        .background(Color.css(0xe9edf4).ignoresSafeArea())
        .task { if let place = open.chatPhotos { await model.loadPhotos(place) } }
        .task(id: scenePhase == .background) { if scenePhase != .background { await model.followChat() } }
        .fullScreenCover(item: $viewing) { photo in
            if let place = open.chatPhotos { LBSPhotoView(model: model, photo: photo, place: place) }
        }
    }

    private var head: some View {
        HStack(spacing: 0) {
            Button(action: close) {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundColor(LBSStyle.ink)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the case")
            VStack(spacing: 2) {
                Text("Comments").font(LBSStyle.font(17, .bold)).foregroundColor(LBSStyle.ink)
                Text(open.type.isEmpty ? open.tag : open.tag + " · " + open.type).font(LBSStyle.font(12, .medium)).foregroundColor(LBSStyle.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Color.clear.frame(width: 48, height: 48)
        }
        .padding(.horizontal, 4)
        .background(Color.css(0xf3f7fd).ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Color.css(0xd3deee).frame(height: 1) }
    }

    /// The time stands above a comment that comes more than five minutes after the one before.
    private static func time(_ item: LBSActivity, after last: LBSActivity?) -> String? {
        guard let date = LBSDate.parse(item.at) else { return nil }
        if let last = last, let before = LBSDate.parse(last.at), date.timeIntervalSince(before) < 300 { return nil }
        let day = LBSDate.day(item.at), time = LBSDate.event(item.at).time
        return day == "Today" ? time : day + " " + time
    }

    private func message(_ item: LBSActivity) -> some View {
        let mine = isMine(item)
        return HStack(alignment: .top, spacing: 12) {
            if mine { Spacer(minLength: 36) } else { face(item.who) }
            VStack(alignment: .leading, spacing: 3) {
                if !mine { Text(model.name(item.who)).font(LBSStyle.font(12, .semibold)).foregroundColor(.css(0x56637d)) }
                if let photo = item.photo { picture(photo) } else if let draft = item.sending { picture(draft) } else if let draft = item.draft { bubble(item, draft) } else { bubble(item, mine) }
            }
            if mine { face(item.who) } else { Spacer(minLength: 36) }
        }
    }

    /// A comment that is on its way, or that was not sent: tap it to try again or to remove it.
    @ViewBuilder private func bubble(_ item: LBSActivity, _ draft: LBSCommentDraft) -> some View {
        if draft.failed, let place = open.target {
            Menu {
                Button { model.retryComment(kind: place.kind, id: place.id, draft.id) } label: { Label("Send again", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { model.removeComment(kind: place.kind, id: place.id, draft.id) } label: { Label("Remove", systemImage: "trash") }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 22)).foregroundColor(.css(0xe5382c))
                    bubble(item, true)
                }
            }
            .accessibilityLabel("Comment not sent: " + item.text)
        } else {
            HStack(spacing: 8) {
                ProgressView().accessibilityLabel("Sending")
                bubble(item, true)
            }
        }
    }

    private func bubble(_ item: LBSActivity, _ mine: Bool) -> some View {
        Text(item.text.isEmpty ? "-" : model.nickText(item.text))
            .font(LBSStyle.font(16)).foregroundColor(mine ? .white : .css(0x101828))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(LBSBubble(mine: mine).fill(mine ? Color.css(0x1d5fb4) : Color.white))
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
            .contextMenu {
                Button { UIPasteboard.general.string = item.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                if let target = item.delete {
                    Button(role: .destructive) { model.deleteComment(target) } label: { Label("Delete", systemImage: "trash") }
                }
            }
            .accessibilityLabel(model.name(item.who) + ": " + item.text)
    }

    private func picture(_ photo: LBSPhoto) -> some View {
        Button { viewing = photo } label: { picture(model.photoThumbs[photo.id]) }
            .buttonStyle(.plain)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
            .contextMenu {
                if let place = open.chatPhotos {
                    Button(role: .destructive) { model.askDeletePhoto(photo, place) } label: { Label("Delete", systemImage: "trash") }
                }
            }
            .accessibilityLabel("Photo, " + model.name(photo.by))
    }

    @ViewBuilder private func picture(_ draft: LBSPhotoDraft) -> some View {
        if draft.failed, let place = open.chatPhotos {
            LBSPhotoRetry(model: model, draft: draft, place: place) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 22)).foregroundColor(.css(0xe5382c))
                    picture(draft.thumb)
                }
            }
        } else {
            picture(draft.thumb)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(draft.thumb == nil ? 0 : 0.3)))
                .overlay { if draft.thumb != nil { ProgressView().tint(.white) } }
                .accessibilityLabel("Sending photo")
        }
    }

    /// The whole picture in its own shape, not cropped to a square.
    private func picture(_ image: UIImage?) -> some View {
        var size = CGSize(width: 150, height: 150)
        if let image = image, image.size.width > 0, image.size.height > 0 {
            let scale = min(180 / image.size.width, 220 / image.size.height)
            size = CGSize(width: max(70, image.size.width * scale), height: max(70, image.size.height * scale))
        }
        return Group {
            if let image = image { Image(uiImage: image).resizable().scaledToFill() } else { ProgressView() }
        }
        .frame(width: size.width, height: size.height).background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }

    private func face(_ who: String) -> some View {
        Group {
            if let photo = model.avatars[who] ?? model.avatars[lbsUpdaterName(who)] {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Color.css(0x6f82b8).overlay(Text(String(model.name(who).prefix(1)).uppercased()).font(LBSStyle.font(17, .heavy)).foregroundColor(.white))
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A photo that was not sent: tap it to try again or to remove it.
private struct LBSPhotoRetry<Content: View>: View {
    @ObservedObject var model: LBSModel
    let draft: LBSPhotoDraft
    let place: LBSPhotoCase
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            Button { model.retryPhoto(place, draft.id) } label: { Label("Send again", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { model.removeDraft(place, draft.id) } label: { Label("Remove", systemImage: "trash") }
        } label: { content() }
        .accessibilityLabel("Photo not sent")
    }
}

/// The camera and the photo library for a case, opened from Records or from the bar.
private struct LBSPhotoAdder: ViewModifier {
    @ObservedObject var model: LBSModel
    let place: LBSPhotoCase?
    @Binding var showCamera: Bool
    @Binding var showLibrary: Bool
    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $showLibrary, selection: $picked, maxSelectionCount: 10, matching: .images, preferredItemEncoding: .compatible)
            .onChange(of: picked) { items in
                guard !items.isEmpty, let place = place else { return }
                picked = []
                model.addPhotos(place, count: items.count) { index in
                    guard let data = try? await items[index].loadTransferable(type: Data.self) else { return nil }
                    return UIImage(data: data)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                MissFlightCameraPicker(onImage: { image in
                    if let place = place { model.addPhotos(place, count: 1) { _ in image } }
                }, onDone: { showCamera = false })
                .ignoresSafeArea()
            }
    }
}

// MARK: - Emails, delivery information

/// One email of a case, or its delivery information.
private struct LBSActivityEntry: View {
    @ObservedObject var model: LBSModel
    let item: LBSActivity
    var source: (kind: String, id: String)?
    var edit: (() -> Void)?

    private struct Look {
        let fill: Color
        let line: Color
        let ink: Color
        let disc: Color
        let discInk: Color
    }

    private func look(_ item: LBSActivity) -> Look {
        if item.failed { return Look(fill: .css(0xfff5f4), line: .css(0xfecdca), ink: .css(0xb42318), disc: .css(0xfee4e2), discInk: .css(0xb42318)) }
        switch item.kind {
        case "delivery": return Look(fill: .css(0xf5f8ff), line: .css(0xc7d7fe), ink: .css(0x3538cd), disc: .css(0xe0eaff), discInk: .css(0x3538cd))
        default: return Look(fill: .css(0xf3fbf6), line: .css(0xc6ecd6), ink: .css(0x067647), disc: .css(0xdcfae6), discInk: .css(0x067647))
        }
    }

    private func meta(_ item: LBSActivity) -> String {
        let time = LBSDate.event(item.at).time
        let person = item.who.isEmpty ? "" : model.name(item.who)
        return [item.meta, time == "--:--" ? "" : time, person].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func heading(_ item: LBSActivity) -> String {
        switch item.kind {
        case "email": return lbsEmailDisplayTitle(item.title)
        default: return item.title
        }
    }

    var body: some View {
        let style = look(item)
        let info = meta(item)
        return HStack(alignment: .top, spacing: 12) {
            avatar(item, style)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Text(heading(item)).font(LBSStyle.font(14, .heavy)).foregroundColor(LBSStyle.purpleInk)
                    Spacer(minLength: 4)
                    if let source = source, item.kind == "email", !item.title.isEmpty {
                        small("Preview", .css(0x5b21b6), .css(0xc4b5fd)) { model.openPreview(kind: source.kind, row: source.id, title: item.title, text: item.text) }
                    }
                    if let edit = edit {
                        // The same button as the other cards of the case.
                        Button(action: edit) {
                            Text("Edit").font(LBSStyle.arial(12)).foregroundColor(.css(0x1369c8))
                                .padding(.horizontal, 13).frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.css(0xbfd7f6)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit \(heading(item))")
                    }
                }
                if let lines = item.lines {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 4) { paragraph(line.0); LBSCopyButton(text: line.1) }
                    }
                } else if !item.text.isEmpty { paragraph(model.nickText(item.text)) }
                if !info.isEmpty { metaLine(info, item.kind == "email" ? "envelope" : "square.stack", style.ink) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(style.fill))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(style.line))
    }

    private func metaLine(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon).font(LBSStyle.font(12, .semibold)).foregroundColor(color)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text).font(LBSStyle.font(13, .semibold)).foregroundColor(.css(0x3f3d64)).fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ title: String, _ ink: Color, _ line: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(LBSStyle.arial(11)).foregroundColor(ink).padding(.horizontal, 8).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(line))
        }
        .buttonStyle(.plain)
    }

    private func avatar(_ item: LBSActivity, _ style: Look) -> some View {
        Image(systemName: item.kind == "email" ? "envelope" : item.kind == "delivery" ? "shippingbox" : "checkmark")
            .font(.system(size: 14, weight: .semibold)).foregroundColor(style.discInk)
            .frame(width: 34, height: 34).background(Circle().fill(style.disc))
    }
}

/// Tells the send key of the keyboard in a chat. Also used by the comments of a case in Report.
enum LBSReturnKey {
    /// The text without the new line that the key added, or nil when something else changed. The key can
    /// correct the last word at the same time; pasted lines are no key.
    static func removed(from new: String, after old: String) -> String? {
        let a = Array(old), b = Array(new)
        var start = 0, end = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        let added = b[start..<(b.count - end)]
        guard added.last == "\n", !added.dropLast().contains(where: { $0.isWhitespace }) else { return nil }
        return String(b[..<(b.count - end - 1)] + b[(b.count - end)...])
    }
}

/// A chat bubble with its point at the side of the writer.
struct LBSBubble: Shape {
    let mine: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: 8, style: .continuous)
        let edge = mine ? rect.maxX : rect.minX, tip = mine ? rect.maxX + 6 : rect.minX - 6
        path.move(to: CGPoint(x: edge, y: rect.minY + 12))
        path.addLine(to: CGPoint(x: tip, y: rect.minY + 18))
        path.addLine(to: CGPoint(x: edge, y: rect.minY + 24))
        path.closeSubpath()
        return path
    }
}

// MARK: - Records, baggage

private struct LBSPhoto: Identifiable, Equatable {
    let id: String
    let at: String
    let by: String
}

/// A photo that was chosen but is not on the server yet. It stays until it is saved or removed.
private struct LBSPhotoDraft: Identifiable {
    let id = UUID()
    let at = ISO8601DateFormatter().string(from: Date())
    var jpeg: Data?
    var thumb: UIImage?
    var failed = false
}

/// Where the photos of a case are kept: a new one goes to `row`; a bag that was On-hand before
/// also shows those of its earlier `rows`.
private struct LBSPhotoCase: Equatable {
    let key: String
    let kind: String
    let row: String
    let rows: [String]
    /// The photos of the chat and those of Records are kept apart, each with its own `key`.
    var chat = false

    var ofChat: LBSPhotoCase { LBSPhotoCase(key: key + "#chat", kind: kind, row: row, rows: rows, chat: true) }
}

enum LBSPhotoFile {
    /// The server takes requests of up to 1 MB, and base64 adds a third.
    private static let most = 680_000

    static func jpeg(_ image: UIImage) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            for (side, quality) in [(1600.0, 0.72), (1600, 0.55), (1600, 0.4), (1200, 0.45), (900, 0.4)] as [(CGFloat, CGFloat)] {
                if let data = draw(image, side, quality), data.count <= most { return data }
            }
            return nil
        }.value
    }

    static func thumbnail(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { return nil }
            let scale = min(1, 480 / max(image.size.width, image.size.height, 1))
            return image.preparingThumbnail(of: CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale)))
        }.value
    }

    private static func draw(_ image: UIImage, _ side: CGFloat, _ quality: CGFloat) -> Data? {
        // In pixels: a photo made at 3x counts three times its size in points.
        let width = image.size.width * image.scale, height = image.size.height * image.scale
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, side / max(width, height))
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: quality) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

private struct LBSRecordsCard: View {
    @ObservedObject var model: LBSModel
    let key: String
    let events: [LBSRow]
    /// Nil for a row without a number: nothing can be added to it.
    let photos: LBSPhotoCase?

    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var viewing: LBSPhoto?

    private struct Load: Equatable {
        let place: LBSPhotoCase?
        let round: Int
    }

    var body: some View {
        let result = lbsRecords(events)
        let active = model.recordTabs[key] ?? result.active
        LBSPanel(border: .css(0xc9d9ec)) {
            HStack {
                Text("Records").font(LBSStyle.font(18, .heavy)).foregroundColor(.css(0x1c5eaf))
                Spacer(minLength: 0)
                if photos != nil { addButton }
            }
            .padding(.bottom, 12)
            HStack(spacing: 6) {
                ForEach(result.records, id: \.type) { record in tab(record.type, on: record.type == active) }
            }
            if let place = photos { gallery(place) }
            if let record = result.records.first(where: { $0.type == active }) { panel(record).padding(.top, 12) }
        }
        .task(id: Load(place: photos, round: model.photoRound)) {
            if let place = photos { await model.loadPhotos(place) }
        }
        .modifier(LBSPhotoAdder(model: model, place: photos, showCamera: $showCamera, showLibrary: $showLibrary))
        .background(EmptyView().fullScreenCover(item: $viewing) { photo in
            if let place = photos { LBSPhotoView(model: model, photo: photo, place: place) }
        })
    }

    private var addButton: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showCamera = true } label: { Label("Take Photo", systemImage: "camera") }
            }
            Button { showLibrary = true } label: { Label("Photo Library", systemImage: "photo.on.rectangle") }
        } label: {
            addIcon
                .foregroundColor(LBSStyle.blue)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xdbe8fc)))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Add photo")
    }

    /// Apple's own "add photo" symbol is there from iOS 17.
    @ViewBuilder private var addIcon: some View {
        if #available(iOS 17.0, *) {
            Image(systemName: "photo.badge.plus").font(.system(size: 20, weight: .semibold))
        } else {
            Image(systemName: "photo").font(.system(size: 19, weight: .semibold))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 12, weight: .bold))
                        .background(Circle().fill(Color.css(0xdbe8fc)).padding(-1.5)).offset(x: 5, y: 4)
                }
        }
    }

    @ViewBuilder private func gallery(_ place: LBSPhotoCase) -> some View {
        let list = model.photos[key] ?? []
        let drafts = model.photoDrafts[key] ?? []
        if !list.isEmpty || !drafts.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(list) { photo in
                    Button { viewing = photo } label: {
                        tile { if let image = model.photoThumbs[photo.id] { Image(uiImage: image).resizable().scaledToFill() } else { ProgressView() } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo, " + LBSDate.full(photo.at) + ", " + model.name(photo.by))
                }
                ForEach(drafts) { draft in
                    if draft.failed {
                        LBSPhotoRetry(model: model, draft: draft, place: place) {
                            draftTile(draft, Image(systemName: "exclamationmark.circle.fill").font(.system(size: 24)).foregroundColor(.css(0xe5382c)))
                        }
                    } else {
                        draftTile(draft, ProgressView()).accessibilityLabel("Adding photo")
                    }
                }
            }
            .padding(.top, 12)
        }
        if model.photoFailed.contains(key) {
            Button { Task { await model.loadPhotos(place) } } label: {
                Label("Photos could not load. Tap to try again.", systemImage: "arrow.clockwise")
                    .font(LBSStyle.font(13, .semibold)).foregroundColor(.css(0xb42318))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func draftTile<Mark: View>(_ draft: LBSPhotoDraft, _ mark: Mark) -> some View {
        tile {
            ZStack {
                if let image = draft.thumb { Image(uiImage: image).resizable().scaledToFill().opacity(0.5) }
                mark
            }
        }
    }

    private func tile<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Color.css(0xe9f1fc).aspectRatio(1, contentMode: .fit)
            .overlay(content())
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }

    private func tab(_ type: String, on: Bool) -> some View {
        Button { model.recordTabs[key] = type } label: {
            Text("Record - " + type.uppercased()).font(LBSStyle.arial(13)).foregroundColor(on ? .css(0x32e65c) : .css(0x173b6c))
                .padding(.horizontal, 14).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.css(0x07110a) : Color.css(0xe9f1fc)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.css(0xb9d2f3)))
        }
        .buttonStyle(.plain)
    }

    private func panel(_ record: LBSRecord) -> some View {
        let note = (record.at.isEmpty ? "" : LBSDate.full(record.at)) + (record.by.isEmpty ? "" : " · Updated by: " + model.name(record.by))
        return VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(record.text.isEmpty ? "No saved record yet." : record.text)
                    .font(.custom("Courier New", fixedSize: 12)).foregroundColor(.css(0x32e65c)).textSelection(.enabled)
                    .fixedSize().padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.css(0x07110a)))
            if record.exists { Text(note).font(LBSStyle.font(10.8, .bold)).foregroundColor(LBSStyle.muted) }
        }
    }
}

/// A photo on the whole screen, with who added it.
private struct LBSPhotoView: View {
    @ObservedObject var model: LBSModel
    let photo: LBSPhoto
    let place: LBSPhotoCase
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failure = ""
    @State private var asking = false
    @State private var deleting = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = image { NotesZoom(image: image).ignoresSafeArea() } else if failure.isEmpty { ProgressView().tint(.white) }
            VStack(spacing: 10) {
                HStack {
                    button("trash", "Delete photo") { asking = true }.disabled(deleting)
                    Spacer()
                    button("xmark", "Close") { dismiss() }
                }
                Spacer()
                if !failure.isEmpty { note(failure) }
                note(LBSDate.full(photo.at) + " · " + model.name(photo.by))
            }
            .padding(14)
        }
        .task {
            do {
                let data = try await model.photoData(photo.id)
                image = UIImage(data: data)
                if image == nil { failure = "The photo could not load." }
            } catch { failure = error.localizedDescription }
        }
        .confirmationDialog("Delete this photo?", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { remove() }
        }
    }

    private func remove() {
        deleting = true
        Task {
            defer { deleting = false }
            do {
                try await model.deletePhoto(photo, place)
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(LBSStyle.font(13, .semibold)).foregroundColor(.white).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 8).background(Capsule().fill(Color.black.opacity(0.55)))
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                .frame(width: 44, height: 44).background(Circle().fill(Color.black.opacity(0.55)))
        }
        .accessibilityLabel(label)
    }
}

/// .sheet-detail-grid: small label over the value.
struct LBSFieldGrid: View {
    let fields: [(String, String)]
    let columns: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: columns), spacing: 8) {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in cell(field.0, field.1) }
        }
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label + ":").font(LBSStyle.font(columns == 1 ? 11 : 10, .bold)).foregroundColor(.css(0x7185a3))
            Text(value).font(LBSStyle.font(columns == 1 ? 13 : 14, columns == 1 ? .regular : .semibold)).foregroundColor(.css(0x172033))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(columns == 1 ? 12 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.css(0xf3f8ff)))
    }
}

private struct LBSBaggageFile: View {
    let file: LBSPassengerFile

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !file.summary.isEmpty { LBSFieldGrid(fields: file.summary, columns: 2) }
            if !file.bags.isEmpty { LBSBagCards(bags: file.bags) }
            if !file.details.isEmpty { LBSFieldGrid(fields: file.details, columns: 2) }
            ForEach(Array(file.damage.enumerated()), id: \.offset) { _, damage in damageView(damage) }
        }
    }

    private func damageView(_ damage: LBSDamage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Marked damage view · " + damage.tag).font(LBSStyle.font(12, .bold)).foregroundColor(.css(0x17467c))
            if let image = damage.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if let url = damage.url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else if phase.error != nil {
                        note("Image unavailable. Please reopen this record to retry.")
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
            } else { note("No saved marked image for this record.") }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted) }
}

/// BaggageGuide.cards.
private struct LBSBagCards: View {
    let bags: [LBSBag]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(bags.enumerated()), id: \.offset) { index, bag in card(index, bag) }
        }
    }

    private func codes(_ bag: LBSBag) -> [String] {
        bag.descriptors.components(separatedBy: ",").map { lbsTrim($0) }.filter { !$0.isEmpty }
    }

    private func line(_ bag: LBSBag) -> String {
        let short = codes(bag).map { $0.components(separatedBy: "-")[0] }.joined(separator: ", ")
        return [bag.color + "-" + bag.type, short, bag.description, bag.otherFeatures].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func isMaterial(_ code: String) -> Bool { BaggageGuide.descriptors.first { $0.code == code }?.group == "material" }

    private func card(_ index: Int, _ bag: LBSBag) -> some View {
        let material = codes(bag).filter { isMaterial($0) }
        let feature = codes(bag).filter { !isMaterial($0) }
        return VStack(alignment: .leading, spacing: 10) {
            (Text("Bag \(index + 1)   ").bold() + Text(bag.tag.isEmpty ? "Tag photo attached" : bag.tag).foregroundColor(.css(0x526e93)) + Text("   " + line(bag)))
                .font(LBSStyle.font(12)).foregroundColor(.css(0x17467c)).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                tile("Color", bag.color + " " + name(BaggageGuide.colors, bag.color), "color", [bag.color])
                tile("Type", bag.type + " " + name(BaggageGuide.types, bag.type), "type", [bag.type])
                tile("Material", text(material), "descriptor", material)
                tile("Feature", text(feature), "descriptor", feature)
            }
            if !bag.contents.isEmpty {
                Color.css(0xdce8f8).frame(height: 1)
                Text("Contents").font(LBSStyle.font(12, .bold)).foregroundColor(.css(0x17467c))
                ForEach(Array(bag.contents.enumerated()), id: \.offset) { _, content in
                    Text(content).font(LBSStyle.font(12)).foregroundColor(.css(0x172033)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func name(_ items: [BaggageGuideItem], _ code: String) -> String { items.first { $0.code == code }?.en ?? "" }

    private func text(_ codes: [String]) -> String {
        codes.isEmpty ? "—" : codes.map { $0.components(separatedBy: "-")[0] + " " + name(BaggageGuide.descriptors, $0) }.joined(separator: " · ")
    }

    private func tile(_ title: String, _ detail: String, _ kind: String, _ photos: [String]) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(photos, id: \.self) { code in
                    AsyncImage(url: BaggageGuide.photo(kind, code)) { image in image.resizable().scaledToFit() } placeholder: { Color.clear }
                }
            }
            .frame(width: 48, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(LBSStyle.font(12, .bold)).foregroundColor(.css(0x17467c))
                Text(detail).font(LBSStyle.font(11)).foregroundColor(.css(0x33445f)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.css(0xf8fbff)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.css(0xdce8f8)))
    }
}

// MARK: - Sheets

/// A light form page. The app is dark, and so is the page of a sheet unless the sheet itself says otherwise.
private struct LBSLightSheet: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, .light).preferredColorScheme(.light)
    }
}

private struct LBSPassengerSheet: View {
    @ObservedObject var model: LBSModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("Passenger Name", \.passengerName)
                    field("Email", \.email, keyboard: .emailAddress)
                    field("Phone", \.phone, keyboard: .phonePad)
                    field("Ticket Number", \.ticketNumber, keyboard: .numbersAndPunctuation)
                    if let error = model.passengerEdit?.error, !error.isEmpty {
                        Text(error).font(LBSStyle.font(14, .semibold)).foregroundColor(.css(0xb42318))
                    }
                    LBSPurpleButton(title: "Save", fill: true, busy: model.passengerEdit?.busy ?? false) { model.savePassengerEdit() }
                }
                .padding(20)
            }
            .navigationTitle("Edit passenger information")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { model.passengerEdit = nil } } }
        }
        .modifier(LBSLightSheet())
    }

    private func field(_ title: String, _ path: WritableKeyPath<LBSPassengerEdit, String>, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(LBSStyle.font(13, .bold)).foregroundColor(.css(0x475467))
            TextField("", text: Binding(get: { model.passengerEdit?[keyPath: path] ?? "" }, set: { model.passengerEdit?[keyPath: path] = $0 }))
                .font(LBSStyle.font(16)).keyboardType(keyboard).autocorrectionDisabled()
                .textInputAutocapitalization(keyboard == .emailAddress ? .never : .characters)
                .modifier(LBSInputBox())
        }
    }
}

private struct LBSDeliverySheet: View {
    @ObservedObject var model: LBSModel

    var body: some View {
        NavigationStack {
            ScrollView {
                if let edit = model.deliveryEdit {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            title("Collection / delivery method")
                            ForEach(LBSDeliveryEdit.methods, id: \.0) { method in choice(method.0, method.1, chosen: edit.method == method.0) }
                        }
                        if edit.method == "permanent" { address("Permanent address", \.permanentAddress) }
                        if edit.method == "temporary" {
                            address("Temporary address", \.temporaryAddress)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    title("Valid until (optional)")
                                    Spacer()
                                    if !edit.validUntil.isEmpty {
                                        Button("Clear") { model.deliveryEdit?.validUntil = "" }.font(LBSStyle.font(13, .bold))
                                    }
                                }
                                LBSDateField(text: binding(\.validUntil))
                            }
                        }
                        if !edit.error.isEmpty {
                            Text(edit.error).font(LBSStyle.font(14, .semibold)).foregroundColor(.css(0xb42318))
                        }
                        LBSPurpleButton(title: "Save", fill: true, busy: edit.busy) { model.saveDeliveryEdit() }
                    }
                    .padding(20)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit delivery information")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { model.deliveryEdit = nil } } }
        }
        .modifier(LBSLightSheet())
    }

    private func title(_ text: String) -> some View {
        Text(text).font(LBSStyle.font(13, .bold)).foregroundColor(.css(0x475467))
    }

    private func binding(_ path: WritableKeyPath<LBSDeliveryEdit, String>) -> Binding<String> {
        Binding(get: { model.deliveryEdit?[keyPath: path] ?? "" }, set: { model.deliveryEdit?[keyPath: path] = $0 })
    }

    private func choice(_ value: String, _ text: String, chosen: Bool) -> some View {
        Button {
            model.deliveryEdit?.method = value
            model.deliveryEdit?.error = ""
        } label: {
            HStack(spacing: 10) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle").font(.system(size: 20)).foregroundColor(chosen ? LBSStyle.blue : .css(0x98a2b3))
                Text(text).font(LBSStyle.font(15, .semibold)).foregroundColor(LBSStyle.purpleInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 11).fill(chosen ? Color.css(0xeef5ff) : Color.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(chosen ? LBSStyle.blue : Color.css(0xd9d3fb)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func address(_ text: String, _ path: WritableKeyPath<LBSDeliveryEdit, String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title(text)
            TextField("Street, city, state, ZIP", text: Binding(get: { model.deliveryEdit?[keyPath: path] ?? "" },
                                                                set: { model.deliveryEdit?[keyPath: path] = String($0.prefix(500)) }), axis: .vertical)
                .lineLimit(3...6).font(LBSStyle.font(16)).autocorrectionDisabled().textInputAutocapitalization(.words)
                .modifier(LBSInputBox())
        }
    }
}

private struct LBSPreviewSheet: View {
    @ObservedObject var model: LBSModel

    var body: some View {
        NavigationStack {
            Group {
                if let html = model.preview?.html {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.preview?.subject ?? "").font(LBSStyle.font(14, .bold)).padding(14)
                        LBSMailView(html: html)
                    }
                } else if let error = model.preview?.error {
                    Text(error).foregroundColor(.css(0xb42318)).padding(20)
                } else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(model.preview?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { model.preview = nil } } }
        }
        .modifier(LBSLightSheet())
    }
}

/// The email's HTML, without scripts.
private struct LBSMailView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadHTMLString("<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" + html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

// MARK: - Rush Bag, Missing Bag Report, Add Baggage, Baggage Chart

private enum LBSTool: String {
    case rush, missing, add, chart, email, shipment

    var title: String {
        switch self {
        case .rush: return "Rush Bag"
        case .missing: return "MISSING BAG REPORT"
        case .add: return "Add Baggage"
        case .chart: return "Baggage Identification Chart"
        case .email: return "Email"
        case .shipment: return "Shipment"
        }
    }

    var art: String {
        switch self {
        case .rush: return "worldtracer-tab"
        case .missing: return "missing-report-alert"
        case .add: return "add-baggage-tab"
        case .chart: return "baggage-chart-tab"
        case .email: return "email-tab"
        case .shipment: return "shipment-tab"
        }
    }

    /// The name of the part of /cbs-revision that changes with this section.
    var module: String? { [.rush, .missing, .shipment].contains(self) ? rawValue : nil }
}

struct LBSRushFlight: Identifiable {
    let id = UUID()
    var date = ""
    var number = ""
    var from = ""
    var to = ""

    static var standard: LBSRushFlight { LBSRushFlight(date: LBSDate.localToday, number: "MU586", from: "LAX", to: "PVG") }
}

struct LBSRushForm {
    var worldTracer = ""
    var original = ""
    var rush = ""
    var flights: [LBSRushFlight] = [.standard]
    /// The Missing Bag Report row this case is made from.
    var missingRow = ""

    init() {}

    fileprivate init(row: LBSRow) {
        worldTracer = lbsText(row["worldTracerFileNumber"])
        original = lbsText(row["originalTagNumber"])
        rush = lbsText(row["rushTagNumber"])
        flights = lbsDicts(row["flightRows"]).map {
            LBSRushFlight(date: lbsText($0["flightDate"]), number: lbsText($0["flightNumber"]), from: lbsText($0["from"]), to: lbsText($0["to"]))
        }
        if flights.isEmpty { flights = [LBSRushFlight()] }
    }

    /// What is still wrong with the form, as the web form's required fields and patterns.
    var problem: String? {
        for (name, value) in [("Original Tag Number", original), ("RUSH Tag Number", rush)] where !lbsIsBagTag(value) {
            return name + ": enter an airline code followed by 6 digits, for example DL123456, B6123456, or 3U515289."
        }
        for flight in flights where [flight.date, flight.number, flight.from, flight.to].contains(where: { lbsTrim($0).isEmpty }) {
            return "Please complete the date, flight number, From and To of every flight."
        }
        return nil
    }

    var payload: [String: Any] {
        ["worldTracerFileNumber": worldTracer, "originalTagNumber": lbsRushTag(original), "rushTagNumber": lbsRushTag(rush),
         "flightRows": flights.map { ["flightDate": $0.date, "flightNumber": $0.number, "from": $0.from, "to": $0.to] }]
    }
}

private struct LBSRushSheetItem: Identifiable {
    let id = UUID()
    /// Nil: a new case.
    var row: LBSRow?
}

private struct LBSAddTag: Identifiable {
    let id = UUID()
    var text = ""
}

private struct LBSAddForm {
    /// "" (search), "choice", "found", "inbound", "outbound", "exchange", "exchange-found"
    var mode = ""
    var tag = ""
    var record: LBSRow = [:]
    var onHand: LBSRow?
    var date = LBSDate.localToday
    var status = "Not load bags"
    var tags: [LBSAddTag] = []
    var bagType = "Passenger bag"
    var location = ""
    var rushTag = ""
    var rushTo = ""
    var ake = ""
    var worldTracer = ""
    var comment = ""
    var newTag = ""
    var onHandRow = ""
}

private func lbsIsBagTag(_ value: String) -> Bool { lbsMatch(lbsNormalizeTag(value), "^[A-Z0-9]{2}[0-9]{6}$", []) }

private func lbsRowNumbers(_ row: LBSRow) -> [Int] { (row["rowNumbers"] as? [Any] ?? []).compactMap { Int(lbsText($0)) } }

extension LBSModel {
    func openTool(_ next: LBSTool) {
        tool = next
        rushTag = ""
        rushNotice = ""
        notice = ""
        Task { await loadTool() }
        if next == .missing && !missingSynced {
            missingSynced = true
            Task { // the server reads the report emails in the background
                guard let response = try? await NativeAPI.request("/cbs-missing-bags/sync", method: "POST"), response.ok,
                      let data = response.json as? LBSRow else { return }
                missingRows = lbsMissingRows(lbsDicts(data["rows"]))
                missingLoad = .ready
            }
        }
    }

    func loadTool(force: Bool = false, silent: Bool = false) async {
        switch tool {
        case .rush: await loadRush(force: force, silent: silent)
        case .missing: await loadMissing(force: force, silent: silent)
        case .shipment: await loadShipments(force: force, silent: silent)
        default: break
        }
    }

    private func loadRush(force: Bool = false, silent: Bool = false) async {
        if !silent && rushRows.isEmpty { rushLoad = .loading("Loading cases...") }
        do {
            let data = try await readJSON("/cbs-worldtracer-cases" + (force ? "?refresh=1" : ""), fallback: "Rush Bag case lookup failed")
            rushRows = lbsDicts(data["rows"])
            rushLoad = .ready
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            if !silent { rushLoad = .failed(error.localizedDescription) }
        }
    }

    private func loadMissing(force: Bool = false, silent: Bool = false) async {
        if !silent && missingRows.isEmpty { missingLoad = .loading("Loading missing bags...") }
        do {
            let data = try await readJSON("/cbs-missing-bags" + (force ? "?refresh=1" : ""), fallback: "Missing bag report loading failed")
            missingRows = lbsMissingRows(lbsDicts(data["rows"]))
            missingLoad = .ready
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            if !silent { missingLoad = .failed(error.localizedDescription) }
        }
    }

    // MARK: Rush Bag

    func createRush() {
        guard !toolBusy else { return }
        if let problem = rushForm.problem { rushFailed = true; rushStatus = problem; return }
        let form = rushForm
        toolBusy = true
        rushFailed = false
        rushStatus = "Saving case..."
        Task {
            defer { toolBusy = false }
            do {
                _ = try await post("/cbs-worldtracer-cases", form.payload, fallback: "Rush Bag case save failed")
            } catch {
                rushError(error)
                return
            }
            // The case is saved from here on: a failed link must not send it a second time.
            rushForm = LBSRushForm()
            rushStatus = ""
            rushNoticeFailed = false
            rushNotice = "Rush Bag case created and saved."
            rushSheet = nil
            rushTag = ""
            pages["rush-bags"] = 1
            if !form.missingRow.isEmpty {
                do {
                    _ = try await post("/cbs-missing-bags", ["action": "link-rush", "identifier": form.missingRow, "worldTracerFileNumber": form.worldTracer],
                                       fallback: "Missing bag link failed")
                } catch {
                    if case NativeAPI.Failure.signedOut = error { onSignedOut?(); return }
                    rushNoticeFailed = true
                    rushNotice = "Rush Bag case saved, but the Missing Bag Report was not linked: " + error.localizedDescription
                }
            }
            await loadRush(silent: true)
        }
    }

    private func rushError(_ error: Error) {
        if case NativeAPI.Failure.signedOut = error { onSignedOut?(); return }
        rushFailed = true
        rushStatus = error.localizedDescription
    }

    func newRush() {
        rushFailed = false
        rushStatus = ""
        rushNotice = ""
        rushSheet = LBSRushSheetItem()
    }

    func editRush(_ row: LBSRow) {
        rushFailed = false
        rushStatus = ""
        rushNotice = ""
        rushEdit = LBSRushForm(row: row)
        rushSheet = LBSRushSheetItem(row: row)
    }

    func updateRush(_ row: LBSRow) {
        guard !toolBusy else { return }
        if let problem = rushEdit.problem { rushFailed = true; rushStatus = problem; return }
        var payload = rushEdit.payload
        payload["createdAt"] = lbsText(row["createdAt"])
        payload["rowNumbers"] = lbsRowNumbers(row)
        toolBusy = true
        rushFailed = false
        rushStatus = "Saving case..."
        Task {
            defer { toolBusy = false }
            do {
                _ = try await post("/cbs-worldtracer-cases/update", payload, fallback: "Rush Bag update failed")
                rushStatus = ""
                rushNoticeFailed = false
                rushNotice = "Rush Bag case updated."
                rushSheet = nil
                await loadRush(silent: true)
            } catch {
                rushError(error)
            }
        }
    }

    // MARK: Missing Bag Report

    func rushFromMissing(_ row: LBSRow) {
        var form = LBSRushForm()
        form.missingRow = lbsText(row["rowNumber"])
        form.original = lbsTrim(lbsText(row["bagTag"])).uppercased()
        rushForm = form
        rushFailed = true
        rushStatus = "Original tag number retained from the Missing Bag Report. Please update it to an airline code followed by 6 digits (for example MU123456)."
        openTool(.rush)
        rushSheet = LBSRushSheetItem()
    }

    func acknowledgeMissing(_ row: LBSRow) {
        guard !toolBusy else { return }
        toolBusy = true
        Task {
            defer { toolBusy = false }
            do {
                _ = try await post("/cbs-missing-bags", ["action": "acknowledge", "identifier": lbsText(row["rowNumber"])], fallback: "Acknowledge failed")
                await loadMissing(silent: true)
            } catch {
                fail(error)
            }
        }
    }

    // MARK: Add Baggage

    func searchAdd() {
        let tag = lbsNormalizeTag(addSearch)
        addSearch = tag
        addForm = LBSAddForm()
        guard lbsIsBagTag(tag) else { addFailed = true; addStatus = "Bag tag must match MU123456, B6123456, or 3U515289 format."; return }
        addFailed = false
        addStatus = "Searching \(tag)..."
        Task {
            do {
                let data = try await readJSON("/test-baggage/" + lbsEncode(tag), fallback: "Baggage lookup failed")
                await loadOpenOnHand()
                guard addSearch == tag else { return }
                var form = LBSAddForm()
                form.tag = tag
                if (data["found"] as? Bool) == true, let record = data["record"] as? LBSRow {
                    form.mode = "found"
                    form.record = record
                    form.onHand = openOnHand.first { lbsNormalizeTag(lbsText($0["bagTag"])) == lbsNormalizeTag(lbsText(record["bagTag"])) }
                } else {
                    form.mode = "choice"
                }
                addForm = form
                addStatus = ""
            } catch NativeAPI.Failure.signedOut {
                onSignedOut?()
            } catch {
                addFailed = true
                addStatus = error.localizedDescription
            }
        }
    }

    private func loadOpenOnHand() async {
        guard let data = try? await readJSON("/cbs-unresolved-baggage?view=open&group=on-hand", fallback: "On-hand baggage lookup failed") else { return }
        openOnHand = lbsDicts(data["rows"]).filter { !lbsHas($0["resolvedAt"]) }
    }

    func chooseAdd(_ mode: String) {
        addForm.mode = mode
        addForm.tags = [LBSAddTag(text: addForm.tag)]
        addForm.location = mode == "inbound" ? "Office" : ""
        addForm.newTag = mode == "exchange" ? addForm.tag : ""
        addForm.onHandRow = mode == "exchange-found" ? lbsText(addForm.onHand?["rowNumber"]) : ""
    }

    func cancelAdd() {
        addForm = LBSAddForm()
        addStatus = ""
    }

    func submitAdd() {
        guard !toolBusy else { return }
        let form = addForm
        let exchange = form.mode.hasPrefix("exchange")
        let rush = form.status == "Outbound rush"
        if exchange {
            guard !form.onHandRow.isEmpty else { alert = LBSAlert(message: "Select an On-hand tag."); return }
            guard lbsIsBagTag(form.newTag) else { alert = LBSAlert(message: "Bag tag must match MU123456, B6123456, or 3U515289 format."); return }
        } else {
            guard form.tags.allSatisfy({ lbsIsBagTag($0.text) }) else {
                alert = LBSAlert(message: "Each bag tag must match MU123456, B6123456, or 3U515289 format.")
                return
            }
            if form.mode == "outbound" {
                if form.status != "Not load bags" && lbsTrim(form.location).isEmpty { alert = LBSAlert(message: "Please enter the Current Location."); return }
                if rush && (!lbsIsBagTag(form.rushTag) || lbsTrim(form.rushTo).isEmpty || lbsTrim(form.ake).isEmpty) {
                    alert = LBSAlert(message: "Please enter the RUSH Tag Number (for example DL123456), Rush To Where and AKE Number.")
                    return
                }
            }
        }
        toolBusy = true
        Task {
            defer { toolBusy = false }
            let who = await lbsCurrentUpdater()
            guard !who.isEmpty else {
                alert = LBSAlert(message: "Your signed-in account could not be identified. Refresh the page and try again.")
                return
            }
            do {
                if exchange {
                    _ = try await post("/cbs-unresolved-baggage/\(lbsEncode(form.onHandRow))/update",
                                       ["action": "exchange", "newTagNumber": lbsNormalizeTag(form.newTag), "onHandRowNumber": form.onHandRow, "updatedBy": who],
                                       fallback: "On-hand baggage exchange failed")
                } else {
                    for tag in form.tags {
                        var payload: [String: Any] = ["bagTag": lbsNormalizeTag(tag.text), "date": form.date, "direction": form.mode, "submittedBy": who,
                                                      "flight": form.mode == "outbound" ? "MU586" : "MU583"]
                        if form.mode == "inbound" {
                            payload["bagType"] = form.bagType
                            payload["location"] = form.location
                            payload["rushTagNumber"] = ""
                        } else {
                            payload["status"] = form.status
                            payload["comment"] = form.comment
                            if form.status != "Not load bags" { payload["location"] = form.location }
                            payload["rushTagNumber"] = rush ? lbsRushTag(form.rushTag) : ""
                            payload["rushToWhere"] = rush ? form.rushTo : ""
                            payload["akeNumber"] = rush ? form.ake : ""
                            payload["worldTracerFileNumber"] = rush ? form.worldTracer : ""
                        }
                        _ = try await post("/test-baggage", payload, fallback: "Baggage save failed")
                        addForm.tags.removeAll { $0.id == tag.id } // saved: a retry sends only the rest
                    }
                }
                addForm = LBSAddForm()
                addSearch = ""
                show(.open)
            } catch {
                fail(error)
            }
        }
    }
}

/// One row per bag tag: handled reports first, then the newest (renderMissingReports).
private func lbsMissingRows(_ rows: [LBSRow]) -> [LBSRow] {
    func handled(_ row: LBSRow) -> Bool { lbsHas(row["acknowledgedAt"]) || lbsHas(row["caseCreatedAt"]) }
    func at(_ row: LBSRow) -> Double { LBSDate.millis(lbsText(row["sourceEmailDate"])) }
    var unique: [String: LBSRow] = [:]
    for row in rows {
        let tag = lbsTrim(lbsText(row["bagTag"])).uppercased()
        if tag.isEmpty { continue }
        guard let current = unique[tag] else { unique[tag] = row; continue }
        if (handled(row) && !handled(current)) || (handled(row) == handled(current) && at(row) > at(current)) { unique[tag] = row }
    }
    return unique.values.sorted { left, right in
        at(left) == at(right) ? lbsText(left["bagTag"]) < lbsText(right["bagTag"]) : at(left) > at(right)
    }
}

// MARK: Views

private struct LBSToolCard: View {
    @ObservedObject var model: LBSModel
    let tool: LBSTool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LBSArt(name: tool.art, size: 30)
                Text(tool.title).font(LBSStyle.font(tool == .missing || tool == .chart ? 20 : 26, .heavy)).foregroundColor(LBSStyle.ink)
                    .lineLimit(tool == .rush ? 1 : 2).minimumScaleFactor(0.8)
                if tool == .rush {
                    Spacer(minLength: 0)
                    LBSPurpleButton(title: "New", icon: "plus", size: 15) { model.newRush() }
                        .accessibilityLabel("New Rush Bag case")
                }
            }
            .padding(.bottom, 16)
            switch tool {
            case .rush: LBSRushSection(model: model)
            case .missing: LBSMissingSection(model: model)
            case .add: LBSAddSection(model: model)
            case .chart: LBSChartSection()
            case .email: LBSEmailSection(model: model)
            case .shipment: LBSShipmentSection(model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 18, leading: 14, bottom: 20, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.88), Color.css(0xf3f7fe, 0.88)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.11), radius: 13, x: 0, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
        .padding(.top, 12)
    }
}

struct LBSLabelled<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased()).font(LBSStyle.font(12, .black)).kerning(0.6).foregroundColor(.css(0x475467))
            content()
        }
    }
}

struct LBSTextInput: View {
    let title: String
    @Binding var text: String
    var placeholder = ""
    var suggestions: [String] = []
    var caps = true
    /// A bag tag number: with a scan icon in the field.
    var scans = false
    var onScan: () -> Void = {}

    var body: some View {
        LBSLabelled(title: title) {
            HStack(spacing: 6) {
                TextField(placeholder, text: $text)
                    .font(LBSStyle.font(16))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(caps ? .characters : .sentences)
                    .accessibilityLabel(title)
                if !suggestions.isEmpty {
                    Menu {
                        ForEach(suggestions, id: \.self) { item in Button(item) { text = item } }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 28)
                    }
                    .accessibilityLabel(title + " suggestions")
                }
                if scans {
                    BagTagScanButton(title: title, color: LBSStyle.blue) { text = $0; onScan() }
                        .padding(.vertical, -8).padding(.trailing, -12)
                }
            }
            .modifier(LBSInputBox())
        }
    }
}

struct LBSPlainButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(LBSStyle.font(14, .bold)).foregroundColor(LBSStyle.blue)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 16).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xbfd7f6)))
        }
        .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.45 : 1)
    }
}

struct LBSToolMessage: View {
    let text: String
    var failed = false

    var body: some View {
        if !text.isEmpty {
            Text(text).font(LBSStyle.font(14, failed ? .semibold : .regular)).foregroundColor(failed ? .css(0xb42318) : LBSStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LBSToolPager: View {
    @ObservedObject var model: LBSModel
    let key: String
    let page: Int
    let count: Int
    let summary: String

    var body: some View {
        if count > 1 {
            VStack(spacing: 10) {
                Text(summary).font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
                HStack(spacing: 10) {
                    LBSPlainButton(title: "Previous", disabled: page == 1) { model.turnPage(key, by: -1, pageCount: count) }
                    LBSPlainButton(title: "Next", disabled: page == count) { model.turnPage(key, by: 1, pageCount: count) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
        }
    }
}

struct LBSRushFields: View {
    @Binding var form: LBSRushForm

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LBSTextInput(title: "WorldTracer File Number (Optional)", text: $form.worldTracer, placeholder: "Can be added later")
            LBSTextInput(title: "Original Tag Number", text: $form.original, scans: true)
            LBSTextInput(title: "RUSH Tag Number", text: $form.rush, scans: true)
            HStack {
                Text("RUSH Itinerary").font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink)
                Spacer()
                LBSPlainButton(title: "+ Add Flight") { form.flights.append(LBSRushFlight()) }
            }
            ForEach($form.flights) { $flight in
                VStack(alignment: .leading, spacing: 12) {
                    LBSLabelled(title: "Date") { LBSDateField(text: $flight.date) }
                    LBSTextInput(title: "Flight Number", text: $flight.number, placeholder: "MU586")
                    HStack(alignment: .bottom, spacing: 10) {
                        LBSTextInput(title: "From", text: $flight.from, placeholder: "LAX")
                        LBSTextInput(title: "To", text: $flight.to, placeholder: "PVG")
                    }
                    LBSPlainButton(title: "Remove") { remove(flight.id) }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.css(0xf8fbff)))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0xc9d9ec)))
            }
        }
    }

    private func remove(_ id: UUID) {
        if form.flights.count > 1 { form.flights.removeAll { $0.id == id } } else { form.flights = [LBSRushFlight()] }
    }
}

private struct LBSRushSection: View {
    @ObservedObject var model: LBSModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LBSToolMessage(text: model.rushNotice, failed: model.rushNoticeFailed)
            switch model.rushLoad {
            case .loading(let text): LBSToolMessage(text: text)
            case .failed(let text): LBSToolMessage(text: text, failed: true)
            case .ready:
                let rows = model.rushTag.isEmpty ? model.rushRows : model.rushRows.filter { row in
                    [row["originalTagNumber"], row["rushTagNumber"]].contains { lbsNormalizedRushTag(lbsText($0)) == model.rushTag }
                }
                let page = model.paginate(rows, key: "rush-bags")
                if model.rushRows.isEmpty { LBSToolMessage(text: "No Rush Bag cases yet.") }
                ForEach(Array(page.rows.enumerated()), id: \.offset) { _, row in card(row) }
                LBSToolPager(model: model, key: "rush-bags", page: page.pagination.page, count: page.pagination.pageCount,
                             summary: "Page \(page.pagination.page) of \(page.pagination.pageCount) · \(page.pagination.total) records")
                if !model.rushTag.isEmpty { LBSPlainButton(title: "All Rush Bag Cases") { model.openTool(.rush) } }
            }
        }
    }

    private func card(_ row: LBSRow) -> some View {
        LBSPanel {
            VStack(alignment: .leading, spacing: 10) {
                line("WorldTracer #", lbsText(row["worldTracerFileNumber"]))
                line("Original Tag", lbsText(row["originalTagNumber"]))
                line("RUSH Tag", lbsText(row["rushTagNumber"]))
                ForEach(Array(lbsDicts(row["flightRows"]).enumerated()), id: \.offset) { _, flight in
                    Text([dash(flight["flightDate"]), dash(flight["flightNumber"]), dash(flight["from"]) + " – " + dash(flight["to"])].joined(separator: "   "))
                        .font(LBSStyle.font(13, .heavy)).foregroundColor(.css(0x344054))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.css(0xeef4ff)))
                }
                LBSPlainButton(title: "Update") { model.editRush(row) }
            }
        }
    }

    private func dash(_ value: Any?) -> String { lbsHas(value) ? lbsText(value) : "-" }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
            Spacer(minLength: 8)
            Text(value.isEmpty ? "-" : value).font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.ink)
            LBSCopyButton(text: value)
        }
    }
}

/// A new Rush Bag case, or the update of one, on its own page over the list.
private struct LBSRushSheet: View {
    @ObservedObject var model: LBSModel
    let row: LBSRow?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LBSRushFields(form: row == nil ? $model.rushForm : $model.rushEdit)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            // Always in sight, however many flights there are.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    LBSToolMessage(text: model.rushStatus, failed: model.rushFailed)
                    LBSPurpleButton(title: row == nil ? "Create Case" : "Save Update", size: 16, height: 50, fill: true, busy: model.toolBusy) {
                        if let row = row { model.updateRush(row) } else { model.createRush() }
                    }
                }
                .padding(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
                .background(Color.white.ignoresSafeArea(edges: .bottom))
                .overlay(alignment: .top) { Color.css(0xdfe7f3).frame(height: 1) }
            }
            .background(Color.css(0xf3f7fd).ignoresSafeArea())
            .navigationTitle(row == nil ? "New Rush Bag" : "Update Rush Bag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { model.rushSheet = nil }.disabled(model.toolBusy) } }
        }
        .interactiveDismissDisabled(model.toolBusy)
        .modifier(LBSLightSheet())
    }
}

private struct LBSMissingSection: View {
    @ObservedObject var model: LBSModel

    /// One page per month, newest first.
    private var months: [(key: String, rows: [LBSRow])] {
        let groups = Dictionary(grouping: model.missingRows) { row in
            LBSDate.parse(lbsText(row["sourceEmailDate"])).map { LBSDate.monthKey($0) } ?? ""
        }
        return groups.keys.sorted(by: >).map { (key: $0, rows: groups[$0] ?? []) }
    }

    private func days(_ rows: [LBSRow]) -> [(key: String, rows: [LBSRow])] {
        let groups = Dictionary(grouping: rows) { row in
            LBSDate.parse(lbsText(row["sourceEmailDate"])).map { LBSDate.ymdText($0) } ?? ""
        }
        return groups.keys.sorted(by: >).map { (key: $0, rows: groups[$0] ?? []) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let phone = URL(string: "tel:+14243121860") {
                Link(destination: phone) {
                    HStack(spacing: 9) {
                        Image(systemName: "iphone")
                        Text("LAXTEC: 424-312-1860")
                    }
                    .font(LBSStyle.font(16, .black)).foregroundColor(LBSStyle.blue)
                }
            }
            switch model.missingLoad {
            case .loading(let text): LBSToolMessage(text: text)
            case .failed(let text): LBSToolMessage(text: text, failed: true)
            case .ready:
                let all = months
                if all.isEmpty {
                    LBSToolMessage(text: "No MU missing bag rows found.")
                } else {
                    let page = min(max(1, model.pages["missing-reports"] ?? 1), all.count)
                    let month = all[page - 1]
                    ForEach(days(month.rows), id: \.key) { day in
                        Text(heading(day.key)).font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.ink).padding(.top, 6)
                        ForEach(Array(day.rows.enumerated()), id: \.offset) { _, row in card(row) }
                    }
                    LBSToolPager(model: model, key: "missing-reports", page: page, count: all.count,
                                 summary: (month.key.isEmpty ? "Date unavailable" : LBSDate.monthName(month.key)) + " · \(month.rows.count) records")
                }
            }
        }
    }

    private func heading(_ key: String) -> String {
        guard let date = LBSDate.ymdDate(key) else { return "Date unavailable" }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.dateFormat = "M/d/yyyy, EEEE"
        return (key == LBSDate.localToday ? "Today · " : "") + out.string(from: date)
    }

    private func card(_ row: LBSRow) -> some View {
        let acknowledged = lbsHas(row["acknowledgedAt"]), created = lbsHas(row["caseCreatedAt"])
        let open = !acknowledged && !created
        let linked = (row["linkedCaseUpdated"] as? Bool) == true
        let status = acknowledged ? "Acknowledged" : created ? (linked ? "Updated" : "Rush Created") : "Open"
        return LBSPanel(border: open ? .css(0xf2c94c) : .css(0xe6ecf7)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(lbsText(row["bagTag"])).font(LBSStyle.arial(20)).foregroundColor(LBSStyle.ink)
                    LBSCopyButton(text: lbsText(row["bagTag"]))
                    Spacer(minLength: 6)
                    Text(status).font(LBSStyle.font(12, .heavy)).foregroundColor(open ? .css(0x7a5d00) : .css(0x067647))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(open ? Color.css(0xfdf0c0) : Color.css(0xdcf7e9)))
                }
                line("Passenger", row["passengerName"])
                line("Destination", row["destination"])
                if open {
                    HStack(spacing: 10) {
                        LBSPurpleButton(title: "Create Rush", height: 40) { model.rushFromMissing(row) }
                        LBSPlainButton(title: "Acknowledge", disabled: model.toolBusy) { model.acknowledgeMissing(row) }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func line(_ title: String, _ value: Any?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(LBSStyle.font(13)).foregroundColor(LBSStyle.muted)
            Spacer(minLength: 10)
            Text(lbsHas(value) ? lbsText(value) : "-").font(LBSStyle.font(14, .semibold)).foregroundColor(LBSStyle.ink).multilineTextAlignment(.trailing)
        }
    }
}

private struct LBSAddSection: View {
    @ObservedObject var model: LBSModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LBSTextInput(title: "Bag Tag Number", text: $model.addSearch, placeholder: "MU123456", scans: true) { model.searchAdd() }
            LBSPurpleButton(title: "Search", fill: true) { model.searchAdd() }
            LBSToolMessage(text: model.addStatus, failed: model.addFailed)
            if !model.addForm.mode.isEmpty {
                LBSPanel { VStack(alignment: .leading, spacing: 14) { panel } }
            }
        }
    }

    @ViewBuilder private var panel: some View {
        let form = model.addForm
        Text(form.mode == "exchange-found" ? "Exchange On-hand Tag" : form.tag).font(LBSStyle.arial(22)).foregroundColor(LBSStyle.ink)
        switch form.mode {
        case "choice":
            LBSToolMessage(text: "No matching bag found. Choose how to add this new tag.")
            HStack(spacing: 8) {
                LBSPurpleButton(title: "Inbound", size: 13, height: 40) { model.chooseAdd("inbound") }
                LBSPurpleButton(title: "Outbound", size: 13, height: 40) { model.chooseAdd("outbound") }
            }
            LBSPurpleButton(title: "Exchange", size: 13, height: 40) { model.chooseAdd("exchange") }
        case "found": found(form)
        case "inbound": inbound
        case "outbound": outbound(form)
        default: exchange(form)
        }
    }

    private func dash(_ value: Any?) -> String { lbsHas(value) ? lbsText(value) : "-" }

    @ViewBuilder private func found(_ form: LBSAddForm) -> some View {
        let record = form.record
        Text([dash(record["direction"]), dash(record["flight"]), dash(record["date"])].joined(separator: " · "))
            .font(LBSStyle.font(15, .semibold)).foregroundColor(LBSStyle.ink)
        LBSToolMessage(text: [lbsFirst(record, "bagType", "status"), lbsText(record["location"])].filter { !$0.isEmpty }.joined(separator: " · "))
        if let onHand = form.onHand {
            VStack(alignment: .leading, spacing: 8) {
                Text("Current Open On-hand").font(LBSStyle.font(14, .heavy))
                Text("Tag: " + lbsText(onHand["bagTag"])).font(LBSStyle.font(14, .semibold))
                Text(dash(lbsFirst(onHand, "bagType", "status")) + " · " + dash(onHand["location"])).font(LBSStyle.font(14))
                LBSPurpleButton(title: "Exchange tag", height: 40) { model.chooseAdd("exchange-found") }
            }
            .foregroundColor(LBSStyle.ink)
        }
        LBSPlainButton(title: "Search Another Bag") { model.addSearch = ""; model.cancelAdd() }
    }

    private var date: some View { LBSLabelled(title: "Date") { LBSDateField(text: $model.addForm.date) } }

    private func menu(_ title: String, _ values: [String], _ value: Binding<String>) -> some View {
        LBSLabelled(title: title) {
            LBSMenuField(options: lbsPlainOptions(nil, values), value: value.wrappedValue) { value.wrappedValue = $0 }
        }
    }

    @ViewBuilder private var inbound: some View {
        date
        menu("Bag Type", ["Passenger bag", "Inbound rush", "Co-mail"], $model.addForm.bagType)
        menu("Current Location", ["Office", "Transfer"], $model.addForm.location)
        buttons("Submit")
    }

    @ViewBuilder private func outbound(_ form: LBSAddForm) -> some View {
        date
        menu("Type", ["Not load bags", "Outbound rush", "Gate bag"], $model.addForm.status)
        if form.status != "Not load bags" {
            LBSTextInput(title: "Current Location", text: $model.addForm.location, suggestions: ["Office", "Transfer", "CBS"], caps: false)
        }
        ForEach($model.addForm.tags) { $tag in
            HStack(alignment: .bottom, spacing: 8) {
                LBSTextInput(title: "Bag Tag Number", text: $tag.text, scans: true)
                if tag.id == form.tags.first?.id {
                    LBSPlainButton(title: "+") { model.addForm.tags.append(LBSAddTag()) }.accessibilityLabel("Add another bag tag")
                } else {
                    LBSPlainButton(title: "−") { model.addForm.tags.removeAll { $0.id == tag.id } }.accessibilityLabel("Remove bag tag")
                }
            }
        }
        if form.status == "Outbound rush" {
            LBSTextInput(title: "RUSH Tag Number", text: $model.addForm.rushTag, scans: true)
            LBSTextInput(title: "Rush To Where", text: $model.addForm.rushTo)
            LBSTextInput(title: "AKE Number", text: $model.addForm.ake)
            LBSTextInput(title: "WorldTracer File Number", text: $model.addForm.worldTracer)
        }
        LBSTextInput(title: "Comment", text: $model.addForm.comment,
                     suggestions: ["Expected", "Not Received", "Force loaded", "Gate Bag", "Bag Delete and Add back", "Passenger Showed Up, but baggage not received"],
                     caps: false)
        buttons("Submit")
    }

    @ViewBuilder private func exchange(_ form: LBSAddForm) -> some View {
        if form.mode == "exchange-found" {
            Text("Current Open On-hand: " + lbsText(form.onHand?["bagTag"])).font(LBSStyle.font(15, .semibold)).foregroundColor(LBSStyle.ink)
            LBSTextInput(title: "New Tag Number", text: $model.addForm.newTag, placeholder: "MU123456", scans: true)
        } else {
            LBSLabelled(title: "Select Current Open On-hand") {
                Menu {
                    ForEach(Array(model.openOnHand.enumerated()), id: \.offset) { _, row in
                        Button(onHandText(row)) { model.addForm.onHandRow = lbsText(row["rowNumber"]) }
                    }
                } label: {
                    HStack {
                        Text(model.openOnHand.first { lbsText($0["rowNumber"]) == form.onHandRow }.map(onHandText) ?? "Select an On-hand tag")
                            .font(LBSStyle.font(16)).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    }
                    .modifier(LBSInputBox())
                }
                .disabled(model.openOnHand.isEmpty)
            }
            if model.openOnHand.isEmpty { LBSToolMessage(text: "There are no Open On-hand cases available to exchange.", failed: true) }
        }
        buttons("Exchange")
    }

    private func onHandText(_ row: LBSRow) -> String {
        let type = lbsFirst(row, "bagType", "status")
        return lbsText(row["bagTag"]) + " · " + (type.isEmpty ? "On-hand" : type) + " · " + dash(row["location"])
    }

    private func buttons(_ title: String) -> some View {
        HStack(spacing: 10) {
            LBSPurpleButton(title: title, busy: model.toolBusy) { model.submitAdd() }
            LBSPlainButton(title: "Back", disabled: model.toolBusy) { model.cancelAdd() }
        }
    }
}

/// The colours, types and descriptive elements (baggage-guide.js) and the IATA charts.
private struct LBSChartSection: View {
    @State private var showCharts = false
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(lbsGuideGroups, id: \.title) { group in
                Text(group.title).font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(group.items, id: \.code) { item in
                        VStack(spacing: 5) {
                            AsyncImage(url: BaggageGuide.photo(group.kind, item.code)) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Color.clear }
                                .frame(height: 72)
                            Text(lbsReplace(item.code, "-.*", "", [])).font(LBSStyle.arial(15)).foregroundColor(LBSStyle.ink)
                            Text(item.en).font(LBSStyle.font(11)).foregroundColor(LBSStyle.muted).multilineTextAlignment(.center)
                                .lineLimit(3).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140, alignment: .top)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0xe6ecf7)))
                    }
                }
            }
            DisclosureGroup("IATA reference charts", isExpanded: $showCharts) {
                VStack(alignment: .leading, spacing: 18) {
                    chart("Luggage / Bags", "11_01")
                    chart("Miscellaneous Articles", "11_02")
                }
                .padding(.top, 12)
            }
            .font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.ink)
        }
    }

    @ViewBuilder private func chart(_ title: String, _ name: String) -> some View {
        if let url = URL(string: AppScope.site + "/assets/640653098-BAGGAGE-CHART-" + name + ".png") {
            Link(destination: url) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(LBSStyle.font(15, .black)).foregroundColor(LBSStyle.blue)
                    AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }
}

private var lbsGuideGroups: [(title: String, kind: String, items: [BaggageGuideItem])] {
    func types(_ group: String) -> [BaggageGuideItem] { BaggageGuide.types.filter { $0.group == group } }
    return [("Colors", "color", BaggageGuide.colors), ("Zippered bags", "type", types("zipped")), ("Un-zippered bags", "type", types("unzipped")),
            ("Miscellaneous articles", "type", types("other")), ("Descriptive elements", "descriptor", BaggageGuide.descriptors)]
}

// MARK: - Email, Shipment, baggage details

private let lbsEmailActions: [LBSOption] = [
    LBSOption(value: "sent_open_bag_authorization_to_pvg", label: "Sent Open Bag Authorization to PVG"),
    LBSOption(value: "contact_pax_pickup_bags", label: "Pick-up Bags - available"),
    LBSOption(value: "pickup_wrong_bags", label: "Pick up Wrong bags"),
    LBSOption(value: "baggage_picked_up_by_another_passenger", label: "Reason: Baggage Picked Up by Another Passenger"),
    LBSOption(value: "pickup_bags_future_available", label: "Pick-up Bags - future available"),
    LBSOption(value: "baggage_transfer_status_eta", label: "Baggage transfer status update - ETA"),
    LBSOption(value: "baggage_pickup_delivery_method_confirmation", label: "Baggage Pick-Up / Delivery Method Confirmation"),
    LBSOption(value: "require_open_bag_authorization_pvg", label: "Sent authorization form to passenger"),
    LBSOption(value: "baggage_open_by_customs", label: "Explanation - Baggage Open by Custom")
]

private struct LBSEmailForm {
    var action = "sent_open_bag_authorization_to_pvg"
    var emailTo = "pd-bag-intl@ceair.com"
    var fileName = ""
    var fileType = ""
    var fileData: Data?
    var passengerEmail = ""
    var worldTracer = ""
    var arrival = ""
    var available = ""
    var language = "en"

    var isPVG: Bool { action == "sent_open_bag_authorization_to_pvg" }
    var needsFileNumber: Bool {
        ["pickup_bags_future_available", "baggage_transfer_status_eta", "baggage_pickup_delivery_method_confirmation",
         "require_open_bag_authorization_pvg"].contains(action)
    }
    var needsArrival: Bool { action == "baggage_transfer_status_eta" }
    var needsAvailable: Bool { action == "pickup_bags_future_available" }

    var problem: String? {
        if isPVG { return fileData == nil ? "Please attach the signed Letter of Authorization file." : nil }
        if !lbsMatch(lbsTrim(passengerEmail), "^[^@\\s]+@[^@\\s]+$", []) { return "Please enter the passenger email address." }
        if needsFileNumber && lbsTrim(worldTracer).isEmpty { return "Please enter the WorldTracer File Number." }
        if needsArrival && arrival.isEmpty { return "Please select the estimated arrival date." }
        if needsAvailable && available.isEmpty { return "Please select the available starting date." }
        return nil
    }

    var payload: [String: Any] {
        var out: [String: Any] = ["emailAction": action]
        if isPVG {
            out["emailTo"] = emailTo
            out["attachments"] = [["filename": fileName, "mimeType": fileType, "contentBase64": fileData?.base64EncodedString() ?? "",
                                   "attachmentType": "letterOfAuthorization"]]
            return out
        }
        out["passengerEmail"] = lbsTrim(passengerEmail)
        out["language"] = language
        if needsFileNumber { out["worldTracerFileNumber"] = worldTracer }
        if needsArrival { out["estimatedArrivalTime"] = arrival }
        if needsAvailable { out["availableDate"] = available }
        return out
    }
}

/// shipmentPriceText: "1234.50" → "$1,234.50".
private func lbsPriceText(_ price: String) -> String {
    guard let amount = Double(price) else { return price }
    let format = NumberFormatter()
    format.locale = Locale(identifier: "en_US")
    format.numberStyle = .decimal
    format.minimumFractionDigits = 2
    format.maximumFractionDigits = 2
    return "$" + (format.string(from: NSNumber(value: amount)) ?? price)
}

private struct LBSShipment: Identifiable {
    let id: String
    let row: LBSRow
    /// From /cbs-unresolved-baggage: its row number is not a passenger case number.
    let onHand: Bool
    let category: String
    let method: String
    let date: String
    let bdo: String
    let invoice: String
    let price: String

    /// shipmentDetails: the latest shipping event with a known courier.
    init?(row: LBSRow, onHand: Bool) {
        let history: [LBSEvent] = lbsDicts(row["history"]).flatMap { lbsDicts($0["updateEvents"]) }.map { event in
            var at = lbsFirst(event, "at", "updatedAt")
            if at.isEmpty { at = lbsFirst(row, "updatedAt", "submittedAt") }
            return LBSEvent(key: lbsTrackingKey(lbsFirst(event, "key", "status", "title")), title: lbsText(event["title"]), at: at, by: "",
                            fields: lbsFields(event["fields"]))
        }
        let events = (lbsEvents(row) + history).filter { $0.key == "shipping" }
        guard let event = events.enumerated().max(by: { left, right in
            let a = LBSDate.millis(left.element.at), b = LBSDate.millis(right.element.at)
            return a == b ? left.offset < right.offset : a < b
        })?.element else { return nil }
        let fields = lbsFieldMap(event.fields)
        let raw = ["Shipping Method", "Delivery method", "Delivery Method"].compactMap { fields[$0] }.first { !$0.isEmpty } ?? ""
        let label = lbsMatch(lbsTrim(raw), "^MBI\\b") ? "MBI DELIVERY" : raw
        if lbsMatch(label, "^ADC\\b") { category = "adc" } else if lbsMatch(label, "^MBI\\b") { category = "mbi" }
        else if lbsMatch(label, "FedEx") { category = "fedex" } else { return nil }
        method = label
        date = event.at.isEmpty ? lbsFirst(row, "updatedAt", "submittedAt") : event.at
        bdo = event.fields.first { $0.0.uppercased() == "BDO" }?.1 ?? ""
        invoice = lbsTrim(fields["Invoice Number"] ?? "")
        price = lbsPriceText(lbsTrim(fields["Price"] ?? ""))
        self.row = row
        self.onHand = onHand
        id = (onHand ? "onhand-" : "case-") + lbsText(row["rowNumber"])
    }
}

private struct LBSBagEdit: Identifiable {
    struct Bag: Identifiable {
        let id = UUID()
        var tag = ""
        var color = ""
        var type = ""
        var descriptors: [String] = []
        var description = ""
        var otherFeatures = ""
    }

    let id = UUID()
    let rowNumber: String
    var bags: [Bag]
    var error = ""
    var busy = false
}

extension LBSModel {
    // MARK: Email

    func sendEmail() {
        guard !toolBusy else { return }
        if let problem = emailForm.problem { emailFailed = true; emailStatus = problem; return }
        let payload = emailForm.payload
        toolBusy = true
        emailFailed = false
        emailStatus = "Sending..."
        Task {
            defer { toolBusy = false }
            do {
                _ = try await post("/cbs-email", payload, fallback: "Email failed")
                emailForm = LBSEmailForm()
                emailStatus = "Email sent."
            } catch NativeAPI.Failure.signedOut {
                onSignedOut?()
            } catch {
                emailFailed = true
                emailStatus = error.localizedDescription
            }
        }
    }

    func attachAuthorization(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            emailForm.fileData = try Data(contentsOf: url)
            emailForm.fileName = url.lastPathComponent
            emailForm.fileType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            emailStatus = ""
        } catch {
            emailFailed = true
            emailStatus = "The authorization file could not be read."
        }
    }

    // MARK: Shipment

    func loadShipments(force: Bool = false, silent: Bool = false) async {
        if !silent && shipments.isEmpty { shipmentLoad = .loading("Loading shipments...") }
        do {
            let query = "?view=shipment" + (force ? "&refresh=1" : "")
            async let cases = readJSON("/cbs-cases" + query, fallback: "Case lookup failed")
            async let onHand = readJSON("/cbs-unresolved-baggage" + query, fallback: "On-hand baggage lookup failed")
            let (first, second) = try await (cases, onHand)
            shipments = lbsDicts(first["rows"]).compactMap { LBSShipment(row: $0, onHand: false) }
                + lbsDicts(second["rows"]).compactMap { LBSShipment(row: $0, onHand: true) }
            shipmentLoad = .ready
        } catch NativeAPI.Failure.signedOut {
            onSignedOut?()
        } catch {
            if !silent { shipmentLoad = .failed(error.localizedDescription) }
        }
    }

    // MARK: Baggage details

    func editBaggage(_ row: LBSRow) {
        var bags = lbsBags(row).map { bag in
            LBSBagEdit.Bag(tag: bag.tag, color: bag.color, type: bag.type,
                           descriptors: bag.descriptors.components(separatedBy: ",").map { lbsTrim($0) }.filter { !$0.isEmpty },
                           description: bag.description, otherFeatures: bag.otherFeatures)
        }
        if bags.isEmpty { bags = [LBSBagEdit.Bag(tag: lbsText(row["bagTag"]))] }
        bagEdit = LBSBagEdit(rowNumber: lbsText(row["rowNumber"]), bags: bags)
    }

    func saveBagEdit() {
        guard let edit = bagEdit, !edit.busy else { return }
        if edit.bags.contains(where: { $0.color.isEmpty || $0.type.isEmpty }) { bagEdit?.error = "Please select the color and type of every bag."; return }
        if edit.bags.contains(where: { $0.descriptors.count > 3 }) { bagEdit?.error = "Select up to 3 descriptive elements per bag."; return }
        bagEdit?.busy = true
        bagEdit?.error = ""
        let bags: [[String: String]] = edit.bags.map { bag in
            ["tag": bag.tag, "color": bag.color, "type": bag.type, "descriptors": bag.descriptors.joined(separator: ","),
             "description": bag.description, "otherFeatures": bag.otherFeatures]
        }
        Task {
            let updatedBy = await lbsCurrentUpdater()
            do {
                _ = try await post("/cbs-cases/\(lbsEncode(edit.rowNumber))/update",
                                   ["type": "baggage", "bagIdentifications": bags, "updatedBy": updatedBy], fallback: "Save failed")
                bagEdit = nil
                await loadCases()
            } catch NativeAPI.Failure.signedOut {
                onSignedOut?()
            } catch {
                bagEdit?.busy = false
                bagEdit?.error = error.localizedDescription
            }
        }
    }
}

private struct LBSEmailSection: View {
    @ObservedObject var model: LBSModel
    @State private var picking = false

    var body: some View {
        let form = model.emailForm
        VStack(alignment: .leading, spacing: 16) {
            LBSLabelled(title: "Subject") {
                LBSMenuField(options: lbsEmailActions, value: form.action) { model.emailForm.action = $0; model.emailStatus = "" }
            }
            if form.isPVG {
                LBSLabelled(title: "Email To") {
                    LBSMenuField(options: lbsPlainOptions(nil, ["pd-bag-intl@ceair.com", "pd-bag-dom@ceair.com"]), value: form.emailTo) { model.emailForm.emailTo = $0 }
                }
                Button { picking = true } label: {
                    VStack(spacing: 6) {
                        Image(systemName: form.fileData == nil ? "plus" : "checkmark").font(.system(size: 24, weight: .bold))
                        Text("Letter of Authorization").font(LBSStyle.font(15, .heavy))
                        Text(form.fileName.isEmpty ? "Select the signed file" : form.fileName).font(LBSStyle.font(13)).lineLimit(2)
                    }
                    .foregroundColor(LBSStyle.blue)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.css(0xf8fbff)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0x9dbbe3), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                }
                .buttonStyle(.plain)
                .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { model.attachAuthorization($0) }
            } else {
                LBSLabelled(title: "Email To") {
                    TextField("Passenger email address", text: $model.emailForm.passengerEmail)
                        .font(LBSStyle.font(16)).keyboardType(.emailAddress)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .modifier(LBSInputBox())
                }
                if form.needsFileNumber {
                    LBSTextInput(title: "WorldTracer File Number", text: $model.emailForm.worldTracer, placeholder: "WorldTracer file number")
                }
                if form.needsArrival { LBSLabelled(title: "Estimated arrival date") { LBSDateField(text: $model.emailForm.arrival) } }
                if form.needsAvailable { LBSLabelled(title: "Available starting date") { LBSDateField(text: $model.emailForm.available) } }
                LBSLabelled(title: "Language") {
                    LBSMenuField(options: [LBSOption(value: "en", label: "English"), LBSOption(value: "zh", label: "中文")], value: form.language) {
                        model.emailForm.language = $0
                    }
                }
            }
            LBSToolMessage(text: model.emailStatus, failed: model.emailFailed)
            LBSPurpleButton(title: "Send", fill: true, busy: model.toolBusy) { model.sendEmail() }
        }
    }
}

private struct LBSShipmentSection: View {
    @ObservedObject var model: LBSModel
    @State private var method = "adc"

    private func month(_ item: LBSShipment) -> String { LBSDate.parse(item.date).map { LBSDate.monthKey($0) } ?? "" }
    private func monthTitle(_ key: String) -> String { key.isEmpty ? "Date unavailable" : LBSDate.monthName(key) }

    var body: some View {
        let query = lbsTrim(model.shipmentSearch).lowercased()
        let found = model.shipments.filter { query.isEmpty || (lbsRowSearchText($0.row) + " " + $0.method).lowercased().contains(query) }
        let groups = Dictionary(grouping: found) { month($0) }
        let months = groups.keys.sorted(by: >)
        let page = min(max(1, model.pages["shipments"] ?? 1), max(1, months.count))
        let key = months.isEmpty ? "" : months[page - 1]
        let rows = groups[key] ?? []
        let shown = rows.filter { $0.category == method }.sorted { LBSDate.millis($0.date) > LBSDate.millis($1.date) }
        VStack(alignment: .leading, spacing: 14) {
            if !months.isEmpty {
                Menu {
                    ForEach(Array(months.enumerated()), id: \.offset) { index, item in
                        Button(monthTitle(item)) { model.pages["shipments"] = index + 1 }
                    }
                } label: {
                    HStack {
                        Image(systemName: "calendar")
                        Text(monthTitle(key))
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                    }
                    .font(LBSStyle.font(15, .semibold)).foregroundColor(.css(0x142f59))
                    .padding(.horizontal, 14).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xcfdaea)))
                }
            }
            HStack {
                TextField("Search case / bag tag...", text: $model.shipmentSearch)
                    .font(LBSStyle.font(16)).foregroundColor(.css(0x142f59))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onChange(of: model.shipmentSearch) { _ in model.pages["shipments"] = 1 }
                Image(systemName: "magnifyingglass").foregroundColor(.css(0x526e93))
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0xcfdaea)))
            HStack(spacing: 8) {
                stat("adc", "ADC", rows, ink: 0x12654e, fill: 0xe9f8f0, line: 0xbfe8d3)
                stat("mbi", "MBI", rows, ink: 0x8a6500, fill: 0xfff5c7, line: 0xead88a)
                stat("fedex", "FedEx", rows, ink: 0x6941c6, fill: 0xf2edff, line: 0xd7c8f2)
            }
            switch model.shipmentLoad {
            case .loading(let text): LBSToolMessage(text: text)
            case .failed(let text): LBSToolMessage(text: text, failed: true)
            case .ready:
                if shown.isEmpty { LBSToolMessage(text: "No matching shipped cases for this courier in the selected month.") }
                ForEach(shown) { item in card(item) }
                LBSToolPager(model: model, key: "shipments", page: page, count: months.count, summary: monthTitle(key) + " · \(rows.count) records")
            }
        }
    }

    private func stat(_ key: String, _ title: String, _ rows: [LBSShipment], ink: UInt32, fill: UInt32, line: UInt32) -> some View {
        Button { method = key } label: {
            VStack(spacing: 6) {
                Text(title).font(LBSStyle.arial(15)).lineLimit(1)
                Text(String(rows.filter { $0.category == key }.count)).font(LBSStyle.arial(30)).lineLimit(1).minimumScaleFactor(0.5)
            }
            .foregroundColor(.css(ink))
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.css(fill)))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(method == key ? Color.css(ink) : Color.css(line), lineWidth: method == key ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(method == key ? .isSelected : [])
    }

    private func card(_ item: LBSShipment) -> some View {
        let fedex = item.category == "fedex"
        let day = LBSDate.event(item.date).date
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(day.isEmpty ? LBSDate.full(item.date) : day).font(LBSStyle.font(13, .semibold)).foregroundColor(LBSStyle.muted)
                Spacer(minLength: 4)
                if fedex {
                    Text("Invoice # " + (item.invoice.isEmpty ? "—" : item.invoice))
                        .font(LBSStyle.font(12, .heavy)).foregroundColor(.css(0x067647)).lineLimit(1).minimumScaleFactor(0.7)
                } else if !lbsTrim(item.bdo).isEmpty { Text("BDO " + item.bdo).font(LBSStyle.font(12, .heavy)).foregroundColor(.css(0x067647)) }
            }
            .padding(.horizontal, 6)
            if item.onHand {
                onHandCard(item.row)
            } else {
                LBSPassengerCard(model: model, row: item.row, editBaggage: { model.editBaggage(item.row) },
                                 price: fedex ? (item.price.isEmpty ? "—" : item.price) : nil)
            }
        }
        .padding(.top, 4)
    }

    /// Read only: an On-hand row is updated from its own list.
    private func onHandCard(_ row: LBSRow) -> some View {
        LBSPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text(lbsDisplayBagTag(row)).font(LBSStyle.arial(20)).foregroundColor(LBSStyle.ink)
                    LBSCopyButton(text: lbsDisplayBagTag(row))
                }
                LBSFieldGrid(fields: lbsDetailRows(row).filter { !lbsTrim($0.1).isEmpty }, columns: 1)
            }
        }
    }
}

private struct LBSBaggageSheet: View {
    @ObservedObject var model: LBSModel

    private var bags: Binding<[LBSBagEdit.Bag]> {
        Binding(get: { model.bagEdit?.bags ?? [] }, set: { model.bagEdit?.bags = $0 })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(bags.wrappedValue.indices), id: \.self) { index in
                        if index < bags.wrappedValue.count { editor(index) }
                    }
                    LBSToolMessage(text: model.bagEdit?.error ?? "", failed: true)
                    LBSPurpleButton(title: "Save", fill: true, busy: model.bagEdit?.busy ?? false) { model.saveBagEdit() }
                }
                .padding(20)
            }
            .navigationTitle("Edit baggage information")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { model.bagEdit = nil } } }
        }
        .modifier(LBSLightSheet())
    }

    private func text(_ index: Int, _ path: WritableKeyPath<LBSBagEdit.Bag, String>, limit: Int) -> Binding<String> {
        Binding(get: { index < bags.wrappedValue.count ? bags.wrappedValue[index][keyPath: path] : "" },
                set: { value in
                    guard index < bags.wrappedValue.count else { return }
                    model.bagEdit?.bags[index][keyPath: path] = String(value.prefix(limit))
                })
    }

    private func options(_ items: [BaggageGuideItem]) -> [LBSOption] {
        [LBSOption(value: "", label: "Select")] + items.map { LBSOption(value: $0.code, label: $0.code + " · " + $0.en) }
    }

    private func editor(_ index: Int) -> some View {
        let color = text(index, \.color, limit: 10), type = text(index, \.type, limit: 10)
        let chosen = bags.wrappedValue[index].descriptors
        return LBSPanel {
            VStack(alignment: .leading, spacing: 14) {
                Text("Bag \(index + 1)").font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink)
                LBSTextInput(title: "Tag number", text: text(index, \.tag, limit: 20))
                LBSLabelled(title: "Color") { LBSMenuField(options: options(BaggageGuide.colors), value: color.wrappedValue) { color.wrappedValue = $0 } }
                LBSLabelled(title: "Type") { LBSMenuField(options: options(BaggageGuide.types), value: type.wrappedValue) { type.wrappedValue = $0 } }
                LBSLabelled(title: "Descriptive elements (up to 3)") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(BaggageGuide.descriptors, id: \.code) { item in
                            let on = chosen.contains(item.code)
                            Button { toggle(index, item.code) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? LBSStyle.blue : LBSStyle.muted)
                                    Text(item.code + " · " + item.en).font(LBSStyle.font(15)).foregroundColor(LBSStyle.ink)
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: 34).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                LBSTextInput(title: "Description", text: text(index, \.description, limit: 500), caps: false)
                LBSTextInput(title: "Other features", text: text(index, \.otherFeatures, limit: 500), caps: false)
            }
        }
    }

    private func toggle(_ index: Int, _ code: String) {
        guard var list = model.bagEdit?.bags[index].descriptors else { return }
        if list.contains(code) { list.removeAll { $0 == code } } else { list.append(code) }
        model.bagEdit?.bags[index].descriptors = list
    }
}
