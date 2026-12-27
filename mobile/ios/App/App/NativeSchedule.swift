import SwiftUI
import UIKit
import WebKit

// MARK: - Native Schedule
//
// The Schedule page as it looks in the app at phone width (has/public/schedule.html with
// schedule.css, schedule-grid-layout.css, schedule-requests.css, schedule-rules.css,
// schedule-quick-access.css, workspace-glass / operations-glass, plus the app's own Request Off
// calendar from CapacitorView), drawn natively. Same calls as schedule.js, schedule-requests.js,
// schedule-quick-access.js, schedule-notices.js, schedule-rules.js and request.js:
//   GET  /staff-schedule-api?schema=2&start=…&period=current | ?schema=2&month=YYYY-MM (+ view=self)
//   GET  /staff-schedule-api/revision                      (live updates, polled)
//   POST /staff-schedule-api/undo                          (managers)
//   GET  /staff-schedule-api/requests (+ view=self), POST …/requests, POST …/requests/:id,
//        GET …/requests/trade-options?date=&mode=cover|swap or &partnerId=, GET …/requests/settings, POST …/requests/notifications/read
//   GET  /staff-schedule-api/announcements, POST …/announcements/read
//   GET  /staff-schedule-api/notice, POST …/notice        GET /staff-schedule-api/rules
//   GET  /attendance-api/employees, POST /attendance-api/requests  (Come Late, Call Off / Sick)
// Managers edit here too (Add/Edit, a duty, a date, a name):
//   POST /staff-schedule-api (duty details, date settings, budget), …/code, …/months,
//   …/requests/settings, …/announcements, …/announcements/:id/delete, GET …/announcements/manage
struct NativeScheduleView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = ScheduleModel()

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                SchedBackdrop().ignoresSafeArea()
                VStack(spacing: 0) {
                    SchedHeader(model: model, nav: nav)
                    if model.data != nil { ChannelRow(channels: channels, theme: .light) }
                    ScrollView {
                        SchedContent(model: model, nav: nav)
                            .padding(.top, 12)
                            .padding(.bottom, 28 + 90)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .pullToRefresh { await model.refreshAll() }
                }
                if model.menu != nil {
                    SchedRequestMenu(model: model, nav: nav, size: proxy.size)
                }
                if model.dialog != nil {
                    SchedDialogHost(model: model, nav: nav, size: proxy.size)
                }
                if model.calendar != nil {
                    SchedRangeCalendar(model: model)
                }
            }
            .coordinateSpace(name: "sched-root")
        }
        .environment(\.colorScheme, .light)
        .onAppear {
            let shot = ProcessInfo.processInfo.environment["MUFC_SHOT"] ?? ""
            model.sample()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                if ["cover", "swap", "calendar"].contains(shot) {
                    model.showSwitchShift()
                    if shot != "cover" { model.setTradeMode(.swap) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        model.choosePartner("e3")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                            if shot == "swap", let day = model.swapDays.first(where: { $0.eligible }) { model.setSwapDate(day.date) }
                        }
                    }
                }
                if shot == "agree" { model.dialog = .requests }
                if shot == "half" || shot == "scrolled" { shotScroll(shot == "half" ? 70 : 260) }
            }
        }
        .onDisappear {
            model.stop()
            nav.setPageHidesTabs(false)
        }
        .onChange(of: model.coversTabs) { covers in nav.setPageHidesTabs(covers) }
    }

    /// Managers also get Employee View and Add/Edit.
    private var channels: [Channel] {
        let history = !model.historyMonth.isEmpty
        var schedule = [Channel(title: "Current Schedule", symbol: "calendar", color: 0x2563c9, selected: !history, shortTitle: "Live") {
            if !model.historyMonth.isEmpty { model.toggleHistory() }
        }]
        guard let data = model.data else { return schedule }
        schedule.append(Channel(title: "History", symbol: "clock.arrow.circlepath", color: 0x7a5af0, selected: history, shortTitle: "History") {
            if model.historyMonth.isEmpty { model.toggleHistory() }
        })
        if model.inbox != nil {
            schedule.append(Channel(title: "Req History", symbol: "doc.text.fill", color: 0xe0303c, shortTitle: "Req") { model.showInbox(tab: "completed") })
        }
        schedule.append(Channel(title: "Rules", symbol: "shield.lefthalf.filled", color: 0x1f8fb8, shortTitle: "Rules") { model.openRules() })
        if data.canEdit || model.previewSelf {
            schedule.append(Channel(title: model.previewSelf ? "Manager View" : "Employee View", symbol: "person.3.fill", color: 0x2e9a5e, shortTitle: "View") {
                model.toggleEmployeeView()
            })
        }
        if data.canEdit {
            schedule.append(Channel(title: "Add/Edit", symbol: "square.and.pencil", color: 0xe08a1e, shortTitle: "Edit") { model.openAddEdit() })
        }
        return schedule
    }
}

func shotScroll(_ y: CGFloat) {
    func find(_ v: UIView) -> UIScrollView? {
        if let s = v as? UIScrollView, s.contentSize.height > s.bounds.height + 50 { return s }
        for c in v.subviews { if let s = find(c) { return s } }
        return nil
    }
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { for w in scene.windows { if let s = find(w) { s.setContentOffset(CGPoint(x: 0, y: y), animated: true); return } } }
}

// MARK: - Look (the glass design)

enum SchedStyle {
    static let text = Color.css(0x1b2a4e)
    static let heading = Color.css(0x14254a)
    static let muted = Color.css(0x5d6c8a)
    static let blue = Color.css(0x2f63d8)
    static let today = Color.css(0x2f63d8)
    static let group = Color.css(0xdce6f6, 0.75)
    static let chipText = Color.css(0x1d2b57)
    static let line = Color.white.opacity(0.9)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static func helvetica(_ size: CGFloat, bold: Bool = false) -> Font { .system(size: size, weight: bold ? .bold : .regular) }
    static func system(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

/// The soft blue page behind the glass cards.
struct SchedBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.css(0xf1f5fc), .css(0xe2eaf7), .css(0xd8e2f2)], startPoint: .top, endPoint: .bottom)
            Circle().fill(Color.white.opacity(0.7)).frame(width: 320, height: 320).blur(radius: 70).offset(x: -120, y: -260)
            Circle().fill(Color.css(0xc9d8f3, 0.7)).frame(width: 300, height: 300).blur(radius: 80).offset(x: 150, y: 220)
        }
    }
}

extension View {
    /// A frosted glass card: white translucent fill, white rim, soft blue shadow.
    func schedGlass(radius: CGFloat = 20, opacity: Double = 0.55) -> some View {
        background(
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(opacity + 0.2), Color.white.opacity(opacity - 0.2)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .shadow(color: Color.css(0x3c578d, 0.12), radius: 14, x: 0, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.95), lineWidth: 1))
    }

    /// A glass pill button face.
    func schedPill(height: CGFloat = 34) -> some View {
        font(SchedStyle.font(14, .semibold))
            .foregroundColor(SchedStyle.heading)
            .padding(.horizontal, 14)
            .frame(height: height)
            .schedGlass(radius: height / 2, opacity: 0.7)
    }

    /// CSS line-height on a SwiftUI Text (Arial's own line is about 1.15 em).
    func schedLine(_ size: CGFloat, _ height: CGFloat) -> some View {
        let extra = max(0, size * height - size * 1.15)
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }
}

// MARK: - Small helpers

enum SchedDates {
    static let zone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    static let utc = TimeZone(identifier: "UTC") ?? .current
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August",
                             "September", "October", "November", "December"]

    static var gregorian: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        return cal
    }

    /// Today in Los Angeles, YYYY-MM-DD (schedule.js today()).
    static var today: String { ymd(Date(), zone: zone) }

    static func ymd(_ date: Date, zone: TimeZone = utc) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Noon UTC of a YYYY-MM-DD date, like `new Date(date + "T12:00:00Z")`.
    static func noon(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func weekday(_ text: String) -> Int { noon(text).map { gregorian.component(.weekday, from: $0) - 1 } ?? 0 }

    static func addDays(_ text: String, _ n: Int) -> String {
        guard let date = noon(text), let next = gregorian.date(byAdding: .day, value: n, to: date) else { return text }
        return ymd(next)
    }

    static func day(_ text: String) -> Int { Int(text.suffix(2)) ?? 0 }
    static func month(_ text: String) -> Int { text.count >= 7 ? Int(text.dropFirst(5).prefix(2)) ?? 1 : 1 }
    static func year(_ text: String) -> Int { Int(text.prefix(4)) ?? 0 }

    /// "December 2026"
    static func monthYear(_ text: String) -> String { monthNames[max(0, min(11, month(text) - 1))] + " " + String(year(text)) }

    /// "Dec 20" (friendly)
    static func friendly(_ text: String) -> String { months[max(0, min(11, month(text) - 1))] + " " + String(day(text)) }

    /// "Dec 20, 2026" (the app's range button)
    static func nice(_ text: String) -> String { friendly(text) + ", " + String(year(text)) }

    static let weekdayShort = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let weekdayNarrow = ["S", "M", "T", "W", "T", "F", "S"]

    /// "Sun, Dec 20" (request cards)
    static func card(_ text: String) -> String { weekdayShort[weekday(text)] + ", " + friendly(text) }

    /// "Sun, Dec 20, 2026" (attendance dateLabel)
    static func long(_ text: String) -> String { weekdayShort[weekday(text)] + ", " + nice(text) }

    /// "10:00 AM" from "10:00"
    static func time(_ value: String) -> String {
        let parts = value.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return value }
        let hour = parts[0] % 12 == 0 ? 12 : parts[0] % 12
        return "\(hour):" + String(format: "%02d", parts[1]) + (parts[0] < 12 ? " AM" : " PM")
    }

    /// Los Angeles clock HH:mm
    static func clock(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func isoDate(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }

    /// "Dec 20, 2026, 3:15 PM PT"
    static func submitted(_ text: String) -> String {
        guard let date = isoDate(text) else { return text }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date) + " PT"
    }

    static func expires(_ text: String) -> String {
        guard let date = isoDate(text) else { return text }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateFormat = "M/d/yyyy, h:mm:ss a"
        return f.string(from: date) + " PT"
    }
}

/// A CSS hex colour (#rgb, #rrggbb, #rrggbbaa).
func schedColor(_ hex: String?, _ fallback: Color = .clear) -> Color {
    guard let rgb = schedRGB(hex) else { return fallback }
    return Color(red: rgb.0, green: rgb.1, blue: rgb.2, opacity: rgb.3)
}

func schedRGB(_ hex: String?) -> (Double, Double, Double, Double)? {
    guard var text = hex?.trimmingCharacters(in: .whitespaces), text.hasPrefix("#") else { return nil }
    text.removeFirst()
    if text.count == 3 || text.count == 4 { text = text.map { "\($0)\($0)" }.joined() }
    guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
    if text.count == 8 {
        return (Double((value >> 24) & 0xff) / 255, Double((value >> 16) & 0xff) / 255,
                Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255)
    }
    return (Double((value >> 16) & 0xff) / 255, Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255, 1)
}

/// schedule.js ink(): dark text on light duty colours, white on dark ones.
func schedInk(_ hex: String?) -> Color {
    guard let rgb = schedRGB(hex) else { return .css(0x17202d) }
    let brightness = (rgb.0 * 255 * 299 + rgb.1 * 255 * 587 + rgb.2 * 255 * 114) / 1000
    return brightness > 145 ? .css(0x17202d) : .white
}

func schedURL(_ path: String?) -> URL? {
    guard let path = path, !path.isEmpty else { return nil }
    if path.hasPrefix("http") || path.hasPrefix("data:") { return URL(string: path) }
    return URL(string: AppScope.site + (path.hasPrefix("/") ? path : "/" + path))
}

func schedInitials(_ name: String, max: Int = 2) -> String {
    name.split(whereSeparator: { $0 == " " || $0 == "," }).prefix(max).compactMap { $0.first.map(String.init) }.joined().uppercased()
}

// MARK: - Images (cached; data: URLs too)

/// Used from views on the main thread only.
final class SchedImages: ObservableObject {
    static let shared = SchedImages()
    private let cache = NSCache<NSString, UIImage>()
    private var loading: Set<String> = []
    private var failedAt: [String: Date] = [:]
    /// The site's own artwork stays: the system empties the cache when the app goes to the background.
    private var kept: [String: UIImage] = [:]
    @Published private(set) var version = 0

    func image(_ url: URL?) -> UIImage? {
        guard let url = url else { return nil }
        let key = url.absoluteString as NSString
        if let hit = kept[url.absoluteString] { return hit }
        if let hit = cache.object(forKey: key) { return hit }
        if url.scheme == "data" {
            let text = url.absoluteString
            if let comma = text.firstIndex(of: ","),
               let data = Data(base64Encoded: String(text[text.index(after: comma)...])),
               let image = UIImage(data: data) {
                cache.setObject(image, forKey: key)
                return image
            }
            return nil
        }
        load(url)
        return nil
    }

    private func load(_ url: URL) {
        let key = url.absoluteString
        guard !loading.contains(key) else { return }
        if let failed = failedAt[key], Date().timeIntervalSince(failed) < 20 { return }
        loading.insert(key)
        Task.detached(priority: .utility) {
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            let data = try? await URLSession.shared.data(for: request).0
            var image = data.flatMap { UIImage(data: $0) }
            let artwork = key.hasPrefix(AppScope.site) && key.contains("/assets/")
            // Small copies of the artwork (the ribbon is measured at its full size).
            if artwork, !key.contains("ribbon"), let full = image, max(full.size.width, full.size.height) > 480 {
                let scale = 480 / max(full.size.width, full.size.height)
                image = full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale)) ?? full
            }
            let loaded = image
            DispatchQueue.main.async {
                let images = SchedImages.shared
                images.loading.remove(key) // so it can load again after the cache is emptied
                if let loaded = loaded {
                    images.failedAt[key] = nil
                    if artwork { images.kept[key] = loaded } else { images.cache.setObject(loaded, forKey: key as NSString) }
                    images.version += 1
                } else {
                    images.failedAt[key] = Date()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 21) { SchedImages.shared.version += 1 }
                }
            }
        }
    }

    // The custom-label ribbon: the red 3D ribbon recoloured to the label's colour (schedule.js tintRibbon).
    private var tints: [String: UIImage] = [:]

    func ribbon(tint hex: String) -> UIImage? {
        if let hit = tints[hex] { return hit }
        guard let base = image(schedURL("/has/assets/schedule-ribbon-red-3d-v1.webp")),
              let tinted = Self.tint(base, hex: hex) else { return nil }
        // border-image: slices 210 (left) / 70 (right) of the artwork drawn 29 / 10 px wide and 42 px
        // tall, the middle stretched. Scale the artwork so its caps have those sizes.
        let source = tinted.size
        guard source.width > 0, source.height > 0 else { return nil }
        let size = CGSize(width: max(40, source.width * 29 / 210), height: 42)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            tinted.draw(in: CGRect(origin: .zero, size: size))
        }
        tints[hex] = scaled
        return scaled
    }

    private static func tint(_ image: UIImage, hex: String) -> UIImage? {
        guard let cg = image.cgImage, let rgb = schedRGB(hex) else { return nil }
        let width = cg.width, height = cg.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = context.bytesPerRow * height
        let pixels = raw.bindMemory(to: UInt8.self, capacity: bytes)
        let total = bytes - (bytes % 4)
        // Un-premultiply, measure the mean lightness of the opaque pixels.
        var sum = 0.0, count = 0.0
        for i in stride(from: 0, to: total, by: 4) where pixels[i + 3] > 200 {
            let a = Double(pixels[i + 3]) / 255
            let r = Double(pixels[i]) / a, g = Double(pixels[i + 1]) / a, b = Double(pixels[i + 2]) / a
            sum += (max(r, g, b) + min(r, g, b)) / 510
            count += 1
        }
        let base = count > 0 ? sum / count : 0.5
        let target = [rgb.0 * 255, rgb.1 * 255, rgb.2 * 255]
        for i in stride(from: 0, to: total, by: 4) {
            let alpha = Double(pixels[i + 3])
            guard alpha > 0 else { continue }
            let a = alpha / 255
            let r = Double(pixels[i]) / a, g = Double(pixels[i + 1]) / a, b = Double(pixels[i + 2]) / a
            let ratio = (max(r, g, b) + min(r, g, b)) / 510 / base
            for c in 0..<3 {
                let value = ratio <= 1 ? target[c] * ratio
                    : target[c] + (255 - target[c]) * min(1, (ratio - 1) / (1 / base - 1))
                pixels[i + c] = UInt8(max(0, min(255, value * a)))
            }
        }
        guard let out = context.makeImage() else { return nil }
        return UIImage(cgImage: out, scale: image.scale, orientation: .up)
    }
}

/// A remote picture (cover or fit), empty until it loads.
struct SchedImage: View {
    let url: URL?
    var fill = false
    @ObservedObject private var images = SchedImages.shared

    init(url: URL?, fill: Bool = false) {
        self.url = url
        self.fill = fill
    }

    var body: some View {
        let _ = images.version
        if let image = images.image(url) {
            if fill {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(uiImage: image).resizable().scaledToFit()
            }
        } else {
            Color.clear
        }
    }
}

// MARK: - Shapes drawn from the page's SVGs

/// The blue remark badge (assets/schedule-message-blue-badge-v2.svg, 32 × 32).
struct SchedRemarkBadge: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height) / 32
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.css(0x0869ff), .css(0x149bff)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2 * s))
                Path { p in
                    p.move(to: CGPoint(x: 11 * s, y: 10 * s))
                    p.addLine(to: CGPoint(x: 21 * s, y: 10 * s))
                    p.addArc(tangent1End: CGPoint(x: 24 * s, y: 10 * s), tangent2End: CGPoint(x: 24 * s, y: 13 * s), radius: 3 * s)
                    p.addLine(to: CGPoint(x: 24 * s, y: 18 * s))
                    p.addArc(tangent1End: CGPoint(x: 24 * s, y: 21 * s), tangent2End: CGPoint(x: 21 * s, y: 21 * s), radius: 3 * s)
                    p.addLine(to: CGPoint(x: 13 * s, y: 21 * s))
                    p.addLine(to: CGPoint(x: 8 * s, y: 24 * s))
                    p.addLine(to: CGPoint(x: 8 * s, y: 13 * s))
                    p.addArc(tangent1End: CGPoint(x: 8 * s, y: 10 * s), tangent2End: CGPoint(x: 11 * s, y: 10 * s), radius: 3 * s)
                    p.closeSubpath()
                }
                .fill(Color.white)
                ForEach([12.0, 16.0, 20.0], id: \.self) { x in
                    Circle().fill(Color.css(0x1485ff))
                        .frame(width: 2.5 * s, height: 2.5 * s)
                        .position(x: x * s, y: 15.5 * s)
                }
            }
            .frame(width: 32 * s, height: 32 * s)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// request-action-approve.svg / request-action-decline.svg (64 × 64 glossy tick and cross).
struct SchedActionMark: View {
    let approve: Bool

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height) / 64
            let path = Path { p in
                if approve {
                    p.move(to: CGPoint(x: 15 * s, y: 32 * s)); p.addLine(to: CGPoint(x: 26 * s, y: 43 * s)); p.addLine(to: CGPoint(x: 49 * s, y: 18 * s))
                } else {
                    p.move(to: CGPoint(x: 21 * s, y: 20 * s)); p.addLine(to: CGPoint(x: 44 * s, y: 43 * s))
                    p.move(to: CGPoint(x: 44 * s, y: 20 * s)); p.addLine(to: CGPoint(x: 21 * s, y: 43 * s))
                }
            }
            let dark: Color = approve ? .css(0x07844f) : .css(0xbc1c40)
            let face = LinearGradient(colors: approve ? [.css(0xc2ffe7), .css(0x22d998), .css(0x07844f)]
                                                     : [.css(0xffe1e8), .css(0xff6378), .css(0xbc1c40)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                path.stroke(dark, style: StrokeStyle(lineWidth: 12 * s, lineCap: .round, lineJoin: .round)).offset(x: s, y: 3 * s)
                path.stroke(face, style: StrokeStyle(lineWidth: 11 * s, lineCap: .round, lineJoin: .round))
                path.stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round, lineJoin: .round)).offset(x: -s, y: -2 * s)
            }
            .shadow(color: dark.opacity(0.3), radius: 3 * s, x: 0, y: 4 * s)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The request type icons of schedule-requests.js typeIcon() (24 × 24, stroke 1.8).
struct SchedTypeIcon: Shape {
    let type: String

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2, oy = rect.minY + (rect.height - 24 * s) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        switch type {
        case "timesheet":
            path.addRoundedRect(in: CGRect(x: ox + 6 * s, y: oy + 5 * s, width: 14 * s, height: 16 * s), cornerSize: CGSize(width: 2 * s, height: 2 * s))
            path.addRect(CGRect(x: ox + 10 * s, y: oy + 3 * s, width: 6 * s, height: 4 * s))
            path.move(to: p(9, 12)); path.addLine(to: p(17, 12))
            path.move(to: p(9, 16)); path.addLine(to: p(17, 16))
            path.move(to: p(3, 8)); path.addLine(to: p(3, 17))
        case "off":
            path.addEllipse(in: CGRect(x: ox + 3 * s, y: oy + 3 * s, width: 18 * s, height: 18 * s))
            path.move(to: p(7, 12)); path.addLine(to: p(17, 12))
        case "trade":
            path.move(to: p(4, 7)); path.addLine(to: p(19, 7))
            path.move(to: p(15, 3)); path.addLine(to: p(19, 7)); path.addLine(to: p(15, 11))
            path.move(to: p(20, 17)); path.addLine(to: p(5, 17))
            path.move(to: p(9, 13)); path.addLine(to: p(5, 17)); path.addLine(to: p(9, 21))
        default:
            path.addRoundedRect(in: CGRect(x: ox + 4 * s, y: oy + 5 * s, width: 16 * s, height: 16 * s), cornerSize: CGSize(width: 3 * s, height: 3 * s))
            path.move(to: p(8, 3)); path.addLine(to: p(8, 7))
            path.move(to: p(16, 3)); path.addLine(to: p(16, 7))
            path.move(to: p(4, 11)); path.addLine(to: p(20, 11))
            path.move(to: p(8, 16)); path.addLine(to: p(11, 19)); path.addLine(to: p(16, 14))
        }
        return path
    }
}

/// The megaphone of the announcement banner (32 × 32).
struct SchedMegaphone: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height) / 32
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 5 * s, y: 12 * s)); p.addLine(to: CGPoint(x: 11 * s, y: 12 * s))
                    p.addLine(to: CGPoint(x: 24 * s, y: 6 * s)); p.addLine(to: CGPoint(x: 24 * s, y: 26 * s))
                    p.addLine(to: CGPoint(x: 11 * s, y: 20 * s)); p.addLine(to: CGPoint(x: 5 * s, y: 20 * s)); p.closeSubpath()
                    p.move(to: CGPoint(x: 8 * s, y: 21 * s)); p.addLine(to: CGPoint(x: 11 * s, y: 29 * s))
                    p.addLine(to: CGPoint(x: 16 * s, y: 29 * s)); p.addLine(to: CGPoint(x: 13 * s, y: 21 * s)); p.closeSubpath()
                }
                .fill(.foreground)
                Path { p in
                    p.move(to: CGPoint(x: 27 * s, y: 10 * s)); p.addLine(to: CGPoint(x: 30 * s, y: 8 * s))
                    p.move(to: CGPoint(x: 27 * s, y: 16 * s)); p.addLine(to: CGPoint(x: 31 * s, y: 16 * s))
                    p.move(to: CGPoint(x: 27 * s, y: 22 * s)); p.addLine(to: CGPoint(x: 30 * s, y: 24 * s))
                }
                .stroke(.foreground, style: StrokeStyle(lineWidth: 2 * s, lineCap: .round))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The calendar icon of the app's range button.
struct SchedCalendarIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2, oy = rect.minY + (rect.height - 24 * s) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        path.addRoundedRect(in: CGRect(x: ox + 3.5 * s, y: oy + 5 * s, width: 17 * s, height: 15 * s), cornerSize: CGSize(width: 2.5 * s, height: 2.5 * s))
        path.move(to: p(3.5, 10)); path.addLine(to: p(20.5, 10))
        path.move(to: p(8, 3)); path.addLine(to: p(8, 7))
        path.move(to: p(16, 3)); path.addLine(to: p(16, 7))
        return path
    }
}

/// A rectangle with only the top corners rounded (iOS 16 has no UnevenRoundedRectangle).
struct SchedTopRounded: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The disclosure triangle of a <details> summary (list-style-position: inside).
struct SchedDisclosure: View {
    let open: Bool
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 7, y: 4)); p.addLine(to: CGPoint(x: 0, y: 8)); p.closeSubpath()
        }
        .fill(.foreground)
        .frame(width: 7, height: 8)
        .rotationEffect(.degrees(open ? 90 : 0))
    }
}

// MARK: - Data (schema 2 of /staff-schedule-api)

struct SchedAssignment {
    let code: String
    let color: String
    let displayLabel: String
    let remark: String
    let approvedOff: Bool

    /// A chip for the manager's duty picker.
    init(code: String, color: String) {
        self.code = code
        self.color = color
        displayLabel = ""
        remark = ""
        approvedOff = false
    }

    init(_ json: ReportJSON) {
        code = json["code"]?.textOrEmpty ?? ""
        color = json["color"]?.textOrEmpty ?? ""
        displayLabel = json["displayLabel"]?.textOrEmpty ?? ""
        remark = json["remark"]?.textOrEmpty ?? ""
        approvedOff = json["approvedOff"]?.truthy ?? false
    }
}

struct SchedDay {
    let date: String
    let labels: [String]
    let dateColor: String
    let assignments: [String: SchedAssignment]
    let planned: Double?
    let budget: Double?
    let shortRoles: [(String, Int)]
    let shortRoleMode: String
    let delayNote: String
    /// Sent back with a change so the server can refuse an edit made on an old copy of the day.
    let revision: Any

    init(_ json: ReportJSON) {
        if case .number(let raw)? = json["revision"] { revision = Int(raw) ?? Double(raw) ?? raw } else { revision = json["revision"]?.textOrEmpty ?? "" }
        date = json["date"]?.textOrEmpty ?? ""
        labels = (json["labels"]?.list ?? []).map { $0.textOrEmpty }.filter { !$0.isEmpty }
        dateColor = json["dateColor"]?.textOrEmpty ?? ""
        var map: [String: SchedAssignment] = [:]
        for pair in json["assignments"]?.pairs ?? [] where pair.value != .null { map[pair.key] = SchedAssignment(pair.value) }
        assignments = map
        planned = json["planned"]?.number
        budget = json["budget"]?.number
        shortRoles = (json["shortRoles"]?.list ?? []).map { ($0["code"]?.textOrEmpty ?? "", $0["count"]?.int ?? 1) }.filter { !$0.0.isEmpty }
        shortRoleMode = json["shortRoleMode"]?.textOrEmpty == "or" ? "or" : "and"
        delayNote = json["delayNote"]?.textOrEmpty ?? ""
    }
}

struct SchedEmployee: Identifiable {
    let id: String
    let name: String
    let nickname: String
    let code: String
    let avatar: String
    let group: String

    init(_ json: ReportJSON) {
        id = json["id"]?.textOrEmpty ?? ""
        name = json["name"]?.textOrEmpty ?? ""
        nickname = json["nickname"]?.textOrEmpty ?? ""
        code = json["code"]?.textOrEmpty ?? ""
        avatar = json["avatar"]?.textOrEmpty ?? ""
        let groupName = json["scheduleGroup"]?.textOrEmpty ?? ""
        let position = json["position"]?.textOrEmpty ?? ""
        group = !groupName.isEmpty ? groupName : (!position.isEmpty ? position : "Staff")
    }

    /// schedule.js displayName(): the nickname, else the name.
    var display: String {
        let nick = nickname.trimmingCharacters(in: .whitespaces)
        return nick.isEmpty ? name : nick
    }
}

struct SchedData {
    let raw: ReportJSON
    let days: [SchedDay]
    /// date → position in days (looked up for every cell).
    let dayIndex: [String: Int]
    let employees: [SchedEmployee]
    let colors: [String: String]
    let roles: [(String, String)]
    let canEdit: Bool
    let canViewAll: Bool
    let employeeId: String
    let start: String
    let liveRevision: String
    let dailyBudget: Double
    let periods: [ReportJSON]
    var undoToken: String
    var undoLabel: String

    init(_ json: ReportJSON) {
        raw = json
        days = (json["days"]?.list ?? []).map(SchedDay.init)
        dayIndex = Dictionary(days.enumerated().map { ($1.date, $0) }, uniquingKeysWith: { first, _ in first })
        employees = (json["employees"]?.list ?? []).map(SchedEmployee.init)
        var colorMap: [String: String] = [:]
        for pair in json["colors"]?.pairs ?? [] { colorMap[pair.key] = pair.value.textOrEmpty }
        colors = colorMap
        roles = (json["roles"]?.pairs ?? []).map { ($0.key, $0.value.textOrEmpty) }
        canEdit = json["canEdit"]?.truthy ?? false
        canViewAll = json["canViewAll"]?.truthy ?? false
        employeeId = json["employeeId"]?.textOrEmpty ?? ""
        start = json["start"]?.textOrEmpty ?? ""
        liveRevision = json["liveRevision"]?.textOrEmpty ?? ""
        dailyBudget = json["dailyBudget"]?.number ?? 61
        periods = json["periods"]?.list ?? []
        undoToken = json["undo"]?["token"]?.textOrEmpty ?? ""
        undoLabel = json["undo"]?["label"]?.textOrEmpty ?? ""
    }

    func day(_ date: String) -> SchedDay? { dayIndex[date].map { days[$0] } }

    /// schedule.js contentKey(): the payload without sync, requestPending and liveRevision.
    static func contentKey(_ json: ReportJSON) -> String {
        ReportJSON.object(json.pairs.filter { !["sync", "requestPending", "liveRevision"].contains($0.key) }).stringified
    }
}

extension ReportJSON {
    /// String(value) for strings and numbers; "" for null / missing.
    var textOrEmpty: String {
        switch self {
        case .null: return ""
        case .string(let text): return text
        case .number(let raw): return raw
        case .bool(let value): return value ? "true" : "false"
        default: return text
        }
    }

    var number: Double? {
        switch self {
        case .number(let raw): return Double(raw)
        case .string(let text): return Double(text)
        default: return nil
        }
    }

    var int: Int? { number.map { Int($0) } }
}

// MARK: Requests

struct SchedRequest: Identifiable {
    let raw: ReportJSON
    var id: String { raw["id"]?.textOrEmpty ?? "" }
    var type: String { raw["type"]?.textOrEmpty ?? "" }
    var status: String { raw["status"]?.textOrEmpty ?? "" }
    var category: String { raw["category"]?.textOrEmpty ?? "" }
    var date: String { raw["date"]?.textOrEmpty ?? "" }
    var endDate: String { raw["endDate"]?.textOrEmpty ?? "" }
    var employeeId: String { raw["employeeId"]?.textOrEmpty ?? "" }
    var employeeName: String { raw["employeeName"]?.textOrEmpty ?? "" }
    var partnerId: String { raw["partnerId"]?.textOrEmpty ?? "" }
    var partnerName: String { raw["partnerName"]?.textOrEmpty ?? "" }
    var note: String { raw["note"]?.textOrEmpty ?? "" }
    var canApprove: Bool { raw["canApprove"]?.truthy ?? false }
    var canConfirm: Bool { raw["canConfirm"]?.truthy ?? false }
    var canDecline: Bool { raw["canDecline"]?.truthy ?? false }
    var canCancel: Bool { raw["canCancel"]?.truthy ?? false }
    var completedByName: String { raw["completedByName"]?.textOrEmpty ?? "" }
    var automaticApproval: Bool { raw["automaticApproval"]?.truthy ?? false }
    var rejectionReason: String { raw["rejectionReason"]?.textOrEmpty ?? "" }
    var approvalReasons: [String] { (raw["approvalReasons"]?.list ?? []).map { $0.textOrEmpty } }
    var requestedDays: [ReportPair] { raw["requestedDays"]?.pairs ?? [] }
    var shownDays: [ReportPair] {
        if let approved = raw["approvedDays"], approved.truthy { return approved.pairs }
        return requestedDays
    }
    var hasRequestedDays: Bool { raw["requestedDays"]?.truthy ?? false }
    var isPending: Bool { ["awaiting_partner", "awaiting_supervisor"].contains(status) }

    var decidedAt: Double {
        for key in ["completedAt", "updatedAt", "createdAt"] {
            if let text = raw[key]?.textOrEmpty, !text.isEmpty, let date = SchedDates.isoDate(text) { return date.timeIntervalSince1970 }
        }
        return 0
    }

    /// The year it was decided in (Los Angeles): completed requests are archived by it.
    var archiveYear: Int {
        decidedAt > 0 ? SchedRequest.laYear(Date(timeIntervalSince1970: decidedAt)) : SchedRequest.laYear(Date())
    }
    static func laYear(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return calendar.component(.year, from: date)
    }

    func shift(_ key: String) -> (String, String) {
        (raw[key]?["code"]?.textOrEmpty ?? "", raw[key]?["color"]?.textOrEmpty ?? "")
    }

    /// The dates this request covers.
    var dates: [String] {
        var out: [String] = []
        var day = date
        let last = endDate.isEmpty ? date : endDate
        while !day.isEmpty, day <= last, out.count < 400 {
            out.append(day)
            day = SchedDates.addDays(day, 1)
        }
        if !returnDate.isEmpty { out.append(returnDate) }
        return out
    }

    /// Swap Shifts: the colleague's date, which the requester works in return.
    var returnDate: String { raw["returnDate"]?.textOrEmpty ?? "" }

    func assignment(_ key: String) -> SchedAssignment? {
        guard let a = raw[key], a.truthy else { return nil }
        return SchedAssignment(a)
    }
}

struct SchedNotice: Identifiable {
    let raw: ReportJSON
    var id: String { raw["id"]?.textOrEmpty ?? "" }
    var requestId: String { raw["requestId"]?.textOrEmpty ?? "" }
    var seen: Bool { raw["seenAt"]?.truthy ?? false }
}

struct SchedInbox {
    let raw: ReportJSON
    let requests: [SchedRequest]
    let notifications: [SchedNotice]
    let pending: Int
    let unread: Int
    let canManage: Bool
    let employeeId: String

    init(_ json: ReportJSON) {
        raw = json
        requests = (json["requests"]?.list ?? []).map(SchedRequest.init)
        notifications = (json["notifications"]?.list ?? []).map(SchedNotice.init)
        pending = json["pending"]?.int ?? 0
        unread = json["unread"]?.int ?? 0
        canManage = json["canManage"]?.truthy ?? false
        employeeId = json["employeeId"]?.textOrEmpty ?? ""
    }
}

struct SchedAnnouncement: Identifiable, Equatable {
    let id: String
    let title: String
    let body: String
    let expiresAt: String
}

struct SchedRule: Identifiable {
    let id: String
    let title: String
    let body: String
    let emphasis: String
}

enum SchedTradeMode { case cover, swap }

/// A working day of the colleague that can be taken in return (Swap Shifts).
struct SchedSwapDay {
    let date: String
    let assignment: SchedAssignment
    let eligible: Bool
    let requiresSupervisor: Bool

    init?(_ json: ReportJSON) {
        guard let a = json["assignment"] else { return nil }
        date = json["date"]?.textOrEmpty ?? ""
        assignment = SchedAssignment(a)
        eligible = json["eligible"]?.truthy ?? false
        requiresSupervisor = json["requiresSupervisorApproval"]?.truthy ?? false
    }
}

/// A colleague to trade with, and their shift on your day.
struct SchedTradePick: Identifiable {
    let id: String
    let name: String
    let assignment: SchedAssignment?
    let off: Bool
    let requiresSupervisor: Bool

    init(_ json: ReportJSON) {
        id = json["id"]?.textOrEmpty ?? ""
        name = json["name"]?.textOrEmpty ?? ""
        if let a = json["assignment"], a != .null { assignment = SchedAssignment(a) } else { assignment = nil }
        off = json["off"]?.truthy ?? false
        requiresSupervisor = json["requiresSupervisorApproval"]?.truthy ?? false
    }
}

let schedTitles = ["timesheet": "Report Time", "off": "Request Off", "trade": "Trade Shift", "work": "I Can Work"]
let schedMarkerLabels = ["off": "Off Req", "trade": "Trade Req", "work": "Work Req"]
let schedTimesheetCategories: [(String, String)] = [
    ("report_time", "Report Time"), ("forgot_punch", "Forgot Punch"), ("forgot_punch_meal", "Forgot Punch Meal"),
    ("request_fix_time", "Request Fix Time"), ("cross_account_call_in", "Cross-Account Call-In"),
]
let schedCompletedCategories: [(String, String)] = schedTimesheetCategories + [("off", "Request Off"), ("trade", "Trade Shift"), ("work", "I Can Work")]

func schedCategory(_ request: SchedRequest) -> String {
    if request.type == "timesheet" {
        return schedTimesheetCategories.contains { $0.0 == request.category } ? request.category : "report_time"
    }
    return request.type
}

func schedRequestTitle(_ request: SchedRequest) -> String {
    schedCompletedCategories.first { $0.0 == schedCategory(request) }?.1 ?? (schedTitles[request.type] ?? request.type)
}

// MARK: - Staff schedule summary (schedule-summary.js)

enum SchedSummary {
    struct Row { let label: String; let codes: [String]; let hours: Double; let color: String }
    static let rows: [Row] = [
        Row(label: "Management", codes: ["D"], hours: 8, color: "#ffff00"),
        Row(label: "Check-in", codes: ["C", "EC"], hours: 4, color: "#99ff00"),
        Row(label: "Check-in + LL", codes: ["CL"], hours: 8, color: "#77933c"),
        Row(label: "Arrival", codes: ["A"], hours: 4, color: "#c96a68"),
        Row(label: "Gate Specialist", codes: ["G"], hours: 4, color: "#9371c7"),
        Row(label: "Bag room + LL", codes: ["BL"], hours: 8, color: "#66b3c2"),
        Row(label: "Bag room", codes: ["B"], hours: 4, color: "#66b3c2"),
        Row(label: "Flight Control + LL", codes: ["FL"], hours: 8, color: "#3333ff"),
        Row(label: "Flight Control", codes: ["F"], hours: 6, color: "#7777ee"),
        Row(label: "Arrival Card Assistant", codes: ["Q"], hours: 0, color: "#4b183c"),
    ]

    static func coverageColor(_ code: String, _ count: Int) -> String? {
        let red = "#ff0000", green = "#93c47d", teal = "#46bdc6", yellow = "#ffd966"
        switch code {
        case "C": return count <= 4 ? red : count == 5 ? "#45818e" : nil
        case "A": return count <= 1 ? red : count == 2 ? green : count >= 4 ? "#9900ff" : nil
        case "G", "GS": return count == 0 ? "#ffffff" : count == 1 ? green : count == 2 ? red : nil
        case "BL": return count == 1 ? teal : count >= 2 ? yellow : nil
        case "B": return count < 1 ? red : count == 1 ? teal : yellow
        case "FL": return count < 1 ? "#ffffff" : count == 1 ? teal : red
        case "F", "Q": return count == 1 ? teal : nil
        default: return nil
        }
    }

    static func dailyHourColor(_ value: Double?) -> String? {
        guard let value = value, value.isFinite, value >= 0 else { return nil }
        if value <= 50 { return "#9ed7f2" }
        if value >= 64 { return "#ff0000" }
        let channel = String(format: "%02x", Int((255 * (64 - value) / 14).rounded()))
        return "#ff" + channel + channel
    }

    static let clockInDuties: [(String, String)] = [
        ("F", "06:30-13:00 🍴 / 06:30-12:30"), ("D", "06:00-14:30 🍴"), ("CL", "06:45-11:45 🍴 12:15-15:15"),
        ("EC", "07:30-11:30"), ("C", "07:45-11:45"), ("B", "08:00-12:00"), ("BL", "07:00-12:00 🍴 12:30-15:00"),
        ("G", "07:45-11:45"), ("Q", "07:45-11:45"), ("FL", "06:00-14:30"),
    ]

    static func counts(_ days: [SchedDay], _ employees: [SchedEmployee]) -> [(Row, [Int])] {
        let ids = Set(employees.map(\.id))
        return rows.map { row in
            (row, days.map { day in
                day.assignments.filter { id, a in
                    ids.contains(id) && (a.displayLabel.isEmpty || a.displayLabel == a.code)
                        && row.codes.contains(a.code == "GS" ? "G" : a.code)
                }.count
            })
        }
    }

    static func periodStart(_ date: String) -> String {
        SchedDates.addDays(date, -((SchedDates.weekday(date) + 2) % 7))
    }

    static func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(round2(value))
    }

    struct Period {
        let start: String
        let count: Int
        let total: String
        let budget: String
        let variance: Double?
    }

    /// The Friday–Thursday groups of the visible days, with the server's or a computed summary.
    static func periods(_ data: SchedData) -> [Period] {
        var groups: [(String, [SchedDay])] = []
        for day in data.days {
            let start = periodStart(day.date)
            if groups.last?.0 == start { groups[groups.count - 1].1.append(day) } else { groups.append((start, [day])) }
        }
        var out: [Period] = []
        for (start, visible) in groups {
            if let server = data.periods.first(where: { $0["start"]?.textOrEmpty == start }) {
                let total: Double? = server["total"].flatMap { $0 == .null ? nil : $0.number }
                let budget: Double? = server["budget"].flatMap { $0 == .null ? nil : $0.number }
                let variance: Double? = server["variance"].flatMap { $0 == .null ? nil : $0.number }
                out.append(Period(start: start, count: visible.count, total: total.map(format) ?? "—",
                                  budget: budget.map(format) ?? "—", variance: variance))
                continue
            }
            let complete = visible.count == 7 && visible.allSatisfy { ($0.planned ?? -1) >= 0 }
            var budgetSum = 0.0, plannedSum = 0.0
            for day in visible {
                if let b = day.budget, b >= 0 { budgetSum += b } else { budgetSum += data.dailyBudget }
                plannedSum += day.planned ?? 0
            }
            let budget = round2(budgetSum)
            let total: Double? = complete ? round2(plannedSum + 40) : nil
            out.append(Period(start: start, count: visible.count, total: total.map(format) ?? "—",
                              budget: format(budget), variance: total.map { round2($0 - budget) }))
        }
        return out
    }
}

// MARK: - Model

enum SchedDialog: Equatable {
    case requests, compose, requestOff, timesheet, attendance, rejection, offApproval, remark, rules, announcement, noticeEdit, reminder
    case addEdit, addMonth, duty, dateEdit, codeEdit, skills, announce
}

struct SchedDutyChoice: Hashable {
    let code: String?
    let label: String
    let color: String
    let override: String?
}

struct SchedMenuState: Equatable {
    let date: String
    let anchor: CGRect
    /// Set when a manager tapped somebody's cell.
    var employeeId: String?
}

struct SchedRangeState {
    var start: String
    var end: String
    var picking = false
    var view: String
    let min: String
}

/// The attendance request (request.js, embedded: Come Late / Call Off / Sick).
struct SchedAttendance {
    var type = "late"
    var screen = "details"
    var employeeId = ""
    var employeeName = "Loading your profile…"
    var employeeFailed = false
    var date = SchedDates.today
    var arrival = "10:00"
    var reason = ""
    var note = ""
    var status = ""
    var busy = false
    var requestId = UUID().uuidString.lowercased()
    var pending: [String: Any]?
    var receipt: [(String, String)] = []
    var notification = ""
    var reasonMissing = false
}

@MainActor
final class ScheduleModel: ObservableObject {
    // Header (profile-api, like the other workspace pages)
    @Published private(set) var accountName = ""
    @Published private(set) var avatar: String?
    @Published private(set) var loadError: String?

    // Schedule
    @Published private(set) var data: SchedData?
    @Published private(set) var dataVersion = 0
    @Published var status = "Checking schedule access…"
    @Published private(set) var loaded = false
    @Published private(set) var historyMonth = ""
    /// "2027-01" while the grid is scrolled into another month (the title follows it, as on the web).
    @Published var visibleMonth = ""
    @Published private(set) var previewSelf = false
    @Published private(set) var undoing = false
    @Published var busy = false

    // Requests (schedule-requests.js)
    @Published private(set) var inbox: SchedInbox?
    @Published private(set) var config: ReportJSON?
    @Published var requestTab = "pending"
    @Published var completedCategory = "all"
    /// An older year opened in the completed archive; nil shows the current year.
    @Published var completedYear: Int?
    @Published var focusRequest: String?
    @Published var requestsMessage = ""
    @Published var actionBusy: Set<String> = []

    // Notices
    @Published private(set) var announcements: [SchedAnnouncement] = []
    @Published var activeAnnouncement: SchedAnnouncement?
    @Published var announcementError = ""
    @Published var announcementBusy = false
    @Published private(set) var noticeBody: String?
    @Published private(set) var noticeRevision: ReportJSON = .null
    @Published var noticeStatus = ""
    @Published var noticeDraft = ""
    @Published var noticeError = ""
    @Published var noticeSaving = false

    // Rules
    @Published private(set) var rules: [SchedRule] = []
    @Published var rulesStatus = ""

    // Dialogs and pop-ups
    @Published var dialog: SchedDialog?
    @Published var menu: SchedMenuState?
    @Published var calendar: SchedRangeState?
    @Published var remark: (String, String) = ("", "")
    @Published var reminderText = ""

    // Add/Edit (managers)
    @Published var editError = ""
    @Published var editNote = ""
    @Published var dutyDraft = SchedDutyDraft()
    @Published var dateDraft = SchedDateDraft()
    @Published var dateSaved = SchedDateDraft()
    @Published var dateReady = false
    @Published var codeEmployee = ""
    @Published var codeText = ""
    @Published var skillsLoading = false
    @Published var skillEmployee = ""
    @Published var skills: Set<String> = []
    @Published var skillHours = ""
    var skillHoursSaved = ""
    @Published var announceDate = SchedDates.today
    @Published var announceExpires = SchedDates.today
    @Published var announceTitle = ""
    @Published var announceBody = ""
    @Published var posted: [SchedPosted] = []
    @Published var postedNote = ""
    @Published var deletingPosted = ""

    // New request (compose)
    @Published var composeType = "off"
    @Published var composeChoices = false
    @Published var composeDate = SchedDates.today
    @Published var composeNote = ""
    @Published var composeError = ""
    @Published var composeOffCode = ""
    @Published var composeBusy = false
    @Published var tradeOptions: [SchedTradePick] = []
    @Published var tradePartner = ""
    @Published var tradeMode = SchedTradeMode.cover
    @Published var swapDays: [SchedSwapDay] = []
    @Published var swapDate = ""
    @Published var swapLoading = false
    @Published var tradeNote = ""
    @Published var tradeLoading = false
    private var composeRequestId = UUID().uuidString.lowercased()
    private var partnerRun = 0
    private var swapRun = 0

    // Request Off (Quick Access, the app's range field + Use CTO?)
    @Published var offStart = SchedDates.today
    @Published var offEnd = SchedDates.today
    @Published var offCTO: Bool?
    @Published var offNote = ""
    @Published var offError = ""
    @Published var offBusy = false
    private var offPending: [String: Any]?
    private var offReference = UUID().uuidString.lowercased()

    // Report Time
    @Published var tsDate = SchedDates.today
    @Published var tsCategory = "report_time"
    @Published var tsNote = ""
    @Published var tsError = ""
    @Published var tsBusy = false
    @Published private(set) var tsLocked = false
    private var tsPending: [String: Any]?
    private var tsReference = UUID().uuidString.lowercased()

    // Attendance
    @Published var attendance = SchedAttendance()

    /// The month is being drawn as a picture.
    @Published var savingPhoto = false

    // Reject / approve off
    @Published var rejecting: SchedRequest?
    @Published var rejectionReason = ""
    @Published var rejectionError = ""
    @Published var rejectionBusy = false
    @Published var approvingOff: SchedRequest?
    @Published var approvalDays: [(String, String)] = []
    @Published var approvalError = ""
    @Published var approvalBusy = false

    private var sourceKey = ""
    private var loadRun = 0
    private var started = false
    private var liveRevision = ""
    private var liveTimer: Timer?
    private var liveDay = SchedDates.today
    private var pendingLive = false
    private var promptedPending = false
    private var linkedRequest: String?
    private var refreshRun = 0
    private static let fallback = "Unable to reach the service. Please retry."

    var coversTabs: Bool { dialog != nil || calendar != nil }

    func sample() {
        let codes = ["K", "D", "F", "C", "X", "B", "BL", "CL", "FL", "A"]
        let colors = ["#ffe699", "#ffe699", "#a4c2f4", "#66ff66", "#eeeeff", "#8fd6d6", "#8fd6d6", "#77b38c", "#6d9eeb", "#e69999"]
        let groups = ["Business Manager", "Supervisor", "Flight Control", "Flight Control", "Flight Control", "Bagroom", "Bagroom", "Check-in", "Check-in", "Check-in"]
        let names = ["Alex", "Blair", "Casey", "Drew", "Emery", "Finley", "Gray", "Harper", "Indigo", "Jules"]
        let staff = (0..<10).map { "{\"id\":\"e\($0)\",\"name\":\"\(names[$0])\",\"code\":\"1000\($0)\",\"scheduleGroup\":\"\(groups[$0])\"}" }.joined(separator: ",")
        let start = SchedDates.addDays(SchedDates.today, -2)
        let days = (0..<21).map { d -> String in
            let cells = (0..<10).map { e -> String in
                let c = e == 0 ? (d % 7 > 4 ? 4 : 0) : (e * 3 + d * 2) % 10
                return "\"e\(e)\":{\"code\":\"\(codes[c])\",\"color\":\"\(colors[c])\"}"
            }.joined(separator: ",")
            return "{\"date\":\"\(SchedDates.addDays(start, d))\",\"assignments\":{\(cells)}}"
        }.joined(separator: ",")
        let text = "{\"schemaVersion\":2,\"canEdit\":true,\"canViewAll\":true,\"employeeId\":\"e0\",\"start\":\"\(start)\",\"employees\":[\(staff)],\"days\":[\(days)]}"
        guard let json = ReportJSONParser.parse(Data(text.utf8)) else { return }
        data = SchedData(json)
        let d1 = SchedDates.addDays(SchedDates.today, 1), d2 = SchedDates.addDays(SchedDates.today, 3)
        let c = "{\"code\":\"C\",\"color\":\"#66ff66\"}", f = "{\"code\":\"F\",\"color\":\"#a4c2f4\"}"
        let head = "\"type\":\"trade\",\"status\":\"awaiting_partner\",\"partnerId\":\"e0\",\"partnerName\":\"Alex\",\"canConfirm\":true,\"canDecline\":true,\"date\":\"\(d1)\",\"before\":\(c)"
        let list = "{\"id\":\"r1\",\"employeeId\":\"e3\",\"employeeName\":\"Drew\",\"note\":\"Thank you!\",\"returnDate\":\"\(d2)\",\"partnerReturnBefore\":\(f),\(head)},{\"id\":\"r2\",\"employeeId\":\"e4\",\"employeeName\":\"Emery\",\(head)}"
        inbox = SchedInbox(ReportJSONParser.parse(Data("{\"employeeId\":\"e0\",\"requests\":[\(ProcessInfo.processInfo.environment["MUFC_SHOT"] == "agree" ? list : "")],\"notifications\":[],\"pending\":0,\"unread\":0}".utf8))!)
        dataVersion += 1
        loaded = true
        status = ""
        accountName = "Alex"
    }

    // MARK: Lifecycle

    func start(query: [String: String]) {
        if let request = query["request"], !request.isEmpty { linkedRequest = request }
        startTimer()
        guard !started else { return }
        started = true
        Task { await initial() }
    }

    func stop() {
        liveTimer?.invalidate()
        liveTimer = nil
    }

    private func startTimer() {
        guard liveTimer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    func retry() {
        Task { await initial() }
    }

    private func loadProfile() async {
        guard let response = try? await NativeAPI.request("/profile-api"), response.ok,
              let profile = response.object["profile"] as? [String: Any] else { return }
        let nickname = (profile["nickname"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let name = profile["name"] as? String ?? ""
        accountName = !nickname.isEmpty ? nickname : (!name.isEmpty ? name : "Account")
        let picture = profile["avatar"] as? String ?? ""
        avatar = picture.isEmpty ? nil : picture
    }

    private func initial() async {
        loadError = nil
        if accountName.isEmpty { Task { await loadProfile() } }
        await load(quiet: false)
        guard let data = data else { return }
        liveRevision = data.liveRevision
        if !data.employeeId.isEmpty {
            await refreshInbox()
            await refreshAnnouncements()
        }
        await refreshNotice()
    }

    /// Live updates: the revision every 5 s (watchSchedule's polling fallback), the day change,
    /// expired announcements.
    private func tick() async {
        let now = Date()
        let remaining = announcements.filter { $0.expiresAt.isEmpty || (SchedDates.isoDate($0.expiresAt) ?? .distantFuture) > now }
        if remaining.count != announcements.count {
            announcements = remaining
            if let active = activeAnnouncement, !remaining.contains(active) {
                activeAnnouncement = nil
                if dialog == .announcement { dialog = nil }
            }
        }
        guard let data = data, UIApplication.shared.applicationState == .active else { return }
        if liveDay != SchedDates.today {
            liveDay = SchedDates.today
            if historyMonth.isEmpty, dialog == nil, menu == nil { await load(quiet: false) }
        }
        if !data.employeeId.isEmpty,
           let response = try? await NativeAPI.request("/staff-schedule-api/revision"), response.ok {
            let revision = response.object["revision"] as? String ?? ""
            if !revision.isEmpty, revision != liveRevision {
                liveRevision = revision
                pendingLive = true
                await refreshInbox()
                await refreshAnnouncements()
                await refreshNotice()
            }
        }
        if pendingLive, dialog == nil, menu == nil, calendar == nil, !busy {
            pendingLive = false
            await load(quiet: true)
        }
    }

    private func signedOut(_ error: Error) -> Bool {
        if case NativeAPI.Failure.signedOut = error {
            WebNavigator.shared.nativeSignedOutLocally()
            return true
        }
        return false
    }

    // MARK: Schedule

    private func api(_ path: String = "", body: Any? = nil) async throws -> ReportJSON {
        let full = "/staff-schedule-api" + path + (body == nil && previewSelf ? (path.contains("?") ? "&" : "?") + "view=self" : "")
        let response = try await NativeAPI.request(full, method: body == nil ? "GET" : "POST", json: body).check(Self.fallback)
        return ReportJSONParser.parse(response.body) ?? .object([])
    }

    /// The last current-period answer, per signed-in user, in the app's Caches folder.
    private static var cacheURL: URL? {
        guard let uid = NativeAuth.shared.uid, !uid.isEmpty,
              let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let safe = uid.filter { $0.isLetter || $0.isNumber }
        return folder.appendingPathComponent("schedule-" + safe + ".json")
    }
    private static func readCache() -> Data? { cacheURL.flatMap { try? Data(contentsOf: $0) } }
    private static func writeCache(_ body: Data) {
        guard let url = cacheURL else { return }
        try? body.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func load(quiet initialQuiet: Bool) async {
        var quiet = initialQuiet
        loadRun += 1
        let run = loadRun
        menu = nil
        if !quiet {
            status = "Loading schedule…"
            loaded = false
        }
        var answered = false
        // The current schedule seen last time is shown at once from the phone; the server's
        // copy then replaces it (usually the same, as the schedule rarely changes).
        let cacheable = historyMonth.isEmpty && !previewSelf
        if !quiet, data == nil, cacheable, let saved = Self.readCache(), let cached = ReportJSONParser.parse(saved),
           cached["schemaVersion"]?.int == 2 {
            sourceKey = SchedData.contentKey(cached)
            data = SchedData(cached)
            dataVersion += 1
            loaded = true
            status = ""
            quiet = true
        }
        do {
            let path = "/staff-schedule-api" + (historyMonth.isEmpty
                ? "?schema=2&start=" + SchedDates.today + "&period=current"
                : "?schema=2&month=" + historyMonth) + (previewSelf ? "&view=self" : "")
            let response = try await NativeAPI.request(path)
            guard run == loadRun else { return }
            answered = true
            if !response.ok {
                // The server's own answer (e.g. 403: not on this schedule) is shown like the web page
                // shows it; anything else is a load failure (error card with Try again).
                if let message = response.errorMessage, response.status < 500 { throw NativeAPI.Failure.message(message) }
                if data == nil && !quiet {
                    loadError = response.errorMessage ?? "\(Self.fallback) (\(response.status))"
                    status = ""
                    return
                }
                throw NativeAPI.Failure.message(response.errorMessage ?? "\(Self.fallback) (\(response.status))")
            }
            let result = ReportJSONParser.parse(response.body) ?? .object([])
            loadError = nil
            guard result["schemaVersion"]?.int == 2 else {
                throw NativeAPI.Failure.message("The Schedule service update is pending. Refresh after deployment completes.")
            }
            if cacheable { Self.writeCache(response.body) }
            let key = SchedData.contentKey(result)
            if quiet, key == sourceKey, data != nil { status = ""; return }
            sourceKey = key
            data = SchedData(result)
            dataVersion += 1
            loaded = true
            if !quiet { status = "" }
        } catch {
            guard run == loadRun, !signedOut(error) else { return }
            if data == nil, !quiet, !answered {
                loadError = error.localizedDescription
                status = ""
                return
            }
            status = error.localizedDescription
            if quiet { pendingLive = true }
        }
    }

    func refreshAll() async {
        await load(quiet: false)
        await refreshInbox()
        await refreshAnnouncements()
        await refreshNotice()
    }

    func refresh() {
        Task {
            await load(quiet: false)
            await refreshInbox()
            await refreshAnnouncements()
            await refreshNotice()
        }
    }

    func toggleHistory() {
        historyMonth = historyMonth.isEmpty ? String(SchedDates.today.prefix(7)) : ""
        Task { await load(quiet: false) }
    }

    func stepHistory(_ step: Int) {
        guard !historyMonth.isEmpty, let date = SchedDates.noon(historyMonth + "-01"),
              let next = SchedDates.gregorian.date(byAdding: .month, value: step, to: date) else { return }
        historyMonth = String(SchedDates.ymd(next).prefix(7))
        Task { await load(quiet: false) }
    }

    func toggleEmployeeView() {
        previewSelf.toggle()
        Task { await load(quiet: false) }
    }

    func undo() {
        guard let data = data, data.canEdit, !data.undoToken.isEmpty, !busy, !undoing else { return }
        undoing = true
        Task {
            defer { undoing = false }
            do {
                _ = try await api("/undo", body: ["token": data.undoToken])
                await load(quiet: true)
                status = "Last change undone."
            } catch {
                await load(quiet: true)
                if !signedOut(error) { status = error.localizedDescription }
            }
        }
    }

    /// The days shown in the phone table: from the start (or the history month) on.
    var dates: [String] {
        guard let data = data else { return [] }
        let start = historyMonth.isEmpty ? data.start : historyMonth + "-01"
        return data.days.map(\.date).filter { $0 >= start }
    }

    /// Employees in phone order: your own row first when you are not an editor.
    var orderedEmployees: [SchedEmployee] {
        guard let data = data else { return [] }
        guard !data.canEdit else { return data.employees }
        return data.employees.filter { $0.id == data.employeeId } + data.employees.filter { $0.id != data.employeeId }
    }

    // MARK: Own cell → request menu (schedule-requests.js showMenu)

    func canTrade(_ date: String) -> Bool {
        guard let data = data, let a = data.day(date)?.assignments[data.employeeId] else { return false }
        return !["X", "VAC", "N", "CS", "CO"].contains(a.code)
    }

    func canWork(_ date: String) -> Bool {
        guard let data = data else { return false }
        guard let a = data.day(date)?.assignments[data.employeeId] else { return true }
        return a.code == "X"
    }

    /// The manager's duty choices, as the web's cell menu (openMenu in schedule.js):
    /// every role but EK/TK, C also in red, "not scheduled", then X and A in red.
    var dutyChoices: [SchedDutyChoice] {
        guard let data = data else { return [] }
        var list: [SchedDutyChoice] = []
        for (code, label) in data.roles where !["EK", "TK"].contains(code) {
            let red = ["C", "X", "A"].contains(code)
            let base = data.colors[code] ?? "#eeeeee"
            let color = red && base.lowercased() == "#ff0000" ? (["C": "#00ff00", "X": "#ffffff", "A": "#4f6200"][code] ?? base) : base
            list.append(SchedDutyChoice(code: code, label: label, color: color, override: red ? color : nil))
            if code == "C" { list.append(SchedDutyChoice(code: code, label: label + " (red)", color: "#ff0000", override: "#ff0000")) }
        }
        list.append(SchedDutyChoice(code: nil, label: "Not scheduled", color: "", override: nil))
        for code in ["X", "A"] {
            if let label = data.roles.first(where: { $0.0 == code })?.1 {
                list.append(SchedDutyChoice(code: code, label: label + " (red)", color: "#ff0000", override: "#ff0000"))
            }
        }
        return list
    }

    /// Saves one duty from the picker (saveDuty in schedule.js).
    func saveDuty(employeeId: String, date: String, choice: SchedDutyChoice) {
        menu = nil
        guard let data = data, let day = data.day(date), !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if let code = choice.code {
                    let old = day.assignments[employeeId]
                    let color = choice.override ?? (old?.code == code ? old!.color : (data.colors[code] ?? "#eeeeee"))
                    _ = try await api("", body: ["date": date, "revision": day.revision, "employeeId": employeeId, "code": code, "color": color])
                } else {
                    _ = try await api("/paste", body: ["changes": [["date": date, "employeeId": employeeId, "code": NSNull()]],
                                                         "revisions": [date: day.revision]])
                }
                await load(quiet: true)
                status = choice.code == nil ? "Duty cleared." : "Duty saved."
            } catch {
                await load(quiet: true)
                if !signedOut(error) { status = error.localizedDescription }
            }
        }
    }

    func tapOwnCell(_ date: String, anchor: CGRect) {
        menu = menu?.date == date ? nil : SchedMenuState(date: date, anchor: anchor)
    }

    /// Pending request markers by "employeeId|date" (schedule-requests.js decorate()).
    var markers: [String: SchedRequest] {
        guard let inbox = inbox, data != nil else { return [:] }
        var out: [String: SchedRequest] = [:]
        for request in inbox.requests where request.isPending && request.type != "timesheet" {
            // Shared schedule visibility does not grant access to somebody else's request markers.
            let ids: [String] = inbox.canManage ? [request.employeeId]
                : request.employeeId == inbox.employeeId ? [request.employeeId]
                : request.partnerId == inbox.employeeId ? [inbox.employeeId] : []
            for date in request.dates {
                for id in ids where out[id + "|" + date] == nil { out[id + "|" + date] = request }
            }
        }
        return out
    }

    func menuChoices(_ date: String) -> [String] {
        ["off", "trade", "work"].filter { $0 == "work" ? canWork(date) : canTrade(date) }
    }

    // MARK: Inbox

    private func requestsAPI(_ path: String = "", body: Any? = nil) async throws -> ReportJSON {
        let selfView = body == nil && !(data?.canEdit ?? false)
        let full = "/staff-schedule-api/requests" + path + (selfView ? (path.contains("?") ? "&" : "?") + "view=self" : "")
        let response = try await NativeAPI.request(full, method: body == nil ? "GET" : "POST", json: body).check(Self.fallback)
        return ReportJSONParser.parse(response.body) ?? .object([])
    }

    @discardableResult
    func refreshInbox() async -> Bool {
        guard let data = data, !data.employeeId.isEmpty else { return false }
        refreshRun += 1
        let run = refreshRun
        do {
            let result = try await requestsAPI()
            guard run == refreshRun else { return false }
            if inbox?.raw.stringified != result.stringified { inbox = SchedInbox(result) }
            if !previewSelf, let inbox = inbox { NotificationStore.shared.update(inbox) }
            remindPending()
            if let id = linkedRequest {
                linkedRequest = nil
                showInbox(id)
            }
            return true
        } catch {
            if signedOut(error) { return false }
            if dialog == .requests { requestsMessage = error.localizedDescription }
            return false
        }
    }

    private func remindPending() {
        guard !promptedPending else { return }
        promptedPending = true
        guard linkedRequest == nil, dialog == nil else { return }
        let count = (inbox?.requests ?? []).filter { $0.canApprove || $0.canConfirm || $0.canDecline }.count
        guard count > 0 else { return }
        reminderText = "\(count) request" + (count == 1 ? " is" : "s are") + " waiting for your review."
        dialog = .reminder
    }

    /// Opens Requests: at one request, or at a tab (Req History opens Completed).
    func showInbox(_ id: String? = nil, tab: String = "pending") {
        focusRequest = id
        completedCategory = "all"
        if id == nil {
            completedYear = nil
            requestTab = tab
        }
        dialog = .requests
        menu = nil
        requestsMessage = "Loading requests…"
        Task {
            let ok = await refreshInbox()
            guard dialog == .requests else { return }
            if !ok {
                if requestsMessage == "Loading requests…" { requestsMessage = "" }
                return
            }
            var message = ""
            if let id = id {
                if let request = inbox?.requests.first(where: { $0.id == id }) {
                    requestTab = request.isPending ? "pending" : "completed"
                    if !request.isPending { completedYear = request.archiveYear }
                } else {
                    message = "This request is not available for your current account."
                }
            }
            if inbox?.canManage == true {
                do { config = try await requestsAPI("/settings") } catch { message = error.localizedDescription }
            }
            requestsMessage = message
            markVisibleRead()
        }
    }

    /// Results seen in the list are marked read (the web page does it as cards scroll into view).
    func markVisibleRead() {
        guard dialog == .requests, let inbox = inbox else { return }
        let shown = Set(visibleRequests.map(\.id))
        let ids = inbox.notifications.filter { !$0.seen && shown.contains($0.requestId) }.map(\.id)
        guard !ids.isEmpty else { return }
        Task {
            if let result = try? await requestsAPI("/notifications/read", body: ["ids": ids]) { self.inbox = SchedInbox(result) }
        }
    }

    func markRead(_ notice: SchedNotice) {
        Task {
            do {
                inbox = SchedInbox(try await requestsAPI("/notifications/read", body: ["ids": [notice.id]]))
            } catch {
                if !signedOut(error) { status = error.localizedDescription }
            }
        }
    }

    var shownYear: Int { completedYear ?? SchedRequest.laYear(Date()) }
    var archiveYears: [Int] {
        let years = (inbox?.requests ?? []).filter { !$0.isPending }.map(\.archiveYear)
        return Set(years + [SchedRequest.laYear(Date()), shownYear]).sorted(by: >)
    }

    var visibleRequests: [SchedRequest] {
        let all = inbox?.requests ?? []
        var filtered = all.filter { $0.isPending == (requestTab == "pending") }
        if requestTab == "completed" {
            let year = shownYear
            filtered = filtered.filter { $0.archiveYear == year }
                .filter { completedCategory == "all" || schedCategory($0) == completedCategory }
                .sorted { $0.decidedAt > $1.decidedAt }
            let sorted = filtered
            filtered = schedCompletedCategories.flatMap { category in sorted.filter { schedCategory($0) == category.0 } }
        }
        return filtered
    }

    func takeAction(_ request: SchedRequest, _ action: String, shift: String? = nil, reason: String? = nil) async -> Bool {
        actionBusy.insert(request.id)
        defer { actionBusy.remove(request.id) }
        var body: [String: Any] = ["action": action]
        if let reason = reason { body["reason"] = reason }
        if let shift = shift { body["shift"] = shift }
        // The server takes the agreement only from an app that has shown the second date.
        if action == "confirm", !request.returnDate.isEmpty { body["returnDate"] = request.returnDate }
        do {
            _ = try await requestsAPI("/" + request.id, body: body)
            requestsMessage = action == "decline" ? "Request denied." : "Request updated."
            await refreshInbox()
            pendingLive = true
            return true
        } catch {
            if !signedOut(error) { requestsMessage = error.localizedDescription }
            return false
        }
    }

    func act(_ request: SchedRequest, _ action: String, shift: String? = nil) {
        if action == "decline" {
            rejecting = request
            rejectionReason = ""
            rejectionError = ""
            dialog = .rejection
        } else if request.type == "off" && action == "approve" {
            approvingOff = request
            approvalDays = request.dates.map { date in
                (date, request.requestedDays.first { $0.key == date }?.value.textOrEmpty ?? "")
            }
            approvalError = ""
            dialog = .offApproval
        } else {
            Task { _ = await takeAction(request, action, shift: shift) }
        }
    }

    func submitRejection() {
        guard let request = rejecting else { return }
        let reason = rejectionReason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else {
            rejectionError = "Enter a rejection reason."
            return
        }
        rejectionBusy = true
        Task {
            defer { rejectionBusy = false }
            if await takeAction(request, "decline", reason: reason) {
                dialog = .requests
            } else {
                rejectionError = requestsMessage
            }
        }
    }

    func submitOffApproval() {
        guard let request = approvingOff else { return }
        approvalBusy = true
        Task {
            defer { approvalBusy = false }
            do {
                guard approvalDays.allSatisfy({ ["X", "VAC"].contains($0.1) }) else {
                    throw NativeAPI.Failure.message("Choose X or Vacation for every date.")
                }
                var days: [String: Any] = [:]
                for (date, code) in approvalDays { days[date] = code }
                _ = try await requestsAPI("/" + request.id, body: ["action": "approve", "days": days])
                dialog = .requests
                await refreshInbox()
                pendingLive = true
            } catch {
                if !signedOut(error) { approvalError = error.localizedDescription }
            }
        }
    }

    func shiftOptions(for request: SchedRequest) -> [(String, String)] {
        guard let config = config else { return [] }
        let capabilities = (config["people"]?[request.employeeId]?["capabilities"]?.list ?? []).map { $0.textOrEmpty }
        return (config["shifts"]?.list ?? []).compactMap { shift -> (String, String)? in
            let key = shift["key"]?.textOrEmpty ?? ""
            guard capabilities.contains(key) else { return nil }
            let hoursValue = shift["hours"] ?? .null
            let hours = hoursValue == .null ? "?" : hoursValue.textOrEmpty
            return (key, (shift["code"]?.textOrEmpty ?? "") + " · " + (shift["label"]?.textOrEmpty ?? "") + " · " + hours + " h")
        }
    }

    // MARK: Compose (Request Off / Trade Shift / I Can Work)

    func showCompose(_ type: String? = nil, date: String = SchedDates.today) {
        composeRequestId = UUID().uuidString.lowercased()
        composeChoices = type == nil
        composeType = type ?? (canTrade(date) ? "off" : "work")
        composeDate = date
        composeNote = ""
        composeError = ""
        composeOffCode = ""
        tradeMode = .cover
        tradePartner = ""
        menu = nil
        dialog = .compose
        updatePartners()
    }

    /// Quick Access: a Trade Shift request, from your next working day on.
    func showSwitchShift() {
        guard historyMonth.isEmpty else {
            // The days to choose from are in the current schedule.
            Task {
                historyMonth = ""
                await load(quiet: false)
                showSwitchShift()
            }
            return
        }
        let today = SchedDates.today
        showCompose("trade", date: data?.days.map(\.date).first { $0 >= today && canTrade($0) } ?? today)
    }

    func chooseComposeType(_ type: String) {
        composeType = type
        updatePartners()
    }

    func setComposeDate(_ date: String) {
        composeDate = date
        updatePartners()
    }

    var composeAllowed: Bool { composeType == "work" ? canWork(composeDate) : canTrade(composeDate) }

    func updatePartners() {
        partnerRun += 1
        let run = partnerRun, type = composeType, date = composeDate
        composeError = composeAllowed ? "" : (type == "work" ? "Choose an unassigned or rest day." : "Choose a date with a scheduled working shift.")
        let before = tradePartner
        tradeOptions = []
        clearPartner()
        tradeLoading = false
        guard type == "trade", composeAllowed else { return }
        tradeLoading = true
        let mode = tradeMode
        Task {
            do {
                _ = mode
                let list = (data?.employees ?? []).filter { $0.id != "e0" }.map { "{\"id\":\"\($0.id)\",\"name\":\"\($0.name)\",\"eligible\":true,\"off\":true,\"assignment\":null}" }.joined(separator: ",")
                let result = ReportJSONParser.parse(Data("{\"employees\":[\(list)]}".utf8))!
                guard run == partnerRun, type == composeType else { return }
                tradeOptions = (result["employees"]?.list ?? []).filter { $0["eligible"]?.truthy ?? false }.map(SchedTradePick.init)
                tradeLoading = false
                if tradeOptions.contains(where: { $0.id == before }) { choosePartner(before) } else { updateTradeHint() }
            } catch {
                guard run == partnerRun else { return }
                tradeLoading = false
                if !signedOut(error) { composeError = error.localizedDescription }
            }
        }
    }

    func setTradeMode(_ mode: SchedTradeMode) {
        guard mode != tradeMode else { return }
        tradeMode = mode
        updatePartners()
    }

    private func clearPartner() {
        swapRun += 1
        tradePartner = ""
        swapDays = []
        swapDate = ""
        swapLoading = false
        tradeNote = ""
    }

    /// Swap Shifts then needs the colleague's days.
    func choosePartner(_ id: String) {
        clearPartner()
        tradePartner = id
        composeError = ""
        updateTradeHint()
        guard tradeMode == .swap else { return }
        let run = swapRun
        swapLoading = true
        Task {
            do {
                let list = (data?.days ?? []).compactMap { d -> String? in
                    guard d.date >= SchedDates.today, let a = d.assignments[id], a.code != "X" else { return nil }
                    return "{\"date\":\"\(d.date)\",\"eligible\":\(!canTrade(d.date)),\"assignment\":{\"code\":\"\(a.code)\",\"color\":\"\(a.color)\"}}"
                }.joined(separator: ",")
                let result = ReportJSONParser.parse(Data("{\"days\":[\(list)]}".utf8))!
                guard run == swapRun else { return }
                swapDays = (result["days"]?.list ?? []).compactMap(SchedSwapDay.init)
                swapLoading = false
                updateTradeHint()
            } catch {
                guard run == swapRun else { return }
                swapLoading = false
                if !signedOut(error) { composeError = error.localizedDescription }
            }
        }
    }

    func setSwapDate(_ date: String) {
        swapDate = date
        composeError = ""
        updateTradeHint()
    }

    func updateTradeHint() {
        let name = tradePick?.name ?? "your colleague"
        if tradeOptions.isEmpty {
            tradeNote = tradeMode == .cover ? "Nobody can cover this shift. Try another date or Swap Shifts." : "No colleague can swap this shift. Try another date."
        } else if tradeMode == .swap, tradePick != nil, !swapLoading, !swapDays.contains(where: { $0.eligible }) {
            tradeNote = name + " has no shift that you can take in return."
        } else if tradeMode == .swap ? swapDay?.requiresSupervisor == true : tradePick?.requiresSupervisor == true {
            tradeNote = "We notify " + name + ". The schedule changes after " + name + " agrees and a Supervisor approves."
        } else {
            tradeNote = "We notify " + name + ". The schedule changes only after " + name + " agrees."
        }
    }

    var tradePick: SchedTradePick? { tradeOptions.first { $0.id == tradePartner } }
    var swapDay: SchedSwapDay? { swapDays.first { $0.date == swapDate } }

    var composeSubmitDisabled: Bool {
        composeBusy || !composeAllowed || (composeType == "trade" && (tradeLoading || tradePick == nil || (tradeMode == .swap && swapDay == nil)))
    }

    func submitCompose() {
        guard !composeSubmitDisabled else { return }
        if composeType == "trade" && tradePartner.isEmpty {
            composeError = "Choose a colleague."
            return
        }
        composeBusy = true
        Task {
            defer { composeBusy = false }
            do {
                if composeType == "off", !["X", "VAC"].contains(composeOffCode) {
                    throw NativeAPI.Failure.message("Choose X or Vacation for the requested day.")
                }
                var body: [String: Any] = ["requestId": composeRequestId, "type": composeType, "date": composeDate, "note": composeNote]
                if composeType == "off" { body["days"] = [composeDate: composeOffCode] }
                if composeType == "trade" {
                    body["partnerId"] = tradePartner
                    // The same day is an exchange of duties, without a second date.
                    if tradeMode == .swap, swapDate != composeDate { body["returnDate"] = swapDate }
                }
                _ = try await requestsAPI("", body: body)
                await refreshInbox()
                pendingLive = true
                showInbox()
            } catch {
                if !signedOut(error) { composeError = error.localizedDescription }
            }
        }
    }

    // MARK: Request Off (Quick Access)

    func showRequestOff(date: String? = nil) {
        if offPending == nil {
            offReference = UUID().uuidString.lowercased()
            offStart = date ?? SchedDates.today
            offEnd = offStart
            offCTO = nil
            offNote = ""
        }
        offError = ""
        menu = nil
        dialog = .requestOff
    }

    var offRangeLabel: String {
        offStart.isEmpty ? "Select dates" : (offEnd != offStart ? SchedDates.nice(offStart) + " – " + SchedDates.nice(offEnd) : SchedDates.nice(offStart))
    }

    func openOffCalendar() {
        guard offPending == nil else { return }
        let start = offStart.isEmpty ? SchedDates.today : offStart
        calendar = SchedRangeState(start: start, end: offEnd.isEmpty ? start : offEnd, view: String(start.prefix(7)) + "-01", min: SchedDates.today)
    }

    func confirmCalendar() {
        guard let state = calendar else { return }
        offStart = state.start
        offEnd = state.end
        calendar = nil
    }

    var offLocked: Bool { offPending != nil }

    func submitRequestOff() {
        guard !offBusy else { return }
        guard let cto = offCTO else {
            offError = "Choose whether to use CTO."
            return
        }
        if offPending == nil, offNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            offError = "Please add details for your request."
            return
        }
        if offPending == nil {
            var days: [String: Any] = [:]
            var day = offStart
            while day <= offEnd, days.count < 366 {
                days[day] = cto ? "VAC" : "X"
                day = SchedDates.addDays(day, 1)
            }
            offPending = ["requestId": offReference, "type": "off", "date": offStart, "endDate": offEnd,
                          "note": offNote.trimmingCharacters(in: .whitespacesAndNewlines), "days": days]
        }
        guard let payload = offPending else { return }
        offBusy = true
        offError = "Submitting…"
        Task {
            defer { offBusy = false }
            do {
                let response = try await NativeAPI.request("/staff-schedule-api/requests", method: "POST", json: payload)
                if !response.ok {
                    if [400, 409].contains(response.status) {
                        offPending = nil
                        offReference = UUID().uuidString.lowercased()
                    }
                    throw NativeAPI.Failure.message(response.errorMessage ?? Self.fallback)
                }
                offPending = nil
                offError = ""
                let id = response.object["id"] as? String
                await refreshInbox()
                pendingLive = true
                showInbox(id)
            } catch {
                if !signedOut(error) { offError = error.localizedDescription }
            }
        }
    }

    // MARK: Report Time (Quick Access)

    func showTimesheet() {
        if tsPending == nil {
            tsReference = UUID().uuidString.lowercased()
            tsDate = SchedDates.today
            tsCategory = "report_time"
            tsNote = ""
        }
        tsError = ""
        dialog = .timesheet
    }

    func submitTimesheet() {
        guard !tsBusy else { return }
        if tsPending == nil {
            guard !tsNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                tsError = "Please describe the correction."
                return
            }
            tsPending = ["requestId": tsReference, "type": "timesheet", "date": tsDate, "category": tsCategory, "note": tsNote]
        }
        guard let payload = tsPending else { return }
        tsBusy = true
        tsLocked = true
        tsError = "Submitting…"
        Task {
            defer {
                tsBusy = false
                tsLocked = tsPending != nil
            }
            do {
                let response = try await NativeAPI.request("/staff-schedule-api/requests", method: "POST", json: payload)
                if !response.ok {
                    if [400, 409].contains(response.status) {
                        tsPending = nil
                        tsReference = UUID().uuidString.lowercased()
                    }
                    throw NativeAPI.Failure.message(response.errorMessage ?? Self.fallback)
                }
                tsPending = nil
                tsError = ""
                let id = response.object["id"] as? String
                await refreshInbox()
                showInbox(id)
            } catch {
                if !signedOut(error) { tsError = error.localizedDescription }
            }
        }
    }

    // MARK: Come Late / Call Off (request.js)

    func showAttendance(_ type: String) {
        let keepEmployee = attendance.employeeId, keepName = attendance.employeeName
        attendance = SchedAttendance()
        attendance.type = type
        attendance.employeeId = keepEmployee
        attendance.employeeName = keepEmployee.isEmpty ? "Loading your profile…" : keepName
        if type == "late" { refreshPastArrival() }
        dialog = .attendance
        if keepEmployee.isEmpty { loadAttendanceEmployees() }
    }

    func loadAttendanceEmployees() {
        attendance.employeeFailed = false
        attendance.employeeName = "Loading your profile…"
        Task {
            do {
                let response = try await NativeAPI.request("/attendance-api/employees")
                if [502, 503, 504].contains(response.status) {
                    throw NativeAPI.Failure.message("The employee service is temporarily unavailable. Please try again shortly.")
                }
                try response.check("Could not complete your request. Please try again.")
                let list = (response.object["employees"] as? [[String: Any]] ?? []).map { item -> (String, String) in
                    let id = item["id"].map { "\($0)" } ?? ""
                    return (id, item["name"] as? String ?? "")
                }
                guard let first = list.first else {
                    throw NativeAPI.Failure.message("No employees are available. Please contact your supervisor.")
                }
                attendance.employeeId = first.0
                attendance.employeeName = first.1
                attendance.status = ""
            } catch {
                if signedOut(error) { return }
                attendance.employeeId = ""
                attendance.employeeName = "Profile unavailable"
                attendance.status = error.localizedDescription
                attendance.employeeFailed = true
            }
        }
    }

    func refreshPastArrival() {
        let current = SchedDates.clock(Date())
        if attendance.arrival.isEmpty || attendance.arrival <= current {
            attendance.arrival = SchedDates.clock(Date().addingTimeInterval(15 * 60))
        }
    }

    func attendanceContinue() {
        let reason = attendance.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else {
            attendance.reasonMissing = true
            return
        }
        guard !attendance.employeeId.isEmpty else { return }
        attendance.reasonMissing = false
        attendance.status = ""
        attendance.screen = "review"
    }

    var attendanceReview: [(String, String)] {
        var fields = [("Employee", attendance.employeeName),
                      ("Date", SchedDates.long(attendance.type == "late" ? SchedDates.today : attendance.date))]
        if attendance.type == "late" { fields.append(("Arrival", SchedDates.time(attendance.arrival))) }
        let reason = attendance.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        fields.append(("Reason", reason.isEmpty ? "No reason provided" : reason))
        return fields
    }

    func attendanceBack() {
        if attendance.busy { return }
        if attendance.pending != nil {
            attendance.status = "Please retry this submission before changing the request. Its save status is not yet confirmed."
            return
        }
        attendance.status = ""
        attendance.screen = "details"
    }

    func closeAttendance() {
        guard !attendance.busy else { return }
        dialog = nil
    }

    func submitAttendance() {
        guard !attendance.busy else { return }
        attendance.busy = true
        if attendance.pending == nil {
            let late = attendance.type == "late"
            attendance.pending = ["requestId": attendance.requestId, "employeeId": attendance.employeeId, "type": attendance.type,
                                  "date": late ? SchedDates.today : attendance.date, "arrivalTime": late ? attendance.arrival : "",
                                  "reason": attendance.reason.trimmingCharacters(in: .whitespacesAndNewlines),
                                  "note": attendance.note.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        attendance.status = ""
        let payload = attendance.pending ?? [:]
        Task {
            defer { attendance.busy = false }
            do {
                let response = try await NativeAPI.request("/attendance-api/requests", method: "POST", json: payload)
                if [502, 503, 504].contains(response.status) {
                    throw NativeAPI.Failure.message("Could not confirm your request was saved. Please retry with this page open.")
                }
                if !response.ok {
                    if response.status == 400 { attendance.pending = nil }
                    throw NativeAPI.Failure.message(response.errorMessage ?? "Could not complete your request. Please try again.")
                }
                let record = response.object["record"] as? [String: Any] ?? [:]
                let type = record["type"] as? String ?? attendance.type
                var fields: [(String, String)] = [
                    ("Reference", record["reference"] as? String ?? ""),
                    ("Type", type == "late" ? "Coming Late" : "Call Off / Sick"),
                    ("Employee", record["employeeName"] as? String ?? ""),
                    ("Date", SchedDates.long(record["date"] as? String ?? "")),
                ]
                if let arrival = record["arrivalTime"] as? String, !arrival.isEmpty { fields.append(("Arrival", SchedDates.time(arrival))) }
                fields.append(("Submitted", SchedDates.submitted(record["submittedAt"] as? String ?? "")))
                attendance.receipt = fields
                attendance.notification = (response.object["notificationPending"] as? Bool ?? false)
                    ? "Request saved. Your Discord notification is pending delivery." : "Request saved and sent to your team."
                attendance.pending = nil
                attendance.screen = "success"
            } catch {
                if !signedOut(error) { attendance.status = error.localizedDescription }
            }
        }
    }

    // MARK: Announcements and Notice (schedule-notices.js)

    func refreshAnnouncements() async {
        guard let data = data, !data.canEdit, !data.employeeId.isEmpty else {
            announcements = []
            return
        }
        guard let result = try? await api("/announcements") else { return }
        let items = (result["announcements"]?.list ?? []).map {
            SchedAnnouncement(id: $0["id"]?.textOrEmpty ?? "", title: $0["title"]?.textOrEmpty ?? "",
                              body: $0["body"]?.textOrEmpty ?? "", expiresAt: $0["expiresAt"]?.textOrEmpty ?? "")
        }
        if items != announcements { announcements = items }
    }

    func openAnnouncement() {
        guard let first = announcements.first else { return }
        activeAnnouncement = first
        announcementError = ""
        dialog = .announcement
    }

    func readAnnouncement() {
        guard let item = activeAnnouncement else { return }
        announcementBusy = true
        Task {
            defer { announcementBusy = false }
            do {
                _ = try await api("/announcements/read", body: ["id": item.id])
                announcements.removeAll { $0.id == item.id }
                dialog = nil
            } catch {
                if !signedOut(error) { announcementError = error.localizedDescription }
            }
        }
    }

    func refreshNotice() async {
        guard data != nil else { return }
        do {
            let result = try await api("/notice")
            noticeBody = result["notice"]?["body"]?.textOrEmpty ?? ""
            noticeRevision = result["notice"]?["revision"] ?? .null
            noticeStatus = ""
        } catch {
            if !signedOut(error) { noticeStatus = "Unable to load Notice. " + error.localizedDescription }
        }
    }

    func editNotice() {
        guard data?.canEdit == true, let body = noticeBody else { return }
        noticeDraft = body
        noticeError = ""
        dialog = .noticeEdit
    }

    func saveNotice() {
        noticeSaving = true
        noticeError = ""
        let revision: Any
        switch noticeRevision {
        case .number(let raw): revision = Double(raw) ?? 0
        case .null: revision = NSNull()
        default: revision = noticeRevision.textOrEmpty
        }
        Task {
            defer { noticeSaving = false }
            do {
                let result = try await api("/notice", body: ["body": noticeDraft, "revision": revision])
                noticeBody = result["notice"]?["body"]?.textOrEmpty ?? noticeDraft
                noticeRevision = result["notice"]?["revision"] ?? .null
                dialog = nil
                noticeStatus = "Notice saved."
            } catch {
                if !signedOut(error) { noticeError = error.localizedDescription }
            }
        }
    }

    // MARK: Rules (schedule-rules.js)

    func openRules() {
        rules = []
        rulesStatus = "Loading rules…"
        dialog = .rules
        Task {
            do {
                let result = try await api("/rules")
                rules = (result["rules"]?.list ?? []).enumerated().map { index, rule in
                    SchedRule(id: rule["id"]?.textOrEmpty ?? String(index), title: rule["title"]?.textOrEmpty ?? "",
                              body: rule["body"]?.textOrEmpty ?? "", emphasis: rule["emphasis"]?.textOrEmpty ?? "")
                }
                rulesStatus = ""
            } catch {
                if !signedOut(error) { rulesStatus = error.localizedDescription }
            }
        }
    }

    func showRemark(_ employee: SchedEmployee, _ date: String, _ text: String) {
        menu = nil
        remark = (employee.display + " · " + SchedDates.friendly(date), text)
        dialog = .remark
    }
}

// MARK: - Colours of duties (pastel chips of the glass design)

/// The duty colour mixed with white, so codes read on a light chip.
func schedPastel(_ hex: String?, code: String) -> Color {
    if code == "X" { return .css(0xf2efff) }
    guard let rgb = schedRGB(hex) else { return .css(0xf3f5fa) }
    let mix = 0.55
    return Color(red: rgb.0 * mix + (1 - mix), green: rgb.1 * mix + (1 - mix), blue: rgb.2 * mix + (1 - mix))
}

func schedChipInk(_ code: String) -> Color {
    code == "X" ? .css(0x3d3fb8) : SchedStyle.chipText
}

// MARK: - Header (MUFC logo, bell, account)

struct SchedHeader: View {
    @ObservedObject var model: ScheduleModel
    @ObservedObject var nav: WebNavigator

    var body: some View {
        HStack(spacing: 0) {
            SchedImage(url: schedURL("/has/assets/mufc-logo-v1.png"))
                .frame(width: 110, height: 40, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 12) {
                NotificationBell(nav: nav, glass: true) { model.showInbox($0) }
                AccountMenu(nav: nav) { avatar }
            }
        }
        .frame(height: 60)
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [.css(0xfafbfe), .css(0xcbd7f0)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let picture = model.avatar, let url = schedURL(picture) {
                SchedImage(url: url, fill: true)
            } else {
                Text(schedInitials(model.accountName))
                    .font(SchedStyle.font(14, .bold))
                    .foregroundColor(.css(0x2c477d))
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
        .padding(2)
        .schedGlass(radius: 23, opacity: 0.6)
    }
}

// MARK: - Page content

struct SchedContent: View {
    @ObservedObject var model: ScheduleModel
    @ObservedObject var nav: WebNavigator

    private var showsQuickAccess: Bool {
        model.loadError == nil && (model.loaded || model.data != nil) && model.data?.employeeId.isEmpty == false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.announcements.isEmpty || showsQuickAccess {
                top
            }
            page
        }
        .padding(.horizontal, 12)
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let first = model.announcements.first {
                Button { model.openAnnouncement() } label: {
                    HStack(spacing: 12) {
                        SchedMegaphone().foregroundColor(.white).frame(width: 26, height: 26)
                            .frame(width: 40, height: 40).background(Circle().fill(Color.white.opacity(0.18)))
                        Text(first.title.isEmpty ? "Announcement" : first.title)
                            .font(SchedStyle.font(15, .bold)).foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Text("›").font(SchedStyle.font(26, .bold)).foregroundColor(.white)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [.css(0xff1744), .css(0xff493c)], startPoint: .leading, endPoint: .trailing))
                        .shadow(color: Color.css(0xff1744, 0.3), radius: 10, x: 0, y: 5))
                }
                .buttonStyle(.plain)
            }
            if showsQuickAccess { SchedQuickAccess(model: model) }
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = model.loadError {
                NativeErrorCard(title: "Schedule unavailable", message: error, dark: false,
                                retry: { model.retry() })
            } else if !model.loaded && model.data == nil {
                titleRow
                Text(model.status)
                    .font(SchedStyle.font(14)).foregroundColor(SchedStyle.muted)
            } else {
                notices
                titleRow
                if !model.status.isEmpty {
                    Text(model.status)
                        .font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.data != nil {
                    SchedTable(model: model)
                    SchedNoticeCard(model: model)
                    SchedFolding(title: "Clock-in Time") { SchedClockIn() }
                    SchedFolding(title: "Duty legend") { SchedLegend(model: model) }
                }
            }
        }
    }

    /// Unread results of your requests (View / Mark read).
    @ViewBuilder private var notices: some View {
        ForEach(Array((model.inbox?.notifications ?? []).filter { !$0.seen }.prefix(5))) { notice in
            let good = ["approved", "notified"].contains(notice.raw["action"]?.textOrEmpty ?? "")
            HStack(spacing: 8) {
                Text(noticeText(notice)).font(SchedStyle.font(13, .medium))
                    .foregroundColor(good ? .css(0x176b42) : .css(0x9c2338))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Button { model.showInbox(notice.requestId) } label: { Text("View").schedPill(height: 30) }.buttonStyle(.plain)
                Button { model.markRead(notice) } label: { Text("Mark read").schedPill(height: 30) }.buttonStyle(.plain)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(good ? Color.css(0xe6f6ec) : Color.css(0xffeef0)))
        }
    }

    private func noticeText(_ notice: SchedNotice) -> String {
        func field(_ key: String) -> String { notice.raw[key]?.textOrEmpty ?? "" }
        let title = field("category") == "cross_account_call_in" ? "Cross-Account Call-In · " + field("employeeName") : (schedTitles[field("type")] ?? "Request")
        let end = field("endDate").isEmpty || field("endDate") == field("date") ? "" : " – " + field("endDate")
        let action = field("action")
        let result = action == "notified" ? "Notification · No approval required" : action == "approved" ? "Approved" : "Denied"
        return title + " · " + field("date") + end + " · " + result
    }

    private var monthTitle: String {
        if !model.historyMonth.isEmpty { return SchedDates.monthYear(model.historyMonth + "-01") }
        if !model.visibleMonth.isEmpty { return SchedDates.monthYear(model.visibleMonth + "-01") }
        return SchedDates.monthYear(model.dates.first ?? SchedDates.today)
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            NativeTitle(nav: nav) {
                Text(model.data == nil ? "Schedule" : monthTitle)
                    .font(SchedStyle.font(25, .bold))
                    .foregroundColor(SchedStyle.heading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if !model.historyMonth.isEmpty {
                Button { model.stepHistory(-1) } label: { Image(systemName: "chevron.left").schedPill(height: 32) }
                    .buttonStyle(.plain).accessibilityLabel("Previous history month")
                Button { model.stepHistory(1) } label: { Image(systemName: "chevron.right").schedPill(height: 32) }
                    .buttonStyle(.plain).accessibilityLabel("Next history month")
            }
            Spacer(minLength: 4)
            requestStatus
            if let data = model.data, data.canEdit {
                Button { model.undo() } label: {
                    SchedImage(url: schedURL("/has/assets/schedule-undo-blue-3d-v1.webp"))
                        .frame(width: 34, height: 34)
                        .opacity(data.undoToken.isEmpty || model.undoing ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .disabled(data.undoToken.isEmpty || model.undoing)
                .accessibilityLabel("Undo last change")
            }
        }
    }

    /// Pending requests, with the count of unread ones.
    @ViewBuilder private var requestStatus: some View {
        if let inbox = model.inbox {
            Button { model.showInbox() } label: {
                SchedImage(url: schedURL("/assets/home-icon-status-" + (inbox.pending > 0 ? "pending" : "ok") + "-v1.webp"))
                    .frame(width: 34, height: 34)
                    .overlay(alignment: .topTrailing) {
                        if inbox.unread > 0 {
                            Text(String(inbox.unread))
                                .font(SchedStyle.font(10, .bold)).foregroundColor(.white)
                                .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                                .background(Capsule().fill(Color.css(0xff304b)))
                                .overlay(Capsule().strokeBorder(Color.white, lineWidth: 1.5))
                                .offset(x: 6, y: -5)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Requests" + (inbox.pending > 0 ? " · \(inbox.pending) pending" : ""))
        }
    }
}

// MARK: - Quick Access

struct SchedQuickAccess: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        HStack(spacing: 6) {
            tile("Come Late", "/assets/attendance/coming-late.png") { model.showAttendance("late") }
            tile("Call Off / Sick", "/assets/attendance/call-off-sick.png") { model.showAttendance("sick") }
            tile("Report Time", "/assets/report-timesheet-person-v3.png") { model.showTimesheet() }
            tile("Request Off", "/assets/request-off-calendar-v1.png") { model.showRequestOff() }
            tile("Switch Shift", nil) { model.showSwitchShift() }
        }
        .padding(8)
        .schedGlass(radius: 22)
    }

    private func tile(_ title: String, _ image: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let image = image { SchedImage(url: schedURL(image)) } else { Image("ScheduleSwitchShift").resizable().scaledToFit() }
                }
                .frame(width: 46, height: 46)
                Text(title)
                    .font(SchedStyle.font(13, .bold))
                    .foregroundColor(SchedStyle.heading)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: 98)
            .schedGlass(radius: 16, opacity: 0.65)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The schedule table

private enum SchedRow: Identifiable {
    case group(String)
    case person(SchedEmployee, own: Bool)

    var id: String {
        switch self {
        case .group(let name): return "g-" + name
        case .person(let employee, _): return "p-" + employee.id
        }
    }
}

/// Each month's date headings get their own tint (schedule-glass.css has the same colors).
func schedMonthTint(_ date: String) -> Color {
    let tints: [UInt32] = [0xe8f1ff, 0xfde8ef, 0xe6f7ee, 0xfff4dc, 0xefe9ff, 0xe3f6f8, 0xffece3, 0xeef6e0, 0xe9eefc, 0xfff0e0, 0xf3ece6, 0xfbe9e9]
    return Color.css(tints[max(0, min(11, SchedDates.month(date) - 1))])
}

private struct SchedGridOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct SchedTable: View {
    @ObservedObject var model: ScheduleModel
    let nameWidth: CGFloat = 100
    let dayWidth: CGFloat = 41
    /// Taller when today has a label of its own (it sits under the date).
    var headHeight: CGFloat {
        let labels = model.data?.day(SchedDates.today)?.labels.filter { $0.lowercased() != "today" } ?? []
        return labels.isEmpty ? 66 : 80
    }
    let groupHeight: CGFloat = 26
    let rowHeight: CGFloat = 54
    let coverHeight: CGFloat = 32
    let coverHeadHeight: CGFloat = 46

    private var rows: [SchedRow] {
        guard let data = model.data else { return [] }
        var out: [SchedRow] = []
        var group: String?
        for employee in model.orderedEmployees {
            let own = !data.canEdit && employee.id == data.employeeId
            if !own, employee.group != group {
                out.append(.group(employee.group))
                group = employee.group
            }
            out.append(.person(employee, own: own))
        }
        return out
    }

    /// Set for the saved photo: these days only, all drawn at once and without scrolling.
    var photoDates: [String]?

    var body: some View {
        let dates = photoDates ?? model.dates, items = rows
        let markers = photoDates == nil ? model.markers : [:]
        let coverage = SchedCoverage(model.data, dates: dates)
        HStack(alignment: .top, spacing: 0) {
            nameColumn(items, coverage)
            if photoDates != nil {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(dates, id: \.self) { dayColumn($0, items, markers, coverage) }
                }
                .padding(.bottom, 6)
                .overlay(alignment: .bottomLeading) { periodRows(coverage) }
                .overlay(alignment: .topLeading) { periodLines(dates) }
                .overlay(alignment: .topLeading) { todayFrame(dates) }
            } else {
                scroller(dates, items, markers, coverage)
            }
        }
        .padding(.vertical, 4)
        .modifier(SchedTableCard(plain: photoDates != nil))
        .id(model.dataVersion)
    }

    private func nameColumn(_ items: [SchedRow], _ coverage: SchedCoverage?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // A width too: without one it grows and leaves an empty area beside the names.
            Color.clear.frame(width: nameWidth, height: headHeight)
                .overlay { if photoDates == nil { photoButton } }
            ForEach(items) { row in
                switch row {
                case .group(let name):
                    band(name)
                case .person(let employee, let own):
                    nameCell(employee)
                        .frame(width: nameWidth, height: rowHeight, alignment: .leading)
                        .background(own ? Color.white.opacity(0.4) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { model.openCode(employee.id) }
                }
            }
            if let coverage = coverage {
                band("Coverage")
                Color.clear.frame(width: nameWidth, height: coverHeadHeight)
                ForEach(coverage.rows) { row in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2.5).fill(row.tint.map { schedColor($0) } ?? SchedStyle.muted)
                            .frame(width: 5, height: 20)
                        Text(row.label)
                            .font(SchedStyle.font(11, .semibold)).foregroundColor(SchedStyle.text)
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .padding(.leading, 8)
                    .frame(width: nameWidth, height: coverHeight, alignment: .leading)
                }
                ForEach(["Period total (+40)", "Period budget", "Budget variance"], id: \.self) { label in
                    Text(label)
                        .font(SchedStyle.font(11, .semibold)).foregroundColor(SchedStyle.text)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .padding(.leading, 8)
                        .frame(width: nameWidth, height: coverHeight, alignment: .leading)
                }
            }
        }
        .padding(.bottom, 6)
        .frame(width: nameWidth, alignment: .leading)
    }

    private func band(_ name: String) -> some View {
        Text(name)
            .font(SchedStyle.font(13, .bold))
            .foregroundColor(SchedStyle.heading)
            .lineLimit(1)
            .padding(.leading, 10)
            .frame(width: nameWidth, height: groupHeight, alignment: .leading)
            .background(SchedStyle.group)
    }

    private var photoButton: some View {
        Button { model.savePhoto() } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 13, weight: .semibold))
                Text("Photo").font(SchedStyle.font(12, .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundColor(SchedStyle.heading)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .schedGlass(radius: 16, opacity: 0.7)
        }
        .buttonStyle(.plain)
        .disabled(model.savingPhoto)
        .opacity(model.savingPhoto ? 0.5 : 1)
        .accessibilityLabel("Save this month as a photo")
    }

    private func dayColumn(_ date: String, _ items: [SchedRow], _ markers: [String: SchedRequest], _ coverage: SchedCoverage?) -> some View {
        VStack(spacing: 0) {
            dayHead(date).frame(width: dayWidth, height: headHeight).background(schedMonthTint(date))
                .contentShape(Rectangle())
                .onTapGesture { model.openDate(date) }
            ForEach(items) { row in
                switch row {
                case .group:
                    SchedStyle.group.frame(width: dayWidth, height: groupHeight)
                case .person(let employee, let own):
                    cell(employee, date, own: own, marker: markers[employee.id + "|" + date])
                        .frame(width: dayWidth, height: rowHeight)
                        .background(own ? Color.white.opacity(0.4) : Color.clear)
                }
            }
            if let coverage = coverage {
                SchedStyle.group.frame(width: dayWidth, height: groupHeight)
                coverHead(date)
                ForEach(coverage.rows) { row in
                    coverCell(row.cells[date]).frame(width: dayWidth, height: coverHeight)
                }
                // The three period rows are drawn across their days by periodRows.
                Color.clear.frame(width: dayWidth, height: coverHeight * 3)
            }
        }
    }

    /// The date again above the coverage numbers, so the top of the table need not be in view.
    private func coverHead(_ date: String) -> some View {
        let isToday = date == SchedDates.today
        return VStack(spacing: 2) {
            Text(SchedDates.weekdayNarrow[SchedDates.weekday(date)])
                .font(SchedStyle.font(13, .medium))
                .foregroundColor(isToday ? SchedStyle.today : SchedStyle.muted)
            Text(String(SchedDates.day(date)))
                .font(SchedStyle.font(17, .bold))
                .foregroundColor(isToday ? SchedStyle.today : SchedStyle.text)
        }
        .frame(width: dayWidth, height: coverHeadHeight)
        .background(schedMonthTint(date))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(SchedDates.long(date))
    }

    private func coverCell(_ value: SchedCoverage.Cell?) -> some View {
        let ink: Color
        let fill: Color
        if let color = value?.color {
            ink = schedInk(color)
            fill = schedColor(color)
        } else {
            ink = SchedStyle.text
            if let tint = value?.tint { fill = schedColor(tint).opacity(0.13) } else { fill = Color.white.opacity(0.5) }
        }
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Text(value?.text ?? "—")
            .font(SchedStyle.font(13, .bold))
            .foregroundColor(ink)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: 33, height: 24)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
    }

    private func varianceColor(_ value: Double) -> Color {
        if value > 0 { return .css(0xc0253b) }
        return value < 0 ? .css(0x1b7a48) : SchedStyle.text
    }

    private func periodCell(_ text: String, color: Color, width: CGFloat) -> some View {
        Text(text)
            .font(SchedStyle.font(13, .bold))
            .foregroundColor(color)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: width - 4, height: 24)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.7)))
            .frame(width: width, height: coverHeight)
    }

    /// Period total, budget and variance: one box across each Friday–Thursday period.
    @ViewBuilder private func periodRows(_ coverage: SchedCoverage?) -> some View {
        if let coverage = coverage {
            HStack(spacing: 0) {
                ForEach(coverage.periods) { period in
                    let width = CGFloat(period.days) * dayWidth
                    VStack(spacing: 0) {
                        periodCell(period.lines[0], color: SchedStyle.text, width: width)
                        periodCell(period.lines[1], color: SchedStyle.text, width: width)
                        periodCell(period.lines[2], color: varianceColor(period.variance), width: width)
                    }
                }
            }
            .padding(.bottom, 6)
            .allowsHitTesting(false)
        }
    }

    /// A red line where a new Friday–Thursday period starts.
    private func periodLines(_ dates: [String]) -> some View {
        let starts = dates.indices.filter { $0 > 0 && SchedSummary.periodStart(dates[$0]) == dates[$0] }
        return ZStack(alignment: .topLeading) {
            ForEach(starts, id: \.self) { index in
                Rectangle().fill(Color.css(0xe5262b))
                    .frame(width: 2)
                    .offset(x: CGFloat(index) * dayWidth - 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func todayFrame(_ dates: [String]) -> some View {
        if let index = dates.firstIndex(of: SchedDates.today) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SchedStyle.today, lineWidth: 2)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SchedStyle.today.opacity(0.05)))
                .frame(width: dayWidth - 2)
                .padding(.top, 21) // below the word "Today"
                .padding(.bottom, 2)
                .offset(x: CGFloat(index) * dayWidth + 1)
                .allowsHitTesting(false)
        }
    }

    private func scroller(_ dates: [String], _ items: [SchedRow], _ markers: [String: SchedRequest], _ coverage: SchedCoverage?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Column by column and lazy: only the days on screen (and a few beside them) are
            // built, so months of dates no longer make the page slow to open.
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(dates, id: \.self) { dayColumn($0, items, markers, coverage) }
            }
            .padding(.bottom, 6)
            .background(GeometryReader { proxy in
                // Read the scroll position here as well as through the preference: the
                // preference alone did not reach the title on some phones.
                let offset = -proxy.frame(in: .named("schedGrid")).minX
                Color.clear
                    .preference(key: SchedGridOffsetKey.self, value: offset)
                    .onAppear { showMonth(at: offset) }
                    .onChange(of: offset) { showMonth(at: $0) }
            })
            .overlay(alignment: .bottomLeading) { periodRows(coverage) }
            .overlay(alignment: .topLeading) { periodLines(dates) }
            .overlay(alignment: .topLeading) { todayFrame(dates) }
        }
        .coordinateSpace(name: "schedGrid")
        .channelScrollsSideways()
        .onPreferenceChange(SchedGridOffsetKey.self) { showMonth(at: $0) }
    }

    private func nameCell(_ employee: SchedEmployee) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !employee.code.isEmpty {
                Text(employee.code)
                    .font(SchedStyle.font(10, .medium))
                    .foregroundColor(SchedStyle.muted)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [.css(0xf4f7fd), .css(0xc9d6ef)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Text(schedInitials(employee.name.isEmpty ? employee.display : employee.name))
                        .font(SchedStyle.font(10, .bold)).foregroundColor(.css(0x2c477d))
                    if let url = schedURL(employee.avatar) { SchedImage(url: url, fill: true) }
                }
                .frame(width: 28, height: 28)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                Text(employee.display)
                    .font(SchedStyle.font(14, .semibold))
                    .foregroundColor(SchedStyle.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .accessibilityElement(children: .combine)
    }

    /// The first column in view decides the month in the title, like the web's phone view.
    private func showMonth(at offset: CGFloat) {
        let dates = model.dates
        guard !dates.isEmpty, dayWidth > 0 else { return }
        let index = min(dates.count - 1, max(0, Int((offset + 0.5) / dayWidth)))
        let month = String(dates[index].prefix(7))
        if model.visibleMonth != month { DispatchQueue.main.async { model.visibleMonth = month } }
    }

    private func dayHead(_ date: String) -> some View {
        let isToday = date == SchedDates.today
        let labels = model.data?.day(date)?.labels.filter { $0.lowercased() != "today" } ?? []
        let tint: Color = isToday ? SchedStyle.today : SchedStyle.text
        return VStack(spacing: 2) {
            Group {
                if isToday {
                    Text("Today").font(SchedStyle.font(10, .bold)).foregroundColor(SchedStyle.today)
                } else if let label = labels.first {
                    Text(labels.count > 1 ? label + " +" : label)
                        .font(SchedStyle.font(8, .bold)).foregroundColor(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 3).padding(.vertical, 1)
                        .background(Capsule().fill(schedLabelColor(label)))
                } else {
                    Color.clear
                }
            }
            .frame(width: dayWidth - 2, height: 14)
            .padding(.bottom, 3)
            Text(SchedDates.weekdayNarrow[SchedDates.weekday(date)])
                .font(SchedStyle.font(13, .medium))
                .foregroundColor(isToday ? SchedStyle.today : SchedStyle.muted)
            Text(String(SchedDates.day(date)))
                .font(SchedStyle.font(17, .bold))
                .foregroundColor(tint)
        }
        .padding(.top, 6)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if isToday, let label = labels.first {
                Text(labels.count > 1 ? label + " +" : label)
                    .font(SchedStyle.font(8, .bold)).foregroundColor(.white)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Capsule().fill(schedLabelColor(label)))
                    .frame(width: dayWidth - 6)
                    .padding(.bottom, 4)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(SchedDates.long(date) + (labels.isEmpty ? "" : ", " + labels.joined(separator: ", ")))
    }

    @ViewBuilder
    private func cell(_ employee: SchedEmployee, _ date: String, own: Bool, marker: SchedRequest?) -> some View {
        let assignment = model.data?.day(date)?.assignments[employee.id]
        GeometryReader { g in
            Button {
                if own {
                    model.tapOwnCell(date, anchor: g.frame(in: .named("sched-root")))
                } else if model.data?.canEdit == true {
                    model.menu = SchedMenuState(date: date, anchor: g.frame(in: .named("sched-root")), employeeId: employee.id)
                } else if let a = assignment, !a.remark.trimmingCharacters(in: .whitespaces).isEmpty {
                    model.showRemark(employee, date, a.remark)
                }
            } label: {
                SchedChip(assignment: assignment, marker: marker != nil)
                    .frame(width: g.size.width, height: g.size.height)
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel(employee.display + " · " + SchedDates.friendly(date) + " · "
                            + roleName(assignment))
    }
}

/// The glass card on the page; nothing in the saved photo, which has its own white page.
private struct SchedTableCard: ViewModifier {
    let plain: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if plain { content } else { content.schedGlass(radius: 20) }
    }
}

/// The website's "Coverage details" below the schedule: people per duty and day, the day's hours
/// and budget, and each period's totals. Only for those who may edit the schedule (Supervisor and
/// Business Manager), the same as on the website; the server sends hours and budget to them only.
struct SchedCoverage {
    struct Cell { let text: String; let color: String?; let tint: String? }
    struct Row: Identifiable {
        let label: String
        let tint: String?
        let cells: [String: Cell]
        var id: String { label }
    }
    struct Period: Identifiable {
        let id: String
        var days: Int
        let lines: [String]
        let variance: Double
    }
    let rows: [Row]
    let periods: [Period]

    init?(_ data: SchedData?, dates: [String]) {
        guard let data = data, data.canEdit else { return nil }
        let days = dates.compactMap { data.day($0) }
        var rows: [Row] = SchedSummary.counts(days, data.employees).map { item, counts in
            var cells: [String: Cell] = [:]
            for (day, count) in zip(days, counts) {
                cells[day.date] = Cell(text: String(count), color: SchedSummary.coverageColor(item.codes[0], count), tint: item.color)
            }
            return Row(label: item.label, tint: item.color, cells: cells)
        }
        var hours: [String: Cell] = [:], budgets: [String: Cell] = [:]
        for day in days {
            hours[day.date] = Cell(text: day.planned.map(SchedSummary.format) ?? "—", color: SchedSummary.dailyHourColor(day.planned), tint: nil)
            budgets[day.date] = Cell(text: SchedSummary.format(day.budget ?? data.dailyBudget), color: nil, tint: nil)
        }
        rows.append(Row(label: "Daily Hour", tint: nil, cells: hours))
        rows.append(Row(label: "Daily budget", tint: nil, cells: budgets))
        self.rows = rows

        let known = Dictionary(SchedSummary.periods(data).map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
        var periods: [Period] = []
        for day in days {
            let start = SchedSummary.periodStart(day.date)
            if periods.last?.id == start { periods[periods.count - 1].days += 1; continue }
            let period = known[start]
            periods.append(Period(id: start, days: 1,
                                  lines: [period?.total ?? "—", period?.budget ?? "—", period?.variance.map(SchedSummary.format) ?? "—"],
                                  variance: period?.variance ?? 0))
        }
        self.periods = periods
    }
}

/// The month on screen as one picture: title, schedule and (for those who see it) the coverage.
private struct SchedPhoto: View {
    let model: ScheduleModel
    let title: String
    let dates: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(SchedStyle.font(24, .bold)).foregroundColor(SchedStyle.heading).padding(.leading, 10)
            SchedTable(model: model, photoDates: dates)
        }
        .padding(16)
        .fixedSize()
        .background(Color.css(0xf4f7fc))
        .environment(\.colorScheme, .light)
    }
}

extension ScheduleModel {
    /// Draws the month in the title and opens the iPhone's share sheet (Save Image, AirDrop…).
    func savePhoto() {
        guard !savingPhoto, data != nil else { return }
        let month = !historyMonth.isEmpty ? historyMonth : !visibleMonth.isEmpty ? visibleMonth : String((dates.first ?? "").prefix(7))
        let days = dates.filter { $0.hasPrefix(month) }
        guard !days.isEmpty else { return }
        savingPhoto = true
        status = "Preparing photo…"
        Task {
            defer { savingPhoto = false }
            // Lets the message show before the drawing, which takes a moment.
            try? await Task.sleep(nanoseconds: 80_000_000)
            let renderer = ImageRenderer(content: SchedPhoto(model: self, title: "Schedule · " + SchedDates.monthYear(month + "-01"), dates: days))
            renderer.scale = 2
            renderer.isOpaque = true
            guard let image = renderer.uiImage else {
                status = "Unable to create the photo. Please retry."
                return
            }
            status = ""
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            var top = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
            while let next = top?.presentedViewController { top = next }
            guard let host = top else { return }
            let sheet = UIActivityViewController(activityItems: [image], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = host.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
            host.present(sheet, animated: true)
        }
    }
}

extension SchedTable {
    func roleName(_ assignment: SchedAssignment?) -> String {
        guard let a = assignment else { return "Not scheduled" }
        return model.data?.roles.first { pair in pair.0 == a.code }?.1 ?? a.code
    }
}

func schedLabelColor(_ label: String) -> Color {
    let text = label.lowercased()
    if text.contains("double pay") { return .css(0x6740a1) }
    if text.contains("holiday") || text.contains("new year") { return .css(0x237244) }
    if text.contains("delay") { return .css(0xea7a12) }
    if text.contains("short") || text.contains("typhoon") { return .css(0xdc263f) }
    return .css(0x264278)
}

/// One duty: a pastel rounded chip with the code, "—" when not scheduled.
struct SchedChip: View {
    let assignment: SchedAssignment?
    var marker = false

    var body: some View {
        ZStack {
            if let a = assignment {
                let label = a.displayLabel.isEmpty ? a.code : a.displayLabel
                let red = a.color.lowercased() == "#ff0000" && !["N", "CS", "VAC"].contains(a.code)
                if a.code == "VAC" && a.displayLabel.isEmpty {
                    SchedImage(url: schedURL("/assets/vacation-yellow-v1.png"), fill: true)
                        .frame(width: 33, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(red ? Color.css(0xe85a5a) : a.approvedOff ? schedColor(a.color, .css(0x7a86a0)) : schedPastel(a.color, code: a.code))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
                    .shadow(color: Color.css(0x19294b, 0.12), radius: 2, x: 0, y: 1.5)
                    .frame(width: 33, height: 30)
                Text(label)
                    .font(SchedStyle.font(label.count > 2 ? 10 : 14, .bold))
                    .foregroundColor(red || a.approvedOff ? .white : schedChipInk(a.code))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 31)
                }
                if !a.remark.trimmingCharacters(in: .whitespaces).isEmpty {
                    SchedRemarkBadge().frame(width: 13, height: 13).offset(x: -15, y: -14)
                }
            } else {
                Text("—").font(SchedStyle.font(15, .medium)).foregroundColor(.css(0x8a96ad))
            }
            if marker {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.css(0xf08a17), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    .frame(width: 37, height: 34)
            }
        }
    }
}

// MARK: - Notice, clock-in, legend

struct SchedNoticeCard: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        let lines = (model.noticeBody ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !lines.isEmpty || model.data?.canEdit == true || !model.noticeStatus.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Notice").font(SchedStyle.font(17, .bold)).foregroundColor(SchedStyle.heading)
                    Spacer()
                    if model.data?.canEdit == true && model.noticeBody != nil {
                        Button { model.editNotice() } label: { Text("Edit").schedPill(height: 30) }.buttonStyle(.plain)
                    }
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(SchedStyle.blue).frame(width: 5, height: 5).offset(y: -2)
                        Text(line).font(SchedStyle.font(13)).foregroundColor(SchedStyle.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !model.noticeStatus.isEmpty {
                    Text(model.noticeStatus).font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .schedGlass(radius: 20)
        }
    }
}

struct SchedFolding<Content: View>: View {
    let title: String
    var content: () -> Content
    @State private var open = false

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    Text(title).font(SchedStyle.font(15, .bold)).foregroundColor(SchedStyle.heading)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(SchedStyle.muted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content() }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .schedGlass(radius: 18)
    }
}

struct SchedClockIn: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(SchedSummary.clockInDuties, id: \.0) { duty in
                let code = duty.0, hours = duty.1
                HStack(spacing: 10) {
                    let color = SchedSummary.rows.first { $0.codes.contains(code) }?.color
                    Text(code)
                        .font(SchedStyle.font(11, .bold))
                        .foregroundColor(SchedStyle.chipText)
                        .frame(width: 28, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(schedPastel(color, code: code)))
                    Text(hours).font(SchedStyle.font(13)).foregroundColor(SchedStyle.text).monospacedDigit()
                }
            }
        }
    }
}

struct SchedLegend: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        let roles = model.data?.roles ?? []
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
                ForEach(roles, id: \.0) { role in
                    let code = role.0, name = role.1
                    HStack(spacing: 7) {
                        Text(code)
                            .font(SchedStyle.font(11, .bold))
                            .foregroundColor(schedChipInk(code))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(width: 30, height: 24)
                            .background(RoundedRectangle(cornerRadius: 7).fill(schedPastel(model.data?.colors[code], code: code)))
                        Text(name).font(SchedStyle.font(12)).foregroundColor(SchedStyle.text).lineLimit(2)
                    }
                }
            }
            Text("Colors can vary by assignment. X = Rest · VAC = Vacation · — = Not scheduled")
                .font(SchedStyle.font(11)).foregroundColor(SchedStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Own cell menu (Request Off / Trade Shift / I Can Work)

struct SchedRequestMenu: View {
    @ObservedObject var model: ScheduleModel
    @ObservedObject var nav: WebNavigator
    let size: CGSize

    var body: some View {
        if let menu = model.menu {
            let managing = menu.employeeId != nil
            let me = menu.employeeId ?? model.data?.employeeId ?? ""
            let choices = managing ? [] : model.menuChoices(menu.date)
            let marker = model.markers[me + "|" + menu.date]
            let remark = (model.data?.day(menu.date)?.assignments[me]?.remark ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let duties = managing ? model.dutyChoices : []
            let details = managing && model.data?.day(menu.date)?.assignments[me] != nil
            let width: CGFloat = managing ? 5 * 48 + 20 : 210
            let rowsCount = choices.count + (marker == nil ? 0 : 1) + (remark.isEmpty ? 0 : 1) + (details ? 1 : 0)
            let height = CGFloat(rowsCount) * 44 + 40 + CGFloat((duties.count + 4) / 5) * 44
            let below = menu.anchor.maxY + 6 + height < size.height - 90
            let x = min(max(12, menu.anchor.midX - width / 2), size.width - width - 12)
            let y = below ? menu.anchor.maxY + 6 : max(12, menu.anchor.minY - height - 6)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { model.menu = nil }
                VStack(alignment: .leading, spacing: 0) {
                    Text(SchedDates.card(menu.date))
                        .font(SchedStyle.font(12, .semibold)).foregroundColor(SchedStyle.muted)
                        .padding(.horizontal, 14).frame(height: 36)
                    if managing {
                        // The duty picker, as on the web: tap a letter to save it.
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 4), count: 5), spacing: 6) {
                            ForEach(duties, id: \.self) { choice in
                                Button { model.saveDuty(employeeId: me, date: menu.date, choice: choice) } label: {
                                    Group {
                                        if let code = choice.code {
                                            SchedChip(assignment: SchedAssignment(code: code, color: choice.color))
                                        } else {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.css(0xf3f6fa))
                                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
                                                .frame(width: 33, height: 30)
                                                .overlay(Text("—").font(SchedStyle.font(15, .medium)).foregroundColor(.css(0x8ba0bb)))
                                        }
                                    }
                                    .frame(width: 44, height: 38)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(model.busy)
                                .accessibilityLabel((choice.code ?? "—") + " · " + choice.label)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }
                    if details {
                        row("Text, color & remark", "pencil") { model.openDuty(me, menu.date) }
                    }
                    if let marker = marker {
                        row("Pending: " + (schedMarkerLabels[marker.type] ?? schedRequestTitle(marker)), "clock") { model.showInbox(marker.id) }
                    }
                    ForEach(choices, id: \.self) { type in
                        row(schedTitles[type] ?? type, type == "off" ? "minus.circle" : type == "trade" ? "arrow.left.arrow.right" : "calendar.badge.plus") {
                            if type == "off" { model.showRequestOff(date: menu.date) } else { model.showCompose(type, date: menu.date) }
                        }
                    }
                    if !remark.isEmpty, let employee = model.data?.employees.first(where: { $0.id == me }) {
                        row("View remark", "text.bubble") { model.showRemark(employee, menu.date, remark) }
                    }
                }
                .padding(.bottom, 4)
                .frame(width: width, alignment: .leading)
                .schedGlass(radius: 16, opacity: 0.85)
                .offset(x: x, y: y)
            }
        }
    }

    private func row(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundColor(SchedStyle.blue).frame(width: 22)
                Text(title).font(SchedStyle.font(15, .medium)).foregroundColor(SchedStyle.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Dialogs

struct SchedDialogHost: View {
    @ObservedObject var model: ScheduleModel
    @ObservedObject var nav: WebNavigator
    let size: CGSize

    var body: some View {
        if model.dialog == .compose, model.composeType == "trade", !model.composeChoices {
            SchedTradePage(model: model)
        } else {
            card
        }
    }

    private var card: some View {
        ZStack {
            Color.css(0x0c162a, 0.35).ignoresSafeArea()
                .onTapGesture { dismissOnScrim() }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(20)
                    .frame(width: min(size.width - 28, 420), alignment: .leading)
                    .schedGlass(radius: 24, opacity: 0.85)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: max(0, size.height - 48))
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func dismissOnScrim() {
        switch model.dialog {
        case .remark, .rules, .reminder, .requests, .addEdit: model.dialog = nil
        default: break
        }
    }

    @ViewBuilder private var content: some View {
        switch model.dialog {
        case .requests: SchedRequestsDialog(model: model)
        case .compose: SchedComposeDialog(model: model)
        case .requestOff: SchedRequestOffDialog(model: model)
        case .timesheet: SchedTimesheetDialog(model: model)
        case .attendance: SchedAttendanceDialog(model: model)
        case .rejection: SchedRejectionDialog(model: model)
        case .offApproval: SchedOffApprovalDialog(model: model)
        case .remark:
            SchedDialogTitle(title: "Remark") { model.dialog = nil }
            Text(model.remark.0).font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted).padding(.top, 4)
            Text(model.remark.1).font(SchedStyle.font(15)).foregroundColor(SchedStyle.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 10)
            SchedButtons(primary: "Close") { model.dialog = nil }
        case .rules: SchedRulesDialog(model: model)
        case .announcement: SchedAnnouncementDialog(model: model)
        case .noticeEdit: SchedNoticeDialog(model: model)
        case .addEdit: SchedAddEditDialog(model: model)
        case .addMonth: SchedAddMonthDialog(model: model)
        case .duty: SchedDutyDialog(model: model)
        case .dateEdit: SchedDateDialog(model: model)
        case .codeEdit: SchedCodeDialog(model: model)
        case .skills: SchedSkillsDialog(model: model)
        case .announce: SchedAnnounceDialog(model: model)
        case .reminder:
            SchedDialogTitle(title: "Requests waiting") { model.dialog = nil }
            Text(model.reminderText).font(SchedStyle.font(15)).foregroundColor(SchedStyle.text).padding(.top, 8)
            SchedButtons(secondary: "Later", secondaryAction: { model.dialog = nil }, primary: "Review") { model.showInbox() }
        case .none: EmptyView()
        }
    }
}

struct SchedDialogTitle: View {
    let title: String
    var close: (() -> Void)?

    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(SchedStyle.font(21, .bold)).foregroundColor(SchedStyle.heading)
            Spacer()
            if let close = close {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(SchedStyle.muted)
                        .frame(width: 32, height: 32).schedGlass(radius: 16, opacity: 0.7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
        }
    }
}

/// Cancel / primary buttons at the foot of a dialog.
struct SchedButtons: View {
    var secondary: String?
    var secondaryAction: (() -> Void)?
    let primary: String
    var busy = false
    var disabled = false
    var destructive = false
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            if let secondary = secondary {
                Button { secondaryAction?() } label: { Text(secondary).schedPill(height: 42) }
                    .buttonStyle(.plain).disabled(busy)
            }
            Button(action: action) {
                HStack(spacing: 6) {
                    if busy { ProgressView().tint(.white) }
                    Text(primary)
                }
                .font(SchedStyle.font(15, .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .frame(height: 42)
                .background(Capsule().fill(LinearGradient(colors: destructive ? [.css(0xff4a62), .css(0xd8203d)] : [.css(0x4f86f0), .css(0x2456c6)],
                                                          startPoint: .top, endPoint: .bottom)))
                .shadow(color: (destructive ? Color.css(0xd8203d) : SchedStyle.blue).opacity(0.3), radius: 8, x: 0, y: 4)
                .opacity(disabled ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .disabled(busy || disabled)
        }
        .padding(.top, 18)
    }
}

struct SchedFieldLabel: View {
    let text: String
    var body: some View {
        Text(text).font(SchedStyle.font(13, .semibold)).foregroundColor(.css(0x33425c)).padding(.top, 14).padding(.bottom, 6)
    }
}

extension View {
    /// A white input box.
    func schedInput(minHeight: CGFloat = 46) -> some View {
        padding(.horizontal, 12)
            .frame(minHeight: minHeight, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xdbe3ef)))
    }
}

struct SchedTextArea: View {
    let placeholder: String
    @Binding var text: String
    var disabled = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).font(SchedStyle.font(15)).foregroundColor(.css(0x8a97ab)).padding(.top, 12)
            }
            TextEditor(text: $text)
                .font(SchedStyle.font(15))
                .foregroundColor(SchedStyle.text)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, -4)
                .padding(.vertical, 4)
                .frame(height: 88) // does not grow to fill the dialog
                .disabled(disabled)
        }
        .schedInput(minHeight: 96)
    }
}

/// A YYYY-MM-DD string as a Date for DatePicker (UTC noon).
func schedDateBinding(_ text: Binding<String>) -> Binding<Date> {
    Binding(get: { SchedDates.noon(text.wrappedValue) ?? Date() },
            set: { text.wrappedValue = SchedDates.ymd($0) })
}

/// The date once; a tap opens the calendar under it.
struct SchedDateField: View {
    @Binding var date: String
    var minimum: String?
    var disabled = false
    @State private var open = false

    var body: some View {
        VStack(spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    Text(SchedDates.long(date)).font(SchedStyle.font(16, .semibold)).foregroundColor(SchedStyle.text)
                    Spacer()
                    Image(systemName: "calendar").font(.system(size: 17, weight: .medium)).foregroundColor(SchedStyle.muted)
                }
                .schedInput()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open && !disabled { SchedInlineCalendar(date: $date, minimum: minimum) { open = false } }
        }
        .disabled(disabled)
    }
}

struct SchedInlineCalendar: View {
    @Binding var date: String
    var minimum: String?
    var tint: Color = SchedStyle.blue
    let done: () -> Void

    var body: some View {
        Group {
            if let minimum = minimum, let low = SchedDates.noon(minimum) {
                DatePicker("", selection: schedDateBinding($date), in: low..., displayedComponents: .date)
            } else {
                DatePicker("", selection: schedDateBinding($date), displayedComponents: .date)
            }
        }
        .datePickerStyle(.graphical)
        .labelsHidden()
        .tint(tint)
        .environment(\.timeZone, SchedDates.utc)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xdbe3ef)))
        .onChange(of: date) { _ in done() }
    }
}

struct SchedError: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(SchedStyle.font(13, .medium))
                .foregroundColor(text == "Submitting…" ? SchedStyle.muted : .css(0xc0213d))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
    }
}

/// Two or more choices as glass toggles (Use CTO / No CTO, X / Vacation …).
struct SchedChoice: View {
    let options: [(String, String)]
    let selected: String?
    var disabled = false
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.0) { option in
                let on = selected == option.0
                Button { pick(option.0) } label: {
                    Text(option.1)
                        .font(SchedStyle.font(15, .semibold))
                        .foregroundColor(on ? .white : .css(0x2b3950))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Color.css(0x1d5fb4) : Color.white.opacity(0.92)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.css(0x1d5fb4) : Color.css(0xdbe3ef)))
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }
        }
    }
}

// MARK: Requests inbox

struct SchedRequestsDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        let list = model.visibleRequests
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Requests") { model.dialog = nil }
            SchedChoice(options: [("pending", "Pending"), ("completed", "Completed")], selected: model.requestTab) { tab in
                model.requestTab = tab
                model.markVisibleRead()
            }
            .padding(.top, 14)
            if model.requestTab == "completed" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.archiveYears, id: \.self) { year in
                            let on = model.shownYear == year
                            Button {
                                model.completedYear = year == SchedRequest.laYear(Date()) ? nil : year
                                model.markVisibleRead()
                            } label: {
                                Text(String(year))
                                    .font(SchedStyle.font(14, .bold))
                                    .foregroundColor(on ? .white : SchedStyle.heading)
                                    .padding(.horizontal, 14).frame(height: 32)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(on ? SchedStyle.heading : Color.white.opacity(0.85)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .padding(.top, 10)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([("all", "All")] + schedCompletedCategories, id: \.0) { option in
                            let on = model.completedCategory == option.0
                            Button {
                                model.completedCategory = option.0
                                model.markVisibleRead()
                            } label: {
                                Text(option.1)
                                    .font(SchedStyle.font(12, .semibold))
                                    .foregroundColor(on ? .white : SchedStyle.heading)
                                    .padding(.horizontal, 11).frame(height: 30)
                                    .background(Capsule().fill(on ? Color.css(0x1d5fb4) : Color.white.opacity(0.85)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 10)
            }
            if !model.requestsMessage.isEmpty {
                Text(model.requestsMessage).font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted).padding(.top, 12)
            }
            if list.isEmpty && model.requestsMessage != "Loading requests…" {
                Text(model.requestTab == "pending" ? "No pending requests." : "No completed requests in " + String(model.shownYear) + ".")
                    .font(SchedStyle.font(14)).foregroundColor(SchedStyle.muted).padding(.top, 18)
            }
            ForEach(list) { request in
                SchedRequestCard(model: model, request: request).padding(.top, 12)
            }
            Button { model.showCompose() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("New request")
                }
                .frame(maxWidth: .infinity)
                .schedPill(height: 42)
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
        }
    }
}

struct SchedRequestCard: View {
    @ObservedObject var model: ScheduleModel
    let request: SchedRequest
    private static let statusLabels = ["awaiting_partner": "Awaiting colleague", "awaiting_supervisor": "Pending",
                                       "notified": "Notified · No approval required", "approved": "Approved",
                                       "declined": "Denied", "cancelled": "Cancelled"]

    var body: some View {
        let busy = model.actionBusy.contains(request.id)
        let focused = model.focusRequest == request.id
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                SchedTypeIcon(type: request.type)
                    .stroke(SchedStyle.blue, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 22, height: 22)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text(schedRequestTitle(request)).font(SchedStyle.font(15, .bold)).foregroundColor(SchedStyle.heading)
                    Text(dateText).font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
                }
                Spacer(minLength: 4)
                Text(Self.statusLabels[request.status] ?? request.status)
                    .font(SchedStyle.font(11, .bold))
                    .foregroundColor(statusColor)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(statusColor.opacity(0.12)))
            }
            if model.inbox?.canManage == true || request.employeeId != model.inbox?.employeeId {
                Text(request.employeeName).font(SchedStyle.font(13, .semibold)).foregroundColor(SchedStyle.text)
            }
            if request.type == "trade" {
                if request.canConfirm {
                    Text(request.employeeName + (request.returnDate.isEmpty && sameDay == nil ? " asks you to cover a shift" : " wants to swap shifts with you"))
                        .font(SchedStyle.font(14, .semibold)).foregroundColor(SchedStyle.text)
                }
                SchedTradeResult(rows: tradeRows)
            }
            if request.type == "off" && !request.shownDays.isEmpty {
                Text(offText).font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
            }
            if !request.note.isEmpty {
                Text(request.note).font(SchedStyle.font(13)).foregroundColor(SchedStyle.text).fixedSize(horizontal: false, vertical: true)
            }
            if !request.rejectionReason.isEmpty {
                Text("Rejection reason: " + request.rejectionReason).font(SchedStyle.font(13)).foregroundColor(.css(0xc0213d))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ["approved", "declined"].contains(request.status) {
                Text(reviewText).font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
            }
            if !request.approvalReasons.isEmpty {
                Text("Supervisor approval required: " + request.approvalReasons.joined(separator: "; "))
                    .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted).fixedSize(horizontal: false, vertical: true)
            }
            actions(busy: busy)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.css(0xeef3fb)))
        // The dialog behind is white: the tint and the line set the requests apart.
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focused ? SchedStyle.blue : Color.css(0xbccbe3), lineWidth: focused ? 2 : 1))
    }

    private var dateText: String {
        if !request.returnDate.isEmpty { return SchedDates.card(request.date) + " ↔ " + SchedDates.card(request.returnDate) }
        let end = request.endDate.isEmpty || request.endDate == request.date ? "" : " – " + SchedDates.card(request.endDate)
        return SchedDates.card(request.date) + end
    }

    private var reviewText: String {
        let name = request.completedByName, approved = request.status == "approved"
        if request.automaticApproval { return "Auto-approved · " + (name.isEmpty ? "Confirmation recorded" : "Confirmed by " + name) }
        if name.isEmpty { return approved ? "Approver unavailable" : "Reviewer unavailable" }
        return (approved ? "Approved by " : "Denied by ") + name
    }

    /// The colleague's own duty on the requester's day: the two duties change places.
    private var sameDay: SchedAssignment? {
        guard request.returnDate.isEmpty, let a = request.assignment("partnerBefore"), a.code != "X" else { return nil }
        return a
    }

    private var tradeRows: [SchedTradeRow] {
        func named(_ id: String, _ name: String) -> String { id == model.inbox?.employeeId ? name + " (You)" : name }
        guard let mine = request.assignment("before") else { return [] }
        return SchedTradeRow.rows(date: request.date, name: named(request.employeeId, request.employeeName), shift: mine,
                                  partner: named(request.partnerId, request.partnerName), sameDay: sameDay,
                                  returnDate: request.returnDate, returnShift: request.assignment("partnerReturnBefore"))
    }

    private var offText: String {
        request.shownDays.map { pair -> String in
            let code = pair.value.textOrEmpty
            return SchedDates.friendly(pair.key) + " " + (code == "VAC" ? "Vacation · Uses CTO" : code)
        }.joined(separator: " · ")
    }

    private var statusColor: Color {
        switch request.status {
        case "approved", "notified": return .css(0x16834a)
        case "declined": return .css(0xc0213d)
        case "cancelled": return .css(0x6b7690)
        default: return .css(0xc76a00)
        }
    }

    @ViewBuilder private func actions(busy: Bool) -> some View {
        if request.canApprove || request.canConfirm || request.canDecline || request.canCancel {
            HStack(spacing: 10) {
                if request.type == "work" && request.canApprove {
                    let shifts = model.shiftOptions(for: request)
                    Menu {
                        ForEach(shifts, id: \.0) { shift in
                            Button(shift.1) { model.act(request, "approve", shift: shift.0) }
                        }
                    } label: {
                        Text(shifts.isEmpty ? "Set skills first" : "Approve shift…").schedPill(height: 36)
                    }
                    .disabled(shifts.isEmpty || busy)
                } else if request.canApprove {
                    mark(true, "Approve request") { model.act(request, "approve") }
                }
                if request.canConfirm {
                    Button { model.act(request, "confirm") } label: {
                        Text("Agree").font(SchedStyle.font(15, .bold)).foregroundColor(.white).padding(.horizontal, 26).frame(height: 40)
                            .background(Capsule().fill(Color.css(0x1d6bf0)))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    Button { model.act(request, "decline") } label: { Text("Decline").schedPill(height: 40) }
                        .buttonStyle(.plain)
                        .disabled(busy)
                } else if request.canDecline {
                    mark(false, "Deny request") { model.act(request, "decline") }
                }
                Spacer(minLength: 0)
                if request.canCancel {
                    Button { model.act(request, "cancel") } label: {
                        Text("Cancel request").font(SchedStyle.font(13, .semibold)).foregroundColor(.css(0xc0213d))
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(Capsule().strokeBorder(Color.css(0xedbdc6)))
                    }
                    .buttonStyle(.plain)
                }
                if busy { ProgressView() }
            }
            .disabled(busy)
            .padding(.top, 4)
        }
    }

    private func mark(_ approve: Bool, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SchedActionMark(approve: approve).frame(width: 40, height: 40) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

// MARK: New request

struct SchedComposeDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: model.composeChoices ? "New request" : (schedTitles[model.composeType] ?? "Request")) { model.dialog = nil }
            if model.composeChoices {
                SchedChoice(options: [("off", "Off"), ("trade", "Trade"), ("work", "I Can Work")], selected: model.composeType) { type in
                    if type == "off" { model.showRequestOff(date: model.composeDate) }
                    else if type == "trade" { model.showCompose("trade", date: model.composeDate) }
                    else { model.chooseComposeType(type) }
                }
                .padding(.top, 14)
            }
            SchedFieldLabel(text: "Date")
            SchedDateField(date: Binding(get: { model.composeDate }, set: { model.setComposeDate($0) }), minimum: SchedDates.today)
            if model.composeType == "off" {
                SchedFieldLabel(text: "Day")
                SchedChoice(options: [("X", "X · Rest"), ("VAC", "Vacation")], selected: model.composeOffCode) { model.composeOffCode = $0 }
            }
            SchedFieldLabel(text: "Note")
            SchedTextArea(placeholder: "Add a short note…", text: $model.composeNote)
            SchedError(text: model.composeError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Submit request",
                         busy: model.composeBusy, disabled: model.composeSubmitDisabled) { model.submitCompose() }
        }
    }
}

/// One date of a trade: whose shift is crossed out, and who works it then.
struct SchedTradeRow: Identifiable {
    struct Person {
        let name: String
        /// Crossed out.
        let old: SchedAssignment?
        let new: SchedAssignment?
    }
    let date: String
    let people: [Person]
    var id: String { date }

    static func rows(date: String, name: String, shift: SchedAssignment, partner: String, sameDay: SchedAssignment?,
                     returnDate: String, returnShift: SchedAssignment?) -> [SchedTradeRow] {
        var rows = [SchedTradeRow(date: date, people: [Person(name: name, old: shift, new: sameDay), Person(name: partner, old: sameDay, new: shift)])]
        if !returnDate.isEmpty, let back = returnShift {
            rows.append(SchedTradeRow(date: returnDate, people: [Person(name: partner, old: back, new: nil), Person(name: name, old: nil, new: back)]))
        }
        return rows
    }
}

/// What the schedule shows after the colleague agrees.
struct SchedTradeResult: View {
    let rows: [SchedTradeRow]

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(Color.css(0xc3d3ec)).frame(height: 1) }
                HStack(spacing: 14) {
                    Text(SchedDates.friendly(row.date)).font(SchedStyle.font(16, .bold)).foregroundColor(SchedStyle.heading)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: 84, height: 60)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xdcebfd)))
                    Rectangle().fill(Color.css(0xc3d3ec)).frame(width: 1, height: 64)
                    VStack(spacing: 6) {
                        ForEach(Array(row.people.enumerated()), id: \.offset) { person($0.element) }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func person(_ person: SchedTradeRow.Person) -> some View {
        HStack(spacing: 8) {
            Text(person.name).font(SchedStyle.font(16)).foregroundColor(SchedStyle.heading).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if person.old != nil {
                SchedChip(assignment: person.old).overlay(Capsule().fill(Color.css(0xf01414)).frame(width: 46, height: 3))
            }
            if person.new != nil { SchedChip(assignment: person.new) }
        }
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.name + ": " + (person.old.map { "no longer " + $0.code } ?? "") + (person.new.map { " works " + $0.code } ?? ""))
    }
}

/// A month with a person's shift on every day; only the open days can be chosen.
private struct SchedShiftCalendar: View {
    let chosen: String
    let last: String
    let shift: (String) -> SchedAssignment?
    let open: (String) -> Bool
    let pick: (String) -> Void
    @State private var month: String // its first day

    init(chosen: String, last: String, shift: @escaping (String) -> SchedAssignment?, open: @escaping (String) -> Bool, pick: @escaping (String) -> Void) {
        self.chosen = chosen
        self.last = last
        self.shift = shift
        self.open = open
        self.pick = pick
        _month = State(initialValue: String((chosen.isEmpty ? SchedDates.today : chosen).prefix(7)) + "-01")
    }

    var body: some View {
        let lead = SchedDates.weekday(month)
        let count = SchedDates.noon(month).flatMap { SchedDates.gregorian.range(of: .day, in: .month, for: $0)?.count } ?? 30
        // This month opens at this week: the weeks before it can't be picked.
        let start = month.prefix(7) == SchedDates.today.prefix(7) ? (lead + SchedDates.day(SchedDates.today) - 1) / 7 * 7 : 0
        VStack(spacing: 8) {
            HStack {
                step("chevron.left", -1, "Previous month").disabled(month <= SchedDates.today)
                Spacer()
                Text(SchedDates.monthYear(month)).font(SchedStyle.font(16, .bold)).foregroundColor(SchedStyle.heading)
                Spacer()
                step("chevron.right", 1, "Next month").disabled(SchedDates.addDays(month, count) > last)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                ForEach(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], id: \.self) { name in
                    Text(name).font(SchedStyle.font(11, .semibold)).foregroundColor(SchedStyle.muted)
                }
                ForEach(start..<(lead + count), id: \.self) { index in
                    if index < lead { Color.clear.frame(height: 52) } else { cell(SchedDates.addDays(month, index - lead)) }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xdbe3ef)))
    }

    private func step(_ icon: String, _ by: Int, _ name: String) -> some View {
        Button {
            guard let date = SchedDates.noon(month), let next = SchedDates.gregorian.date(byAdding: .month, value: by, to: date) else { return }
            month = String(SchedDates.ymd(next).prefix(7)) + "-01"
        } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundColor(SchedStyle.blue)
                .frame(width: 40, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel(name)
    }

    private func cell(_ date: String) -> some View {
        let past = date < SchedDates.today, isOpen = !past && open(date), isChosen = date == chosen
        let assignment = past ? nil : shift(date)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { pick(date) } label: {
            VStack(spacing: 1) {
                Text(String(SchedDates.day(date))).font(SchedStyle.font(12, isChosen || date == SchedDates.today ? .bold : .medium))
                    .foregroundColor(isChosen || date == SchedDates.today ? SchedStyle.blue : SchedStyle.text)
                if assignment != nil { SchedChip(assignment: assignment) } else { Color.clear.frame(height: 30) }
            }
            .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
            .background(shape.fill(isChosen ? Color.css(0xdfecff) : .clear))
            .overlay(shape.strokeBorder(isChosen ? SchedStyle.blue : .clear, lineWidth: 1.5))
            .opacity(isOpen ? 1 : 0.35)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOpen)
        .accessibilityLabel(SchedDates.long(date) + ", " + (assignment?.code ?? "no shift"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Trade Shift, a page of its own: Cover Shift (a colleague works your day) or Swap Shifts (you work one
/// of theirs in return). The shifts fill in from the schedule.
private struct SchedTradePage: View {
    private enum Field { case mine, theirs }

    @ObservedObject var model: ScheduleModel
    @State private var calendar: Field? = ProcessInfo.processInfo.environment["MUFC_SHOT"] == "calendar" ? .theirs : nil

    private var mine: SchedAssignment? { shift(model.composeDate) }
    private func shift(_ date: String) -> SchedAssignment? {
        model.data.flatMap { $0.day(date)?.assignments[$0.employeeId] }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    modes
                    card { fields }
                    if !rows.isEmpty { card { SchedTradeResult(rows: rows) } }
                    card { note }
                    if !model.tradeNote.isEmpty {
                        Text(model.tradeNote).font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    SchedError(text: model.composeError)
                    submit
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [.css(0xe3f0ff), .css(0xc6defa)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .disabled(model.composeBusy)
    }

    private var header: some View {
        ZStack {
            Text("Trade Shift").font(SchedStyle.font(26, .bold)).foregroundColor(SchedStyle.heading)
            HStack {
                Button { model.dialog = nil } label: {
                    Image(systemName: "chevron.left").font(.system(size: 22, weight: .semibold)).foregroundColor(SchedStyle.heading)
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private var modes: some View {
        HStack(spacing: 0) {
            mode("Cover Shift", .cover)
            mode("Swap Shifts", .swap)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.white))
    }

    private func mode(_ title: String, _ value: SchedTradeMode) -> some View {
        let on = model.tradeMode == value
        return Button {
            calendar = nil
            model.setTradeMode(value)
        } label: {
            Text(title).font(SchedStyle.font(17, .semibold)).foregroundColor(on ? .white : SchedStyle.heading)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background { if on { blue(13) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func blue(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(colors: [.css(0x1f76ff), .css(0x0a57e0)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x0a57e0, 0.3), radius: 6, x: 0, y: 3)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.62))
                .shadow(color: Color.css(0x3c6db0, 0.12), radius: 10, x: 0, y: 5))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
    }

    // MARK: Fields

    private var fields: some View {
        let swap = model.tradeMode == .swap
        return VStack(spacing: 12) {
            row("Your shift") { dateBox(.mine, model.composeDate, mine) }
            if calendar == .mine {
                SchedShiftCalendar(chosen: model.composeDate, last: model.data?.days.map(\.date).max() ?? model.composeDate,
                                   shift: { shift($0) }, open: { model.canTrade($0) }) { date in
                    close()
                    model.setComposeDate(date)
                }
            }
            row(swap ? "Trade with" : "Cover by") { colleague }
            if swap {
                row(model.tradePick.map { $0.name + "’s shift" } ?? "Their shift") { dateBox(.theirs, model.swapDate, model.swapDay?.assignment) }
                    .opacity(model.tradePick == nil ? 0.5 : 1)
                    .disabled(model.tradePick == nil || model.swapLoading)
                if calendar == .theirs, model.tradePick != nil {
                    SchedShiftCalendar(chosen: model.swapDate.isEmpty ? (model.swapDays.first { $0.eligible }?.date ?? "") : model.swapDate,
                                       last: model.swapDays.map(\.date).max() ?? SchedDates.today,
                                       shift: { date in model.swapDays.first { $0.date == date }?.assignment },
                                       open: { date in model.swapDays.contains { $0.date == date && $0.eligible } }) { date in
                        close()
                        model.setSwapDate(date)
                    }
                    .id(model.tradePartner)
                }
            }
        }
    }

    private func close() { withAnimation(.easeOut(duration: 0.2)) { calendar = nil } }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(SchedStyle.font(16, .semibold)).foregroundColor(SchedStyle.heading)
                .lineLimit(2).minimumScaleFactor(0.75)
                .frame(width: 104, alignment: .leading)
            content()
        }
    }

    /// The date with the shift on it; tapping it opens the calendar.
    private func dateBox(_ field: Field, _ date: String, _ shift: SchedAssignment?) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { calendar = calendar == field ? nil : field } } label: {
            HStack(spacing: 10) {
                Image(systemName: "calendar").font(.system(size: 19)).foregroundColor(SchedStyle.heading)
                Text(date.isEmpty ? (field == .theirs && model.swapLoading ? "Loading…" : "Choose") : SchedDates.friendly(date))
                    .font(SchedStyle.font(17)).foregroundColor(date.isEmpty ? SchedStyle.muted : SchedStyle.heading).lineLimit(1)
                Spacer(minLength: 2)
                if shift != nil { SchedChip(assignment: shift) }
            }
            .schedInput(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((date.isEmpty ? "Choose a date" : SchedDates.long(date)) + (shift.map { ", " + $0.code } ?? ""))
        .accessibilityHint("Opens the calendar")
    }

    private var colleague: some View {
        Menu {
            ForEach(model.tradeOptions) { pick in
                let title = pick.name + (pick.requiresSupervisor ? " · Supervisor approval" : "")
                Button {
                    calendar = nil
                    model.choosePartner(pick.id)
                } label: {
                    if pick.id == model.tradePartner { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            HStack(spacing: 10) {
                Text(model.tradePick?.name ?? (model.tradeLoading ? "Loading…" : "Choose"))
                    .font(SchedStyle.font(17)).foregroundColor(model.tradePick == nil ? SchedStyle.muted : SchedStyle.heading).lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).foregroundColor(SchedStyle.heading)
            }
            .schedInput(minHeight: 50)
            .contentShape(Rectangle())
        }
        .disabled(model.tradeOptions.isEmpty)
    }

    // MARK: Result, note, Submit

    private var rows: [SchedTradeRow] {
        guard let pick = model.tradePick, let mine = mine else { return [] }
        let you = model.accountName + " (You)"
        if model.tradeMode == .cover {
            return SchedTradeRow.rows(date: model.composeDate, name: you, shift: mine, partner: pick.name, sameDay: nil, returnDate: "", returnShift: nil)
        }
        guard let back = model.swapDay else { return [] }
        let same = back.date == model.composeDate
        return SchedTradeRow.rows(date: model.composeDate, name: you, shift: mine, partner: pick.name, sameDay: same ? back.assignment : nil,
                                  returnDate: same ? "" : back.date, returnShift: back.assignment)
    }

    private var note: some View {
        TextField("Optional note…", text: $model.composeNote, axis: .vertical)
            .font(SchedStyle.font(16)).foregroundColor(SchedStyle.text)
            .lineLimit(2...5)
            .padding(.vertical, 10)
            .schedInput(minHeight: 60)
    }

    private var submit: some View {
        Button { model.submitCompose() } label: {
            HStack(spacing: 8) {
                if model.composeBusy { ProgressView().tint(.white) }
                Text("Submit").font(SchedStyle.font(19, .bold)).foregroundColor(.white)
            }
            .frame(maxWidth: .infinity).frame(height: 56)
            .background(blue(16))
            .opacity(model.composeSubmitDisabled ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.composeSubmitDisabled)
    }
}

// MARK: Request Off (date range + Use CTO?)

struct SchedRequestOffDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Request Off") { if !model.offBusy { model.dialog = nil } }
            SchedFieldLabel(text: "Dates")
            Button { model.openOffCalendar() } label: {
                HStack {
                    Text(model.offRangeLabel).font(SchedStyle.font(16, .semibold)).foregroundColor(SchedStyle.text)
                    Spacer()
                    SchedCalendarIcon()
                        .stroke(Color.css(0x2563c9), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .frame(width: 20, height: 20)
                }
                .schedInput(minHeight: 48)
            }
            .buttonStyle(.plain)
            .disabled(model.offLocked)
            SchedFieldLabel(text: "Use CTO?")
            SchedChoice(options: [("true", "Use CTO"), ("false", "No CTO")], selected: model.offCTO.map { $0 ? "true" : "false" },
                        disabled: model.offLocked) { value in
                model.offCTO = value == "true"
                if model.offError.contains("CTO") { model.offError = "" }
            }
            SchedFieldLabel(text: "Details")
            SchedTextArea(placeholder: "Tell your supervisor about your request…", text: $model.offNote, disabled: model.offLocked)
            SchedError(text: model.offError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Submit", busy: model.offBusy) { model.submitRequestOff() }
        }
    }
}

// MARK: Report Time

struct SchedTimesheetDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Report Time") { if !model.tsBusy { model.dialog = nil } }
            SchedFieldLabel(text: "Date")
            SchedDateField(date: $model.tsDate, disabled: model.tsLocked)
            SchedFieldLabel(text: "Type")
            Menu {
                ForEach(schedTimesheetCategories, id: \.0) { option in
                    Button(option.1) { model.tsCategory = option.0 }
                }
            } label: {
                HStack {
                    Text(schedTimesheetCategories.first(where: { $0.0 == model.tsCategory })?.1 ?? "Report Time")
                        .font(SchedStyle.font(15)).foregroundColor(SchedStyle.text)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundColor(SchedStyle.muted)
                }
                .schedInput()
            }
            .disabled(model.tsLocked)
            SchedFieldLabel(text: "Details")
            SchedTextArea(placeholder: "Describe the correction", text: $model.tsNote, disabled: model.tsLocked)
            SchedError(text: model.tsError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Submit", busy: model.tsBusy) { model.submitTimesheet() }
        }
    }
}

// MARK: Come Late / Call Off

/// The arrival slider: gold up to the time, any minute of the day.
struct SchedDaySlider: View {
    @Binding var time: String

    private var minutes: Int {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return parts.count > 1 ? parts[0] * 60 + parts[1] : 600
    }

    private func set(_ value: Int) {
        let m = max(0, min(1439, value))
        time = String(format: "%02d:%02d", m / 60, m % 60)
    }

    var body: some View {
        GeometryReader { g in
            let knob: CGFloat = 24
            let span = max(1, g.size.width - knob)
            let x = CGFloat(minutes) / 1439 * span
            ZStack(alignment: .leading) {
                Capsule().fill(Color.css(0xdde5f1)).frame(height: 8)
                Capsule().fill(Color.css(0xffd13a)).frame(width: x + knob / 2, height: 8)
                Circle()
                    .fill(LinearGradient(colors: [.css(0xffe86d), .css(0xffc52b)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: Color.css(0xffb400, 0.5), radius: 5)
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                set(Int((value.location.x - knob / 2) / span * 1439))
            })
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Quick arrival time selection")
        .accessibilityValue(SchedDates.time(time))
        .accessibilityAdjustableAction { direction in
            set(minutes + (direction == .increment ? 15 : -15))
        }
    }
}

private extension View {
    func attendanceCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                .shadow(color: Color.css(0x1d3c6a, 0.07), radius: 5, x: 0, y: 2))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xd9e3f0)))
    }
}

struct SchedAttendanceDialog: View {
    @ObservedObject var model: ScheduleModel
    @State private var picking = false

    private var arrivalBinding: Binding<Date> {
        Binding(get: {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = SchedDates.zone
            let parts = model.attendance.arrival.split(separator: ":").compactMap { Int($0) }
            return cal.date(bySettingHour: parts.first ?? 10, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: Date()) ?? Date()
        }, set: { model.attendance.arrival = SchedDates.clock($0) })
    }

    var body: some View {
        let a = model.attendance
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: a.type == "late" ? "Coming Late" : "Call Off / Sick") { model.closeAttendance() }
            if a.screen == "review" {
                SchedFieldLabel(text: "Please confirm your information before submitting.")
                fields(model.attendanceReview)
                SchedFieldLabel(text: "Add a note (optional)")
                SchedTextArea(placeholder: "Additional details…", text: $model.attendance.note, disabled: a.busy || a.pending != nil)
                Text("Please notify your supervisor at least 2 hours before your shift. You must speak directly with your supervisor. This form records your request.")
                    .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                SchedError(text: a.status)
                SchedButtons(secondary: "Back", secondaryAction: { model.attendanceBack() }, primary: "Submit", busy: a.busy) { model.submitAttendance() }
            } else if a.screen == "success" {
                HStack(spacing: 10) {
                    SchedActionMark(approve: true).frame(width: 40, height: 40)
                    Text(a.notification).font(SchedStyle.font(15, .semibold)).foregroundColor(SchedStyle.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14)
                fields(a.receipt).padding(.top, 14)
                SchedButtons(primary: "Done") { model.closeAttendance() }
            } else {
                details(a)
            }
        }
    }

    private var late: Bool { model.attendance.type == "late" }
    private var accent: Color { late ? .css(0xffca37) : .css(0xff307d) }

    @ViewBuilder private func details(_ a: SchedAttendance) -> some View {
        HStack(spacing: 14) {
            Image(systemName: late ? "clock" : "cross.fill")
                .font(.system(size: 28, weight: late ? .medium : .bold))
                .foregroundColor(accent)
                .frame(width: 56, height: 56)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.13)))
            Text(late ? "Coming Late" : "Call Off / Sick").font(SchedStyle.font(22, .heavy)).foregroundColor(SchedStyle.heading)
            Spacer(minLength: 0)
        }
        .padding(.top, 16)
        .padding(.bottom, 20)
        HStack(spacing: 14) {
            roundIcon("person")
            VStack(alignment: .leading, spacing: 4) {
                Text("EMPLOYEE").font(SchedStyle.font(10, .semibold)).kerning(1.3).foregroundColor(.css(0x5b6e8c))
                Text(a.employeeName).font(SchedStyle.font(17, .bold)).foregroundColor(.css(0x16243a))
            }
            Spacer(minLength: 0)
            if a.employeeFailed {
                Button("Retry") { model.loadAttendanceEmployees() }.font(SchedStyle.font(14, .semibold))
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 76)
        .attendanceCard()
        .padding(.bottom, 20)
        if late {
            arrivalCard(a).padding(.bottom, 20)
        } else {
            VStack(spacing: 8) {
                Button { withAnimation(.easeOut(duration: 0.2)) { picking.toggle() } } label: {
                    HStack(spacing: 14) {
                        roundIcon("calendar")
                        Text(SchedDates.long(a.date)).font(SchedStyle.font(16, .bold)).foregroundColor(.css(0x16243a))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 62)
                    .attendanceCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Date you will be absent, " + SchedDates.long(a.date))
                if picking { SchedInlineCalendar(date: $model.attendance.date, tint: accent) { picking = false } }
            }
            .padding(.bottom, 20)
        }
        HStack(spacing: 5) {
            Text(late ? "Why?" : "Reason").font(SchedStyle.font(14, .bold)).foregroundColor(.css(0x2b3b5a))
            Text("(required)").font(SchedStyle.font(13)).foregroundColor(.css(0x758bb6))
        }
        .padding(.bottom, 8)
        SchedTextArea(placeholder: late ? "Anything you’d like your supervisor to know…" : "Any details you’d like to share…", text: $model.attendance.reason)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(a.reasonMissing ? Color.css(0xc0213d) : Color.clear, lineWidth: 1.5))
            .onChange(of: model.attendance.reason) { text in
                if text.count > 1000 { model.attendance.reason = String(text.prefix(1000)) }
            }
        if !late {
            Text("\(a.reason.count)/1000").font(SchedStyle.font(10)).foregroundColor(.css(0x758bb6))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 5)
        }
        if a.reasonMissing {
            Text("Please enter a reason.").font(SchedStyle.font(12, .medium)).foregroundColor(.css(0xc0213d)).padding(.top, 6)
        }
        SchedError(text: a.status)
        Button { model.attendanceContinue() } label: {
            HStack(spacing: 12) {
                Text("Continue")
                Image(systemName: "arrow.right")
            }
            .font(SchedStyle.font(15, .heavy))
            .foregroundColor(.css(0x0e1116))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: late ? [.css(0xffdf71), .css(0xffc223)] : [.css(0xef6799), .css(0xf90b60)],
                                     startPoint: .leading, endPoint: .trailing)))
            .shadow(color: accent.opacity(0.24), radius: 10, x: 0, y: 6)
            .opacity(a.employeeId.isEmpty ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(a.employeeId.isEmpty)
        .padding(.top, 22)
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .foregroundColor(late ? .css(0xe5a800) : .css(0xff3b83))
            .frame(width: 42, height: 42)
            .background(Circle().fill(accent.opacity(0.13)))
    }

    /// Expected Arrival Time: the large time (tap for the wheel), the runner and the day slider.
    private func arrivalCard(_ a: SchedAttendance) -> some View {
        let parts = SchedDates.time(a.arrival).split(separator: " ").map(String.init)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "clock").font(.system(size: 21, weight: .semibold)).foregroundColor(.css(0xe5a800))
                    .frame(width: 39, height: 39)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(accent.opacity(0.13)))
                Text("Expected Arrival Time").font(SchedStyle.font(15, .bold)).foregroundColor(.css(0x16243a))
            }
            HStack(spacing: 9) {
                Button { withAnimation(.easeOut(duration: 0.2)) { picking.toggle() } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(parts.first ?? "").font(SchedStyle.font(40, .bold)).monospacedDigit().foregroundColor(.css(0x14233d))
                        Text(parts.count > 1 ? parts[1] : "").font(SchedStyle.font(24, .bold)).foregroundColor(.css(0x5b6e8c))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.css(0xf4f7fc)))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.css(0xd9e3f0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Expected Arrival Time, " + SchedDates.time(a.arrival))
                SchedImage(url: schedURL("/assets/attendance/coming-late.png")).frame(width: 70, height: 70)
            }
            .padding(.top, 10)
            if picking {
                DatePicker("", selection: arrivalBinding, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.timeZone, SchedDates.zone)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .clipped()
            }
            SchedDaySlider(time: $model.attendance.arrival).padding(.top, 12)
            HStack(spacing: 0) {
                ForEach(Array(["12 AM", "6 AM", "12 PM", "6 PM", "12 AM"].enumerated()), id: \.offset) { index, label in
                    if index > 0 { Spacer(minLength: 0) }
                    VStack(spacing: 4) {
                        Rectangle().fill(Color.css(0x7287b2)).frame(width: 1, height: 5)
                        Text(label).font(SchedStyle.font(10)).foregroundColor(.css(0x5b6e8c))
                    }
                }
            }
            .padding(.top, 8)
            .accessibilityHidden(true)
        }
        .padding(14)
        .attendanceCard()
    }

    private func fields(_ list: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, pair in
                HStack(alignment: .top) {
                    Text(pair.0).font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted).frame(width: 90, alignment: .leading)
                    Text(pair.1).font(SchedStyle.font(14, .semibold)).foregroundColor(SchedStyle.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.9)))
    }
}

// MARK: Reject / approve off

struct SchedRejectionDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Deny request") { model.dialog = .requests }
            if let request = model.rejecting {
                Text(schedRequestTitle(request) + " · " + request.employeeName + " · " + SchedDates.card(request.date))
                    .font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted).padding(.top, 6)
            }
            SchedFieldLabel(text: "Rejection reason")
            SchedTextArea(placeholder: "Tell the employee why", text: $model.rejectionReason)
            SchedError(text: model.rejectionError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = .requests }, primary: "Deny",
                         busy: model.rejectionBusy, destructive: true) { model.submitRejection() }
        }
    }
}

struct SchedOffApprovalDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Approve Request Off") { model.dialog = .requests }
            if let request = model.approvingOff {
                Text(request.employeeName).font(SchedStyle.font(14, .semibold)).foregroundColor(SchedStyle.text).padding(.top, 6)
            }
            ForEach(Array(model.approvalDays.enumerated()), id: \.offset) { index, pair in
                SchedFieldLabel(text: SchedDates.card(pair.0))
                SchedChoice(options: [("X", "X · Rest"), ("VAC", "Vacation")], selected: pair.1) { code in
                    if index < model.approvalDays.count { model.approvalDays[index].1 = code }
                }
            }
            SchedError(text: model.approvalError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = .requests }, primary: "Approve",
                         busy: model.approvalBusy) { model.submitOffApproval() }
        }
    }
}

// MARK: Rules, announcement, notice

struct SchedRulesDialog: View {
    @ObservedObject var model: ScheduleModel
    private static let guides: [(String, [String])] = [
        ("I Can Work", ["Tap an unassigned or rest day in your own schedule row.",
                        "Select I Can Work, confirm the date, and add a note if needed.",
                        "Tap Submit request. Your supervisor will review your availability."]),
        ("Trade Shift", ["Tap a date with a working shift in your own schedule row.",
                         "Select Trade Shift. Cover Shift: a colleague who is off works your day. Swap Shifts: you work one of your colleague’s days in return.",
                         "Tap Submit. Your colleague gets a notification; the schedule changes after they tap Agree. Some trades also require Supervisor approval."]),
        ("Request Off", ["Tap a date with a working shift in your own schedule row.",
                         "Select Request Off, confirm the date, and add details.",
                         "Tap Submit request. Your shift changes only after approval."]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SchedDialogTitle(title: "Schedule Rules") { model.dialog = nil }
            Text("A quick guide to requests, followed by our attendance rules.")
                .font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted)
            ForEach(Self.guides, id: \.0) { guide in
                card {
                    Text(guide.0).font(SchedStyle.font(15, .bold)).foregroundColor(SchedStyle.heading)
                    ForEach(Array(guide.1.enumerated()), id: \.offset) { index, step in
                        Text(String(index + 1) + ". " + step).font(SchedStyle.font(13)).foregroundColor(SchedStyle.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Attendance Rules").font(SchedStyle.font(17, .bold)).foregroundColor(SchedStyle.heading)
            if !model.rulesStatus.isEmpty {
                Text(model.rulesStatus).font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted)
            }
            ForEach(model.rules) { rule in
                card {
                    Text(rule.title).font(SchedStyle.font(15, .bold)).foregroundColor(SchedStyle.heading)
                    Text(rule.body).font(SchedStyle.font(14)).foregroundColor(SchedStyle.text).fixedSize(horizontal: false, vertical: true)
                    if !rule.emphasis.isEmpty {
                        Text(rule.emphasis).font(SchedStyle.font(13, .semibold)).foregroundColor(.css(0xc0213d))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.8)))
    }
}

struct SchedAnnouncementDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(spacing: 12) {
            SchedMegaphone().foregroundColor(.css(0xff304e)).frame(width: 32, height: 32)
                .frame(width: 56, height: 56).background(Circle().fill(Color.css(0xfff0f1)))
            Text(model.activeAnnouncement?.title ?? "").font(SchedStyle.font(20, .bold)).foregroundColor(.css(0x192b4d))
                .multilineTextAlignment(.center)
            Text(model.activeAnnouncement?.body ?? "").font(SchedStyle.font(14)).foregroundColor(.css(0x192b4d))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            SchedError(text: model.announcementError)
            Button { model.readAnnouncement() } label: {
                HStack(spacing: 6) {
                    if model.announcementBusy { ProgressView().tint(.white) }
                    Text("Got it")
                }
                .font(SchedStyle.font(15, .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(Capsule().fill(LinearGradient(colors: [.css(0xff1744), .css(0xff443e)], startPoint: .leading, endPoint: .trailing)))
            }
            .buttonStyle(.plain)
            .disabled(model.announcementBusy)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            Button { model.dialog = nil } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(SchedStyle.muted)
                    .frame(width: 32, height: 32).schedGlass(radius: 16, opacity: 0.7)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }
}

struct SchedNoticeDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Edit Notice") { if !model.noticeSaving { model.dialog = nil } }
            Text("One point per line.").font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted).padding(.top, 6)
            SchedTextArea(placeholder: "Notice", text: $model.noticeDraft).padding(.top, 10)
            SchedError(text: model.noticeError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Save", busy: model.noticeSaving) { model.saveNotice() }
        }
    }
}

// MARK: - Date range calendar (Request Off)

struct SchedRangeCalendar: View {
    @ObservedObject var model: ScheduleModel
    let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    var body: some View {
        if let state = model.calendar {
            let first = state.view
            let lead = (SchedDates.weekday(first) + 6) % 7
            let keys = (1...daysIn(first)).map { String(first.prefix(8)) + String(format: "%02d", $0) }
            ZStack {
                Color.css(0x0c162a, 0.35).ignoresSafeArea().onTapGesture { model.calendar = nil }
                VStack(spacing: 12) {
                    HStack {
                        navButton("chevron.left", -1)
                        Spacer()
                        Text(String(SchedDates.year(first)) + " / " + SchedDates.months[max(0, SchedDates.month(first) - 1)])
                            .font(SchedStyle.font(17, .bold)).foregroundColor(SchedStyle.heading)
                        Spacer()
                        navButton("chevron.right", 1)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                        ForEach(weekdays, id: \.self) { name in
                            Text(name).font(SchedStyle.font(11, .semibold)).foregroundColor(SchedStyle.muted)
                        }
                        ForEach(0..<lead, id: \.self) { index in
                            Color.clear.frame(height: 40).id("lead-\(index)")
                        }
                        ForEach(keys, id: \.self) { key in dayButton(key, state: state) }
                    }
                    Text(state.picking ? "Tap the last day" : "Tap the first day, then the last day")
                        .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
                    HStack(spacing: 10) {
                        Spacer()
                        Button { model.calendar = nil } label: { Text("Cancel").schedPill(height: 40) }.buttonStyle(.plain)
                        Button { model.confirmCalendar() } label: {
                            Text("Confirm").font(SchedStyle.font(15, .bold)).foregroundColor(.white)
                                .padding(.horizontal, 20).frame(height: 40)
                                .background(Capsule().fill(Color.css(0x1d5fb4)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .frame(maxWidth: 380)
                .schedGlass(radius: 24, opacity: 0.9)
                .padding(.horizontal, 14)
            }
        }
    }

    private func daysIn(_ first: String) -> Int {
        guard let date = SchedDates.noon(first),
              let range = SchedDates.gregorian.range(of: .day, in: .month, for: date) else { return 30 }
        return range.count
    }

    private func navButton(_ icon: String, _ step: Int) -> some View {
        Button {
            guard var state = model.calendar, let date = SchedDates.noon(state.view),
                  let next = SchedDates.gregorian.date(byAdding: .month, value: step, to: date) else { return }
            state.view = String(SchedDates.ymd(next).prefix(7)) + "-01"
            model.calendar = state
        } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundColor(SchedStyle.blue)
                .frame(width: 38, height: 38).schedGlass(radius: 19, opacity: 0.7)
        }
        .buttonStyle(.plain)
    }

    private func dayButton(_ key: String, state: SchedRangeState) -> some View {
        let disabled = key < state.min
        let ends = key == state.start || key == state.end
        let inside = key > state.start && key < state.end
        let ink: Color = ends ? .white : disabled ? .css(0xb7c0d0) : key == SchedDates.today ? SchedStyle.blue : SchedStyle.text
        let fill: Color = ends ? .css(0x1d5fb4) : inside ? .css(0xdbe7fb) : .clear
        return Button {
            guard var next = model.calendar else { return }
            if next.picking {
                if key < next.start {
                    next.end = next.start
                    next.start = key
                } else {
                    next.end = key
                }
                next.picking = false
            } else {
                next.start = key
                next.end = key
                next.picking = true
            }
            model.calendar = next
        } label: {
            Text(String(SchedDates.day(key)))
                .font(SchedStyle.font(15, ends ? .bold : .medium))
                .foregroundColor(ink)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

// MARK: - Add/Edit (managers)

/// The date settings being edited (the web's date dialog, plus that day's budget).
struct SchedDateDraft {
    var date = ""
    var revision: Any = 0
    var color = ""
    var labels = ""
    var shortRoles: [String: Int] = [:]
    var shortMode = "and"
    var delayNote = ""
    var budget = ""
    var planned: Double?
    var hasSettings = false

    var labelList: [String] {
        labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    func has(_ label: String) -> Bool { labelList.contains { $0.lowercased() == label.lowercased() } }
    var isDelay: Bool { has("delay") }
    var isShort: Bool { has("short") || isDelay }
    var shortList: [(String, Int)] { shortRoles.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

    /// Everything but the budget, to see whether there is something to save.
    var settingsKey: String {
        let short = isShort ? shortList.map { $0.0 + String($0.1) }.joined(separator: ",") + shortMode : ""
        return [color, labelList.joined(separator: ","), short, isDelay ? delayNote : ""].joined(separator: "|")
    }
}

struct SchedDutyDraft {
    var employeeId = ""
    var name = ""
    var date = ""
    var revision: Any = 0
    var code = ""
    var label = ""
    var color = "#eeeeee"
    var remark = ""
}

struct SchedPosted: Identifiable {
    let id: String
    let title: String
    let expiresAt: String
}

func schedNumber(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(value)
}

/// A typed number, with a decimal point or comma.
func schedTyped(_ text: String) -> Double? {
    Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
}

func schedHex(_ color: Color) -> String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
    func part(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", part(r), part(g), part(b))
}

extension ScheduleModel {
    private func showEditor(_ next: SchedDialog) {
        menu = nil
        editError = ""
        editNote = ""
        dialog = next
    }

    /// Runs one save: one at a time; an error stays in the dialog.
    private func runEdit(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        editError = ""
        editNote = ""
        Task {
            defer { busy = false }
            do { try await work() } catch {
                guard !signedOut(error) else { return }
                editError = error.localizedDescription
                // Fetch what others changed, so opening the dialog again works on the current copy.
                await load(quiet: true)
            }
        }
    }

    /// Closes the dialog and shows the server's copy of the schedule.
    private func finishEdit(_ message: String) async {
        dialog = nil
        await load(quiet: true)
        if status.isEmpty { status = message }
    }

    func openAddEdit() {
        guard data?.canEdit == true else { return }
        showEditor(.addEdit)
    }

    // MARK: One duty: text, colour, remark (duty-dialog)

    func openDuty(_ employeeId: String, _ date: String) {
        guard let data = data, data.canEdit, let day = data.day(date), let a = day.assignments[employeeId] else { return }
        let known = schedRGB(a.color) != nil
        dutyDraft = SchedDutyDraft(employeeId: employeeId, name: data.employees.first { $0.id == employeeId }?.display ?? "",
                                   date: date, revision: day.revision, code: a.code,
                                   label: a.displayLabel.isEmpty ? a.code : a.displayLabel,
                                   color: known ? a.color : (data.colors[a.code] ?? "#eeeeee"), remark: a.remark)
        showEditor(.duty)
    }

    func saveDutyDetails() {
        let d = dutyDraft
        runEdit {
            let body: [String: Any] = ["date": d.date, "revision": d.revision, "employeeId": d.employeeId, "code": d.code,
                                       "color": d.color, "remark": d.remark, "displayLabel": d.label]
            _ = try await self.api("", body: body)
            await self.finishEdit("Duty saved.")
        }
    }

    // MARK: Date settings (date-dialog) and daily budget

    func openDate(_ date: String? = nil) {
        guard let data = data, data.canEdit else { return }
        let today = SchedDates.today
        guard let pick = date ?? (data.day(today) != nil ? today : dates.first) else { return }
        showEditor(.dateEdit)
        setEditDate(pick)
    }

    func setEditDate(_ date: String) {
        editError = ""
        guard let data = data, let day = data.day(date) else {
            dateDraft = SchedDateDraft(date: date)
            dateReady = false
            editError = "This date is not in the schedule shown."
            return
        }
        var draft = SchedDateDraft(date: date, revision: day.revision, color: day.dateColor, labels: day.labels.joined(separator: ", "))
        for item in day.shortRoles { draft.shortRoles[item.0] = item.1 }
        draft.shortMode = day.shortRoleMode
        draft.delayNote = day.delayNote
        draft.budget = schedNumber(day.budget ?? data.dailyBudget)
        draft.planned = day.planned
        draft.hasSettings = !day.dateColor.isEmpty || !day.labels.isEmpty
        dateDraft = draft
        dateSaved = draft
        dateReady = true
    }

    func toggleDateLabel(_ label: String) {
        var list = dateDraft.labelList
        if dateDraft.has(label) { list.removeAll { $0.lowercased() == label.lowercased() } } else { list.append(label) }
        dateDraft.labels = list.joined(separator: ", ")
    }

    /// Positions that can be short: every duty but the days off.
    var shortCodes: [String] {
        (data?.roles ?? []).map { $0.0 }.filter { !["X", "VAC", "N", "CS", "CO"].contains($0) }
    }

    /// One change of the day. Its new revision is kept, so the next step, or a retry, is accepted.
    private func saveDay(_ values: [String: Any]) async throws {
        var body = values
        body["date"] = dateDraft.date
        body["revision"] = dateDraft.revision
        let result = try await api("", body: body)
        if let revision = result["revision"]?.int {
            dateDraft.revision = revision
            dateSaved.revision = revision
        }
    }

    func saveDate(delete: Bool = false) {
        guard dateReady else { return }
        let d = dateDraft, budget = schedTyped(d.budget)
        if !delete {
            guard let value = budget, value >= 0, value <= 100_000 else {
                editError = "Enter a valid daily budget."
                return
            }
        }
        runEdit {
            if delete {
                try await self.saveDay(["dateColor": NSNull(), "labels": [String](), "shortRoles": [Any]()])
                await self.finishEdit("Date settings deleted.")
                return
            }
            if d.settingsKey != self.dateSaved.settingsKey {
                let short: [[String: Any]] = d.isShort ? d.shortList.map { ["code": $0.0, "count": $0.1] } : []
                let color: Any = d.color.isEmpty ? NSNull() as Any : d.color as Any
                try await self.saveDay(["dateColor": color, "labels": d.labelList, "shortRoles": short,
                                        "shortRoleMode": d.isShort ? d.shortMode : "and", "delayNote": d.isDelay ? d.delayNote : ""])
                let revision = self.dateDraft.revision, oldBudget = self.dateSaved.budget
                self.dateSaved = d
                self.dateSaved.revision = revision
                self.dateSaved.budget = oldBudget
            }
            if let budget = budget, budget != schedTyped(self.dateSaved.budget) {
                try await self.saveDay(["budget": budget])
            }
            await self.finishEdit("Date saved.")
        }
    }

    // MARK: Employee code (code-dialog)

    func openCode(_ employeeId: String? = nil) {
        guard let data = data, data.canEdit, let id = employeeId ?? data.employees.first?.id else { return }
        showEditor(.codeEdit)
        setCodeEmployee(id)
    }

    func setCodeEmployee(_ id: String) {
        editError = ""
        codeEmployee = id
        codeText = data?.employees.first { $0.id == id }?.code ?? ""
    }

    func saveCode() {
        guard let employee = data?.employees.first(where: { $0.id == codeEmployee }) else { return }
        let body: [String: Any] = ["employeeId": employee.id, "currentCode": employee.code, "code": codeText]
        runEdit {
            _ = try await self.api("/code", body: body)
            await self.finishEdit("Employee code saved.")
        }
    }

    // MARK: Skills and second-account hours (schedule-settings-dialog, schedule-hours-dialog)

    func openSkills() {
        guard data?.canEdit == true else { return }
        showEditor(.skills)
        skillsLoading = true
        Task {
            defer { skillsLoading = false }
            do {
                let result = try await requestsAPI("/settings")
                config = result
                let ids = (result["employees"]?.list ?? []).map { $0["id"]?.textOrEmpty ?? "" }
                setSkillEmployee(ids.contains(skillEmployee) ? skillEmployee : ids.first ?? "")
            } catch {
                if !signedOut(error) { editError = error.localizedDescription }
            }
        }
    }

    func setSkillEmployee(_ id: String) {
        editError = ""
        editNote = ""
        skillEmployee = id
        let person = config?["people"]?[id]
        skills = Set((person?["capabilities"]?.list ?? []).map { $0.textOrEmpty })
        let period = config?["period"]?.textOrEmpty ?? ""
        let weekly = person?["secondaryWeeklyHours"]?.number ?? person?["secondaryHours"]?[period]?.number
        skillHours = weekly.map(schedNumber) ?? ""
        skillHoursSaved = skillHours
    }

    func saveSkills() {
        guard let config = config, !skillEmployee.isEmpty else { return }
        let known = Set((config["shifts"]?.list ?? []).map { $0["key"]?.textOrEmpty ?? "" })
        var body: [String: Any] = ["revision": config["revision"]?.int ?? 0, "employeeId": skillEmployee,
                                   "capabilities": skills.intersection(known).sorted()]
        if skillHours != skillHoursSaved {
            guard let hours = schedTyped(skillHours), hours >= 0, hours <= 168 else {
                editError = "Enter second-account hours from 0 to 168."
                return
            }
            body["secondaryWeeklyHours"] = hours
        }
        let sent = body
        runEdit {
            self.config = try await self.requestsAPI("/settings", body: sent)
            self.setSkillEmployee(self.skillEmployee)
            self.editNote = "Saved."
        }
    }

    // MARK: Announcements (announcement-composer)

    func openAnnounce() {
        guard data?.canEdit == true else { return }
        announceDate = SchedDates.today
        announceExpires = SchedDates.addDays(announceDate, 1)
        announceTitle = ""
        announceBody = ""
        posted = []
        postedNote = "Loading…"
        deletingPosted = ""
        showEditor(.announce)
        Task { await loadPosted() }
    }

    private func loadPosted() async {
        do {
            let result = try await api("/announcements/manage")
            posted = (result["announcements"]?.list ?? []).map {
                SchedPosted(id: $0["id"]?.textOrEmpty ?? "", title: $0["title"]?.textOrEmpty ?? "", expiresAt: $0["expiresAt"]?.textOrEmpty ?? "")
            }
            postedNote = posted.isEmpty ? "No published announcements." : ""
        } catch {
            if !signedOut(error) { postedNote = error.localizedDescription }
        }
    }

    func publishAnnouncement() {
        let body: [String: Any] = ["date": announceDate, "title": announceTitle, "body": announceBody, "expiresOn": announceExpires]
        runEdit {
            _ = try await self.api("/announcements", body: body)
            await self.finishEdit("Announcement published.")
        }
    }

    /// The first tap asks, the second one deletes.
    func deletePosted(_ item: SchedPosted) {
        guard deletingPosted == item.id else {
            deletingPosted = item.id
            return
        }
        deletingPosted = ""
        let id = item.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? item.id
        runEdit {
            _ = try await self.api("/announcements/" + id + "/delete", body: [String: Any]())
            await self.loadPosted()
        }
    }

    // MARK: Next month

    private var horizon: String { data?.raw["horizon"]?.textOrEmpty ?? "" }

    /// The month the server adds: the rest of the last month, or the one after it when that is full.
    var nextMonth: String { horizon.isEmpty ? "" : SchedDates.monthYear(SchedDates.addDays(horizon, 1)) }

    func addMonth() {
        let end = horizon, name = nextMonth
        guard !end.isEmpty else { return }
        runEdit {
            _ = try await self.api("/months", body: ["expectedEnd": end])
            await self.finishEdit(name + " added.")
        }
    }
}

struct SchedAddEditDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SchedDialogTitle(title: "Add/Edit") { model.dialog = nil }
            Text("To change a duty, tap it in the schedule.")
                .font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted)
            if !model.nextMonth.isEmpty {
                row("Add " + model.nextMonth, "calendar.badge.plus") { model.dialog = .addMonth }
            }
            row("Announcement", "megaphone") { model.openAnnounce() }
            row("Date labels & budget", "calendar") { model.openDate() }
            row("Employee code", "number") { model.openCode() }
            row("Edit Skill", "checklist") { model.openSkills() }
        }
    }

    private func row(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundColor(SchedStyle.blue).frame(width: 26)
                Text(title).font(SchedStyle.font(16, .semibold)).foregroundColor(SchedStyle.text)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundColor(SchedStyle.muted)
            }
            .schedInput(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SchedAddMonthDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Add " + model.nextMonth)
            Text("The schedule will be extended to the end of " + model.nextMonth + ". This cannot be undone.")
                .font(SchedStyle.font(15)).foregroundColor(SchedStyle.text)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            SchedError(text: model.editError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Add month", busy: model.busy) { model.addMonth() }
        }
    }
}

/// A one-line text field in the dialogs' input box.
struct SchedTextField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var limit = 0
    var plain = false

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(.css(0x8a97ab)))
            .font(SchedStyle.font(15))
            .foregroundColor(SchedStyle.text)
            .keyboardType(keyboard)
            .autocorrectionDisabled(plain)
            .schedInput()
            .onChange(of: text) { value in
                if limit > 0, value.count > limit { text = String(value.prefix(limit)) }
            }
    }
}

struct SchedPersonPicker: View {
    let people: [(String, String)]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        Menu {
            ForEach(people, id: \.0) { person in
                Button(person.1) { pick(person.0) }
            }
        } label: {
            HStack {
                Text(people.first { $0.0 == selected }?.1 ?? "Choose an employee")
                    .font(SchedStyle.font(15)).foregroundColor(SchedStyle.text).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").foregroundColor(SchedStyle.muted)
            }
            .schedInput()
        }
    }
}

struct SchedColorRow: View {
    let title: String
    @Binding var hex: String
    let resetTitle: String
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ColorPicker(selection: Binding(get: { schedColor(hex, .white) }, set: { hex = schedHex($0) }), supportsOpacity: false) {
                Text(title).font(SchedStyle.font(15)).foregroundColor(SchedStyle.text)
            }
            Button(action: reset) { Text(resetTitle).schedPill(height: 32) }.buttonStyle(.plain)
        }
        .schedInput()
    }
}

struct SchedDutyDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Edit duty") { if !model.busy { model.dialog = nil } }
            Text(model.dutyDraft.name + " · " + SchedDates.card(model.dutyDraft.date) + " · " + model.dutyDraft.code)
                .font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted).padding(.top, 6)
            SchedFieldLabel(text: "Display text")
            SchedTextField(placeholder: model.dutyDraft.code, text: $model.dutyDraft.label, limit: 20, plain: true)
            SchedFieldLabel(text: "Color")
            SchedColorRow(title: "Duty color", hex: $model.dutyDraft.color, resetTitle: "Original") {
                model.dutyDraft.color = model.data?.colors[model.dutyDraft.code] ?? "#eeeeee"
            }
            SchedFieldLabel(text: "Remark")
            SchedTextArea(placeholder: "Add a remark…", text: $model.dutyDraft.remark)
            SchedError(text: model.editError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Save", busy: model.busy) { model.saveDutyDetails() }
        }
    }
}

struct SchedDateDialog: View {
    @ObservedObject var model: ScheduleModel
    private static let presets = ["Delay", "Short", "Holiday", "Double pay", "New Year", "Typhoon"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Date labels & budget") { if !model.busy { model.dialog = nil } }
            SchedFieldLabel(text: "Date")
            SchedDateField(date: Binding(get: { model.dateDraft.date }, set: { model.setEditDate($0) }), disabled: model.busy)
            if model.dateReady {
                labelFields
                if model.dateDraft.isShort { shortage }
                if model.dateDraft.isDelay { delay }
                otherFields
            }
            SchedError(text: model.editError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Save", busy: model.busy,
                         disabled: !model.dateReady) { model.saveDate() }
        }
    }

    private var labelFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedFieldLabel(text: "Labels (up to 4, comma separated)")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Self.presets, id: \.self) { label in preset(label) }
            }
            .padding(.bottom, 8)
            SchedTextField(placeholder: "Holiday, Double pay", text: $model.dateDraft.labels, limit: 126)
        }
    }

    private func preset(_ label: String) -> some View {
        let on = model.dateDraft.has(label)
        return Button { model.toggleDateLabel(label) } label: {
            Text(label).font(SchedStyle.font(13, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundColor(on ? .white : SchedStyle.text)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(Capsule().fill(on ? schedLabelColor(label) : Color.white.opacity(0.92)))
                .overlay(Capsule().strokeBorder(on ? Color.clear : Color.css(0xdbe3ef)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var shortage: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedFieldLabel(text: "Short positions / headcount")
            SchedChoice(options: [("and", "All selected"), ("or", "Any one")], selected: model.dateDraft.shortMode) { model.dateDraft.shortMode = $0 }
                .padding(.bottom, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(model.shortCodes, id: \.self) { code in position(code) }
            }
        }
    }

    private func position(_ code: String) -> some View {
        let count = model.dateDraft.shortRoles[code] ?? 0
        return HStack(spacing: 0) {
            stepper("minus", code, count - 1).disabled(count == 0).opacity(count == 0 ? 0.3 : 1)
            Text(code + (count > 0 ? " × " + String(count) : ""))
                .font(SchedStyle.font(14, .bold)).foregroundColor(count > 0 ? SchedStyle.blue : SchedStyle.text)
                .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
            stepper("plus", code, count + 1).disabled(count >= 99)
        }
        .frame(height: 40)
        .background(Capsule().fill(count > 0 ? Color.css(0xe3ecfc) : Color.white.opacity(0.92)))
        .overlay(Capsule().strokeBorder(Color.css(0xdbe3ef)))
    }

    private func stepper(_ icon: String, _ code: String, _ count: Int) -> some View {
        Button { model.dateDraft.shortRoles[code] = count > 0 ? count : nil } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundColor(SchedStyle.blue)
                .frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((icon == "plus" ? "More " : "Fewer ") + code)
    }

    private var delay: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedFieldLabel(text: "Delay notice")
            SchedTextArea(placeholder: "e.g. MU582 delayed to 15:30. Please adjust your arrival.", text: $model.dateDraft.delayNote)
            Text("No positions selected: this is sent as a delay notice. Positions selected: a shortage is posted, with this text added.")
                .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }

    private var otherFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedFieldLabel(text: "Color")
            SchedColorRow(title: model.dateDraft.color.isEmpty ? "No color" : "Date color", hex: $model.dateDraft.color, resetTitle: "None") {
                model.dateDraft.color = ""
            }
            SchedFieldLabel(text: "Daily budget (hours)" + (model.dateDraft.planned.map { " · scheduled " + schedNumber($0) } ?? ""))
            SchedTextField(placeholder: "61", text: $model.dateDraft.budget, keyboard: .decimalPad)
            if model.dateDraft.hasSettings {
                Button { model.saveDate(delete: true) } label: {
                    Text("Delete labels and color").font(SchedStyle.font(14, .semibold)).foregroundColor(.css(0xc0213d)).frame(height: 40)
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .padding(.top, 8)
            }
        }
    }
}

struct SchedCodeDialog: View {
    @ObservedObject var model: ScheduleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Employee code") { if !model.busy { model.dialog = nil } }
            SchedFieldLabel(text: "Employee")
            SchedPersonPicker(people: (model.data?.employees ?? []).map { ($0.id, $0.display) }, selected: model.codeEmployee) { model.setCodeEmployee($0) }
            SchedFieldLabel(text: "Code")
            SchedTextField(placeholder: "No code", text: $model.codeText, limit: 40, plain: true)
            SchedError(text: model.editError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Save code", busy: model.busy) { model.saveCode() }
        }
    }
}

struct SchedSkillsDialog: View {
    @ObservedObject var model: ScheduleModel

    private var people: [(String, String)] {
        (model.config?["employees"]?.list ?? []).map { ($0["id"]?.textOrEmpty ?? "", $0["name"]?.textOrEmpty ?? "") }
    }
    private var shifts: [ReportJSON] { model.config?["shifts"]?.list ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Edit Skill") { if !model.busy { model.dialog = nil } }
            if model.skillsLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading…").font(SchedStyle.font(14)).foregroundColor(SchedStyle.muted)
                }
                .padding(.vertical, 24)
            } else if !model.skillEmployee.isEmpty {
                fields
            }
            SchedError(text: model.editError)
            if !model.editNote.isEmpty {
                Text(model.editNote).font(SchedStyle.font(13, .semibold)).foregroundColor(.css(0x176b42)).padding(.top, 12)
            }
            SchedButtons(secondary: "Close", secondaryAction: { model.dialog = nil }, primary: "Save", busy: model.busy,
                         disabled: model.skillsLoading || model.skillEmployee.isEmpty) { model.saveSkills() }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedFieldLabel(text: "Employee")
            SchedPersonPicker(people: people, selected: model.skillEmployee) { model.setSkillEmployee($0) }
            SchedFieldLabel(text: "Duties this employee can work")
            VStack(spacing: 6) {
                ForEach(shifts.indices, id: \.self) { index in skill(shifts[index]) }
            }
            SchedFieldLabel(text: "Second-account hours per week")
            SchedTextField(placeholder: "0", text: $model.skillHours, keyboard: .decimalPad)
            Text("Total across the employee's other accounts, every week. Enter 0 when none.")
                .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }

    private func skill(_ shift: ReportJSON) -> some View {
        let key = shift["key"]?.textOrEmpty ?? "", on = model.skills.contains(key)
        return Button {
            if on { model.skills.remove(key) } else { model.skills.insert(key) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                    .foregroundColor(on ? SchedStyle.blue : .css(0xa9b5c8))
                SchedChip(assignment: SchedAssignment(code: shift["code"]?.textOrEmpty ?? "", color: shift["color"]?.textOrEmpty ?? ""))
                    .frame(width: 37)
                Text(shift["label"]?.textOrEmpty ?? "").font(SchedStyle.font(14)).foregroundColor(SchedStyle.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .schedInput(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct SchedAnnounceDialog: View {
    @ObservedObject var model: ScheduleModel

    private var ready: Bool {
        ![model.announceTitle, model.announceBody].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedDialogTitle(title: "Announcement") { if !model.busy { model.dialog = nil } }
            SchedFieldLabel(text: "Title")
            SchedTextField(placeholder: "Title", text: $model.announceTitle, limit: 120)
            SchedFieldLabel(text: "Message")
            SchedTextArea(placeholder: "Message to the team", text: $model.announceBody)
            dateFields
            SchedError(text: model.editError)
            SchedButtons(secondary: "Cancel", secondaryAction: { model.dialog = nil }, primary: "Publish", busy: model.busy,
                         disabled: !ready) { model.publishAnnouncement() }
            publishedList
        }
    }

    private var dateFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            SchedFieldLabel(text: "Date")
            SchedDateField(date: $model.announceDate)
            SchedFieldLabel(text: "Visible through")
            SchedDateField(date: $model.announceExpires, minimum: SchedDates.today)
            Text("Until 11:59 PM Los Angeles time on this date.")
                .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted).padding(.top, 6)
        }
    }

    private var publishedList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Published announcements").font(SchedStyle.font(16, .bold)).foregroundColor(SchedStyle.heading).padding(.top, 22)
            if !model.postedNote.isEmpty {
                Text(model.postedNote).font(SchedStyle.font(13)).foregroundColor(SchedStyle.muted)
            }
            ForEach(model.posted) { item in published(item) }
        }
    }

    private func published(_ item: SchedPosted) -> some View {
        let over = (SchedDates.isoDate(item.expiresAt) ?? .distantFuture) <= Date()
        let asking = model.deletingPosted == item.id
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(SchedStyle.font(14, .semibold)).foregroundColor(SchedStyle.text)
                Text((over ? "Expired · " : "Expires · ") + SchedDates.expires(item.expiresAt))
                    .font(SchedStyle.font(12)).foregroundColor(SchedStyle.muted)
            }
            Spacer(minLength: 4)
            Button { model.deletePosted(item) } label: {
                Text(asking ? "Delete now" : "Delete")
                    .font(SchedStyle.font(13, .semibold))
                    .foregroundColor(asking ? .white : .css(0xc0213d))
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(asking ? Color.css(0xd8203d) : Color.css(0xfdecef)))
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
        }
        .padding(.vertical, 8)
        .schedInput()
    }
}
