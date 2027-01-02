import SwiftUI
import UIKit

// MARK: - Native Report Center
//
// The app's Report page (public/public/report.html + report.js, bundled in the app, plus the app's
// own additions in CapacitorView: Reissue Report, the "Date range" calendar and the share sheet for
// downloads), drawn natively. Same API calls, query strings and bodies as report.js; NativeAPI signs
// them with this iPhone's device key like MUFC Desktop (Report still needs an approved device).
// The look is that of LBS (LAKE, 1.1.2), with its parts: LBSTicket, LBSCardHead, LBSPanel, LBSStyle.

// MARK: Ordered JSON

/// JSON that keeps the server's key order.
indirect enum ReportJSON: Equatable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([ReportJSON])
    case object([ReportPair])

    subscript(key: String) -> ReportJSON? {
        if case .object(let pairs) = self { return pairs.first { $0.key == key }?.value }
        return nil
    }

    var list: [ReportJSON] {
        if case .array(let items) = self { return items }
        return []
    }

    var pairs: [ReportPair] {
        if case .object(let items) = self { return items }
        return []
    }

    /// JavaScript truthiness.
    var truthy: Bool {
        switch self {
        case .null: return false
        case .bool(let value): return value
        case .number(let raw): let value = Double(raw) ?? 0; return value != 0 && !value.isNaN
        case .string(let text): return !text.isEmpty
        case .array, .object: return true
        }
    }

    /// JavaScript String(value).
    var text: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let raw): return raw
        case .string(let text): return text
        case .array(let items): return items.map { $0 == .null ? "" : $0.text }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }

    /// JavaScript Number(value) || 0.
    var amount: Double {
        let value: Double
        switch self {
        case .number(let raw): value = Double(raw) ?? 0
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            value = trimmed.isEmpty ? 0 : (Double(trimmed) ?? 0)
        case .bool(let flag): value = flag ? 1 : 0
        default: value = 0
        }
        return value.isNaN ? 0 : value
    }

    /// JSON.stringify(value).
    var stringified: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let raw): return raw
        case .string(let text): return Self.quote(text)
        case .array(let items): return "[" + items.map { $0.stringified }.joined(separator: ",") + "]"
        case .object(let items): return "{" + items.map { Self.quote($0.key) + ":" + $0.value.stringified }.joined(separator: ",") + "}"
        }
    }

    private static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }
}

struct ReportPair: Equatable {
    let key: String
    var value: ReportJSON
}

struct ReportJSONParser {
    private let bytes: [UInt8]
    private var index = 0

    static func parse(_ data: Data) -> ReportJSON? {
        var parser = ReportJSONParser(bytes: [UInt8](data))
        guard let value = parser.value() else { return nil }
        parser.skip()
        return parser.index == parser.bytes.count ? value : nil
    }

    private init(bytes: [UInt8]) {
        // Skip a UTF-8 byte order mark.
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { self.bytes = Array(bytes.dropFirst(3)) } else { self.bytes = bytes }
    }

    private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    private mutating func skip() {
        while let byte = current, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { index += 1 }
    }

    private mutating func literal(_ word: String, _ value: ReportJSON) -> ReportJSON? {
        let expected = Array(word.utf8)
        guard index + expected.count <= bytes.count, Array(bytes[index..<index + expected.count]) == expected else { return nil }
        index += expected.count
        return value
    }

    private mutating func value() -> ReportJSON? {
        skip()
        guard let byte = current else { return nil }
        switch byte {
        case UInt8(ascii: "{"):
            index += 1
            var pairs: [ReportPair] = []
            skip()
            if current == UInt8(ascii: "}") { index += 1; return .object(pairs) }
            while true {
                skip()
                guard current == UInt8(ascii: "\""), let key = string() else { return nil }
                skip()
                guard current == UInt8(ascii: ":") else { return nil }
                index += 1
                guard let item = value() else { return nil }
                if let at = pairs.firstIndex(where: { $0.key == key }) { pairs[at].value = item } else { pairs.append(ReportPair(key: key, value: item)) }
                skip()
                if current == UInt8(ascii: ",") { index += 1; continue }
                if current == UInt8(ascii: "}") { index += 1; return .object(pairs) }
                return nil
            }
        case UInt8(ascii: "["):
            index += 1
            var items: [ReportJSON] = []
            skip()
            if current == UInt8(ascii: "]") { index += 1; return .array(items) }
            while true {
                guard let item = value() else { return nil }
                items.append(item)
                skip()
                if current == UInt8(ascii: ",") { index += 1; continue }
                if current == UInt8(ascii: "]") { index += 1; return .array(items) }
                return nil
            }
        case UInt8(ascii: "\""):
            return string().map { .string($0) }
        case UInt8(ascii: "t"): return literal("true", .bool(true))
        case UInt8(ascii: "f"): return literal("false", .bool(false))
        case UInt8(ascii: "n"): return literal("null", .null)
        default:
            let start = index
            while let next = current, (next >= 0x30 && next <= 0x39) || next == 0x2D || next == 0x2B || next == 0x2E || next == 0x65 || next == 0x45 { index += 1 }
            guard index > start else { return nil }
            return .number(String(decoding: bytes[start..<index], as: UTF8.self))
        }
    }

    private mutating func hex4() -> UInt32? {
        guard index + 4 <= bytes.count, let value = UInt32(String(decoding: bytes[index..<index + 4], as: UTF8.self), radix: 16) else { return nil }
        index += 4
        return value
    }

    private mutating func string() -> String? {
        index += 1
        var buffer: [UInt8] = []
        func append(_ scalar: UInt32) {
            let unicode = Unicode.Scalar(scalar) ?? "\u{FFFD}"
            buffer.append(contentsOf: Array(String(Character(unicode)).utf8))
        }
        while let byte = current {
            index += 1
            if byte == UInt8(ascii: "\"") { return String(decoding: buffer, as: UTF8.self) }
            guard byte == UInt8(ascii: "\\") else { buffer.append(byte); continue }
            guard let escape = current else { return nil }
            index += 1
            switch escape {
            case UInt8(ascii: "n"): buffer.append(0x0A)
            case UInt8(ascii: "r"): buffer.append(0x0D)
            case UInt8(ascii: "t"): buffer.append(0x09)
            case UInt8(ascii: "b"): buffer.append(0x08)
            case UInt8(ascii: "f"): buffer.append(0x0C)
            case UInt8(ascii: "u"):
                guard let unit = hex4() else { return nil }
                if unit >= 0xD800 && unit < 0xDC00, current == UInt8(ascii: "\\"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "u") {
                    let mark = index
                    index += 2
                    if let low = hex4(), low >= 0xDC00 && low < 0xE000 {
                        append(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00))
                    } else {
                        index = mark
                        append(0xFFFD)
                    }
                } else {
                    append(unit)
                }
            default: buffer.append(escape)
            }
        }
        return nil
    }
}

// MARK: Helpers (report.js / service-common.js)

/// row.a || row.b || … as display text, "-" when every value is falsy (rowsTable's `|| "-"`).
func reportShow(_ row: ReportJSON, _ keys: String...) -> String {
    for key in keys { if let value = row[key], value.truthy { return value.text } }
    return "-"
}

/// Why the passenger of a DENIED form did not board: late with the time at the counter, or the reason.
func refuseFacts(_ row: ReportJSON) -> [(label: String, value: String)] {
    switch reportText(row, "kind") {
    case "late": return [("Type", "Late"), ("Time", reportShow(row, "counterTime"))]
    case "counter": return [("Type", "Counter"), ("Reason", reportShow(row, "reason"))]
    case "gate": return [("Type", "Gate"), ("Reason", reportShow(row, "reason"))]
    default: return [("Reason", reportShow(row, "reason"))]
    }
}

func reportText(_ row: ReportJSON, _ keys: String...) -> String? {
    for key in keys { if let value = row[key], value.truthy { return value.text } }
    return nil
}

/// encodeURIComponent.
private func reportEncode(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"))
    allowed.insert(charactersIn: "-_.!~*'()")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

enum ReportDates {
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static var calendar: Calendar { Calendar(identifier: .gregorian) }

    /// ymdFromDate: the local date as YYYY-MM-DD.
    static func ymd(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func parse(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, text.count == 10 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static var today: String { ymd(Date()) }

    /// "Dec 20, 2026" (the app's range button).
    static func nice(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return months[(parts.month ?? 1) - 1] + " \(parts.day ?? 1), \(parts.year ?? 0)"
    }

    /// isoToSyDate: 2026-12-20 → 20DEC26.
    static func syDate(_ iso: String) -> String {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return iso }
        return String(format: "%02d", parts[2]) + months[parts[1] - 1].uppercased() + String(format: "%02d", parts[0] % 100)
    }

    /// A server time as 29DEC26 14:05, on this phone's clock.
    static func dayTime(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: iso) else { return iso }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return syDate(ymd(date)) + String(format: " %02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// reportDateRange's checks.
    static func rangeError(_ from: String, _ to: String) -> String? {
        guard let start = parse(from), let end = parse(to) else { return "Please select a valid date range." }
        if start > end { return "From date cannot be after To date." }
        let days = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
        if days > 62 { return "Please select 62 days or less for one report." }
        return nil
    }
}

private func reportMoney(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
}

private func reportTicket(_ value: ReportJSON?) -> String {
    guard let value = value, value != .null else { return "" }
    let text = value.text
    return text.count == 13 ? String(text.prefix(3)) + "-" + String(text.dropFirst(3)) : text
}

private func reportTypeKey(_ row: ReportJSON) -> String {
    let raw = (row["type"].flatMap { $0.truthy ? $0.text : nil } ?? "UNKNOWN").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    return raw.isEmpty ? "UNKNOWN" : raw
}

/// salesDetailsTypeSort: UPG first, then alphabetical.
private func reportTypeOrder(_ a: String, _ b: String) -> Bool {
    let rankA = a == "UPG" ? 0 : 10, rankB = b == "UPG" ? 0 : 10
    if rankA != rankB { return rankA < rankB }
    return a.localizedCompare(b) == .orderedAscending
}

// MARK: Authorization Report PDF (authorizationReportPdf in report.js)

enum ReportPDF {
    static func num(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    static func clean(_ value: String) -> String {
        let decomposed = value.decomposedStringWithCompatibilityMapping
        var out = ""
        for unit in decomposed.utf16 { out += (unit >= 0x20 && unit <= 0x7E) ? String(UnicodeScalar(UInt8(unit))) : "?" }
        return out
    }

    static func pdfText(_ value: String) -> String {
        clean(value).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")
    }

    static func wrap(_ value: String, _ width: Double) -> [String] {
        let cleaned = clean(value).trimmingCharacters(in: CharacterSet(charactersIn: " "))
        let text = cleaned.isEmpty ? "-" : cleaned
        let maxChars = max(4, Int(((width - 10) / 4.15).rounded(.down)))
        var output: [String] = []
        var line = ""
        for part in text.split(separator: " ", omittingEmptySubsequences: true) {
            var word = String(part)
            while word.count > maxChars {
                if !line.isEmpty { output.append(line); line = "" }
                output.append(String(word.prefix(maxChars)))
                word = String(word.dropFirst(maxChars))
            }
            let candidate = line.isEmpty ? word : line + " " + word
            if candidate.count > maxChars && !line.isEmpty {
                output.append(line)
                line = word
            } else {
                line = candidate
            }
        }
        if !line.isEmpty { output.append(line) }
        return Array(output.prefix(5))
    }

    struct Column { let label: String; let width: Double; let value: (ReportJSON, String) -> String }

    static func build(rows: [ReportJSON], remarks: [String], from: String, to: String) -> Data {
        let title = "China Eastern Airlines LAX Authorization Report"
        let pageWidth = 792.0, pageHeight = 612.0, margin = 36.0, tableTop = 482.0, tableBottom = 68.0
        let columns: [Column] = [
            Column(label: "FLIGHT DATE", width: 70) { row, _ in reportText(row, "displayDate", "flightDate", "date") ?? "-" },
            Column(label: "FLIGHT", width: 48) { row, _ in reportText(row, "flightNo") ?? "-" },
            Column(label: "PASSENGER NAME", width: 126) { row, _ in reportText(row, "passenger") ?? "-" },
            Column(label: "BN", width: 32) { row, _ in reportText(row, "bn") ?? "-" },
            Column(label: "SEAT", width: 38) { row, _ in reportText(row, "seat") ?? "-" },
            Column(label: "BAGS", width: 82) { row, _ in reportText(row, "bags") ?? "-" },
            Column(label: "DETAIL", width: 154) { row, _ in reportText(row, "detail") ?? "-" },
            Column(label: "REMARK", width: 170) { _, remark in remark.isEmpty ? "-" : remark }
        ]
        let tableWidth = columns.reduce(0) { $0 + $1.width }

        func textCommand(_ text: String, _ x: Double, _ y: Double, _ size: Double = 7, _ font: String = "F1", _ color: String = "0.12 0.17 0.24") -> String {
            "BT /\(font) \(num(size)) Tf \(color) rg \(num(x)) \(num(y)) Td (\(pdfText(text))) Tj ET"
        }
        func fillRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: String) -> String {
            "q \(color) rg \(num(x)) \(num(y)) \(num(w)) \(num(h)) re f Q"
        }
        func strokeRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String {
            "q 0.82 0.86 0.91 RG 0.5 w \(num(x)) \(num(y)) \(num(w)) \(num(h)) re S Q"
        }

        final class Page { var commands: [String] = []; var y = 0.0; var rowIndex = 0 }
        var pages: [Page] = []
        func newPage() -> Page {
            let page = Page()
            page.commands = [
                fillRect(0, pageHeight - 82, pageWidth, 82, "0.035 0.15 0.29"),
                fillRect(0, pageHeight - 86, pageWidth, 4, "0.82 0.08 0.16"),
                textCommand(title, margin, 566, 13, "F2", "1 1 1"),
                textCommand("REPORT PERIOD  \(from.isEmpty ? "-" : from)  TO  \(to.isEmpty ? (from.isEmpty ? "-" : from) : to)", margin, 510, 7, "F2", "0.35 0.42 0.50"),
                fillRect(margin, 496, tableWidth, 1.5, "0.82 0.08 0.16")
            ]
            var x = margin
            page.commands.append(fillRect(margin, tableTop - 22, tableWidth, 22, "0.08 0.25 0.43"))
            for column in columns {
                page.commands.append(textCommand(column.label, x + 5, tableTop - 14, 6.3, "F2", "1 1 1"))
                x += column.width
            }
            page.y = tableTop - 22
            pages.append(page)
            return page
        }

        var page = newPage()
        func addGroupHeading(_ label: String) {
            if page.y - 25 < tableBottom { page = newPage() }
            page.commands.append(fillRect(margin, page.y - 25, tableWidth, 25, "0.90 0.94 0.98"))
            page.commands.append(textCommand(label.uppercased(), margin + 8, page.y - 16, 8, "F2", "0.035 0.15 0.29"))
            page.y -= 25
        }
        for group in ReportAuthorization.groups(rows) {
            addGroupHeading(group.label)
            for index in group.indices {
                let row = rows[index]
                let lines = columns.map { wrap($0.value(row, remarks[index]), $0.width) }
                let rowHeight = max(25, 10 + Double(lines.map { $0.count }.max() ?? 1) * 9)
                if page.y - rowHeight < tableBottom {
                    page = newPage()
                    addGroupHeading("\(group.label)  (CONTINUED)")
                }
                let rowBottom = page.y - rowHeight
                if page.rowIndex % 2 == 1 { page.commands.append(fillRect(margin, rowBottom, tableWidth, rowHeight, "0.965 0.975 0.985")) }
                page.commands.append(strokeRect(margin, rowBottom, tableWidth, rowHeight))
                var x = margin
                for (columnIndex, column) in columns.enumerated() {
                    if columnIndex > 0 { page.commands.append("q 0.86 0.89 0.93 RG 0.4 w \(num(x)) \(num(rowBottom)) m \(num(x)) \(num(page.y)) l S Q") }
                    for (lineIndex, line) in lines[columnIndex].enumerated() {
                        page.commands.append(textCommand(line, x + 5, page.y - 14 - Double(lineIndex) * 9, 6.8))
                    }
                    x += column.width
                }
                page.y = rowBottom
                page.rowIndex += 1
            }
        }

        if page.y - 50 < tableBottom { page = newPage() }
        let signatureY = page.y - 39
        page.commands.append(textCommand("STATION MANAGER APPROVAL", margin, signatureY + 25, 7, "F2", "0.35 0.42 0.50"))
        page.commands.append("q 0.18 0.25 0.34 RG 0.8 w \(num(margin)) \(num(signatureY)) m \(num(margin + 260)) \(num(signatureY)) l S Q")
        page.commands.append(textCommand("Station Manager Signature", margin, signatureY - 12, 7, "F1", "0.35 0.42 0.50"))
        page.commands.append("q 0.18 0.25 0.34 RG 0.8 w \(num(margin + 310)) \(num(signatureY)) m \(num(margin + 470)) \(num(signatureY)) l S Q")
        page.commands.append(textCommand("Date", margin + 310, signatureY - 12, 7, "F1", "0.35 0.42 0.50"))

        for (index, current) in pages.enumerated() {
            current.commands.append(fillRect(0, 0, pageWidth, 34, "0.035 0.15 0.29"))
            current.commands.append(textCommand("China Eastern Airlines  |  LAX Authorization Report", margin, 13, 6.5, "F1", "0.78 0.85 0.92"))
            current.commands.append(textCommand("PAGE \(index + 1) OF \(pages.count)", pageWidth - margin - 58, 13, 6.5, "F2", "1 1 1"))
        }

        var objects = ["", "", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>"]
        var pageIds: [Int] = []
        for current in pages {
            let pageId = objects.count + 1
            let contentId = pageId + 1
            let stream = current.commands.joined(separator: "\n")
            pageIds.append(pageId)
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(num(pageWidth)) \(num(pageHeight))] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents \(contentId) 0 R >>")
            objects.append("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
        }
        objects[0] = "<< /Type /Catalog /Pages 2 0 R >>"
        objects[1] = "<< /Type /Pages /Kids [\(pageIds.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(pageIds.count) >>"

        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d", offset) + " 00000 n \n" }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF"
        return Data(pdf.utf8)
    }
}

/// authorizationReportGroups: ASVC SEAT/PDUG, Involuntary Upgrade, PSM / MSG (row indexes).
enum ReportAuthorization {
    struct Group: Identifiable { let label: String; var indices: [Int]; var id: String { label } }

    static func groups(_ rows: [ReportJSON]) -> [Group] {
        var asvc = Group(label: "ASVC SEAT/PDUG", indices: [])
        var upgrades = Group(label: "Involuntary Upgrade", indices: [])
        var psm = Group(label: "PSM / MSG", indices: [])
        for (index, row) in rows.enumerated() {
            let type = row["type"].map { $0 == .null ? "" : $0.text } ?? ""
            let detail = (row["detail"].flatMap { $0.truthy ? $0.text : nil } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let typeText = (row["type"].flatMap { $0.truthy ? $0.text : nil } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if row["type"] == .string(asvc.label) {
                asvc.indices.append(index)
            } else if typeText.uppercased() == "INVOLUNTARY UPGRADE" || startsWithUpgrade(detail) {
                upgrades.indices.append(index)
            } else {
                psm.indices.append(index)
            }
            _ = type
        }
        return [asvc, upgrades, psm].filter { !$0.indices.isEmpty }
    }

    /// /^INVOLUNTARY UPGRADE\b/i
    private static func startsWithUpgrade(_ text: String) -> Bool {
        let upper = text.uppercased()
        guard upper.hasPrefix("INVOLUNTARY UPGRADE") else { return false }
        let rest = upper.dropFirst("INVOLUNTARY UPGRADE".count)
        guard let next = rest.unicodeScalars.first else { return true }
        return !(CharacterSet.alphanumerics.contains(next) || next == "_") || next.value > 0x7F
    }
}

let reportFlights = ["MU586", "MU9586", "MU578", "MU583", "MU577"]

/// The day of a row as the airline writes it: 29DEC26.
func reportDay(_ row: ReportJSON) -> String {
    reportText(row, "flightDate", "date", "displayDate").map(ReportDates.syDate) ?? "-"
}

/// The rows of one passenger on one flight, as one card (row indexes, in the order of the report).
struct ReportPassenger: Identifiable {
    let id: String
    let row: ReportJSON
    var indices: [Int]

    var name: String { reportShow(row, "passenger") }
    /// In the head of the card: the date at the right, the BN below the name.
    var day: String { reportDay(row) }
    var bn: String { "BN " + reportShow(row, "bn") }

    /// `rows` and `indices` belong together; `prefix` keeps the ids of two sections apart.
    static func list(_ rows: [ReportJSON], _ indices: [Int], prefix: String) -> [ReportPassenger] {
        var list: [ReportPassenger] = []
        var places: [String: Int] = [:]
        for index in indices {
            let row = rows[index]
            // A row without a name stays a card of its own.
            let name = reportText(row, "passenger") ?? "#\(index)"
            let id = [prefix, name, reportShow(row, "flightNo", "flight"), reportShow(row, "flightDate", "date"),
                      reportShow(row, "bn"), reportShow(row, "seat")].joined(separator: "|")
            if let place = places[id] {
                list[place].indices.append(index)
            } else {
                places[id] = list.count
                list.append(ReportPassenger(id: id, row: row, indices: [index]))
            }
        }
        return list
    }
}

// MARK: Share sheet

@MainActor
enum ReportShare {
    /// Saves the file under the name the web page gives it, then opens the iPhone share sheet.
    static func present(_ data: Data, name rawName: String) {
        let name = rawName.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name.isEmpty ? "report" : name)
        do { try data.write(to: url, options: .atomic) } catch { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return }
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = window
        sheet.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1)
        top?.present(sheet, animated: true)
    }
}

// MARK: - Model

private struct ReportSalesRow: Identifiable {
    let date: String
    let flightNo: String
    let flightDate: String
    var salesAvailable = "No"
    var fileName = ""
    var downloadUrl = ""
    var id: String { flightNo + "|" + flightDate }
}

private struct ReportChat: Equatable {
    let key: String
    let title: String
}

private struct ReportAlert: Identifiable {
    let id = UUID()
    let message: String
}

@MainActor
private final class ReportModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case sales, salesDetails, vip, inad, reissue, seats, cases
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sales: return "Sales Report"
            case .salesDetails: return "Sales Details"
            case .vip: return "VIP Report"
            case .inad: return "INAD Report"
            case .reissue: return "Reissue Report"
            case .seats: return "S-REQ"
            case .cases: return "Case Report"
            }
        }
        /// Its coloured tile (LAKE wants these, not blue pictures); the row adds what a tap does.
        var channel: Channel {
            switch self {
            case .sales: return Channel(title: title, symbol: "dollarsign.circle.fill", color: 0x2e9a5e, shortTitle: "Sales") {}
            case .salesDetails: return Channel(title: title, symbol: "chart.bar.fill", color: 0x2f79e6, shortTitle: "Details") {}
            case .vip: return Channel(title: title, symbol: "star.fill", color: 0xd9971e, shortTitle: "VIP") {}
            case .inad: return Channel(title: title, symbol: "person.fill.xmark", color: 0xd8383d, shortTitle: "INAD", drawing: AnyShape(PassportOfficerShape())) {}
            case .reissue: return Channel(title: title, symbol: "arrow.triangle.2.circlepath", color: 0x1f8fb8, shortTitle: "Reissue") {}
            case .seats: return Channel(title: "Seat Requests", symbol: "chair.fill", color: 0x7453cf, shortTitle: "S-REQ", drawing: AnyShape(SeatGlyphShape())) {}
            case .cases: return Channel(title: title, symbol: "folder.fill", color: 0xc2497a, shortTitle: "Case", drawing: AnyShape(CaseFolderShape())) {}
            }
        }
    }

    enum Output {
        case muted(String)
        case failure(String)
        case sales([ReportSalesRow])
        case salesDetails([ReportJSON])
        case vip([ReportJSON])
        case inad([ReportJSON])
        case reissue([ReportJSON])
        case seats([ReportJSON])
        case cases([ReportJSON])
    }

    static let flights = reportFlights

    @Published var mode: Mode = .sales
    @Published var flight = ""
    @Published var from = ""
    @Published var to = ""
    @Published var keyword = ""
    @Published var warning: String?
    @Published var output: Output = .muted("Choose a report type to continue.")
    /// Remark inputs of the Reissue Report ("r<row>").
    @Published var remarkText: [String: String] = [:]
    @Published var remarkSaving: Set<String> = []
    @Published var remarkFailed: Set<String> = []
    @Published var preparing: Set<String> = []
    /// The passengers whose card is open.
    @Published var opened: Set<String> = []
    @Published var alert: ReportAlert?
    /// The case whose comments cover the page, and the number of comments seen there, newer than the list.
    @Published var chatCase: ReportChat?
    @Published var commentCounts: [String: Int] = [:]
    /// Who wrote the cases on screen.
    @Published private(set) var caseNames: [String: String] = [:]
    @Published private(set) var caseFaces: [String: UIImage] = [:]

    private var started = false
    private var generation = 0
    private var outputGeneration = 0
    private var remarkKeys: [String: String] = [:]
    private var remarkSaved: [String: String] = [:]
    private var remarkTimers: [String: Task<Void, Never>] = [:]
    private var remarkQueues: [String: Task<Void, Never>] = [:]
    private struct Cached { let revision: ReportJSON?; let data: ReportJSON }
    private var cache: [String: Cached] = [:]

    func start(mode query: String?) {
        guard !started else { return }
        started = true
        let initial = Mode(rawValue: query ?? "").flatMap { [.sales, .vip, .inad, .salesDetails].contains($0) ? $0 : nil } ?? .salesDetails
        select(initial)
    }

    func select(_ next: Mode) {
        generation += 1
        let today = ReportDates.today
        from = today
        to = today
        warning = nil
        if next == .reissue {
            // The app's Reissue Report: the Sales Details form (date range, no search field).
            mode = .reissue
            setOutput(.muted("Choose dates, then search Reissue Report."))
            return
        }
        mode = next
        switch next {
        case .vip: setOutput(.muted("Loading VIP Report..."))
        case .inad: setOutput(.muted("Loading INAD Report..."))
        case .seats: setOutput(.muted("Loading Seat Requests..."))
        case .cases: setOutput(.muted("Loading Case Report..."))
        case .salesDetails: setOutput(.muted("Choose a date range, then search Sales Details totals by Type."))
        default: setOutput(.muted("Choose a date, then download Sales Report."))
        }
        if next != .sales { generate() }
    }

    var runTitle: String { mode == .sales ? "Download" : "Search" }
    /// A case has no flight.
    var showsFlight: Bool { mode != .cases }
    var showsKeyword: Bool { mode == .vip || mode == .inad }

    func toggle(_ id: String) {
        if opened.remove(id) == nil { opened.insert(id) }
    }

    func setRange(_ start: String, _ end: String) {
        from = start
        to = end
    }

    func setFlight(_ value: String) {
        flight = value
        // report.js: changing the flight runs the report again.
        if mode != .reissue { generate() }
    }

    private func setOutput(_ next: Output) {
        output = next
        outputGeneration += 1
        opened = []
        commentCounts = [:]
        remarkTimers.values.forEach { $0.cancel() }
        remarkTimers = [:]
        remarkText = [:]
        remarkKeys = [:]
        remarkSaved = [:]
        remarkSaving = []
        remarkFailed = []
    }

    private func matchesFlight(_ flightNo: String) -> Bool {
        flight.isEmpty || flightNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == flight
    }

    private func matchesFlight(_ row: ReportJSON) -> Bool {
        matchesFlight(reportText(row, "flightNo", "flight") ?? "")
    }

    /// The rows with the filter text in any column.
    private func matching(_ needle: String, _ rows: [ReportJSON]) -> [ReportJSON] {
        needle.isEmpty ? rows : rows.filter { row in row.pairs.contains { ($0.value.truthy ? $0.value.text : "").uppercased().contains(needle) } }
    }

    private var filters: String {
        "from=\(reportEncode(from))&to=\(reportEncode(to))&flight=\(reportEncode(flight))"
    }

    // MARK: API (apiJson / reportRead)

    private func apiJSON(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> ReportJSON {
        let response = try await NativeAPI.request(path, method: method, json: body)
        let parsed = ReportJSONParser.parse(response.body)
        guard response.ok else {
            let detail = parsed?["error"].flatMap { $0.truthy ? ": " + $0.text : nil } ?? ""
            throw NativeAPI.Failure.message("HTTP \(response.status) \(detail)")
        }
        guard let value = parsed else { throw NativeAPI.Failure.message("API returned non-JSON from \(NativeAPI.host).") }
        return value
    }

    /// reportRead: re-reads a report only when /reports/version says it changed.
    private func read(_ endpoint: String) async throws -> ReportJSON {
        let version = try await apiJSON("/reports/version")
        let type = endpoint.hasPrefix("/sales-details-report") ? "salesDetails"
            : endpoint.hasPrefix("/inad-report") ? "inad" : "vip"
        let module = version["modules"]?[type]
        let revision = module?.truthy == true ? module : version["revision"]
        if let cached = cache[endpoint], cached.revision == revision { return cached.data }
        let data = try await apiJSON(endpoint)
        cache[endpoint] = Cached(revision: revision, data: data)
        return data
    }

    // MARK: Reports (generateReport)

    func generate() {
        if mode == .reissue { searchReissue(); return }
        generation += 1
        let run = generation
        let type = mode
        let today = ReportDates.today
        let from = self.from.isEmpty ? today : self.from
        let to = self.to.isEmpty ? from : self.to
        let span = from == to ? "" : " to \(to)"
        if type == .salesDetails, let problem = ReportDates.rangeError(from, to) {
            warning = nil
            setOutput(.muted(problem))
            return
        }
        warning = nil
        switch type {
        case .sales: setOutput(.muted("Checking Sales Report for \(from)..."))
        case .salesDetails: setOutput(.muted("Loading Sales Details for \(from)\(span)..."))
        case .inad: setOutput(.muted("Loading INAD Report..."))
        case .seats: setOutput(.muted("Loading Seat Requests..."))
        case .cases: setOutput(.muted("Loading Case Report..."))
        default: setOutput(.muted("Loading VIP Report..."))
        }
        let keyword = self.keyword
        Task { await self.load(type: type, run: run, from: from, to: to, keyword: keyword) }
    }

    private func load(type: Mode, run: Int, from: String, to: String, keyword: String) async {
        var rows: [ReportJSON] = []
        var sales: [ReportSalesRow] = []
        var errors: [String] = []
        var failed = false
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        do {
            switch type {
            case .vip:
                rows = matching(needle, try await read("/vip-report?\(filters)")["rows"]?.list ?? [])
            case .inad:
                rows = try await read("/inad-report?\(filters)")["rows"]?.list ?? []
            case .salesDetails:
                let data = try await read("/sales-details-report?\(filters)")
                rows = data["rows"]?.list ?? []
                let syncErrors = data["sync"]?["errors"]?.list ?? []
                if !syncErrors.isEmpty { errors.append("Sales Details sync warning: " + syncErrors.map { $0 == .null ? "" : $0.text }.joined(separator: " | ")) }
            case .sales:
                for flightNo in flight.isEmpty ? Self.flights : [flight] {
                    sales.append(await salesRow(flightNo: flightNo, iso: from))
                }
            case .seats:
                let data = try await apiJSON("/seat-request-report?from=\(reportEncode(from))&to=\(reportEncode(to))&known=\(reportEncode(SeatPhotos.shared.known))")
                rows = data["rows"]?.list ?? []
                SeatPhotos.shared.add(Dictionary((data["photos"]?.pairs ?? []).map { ($0.key, $0.value.text) }, uniquingKeysWith: { a, _ in a }))
            case .cases:
                // Not one of the reports of /reports/version, so always read again.
                let data = try await apiJSON("/case-report?from=\(reportEncode(from))&to=\(reportEncode(to))")
                rows = data["rows"]?.list ?? []
                for person in data["people"]?.list ?? [] {
                    guard let who = reportText(person, "who") else { continue }
                    caseNames[who] = reportText(person, "name")
                    if let image = reportText(person, "avatar").flatMap(CaseFace.image) { caseFaces[who] = image }
                }
            case .reissue:
                break
            }
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
            return
        } catch {
            errors.append(error.localizedDescription)
            failed = true
        }
        guard run == generation else { return }
        if type != .cases { rows = rows.filter { matchesFlight($0) } }
        sales = sales.filter { matchesFlight($0.flightNo) }
        warning = errors.isEmpty ? nil : errors.joined(separator: " | ")
        if failed && rows.isEmpty {
            warning = nil
            setOutput(.failure(errors.joined(separator: " | ")))
            return
        }
        switch type {
        case .sales:
            setOutput(.sales(sales))
        case .salesDetails:
            setOutput(.salesDetails(rows))
        case .vip:
            setOutput(.vip(rows))
        case .inad:
            setOutput(.inad(rows))
        case .seats:
            setOutput(.seats(rows))
        case .cases:
            setOutput(.cases(rows))
        case .reissue:
            break
        }
    }

    /// salesReportRows: is there a Sales Report file for this flight and day?
    private func salesRow(flightNo: String, iso: String) async -> ReportSalesRow {
        var row = ReportSalesRow(date: iso, flightNo: flightNo, flightDate: ReportDates.syDate(iso))
        do {
            let meta = try await apiJSON("/sales-report/meta?flightNo=\(reportEncode(row.flightNo))&flightDate=\(reportEncode(row.flightDate))")
            if meta["available"] == .bool(true) || meta["found"] == .bool(true) {
                row.salesAvailable = "Yes"
                row.fileName = reportText(meta, "fileName") ?? "Sales Report"
                row.downloadUrl = "\(NativeAPI.host)/sales-report/download?flightNo=\(reportEncode(row.flightNo))&flightDate=\(reportEncode(row.flightDate))"
            }
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
            row.salesAvailable = "Error"
            row.fileName = "Please sign in again."
        } catch {
            row.salesAvailable = "Error"
            let message = error.localizedDescription
            row.fileName = message.isEmpty ? "Lookup failed" : message
        }
        return row
    }

    // MARK: Reissue Report (the app's addition)

    private func searchReissue() {
        generation += 1
        let run = generation
        let from = self.from
        let to = self.to.isEmpty ? from : self.to
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        warning = nil
        setOutput(.muted("Loading Reissue Report…"))
        Task {
            do {
                let data = try await apiJSON("/reissue-report?from=\(reportEncode(from))&to=\(reportEncode(to))")
                guard run == generation else { return }
                let rows = (data["rows"]?.list ?? []).filter { needle.isEmpty || $0.stringified.uppercased().contains(needle) }
                setOutput(.reissue(rows))
                for (index, row) in rows.enumerated() {
                    let id = "r\(index)"
                    let remark = row["remark"].flatMap { $0.truthy ? $0.text : nil } ?? ""
                    remarkText[id] = remark
                    remarkSaved[id] = remark
                    remarkKeys[id] = row["key"].map { $0 == .null ? "" : $0.text } ?? ""
                }
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
            } catch {
                guard run == generation else { return }
                setOutput(.failure(error.localizedDescription))
            }
        }
    }

    // MARK: Remarks (saved 0.6 s after typing, and when the field is left)

    func editRemark(_ id: String, _ text: String) {
        let value = String(text.prefix(1000))
        guard remarkText[id] != value else { return }
        remarkText[id] = value
        remarkFailed.remove(id)
        remarkSaving.insert(id)
        remarkTimers[id]?.cancel()
        remarkTimers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.saveRemark(id)
        }
    }

    func leaveRemark(_ id: String) {
        if remarkSaving.contains(id) { saveRemark(id) }
    }

    private func saveRemark(_ id: String) {
        remarkTimers[id]?.cancel()
        remarkTimers[id] = nil
        let value = remarkText[id] ?? ""
        let key = remarkKeys[id] ?? ""
        let path = "/reissue-report/remark"
        let owner = outputGeneration
        let prior = remarkQueues[id]
        remarkQueues[id] = Task { [weak self] in
            await prior?.value
            guard let self = self else { return }
            guard owner == self.outputGeneration else { return }
            if self.remarkSaved[id] == value { self.remarkSaving.remove(id); return }
            do {
                _ = try await self.apiJSON(path, method: "POST", body: ["key": key, "remark": value])
                guard owner == self.outputGeneration else { return }
                self.remarkSaved[id] = value
                if self.remarkText[id] == value {
                    self.remarkSaving.remove(id)
                    self.remarkFailed.remove(id)
                }
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
            } catch {
                guard owner == self.outputGeneration else { return }
                self.remarkSaving.remove(id)
                self.remarkFailed.insert(id)
            }
        }
    }

    // MARK: Downloads (share sheet)

    /// The Sales Report file, with the employee's token and this iPhone's device signature.
    func downloadSales(_ row: ReportSalesRow) {
        guard !preparing.contains(row.id), let url = URL(string: row.downloadUrl) else { return }
        preparing.insert(row.id)
        Task {
            do {
                let token = try await NativeAuth.shared.token()
                let (response, data) = try await MUFCDevice.shared.send(url: url, method: "GET", headers: ["Authorization": "Bearer " + token], body: Data())
                guard (200..<300).contains(response.statusCode) else {
                    throw NativeAPI.Failure.message("Download failed (\(response.statusCode))")
                }
                ReportShare.present(data, name: Self.fileName(response.value(forHTTPHeaderField: "Content-Disposition") ?? ""))
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
            } catch {
                let message = error.localizedDescription
                alert = ReportAlert(message: message.isEmpty ? "Download failed" : message)
            }
            preparing.remove(row.id)
        }
    }

    private static func fileName(_ disposition: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "filename[*]?=(?:UTF-8'')?\"?([^\";]+)", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: disposition, range: NSRange(disposition.startIndex..., in: disposition)),
              let range = Range(match.range(at: 1), in: disposition) else { return "Sales Report.xlsx" }
        let raw = String(disposition[range])
        return raw.removingPercentEncoding ?? raw
    }
}

// MARK: - Look (LBSStyle; the table keeps the letters it is measured with)

private func reportArial(_ size: CGFloat, bold: Bool = false) -> Font {
    .custom(bold ? "Arial-BoldMT" : "ArialMT", fixedSize: size)
}

private enum ReportMeasure {
    static func width(_ text: String, size: CGFloat, bold: Bool, tracking: CGFloat = 0) -> CGFloat {
        let font = UIFont(name: bold ? "Arial-BoldMT" : "ArialMT", size: size) ?? UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        let widest = text.components(separatedBy: "\n").map { line in
            (line as NSString).size(withAttributes: [.font: font]).width + tracking * CGFloat(line.count)
        }.max() ?? 0
        return ceil(widest)
    }
}

/// .data-table: header row, then rows with a hairline under each; scrolls sideways when wide.
private struct ReportTable: View {
    let headers: [String]
    let rows: [[String]]
    let available: CGFloat

    private var widths: [CGFloat] {
        let natural = headers.indices.map { column -> CGFloat in
            let head = ReportMeasure.width(headers[column].uppercased(), size: 11, bold: true, tracking: 0.8)
            let cells = rows.map { ReportMeasure.width($0[column], size: 12, bold: false) }.max() ?? 0
            return min(200, max(head, cells)) + 24
        }
        let total = natural.reduce(0, +)
        guard total < available, total > 0 else { return natural }
        return natural.map { $0 * available / total }
    }

    var body: some View {
        let widths = self.widths
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(headers.indices, id: \.self) { column in
                        head(headers[column], width: widths[column])
                    }
                }
                .overlay(Rectangle().fill(Color.css(0xcfdaea)).frame(height: 1), alignment: .bottom)
                ForEach(rows.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(headers.indices, id: \.self) { column in
                            Text(rows[index][column])
                                .font(reportArial(12))
                                .foregroundColor(LBSStyle.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(10)
                                .frame(width: widths[column], alignment: .topLeading)
                        }
                    }
                    .overlay(Rectangle().fill(Color.css(0xe8edf6)).frame(height: 1), alignment: .bottom)
                }
            }
        }
    }

    private func head(_ title: String, width: CGFloat) -> some View {
        Text(title.uppercased())
            .font(reportArial(11, bold: true))
            .tracking(0.8)
            .foregroundColor(.css(0x526e93))
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(width: width, alignment: .topLeading)
    }
}

/// The label and value under the head of a card, as LBSSummaryRow with a column for the short labels of Report.
private struct ReportRow<Value: View>: View {
    let label: String
    var last = false
    @ViewBuilder var value: () -> Value

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(LBSStyle.font(14)).foregroundColor(.css(0x33445f)).frame(width: 66, alignment: .leading)
            value().font(LBSStyle.font(15, .heavy)).foregroundColor(LBSStyle.ink).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 46)
        .overlay(alignment: .bottom) { (last ? Color.clear : Color.css(0xe8edf6)).frame(height: 1) }
    }
}

/// One passenger or sale, the ticket of LBS: the name, a line below it and `side` at the right; a tap opens and closes the rest.
private struct ReportCard<Rows: View>: View {
    let mode: ReportModel.Mode
    let name: String
    var detail = ""
    let side: String
    let isOpen: Bool
    let toggle: () -> Void
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        LBSTicket(open: isOpen) {
            LBSCardHead(art: "", type: side, tile: ChannelIcon(channel: mode.channel, size: 26), open: isOpen, toggle: toggle) {
                Text(name).font(LBSStyle.font(19, .heavy)).foregroundColor(LBSStyle.blue)
                    .lineLimit(isOpen ? nil : 1).minimumScaleFactor(0.7)
                if !detail.isEmpty { Text(detail).font(LBSStyle.font(12)).foregroundColor(LBSStyle.muted) }
            }
        } rows: { rows() }
    }
}

/// The text of an Eterm screen, as it was: a long line is reached by moving sideways.
struct ReportScreenText: View {
    let label: String
    let text: String
    /// The colour of the label and Copy.
    let tint: Color
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundColor(tint)
                Spacer(minLength: 0)
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(tint)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy \(label) text")
            }
            ReportScreen(text: text)
        }
    }
}

/// The black screen itself.
struct ReportScreen: View {
    let text: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.css(0x4be36b))
                .fixedSize()
                .textSelection(.enabled)
                .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.css(0x10151c))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A photo of a Refuse record: small in the card, whole after a tap.
struct ReportPhoto: View {
    let path: String
    @State private var image: UIImage?
    @State private var failed = false
    @State private var isOpen = false

    var body: some View {
        Button { if image != nil { isOpen = true } } label: {
            ZStack {
                Color.css(0x050c33, 0.6)
                if let image = image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundColor(.css(0xb7c5ee))
                } else {
                    ProgressView()
                }
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo")
        .task {
            guard image == nil else { return }
            image = (try? await NativeAPI.request(path)).flatMap { $0.ok ? UIImage(data: $0.body) : nil }
            failed = image == nil
        }
        .fullScreenCover(isPresented: $isOpen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let image = image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Button { isOpen = false } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundColor(.white).frame(width: 52, height: 52)
                }
                .accessibilityLabel("Close")
            }
        }
    }
}

/// A PDF of a case: its name, the whole file after a tap.
private struct ReportFile: View {
    let path: String
    let name: String
    @State private var data: Data?
    @State private var loading = false
    @State private var failed = false
    @State private var isOpen = false

    var body: some View {
        Button { Task { await open() } } label: {
            VStack(spacing: 6) {
                if loading { ProgressView().frame(height: 26) } else {
                    Image(systemName: failed ? "exclamationmark.triangle" : "doc.text.fill").font(.system(size: 24)).frame(height: 26)
                }
                Text(failed ? "Try again" : name).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            }
            .foregroundColor(.css(0x526e93))
            .padding(.horizontal, 6)
            .frame(width: 84, height: 84)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xeaf2fd)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .fullScreenCover(isPresented: $isOpen) {
            VStack(spacing: 0) {
                HStack {
                    Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Button { isOpen = false } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).frame(width: 52, height: 52)
                    }
                    .accessibilityLabel("Close")
                }
                .foregroundColor(.css(0x092352))
                .padding(.leading, 16)
                if let data = data { BriefingPDFView(data: data) }
            }
            .background(Color.white.ignoresSafeArea())
        }
    }

    private func open() async {
        guard !loading else { return }
        if data == nil {
            loading = true
            data = (try? await NativeAPI.request(path)).flatMap { $0.ok ? $0.body : nil }
            loading = false
        }
        failed = data == nil
        isOpen = !failed
    }
}

/// Opened from the notification of a DENIED form: everything that was submitted. The station manager
/// can add a comment and tap Acknowledge, which shows in AUTH. Nobody else is asked.
struct NativeRefuseReviewView: View {
    @ObservedObject var nav: WebNavigator
    let key: String
    /// { row, canAcknowledge, mine: { acknowledgedAt, comment }, reviews }
    @State private var answer: ReportJSON?
    @State private var comment = ""
    @State private var error: String?
    @State private var sending = false
    @FocusState private var writing: Bool

    private let ink = Color.css(0x092352)
    private let muted = Color.css(0x49658c)
    private var row: ReportJSON? { answer?["row"] }
    private var canAcknowledge: Bool { answer?["canAcknowledge"]?.truthy == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DENIED").font(.system(size: 26, weight: .bold)).foregroundColor(ink).accessibilityAddTraits(.isHeader)
                    Text(answer == nil || canAcknowledge ? "Review" : "For your information").font(.system(size: 15, weight: .semibold)).foregroundColor(muted)
                }
                if let row = row {
                    details(row)
                    if canAcknowledge { acknowledgement }
                    if canClose { button("Close") { nav.load(path: "/flights.html") } }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
                if let error = error {
                    Text(error).font(.system(size: 14, weight: .semibold)).foregroundColor(.css(0xb42318))
                        .fixedSize(horizontal: false, vertical: true)
                    if row == nil { button("Try again") { Task { await load() } } }
                }
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.css(0xf8f7f3).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .task { if row == nil { await load() } }
    }

    @ViewBuilder private func details(_ row: ReportJSON) -> some View {
        section {
            Text(reportShow(row, "passenger")).font(.system(size: 20, weight: .bold)).foregroundColor(ink).textSelection(.enabled)
            fact("Flight", reportShow(row, "flightNo") + " / " + reportDay(row))
            fact("Ticket No.", reportShow(row, "ticketNumber"))
            fact("Passport No.", reportShow(row, "passportNumber"))
            fact("Nationality", reportShow(row, "nationality"))
            fact("Date of birth", reportShow(row, "birthDate"))
            fact("Expiry", reportShow(row, "passportExpiry"))
        }
        section {
            ForEach(refuseFacts(row), id: \.label) { fact($0.label, $0.value) }
            fact("Remark", reportShow(row, "remark"))
        }
        section {
            if let text = reportText(row, "recordText") { ReportScreenText(label: "Record", text: text, tint: muted) }
            if let text = reportText(row, "ticketText") { ReportScreenText(label: "Ticket", text: text, tint: muted) }
        }
        let photos = Int(row["photos"]?.amount ?? 0)
        if photos > 0 {
            section {
                Text("Attachments (\(photos))").font(.system(size: 13, weight: .semibold)).foregroundColor(muted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(0..<photos, id: \.self) { ReportPhoto(path: "/refuse-review/\(key)/photo/\($0)") }
                    }
                }
            }
        }
        section {
            fact("Submitted by", reportShow(row, "submittedBy"))
            fact("Submitted at", reportText(row, "submittedAt").map(ReportDates.dayTime) ?? "-")
        }
    }

    /// Close stands where Acknowledge was, or instead of it.
    private var canClose: Bool { !canAcknowledge || mine("acknowledgedAt") != nil }

    private func mine(_ field: String) -> String? { answer?["mine"].flatMap { reportText($0, field) } }

    @ViewBuilder private var acknowledgement: some View {
        if let at = mine("acknowledgedAt") {
            section {
                Label("Acknowledged · " + ReportDates.dayTime(at), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .bold)).foregroundColor(.css(0x1b7f4b))
                if let text = mine("comment") { fact("Comment", text) }
            }
        } else {
            section {
                Text("Comment (optional)").font(.system(size: 13, weight: .semibold)).foregroundColor(muted)
                TextField("", text: Binding(get: { comment }, set: { comment = String($0.prefix(500)) }), axis: .vertical)
                    .lineLimit(3...8)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(ink)
                    .focused($writing)
                    .disabled(sending)
                    .accessibilityLabel("Comment")
                    .padding(13)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.css(0xeaf2fd)))
            }
            button(sending ? "Saving…" : "Acknowledge") { writing = false; Task { await acknowledge() } }
                .disabled(sending)
                .opacity(sending ? 0.55 : 1)
        }
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white, lineWidth: 1))
            .shadow(color: .css(0x2b60b8, 0.09), radius: 12, x: 0, y: 8)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundColor(muted).frame(width: 96, alignment: .leading)
            Text(value).font(.system(size: 16, weight: .medium)).foregroundColor(ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)], startPoint: .top, endPoint: .bottom)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func load() async { await request("/refuse-review/\(key)") }

    private func acknowledge() async {
        guard !sending else { return }
        sending = true
        await request("/refuse-review/\(key)/acknowledge", method: "POST", body: ["comment": comment])
        sending = false
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async {
        error = nil
        do {
            let response = try await NativeAPI.request(path, method: method, json: body)
            let read = ReportJSONParser.parse(response.body)
            guard response.ok, let read = read, read["row"]?.truthy == true else {
                throw NativeAPI.Failure.message(read.flatMap { reportText($0, "error") } ?? "The record could not be opened. Please try again.")
            }
            answer = read
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Page

struct NativeReportView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = ReportModel()
    @State private var choosingDates = false

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color.css(0xeef4ff), Color.css(0xe3ecfb)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    ChannelRow(channels: channels, theme: .light, first: 4)
                    ScrollView(showsIndicators: false) {
                        card(width: proxy.size.width - 24)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 110)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                if choosingDates {
                    DateRangeSheet(from: model.from, to: model.to, confirm: { model.setRange($0, $1) }, close: { showDates(false) })
                }
                if let chat = model.chatCase {
                    CaseChatPage(key: chat.key, title: chat.title) { count in
                        if let count = count { model.commentCounts[chat.key] = count }
                        showChat(nil)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .environment(\.colorScheme, .light)
        .onAppear { model.start(mode: nav.nativeQuery["mode"]) }
        .onDisappear { if choosingDates || model.chatCase != nil { nav.setPageHidesTabs(false) } }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.message))
        }
    }

    // MARK: Header: MUFC and the account

    private var header: some View {
        HStack(spacing: 4) {
            Button { nav.load(path: "/flights.html") } label: {
                Text("MUFC").font(LBSStyle.font(18, .black)).tracking(1.5).foregroundColor(.css(0x123662))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Flights")
            Spacer(minLength: 4)
            AccountAvatarButton(nav: nav).padding(.horizontal, 2)
        }
        .padding(.leading, 4)
        .frame(height: 60)
        .padding(.top, 4)
        .padding(.horizontal, 12)
    }

    // MARK: The white card under the icons

    private func card(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(model.mode.title).font(LBSStyle.font(30, .heavy)).foregroundColor(LBSStyle.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if model.showsFlight { flightMenu }
            }
            .frame(minHeight: 44)
            .padding(.bottom, 14)
            form.padding(.bottom, 16)
            output(width: width - 28)
        }
        .padding(EdgeInsets(top: 18, leading: 14, bottom: 20, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.88), Color.css(0xf3f7fe, 0.88)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.11), radius: 13, x: 0, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
        .padding(.top, 12)
    }

    // MARK: The reports, in a row under the header; after the first four behind More, as in Briefing

    private var channels: [Channel] {
        [ReportModel.Mode.salesDetails, .vip, .inad, .sales, .reissue, .seats, .cases].map { mode in
            let tile = mode.channel
            return Channel(title: tile.title, symbol: tile.symbol, color: tile.color, selected: model.mode == mode,
                           shortTitle: tile.shortTitle, drawing: tile.drawing) { model.select(mode) }
        }
    }

    // MARK: Form: dates and Search / Download, the filter of VIP and INAD

    private var form: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                DateRangeField(from: model.from, to: model.to) { showDates(true) }
                Button { model.generate() } label: {
                    Text(model.runTitle).font(LBSStyle.font(15, .semibold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: 108, height: 46)
                        .background(RoundedRectangle(cornerRadius: 12).fill(LBSStyle.blue))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if model.showsKeyword {
                HStack {
                    TextField("Optional filter", text: $model.keyword)
                        .font(LBSStyle.font(16)).foregroundColor(.css(0x142f59))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { model.generate() }
                    Image(systemName: "magnifyingglass").foregroundColor(.css(0x526e93)).accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(inputBox)
            }
        }
    }

    private var inputBox: some View {
        RoundedRectangle(cornerRadius: 12).fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.css(0xcfdaea)))
    }

    private var flightMenu: some View {
        Menu {
            ForEach(ReportModel.flights + [""], id: \.self) { value in
                Button { model.setFlight(value) } label: {
                    if model.flight == value { Label(value.isEmpty ? "All flights" : value, systemImage: "checkmark") } else { Text(value.isEmpty ? "All flights" : value) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.flight.isEmpty ? "All flights" : model.flight).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(LBSStyle.font(14, .semibold)).foregroundColor(.css(0x142f59))
            .padding(.horizontal, 12).frame(height: 44)
            .background(inputBox)
            .fixedSize()
        }
        .accessibilityLabel("Flight")
    }

    // MARK: Output (#report-output)

    private func muted(_ text: String) -> some View {
        Text(text)
            .font(LBSStyle.font(15)).foregroundColor(LBSStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }

    @ViewBuilder private func output(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let warning = model.warning { muted(warning) }
            switch model.output {
            case .muted(let text):
                muted(text)
            case .failure(let message):
                NativeErrorCard(title: "Report unavailable", message: message, dark: false,
                                retry: { model.generate() })
            case .sales(let rows):
                salesOutput(rows, width: width)
            case .salesDetails(let rows):
                salesDetailsOutput(rows)
            case .vip(let rows):
                if rows.isEmpty { muted("No VIP passengers found.") } else {
                    passengers(rows, prefix: "vip") { row, last in
                        fact("Bags", reportShow(row, "bags"), last: last)
                    }
                }
            case .inad(let rows):
                if rows.isEmpty { muted("No INAD rows found.") } else {
                    passengers(rows, prefix: "inad") { row, last in
                        fact("Ticket", reportShow(row, "ticketNumber"))
                        fact("Service", reportText(row, "service") ?? "INAD", last: last)
                    }
                }
            case .reissue(let rows):
                reissueOutput(rows)
            case .seats(let rows):
                seatsOutput(rows)
            case .cases(let rows):
                casesOutput(rows)
            }
        }
    }

    private func salesOutput(_ rows: [ReportSalesRow], width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                muted("No sales report rows.")
            } else {
                groupHead(.sales, "Sales (\(rows.count))")
                LBSPanel(padding: 0, radius: 14) {
                    ReportTable(headers: ["Date", "Flight", "Flight Date", "Available", "File"],
                                rows: rows.map { [$0.date.isEmpty ? "-" : $0.date, $0.flightNo.isEmpty ? "-" : $0.flightNo, $0.flightDate.isEmpty ? "-" : $0.flightDate,
                                                  $0.salesAvailable.isEmpty ? "-" : $0.salesAvailable, $0.fileName.isEmpty ? "-" : $0.fileName] },
                                available: width)
                }
                .padding(.bottom, 14)
            }
            let downloads = rows.filter { !$0.downloadUrl.isEmpty }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(downloads) { row in
                    Button { model.downloadSales(row) } label: {
                        Text(model.preparing.contains(row.id) ? "Preparing…" : "Download Sales Report")
                            .font(LBSStyle.font(14, .semibold)).foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(RoundedRectangle(cornerRadius: 12).fill(LBSStyle.blue))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Download Sales Report \(row.flightNo)")
                }
            }
        }
    }

    private func salesDetailsOutput(_ rows: [ReportJSON]) -> some View {
        var order: [String] = []
        var groups: [String: [ReportJSON]] = [:]
        for row in rows {
            let type = reportTypeKey(row)
            if groups[type] == nil { order.append(type); groups[type] = [] }
            groups[type]?.append(row)
        }
        let types = order.sorted(by: reportTypeOrder)
        let total: (String) -> Double = { type in (groups[type] ?? []).reduce(0) { $0 + ($1["value"]?.amount ?? 0) } }
        let items: (Int) -> String = { count in "\(count) item\(count == 1 ? "" : "s")" }
        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                muted("No sales detail rows found.")
            } else {
                groupHead(.sales, "Total Amount")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(types, id: \.self) { type in
                        totalPlate(type.uppercased(), "$" + reportMoney(total(type)), items(groups[type]?.count ?? 0))
                    }
                }
                ForEach(types, id: \.self) { type in
                    let list = groups[type] ?? []
                    groupHead(.salesDetails, "\(type.uppercased()) (\(list.count))", side: "$" + reportMoney(total(type))).padding(.top, 14)
                    LazyVStack(spacing: 14) {
                        ForEach(list.indices, id: \.self) { index in
                            saleCard(list[index], id: "s|\(type)|\(index)")
                        }
                    }
                }
            }
        }
    }

    /// The tall plates of LBS, only to read.
    private func totalPlate(_ title: String, _ amount: String, _ count: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 6) {
            Text(title).font(LBSStyle.arial(15)).lineLimit(1).minimumScaleFactor(0.7)
            Text(amount).font(LBSStyle.arial(26)).lineLimit(1).minimumScaleFactor(0.5)
            Text(count).font(LBSStyle.font(13, .semibold)).foregroundColor(LBSStyle.muted)
        }
        .foregroundColor(LBSStyle.ink)
        .padding(.vertical, 16).padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(shape.fill(LinearGradient(colors: [.white, Color.css(0xf2f6fd)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.1), radius: 8, x: 0, y: 6))
        .overlay(shape.strokeBorder(Color.white.opacity(0.9)))
        .accessibilityElement(children: .combine)
    }

    /// A sale has no passenger: the head shows its EMD, date and value.
    private func saleCard(_ row: ReportJSON, id: String) -> some View {
        ReportCard(mode: .salesDetails, name: reportShow(row, "emd"), detail: reportDay(row), side: "$" + reportMoney(row["value"]?.amount ?? 0),
                   isOpen: model.opened.contains(id), toggle: { toggle(id) }) {
            fact("Flight", reportText(row, "flightNo") ?? "Not recorded")
            fact("Report", reportText(row, "reportDate").map(ReportDates.syDate) ?? "-", last: true)
        }
    }

    /// The heading above a list, as in LBS.
    private func groupHead(_ mode: ReportModel.Mode, _ title: String, side: String = "") -> some View {
        HStack(spacing: 8) {
            ChannelIcon(channel: mode.channel, size: 28).accessibilityHidden(true)
            Text(title).font(LBSStyle.font(18, .heavy)).foregroundColor(LBSStyle.ink).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if !side.isEmpty { Text(side).font(LBSStyle.font(16, .heavy)).foregroundColor(LBSStyle.blue) }
        }
        .padding(EdgeInsets(top: 6, leading: 2, bottom: 12, trailing: 2))
        .overlay(alignment: .bottom) { Color.css(0xdfe7f3).frame(height: 1) }
        .padding(.bottom, 14)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.2)) { model.toggle(id) }
    }

    /// VIP and INAD: a card for each passenger, `more` for each of the passenger's rows.
    private func passengers<More: View>(_ rows: [ReportJSON], prefix: String, @ViewBuilder more: @escaping (ReportJSON, Bool) -> More) -> some View {
        let list = ReportPassenger.list(rows, Array(rows.indices), prefix: prefix)
        return VStack(alignment: .leading, spacing: 0) {
            groupHead(model.mode, "\(model.mode == .vip ? "VIP" : "INAD") (\(list.count))")
            LazyVStack(spacing: 14) {
                ForEach(list) { passenger in
                    ReportCard(mode: model.mode, name: passenger.name, detail: passenger.bn, side: passenger.day,
                               isOpen: model.opened.contains(passenger.id), toggle: { toggle(passenger.id) }) {
                        fact("Flight", reportShow(passenger.row, "flightNo", "flight"))
                        fact("Seat", reportShow(passenger.row, "seat"))
                        ForEach(passenger.indices, id: \.self) { more(rows[$0], $0 == passenger.indices.last) }
                    }
                }
            }
        }
    }

    /// A label and its value, in the rows of the cards.
    private func fact(_ label: String, _ value: String, last: Bool = false) -> some View {
        ReportRow(label: label, last: last) { Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }

    private func remarkField(id: String, passenger: String) -> some View {
        TextField("Enter remark", text: Binding(get: { model.remarkText[id] ?? "" }, set: { model.editRemark(id, $0) }),
                  onEditingChanged: { editing in if !editing { model.leaveRemark(id) } })
            .font(LBSStyle.font(15, .semibold)).foregroundColor(LBSStyle.ink)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.css(0xf7faff)))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.css(0xcfdaea)))
            .opacity(model.remarkSaving.contains(id) ? 0.65 : 1)
            .accessibilityLabel("Remark for \(passenger)")
    }

    @ViewBuilder private func reissueOutput(_ rows: [ReportJSON]) -> some View {
        if rows.isEmpty {
            muted("No reissue records for these dates.")
        } else {
            groupHead(.reissue, "Reissue (\(rows.count))")
            LazyVStack(spacing: 14) {
                ForEach(rows.indices, id: \.self) { index in
                    reissueCard(rows[index], id: "r\(index)")
                }
            }
        }
    }

    /// Reissue records have no BN and seat: the head keeps the date.
    private func reissueCard(_ row: ReportJSON, id: String) -> some View {
        ReportCard(mode: .reissue, name: reportShow(row, "passenger"), side: reportDay(row),
                   isOpen: model.opened.contains(id), toggle: { toggle(id) }) {
            fact("Old", reportTicket(row["oldTicket"]))
            fact("New", reportTicket(row["newTicket"]))
            fact("Issued", reportShow(row, "issuedAt"))
            ReportRow(label: "Remark", last: true) { remarkField(id: id, passenger: reportShow(row, "passenger")) }
        }
    }

    // MARK: S-REQ: every seat request with who asked, who decided and when

    @ViewBuilder private func seatsOutput(_ rows: [ReportJSON]) -> some View {
        if rows.isEmpty {
            muted("No seat requests for these dates.")
        } else {
            let count = { (status: String) in rows.filter { reportShow($0, "status") == status }.count }
            HStack(spacing: 7) {
                seatCount(rows.count, "Requested", SeatStyle.ink)
                seatCount(count("approved"), "Approved", SeatStyle.green)
                seatCount(count("rejected"), "Rejected", SeatStyle.red)
                seatCount(count("pending"), "Pending", SeatStyle.blue)
            }
            .padding(.bottom, 12)
            LazyVStack(spacing: 12) {
                ForEach(rows.indices, id: \.self) { seatCard(rows[$0]) }
            }
        }
    }

    private func seatCount(_ value: Int, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text("\(value)").font(LBSStyle.font(20, .heavy)).foregroundColor(color)
            Text(title).font(LBSStyle.font(11, .medium)).foregroundColor(SeatStyle.muted).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white).shadow(color: .css(0x3a5a9a, 0.09), radius: 5, x: 0, y: 3))
        .accessibilityElement(children: .combine)
    }

    private func seatCard(_ row: ReportJSON) -> some View {
        let status = reportShow(row, "status"), color = SeatStyle.color(status), title = status.capitalized
        let asked = reportText(row, "to") ?? reportText(row, "wish") ?? "-", given = reportText(row, "seat") ?? (status == "declined" ? reportText(row, "offer") : nil) ?? asked
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 11) {
                SeatPhoto(uid: reportText(row, "requestedUid") ?? "").frame(width: 40, height: 40).clipShape(Circle()).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("BN " + reportShow(row, "bn")).font(LBSStyle.font(15, .bold)).foregroundColor(SeatStyle.ink).lineLimit(1)
                        Spacer(minLength: 0)
                        SeatTagBadge(value: reportText(row, "tag") ?? "", size: 11)
                        Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(color)
                            .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(color.opacity(0.11))).fixedSize()
                    }
                    Text(reportShow(row, "from") + " → " + (reportText(row, "seat") ?? asked)).font(LBSStyle.font(15, .bold)).foregroundColor(.css(0x2f5db0))
                    Text(reportShow(row, "flight") + " · " + reportDay(row)).font(LBSStyle.font(12)).foregroundColor(SeatStyle.muted)
                }
            }
            Rectangle().fill(Color.css(0xdbe3f0)).frame(height: 1)
            seatStep("Requested", SeatStyle.blue, uid: "requestedUid", name: "requestedBy", time: "requestedAt", seat: asked, row: row)
            if let offer = reportText(row, "offer") {
                seatStep("Offered" + (reportText(row, "offerState").map { $0 == "open" ? "" : " · " + $0 } ?? ""), SeatStyle.amber,
                         uid: "offeredUid", name: "offeredBy", time: "offeredAt", seat: offer, row: row)
            }
            if status != "pending" {
                seatStep(title, color, uid: "closedUid", name: "closedBy", time: "closedAt", seat: given, row: row)
            }
        }
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white).shadow(color: .css(0x3a5a9a, 0.1), radius: 7, x: 0, y: 4))
    }

    private func seatStep(_ title: String, _ color: Color, uid: String, name: String, time: String, seat: String, row: ReportJSON) -> some View {
        HStack(spacing: 9) {
            SeatPhoto(uid: reportText(row, uid) ?? "").frame(width: 28, height: 28).clipShape(Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(LBSStyle.font(12.5, .bold)).foregroundColor(color)
                Text(reportShow(row, name)).font(LBSStyle.font(11.5)).foregroundColor(.css(0x4b5a80)).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(seat).font(LBSStyle.font(12.5, .bold)).foregroundColor(SeatStyle.ink).lineLimit(1)
                Text(reportText(row, time).map(ReportDates.dayTime) ?? "-").font(LBSStyle.font(11.5)).foregroundColor(.css(0x4b5a80))
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func casesOutput(_ rows: [ReportJSON]) -> some View {
        if rows.isEmpty {
            muted("No cases for these dates.")
        } else {
            Text("\(rows.count) case\(rows.count == 1 ? "" : "s")").font(LBSStyle.font(14, .semibold)).foregroundColor(LBSStyle.muted)
                .padding(.bottom, 12)
            LazyVStack(spacing: 14) {
                ForEach(rows.indices, id: \.self) { caseCard(rows[$0], id: "case|" + reportShow(rows[$0], "key")) }
            }
        }
    }

    /// Who wrote it, what happened, and what there is more of. A tap shows the whole case.
    private func caseCard(_ row: ReportJSON, id: String) -> some View {
        let isOpen = model.opened.contains(id), key = reportShow(row, "key"), who = reportText(row, "who") ?? ""
        let name = model.caseNames[who] ?? reportShow(row, "submittedBy")
        let time = reportText(row, "submittedAt").map(ReportDates.dayTime) ?? reportDay(row)
        let files = row["attachments"]?.list ?? [], record = reportText(row, "recordText")
        let count = model.commentCounts[key] ?? Int(row["commentCount"]?.amount ?? 0)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    CaseFace(image: model.caseFaces[who], name: name).frame(width: 38, height: 38).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(LBSStyle.font(15, .bold)).foregroundColor(LBSStyle.ink).lineLimit(1)
                        Text(time).font(LBSStyle.font(12, .medium)).foregroundColor(LBSStyle.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundColor(.css(0x8a9bb8))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                Text(reportShow(row, "caseText")).font(LBSStyle.font(16)).foregroundColor(LBSStyle.ink).lineSpacing(3)
                    .lineLimit(isOpen ? nil : 3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isOpen, record != nil || !files.isEmpty || count > 0 {
                    HStack(spacing: 16) {
                        if record != nil { caseMark("doc.text", "Record") }
                        if !files.isEmpty { caseMark("paperclip", "\(files.count)").accessibilityLabel("\(files.count) attachments") }
                        if count > 0 { caseMark("bubble.left", "\(count)").accessibilityLabel("\(count) comments") }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { toggle(id) }
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen {
                if let record = record { ReportScreenText(label: "Record", text: record, tint: LBSStyle.muted) }
                if !files.isEmpty {
                    Text("Attachments (\(files.count))").font(.system(size: 13, weight: .semibold)).foregroundColor(LBSStyle.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(files.indices, id: \.self) { index in
                                let path = "/case-report/attachment/\(key)/\(index)"
                                if reportText(files[index], "type") == "application/pdf" {
                                    ReportFile(path: path, name: reportShow(files[index], "name"))
                                } else {
                                    ReportPhoto(path: path)
                                }
                            }
                        }
                    }
                }
                Button { showChat(ReportChat(key: key, title: "Case · \(time) · \(name)")) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left").font(.system(size: 15, weight: .semibold))
                        Text(count > 0 ? "Comments (\(count))" : "Write a comment").font(LBSStyle.font(15, .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(LBSStyle.blue)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xedf3fc)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(shape.fill(Color.white).shadow(color: Color.css(0x3a5a9a, 0.09), radius: 9, x: 0, y: 6))
        .overlay(shape.strokeBorder(Color.css(0xe3eaf5)))
    }

    private func caseMark(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            Text(text).font(LBSStyle.font(13, .medium))
        }
        .foregroundColor(LBSStyle.muted)
        .accessibilityElement(children: .combine)
    }

    /// So do the comments of a case.
    private func showChat(_ chat: ReportChat?) {
        withAnimation(.easeOut(duration: 0.25)) { model.chatCase = chat }
        nav.setPageHidesTabs(chat != nil)
    }

    /// The calendar covers the page, so the tab bar goes away while it is open.
    private func showDates(_ show: Bool) {
        choosingDates = show
        nav.setPageHidesTabs(show)
    }
}
