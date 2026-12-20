import SwiftUI
import AVFoundation
import UIKit
import Vision

// Native Boarding (public/public/scan.html) and BAB / "Manual" (public/public/m-board.html).
// Same API calls, request bodies, validation and messages as the pages' inline scripts and
// /nbrd-review.js, /boarding-live.js, /scan-outbox.js and /flight-session.js. The look follows
// the pages' CSS at phone width: inline styles, nbrd-review.css, flight-navigation.css,
// aviation-glass.css, boarding-aurora.css, mobile-cloud-layout.css, nbrd-inline-add.css,
// boarding-scan.css, manual-board.css and pearl-white.css (the #f8f7f3 canvas wins).

// MARK: - Values from the page data (never trust the JSON shape)

private struct BoardingError: LocalizedError {
    let message: String
    var retryable = false
    init(_ message: String, retryable: Bool = false) {
        self.message = message
        self.retryable = retryable
    }
    var errorDescription: String? { message }
}

private func boardingMessage(_ error: Error) -> String {
    if let known = error as? LocalizedError, let text = known.errorDescription { return text }
    return error.localizedDescription
}

private func boardingIsBool(_ number: NSNumber) -> Bool {
    CFGetTypeID(number) == CFBooleanGetTypeID()
}

/// JavaScript truthiness of a JSON value.
private func boardingTruthy(_ value: Any?) -> Bool {
    guard let value = value, !(value is NSNull) else { return false }
    if let text = value as? String { return !text.isEmpty }
    if let number = value as? NSNumber {
        if boardingIsBool(number) { return number.boolValue }
        let double = number.doubleValue
        return double != 0 && !double.isNaN
    }
    return true
}

/// `data.x === true`
private func boardingIsTrue(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber, boardingIsBool(number) else { return false }
    return number.boolValue
}

/// JavaScript String(value) for JSON values ("" for null/undefined).
private func boardingString(_ value: Any?) -> String {
    guard let value = value, !(value is NSNull) else { return "" }
    if let text = value as? String { return text }
    if let number = value as? NSNumber {
        if boardingIsBool(number) { return number.boolValue ? "true" : "false" }
        let double = number.doubleValue
        if double.isFinite, double.rounded() == double, abs(double) < 1e15 { return String(Int64(double)) }
        return String(double)
    }
    return "\(value)"
}

/// `${value || ''}`
private func boardingOr(_ value: Any?) -> String {
    boardingTruthy(value) ? boardingString(value) : ""
}

/// Number.isSafeInteger / Number.isInteger for a JSON number.
private func boardingInteger(_ value: Any?) -> Int? {
    guard let value = value, !(value is String), let number = value as? NSNumber, !boardingIsBool(number) else { return nil }
    let double = number.doubleValue
    guard double.isFinite, double.rounded() == double, abs(double) <= 9_007_199_254_740_991 else { return nil }
    return Int(double)
}

/// JavaScript Number(value).
private func boardingNumber(_ value: Any?) -> Double {
    guard let value = value else { return .nan }
    if value is NSNull { return 0 }
    if let text = value as? String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? 0 : (Double(trimmed) ?? .nan)
    }
    if let number = value as? NSNumber { return number.doubleValue }
    return .nan
}

/// nbrd-review.js displayBn: String(bn || '').padStart(3, '0').slice(-3)
private func boardingDisplayBn(_ value: Any?) -> String {
    let text = boardingOr(value)
    let padded = String(repeating: "0", count: max(0, 3 - text.count)) + text
    return String(padded.suffix(3))
}

private func boardingErrorText(_ object: [String: Any], _ fallback: String) -> String {
    let text = boardingOr(object["error"])
    return text.isEmpty ? fallback : text
}

private struct BoardingRow {
    var raw: [String: Any]
    var hasNbrd: Bool { boardingTruthy(raw["nbrdBn"]) }
    var nbrdResolved: Bool { boardingTruthy(raw["nbrdResolved"]) }
}

private func boardingRows(_ value: Any?) -> [BoardingRow] {
    (value as? [Any] ?? []).compactMap { item in (item as? [String: Any]).map { BoardingRow(raw: $0) } }
}

private func boardingHasAny(_ row: BoardingRow, _ keys: [String]) -> Bool {
    keys.contains { boardingTruthy(row.raw[$0]) }
}

/// Sends a write once and gives up waiting after `seconds` (the page's AbortController).
private struct BoardingRawResponse: Sendable {
    let status: Int
    let body: Data
}

// MARK: - Look

private enum BoardingLook {
    static let page = Color.css(0xf8f7f3)
    static let ink = Color.css(0x092352)
    static let muted = Color.css(0x49658c)
    static let brand = Color.css(0x0756d6)
    static let ok = Color.css(0x087443)
    static let danger = Color.css(0xb42318)
    static let placeholder = Color.css(0x617da4)
    static let dialogText = Color.css(0x344054)

    /// A CSS linear-gradient(<deg>, …) in a unit box.
    static func linear(_ degrees: Double, _ stops: [(UInt32, Double, CGFloat)]) -> LinearGradient {
        let radians = degrees * Double.pi / 180
        let dx = CGFloat(sin(radians)) / 2
        let dy = CGFloat(-cos(radians)) / 2
        let gradientStops = stops.map { Gradient.Stop(color: Color.css($0.0, $0.1), location: $0.2) }
        return LinearGradient(gradient: Gradient(stops: gradientStops),
                              startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                              endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    static let primary = linear(110, [(0x5145ff, 1, 0), (0x0462f8, 1, 0.65), (0x15b8f6, 1, 1)])
    static let blue = linear(110, [(0x009aff, 1, 0), (0x0060ff, 1, 1)])
}

private enum BoardingFill {
    case primary, secondary, blue, tabOff, clearRed, green, red

    var background: AnyShapeStyle {
        switch self {
        case .primary: return AnyShapeStyle(BoardingLook.primary)
        case .secondary: return AnyShapeStyle(Color.white.opacity(0.70))
        case .blue: return AnyShapeStyle(BoardingLook.blue)
        case .tabOff: return AnyShapeStyle(Color.css(0xe4ebf8))
        case .clearRed: return AnyShapeStyle(Color.css(0xfff3f2))
        case .green: return AnyShapeStyle(Color.css(0x087443))
        case .red: return AnyShapeStyle(Color.css(0xb42318))
        }
    }

    var foreground: Color {
        switch self {
        case .secondary: return Color.css(0x064fca)
        case .tabOff: return Color.css(0x315989)
        case .clearRed: return Color.css(0xb42318)
        default: return Color.white
        }
    }

    var border: Color {
        switch self {
        case .secondary: return Color.white
        case .clearRed: return Color.css(0xf5b9b4)
        default: return Color.white.opacity(0.73)
        }
    }

    var shadow: Bool {
        switch self {
        case .secondary, .tabOff, .clearRed: return false
        default: return true
        }
    }
}

/// `.aviation-page button` and its variants.
private struct BoardingButtonStyle: ButtonStyle {
    var fill: BoardingFill
    var font: CGFloat = 14
    var minHeight: CGFloat = 46
    var radius: CGFloat? = nil
    var hPad: CGFloat = 18
    var vPad: CGFloat = 12
    var expand = false

    func makeBody(configuration: Configuration) -> some View {
        BoardingButtonBody(configuration: configuration, style: self)
    }
}

private struct BoardingButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: BoardingButtonStyle
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape: AnyShape = style.radius.map { AnyShape(RoundedRectangle(cornerRadius: $0, style: .continuous)) } ?? AnyShape(Capsule())
        configuration.label
            .font(.system(size: style.font, weight: .bold))
            .foregroundColor(style.fill.foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, style.hPad)
            .padding(.vertical, style.vPad)
            .frame(maxWidth: style.expand ? .infinity : nil, minHeight: style.minHeight)
            .background(shape.fill(style.fill.background)
                .shadow(color: style.fill.shadow ? Color.css(0x0954ec, 0.15) : Color.clear, radius: 8.5, x: 0, y: 7))
            .overlay(shape.stroke(style.fill.border, lineWidth: 1))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.55)
    }
}

private extension View {
    /// `.aviation-page .card` / `.board-section` at phone width (19px padding + 1px border).
    func boardingGlass() -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return self
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.white.opacity(0.68))
                .shadow(color: Color.css(0x2b60b8, 0.09), radius: 15, x: 0, y: 12))
            .overlay(shape.strokeBorder(Color.white.opacity(0.93), lineWidth: 1))
    }

    /// `.aviation-board .empty`
    func boardingEmptyStyle() -> some View {
        self
            .font(.system(size: 14, weight: .heavy))
            .foregroundColor(BoardingLook.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .padding(.horizontal, 10)
    }
}

private struct BoardingFieldBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape.fill(Color.white.opacity(0.88))
            .overlay(shape.strokeBorder(Color.css(0x7896c5, 0.22), lineWidth: 1))
    }
}

/// `.boarding-live-indicator`
private struct BoardingLiveDot: View {
    var body: some View {
        Circle()
            .fill(Color.css(0x35c99a))
            .frame(width: 10, height: 10)
            .background(Circle().fill(Color.css(0x35c99a, 0.145)).frame(width: 18, height: 18))
            .frame(width: 10, height: 10)
            .accessibilityLabel("Live boarding connection")
    }
}

/// The page's flight switch icon: M7 3v17m-4-4 4 4 4-4M17 21V4m-4 4 4-4 4 4 (viewBox 24).
private struct BoardingSwitchIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s, oy = rect.midY - 12 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        path.move(to: p(7, 3)); path.addLine(to: p(7, 20))
        path.move(to: p(3, 16)); path.addLine(to: p(7, 20)); path.addLine(to: p(11, 16))
        path.move(to: p(17, 21)); path.addLine(to: p(17, 4))
        path.move(to: p(13, 8)); path.addLine(to: p(17, 4)); path.addLine(to: p(21, 8))
        return path
    }
}

/// nbrd-review.js back icon: m10 5-7 7 7 7M3 12h13a5 5 0 0 1 5 5 (viewBox 24).
private struct BoardingBackIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s, oy = rect.midY - 12 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        path.move(to: p(10, 5)); path.addLine(to: p(3, 12)); path.addLine(to: p(10, 19))
        path.move(to: p(3, 12)); path.addLine(to: p(16, 12))
        path.addCurve(to: p(21, 17), control1: p(18.76, 12), control2: p(21, 14.24))
        return path
    }
}

/// nbrd-review.js #nbrd-hexagon clip path (objectBoundingBox units).
private struct BoardingHexagon: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: p(0.475, 0.012))
        path.addQuadCurve(to: p(0.525, 0.012), control: p(0.5, 0))
        path.addLine(to: p(0.975, 0.237))
        path.addQuadCurve(to: p(1, 0.278), control: p(1, 0.25))
        path.addLine(to: p(1, 0.722))
        path.addQuadCurve(to: p(0.975, 0.763), control: p(1, 0.75))
        path.addLine(to: p(0.525, 0.988))
        path.addQuadCurve(to: p(0.475, 0.988), control: p(0.5, 1))
        path.addLine(to: p(0.025, 0.763))
        path.addQuadCurve(to: p(0, 0.722), control: p(0, 0.75))
        path.addLine(to: p(0, 0.278))
        path.addQuadCurve(to: p(0.025, 0.237), control: p(0, 0.25))
        path.closeSubpath()
        return path
    }
}

/// `.nbrd-bubble` (red pending / green resolved).
private struct BoardingHexTile: View {
    let text: String
    let resolved: Bool
    let fontSize: CGFloat

    private var edge: UInt32 { resolved ? 0x065a34 : 0x971424 }
    private var top: UInt32 { resolved ? 0x36b980 : 0xff5866 }
    private var base: UInt32 { resolved ? 0x087443 : 0xef243b }
    private var bottom: UInt32 { resolved ? 0x04532e : 0xb80923 }

    var body: some View {
        ZStack {
            BoardingHexagon().fill(Color.css(edge))
            ZStack {
                BoardingHexagon().fill(BoardingLook.linear(155, [(top, 1, 0), (base, 1, 0.58), (bottom, 1, 1)]))
                BoardingHexagon().fill(BoardingLook.linear(145, [(0xffffff, 0.4, 0), (0xffffff, 0, 0.42)]))
            }
            .padding(1.5)
            Text(text)
                .font(.system(size: fontSize, weight: .black).monospacedDigit())
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: Color.black.opacity(0.27), radius: 1, x: 0, y: 1)
        }
    }
}

/// nbrd-review.js layoutHoneycomb: six columns, alternate rows offset by half a tile.
private struct BoardingHoneycomb: View {
    let rows: [BoardingRow]
    let available: CGFloat
    var onTap: ((BoardingRow) -> Void)? = nil

    struct Layout {
        var tile: CGSize
        var font: CGFloat
        var origins: [CGPoint]
        var height: CGFloat
    }

    static func layout(count: Int, available: CGFloat) -> Layout {
        let gap = max(2, min(4, available / 180))
        let inset: CGFloat = 3
        let columns = 6
        let width = max(1, (available - inset * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns))
        let height = width / CGFloat(3).squareRoot() * 2
        let start = (available - CGFloat(columns) * width - CGFloat(columns - 1) * gap) / 2
        var row = 0, column = 0
        var origins: [CGPoint] = []
        for _ in 0..<count {
            let offset = row % 2
            origins.append(CGPoint(x: start + (CGFloat(column) + CGFloat(offset) / 2) * (width + gap),
                                   y: inset + CGFloat(row) * (height * 0.75 + gap)))
            column += 1
            if column == columns - offset { column = 0; row += 1 }
        }
        let lastRow = column != 0 ? row : max(0, row - 1)
        return Layout(tile: CGSize(width: width, height: height),
                      font: max(11, min(30, width * 0.29)),
                      origins: origins,
                      height: inset * 2 + CGFloat(lastRow) * (height * 0.75 + gap) + height)
    }

    var body: some View {
        let layout = Self.layout(count: rows.count, available: available)
        ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.offset) { item in
                tile(item.element, layout: layout)
                    .offset(x: layout.origins[item.offset].x, y: layout.origins[item.offset].y)
            }
        }
        .frame(width: max(available, 0), height: layout.height, alignment: .topLeading)
    }

    @ViewBuilder private func tile(_ row: BoardingRow, layout: Layout) -> some View {
        let bn = boardingDisplayBn(row.raw["nbrdBn"])
        let face = BoardingHexTile(text: bn, resolved: row.nbrdResolved, fontSize: layout.font)
            .frame(width: layout.tile.width, height: layout.tile.height)
        if let onTap = onTap {
            Button { onTap(row) } label: { face }
                .buttonStyle(.plain)
                .contentShape(BoardingHexagon())
                .accessibilityLabel("BN \(bn), \(row.nbrdResolved ? "resolved" : "pending")")
        } else {
            face
        }
    }
}

private enum BoardingGlyphKind { case success, infant, warning, error }

/// `.dialog-icon` / `.nbrd-warning-icon`
private struct BoardingGlyph: View {
    let kind: BoardingGlyphKind

    private var symbol: String {
        switch kind {
        case .success, .infant: return "✓"
        case .warning: return "!"
        case .error: return "✕"
        }
    }

    private var stops: [(UInt32, Double, CGFloat)] {
        switch kind {
        case .success: return [(0x7dff4b, 1, 0), (0x26b50f, 1, 0.58), (0x168906, 1, 1)]
        case .infant: return [(0x7dd3fc, 1, 0), (0x2563eb, 1, 0.58), (0x123a73, 1, 1)]
        case .warning: return [(0xffe66a, 1, 0), (0xf59e0b, 1, 0.58), (0xb45309, 1, 1)]
        case .error: return [(0xff8a8a, 1, 0), (0xef2424, 1, 0.58), (0xb42318, 1, 1)]
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(BoardingLook.linear(145, stops))
                .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 10)
            // inset 0 8px 12px #fff7 / inset 0 -10px 18px #0003
            Circle().fill(LinearGradient(gradient: Gradient(stops: [
                Gradient.Stop(color: Color.white.opacity(0.35), location: 0),
                Gradient.Stop(color: Color.white.opacity(0), location: 0.3),
                Gradient.Stop(color: Color.black.opacity(0), location: 0.7),
                Gradient.Stop(color: Color.black.opacity(0.15), location: 1)
            ]), startPoint: .top, endPoint: .bottom))
            Text(symbol)
                .font(.system(size: 46, weight: .black))
                .foregroundColor(.white)
                .shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 2)
        }
        .frame(width: 78, height: 78)
        .accessibilityHidden(true)
    }
}

// MARK: - NBRD review (nbrd-review.js)

@MainActor
private final class BoardingNbrdReview: ObservableObject {
    struct Modal {
        var title: String
        var text: String
        var yesLabel: String
        var noLabel: String
        var warning: Bool
        var preview: [BoardingRow]
        var showBack: Bool
        var error = ""
        var busy = false
        var isStatusAction: Bool { yesLabel == "✓" && noLabel == "✕" }
    }

    @Published private(set) var rows: [BoardingRow] = []
    /// Text the page writes into the container instead of tiles (BAB: loading / load error).
    @Published var placeholder: String?
    /// The scan page shows nothing in the container until the first render.
    @Published private(set) var rendered = false
    @Published private(set) var modal: Modal?

    var onChanged: @MainActor () async -> Void = {}

    private var confirmAction: (@MainActor () async throws -> Void)?
    private var rejectAction: (@MainActor () async throws -> Void)?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var revision = 0
    private var loadSequence = 0

    var isOpen: Bool { modal != nil }

    func render(_ next: [BoardingRow]) {
        revision += 1
        func key(_ row: BoardingRow) -> Double {
            let number = boardingNumber(row.raw["nbrdBn"])
            return number.isNaN ? Double.infinity : number
        }
        rows = next.filter { $0.hasNbrd }.enumerated().sorted { a, b in
            let x = key(a.element), y = key(b.element)
            return x != y ? x < y : a.offset < b.offset
        }.map { $0.element }
        placeholder = nil
        rendered = true
    }

    /// GET /cbs-scan/nbrd-bns
    @discardableResult
    func load() async throws -> [BoardingRow] {
        let requestRevision = revision
        loadSequence += 1
        let sequence = loadSequence
        let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/nbrd-bns"))
        guard response.json != nil else { throw BoardingError("Unable to load NBRD.") }
        if !response.ok { throw BoardingError(boardingErrorText(response.object, "Unable to load NBRD.")) }
        if sequence == loadSequence && requestRevision == revision {
            render(boardingRows(response.object["rows"]))
        }
        return rows
    }

    private func post(_ path: String, _ body: [String: Any]) async throws {
        let response = try await NativeAPI.request(NativeSession.withFlight(path), method: "POST", json: body)
        guard response.json != nil else { throw BoardingError("Unable to save NBRD confirmation.") }
        if !response.ok { throw BoardingError(boardingErrorText(response.object, "Unable to save NBRD confirmation.")) }
    }

    func choose(title: String, text: String, yes: String = "✓", no: String = "✕",
                confirm: (@MainActor () async throws -> Void)?, reject: (@MainActor () async throws -> Void)? = nil,
                preview: [BoardingRow] = [], warning: Bool = false, showBack: Bool = true) async -> Bool {
        if modal != nil { return false }
        confirmAction = confirm
        rejectAction = reject
        modal = Modal(title: title, text: text, yesLabel: yes, noLabel: no, warning: warning, preview: preview, showBack: showBack)
        return await withCheckedContinuation { (waiter: CheckedContinuation<Bool, Never>) in
            self.continuation = waiter
        }
    }

    private func finish(_ value: Bool) {
        modal = nil
        confirmAction = nil
        rejectAction = nil
        let waiter = continuation
        continuation = nil
        waiter?.resume(returning: value)
    }

    private func run(_ action: (@MainActor () async throws -> Void)?, _ value: Bool) {
        guard var current = modal, !current.busy else { return }
        current.busy = true
        current.error = "Saving..."
        modal = current
        Task { @MainActor in
            do {
                if let action = action { try await action() }
                self.finish(value)
            } catch {
                if self.modal != nil {
                    self.modal?.error = boardingMessage(error)
                    self.modal?.busy = false
                }
            }
        }
    }

    func tapYes() { run(confirmAction, true) }

    func tapNo() {
        if let reject = rejectAction { run(reject, false) }
        else if modal?.busy == false { finish(false) }
    }

    func tapBack() {
        if modal?.busy == false { finish(false) }
    }

    /// Tapping a tile: ✓ resolved / ✕ pending (POST /cbs-scan/nbrd-bns/resolve).
    func details(_ row: BoardingRow) {
        let confirm: @MainActor () async throws -> Void = { [weak self] in
            guard let self = self else { return }
            try await self.setResolved(row, true)
        }
        let reject: @MainActor () async throws -> Void = { [weak self] in
            guard let self = self else { return }
            try await self.setResolved(row, false)
        }
        let text = boardingString(row.raw["nbrdDetail"]) + (row.nbrdResolved ? "\nResolved" : "")
        let title = "NBRD · BN " + boardingDisplayBn(row.raw["nbrdBn"])
        Task { @MainActor in
            _ = await self.choose(title: title, text: text, confirm: confirm, reject: reject, warning: true)
        }
    }

    private func setResolved(_ row: BoardingRow, _ resolved: Bool) async throws {
        if row.nbrdResolved != resolved {
            let body: [String: Any] = ["bn": row.raw["nbrdBn"] ?? NSNull(), "resolved": resolved]
            try await post("/cbs-scan/nbrd-bns/resolve", body)
        }
        let bn = boardingOr(row.raw["nbrdBn"])
        var next = rows
        if let index = next.firstIndex(where: { boardingOr($0.raw["nbrdBn"]) == bn }) {
            next[index].raw["nbrdResolved"] = resolved
        }
        render(next)
        await onChanged()
    }

    /// Before scanning: every unresolved NBRD must be acknowledged.
    func verify() async -> Bool {
        let pending = rows.filter { !$0.nbrdResolved }
        if pending.isEmpty { return true }
        return await choose(title: "Check Total Nbrd", text: "", yes: "Continue", no: "Add NBRD",
                            confirm: nil, preview: pending, showBack: false)
    }

    func board(bn: Any?, detail: String, confirm: @escaping @MainActor () async throws -> Void) async -> Bool {
        await choose(title: "NBRD · BN " + boardingDisplayBn(bn), text: detail, yes: "OK to Board", no: "NOT OK",
                     confirm: confirm, warning: true)
    }
}

/// The NBRD container (`#nbrd-bns` / `#nbrd-wrap`).
private struct BoardingNbrdArea: View {
    @ObservedObject var review: BoardingNbrdReview
    let available: CGFloat
    /// The tiles' 4px bottom margin stays inside the BAB grid item; on the scan page it collapses.
    var trailing: CGFloat = 0

    var body: some View {
        if let text = review.placeholder {
            Text(text).boardingEmptyStyle()
        } else if !review.rendered {
            EmptyView()
        } else if review.rows.isEmpty {
            Text("No NBRD records.")
                .font(.system(size: 14))
                .foregroundColor(Color.css(0x667085))
                .padding(.top, 14)
        } else {
            BoardingHoneycomb(rows: review.rows, available: available, onTap: { review.details($0) })
                .padding(.top, 8)
                .padding(.bottom, trailing)
        }
    }
}

/// `.nbrd-modal` (a <dialog>; above the message dialog).
private struct BoardingNbrdModalView: View {
    @ObservedObject var review: BoardingNbrdReview
    let modal: BoardingNbrdReview.Modal
    let width: CGFloat

    var body: some View {
        let cardWidth = min(420, width - 32)
        let hasText = !modal.text.isEmpty
        let hasPreview = !modal.preview.isEmpty
        let actionFont = modal.isStatusAction ? 32 : min(18, max(15, width * 0.04))
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        ZStack {
            Color.css(0x0c1420, 0.5).ignoresSafeArea()
            VStack(spacing: 0) {
                if modal.warning { BoardingGlyph(kind: .warning).padding(.bottom, 14) }
                Text(modal.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(BoardingLook.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if hasText {
                    Text(modal.text)
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundColor(BoardingLook.dialogText)
                        .lineSpacing(4)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
                if hasPreview {
                    BoardingHoneycomb(rows: modal.preview, available: cardWidth - 56)
                        .padding(.top, hasText ? 22 : 12)
                }
                if !modal.error.isEmpty {
                    Text(modal.error)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(BoardingLook.danger)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, hasPreview ? 4 : (hasText ? 22 : 12))
                }
                HStack(spacing: 12) {
                    Button(modal.yesLabel) { review.tapYes() }
                        .buttonStyle(BoardingButtonStyle(fill: .green, font: actionFont, minHeight: modal.isStatusAction ? 58 : 50,
                                                         hPad: 12, vPad: 13, expand: true))
                        .accessibilityLabel(modal.isStatusAction ? "Mark NBRD resolved" : modal.yesLabel)
                    Button(modal.noLabel) { review.tapNo() }
                        .buttonStyle(BoardingButtonStyle(fill: .red, font: actionFont, minHeight: modal.isStatusAction ? 58 : 50,
                                                         hPad: 12, vPad: 13, expand: true))
                        .accessibilityLabel(modal.isStatusAction ? "Mark NBRD pending" : modal.noLabel)
                }
                .disabled(modal.busy)
                .padding(.top, 22)
            }
            .padding(28)
            .frame(width: max(cardWidth, 0))
            .background(shape.fill(Color.white.opacity(0.96))
                .shadow(color: Color.black.opacity(0.27), radius: 35, x: 0, y: 20))
            .overlay(alignment: .topTrailing) {
                if modal.showBack {
                    Button { review.tapBack() } label: {
                        BoardingBackIcon()
                            .stroke(BoardingLook.brand, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .frame(width: 24, height: 24)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.css(0xedf4ff))
                                .shadow(color: Color.css(0x0954ec, 0.15), radius: 8.5, x: 0, y: 7))
                            .overlay(Circle().stroke(Color.white.opacity(0.73), lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(modal.busy)
                    .opacity(modal.busy ? 0.55 : 1)
                    .accessibilityLabel("Back")
                    .padding(16)
                }
            }
        }
    }
}

/// `#nbrd-form` (nbrd-inline-add.css): BN, message select and Add in one row.
private struct BoardingNbrdForm: View {
    @Binding var bn: String
    @Binding var message: String
    let width: CGFloat
    var disabled = false
    var focus: FocusState<Bool>.Binding
    var status: String? = nil
    let submit: () -> Void

    static let options = ["NBRD", "SEAT CHANGE", "INV UPGRADE", "VISA", "RE-SWIPE"]

    var body: some View {
        // grid-template-columns: minmax(0,1.5fr) minmax(82px,1fr) minmax(64px,.7fr); gap 8px
        let unit = max(0, width - 16) / 3.2
        let second = max(82, unit)
        let third = max(64, unit * 0.7)
        let first = max(0, width - 16 - second - third)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("", text: $bn, prompt: Text("94 or 0094").foregroundColor(BoardingLook.placeholder))
                    .keyboardType(.numberPad)
                    .focused(focus)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(BoardingLook.ink)
                    .padding(.horizontal, 10)
                    .frame(width: first, height: 40)
                    .background(BoardingFieldBackground())
                    .accessibilityLabel("BN")
                Menu {
                    ForEach(Self.options, id: \.self) { option in
                        Button(option) { message = option }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(message)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(BoardingLook.ink)
                    .padding(.horizontal, 10)
                    .frame(width: second, height: 40)
                    .background(BoardingFieldBackground())
                }
                .tint(BoardingLook.ink)
                .accessibilityLabel("NBRD Message")
                Button("Add", action: submit)
                    .buttonStyle(BoardingButtonStyle(fill: .blue, font: 13, minHeight: 40, radius: 10, hPad: 10, vPad: 8, expand: true))
                    .frame(width: third)
            }
            if let status = status {
                Text(status)
                    .font(.system(size: 13))
                    .foregroundColor(BoardingLook.muted)
                    .padding(.top, 4)
            }
        }
        .disabled(disabled)
    }
}

// MARK: - Live updates (boarding-live.js)

/// GET /cbs-scan/live-state, then the /cbs-scan/live-stream event stream (EventSource), read
/// with URLSession. Same revision rules and status texts as boarding-live.js.
@MainActor
private final class BoardingLive {
    private let onBoard: @MainActor ([String: Any]) -> Void
    private let onStatus: @MainActor (String) -> Void
    private var revision = -1
    private var closed = false
    private var retryTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?

    init(onBoard: @escaping @MainActor ([String: Any]) -> Void, onStatus: @escaping @MainActor (String) -> Void) {
        self.onBoard = onBoard
        self.onStatus = onStatus
    }

    func close() {
        closed = true
        retryTask?.cancel()
        streamTask?.cancel()
    }

    private func accept(_ data: [String: Any]) {
        guard let next = boardingInteger(data["revision"]), next >= revision else { return }
        revision = next
        onBoard(data)
    }

    /// true while live updates are (or will be) used; false: load the board by hand.
    func initialize() async -> Bool {
        do {
            let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/live-state"))
            guard response.json != nil else { throw BoardingError("Live updates unavailable.") }
            let data = response.object
            if !response.ok { throw BoardingError(boardingErrorText(data, "Live updates unavailable.")) }
            if closed { return false }
            if !boardingTruthy(data["live"]) {
                onStatus("Manual refresh")
                return false
            }
            accept(data)
            connect()
            return true
        } catch {
            if !closed {
                onStatus("Reconnecting…")
                retryTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    guard let self = self, !Task.isCancelled, !self.closed else { return }
                    _ = await self.initialize()
                }
            }
            return true
        }
    }

    private func connect() {
        streamTask?.cancel()
        streamTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            await self.stream()
        }
    }

    private func stream() async {
        var retry: UInt64 = 3_000_000_000
        while !closed && !Task.isCancelled {
            do {
                guard let url = URL(string: NativeAPI.host + NativeSession.withFlight("/cbs-scan/live-stream")) else { return }
                var request = URLRequest(url: url, timeoutInterval: 60)
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                let token = try await NativeAuth.shared.token()
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                if let scope = NativeAuth.shared.scope { request.setValue(scope, forHTTPHeaderField: "X-Workspace-Account") }
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    // EventSource gives up for good after a non-200 answer.
                    if !closed { onStatus("Reconnecting…") }
                    return
                }
                // Each connection starts with an authoritative full snapshot.
                revision = -1
                onStatus("Live")
                var event = ""
                var data = ""
                for try await line in bytes.lines {
                    if closed || Task.isCancelled { return }
                    if line.isEmpty {
                        if !data.isEmpty { dispatch(event, data) }
                        event = ""
                        data = ""
                        continue
                    }
                    if line.hasPrefix(":") { continue }
                    let field: String
                    var value = ""
                    if let colon = line.firstIndex(of: ":") {
                        field = String(line[..<colon])
                        value = String(line[line.index(after: colon)...])
                        if value.hasPrefix(" ") { value.removeFirst() }
                    } else {
                        field = line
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
                    case "retry":
                        if let ms = UInt64(value) { retry = ms * 1_000_000 }
                    default:
                        break
                    }
                }
            } catch {
                if closed || Task.isCancelled { return }
            }
            if closed || Task.isCancelled { return }
            onStatus("Reconnecting…")
            try? await Task.sleep(nanoseconds: retry)
        }
    }

    private func dispatch(_ event: String, _ data: String) {
        guard event == "board" else { return }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            onStatus("Unable to read live update.")
            return
        }
        accept(object)
    }
}

// MARK: - Camera (ZXing BrowserPDF417Reader on the web)
//
// Two readers run on the same camera, and whichever reads a PDF417 first wins:
// AVFoundation's metadata reader and Vision's barcode detector (which reads boarding-pass
// PDF417 more reliably: small, curved, rotated or glossy codes). The camera zooms in so a
// boarding pass held close enough to fill the frame is still in focus (the wide camera of
// recent iPhones cannot focus closer than about 15–20 cm), as Apple's AVCamBarcode does.

private final class BoardingCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onCode: (@MainActor (String) -> Void)?
    private let queue = DispatchQueue(label: "net.mufcapp.boarding.camera")
    private let frames = DispatchQueue(label: "net.mufcapp.boarding.frames")
    private var configured = false
    private var frameCount = 0
    private var visionBusy = false
    private lazy var request: VNDetectBarcodesRequest = {
        let request = VNDetectBarcodesRequest { [weak self] request, _ in
            guard let self = self else { return }
            let results = request.results as? [VNBarcodeObservation] ?? []
            for result in results where result.symbology == .pdf417 {
                if let text = result.payloadStringValue, !text.isEmpty {
                    self.found(text)
                    return
                }
            }
        }
        request.symbologies = [.pdf417]
        return request
    }()

    func start() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted { throw BoardingError("Camera permission denied.") }
        default:
            throw BoardingError("Camera permission denied. Allow camera access for MUFC in Settings.")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure() throws {
        if configured { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else {
            throw BoardingError("No camera available.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw BoardingError("Unable to start the camera.")
        }
        session.addInput(input)
        let metadata = AVCaptureMetadataOutput()
        guard session.canAddOutput(metadata) else {
            session.commitConfiguration()
            throw BoardingError("Unable to start the camera.")
        }
        session.addOutput(metadata)
        metadata.setMetadataObjectsDelegate(self, queue: frames)
        metadata.metadataObjectTypes = [AVMetadataObject.ObjectType.pdf417].filter { metadata.availableMetadataObjectTypes.contains($0) }
        let video = AVCaptureVideoDataOutput()
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        if session.canAddOutput(video) {
            session.addOutput(video)
            video.setSampleBufferDelegate(self, queue: frames)
        }
        session.commitConfiguration()
        // applyCameraFocus(): continuous focus, exposure and white balance where supported,
        // focus favouring near subjects, and the zoom that keeps a close pass in focus.
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = false }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.videoZoomFactor = Self.zoom(for: device)
            device.unlockForConfiguration()
        }
        configured = true
    }

    /// AVCamBarcode: the zoom at which a code `codeWidth` mm wide fills `fill` of the frame
    /// at the camera's minimum focus distance (1 when the camera focuses close enough).
    private static func zoom(for device: AVCaptureDevice) -> CGFloat {
        let minimumFocus = Float(device.minimumFocusDistance)  // mm, -1 when unknown
        guard minimumFocus > 0 else { return 1 }
        let codeWidth: Float = 60, fill: Float = 0.8
        let halfAngle = device.activeFormat.videoFieldOfView / 2 * .pi / 180
        let distance = (codeWidth / fill) / tan(halfAngle)
        guard distance < minimumFocus else { return 1 }
        let factor = CGFloat(minimumFocus / distance)
        return max(1, min(factor, min(device.activeFormat.videoMaxZoomFactor, 3)))
    }

    private func found(_ text: String) {
        let handler = onCode
        Task { @MainActor in handler?(text) }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for object in metadataObjects {
            guard let code = object as? AVMetadataMachineReadableCodeObject, let text = code.stringValue, !text.isEmpty else { continue }
            found(text)
            return
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Every third frame (about 10 a second) is enough and keeps the phone cool.
        frameCount += 1
        guard frameCount % 3 == 0, !visionBusy, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        visionBusy = true
        defer { visionBusy = false }
        // The sensor is landscape; the phone is held upright.
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:])
        try? handler.perform([request])
    }
}

private final class BoardingPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}

private struct BoardingCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> BoardingPreviewUIView {
        let view = BoardingPreviewUIView()
        view.backgroundColor = .clear
        view.previewLayer?.videoGravity = .resizeAspectFill
        view.previewLayer?.session = session
        return view
    }

    func updateUIView(_ uiView: BoardingPreviewUIView, context: Context) {}
}

// MARK: - Boarding (scan.html)

@MainActor
private final class BoardingScanModel: ObservableObject {
    enum Tone { case plain, ok, err }
    struct Dialog {
        var title: String
        var message: String
        var icon: BoardingGlyphKind?
    }
    private struct Pending: Codable {
        let id: String
        let text: String
    }

    @Published var status = "Ready."
    @Published var tone = Tone.plain
    @Published var dialog: Dialog?
    @Published var okDisabled = false
    @Published var startDisabled = false
    @Published var scanning = false
    @Published var pendingCount = 0
    @Published var liveIndicator = false
    @Published var nbrdLiveHidden = true
    @Published var nbrdLiveText = ""
    @Published var bn = ""
    @Published var nbrdMessage = "NBRD"
    @Published var focusToken = 0
    @Published var loadError: String?
    @Published var flightLabel = "MU586 · MU9586 · MU578"

    let review = BoardingNbrdReview()
    let camera = BoardingCamera()

    private var live: BoardingLive?
    private var started = false
    private var pumpTask: Task<Void, Never>?
    private var outboxKey: String?
    private var outbox: [Pending] = []
    private var outboxBusy = false
    private var scanBusy = false
    private var nbrdVerified = false
    private var liveNbrdCount = 0
    private var liveNbrdFresh = false
    private var reviewTokens: [String: String] = [:]
    private var lastScanText = ""
    private var lastScanAt = Date.distantPast

    func start(_ nav: WebNavigator) {
        guard !started else { return }
        guard let flightNo = NativeSession.flightNo, let flightDate = NativeSession.flightDate else {
            Task { @MainActor in nav.load(path: "/flights.html") }
            return
        }
        started = true
        flightLabel = "\(flightNo) · \(flightDate)"
        review.onChanged = { [weak self] in
            guard let self = self else { return }
            _ = try? await self.review.load()
        }
        camera.onCode = { [weak self] text in self?.detected(text) }
        let live = BoardingLive(onBoard: { [weak self] data in self?.liveBoard(data) },
                                onStatus: { [weak self] status in self?.liveStatus(status) })
        self.live = live
        Task { @MainActor in _ = await live.initialize() }
        openOutbox(key: "boarding-outbox:native:\(flightNo):\(flightDate)")
        pumpTask?.cancel()
        pumpTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let model = self, !Task.isCancelled else { return }
                await model.pump()
            }
        }
        Task { @MainActor in await self.verifyNbrd() }
    }

    func stop() {
        started = false
        pumpTask?.cancel()
        pumpTask = nil
        live?.close()
        live = nil
        camera.stop()
        scanning = false
    }

    func setStatus(_ text: String, _ tone: Tone = .plain) {
        status = text
        self.tone = tone
    }

    func showMessage(_ message: String, _ title: String = "Message", _ icon: BoardingGlyphKind? = nil) {
        dialog = Dialog(title: title, message: message, icon: icon)
    }

    func hideMessage() {
        dialog = nil
        if scanning && !scanBusy { setStatus("Scanning") }
        Task { @MainActor in await self.pump() }
    }

    // Live NBRD state under the form.
    private func liveBoard(_ data: [String: Any]) {
        let rows = boardingRows(data["rows"])
        liveNbrdCount = rows.filter { $0.hasNbrd }.count
        liveNbrdFresh = boardingIsTrue(data["nbrdFresh"])
        review.render(rows)
        nbrdLiveHidden = liveNbrdFresh
        nbrdLiveText = boardingTruthy(data["nbrdFresh"])
            ? "NBRD live · \(liveNbrdCount) entries"
            : "NBRD updates unavailable. Please wait before scanning."
    }

    private func liveStatus(_ status: String) {
        liveIndicator = status == "Live"
        nbrdLiveHidden = (status == "Live" && liveNbrdFresh) || status == "Manual refresh"
        if status == "Live" {
            nbrdLiveText = liveNbrdFresh ? "NBRD live · \(liveNbrdCount) entries" : "NBRD updates unavailable. Please wait before scanning."
        } else {
            nbrdLiveText = status == "Manual refresh" ? "NBRD checked when scanning" : "NBRD · \(status)"
        }
    }

    // Outbox (scan-outbox.js): decoded passes are kept until the server gives a definitive answer.
    private func openOutbox(key: String) {
        outboxKey = key
        outbox = []
        if let data = UserDefaults.standard.data(forKey: key) {
            guard let items = try? JSONDecoder().decode([Pending].self, from: data) else {
                outboxKey = nil
                let message = "Unable to read pending scans."
                setStatus(message, .err)
                showMessage(message, "Message", .error)
                return
            }
            outbox = items
        }
        pendingCount = outbox.count
    }

    private func writeOutbox(_ next: [Pending]) {
        guard let key = outboxKey else { return }
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: key) }
        outbox = next
        pendingCount = next.count
    }

    private func capture(_ text: String) {
        guard outboxKey != nil else { return }
        if outbox.contains(where: { $0.text == text }) { return }
        writeOutbox(outbox + [Pending(id: UUID().uuidString.lowercased(), text: text)])
        Task { @MainActor in await self.pump() }
    }

    func pump() async {
        guard !outboxBusy, let item = outbox.first, nbrdVerified, dialog == nil, !review.isOpen else { return }
        outboxBusy = true
        scanBusy = true
        let done = await handleText(item)
        scanBusy = false
        if done { writeOutbox(outbox.filter { $0.id != item.id }) }
        outboxBusy = false
    }

    private func detected(_ text: String) {
        guard scanning, nbrdVerified else { return }
        let now = Date()
        if text == lastScanText && dialog != nil { return }
        if text == lastScanText && now.timeIntervalSince(lastScanAt) < 2.5 { return }
        capture(text)
        lastScanText = text
        lastScanAt = now
    }

    /// true: remove the item from the outbox (saved, or a definitive refusal).
    private func handleText(_ item: Pending) async -> Bool {
        startDisabled = true
        setStatus("Saving...")
        let waiting = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self = self, !Task.isCancelled else { return }
            self.setStatus("等待，请保持页面打开。")
            self.showMessage("等待，请保持页面打开。")
            self.okDisabled = true
        }
        var result: Bool
        do {
            try await saveScan(item.text, requestId: item.id, confirmationToken: nil, onResponse: { waiting.cancel() })
            result = true
        } catch {
            let message = boardingMessage(error)
            let retryable = (error as? BoardingError)?.retryable ?? false
            setStatus(message, .err)
            if retryable { dialog = nil } else { showMessage(message.isEmpty ? "Not saved. Please scan again." : message, "Message", .error) }
            result = !retryable
        }
        waiting.cancel()
        okDisabled = false
        startDisabled = !nbrdVerified
        return result
    }

    /// POST /cbs-scan { rawScan, requestId, reviewToken, confirmationToken }
    private func saveScan(_ rawScan: String, requestId: String?, confirmationToken: String?,
                          onResponse: @escaping @MainActor () -> Void) async throws {
        var body: [String: Any] = ["rawScan": rawScan]
        if let requestId = requestId { body["requestId"] = requestId }
        if let token = reviewTokens[rawScan] { body["reviewToken"] = token }
        if let confirmationToken = confirmationToken { body["confirmationToken"] = confirmationToken }
        let unconfirmed = BoardingError("保存未确认，已保留待提交记录。恢复连接后重试。", retryable: true)
        let path = NativeSession.withFlight("/cbs-scan")
        let payload = body
        let work = Task { () async throws -> BoardingRawResponse in
            let response = try await NativeAPI.request(path, method: "POST", json: payload)
            return BoardingRawResponse(status: response.status, body: response.body)
        }
        let timer = Task {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            work.cancel()
        }
        let raw: BoardingRawResponse
        do {
            raw = try await work.value
            timer.cancel()
        } catch {
            timer.cancel()
            throw unconfirmed
        }
        let response = NativeAPI.Response(status: raw.status, body: raw.body)
        guard response.json != nil else { throw unconfirmed }
        onResponse()
        let data = response.object
        if !response.ok {
            let code = boardingString(data["code"])
            if code == "NBRD_MESSAGE" {
                let token = data["confirmationToken"] as? String
                reviewTokens[rawScan] = token
                let detail = boardingOr(data["detail"])
                if !boardingTruthy(data["canBoard"]) {
                    showMessage("NBRD message" + (detail.isEmpty ? "" : "\n" + detail), "Message", .warning)
                } else {
                    let boarded = await review.board(bn: data["bn"], detail: detail, confirm: { [weak self] in
                        guard let self = self else { return }
                        try await self.saveScan(rawScan, requestId: requestId, confirmationToken: token, onResponse: onResponse)
                    })
                    if boarded { return }
                    setStatus("NBRD retained. Scan again when ready.", .err)
                }
                return
            }
            let message: String
            switch code {
            case "WRONG_FLIGHT": message = "wrong flight"
            case "DUPLICATE_BN": message = "Duplicate BN"
            case "SHEETS_QUOTA": message = "Not saved. Please try again after Google Sheets recovers."
            default: message = boardingErrorText(data, "Scan failed")
            }
            let retryable = response.status >= 500 || response.status == 429
                || !["WRONG_FLIGHT", "DUPLICATE_BN", "SCAN_FORMAT", "SCAN_ERROR"].contains(code)
            throw BoardingError(message, retryable: retryable)
        }
        guard boardingIsTrue(data["ok"]), boardingTruthy(data["bn"]), boardingInteger(data["rowNumber"]) != nil else {
            throw BoardingError("保存未确认，待提交记录已保留。", retryable: true)
        }
        reviewTokens[rawScan] = nil
        let bn = boardingString(data["bn"])
        let infant = boardingTruthy(data["isInfant"])
        setStatus(infant ? "Saved INFANT BN \(bn)" : "Saved BN \(bn)", .ok)
        showMessage(infant ? "Input successful infant BN \(bn)" : "Input successful BN \(bn)",
                    infant ? "Infant" : "Success", infant ? .infant : .success)
        if let rows = data["nbrdRows"] as? [Any] {
            review.render(boardingRows(rows))
        } else {
            Task { @MainActor in _ = try? await self.review.load() }
        }
    }

    func verifyNbrd() async {
        startDisabled = true
        do {
            try await review.load()
            loadError = nil
            nbrdVerified = await review.verify()
            startDisabled = !nbrdVerified
            if !nbrdVerified { focusToken += 1 }
        } catch {
            let message = boardingMessage(error)
            loadError = message
            setStatus(message, .err)
            showMessage(message + " Please reload to check NBRD.", "Message", .error)
        }
    }

    /// POST /cbs-scan/nbrd-bns { entries: [{ bn, detail }] }
    func addNbrd() async {
        let digits = String(bn.filter { ("0"..."9").contains($0) })
        guard (1...4).contains(digits.count) else { showMessage("BN must be 1 to 4 digits."); return }
        let detail = nbrdMessage
        guard !detail.isEmpty else { showMessage("NBRD message is required."); return }
        do {
            setStatus("Saving NBRD...")
            let body: [String: Any] = ["entries": [["bn": digits, "detail": detail]]]
            let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/nbrd-bns"), method: "POST", json: body)
            if !response.ok { throw BoardingError(boardingErrorText(response.object, "NBRD save failed")) }
            bn = ""
            nbrdMessage = "NBRD"
            try await review.load()
            if !nbrdVerified {
                nbrdVerified = await review.verify()
                startDisabled = !nbrdVerified
            }
            let padded = String(repeating: "0", count: max(0, 4 - digits.count)) + digits
            let short = String(padded.suffix(3))
            setStatus("Saved NBRD BN \(short)", .ok)
            showMessage("NBRD saved BN \(short)", "Success", .success)
        } catch {
            let message = boardingMessage(error)
            setStatus(message.isEmpty ? "NBRD save failed" : message, .err)
            showMessage(message.isEmpty ? "NBRD save failed" : message)
        }
    }

    func startScan() {
        guard nbrdVerified, !review.isOpen, outboxKey != nil, !scanning else { return }
        scanning = true
        Task { @MainActor in
            do {
                try await self.camera.start()
                if !self.scanning { self.camera.stop(); return }
                self.setStatus("Scanning")
            } catch {
                self.scanning = false
                let message = boardingMessage(error)
                self.setStatus(message, .err)
                self.showMessage(message)
            }
        }
    }

    func stopScan() {
        camera.stop()
        scanning = false
        setStatus("Stopped.")
    }
}

struct NativeBoardingView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = BoardingScanModel()

    var body: some View {
        BoardingScanScreen(nav: nav, model: model, review: model.review)
            .onAppear { model.start(nav) }
            .onDisappear { model.stop() }
    }
}

private struct BoardingScanScreen: View {
    @ObservedObject var nav: WebNavigator
    @ObservedObject var model: BoardingScanModel
    @ObservedObject var review: BoardingNbrdReview
    @FocusState private var bnFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let viewport = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            ZStack {
                BoardingLook.page.ignoresSafeArea()
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 0) {
                            header
                                .padding(.top, 18)
                                .padding(.bottom, 20)
                            VStack(spacing: 16) {
                                if let error = model.loadError {
                                    NativeErrorCard(title: "NBRD unavailable", message: error, dark: false,
                                                    retry: { Task { await model.verifyNbrd() } },
                                                    webVersion: { nav.showWebVersion() })
                                }
                                nbrdCard(inner: width - 68)
                                    .id("nbrd-form")
                                boardingCard(inner: width - 68, viewport: viewport)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 40 + 120)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.focusToken) { _ in
                        withAnimation { scroller.scrollTo("nbrd-form", anchor: .center) }
                        bnFocused = true
                    }
                }
                if let dialog = model.dialog {
                    messageDialog(dialog, width: width)
                }
                if let modal = review.modal {
                    BoardingNbrdModalView(review: review, modal: modal, width: width)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { nav.load(path: "/flights.html") } label: {
                Text("MUFC")
                    .font(.system(size: 24, weight: .black).italic())
                    .tracking(-0.8)
                    .foregroundColor(Color.css(0x0c2b59))
                    .shadow(color: Color.white.opacity(0.8), radius: 0, x: 0, y: 1)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Button("BAB") { nav.load(path: "/m-board.html") }
                .buttonStyle(BoardingButtonStyle(fill: .secondary))
            Button("BOX") { nav.load(path: "/box.html") }
                .buttonStyle(BoardingButtonStyle(fill: .secondary))
        }
    }

    private func nbrdCard(inner: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("NBRD")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(BoardingLook.ink)
            BoardingNbrdArea(review: review, available: inner)
            BoardingNbrdForm(bn: $model.bn, message: $model.nbrdMessage, width: inner, focus: $bnFocused,
                             status: model.nbrdLiveHidden ? nil : model.nbrdLiveText) {
                Task { await model.addNbrd() }
            }
            .padding(.top, 10)
        }
        .boardingGlass()
    }

    private func boardingCard(inner: CGFloat, viewport: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                WebVersionTitle(nav: nav) {
                    HStack(spacing: 10) {
                        if model.liveIndicator { BoardingLiveDot() }
                        Text("Boarding")
                            .font(.system(size: 28, weight: .bold))
                            .tracking(-0.6)
                            .foregroundColor(BoardingLook.ink)
                    }
                }
                Spacer(minLength: 0)
                Button { nav.load(path: "/flights.html") } label: {
                    BoardingSwitchIcon()
                        .stroke(BoardingLook.brand, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 26, height: 26)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch flight")
            }
            .padding(.top, 2)
            .padding(.bottom, 13)
            Text(model.flightLabel)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color.css(0x0649bd))
                .padding(.bottom, 18)
            cameraWrap(width: inner, height: min(inner * 3 / 4, viewport * 0.42))
            HStack(spacing: 10) {
                Button("Start Scan") { model.startScan() }
                    .buttonStyle(BoardingButtonStyle(fill: .primary, expand: true))
                    .disabled(model.startDisabled)
                Button("Stop") { model.stopScan() }
                    .buttonStyle(BoardingButtonStyle(fill: .secondary, expand: true))
            }
            .padding(.top, 14)
            Text(model.status)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(statusColor)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .topLeading)
                .padding(.vertical, 13)
            if model.pendingCount > 0 {
                Text(verbatim: "待保存 \(model.pendingCount) 张，请勿放行未显示保存成功的旅客。")
                    .font(.system(size: 16))
                    .foregroundColor(BoardingLook.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
                    .padding(.bottom, 16)
            }
        }
        .boardingGlass()
    }

    private var statusColor: Color {
        switch model.tone {
        case .plain: return BoardingLook.muted
        case .ok: return BoardingLook.ok
        case .err: return BoardingLook.danger
        }
    }

    private func cameraWrap(width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return ZStack {
            BoardingLook.linear(145, [(0xb5dafa, 1, 0), (0x76acf0, 1, 1)])
            if model.scanning {
                BoardingCameraPreview(session: model.camera.session)
            }
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(Color.white.opacity(0.79), lineWidth: 2)
                .frame(width: min(width * 0.78, 560), height: height * 0.34)
        }
        .frame(width: max(width, 0), height: max(height, 0))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
    }

    private func messageDialog(_ dialog: BoardingScanModel.Dialog, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return ZStack {
            Color.css(0x0c1420, 0.48).ignoresSafeArea()
            VStack(spacing: 0) {
                if let icon = dialog.icon {
                    BoardingGlyph(kind: icon).padding(.bottom, 14)
                }
                Text(dialog.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(BoardingLook.ink)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 12)
                Text(dialog.message)
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundColor(BoardingLook.dialogText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 22)
                Button("OK") { model.hideMessage() }
                    .buttonStyle(BoardingButtonStyle(fill: .primary, expand: true))
                    .disabled(model.okDisabled)
            }
            .padding(28)
            .frame(width: max(min(420, width * 0.92), 0))
            .background(shape.fill(Color.white.opacity(0.96))
                .shadow(color: Color.black.opacity(0.28), radius: 35, x: 0, y: 22))
        }
    }
}

// MARK: - BAB / Manual (m-board.html)

@MainActor
private final class BoardingBABModel: ObservableObject {
    @Published var status = ""
    @Published var statusError = false
    @Published var scanRows: [BoardingRow] = []
    @Published var infantRows: [BoardingRow] = []
    @Published var scanPlaceholder: String? = "Loading boarding records..."
    @Published var infantPlaceholder: String? = "Loading infant scans..."
    @Published var newKeys: Set<String> = []
    @Published var infantTab = false
    @Published var refreshDisabled = false
    @Published var clearDisabled = false
    @Published var formDisabled = false
    @Published var liveIndicator = false
    @Published var bn = ""
    @Published var nbrdMessage = "NBRD"
    @Published var loadError: String?
    @Published var confirmingClear = false
    @Published var clearPrompt = ""
    @Published var scrollToken = 0
    var scrollTarget: String?

    let review = BoardingNbrdReview()

    private var live: BoardingLive?
    private var started = false
    private var currentRecordKeys = Set<String>()
    private var boardRevision = -1
    private var mutationRunning = false
    private var deferredBoard: [String: Any]?

    init() {
        review.placeholder = "Loading NBRD..."
    }

    func start(_ nav: WebNavigator) {
        guard !started else { return }
        guard NativeSession.flight != nil else {
            Task { @MainActor in nav.load(path: "/flights.html") }
            return
        }
        started = true
        review.onChanged = { [weak self] in
            guard let self = self else { return }
            await self.loadBoard()
        }
        let live = BoardingLive(onBoard: { [weak self] data in self?.applyLiveBoard(data) },
                                onStatus: { [weak self] status in self?.liveIndicator = status == "Live" })
        self.live = live
        Task { @MainActor [weak self] in
            let isLive = await live.initialize()
            if !isLive { await self?.loadBoard() }
        }
    }

    func stop() {
        started = false
        live?.close()
        live = nil
    }

    func setStatus(_ text: String, error: Bool = false) {
        status = text
        statusError = error
    }

    static func recordKey(_ type: String, _ row: BoardingRow) -> String {
        let raw = row.raw
        if boardingTruthy(raw["rowNumber"]) { return "\(type):\(boardingString(raw["rowNumber"]))" }
        if type == "nbrd" { return "\(type):\(boardingOr(raw["nbrdBn"])):\(boardingOr(raw["nbrdDetail"]))" }
        if type == "infant" {
            return "\(type):\(boardingOr(raw["infantBn"])):\(boardingOr(raw["infantSeat"])):\(boardingOr(raw["infantScannedAt"]))"
        }
        return "\(type):\(boardingOr(raw["bn"])):\(boardingOr(raw["seat"])):\(boardingOr(raw["flight"]))"
    }

    private struct Split {
        var nbrd: [BoardingRow]
        var scan: [BoardingRow]
        var infant: [BoardingRow]
    }

    private static func split(_ rows: [BoardingRow]) -> Split {
        Split(nbrd: rows.filter { boardingHasAny($0, ["nbrdBn"]) },
              scan: rows.filter { boardingHasAny($0, ["bn", "seat", "flight"]) },
              infant: rows.filter { boardingHasAny($0, ["infantBn", "infantSeat", "infantFlight", "infantScannedAt"]) })
    }

    private static func collectKeys(_ split: Split) -> Set<String> {
        Set(split.nbrd.map { recordKey("nbrd", $0) } + split.scan.map { recordKey("scan", $0) } + split.infant.map { recordKey("infant", $0) })
    }

    private func renderRows(_ rows: [BoardingRow], newKeys: Set<String> = []) {
        let parts = Self.split(rows)
        review.render(parts.nbrd)
        scanRows = parts.scan
        infantRows = parts.infant
        scanPlaceholder = nil
        infantPlaceholder = nil
        self.newKeys = newKeys
        currentRecordKeys = Self.collectKeys(parts)
    }

    private func applyLiveBoard(_ data: [String: Any]) {
        if mutationRunning { deferredBoard = data; return }
        let revision = boardingInteger(data["revision"]) ?? -1
        if revision < boardRevision { return }
        boardRevision = revision
        renderRows(boardingRows(data["rows"]))
        setStatus("")
        loadError = nil
    }

    private func finishBoardMutation() {
        mutationRunning = false
        if let data = deferredBoard {
            deferredBoard = nil
            applyLiveBoard(data)
        }
    }

    private func scrollToLatest() {
        let rows = infantTab ? infantRows : scanRows
        guard !rows.isEmpty else { return }
        scrollTarget = "\(infantTab ? "infant" : "scan")-\(rows.count - 1)"
        scrollToken += 1
    }

    /// GET /cbs-scan/records
    func loadBoard(scrollToLatest scroll: Bool = false) async {
        let previous = currentRecordKeys
        refreshDisabled = true
        setStatus("Loading...")
        do {
            let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/records"))
            let data = response.object
            if !response.ok { throw BoardingError(boardingErrorText(data, "Load failed")) }
            let isLive = boardingTruthy(data["live"])
            if isLive && boardingNumber(data["revision"]) < Double(boardRevision) {
                setStatus("")
                loadError = nil
                if scroll { scrollToLatest() }
                refreshDisabled = false
                return
            }
            if isLive, let revision = boardingInteger(data["revision"]) { boardRevision = revision }
            let rows = boardingRows(data["rows"])
            let next = Self.collectKeys(Self.split(rows))
            renderRows(rows, newKeys: scroll ? next.subtracting(previous) : [])
            setStatus("")
            loadError = nil
            if scroll { scrollToLatest() }
        } catch {
            review.placeholder = "Unable to load NBRD rows."
            scanPlaceholder = "Unable to load boarding records."
            infantPlaceholder = "Unable to load infant scans."
            let message = boardingMessage(error)
            setStatus(message.isEmpty ? "Load failed" : message, error: true)
            loadError = message.isEmpty ? "Load failed" : message
        }
        refreshDisabled = false
    }

    /// POST /cbs-scan/records/entered { rowNumbers, entered }
    private func updateEntered(_ rowNumbers: [Any], _ entered: Bool) async throws {
        if rowNumbers.isEmpty { return }
        let body: [String: Any] = ["rowNumbers": rowNumbers, "entered": entered]
        let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/records/entered"), method: "POST", json: body)
        if !response.ok { throw BoardingError(boardingErrorText(response.object, "Unable to update row colors.")) }
    }

    /// Tapping a Boarding BN marks every BN up to it as boarded and the rest as not.
    func tapCell(_ index: Int) {
        guard !mutationRunning, scanRows.indices.contains(index) else { return }
        let numbers = scanRows.map { boardingNumber($0.raw["rowNumber"]) }
        func pick(_ values: ArraySlice<Double>) -> [Any] {
            values.filter { $0 != 0 && !$0.isNaN }.map { value -> Any in
                if value.rounded() == value && abs(value) < 1e15 { return Int(value) }
                return value
            }
        }
        let done = pick(numbers[0...index])
        let open = pick(numbers[(index + 1)...])
        let label = boardingOr(scanRows[index].raw["bn"])
        mutationRunning = true
        setStatus("Updating boarding status...")
        Task { @MainActor in
            do {
                try await self.updateEntered(done, true)
                try await self.updateEntered(open, false)
                for position in self.scanRows.indices { self.scanRows[position].raw["entered"] = position <= index }
                self.setStatus("Marked through BN \(label).")
            } catch {
                // A failed second request may leave the first saved; display persisted state.
                await self.loadBoard()
                let message = boardingMessage(error)
                self.setStatus(message.isEmpty ? "Unable to update row colors." : message, error: true)
            }
            self.finishBoardMutation()
        }
    }

    /// POST /cbs-scan/nbrd-bns { entries: [{ bn, detail }] }
    func addNbrd() async {
        guard !mutationRunning else { return }
        let value = bn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4).contains(value.count), value.allSatisfy({ ("0"..."9").contains($0) }) else {
            setStatus("BN must be 1 to 4 digits.", error: true)
            return
        }
        mutationRunning = true
        formDisabled = true
        do {
            setStatus("Saving NBRD...")
            let body: [String: Any] = ["entries": [["bn": value, "detail": nbrdMessage]]]
            let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/nbrd-bns"), method: "POST", json: body)
            if !response.ok { throw BoardingError(boardingErrorText(response.object, "NBRD save failed")) }
            bn = ""
            nbrdMessage = "NBRD"
            try await review.load()
            let number = String(Int(value) ?? 0)
            setStatus("Saved NBRD BN " + String(repeating: "0", count: max(0, 3 - number.count)) + number)
        } catch {
            let message = boardingMessage(error)
            setStatus(message.isEmpty ? "NBRD save failed" : message, error: true)
        }
        finishBoardMutation()
        formDisabled = false
    }

    func askClear() {
        guard !mutationRunning else { return }
        guard let flightNo = NativeSession.flightNo, let flightDate = NativeSession.flightDate else {
            setStatus("Please select a flight first.", error: true)
            return
        }
        clearPrompt = "确认清空 \(flightNo) · \(flightDate) 的 Boarding Scan、Infant Scan 和 NBRD？清空后无法恢复。"
        confirmingClear = true
    }

    /// POST /cbs-scan/clear { confirm: true, flightNo, flightDate }
    func performClear() async {
        guard !mutationRunning else { return }
        guard let flightNo = NativeSession.flightNo, let flightDate = NativeSession.flightDate else {
            setStatus("Please select a flight first.", error: true)
            return
        }
        clearDisabled = true
        refreshDisabled = true
        mutationRunning = true
        do {
            setStatus("正在清空当前航班...")
            let body: [String: Any] = ["confirm": true, "flightNo": flightNo, "flightDate": flightDate]
            let response = try await NativeAPI.request(NativeSession.withFlight("/cbs-scan/clear"), method: "POST", json: body)
            if !response.ok { throw BoardingError(boardingErrorText(response.object, "Unable to clear boarding data.")) }
            renderRows([])
            setStatus("已清空 \(flightNo) · \(flightDate)。")
        } catch {
            let message = boardingMessage(error)
            setStatus(message.isEmpty ? "Unable to clear boarding data." : message, error: true)
        }
        finishBoardMutation()
        clearDisabled = false
        refreshDisabled = false
    }
}

struct NativeBABView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = BoardingBABModel()

    var body: some View {
        BoardingBABScreen(nav: nav, model: model, review: model.review)
            .onAppear { model.start(nav) }
            .onDisappear { model.stop() }
    }
}

private struct BoardingBABScreen: View {
    @ObservedObject var nav: WebNavigator
    @ObservedObject var model: BoardingBABModel
    @ObservedObject var review: BoardingNbrdReview
    @FocusState private var bnFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack {
                BoardingLook.page.ignoresSafeArea()
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            toolbar(width: width)
                            if !model.status.isEmpty {
                                Text(model.status)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(model.statusError ? BoardingLook.danger : BoardingLook.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 13)
                            }
                            if let error = model.loadError {
                                NativeErrorCard(title: "Board unavailable", message: error, dark: false,
                                                retry: { Task { await model.loadBoard() } },
                                                webVersion: { nav.showWebVersion() })
                                    .padding(.top, 16)
                            }
                            nbrdSection(inner: width - 68)
                                .padding(.top, 16)
                            HStack {
                                Spacer(minLength: 0)
                                Button("Refresh") { Task { await model.loadBoard(scrollToLatest: true) } }
                                    .buttonStyle(BoardingButtonStyle(fill: .secondary))
                                    .disabled(model.refreshDisabled)
                            }
                            .padding(.horizontal, 4)
                            .padding(.top, 10)
                            scanSection
                                .padding(.top, 10)
                            clearSection
                                .padding(.top, 16)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 14)
                        .padding(.bottom, 40 + 120)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.scrollToken) { _ in
                        if let target = model.scrollTarget {
                            withAnimation { scroller.scrollTo(target, anchor: .center) }
                        }
                    }
                }
                if let modal = review.modal {
                    BoardingNbrdModalView(review: review, modal: modal, width: width)
                }
            }
            .alert(model.clearPrompt, isPresented: $model.confirmingClear) {
                Button("Cancel", role: .cancel) {}
                Button("OK") { Task { await model.performClear() } }
            }
        }
    }

    private func toolbar(width: CGFloat) -> some View {
        let narrow = width <= 380
        return HStack(spacing: 10) {
            WebVersionTitle(nav: nav) {
                HStack(spacing: 10) {
                    if model.liveIndicator { BoardingLiveDot() }
                    Text("Manual")
                        .font(.system(size: narrow ? 26 : 30, weight: .bold))
                        .tracking(-0.6)
                        .foregroundColor(BoardingLook.ink)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button("Boarding") { nav.load(path: "/scan.html") }
                    .buttonStyle(BoardingButtonStyle(fill: .secondary, hPad: narrow ? 12 : 18, vPad: narrow ? 10 : 12))
                Button("BOX") { nav.load(path: "/box.html") }
                    .buttonStyle(BoardingButtonStyle(fill: .secondary, hPad: narrow ? 12 : 18, vPad: narrow ? 10 : 12))
            }
        }
    }

    private func nbrdSection(inner: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("NBRD")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(BoardingLook.ink)
            BoardingNbrdArea(review: review, available: inner, trailing: 4)
            BoardingNbrdForm(bn: $model.bn, message: $model.nbrdMessage, width: inner,
                             disabled: model.formDisabled, focus: $bnFocused) {
                Task { await model.addNbrd() }
            }
            .padding(.top, 10)
        }
        .boardingGlass()
    }

    private var scanSection: some View {
        VStack(spacing: 13) {
            HStack(spacing: 8) {
                Button("Boarding") { model.infantTab = false }
                    .buttonStyle(BoardingButtonStyle(fill: model.infantTab ? .tabOff : .blue, radius: 16, expand: true))
                    .accessibilityAddTraits(model.infantTab ? [] : .isSelected)
                Button("Infant") { model.infantTab = true }
                    .buttonStyle(BoardingButtonStyle(fill: model.infantTab ? .blue : .tabOff, radius: 16, expand: true))
                    .accessibilityAddTraits(model.infantTab ? .isSelected : [])
            }
            if model.infantTab {
                panel(rows: model.infantRows, placeholder: model.infantPlaceholder, type: "infant", empty: "No infant scans found.")
            } else {
                panel(rows: model.scanRows, placeholder: model.scanPlaceholder, type: "scan", empty: "No boarding scan rows found.")
            }
        }
        .boardingGlass()
    }

    @ViewBuilder private func panel(rows: [BoardingRow], placeholder: String?, type: String, empty: String) -> some View {
        if let text = placeholder ?? (rows.isEmpty ? empty : nil) {
            Text(text).boardingEmptyStyle()
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { item in
                    cell(item.element, index: item.offset, type: type)
                        .id("\(type)-\(item.offset)")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }

    private func cell(_ row: BoardingRow, index: Int, type: String) -> some View {
        let isInfant = type == "infant"
        let bn = boardingOr(row.raw[isInfant ? "infantBn" : "bn"])
        let face = BoardingBNCell(text: bn,
                                  entered: boardingTruthy(row.raw["entered"]),
                                  isNew: model.newKeys.contains(BoardingBABModel.recordKey(type, row)),
                                  infant: isInfant)
        return Group {
            if isInfant {
                face
            } else {
                Button { model.tapCell(index) } label: { face }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mark boarding through BN \(bn)")
            }
        }
    }

    private var clearSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("手动清空当前航班") { model.askClear() }
                .buttonStyle(BoardingButtonStyle(fill: .clearRed))
                .disabled(model.clearDisabled)
        }
        .boardingGlass()
    }
}

/// `.aviation-board .bn-cell` with its 16px status strip.
private struct BoardingBNCell: View {
    let text: String
    let entered: Bool
    let isNew: Bool
    let infant: Bool

    private var textColor: Color {
        if entered { return Color.css(0x116742) }
        return infant ? BoardingLook.brand : BoardingLook.ink
    }

    private var fill: Color {
        if entered { return Color.css(0xe1f3eb, 0.81) }
        return isNew ? Color.css(0xfff7db) : Color.clear
    }

    private var strip: Color {
        if entered { return Color.css(0x008744) }
        return isNew ? Color.css(0xd59b25) : Color.css(0xa9b8cc)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Text(text)
            .font(.system(size: 16, weight: entered || infant ? .black : .regular))
            .foregroundColor(textColor)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(ZStack {
                fill
                // box-shadow: inset 0 0 0 9999px rgba(255,213,79,.18)
                if isNew { Color.css(0xffd54f, 0.18) }
            })
            .overlay(alignment: .leading) {
                Rectangle().fill(strip).frame(width: 16)
            }
            .clipShape(shape)
            .contentShape(shape)
    }
}
