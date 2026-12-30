import SwiftUI
import UIKit

// MARK: - Native Baggage
//
// Baggage only adds bags: Inbound and No Tag, in a row at the top. Outbound and Departure Rush Bag are
// in Bag Room (NativeBagRoomForms.swift).
// Looking a bag up, updating and exchanging it are in LBS. A tag that is already known opens its
// case there (cbs.html?bag=…, LBSModel.openBag).
// Calls: GET /test-baggage/:tag and POST /test-baggage, with the bodies of the website's baggage.js.
// The look is the dark glass of the Report page.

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
func bagNormalize(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().components(separatedBy: .whitespacesAndNewlines).joined()
}

/// isValidTestBagTag.
func bagValid(_ value: String) -> Bool {
    bagNormalize(value).range(of: #"^[A-Z0-9]{2}\d{6}$"#, options: .regularExpression) != nil
}

/// encodeURIComponent.
func bagEncode(_ value: String) -> String {
    var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    allowed.insert(charactersIn: "-_.!~*'()")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

/// ymdFromDate.
func bagToday() -> String {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

private func bagText(_ value: ReportJSON?) -> String {
    guard let value = value, value.truthy else { return "" }
    return value.text
}

/// reviewerDisplayName(auth.currentUser.email): the email of the signed-in user before "@".
func bagUserName() async -> String {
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

/// apiJson.
func bagApi(_ path: String, body: [String: Any]? = nil) async throws -> ReportJSON {
    let response = try await NativeAPI.request(path, method: body == nil ? "GET" : "POST", json: body)
    let parsed = ReportJSONParser.parse(response.body)
    guard response.ok else {
        let detail = parsed?["error"].flatMap { $0.truthy ? ": " + $0.text : nil } ?? ""
        throw NativeAPI.Failure.message("HTTP \(response.status) \(detail)")
    }
    guard let value = parsed else { throw NativeAPI.Failure.message("API returned non-JSON from \(NativeAPI.host).") }
    return value
}

func bagExists(_ tag: String) async throws -> Bool {
    try await bagApi("/test-baggage/\(bagEncode(tag))")["found"]?.truthy == true
}

@MainActor
func bagMessage(_ error: Error, _ fallback: String) -> String {
    if case NativeAPI.Failure.signedOut = error { WebNavigator.shared.nativeSignedOutLocally() }
    let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    return text.isEmpty ? fallback : text
}

// MARK: - Model

private struct BagEntry {
    var flight: String
    var date: String
    var bagType = "Passenger bag"
    var location = ""
    var bagTag = ""
    var noTag = false
    var color = ""
    var type = ""
    var descriptors = ""
}

@MainActor
private final class BaggageModel: ObservableObject {
    /// The part of the page chosen at the top.
    enum Section: Hashable { case inbound, noTag }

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
    @Published var checking = false
    @Published var formStatus = ""
    @Published var submitting = false
    @Published var accountName = "Account"
    @Published var accountAvatar: String?
    @Published var profileAllowed = false

    private var started = false
    /// What was filled in in the other parts of the page.
    private var drafts: [Section: BagEntry] = [:]
    private var lookup: Task<Void, Never>?

    func start() {
        guard !started else { return }
        started = true
        Task { await loadProfile() }
    }

    private func loadProfile() async {
        do {
            let response = try await NativeAPI.request("/profile-api")
            guard response.ok, let result = ReportJSONParser.parse(response.body), let profile = result["profile"] ?? result["account"], case .object = profile else { return }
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

    // MARK: Parts of the page

    private static func newEntry(_ section: Section) -> BagEntry {
        BagEntry(flight: "MU583", date: bagToday(), location: "Office", noTag: section == .noTag)
    }

    func open(_ next: Section) {
        guard !submitting, next != section else { return }
        lookup?.cancel()
        checking = false
        if saved == nil { drafts[section] = entry }
        saved = nil
        formStatus = ""
        section = next
        entry = drafts[next] ?? Self.newEntry(next)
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

    func setTag(_ value: String) {
        guard entry.bagTag != value else { return }
        entry.bagTag = value
        formStatus = ""
        lookup?.cancel()
        checking = false
        guard bagValid(value) else { return }
        checking = true
        lookup = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            // Without an answer the tag is looked up again on Submit.
            let known = (try? await bagExists(value)) ?? false
            guard !Task.isCancelled else { return }
            checking = false
            if known, !submitting { openInLBS(value) }
        }
    }

    /// Its case in LBS.
    func openInLBS(_ tag: String) {
        WebNavigator.shared.load(path: "/cbs.html?bag=\(bagEncode(tag))")
    }

    // MARK: Create (renderTestAddForm)

    /// The form's required / pattern checks (the browser's constraint validation).
    private var problem: String? {
        if !entry.noTag {
            if entry.bagTag.trimmingCharacters(in: .whitespaces).isEmpty { return "Please fill out the bag tag number." }
            if !bagValid(entry.bagTag) { return "Use MU123456, B6123456, or 3U515289 format" }
        }
        if entry.date.isEmpty { return "Please fill out the date." }
        if entry.location.trimmingCharacters(in: .whitespaces).isEmpty { return "Please fill out the current location." }
        return nil
    }

    func submitCreate() {
        guard !submitting else { return }
        if let problem = problem { formStatus = problem; return }
        lookup?.cancel()
        checking = false
        submitting = true
        formStatus = "Saving..."
        let bag = entry
        Task {
            defer { submitting = false }
            do {
                let user = await bagUserName()
                let tag = bagNormalize(bag.bagTag)
                if !bag.noTag, try await bagExists(tag) {
                    formStatus = ""
                    openInLBS(tag)
                    return
                }
                var payload: [String: Any] = [
                    "direction": "inbound",
                    "noTag": bag.noTag,
                    "bagTag": bag.noTag ? "No Tag" : tag,
                    "flight": bag.flight,
                    "date": bag.date,
                    "bagType": bag.bagType,
                    "location": bag.location,
                    "status": "Bag location update",
                    "comment": "",
                    "rushTagNumber": "",
                    "rushToWhere": "",
                    "akeNumber": "",
                    "worldTracerFileNumber": "",
                    "submittedBy": user,
                ]
                if bag.noTag {
                    payload["bagIdentification"] = ["color": bag.color, "type": bag.type, "descriptors": bag.descriptors]
                }
                _ = try await bagApi("/test-baggage", body: payload)
                formStatus = ""
                drafts[section] = nil
                saved = bag.noTag ? Saved(title: "No Tag", text: "Saved to CBS On Hand.") : Saved(title: tag, text: "Saved 1 bag to LBS.", tag: tag)
            } catch {
                formStatus = bagMessage(error, "Save failed.")
            }
        }
    }
}

// MARK: - Look

private enum BagStyle {
    static let muted = Color.css(0xabb9e2)
    static let label = Color.css(0xbccaf0)
    static let white = Color.css(0xeff5ff)

    /// mufc-svc inputs and selects inside the card.
    static func inputBox(radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(Color.css(0x050c33, bagAlpha(0x99)))
            .overlay(shape.strokeBorder(Color.css(0xa9c2ff, bagAlpha(0x33)), lineWidth: 1))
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
                .background(shape.fill(Color.css(0x1c2c62)))
                .overlay(shape.strokeBorder(Color.css(0x7a95de, bagAlpha(0x66)), lineWidth: 1))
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
    @State private var picker: BagPicker?
    @State private var typeTab = "zipped"

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                header
                ChannelRow(channels: channels, theme: .dark)
                page
            }
            if let picker = picker { pickerSheet(picker) }
        }
        .background(IndigoBackdrop().ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onAppear { model.start() }
        .onDisappear { if picker != nil { nav.setPageHidesTabs(false) } }
    }

    private var channels: [Channel] {
        func part(_ title: String, _ symbol: String, _ color: UInt32, _ section: BaggageModel.Section) -> Channel {
            Channel(title: title, symbol: symbol, color: color, selected: model.section == section, shortTitle: title) { model.open(section) }
        }
        return [
            part("Inbound", "airplane.arrival", 0x1f8fb8, .inbound), part("No Tag", "tag.slash.fill", 0x7a5af0, .noTag)
        ]
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                intro
                if let saved = model.saved { savedCard(saved) } else { addCard }
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            // The end of a form, with its button, scrolls clear of the tab bar.
            .padding(.bottom, Self.tabBar + 20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: The form's button, the last thing in its card

    /// The height that the tab bar and its Scan button cover.
    private static let tabBar: CGFloat = 104

    private var submitButton: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            if !model.formStatus.isEmpty {
                Text(model.formStatus)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(BagStyle.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { model.submitCreate() } label: {
                HStack(spacing: 8) {
                    if model.submitting { ProgressView().tint(IndigoButtonGlass.ink) }
                    Text("Submit").font(.system(size: 17, weight: .bold))
                }
                .foregroundColor(IndigoButtonGlass.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(IndigoButtonGlass(radius: 16))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .disabled(model.submitting)
            .opacity(model.submitting ? 0.55 : 1)
        }
        .padding(.top, 18)
    }

    // MARK: Header (same as the native Report page)

    private var header: some View {
        HStack(spacing: 14) {
            Button { nav.load(path: "/flights.html") } label: {
                Text("MUFC")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(5.5)
                    .foregroundColor(.css(0xf6f8ff))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Flights")
            Spacer(minLength: 0)
            // The app's one account menu (Flights' light list), as on every other page.
            AccountMenu(nav: nav) {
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
        }
        .padding(.horizontal, 19)
        .padding(.vertical, 12)
        .frame(minHeight: 60)
        .overlay(Rectangle().fill(Color.white.opacity(bagAlpha(0x1f))).frame(height: 1), alignment: .bottom)
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(Color.css(0x2a3f85))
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
        .overlay(Circle().strokeBorder(Color.css(0x9db6f2), lineWidth: 1))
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

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(bagArial(11, bold: true))
            .tracking(1)
            .foregroundColor(BagStyle.label)
    }

    // MARK: .test-report-card

    private func reportCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HomeGlass(radius: 22))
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
                        .foregroundColor(.css(0xa9c2ff))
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
                    .foregroundColor(.css(0xa9c2ff))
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
        let noTag = model.section == .noTag
        return reportCard {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    field("Flight") { select(model.entry.flight, options: ["MU583", "MU577"]) { model.entry.flight = $0 } }
                    field("Bag tag number") {
                        if noTag { input(text: .constant("No Tag"), readOnly: true) } else { bagTagInput }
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
                submitButton
            }
        }
    }

    /// Looked up as soon as it is complete: a bag that is already there opens in LBS.
    private var bagTagInput: some View {
        input("MU123456", text: Binding(get: { model.entry.bagTag }, set: { model.setTag(String(bagNormalize($0).prefix(8))) }), characters: true)
            .overlay(alignment: .trailing) {
                if model.checking { ProgressView().tint(.white).padding(.trailing, 13) }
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
                    .background(shape.fill(Color.css(0x1c2c62)))
                    .overlay(shape.strokeBorder(Color.css(0x7a95de, bagAlpha(0x66)), lineWidth: 1))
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
        return ZStack {
            Color.css(0x01062a, 0.55)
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
                                .foregroundColor(.css(0xc9d6ff))
                                .frame(width: 42, height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0x2a3c7c)))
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
                            .foregroundColor(.css(0xeaf0ff))
                        ForEach([("material", "Material"), ("basic", "Basic"), ("external", "External")], id: \.0) { group in
                            Text(group.1)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.css(0xeaf0ff))
                                .padding(.top, 18)
                                .padding(.bottom, 12)
                            grid(BaggageGuide.descriptors.filter { $0.group == group.0 }, photoKind: "descriptor", kind: kind, selected: selected)
                        }
                        Button { closePicker() } label: {
                            Text("Done")
                                .font(.system(size: 16))
                                .foregroundColor(IndigoButtonGlass.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(IndigoButtonGlass(radius: 12))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 16)
                    }
                }
                .padding(16)
            }
            .frame(maxHeight: UIScreen.main.bounds.height * 0.85)
            .fixedSize(horizontal: false, vertical: true)
            .background(HomeGlass(radius: 24))
            .shadow(color: .css(0x000318, bagAlpha(0x40)), radius: 32, y: 20)
            .padding(.horizontal, 14)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
    }

    private func tabButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(active ? .white : .css(0xeaf0ff))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .background(Group {
                    if active { shape.fill(LinearGradient(colors: [.css(0x5f88f4), .css(0x3a5cdc)], startPoint: .leading, endPoint: .trailing)) }
                    else { shape.fill(Color.css(0x1c2c62)) }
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
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white))
                        Text(item.short)
                            .font(.system(size: 16, weight: .bold))
                        Text(item.en)
                            .font(.system(size: 11))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.css(0xeaf0ff))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(shape.fill(on ? Color.css(0x2b4391) : Color.css(0x152152)))
                    .overlay(shape.strokeBorder(on ? Color.css(0x8fb4ff) : Color.css(0x4a62ad), lineWidth: on ? 2 : 1))
                    .shadow(color: .css(0x000318, bagAlpha(0x10)), radius: 4, y: 3)
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
