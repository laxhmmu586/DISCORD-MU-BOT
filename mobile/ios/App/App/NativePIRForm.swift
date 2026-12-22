import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import WebKit
import UIKit.UIGestureRecognizerSubclass

// Native PIR form (/pir-form.html, Property Irregularity Report): the six steps of the web
// page with the app's look of it at phone width (aviation-pir styles plus AppStyle's mufc-form
// overrides: no header, dark navy primary buttons). Same checks and the same POST /cbs-cases
// body as the page's script (no sign-in, like the website). Damaged (DPR) reports still use the
// small web frame (/pir-damage.html) for the 3D damage marking, the same model as the website.

// MARK: - Data (baggage-guide.js)

struct PIROption: Hashable {
    let code: String
    let en: String
    let zh: String
    let group: String
    init(_ code: String, _ en: String, _ zh: String, _ group: String) {
        self.code = code; self.en = en; self.zh = zh; self.group = group
    }
    var short: String { code.components(separatedBy: "-").first ?? code }
    func label(_ english: Bool) -> String { english ? en : zh }
}

enum PIRData {
    static let colors: [PIROption] = [
        PIROption("WT", "White / clear", "白色／透明", ""),
        PIROption("BK", "Black", "黑色", ""),
        PIROption("GY", "Grey", "灰色", ""),
        PIROption("BU", "Blue", "蓝色", ""),
        PIROption("RD", "Red", "红色", ""),
        PIROption("YW", "Yellow", "黄色", ""),
        PIROption("BE", "Beige", "米色", ""),
        PIROption("BN", "Brown", "棕色", ""),
        PIROption("GN", "Green", "绿色", ""),
        PIROption("MC", "Multi-coloured", "多色", ""),
        PIROption("PU", "Purple", "紫色", ""),
        PIROption("PR", "Pattern", "图案", ""),
    ]
    static let types: [PIROption] = [
        PIROption("01", "Horizontal hard shell", "横式硬壳箱", "unzipped"),
        PIROption("02", "Upright design", "直立式行李箱", "unzipped"),
        PIROption("03", "Horizontal non-expandable suitcase", "横式不可扩展箱", "unzipped"),
        PIROption("05", "Horizontal expandable suitcase", "横式可扩展箱", "unzipped"),
        PIROption("06", "Briefcase", "公文包", "unzipped"),
        PIROption("07", "Document case", "文件箱", "unzipped"),
        PIROption("08", "Military-style bag", "军用式行李袋", "unzipped"),
        PIROption("09", "Plastic / laundry bag", "塑料袋／洗衣袋", "unzipped"),
        PIROption("10", "Box", "箱盒", "unzipped"),
        PIROption("12", "Storage container", "储物箱", "unzipped"),
        PIROption("20", "Garment / suit carrier", "西装袋／衣物袋", "zipped"),
        PIROption("22", "Soft upright bag", "软质直立箱", "zipped"),
        PIROption("22D", "Hard/soft upright bag", "软硬结合直立箱", "zipped"),
        PIROption("22R", "Hard upright bag", "硬质直立箱", "zipped"),
        PIROption("23", "Horizontal suitcase", "横式行李箱", "zipped"),
        PIROption("25", "Duffel / sport bag", "旅行袋／运动包", "zipped"),
        PIROption("26", "Laptop / overnight bag", "电脑包／过夜包", "zipped"),
        PIROption("27", "Expandable upright bag", "可扩展直立包", "zipped"),
        PIROption("28", "Matted woven bag", "编织袋", "zipped"),
        PIROption("29", "Backpack / rucksack", "背包", "zipped"),
        PIROption("50", "Hat box", "帽盒", "other"),
        PIROption("51", "Courier bag / package", "快递袋／包裹", "other"),
        PIROption("52", "Trunk / display case", "旅行箱／展示箱", "other"),
        PIROption("53", "Art portfolio", "艺术作品袋", "other"),
        PIROption("54", "Tube", "长筒", "other"),
        PIROption("55", "Duty-free articles", "免税品", "other"),
        PIROption("56", "Cosmetic case", "化妆箱", "other"),
        PIROption("57", "Pet container", "宠物箱", "other"),
        PIROption("58", "Ice chest / cooler", "冰箱／冷藏箱", "other"),
        PIROption("59", "Tool box", "工具箱", "other"),
        PIROption("60", "Fishing rods", "钓鱼竿", "other"),
        PIROption("61", "Firearm case", "枪械箱", "other"),
        PIROption("62", "Golf bag", "高尔夫球袋", "other"),
        PIROption("63", "Bicycle", "自行车", "other"),
        PIROption("64", "Sleeping bag / tent", "睡袋／帐篷", "other"),
        PIROption("65", "Surf equipment", "冲浪设备", "other"),
        PIROption("66", "Skis / ski poles", "滑雪板／滑雪杖", "other"),
        PIROption("67", "Snowboard / sled", "滑雪板／雪橇", "other"),
        PIROption("68", "Ski boots", "滑雪靴", "other"),
        PIROption("69", "Sporting equipment", "运动器材", "other"),
        PIROption("71", "Child car seat", "儿童汽车座椅", "other"),
        PIROption("72", "Child equipment", "儿童用品", "other"),
        PIROption("73", "Baby carriage", "婴儿车", "other"),
        PIROption("74", "Umbrella stroller", "伞车", "other"),
        PIROption("75", "Wheeled sporting item", "带轮运动用品", "other"),
        PIROption("81", "Audio / video equipment", "影音设备", "other"),
        PIROption("82", "Computer equipment", "电脑设备", "other"),
        PIROption("83", "Electrical appliance", "电器", "other"),
        PIROption("85", "Musical instrument", "乐器", "other"),
        PIROption("89", "Folding chair", "折叠椅", "other"),
        PIROption("90", "Baggage trolley", "行李手推车", "other"),
        PIROption("92", "Security-removed item", "安检取下物品", "other"),
        PIROption("93", "Shopping bag", "购物袋", "other"),
        PIROption("94", "Wheelchair", "轮椅", "other"),
        PIROption("95", "Orthopaedic device", "矫形器具", "other"),
        PIROption("96", "Bedding bag", "寝具袋", "other"),
        PIROption("97", "Dive equipment", "潜水设备", "other"),
        PIROption("98", "Umbrella", "雨伞", "other"),
        PIROption("99", "Article not shown", "未列物品", "other"),
    ]
    static let descriptors: [PIROption] = [
        PIROption("D", "Dual soft / hard", "软硬混合", "material"),
        PIROption("L", "Leather", "皮革", "material"),
        PIROption("M", "Metal", "金属", "material"),
        PIROption("R", "Rigid / hard", "硬质", "material"),
        PIROption("T", "Tweed / fabric", "粗花呢／布料", "material"),
        PIROption("X-M", "No material element", "无材质特征", "material"),
        PIROption("B", "Single item in a box", "单件箱盒", "basic"),
        PIROption("K", "Cabin size", "登机尺寸", "basic"),
        PIROption("C", "Combination lock", "密码锁", "external"),
        PIROption("H", "Retractable handles", "伸缩手柄", "external"),
        PIROption("S", "Straps to close / secure", "固定带", "external"),
        PIROption("W", "Wheels / rollers", "轮子", "external"),
        PIROption("X-E", "No external element", "无外部特征", "external"),
    ]

    static let methods: [(String, String, String)] = [
        ("permanent", "Delivery to a permanent address", "寄件，提供永久地址"),
        ("temporary", "Delivery to a temporary address", "寄件，提供临时地址"),
        ("pickup", "Airport Self-Pickup", "取件：自行来机场取"),
    ]
    static let hints: [String: (String, String)] = [
        "permanent": ("Please provide an address where you can receive your baggage.", "请填写可以接收行李的地址。"),
        "temporary": ("We will contact you by email to confirm the delivery arrangements before shipping.", "邮寄前我们会通过邮件与您沟通确认配送安排。"),
        "pickup": ("We will notify you by email when your baggage is available for collection at the airport.", "行李可取件时，我们会发送邮件通知您来机场自行领取。"),
    ]
    static let notice = ("Please note: Once the baggage is handed over for delivery, it will be handled by a third-party delivery service. Due to delivery arrangements and actual operating conditions, we are unable to provide or confirm a specific delivery time.",
                         "请注意：行李交付配送后，由第三方配送服务负责后续运输。由于配送安排及实际情况，我们无法提供或确认具体送达时间。")
}

// MARK: - Look

private enum PIRStyle {
    static let ink = Color.css(0x102e61)
    static let label = Color.css(0x1e4679)
    static let field = Color.css(0x173c6e)
    static let fieldFill = Color.css(0xf5f9ff)
    static let fieldLine = Color.css(0xd8e7fa)
    static let muted = Color.css(0x49658c)
    static let intro = Color.css(0x5f7c9f)
    static let blue = Color.css(0x0879f9)
    static let bagBlue = Color.css(0x1372d9)
    static let link = Color.css(0x0756d6)
    static let secondaryText = Color.css(0x064fca)
    static let red = Color.css(0xd92d20)
    static let error = Color.css(0xb42318)
    static let rule = Color.css(0xe0ebf8)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

private struct PIRBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(stops: [.init(color: .css(0xdcecff), location: 0), .init(color: .css(0xf6faff), location: 0.46),
                                                      .init(color: .css(0xe1efff), location: 1)]),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            EllipticalGradient(colors: [.white, .white.opacity(0)], center: UnitPoint(x: 0.1, y: 0.08), startRadiusFraction: 0, endRadiusFraction: 0.46)
            EllipticalGradient(colors: [.css(0xc4dfff, 0.5), .css(0xc4dfff, 0)], center: UnitPoint(x: 0.92, y: 0.72), startRadiusFraction: 0, endRadiusFraction: 0.52)
        }
    }
}

/// Primary (the app's navy .mufc-primary) and secondary (white glass) buttons.
private struct PIRButtonStyle: ButtonStyle {
    var primary = true
    var size: CGFloat = 14
    var hPad: CGFloat = 18
    var vPad: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, primary: primary, size: size, hPad: hPad, vPad: vPad)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        let size: CGFloat
        let hPad: CGFloat
        let vPad: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            configuration.label
                .font(PIRStyle.font(size, .bold))
                .foregroundColor(primary ? .white : PIRStyle.secondaryText)
                .padding(.horizontal, hPad)
                .padding(.vertical, vPad)
                .background(
                    Group {
                        if primary {
                            shape.fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)], startPoint: .top, endPoint: .bottom))
                                .shadow(color: .css(0x3d9bff, 0.35), radius: 8)
                        } else {
                            shape.fill(Color.white.opacity(0.7))
                        }
                    }
                )
                .overlay(shape.strokeBorder(primary ? Color.css(0x6fc0ff) : Color.white, lineWidth: primary ? 1.5 : 1))
                .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.55)
        }
    }
}

private struct PIRFieldBox: ViewModifier {
    var minHeight: CGFloat = 50
    var invalid = false
    func body(content: Content) -> some View {
        content
            .font(PIRStyle.font(16, .medium))
            .foregroundColor(PIRStyle.field)
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(PIRStyle.fieldFill))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(invalid ? PIRStyle.error : PIRStyle.fieldLine))
    }
}

// MARK: - Model

struct PIRFile: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let data: Data
    let image: UIImage?
}

final class PIRBag: ObservableObject, Identifiable {
    let id: Int
    @Published var tag = ""
    @Published var color = ""
    @Published var type = ""
    @Published var descriptors: [String] = []
    @Published var description = ""
    @Published var otherFeatures = ""
    @Published var contents: [PIRContent] = [PIRContent()]
    init(id: Int) { self.id = id }
}

struct PIRContent: Identifiable {
    let id = UUID()
    var category = ""
    var description = ""
}

/// One attachment slot of the page (data-attachment-type, per bag or not).
struct PIRSlot: Hashable {
    let type: String
    let bag: Int?
    var key: String { bag.map { "\(type):\($0)" } ?? type }
}

@MainActor
final class PIRModel: ObservableObject {
    @Published var english = false
    @Published var caseType = "AHL"
    @Published var step = 0
    @Published var bags: [PIRBag] = []
    @Published var passengerName = ""
    @Published var email = ""
    @Published var phone = ""
    @Published var delivery = ""
    @Published var permanentAddress = ""
    @Published var temporaryAddress = ""
    @Published var validUntil: Date?
    @Published var additional = ""
    @Published var issueDate = Date()
    @Published var files: [String: [PIRFile]] = [:]
    @Published var stepError = ""
    @Published var invalidField: String?
    @Published var status = ""
    @Published var statusError = false
    @Published var submitting = false
    @Published var saved = false
    @Published var deliveryStatus = ""
    @Published var signature: [[CGPoint]] = []
    @Published var scrollToken = 0
    @Published var dprAddress = ""
    /// DPR: bags with a damage entry (in the order they were added) and the one being marked.
    @Published var damageBags: [Int] = []
    @Published var activeDamage: Int?
    @Published var damageHeight: CGFloat = 555
    @Published var collecting = false
    private(set) var damageResult: (bags: [[String: Any]], areas: [String])?
    lazy var damageWeb = PIRDamageWeb(model: self)

    private var bagCounter = 0
    private var started = false

    let lastStep = 5

    func start(query: [String: String]) {
        guard !started else { return }
        started = true
        english = query["lang"] == "en"
        let type = (query["type"] ?? "").uppercased()
        if type == "AHL" || type == "DPR" { caseType = type }
        addBag()
    }

    func t(_ en: String, _ zh: String) -> String { english ? en : zh }

    var stepNames: [String] {
        [t("Bag tags", "行李牌"), t("Passenger", "旅客"), t("Baggage", "行李"),
         caseType == "AHL" ? t("Delivery", "配送") : t("Damage", "破损"), t("More", "补充"), t("Sign", "签字")]
    }

    // MARK: Bags

    func addBag() {
        guard bags.count < 10 else { return }
        bagCounter += 1
        bags.append(PIRBag(id: bagCounter))
    }

    func removeBag(_ bag: PIRBag) {
        guard bags.count > 1 else { return }
        for type in ["bagTag", "damagePhoto", "tagOnBag", "bagExtra1", "bagExtra2"] { files[PIRSlot(type: type, bag: bag.id).key] = nil }
        bags.removeAll { $0.id == bag.id }
        if damageBags.contains(bag.id) {
            damageBags.removeAll { $0 == bag.id }
            damageWeb.run("pirDamage.remove('\(bag.id)')")
            if activeDamage == bag.id {
                activeDamage = nil
                if let first = damageBags.first { openDamage(first) }
            }
        }
    }

    // MARK: Damage (DPR)

    func openDamage(_ id: Int) {
        if !damageBags.contains(id) { damageBags.append(id) }
        activeDamage = id
        stepError = ""
        damageWeb.run("pirDamage.open('\(id)')")
    }

    func addDamagedBag() {
        if let next = bags.first(where: { !damageBags.contains($0.id) }) { openDamage(next.id) }
    }

    func removeDamageEntry() {
        guard damageBags.count > 1, let id = activeDamage else { return }
        damageBags.removeAll { $0 == id }
        damageWeb.run("pirDamage.remove('\(id)')")
        activeDamage = nil
        if let first = damageBags.first { openDamage(first) }
    }

    /// Reads every damaged bag's marks and six-face picture from the frame (while it is on screen).
    func collectDamage() async -> Bool {
        collecting = true
        defer { collecting = false }
        let list = bags.map { ["id": String($0.id), "tag": $0.tag.trimmingCharacters(in: .whitespaces).uppercased()] }
        guard let data = try? JSONSerialization.data(withJSONObject: list), let json = String(data: data, encoding: .utf8) else { return false }
        do {
            let text = try await damageWeb.evaluate("pirDamage.collect(\(json))")
            guard let object = text.data(using: .utf8).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else {
                throw PIRFailure(t("Damage image unavailable. Please reopen the damage step and try again.", "无法生成破损图片，请重新打开破损步骤后再试。"))
            }
            damageResult = ((object["bags"] as? [[String: Any]]) ?? [], (object["areas"] as? [String]) ?? [])
            return true
        } catch {
            stepError = error.localizedDescription
            return false
        }
    }

    // MARK: Attachments

    var totalFiles: Int { files.values.reduce(0) { $0 + $1.count } }

    func add(_ new: [PIRFile], to slot: PIRSlot, max: Int) {
        guard !new.isEmpty else { return }
        if let large = new.first(where: { $0.data.count > Self.limit($0) }) {
            stepError = sizeError(large) + t(" Please choose a smaller file.", "请选择较小的文件。")
            return
        }
        let next = Array(((files[slot.key] ?? []) + new).prefix(max))
        let others = totalFiles - (files[slot.key]?.count ?? 0)
        if others + next.count > 6 {
            stepError = t("Maximum 6 attachments in total, including bag tags, boarding pass and all photos. Remove a file before adding another.",
                          "所有附件合计最多6个，包含行李牌、登机牌及所有照片。请先删除一个附件。")
            return
        }
        stepError = ""
        files[slot.key] = next
    }

    func remove(_ file: PIRFile, from slot: PIRSlot) {
        files[slot.key]?.removeAll { $0.id == file.id }
    }

    nonisolated static func limit(_ file: PIRFile) -> Int { file.type.hasPrefix("image/") ? 30 * 1024 * 1024 : 3 * 1024 * 1024 }

    func sizeError(_ file: PIRFile) -> String {
        file.type.hasPrefix("image/") ? t("Each photo must be 30 MB or smaller.", "每张照片最多30 MB。")
            : t("Each non-photo file must be 3 MB or smaller.", "照片以外的文件每个最多3 MB。")
    }

    /// Photo slots that are required: the boarding pass, each bag tag receipt, and on DPR the
    /// damage photo and tag-on-bag photo of each bag.
    func required(_ type: String) -> Bool {
        type == "boardingPass" || type == "bagTag" || (caseType == "DPR" && (type == "damagePhoto" || type == "tagOnBag"))
    }

    // MARK: Steps

    private func tags() -> [String] { bags.map { $0.tag.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty } }

    /// validateStep in the page.
    func validate(_ step: Int) -> (String, String?)? {
        if step == 1, (files["boardingPass"] ?? []).isEmpty { return (t("Upload your boarding pass.", "请上传登机牌。"), nil) }
        if step == 0 || step == 2 {
            for bag in bags {
                bag.tag = bag.tag.uppercased().replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
                if bag.tag.isEmpty { return (t("Enter the tag number for every bag.", "请填写每件行李的行李牌号码。"), "tag\(bag.id)") }
                for type in ["bagTag", "damagePhoto", "tagOnBag"] where required(type) {
                    if (files[PIRSlot(type: type, bag: bag.id).key] ?? []).isEmpty {
                        return (t("Upload the receipt and required baggage photos for each bag.", "请上传每件行李的收据和必填照片。"), nil)
                    }
                }
                if step == 2, bag.color.isEmpty || bag.type.isEmpty { return (t("Select a color and type for every bag.", "请为每件行李选择颜色和种类。"), nil) }
            }
            let list = tags()
            if Set(list).count != list.count { return (t("Each bag must have a different tag number.", "每件行李的行李牌号码不能重复。"), nil) }
        }
        let missing = t("Please complete the required fields.", "请填写必填项目。")
        if step == 1 {
            if passengerName.trimmingCharacters(in: .whitespaces).isEmpty { return (missing, "name") }
            if !Self.validEmail(email) { return (missing, "email") }
            if phone.trimmingCharacters(in: .whitespaces).isEmpty { return (missing, "phone") }
        }
        if step == 3, caseType == "DPR", activeDamage == nil {
            return (t("Select the damaged bag tag number.", "请选择损坏的行李牌号码。"), "damage")
        }
        if step == 3, caseType == "AHL" {
            if delivery.isEmpty { return (missing, "delivery") }
            if delivery == "permanent", permanentAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (missing, "permanent") }
            if delivery == "temporary", temporaryAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (missing, "temporary") }
        }
        return nil
    }

    static func validEmail(_ text: String) -> Bool {
        text.range(of: "^[^\\s@]+@[^\\s@]+$", options: .regularExpression) != nil
    }

    func next() {
        if let error = validate(step) {
            stepError = error.0
            invalidField = error.1
            return
        }
        if step == 3, caseType == "DPR" {
            guard !collecting else { return }
            Task { if await collectDamage() { go(min(lastStep, step + 1)) } }
            return
        }
        go(min(lastStep, step + 1))
    }

    func go(_ target: Int) {
        step = max(0, min(lastStep, target))
        stepError = ""
        invalidField = nil
        scrollToken += 1
    }

    func clearField(_ name: String) {
        if invalidField == name { invalidField = nil }
        stepError = ""
    }

    func reset() {
        bags = []
        bagCounter = 0
        addBag()
        passengerName = ""; email = ""; phone = ""
        delivery = ""; permanentAddress = ""; temporaryAddress = ""; validUntil = nil
        additional = ""; issueDate = Date(); files = [:]; signature = []
        dprAddress = ""
        for id in damageBags { damageWeb.run("pirDamage.remove('\(id)')") }
        damageBags = []; activeDamage = nil; damageResult = nil
        status = ""; statusError = false
        go(0)
    }

    // MARK: Submit

    func submit() async {
        guard !submitting, !saved else { return }
        if step < lastStep { next(); return }
        for index in 0...lastStep {
            if let error = validate(index) {
                go(index)
                stepError = error.0
                invalidField = error.1
                return
            }
        }
        statusError = false
        status = t("Submitting...", "提交中...")
        if signature.isEmpty {
            statusError = true
            status = t("Passenger signature is required.", "请旅客签字。")
            return
        }
        submitting = true
        defer { submitting = false }
        do {
            let body = try await payload()
            let response = try await NativeAPI.request("/cbs-cases", method: "POST", json: body, auth: await NativeAuth.shared.isReviewAccount())
            if response.status == 413 {
                throw PIRFailure(t("Upload failed: attachments are too large. Please use smaller files and try again. Your report was not saved.",
                                   "上传失败：附件过大，请缩小文件后重试。报告尚未保存。"))
            }
            guard let data = response.json as? [String: Any] else {
                throw PIRFailure(t("The server did not confirm submission. Please contact staff before submitting again.",
                                   "服务器未确认提交结果，请联系工作人员核对后再重试。"))
            }
            if !response.ok { throw PIRFailure(data["error"] as? String ?? t("Submission failed. Please try again.", "提交失败，请重试。")) }
            let record = data["record"] as? [String: Any]
            let row = (record?["rowNumber"] as? NSNumber)?.intValue ?? 0
            guard (data["created"] as? Bool) == true, row >= 2 else {
                throw PIRFailure(t("The server did not confirm that your report was saved. Please contact staff before submitting again.",
                                   "服务器未确认报告已保存，请联系工作人员核对后再重试。"))
            }
            saved = true
            let emailError = data["emailError"] as? String ?? ""
            let discordError = data["discordError"] as? String ?? ""
            if !emailError.isEmpty || !discordError.isEmpty {
                throw PIRFailure(t("Your report is saved, but notification or attachment delivery failed. Please contact staff. Do not submit again.",
                                   "报告已保存，但通知或附件发送失败。请联系工作人员，请勿重复提交。"))
            }
            let pending = (data["deliveryPending"] as? Bool) == true
            statusError = false
            status = pending ? t("Created. Attachments are still being delivered.", "提交成功，附件仍在发送中。")
                : t("Created, email sent, and attachments posted to Discord", "提交成功，邮件及附件已发送。")
            deliveryStatus = pending ? t("Your report is saved. Notifications are being delivered.", "报告已保存，通知正在发送中。") : ""
            scrollToken += 1
        } catch {
            statusError = true
            let message = error.localizedDescription
            status = message.range(of: "failed to fetch|load failed|network request failed|offline|timed out", options: [.regularExpression, .caseInsensitive]) != nil
                ? t("Submit failed. Please check the network or try smaller attachment files.", "提交失败。请检查网络，或尝试上传较小的附件文件。")
                : message
        }
    }

    /// The page's payload: the form fields, then caseType, bag identifications, contents,
    /// signature (JPEG data URL of the 560×180 pad) and attachments.
    private func payload() async throws -> [String: Any] {
        struct Ident {
            let number: Int, tag: String, color: String, type: String, descriptors: String, description: String, otherFeatures: String
            let rows: [[String: String]]
        }
        var idents: [Ident] = []
        for (index, bag) in bags.enumerated() {
            var rows: [[String: String]] = []
            for row in bag.contents {
                let category = row.category.trimmingCharacters(in: .whitespaces)
                let text = row.description.trimmingCharacters(in: .whitespaces)
                if !category.isEmpty || !text.isEmpty { rows.append(["category": category, "description": text]) }
            }
            idents.append(Ident(number: index + 1, tag: bag.tag.trimmingCharacters(in: .whitespaces).uppercased(), color: bag.color, type: bag.type,
                                descriptors: bag.descriptors.joined(separator: ","),
                                description: bag.description.trimmingCharacters(in: .whitespacesAndNewlines),
                                otherFeatures: bag.otherFeatures.trimmingCharacters(in: .whitespacesAndNewlines), rows: rows))
        }
        var body: [String: Any] = ["caseType": caseType, "passengerName": passengerName, "email": email, "phone": phone,
                                   "additionalInformation": additional, "issueDate": Self.isoDate(issueDate)]
        for bag in bags { body["ahlBagTag\(bag.id)"] = bag.tag }
        if let last = bags.last?.contents.last {
            body["contentCategory"] = last.category
            body["contentDescription"] = last.description
        }
        if caseType == "AHL" {
            body["deliveryPreference"] = delivery
            if delivery == "permanent" { body["permanentAddress"] = permanentAddress }
            if delivery == "temporary" {
                body["temporaryAddress"] = temporaryAddress
                body["temporaryAddressValidUntil"] = validUntil.map(Self.isoDate) ?? ""
            }
        }
        body["formVersion"] = 3
        body["evidenceVersion"] = 1
        body["flightRows"] = [Any]()
        let tagList = tags()
        body["bagTags"] = tagList
        body["bagTag"] = tagList.joined(separator: " / ")
        body["bagIdentifications"] = idents.map { bag -> [String: Any] in
            ["number": bag.number, "tag": bag.tag, "color": bag.color, "type": bag.type, "descriptors": bag.descriptors,
             "description": bag.description, "otherFeatures": bag.otherFeatures, "contentsRows": bag.rows]
        }
        let iata = idents.map { "Bag \($0.number) Tag \($0.tag), \($0.color)-\($0.type), elements \($0.descriptors.isEmpty ? "-" : $0.descriptors)" }
            .joined(separator: " / ")
        if caseType == "AHL" {
            body["ahlBagType"] = idents.map { "Bag \($0.number): \($0.type.isEmpty ? "-" : $0.type)" }.joined(separator: " / ")
            body["ahlBagDescription"] = (["IATA identification: \(iata)"] + idents.filter { !$0.description.isEmpty }.map { "Bag \($0.number): \($0.description)" })
                .joined(separator: " | ")
            body["ahlOtherFeatures"] = idents.filter { !$0.otherFeatures.isEmpty }.map { "Bag \($0.number): \($0.otherFeatures)" }.joined(separator: " / ")
        } else {
            body["dprBagInfo"] = ""
        }
        var contents: [[String: String]] = []
        for bag in idents {
            for row in bag.rows { contents.append(["category": "Bag \(bag.number) · \(row["category"] ?? "")", "description": row["description"] ?? ""]) }
        }
        body["contentsRows"] = contents
        body["language"] = english ? "en" : "zh"
        body["passengerSignature"] = signatureDataURL()
        if caseType == "DPR" {
            guard let result = damageResult else {
                throw PIRFailure(t("Damage image unavailable. Please reopen the damage step and try again.", "无法生成破损图片，请重新打开破损步骤后再试。"))
            }
            body["dprAddress"] = dprAddress
            body["damagedBags"] = result.bags
            body["damageSketch"] = result.bags.first?["damageSketch"] as? String ?? ""
            body["damageAreas"] = result.areas
        } else {
            body["damagedBags"] = [Any]()
            body["damageSketch"] = ""
            body["damageAreas"] = [Any]()
        }
        body["attachments"] = try await attachments()
        return body
    }

    static func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// The signature pad drawn at its canvas size (560×180), white, #111827 3 px round strokes.
    func signatureDataURL() -> String {
        let size = CGSize(width: 560, height: 180)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let path = UIBezierPath()
            for stroke in signature {
                guard let first = stroke.first else { continue }
                path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
            }
            UIColor(red: 0x11 / 255, green: 0x18 / 255, blue: 0x27 / 255, alpha: 1).setStroke()
            path.lineWidth = 3
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
        return "data:image/jpeg;base64," + (image.jpegData(compressionQuality: 0.75)?.base64EncodedString() ?? "")
    }

    /// collectRequiredAttachments: slot order as in the page (bag slots, boarding pass, others).
    private func attachments() async throws -> [[String: Any]] {
        if totalFiles > 6 {
            throw PIRFailure(t("Maximum 6 attachments in total, including bag tags, boarding pass and all photos.", "所有附件合计最多6个，包含行李牌、登机牌及所有照片。"))
        }
        var slots: [(PIRSlot, Int?)] = []
        for (index, bag) in bags.enumerated() {
            for type in ["bagTag", "damagePhoto", "tagOnBag", "bagExtra1", "bagExtra2"] { slots.append((PIRSlot(type: type, bag: bag.id), index)) }
        }
        slots.append((PIRSlot(type: "boardingPass", bag: nil), nil))
        slots.append((PIRSlot(type: "other", bag: nil), nil))
        var output: [[String: Any]] = []
        for (slot, bagIndex) in slots {
            let list = files[slot.key] ?? []
            if list.isEmpty, required(slot.type) {
                throw PIRFailure(t("Upload your boarding pass, bag tag receipt and required baggage photos.", "请上传登机牌、托运行李凭证及必填的行李照片。"))
            }
            for file in list {
                var attachment = try encode(file, type: slot.type)
                if let index = bagIndex {
                    attachment["bagNumber"] = index + 1
                    attachment["filename"] = "bag-\(index + 1)-\(bags[index].tag.trimmingCharacters(in: .whitespaces))-\(attachment["filename"] as? String ?? "")"
                }
                output.append(attachment)
            }
        }
        let total = output.reduce(0) { $0 + (($1["contentBase64"] as? String)?.count ?? 0) * 3 / 4 }
        if total > 22 * 1024 * 1024 {
            throw PIRFailure(t("Attachments exceed 22 MB after photo optimization. Please remove a file or upload a smaller PDF.", "附件经照片优化后仍超过 22 MB，请删除部分文件或上传较小的 PDF。"))
        }
        return output
    }

    /// fileToAttachment: photos become JPEG (longest side 1000, quality 0.6); other files as they are.
    private func encode(_ file: PIRFile, type: String) throws -> [String: Any] {
        if file.data.count > Self.limit(file) { throw PIRFailure(sizeError(file)) }
        var data = file.data
        var mime = file.type.isEmpty ? "application/octet-stream" : file.type
        if file.type.hasPrefix("image/"), let image = file.image, let jpeg = Self.jpeg(image) {
            data = jpeg
            mime = "image/jpeg"
        }
        if data.isEmpty { throw PIRFailure(t("An attachment could not be read. Please select the file again.", "附件读取失败，请重新选择文件。")) }
        if data.count > 3 * 1024 * 1024 {
            throw PIRFailure(mime == "image/jpeg" && file.type.hasPrefix("image/")
                             ? t("A photo is still larger than 3 MB after compression. Please choose another photo.", "照片压缩后仍超过3 MB，请换一张照片。")
                             : t("This file could not be compressed and is larger than 3 MB. Please take a JPEG photo or choose a smaller file.", "此文件无法压缩且超过3 MB，请拍摄JPEG照片或选择较小的文件。"))
        }
        return ["filename": file.name, "mimeType": mime, "contentBase64": data.base64EncodedString(), "attachmentType": type]
    }

    static func jpeg(_ image: UIImage) -> Data? {
        let width = image.size.width * image.scale, height = image.size.height * image.scale
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, 1000 / max(width, height))
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.6)
    }
}

struct PIRFailure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

// MARK: - Page

struct NativePIRFormView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = PIRModel()

    var body: some View {
        PIRScreen(nav: nav, model: model)
            .onAppear { model.start(query: nav.nativeQuery) }
    }
}

private enum PIRPicker: Identifiable {
    case color(PIRBag), type(PIRBag), descriptor(PIRBag)
    var id: String {
        switch self {
        case .color(let bag): return "c\(bag.id)"
        case .type(let bag): return "t\(bag.id)"
        case .descriptor(let bag): return "d\(bag.id)"
        }
    }
}

private struct PIRScreen: View {
    @ObservedObject var nav: WebNavigator
    @ObservedObject var model: PIRModel
    @State private var picker: PIRPicker?
    @State private var typeTab = "zipped"
    @FocusState private var focus: String?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                PIRBackground().ignoresSafeArea()
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("top")
                            if model.saved {
                                thanks
                            } else {
                                title(width: proxy.size.width - 20)
                                    .padding(.bottom, 4)
                                card.id("card")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 14)
                        .padding(.bottom, 48 + 110)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.scrollToken) { _ in
                        withAnimation { scroller.scrollTo(model.saved ? "top" : "card", anchor: .top) }
                    }
                }
                if let picker = picker { pickerSheet(picker, width: proxy.size.width) }
                if model.submitting { submittingDialog }
            }
        }
        .environment(\.colorScheme, .light)
    }

    // MARK: Title (.page-title)

    private func title(width: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.t("Property Irregularity Report", "行李运输事故记录单"))
                    .font(PIRStyle.font(23.4, .black))
                    .foregroundColor(.css(0x092c65))
                    .lineSpacing(5.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 252, alignment: .leading)
                RoundedRectangle(cornerRadius: 3).fill(Color.css(0x087cff)).frame(width: 43, height: 4)
                    .padding(.top, 14).padding(.bottom, 18)
                (Text(model.t("If you encounter any difficulties while completing the form, please email us directly at ", "如果您在填写过程中遇到任何困难，请直接发送邮件至："))
                 + Text("[laxhmmu@gmail.com](mailto:laxhmmu@gmail.com)").fontWeight(.heavy).underline()
                 + Text(model.t(", and we will be happy to assist you.", "，我们将尽快为您提供协助。")))
                    .font(PIRStyle.font(12))
                    .foregroundColor(.css(0x657c9b))
                    .tint(.css(0x0879f9))
                    .lineSpacing(5.4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 222, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 22)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
            AsyncImage(url: URL(string: AppScope.site + (model.caseType == "AHL" ? "/assets/cbs-3d-delayed-header.webp" : "/assets/cbs-3d-damaged-header.webp"))) { image in
                image.resizable().scaledToFit()
            } placeholder: { Color.clear }
                .frame(width: 110, height: 120)
                .padding(.trailing, 6)
                .padding(.bottom, 11)
        }
        .background(
            ZStack {
                LinearGradient(colors: [Color.white.opacity(0.98), Color.css(0xf3f9ff, 0.94)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Ellipse().stroke(Color.css(0xb6dcff, 0.33), lineWidth: 18)
                    .frame(width: 481, height: 160)
                    .offset(x: 11, y: 128)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            progress
            switch model.step {
            case 0: tagStep
            case 1: passengerStep
            case 2: baggageStep
            case 3: if model.caseType == "DPR" { damageStep } else { deliveryStep }
            case 4: moreStep
            default: signStep
            }
            wizardActions
            if !model.stepError.isEmpty {
                Text(model.stepError)
                    .font(PIRStyle.font(16, .heavy))
                    .foregroundColor(PIRStyle.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.93))
            .shadow(color: .css(0x265fa9, 0.106), radius: 30, y: 20))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white))
    }

    /// .report-progress: six numbered circles joined by short glowing lines.
    private var progress: some View {
        HStack(alignment: .top, spacing: 5) {
            ForEach(Array(model.stepNames.enumerated()), id: \.offset) { index, name in
                let current = index == model.step, done = index < model.step
                VStack(spacing: 6) {
                    Text(done ? "✓" : "\(index + 1)")
                        .font(PIRStyle.font(9, .black))
                        .foregroundColor(current ? .white : (done ? .css(0x087864) : .css(0x8295b2)))
                        .frame(width: 23, height: 23)
                        .background(Circle().fill(current ? PIRStyle.blue : (done ? Color.css(0xe3f6f2) : Color.css(0xe3edf9))))
                        .overlay(Circle().strokeBorder(current ? Color.css(0xa3d8ff) : (done ? Color.clear : Color.css(0xd4e3f4))))
                        .background(Circle().fill(Color.css(0xedf6ff)).padding(-3).opacity(current ? 1 : 0))
                        .shadow(color: current ? .css(0x3699ff, 0.4) : .clear, radius: 6)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .trailing) {
                            if index < model.stepNames.count - 1 {
                                Rectangle().fill(Color.css(0xd9e6f5)).frame(height: 2)
                                    .shadow(color: .css(0x8ac4ff), radius: 2.5)
                                    .frame(width: 20)
                                    .offset(x: 15)
                            }
                        }
                    Text(name)
                        .font(PIRStyle.font(9, .heavy))
                        .foregroundColor(current ? PIRStyle.blue : (done ? .css(0x087864) : .css(0x8295b2)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, 18)
        .overlay(Rectangle().fill(PIRStyle.rule).frame(height: 1), alignment: .bottom)
        .padding(.bottom, 22)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(PIRStyle.font(20, .bold))
            .foregroundColor(PIRStyle.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 18)
    }

    private func label(_ text: String, required: Bool = false) -> some View {
        (Text(text) + (required ? Text(" *").foregroundColor(PIRStyle.red).fontWeight(.black) : Text("")))
            .font(PIRStyle.font(13, .semibold))
            .foregroundColor(PIRStyle.label)
    }

    private func input(_ title: String, _ text: Binding<String>, name: String, required: Bool = false, placeholder: String = "",
                       keyboard: UIKeyboardType = .default, content: UITextContentType? = nil, caps: TextInputAutocapitalization = .sentences) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            label(title, required: required)
            TextField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0x8ea3c0)))
                .keyboardType(keyboard)
                .textContentType(content)
                .textInputAutocapitalization(caps)
                .autocorrectionDisabled(keyboard != .default)
                .focused($focus, equals: name)
                .onChange(of: text.wrappedValue) { _ in model.clearField(name) }
                .modifier(PIRFieldBox(invalid: model.invalidField == name))
        }
    }

    private func area(_ title: String, _ text: Binding<String>, name: String, required: Bool = false, limit: Int = 500, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            label(title, required: required)
            if let hint = hint {
                Text(hint).font(PIRStyle.font(12, .semibold)).foregroundColor(PIRStyle.muted).lineSpacing(7.2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: text)
                .scrollContentBackground(.hidden)
                .font(PIRStyle.font(16, .medium))
                .foregroundColor(PIRStyle.field)
                .focused($focus, equals: name)
                .onChange(of: text.wrappedValue) { value in
                    if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
                    model.clearField(name)
                }
                .padding(8)
                .frame(minHeight: 70)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(PIRStyle.fieldFill))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(model.invalidField == name ? PIRStyle.error : PIRStyle.fieldLine))
        }
    }

    // MARK: Step 0: bag tags and photos

    private var tagStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("Bag tag numbers and photos", "行李牌号码及照片"))
            Text(model.t("Enter each bag’s tag number. Add the receipt and photos from your camera or photo library.", "请逐件输入行李牌号码，可拍照或从相册添加托运行李凭证及照片。"))
                .font(PIRStyle.font(13)).foregroundColor(PIRStyle.intro).lineSpacing(7.8)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)
            VStack(spacing: 14) {
                ForEach(Array(model.bags.enumerated()), id: \.element.id) { index, bag in
                    PIRBagBox(fill: .css(0xf6faff), line: .css(0xdbe9fa)) {
                        VStack(alignment: .leading, spacing: 0) {
                            bagHeading(index, bag, size: 17)
                            tagIdentity(bag)
                        }
                    }
                }
            }
            addBagButton
        }
    }

    private func bagHeading(_ index: Int, _ bag: PIRBag, size: CGFloat) -> some View {
        HStack(spacing: 12) {
            Text(model.t("Bag \(index + 1)", "行李 \(index + 1)"))
                .font(PIRStyle.font(size, .bold))
                .foregroundColor(PIRStyle.bagBlue)
            Spacer(minLength: 0)
            if model.bags.count > 1 {
                Button(model.t("Remove", "删除")) { model.removeBag(bag) }
                    .font(PIRStyle.font(12, .bold))
                    .foregroundColor(PIRStyle.error)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.css(0xfff0f0)))
                    .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 14)
    }

    /// The tag number and the five photo slots (.bag-tag-identity), shown on steps 0 and 2.
    private func tagIdentity(_ bag: PIRBag) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PIRBagTagField(bag: bag, model: model, focus: $focus)
            HStack(alignment: .top, spacing: 6) {
                ForEach(["bagTag", "damagePhoto", "tagOnBag", "bagExtra1", "bagExtra2"], id: \.self) { type in
                    PIRAttachmentGroup(model: model, slot: PIRSlot(type: type, bag: bag.id), title: slotTitle(type),
                                       required: model.required(type), compact: true,
                                       allowFiles: !(model.caseType == "DPR" && (type == "damagePhoto" || type == "tagOnBag")))
                }
            }
        }
    }

    private func slotTitle(_ type: String) -> String {
        switch type {
        case "bagTag": return model.t("Bag tag receipt", "托运行李凭证")
        case "damagePhoto": return model.caseType == "DPR" ? model.t("Damage photo", "破损照片") : model.t("Other", "其他")
        case "tagOnBag": return model.caseType == "DPR" ? model.t("Tag on this bag", "行李牌在此行李上") : model.t("Other", "其他")
        case "bagExtra1": return model.t("Other 1", "其他 1")
        case "bagExtra2": return model.t("Other 2", "其他 2")
        case "boardingPass": return model.t("Boarding pass", "登机牌")
        default: return model.t("Others", "其他附件")
        }
    }

    private var addBagButton: some View {
        Button { model.addBag() } label: {
            Text("⊕ " + model.t("Add another bag", "添加另一个行李"))
                .font(PIRStyle.font(14, .bold))
                .foregroundColor(PIRStyle.link)
                .padding(.vertical, 8).padding(.horizontal, 2)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(model.bags.count >= 10)
        .padding(.top, 14)
    }

    // MARK: Step 1: passenger

    private var passengerStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("Passenger information", "旅客信息"))
            VStack(alignment: .leading, spacing: 14) {
                input(model.t("Passenger name", "旅客姓名"), $model.passengerName, name: "name", required: true, placeholder: "LAST/FIRST",
                      content: .name, caps: .characters)
                input(model.t("Email", "电子邮箱"), $model.email, name: "email", required: true, placeholder: "passenger@example.com",
                      keyboard: .emailAddress, content: .emailAddress, caps: .never)
                input(model.t("Contact number", "联系电话"), $model.phone, name: "phone", required: true, keyboard: .phonePad, content: .telephoneNumber)
                if model.caseType == "DPR" {
                    area(model.t("Address (optional)", "地址（选填）"), $model.dprAddress, name: "dprAddress", limit: 500)
                }
                PIRAttachmentGroup(model: model, slot: PIRSlot(type: "boardingPass", bag: nil), title: slotTitle("boardingPass"),
                                   required: true, compact: false, allowFiles: true, max: 1)
                    .frame(width: 180)
            }
        }
    }

    // MARK: Step 2: baggage identification

    private var baggageStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("Baggage information", "行李信息"))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(model.t("Bag identification", "行李识别信息")).font(PIRStyle.font(16, .bold)).foregroundColor(PIRStyle.ink)
                Spacer(minLength: 0)
                Text(model.t("Select each field from the visual IATA guide.", "请根据IATA图片指南选择每一项。"))
                    .font(PIRStyle.font(12, .semibold)).foregroundColor(PIRStyle.muted)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 14)
            VStack(spacing: 14) {
                ForEach(Array(model.bags.enumerated()), id: \.element.id) { index, bag in
                    PIRBagBox(fill: .css(0xf8fbff), line: .css(0xdceaff)) {
                        VStack(alignment: .leading, spacing: 0) {
                            bagHeading(index, bag, size: 17)
                            tagIdentity(bag)
                            PIRBagFields(bag: bag, model: model, ahl: model.caseType == "AHL", focus: $focus) { picker = $0 }
                                .padding(.top, 12)
                        }
                    }
                }
            }
            addBagButton
        }
    }

    // MARK: Step 3: delivery

    private var deliveryStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("Collection / delivery", "领取／配送方式"))
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    label(model.t("Collection / delivery method", "取件方式"), required: true)
                    Menu {
                        ForEach(PIRData.methods, id: \.0) { method in
                            Button(model.english ? method.1 : method.2) { model.delivery = method.0; model.clearField("delivery") }
                        }
                    } label: {
                        HStack {
                            Text(PIRData.methods.first { $0.0 == model.delivery }.map { model.english ? $0.1 : $0.2 }
                                 ?? model.t("Select a method", "请选择取件方式"))
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
                        }
                        .modifier(PIRFieldBox(invalid: model.invalidField == "delivery"))
                    }
                    .menuOrder(.fixed)
                }
                if model.delivery == "permanent" {
                    area(model.t("Permanent address", "永久地址"), $model.permanentAddress, name: "permanent", required: true)
                }
                if model.delivery == "temporary" {
                    VStack(alignment: .leading, spacing: 7) {
                        label(model.t("Temporary address valid until", "临时地址有效期至"))
                        PIRDateField(date: $model.validUntil, english: model.english)
                    }
                    area(model.t("Temporary address", "临时地址"), $model.temporaryAddress, name: "temporary", required: true)
                }
                if let hint = PIRData.hints[model.delivery] {
                    Text(model.english ? hint.0 : hint.1)
                        .font(PIRStyle.font(16)).foregroundColor(PIRStyle.ink).lineSpacing(7)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.delivery == "permanent" || model.delivery == "temporary" {
                    Text(model.english ? PIRData.notice.0 : PIRData.notice.1)
                        .font(PIRStyle.font(16, .bold)).foregroundColor(PIRStyle.error).lineSpacing(7)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Step 3 (DPR): damaged bags and the 3D marking

    private var damageStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("DPR information", "破损行李信息"))
            VStack(alignment: .leading, spacing: 7) {
                label(model.t("Damaged bag tag number", "损坏行李牌号码"))
                Menu {
                    ForEach(model.bags) { bag in
                        Button(bag.tag + (model.damageBags.contains(bag.id) ? " ✓" : "")) { model.openDamage(bag.id) }
                    }
                } label: {
                    HStack {
                        Text(model.bags.first { $0.id == model.activeDamage }.map { $0.tag + " ✓" } ?? model.t("Select damaged bag", "请选择损坏行李"))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
                    }
                    .modifier(PIRFieldBox(invalid: model.invalidField == "damage"))
                }
                .menuOrder(.fixed)
            }
            HStack(spacing: 10) {
                Button(model.t("Add another damaged bag", "添加另一件损坏行李")) { model.addDamagedBag() }
                    .buttonStyle(PIRButtonStyle(primary: false, size: 13, hPad: 12))
                    .disabled(model.bags.allSatisfy { model.damageBags.contains($0.id) })
                Button(model.t("Remove this damage entry", "移除此件破损信息")) { model.removeDamageEntry() }
                    .buttonStyle(PIRButtonStyle(primary: false, size: 13, hPad: 12))
                    .disabled(model.damageBags.count <= 1)
            }
            .padding(.top, 12)
            Text(model.t("Damaged bags: ", "已选择损坏行李：") + model.bags.filter { model.damageBags.contains($0.id) }.map(\.tag).joined(separator: " / "))
                .font(PIRStyle.font(13, .semibold))
                .foregroundColor(PIRStyle.muted)
                .padding(.top, 10)
                .padding(.bottom, 14)
            PIRDamageFrame(web: model.damageWeb)
                .frame(height: model.damageHeight)
                .opacity(model.activeDamage == nil ? 0.45 : 1)
                .allowsHitTesting(model.activeDamage != nil)
                .overlay {
                    if model.collecting { ProgressView().tint(PIRStyle.blue) }
                }
        }
    }

    // MARK: Step 4: other useful information

    private var moreStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("Other useful information", "其他有用信息"))
            area(model.t("Additional details (optional)", "补充说明（选填）"), $model.additional, name: "additional", limit: 1000,
                 hint: model.t("Optional. Include baggage features, what happened, or other information that may help us handle your report.",
                               "选填，可填写行李特征、误取经过或其他有助于处理的信息"))
        }
    }

    // MARK: Step 5: attachments, signature, submit

    private var signStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(model.t("Other attachments", "其他附件"))
            PIRAttachmentGroup(model: model, slot: PIRSlot(type: "other", bag: nil), title: slotTitle("other"),
                               required: false, compact: false, allowFiles: true, max: 4, tall: true)
                .frame(width: 161)
            Text(model.t("Maximum 6 attachments in total, including bag tags, boarding pass and all photos. Photos up to 30 MB each; other files up to 3 MB. Up to 4 other files.",
                         "所有附件合计最多6个，包含行李牌、登机牌及所有照片。每张照片最多30 MB，其他文件最多3 MB。其他附件最多4个。"))
                .font(PIRStyle.font(12, .semibold)).foregroundColor(PIRStyle.muted).lineSpacing(7.2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
            heading(model.t("Passenger signature and date", "旅客签字和日期"))
                .padding(.top, 40)
            VStack(alignment: .leading, spacing: 7) {
                label(model.t("Date of issue", "填写日期"), required: true)
                PIRDateField(date: Binding(get: { model.issueDate }, set: { model.issueDate = $0 ?? Date() }), english: model.english)
            }
            Text(model.t("Passenger signature", "旅客签字"))
                .font(PIRStyle.font(16, .bold)).foregroundColor(PIRStyle.ink)
                .padding(.top, 24)
            PIRSignaturePad(strokes: $model.signature)
                .frame(height: 180)
            Button(model.t("Clear signature", "清除签名")) { model.signature = [] }
                .buttonStyle(PIRButtonStyle(primary: false))
            HStack(spacing: 10) {
                Button(model.t("Submit", "提交")) { focus = nil; Task { await model.submit() } }
                    .buttonStyle(PIRButtonStyle())
                    .disabled(model.submitting || model.saved)
                Button(model.t("Reset", "重置")) { model.reset() }
                    .buttonStyle(PIRButtonStyle(primary: false))
                if !model.status.isEmpty {
                    Text(model.status)
                        .font(PIRStyle.font(13, .semibold))
                        .foregroundColor(model.statusError ? PIRStyle.error : (model.saved ? .css(0x087443) : PIRStyle.muted))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 18)
        }
    }

    private var wizardActions: some View {
        HStack(spacing: 16) {
            if model.step > 0 {
                Button(model.t("← Back", "← 上一步")) { focus = nil; model.go(model.step - 1) }
                    .buttonStyle(PIRButtonStyle(primary: false))
            }
            Spacer(minLength: 0)
            if model.step < model.lastStep {
                Button(model.t("Continue →", "下一步 →")) { focus = nil; model.next() }
                    .buttonStyle(PIRButtonStyle())
            }
        }
        .padding(.top, 20)
        .overlay(Rectangle().fill(PIRStyle.rule).frame(height: 1), alignment: .top)
        .padding(.top, 18)
    }

    // MARK: Thanks

    private var thanks: some View {
        VStack(spacing: 0) {
            Text("✓")
                .font(.system(size: 52))
                .foregroundColor(.css(0x11af86))
                .frame(width: 64, height: 64)
                .background(Circle().fill(Color.css(0xbff3e4)))
                .padding(9)
                .background(Circle().fill(Color.css(0xe9fbf5)))
            Text(model.t("Report submitted", "提交成功"))
                .font(PIRStyle.font(28, .bold)).foregroundColor(.css(0x102d59))
                .padding(.top, 20).padding(.bottom, 14)
            ForEach([model.t("We have received your report and will contact you as soon as possible.", "我们已收到您的报告，会尽快与您联系。"),
                     model.t("We will let you know if any further information is needed.", "如需进一步提供资料，我们会及时通知您。"),
                     model.deliveryStatus].filter { !$0.isEmpty }, id: \.self) { line in
                Text(line)
                    .font(PIRStyle.font(16)).foregroundColor(.css(0x66738b)).lineSpacing(11)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
            }
            Button(model.t("Back to baggage assistance", "返回行李服务")) { nav.load(path: "/cbs-form.html") }
                .buttonStyle(PIRButtonStyle(primary: true, hPad: 38))
                .clipShape(Capsule())
                .padding(.top, 24)
        }
        .padding(.vertical, 36)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(LinearGradient(colors: [.white, .css(0xf8fcff)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: .css(0x438fce, 0.07), radius: 20, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.css(0xdceefc)))
    }

    private var submittingDialog: some View {
        ZStack {
            Color.css(0x051326, 0.7).ignoresSafeArea()
            VStack(spacing: 0) {
                ProgressView().scaleEffect(1.6).tint(.css(0x342cff)).frame(width: 54, height: 54).padding(.bottom, 20)
                Text(model.t("Processing", "处理中")).font(PIRStyle.font(22, .bold)).foregroundColor(.css(0x123a73)).padding(.bottom, 10)
                Text(model.t("Please wait. Do not submit again.", "请稍候，请勿重复提交。"))
                    .font(PIRStyle.font(16, .semibold)).foregroundColor(.css(0x667085)).multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: 440)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white))
            .padding(.horizontal, 16)
        }
    }

    // MARK: Pickers (.picker-panel)

    @ViewBuilder
    private func pickerSheet(_ kind: PIRPicker, width: CGFloat) -> some View {
        ZStack {
            Color.css(0x051326, 0.45).ignoresSafeArea().onTapGesture { picker = nil }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Button { picker = nil } label: {
                        Text("×").font(PIRStyle.font(18, .bold)).foregroundColor(.css(0x5573a0))
                            .frame(width: 44, height: 44)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.css(0xedf5ff)))
                    }
                    .buttonStyle(.plain)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { options(kind) }
                        .padding(.top, 4)
                }
            }
            .padding(16)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white)
                .shadow(color: .css(0x052652, 0.4), radius: 40, y: 25))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.css(0xdbeaff)))
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func options(_ kind: PIRPicker) -> some View {
        switch kind {
        case .color(let bag):
            grid(PIRData.colors, kind: "color", selected: [bag.color]) { item in
                bag.color = item.code; picker = nil; model.stepError = ""
            }
        case .type(let bag):
            HStack(spacing: 8) {
                ForEach(Array(["zipped", "unzipped", "other"].enumerated()), id: \.offset) { index, group in
                    let on = typeTab == group
                    Button { typeTab = group } label: {
                        Text([model.t("Zippered bags", "拉链行李"), model.t("Un-zippered bags", "无拉链行李"), model.t("Miscellaneous", "其他物品")][index])
                            .font(PIRStyle.font(11, .bold))
                            .foregroundColor(on ? .white : .css(0x45658f))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.vertical, 10).padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(on ? AnyShapeStyle(LinearGradient(colors: [.css(0x00c9f4), .css(0x087cff)], startPoint: .leading, endPoint: .trailing))
                                      : AnyShapeStyle(Color.css(0xeef4fd))))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.73)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 12)
            grid(PIRData.types.filter { $0.group == typeTab }, kind: "type", selected: [bag.type]) { item in
                bag.type = item.code; picker = nil; model.stepError = ""
            }
        case .descriptor(let bag):
            Text(model.t("Select up to 3 descriptive elements", "最多选择 3 项描述特征"))
                .font(PIRStyle.font(13)).foregroundColor(.css(0x45658f)).padding(.vertical, 8)
            ForEach(Array(["material", "basic", "external"].enumerated()), id: \.offset) { index, group in
                Text([model.t("Material elements", "材质特征"), model.t("Basic elements", "基本特征"), model.t("External elements", "外部特征")][index])
                    .font(PIRStyle.font(13, .bold)).foregroundColor(PIRStyle.blue)
                    .padding(.top, 18).padding(.bottom, 10)
                grid(PIRData.descriptors.filter { $0.group == group }, kind: "descriptor", selected: bag.descriptors) { item in
                    bag.descriptors = PIRBagFields.toggle(item.code, in: bag.descriptors)
                    model.stepError = ""
                }
            }
        }
    }

    private func grid(_ items: [PIROption], kind: String, selected: [String], pick: @escaping (PIROption) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(items, id: \.code) { item in
                let on = selected.contains(item.code)
                Button { pick(item) } label: {
                    VStack(spacing: 5) {
                        AsyncImage(url: BaggageGuide.photo(kind, item.code)) { image in image.resizable().scaledToFit() } placeholder: { Color.clear }
                            .frame(width: 53, height: 64)
                        Text(item.short).font(PIRStyle.font(12, .black))
                        Text(item.label(model.english)).font(PIRStyle.font(10, .medium)).lineSpacing(3)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.css(0x163c76))
                    .padding(.vertical, on ? 9 : 10).padding(.horizontal, on ? 4 : 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Color.css(0xeaf5ff) : Color.css(0xfbfdff))
                        .shadow(color: on ? .clear : .css(0x144e95, 0.063), radius: 4.5, y: 3))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.css(0x1683ff) : Color.css(0xe0eafa), lineWidth: on ? 2 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// MARK: - Parts

private struct PIRBagBox<Content: View>: View {
    let fill: Color
    let line: Color
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(line))
    }
}

private struct PIRBagTagField: View {
    @ObservedObject var bag: PIRBag
    @ObservedObject var model: PIRModel
    var focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            (Text(model.t("Bag tag number", "行李牌号码")) + Text(" *").foregroundColor(PIRStyle.red).fontWeight(.black))
                .font(PIRStyle.font(13, .semibold))
                .foregroundColor(PIRStyle.label)
            TextField("", text: $bag.tag, prompt: Text(model.t("e.g. MU123456", "例如 MU123456")).foregroundColor(.css(0x8ea3c0)))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused(focus, equals: "tag\(bag.id)")
                .onChange(of: bag.tag) { value in
                    if value.count > 20 { bag.tag = String(value.prefix(20)) }
                    model.clearField("tag\(bag.id)")
                }
                .modifier(PIRFieldBox(invalid: model.invalidField == "tag\(bag.id)"))
        }
    }
}

/// Color, type, descriptive elements, description, other features and contents of one bag.
private struct PIRBagFields: View {
    @ObservedObject var bag: PIRBag
    @ObservedObject var model: PIRModel
    let ahl: Bool
    var focus: FocusState<String?>.Binding
    let open: (PIRPicker) -> Void

    /// The page's descriptor rules: at most three; "no material/external element" excludes the others of its group.
    static func toggle(_ code: String, in current: [String]) -> [String] {
        let group = PIRData.descriptors.first { $0.code == code }?.group
        var values = current.contains(code) ? current.filter { $0 != code } : (current.count < 3 ? current + [code] : current)
        func groupOf(_ value: String) -> String? { PIRData.descriptors.first { $0.code == value }?.group }
        if values.contains("X-M"), code != "X-M", group == "material" { values.removeAll { $0 == "X-M" } }
        if code == "X-M" { values = values.filter { $0 == "X-M" || groupOf($0) != "material" } }
        if values.contains("X-E"), code != "X-E", group == "external" { values.removeAll { $0 == "X-E" } }
        if code == "X-E" { values = values.filter { $0 == "X-E" || groupOf($0) != "external" } }
        return values
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            trigger(model.t("Color", "颜色"), required: true, value: text(bag.color.isEmpty ? [] : [bag.color], PIRData.colors)) { open(.color(bag)) }
            trigger(model.t("Type", "种类"), required: true, value: text(bag.type.isEmpty ? [] : [bag.type], PIRData.types)) { open(.type(bag)) }
            trigger(model.t("Descriptive Element(s)", "描述特征"), required: false, value: text(bag.descriptors, PIRData.descriptors)) { open(.descriptor(bag)) }
            if ahl {
                editor(model.t("Baggage description", "行李描述"), $bag.description, name: "desc\(bag.id)")
                editor(model.t("Other visible features", "其他明显特征"), $bag.otherFeatures, name: "other\(bag.id)")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(model.t("Contents (optional)", "包内物品（选填）")).font(PIRStyle.font(14, .bold)).foregroundColor(PIRStyle.blue)
                ForEach($bag.contents) { $row in
                    HStack(spacing: 8) {
                        VStack(spacing: 10) {
                            field(model.t("Category", "类别"), $row.category, limit: 80)
                            field(model.t("Description", "描述"), $row.description, limit: 300)
                        }
                        Button("−") { bag.contents.removeAll { $0.id == row.id } }
                            .buttonStyle(PIRButtonStyle(primary: false, hPad: 8, vPad: 8))
                            .frame(width: 36)
                            .accessibilityLabel("Remove item")
                    }
                }
                Button(model.t("+ Add item", "+ 添加物品")) { bag.contents.append(PIRContent()) }
                    .buttonStyle(PIRButtonStyle(primary: false, size: 12, hPad: 13, vPad: 8))
            }
            .padding(.top, 4)
        }
    }

    private func text(_ codes: [String], _ items: [PIROption]) -> String? {
        guard !codes.isEmpty else { return nil }
        return codes.map { code in "\(code.components(separatedBy: "-").first ?? code) · \(items.first { $0.code == code }?.label(model.english) ?? "")" }
            .joined(separator: ", ")
    }

    private func trigger(_ title: String, required: Bool, value: String?, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            (Text(title) + (required ? Text(" *").foregroundColor(PIRStyle.red).fontWeight(.black) : Text("")))
                .font(PIRStyle.font(16))
                .foregroundColor(PIRStyle.ink)
            Button(action: action) {
                HStack {
                    Text(value ?? model.t("Select", "请选择"))
                        .font(PIRStyle.font(14, .semibold))
                        .foregroundColor(value == nil ? .css(0x49658c) : PIRStyle.field)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text("▾").font(PIRStyle.font(11)).foregroundColor(.css(0x49658c))
                }
                .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 14)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.css(0xd5e4fa)))
            }
            .buttonStyle(.plain)
        }
    }

    private func editor(_ title: String, _ text: Binding<String>, name: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(PIRStyle.font(13, .semibold)).foregroundColor(PIRStyle.label)
            TextEditor(text: text)
                .scrollContentBackground(.hidden)
                .font(PIRStyle.font(16, .medium))
                .foregroundColor(PIRStyle.field)
                .focused(focus, equals: name)
                .onChange(of: text.wrappedValue) { value in if value.count > 500 { text.wrappedValue = String(value.prefix(500)) } }
                .padding(8)
                .frame(minHeight: 70)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(PIRStyle.fieldFill))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(PIRStyle.fieldLine))
        }
    }

    private func field(_ title: String, _ text: Binding<String>, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(PIRStyle.font(13, .semibold)).foregroundColor(PIRStyle.label)
            TextField("", text: text, prompt: Text(title).foregroundColor(.css(0x8ea3c0)))
                .onChange(of: text.wrappedValue) { value in if value.count > limit { text.wrappedValue = String(value.prefix(limit)) } }
                .modifier(PIRFieldBox())
        }
    }
}

/// An attachment group: chosen files as tiles with a red ×, then the + tile until it is full.
private struct PIRAttachmentGroup: View {
    @ObservedObject var model: PIRModel
    let slot: PIRSlot
    let title: String
    let required: Bool
    let compact: Bool
    let allowFiles: Bool
    var max = 1
    var tall = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var items: [PhotosPickerItem] = []

    var body: some View {
        let list = model.files[slot.key] ?? []
        Group {
            if compact {
                VStack(spacing: 6) {
                    ForEach(list) { file in thumb(file) }
                    if list.count < max { upload }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(list) { file in thumb(file) }
                    if list.count < max { upload }
                }
                .padding(tall ? 10 : 5)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.51)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.css(0x9bb9df, 0.33), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $items, maxSelectionCount: Swift.max(1, max - list.count), matching: .images)
        .onChange(of: items) { picked in
            guard !picked.isEmpty else { return }
            Task {
                var new: [PIRFile] = []
                for (index, item) in picked.enumerated() {
                    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { continue }
                    new.append(PIRFile(name: "photo-\(index + 1).jpg", type: "image/jpeg", data: data, image: image))
                }
                model.add(new, to: slot, max: max)
                items = []
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .pdf], allowsMultipleSelection: max > 1) { result in
            guard case .success(let urls) = result else { return }
            var new: [PIRFile] = []
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { continue }
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                new.append(PIRFile(name: url.lastPathComponent, type: type, data: data, image: type.hasPrefix("image/") ? UIImage(data: data) : nil))
            }
            model.add(new, to: slot, max: max)
        }
        .fullScreenCover(isPresented: $showCamera) {
            Transit240CameraPicker(isPresented: $showCamera) { image in
                model.add([PIRFile(name: "photo.jpg", type: "image/jpeg", data: image.jpegData(compressionQuality: 0.9) ?? Data(), image: image)], to: slot, max: max)
            }
            .ignoresSafeArea()
        }
    }

    private var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: compact ? 8 : 12, style: .continuous) }

    private var upload: some View {
        Menu {
            Button { showPhotos = true } label: { Label(model.t("Photo Library", "照片图库"), systemImage: "photo.on.rectangle") }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showCamera = true } label: { Label(model.t("Take Photo", "拍照"), systemImage: "camera") }
            }
            if allowFiles {
                Button { showFiles = true } label: { Label(model.t("Choose File", "选取文件"), systemImage: "folder") }
            }
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.css(compact ? 0xf8fbff : 0xeef5fe))
                    .frame(height: compact ? 40 : (tall ? 76 : 50))
                    .overlay(
                        Text("+").font(PIRStyle.font(compact ? 23 : 25, .black)).foregroundColor(PIRStyle.blue)
                            .frame(width: compact ? 26 : 30, height: compact ? 26 : 30)
                            .background(Circle().fill(compact ? Color.css(0xeaf3ff) : Color.white))
                            .overlay(Circle().strokeBorder(compact ? Color.clear : Color.css(0xd7e1ec)))
                    )
                (Text(title) + (required ? Text(" *").foregroundColor(PIRStyle.red).fontWeight(.black) : Text("")))
                    .font(PIRStyle.font(compact ? 10 : 12, .heavy))
                    .foregroundColor(PIRStyle.label)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                if !compact {
                    Text(model.t("Drag & drop file here or click +", "拖放文件或点击 +"))
                        .font(PIRStyle.font(10, .heavy))
                        .foregroundColor(.css(0x667085))
                        .multilineTextAlignment(.center)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(compact ? 5 : 12)
            .frame(maxWidth: .infinity, minHeight: compact ? 99 : (tall ? 169 : 128), alignment: .top)
            .background(tileShape.fill(Color.white))
            .overlay(tileShape.strokeBorder(Color.css(0xc6d5e6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
    }

    private func thumb(_ file: PIRFile) -> some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.css(0xeef5fe))
                    .frame(height: compact ? 40 : 50)
                    .overlay(
                        Group {
                            if let image = file.image {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                Text("DOC").font(PIRStyle.font(13, .black)).tracking(0.8).foregroundColor(.css(0x123a73))
                                    .frame(width: 40, height: 40)
                                    .background(Circle().fill(Color.white))
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(file.name)
                    .font(PIRStyle.font(10, .semibold))
                    .foregroundColor(PIRStyle.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(compact ? 5 : 12)
            .frame(maxWidth: .infinity, minHeight: compact ? 99 : 101, alignment: .top)
            .background(tileShape.fill(Color.white))
            .overlay(tileShape.strokeBorder(Color.css(0xc6d5e6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            Button { model.remove(file, from: slot) } label: {
                Text("×").font(PIRStyle.font(16, .bold)).foregroundColor(.white)
                    .frame(width: compact ? 24 : 28, height: compact ? 24 : 28)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.css(0xc52238)))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.73)))
            }
            .buttonStyle(.plain)
            .padding(3)
            .accessibilityLabel("Remove \(file.name)")
        }
    }
}

/// A date input: shows the date (or the yyyy/mm/dd placeholder) and opens a calendar.
private struct PIRDateField: View {
    @Binding var date: Date?
    let english: Bool
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack {
                Text(date.map(display) ?? (english ? "mm/dd/yyyy" : "年 /月/日"))
                Spacer(minLength: 6)
                Image(systemName: "calendar").font(.system(size: 15))
            }
            .modifier(PIRFieldBox())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) {
            VStack(spacing: 12) {
                DatePicker("", selection: Binding(get: { date ?? Date() }, set: { date = $0 }), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                HStack {
                    Button(english ? "Clear" : "清除") { date = nil; open = false }
                    Spacer()
                    Button(english ? "Done" : "完成") { if date == nil { date = Date() }; open = false }.fontWeight(.bold)
                }
            }
            .padding(20)
            .presentationDetents([.medium])
        }
    }

    private func display(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = english ? "MM/dd/yyyy" : "yyyy/MM/dd"
        return formatter.string(from: value)
    }
}

/// The passenger signature pad: points are kept relative (0…1) to the pad.
private struct PIRSignaturePad: View {
    @Binding var strokes: [[CGPoint]]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Canvas { context, _ in
                var path = Path()
                for stroke in strokes {
                    guard let first = stroke.first else { continue }
                    path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                    for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
                }
                context.stroke(path, with: .color(.css(0x111827)), style: StrokeStyle(lineWidth: 3 * size.width / 560, lineCap: .round, lineJoin: .round))
            }
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xd9e8fb)))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let point = CGPoint(x: min(max(value.location.x / size.width, 0), 1), y: min(max(value.location.y / size.height, 0), 1))
                        if drawing, !strokes.isEmpty {
                            strokes[strokes.count - 1].append(point)
                        } else {
                            drawing = true
                            strokes.append([point])
                        }
                    }
                    .onEnded { _ in drawing = false }
            )
            .accessibilityLabel("Passenger signature pad")
        }
    }

    @State private var drawing = false
}

// MARK: - 3D damage frame

/// Keeps the one web frame of /pir-damage.html for the whole form, so each bag's marks stay
/// while the person moves between steps.
@MainActor
final class PIRDamageWeb {
    private weak var model: PIRModel?
    private var ready = false
    private var queued: [String] = []
    private let bridge = PIRDamageBridge()

    lazy var view: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(PIRWeakHandler(bridge), name: "pirDamage")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.addGestureRecognizer(PIRScrollLock())
        let english = model?.english == true
        if let url = URL(string: AppScope.site + "/pir-damage.html?lang=" + (english ? "en" : "zh")) { view.load(URLRequest(url: url)) }
        return view
    }()

    init(model: PIRModel) {
        self.model = model
        bridge.onMessage = { [weak self] body in self?.received(body) }
    }

    /// Runs a call once the 3D viewer is ready (calls made earlier wait).
    func run(_ script: String) {
        _ = view
        if ready { view.evaluateJavaScript(script, completionHandler: nil) } else { queued.append(script) }
    }

    func evaluate(_ script: String) async throws -> String {
        guard ready else {
            throw PIRFailure(model?.t("The 3D view is still loading. Please wait a moment and try again.", "3D 视图仍在加载，请稍候再试。") ?? "")
        }
        let value = try await view.evaluateJavaScript(script)
        return value as? String ?? ""
    }

    private func received(_ body: [String: Any]) {
        if let number = body["height"] as? NSNumber, let model = model {
            let height = CGFloat(number.doubleValue)
            if height > 0, abs(model.damageHeight - height) > 0.5 { model.damageHeight = height }
        }
        if (body["ready"] as? Bool) == true, !ready {
            ready = true
            for script in queued { view.evaluateJavaScript(script, completionHandler: nil) }
            queued = []
        }
    }
}

/// Messages from the frame ({ height } and { ready }), handed to the main thread.
private final class PIRDamageBridge: NSObject, WKScriptMessageHandler {
    var onMessage: (@MainActor ([String: Any]) -> Void)?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let handler = onMessage
        Task { @MainActor in handler?(body) }
    }
}

private final class PIRWeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// While a finger is on the 3D frame the page does not scroll, so swipes rotate the suitcase
/// and drawing marks it, as on the website.
private final class PIRScrollLock: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private weak var locked: UIScrollView?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if locked == nil {
            var parent = view?.superview
            while let current = parent, !(current is UIScrollView) { parent = current.superview }
            if let scroll = parent as? UIScrollView, scroll.isScrollEnabled {
                scroll.isScrollEnabled = false
                locked = scroll
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }

    private func finish(_ event: UIEvent) {
        let active = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
        if !active { unlock(); state = .failed }
    }

    override func reset() {
        super.reset()
        unlock()
    }

    private func unlock() {
        locked?.isScrollEnabled = true
        locked = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private struct PIRDamageFrame: UIViewRepresentable {
    let web: PIRDamageWeb

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .clear
        attach(to: host)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) { attach(to: host) }

    private func attach(to host: UIView) {
        let view = web.view
        guard view.superview !== host else { return }
        view.removeFromSuperview()
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
    }
}
