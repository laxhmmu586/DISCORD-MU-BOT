import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

// Native "240 TWOV Verification" page (public/public/240.html). Same fields, validation,
// messages and POST /transit-240 body as the web page; the look follows the page's CSS at
// phone width (transit-240.css, aviation-glass.css, boarding-aurora.css,
// transit-240-restore.css, mobile-cloud-layout.css) with the app's form overrides
// (AppStyle: no header, dark navy primary buttons inside the page).

// MARK: - Data from the page script

enum Transit240Data {
    static let usAirports: Set<String> = Set("ATL ANC AUS BDL BNA BOS BWI CHS CLE CLT CMH CVG DAL DCA DEN DFW DTW EWR FLL HNL HOU IAD IAH IND JAX JFK LAS LAX LGA MCI MCO MDW MEM MIA MSP MSY OAK ONT ORD PBI PDX PHL PHX PIT RDU RSW SAN SAT SEA SFO SJC SLC SMF SNA STL TPA".split(separator: " ").map(String.init))

    static let allowedChina: Set<String> = Set("PEK PKX TSN TVS YDK CDE SJW LCT BPE ZQZ XNT HDG DAT TYC TYN DDG DLC CHG SHE YKH JNZ CNI AOG HRB SHA PVG NKG NTG CZX XNY XUZ YTY WUX HIA YNZ LYG AZJ YIW NGB JDE HGH WNZ HSN JUZ HYN JUH HFE FDA AQG WHA FUG TXN SQJ XMN JJN WUS FOC LCX KHN JDZ DOY LYI WEH RIZ TNA JNG CBZ WEF YNT HZA TAO XAI NNY HQQ LYA CGO WDS YIH ENH WUH HPG SHS XFN EHU YYA CGD DYG HJJ LLF DXJ HNY WGN HCZ CSX FUO CAN HUZ MXZ SWA SZX ZHA ZUH LZL YJR HSC BHY NNG LZH KWL WUZ HCJ YLX SYX DXQ HAK BAR WXN WSK LIA YGA CKG CQW JIQ YBP CTU TFU LZO LPF ACX KJH AVA BFJ WMT LLB KWE ZYI TEN HZH LJG DLU NLH SYM WNH KMG JHG JMJ DFA AKA ENY UYN HZG XIY".split(separator: " ").map(String.init))

    static let countryCodes: [String] = ["USA", "CAN", "MEX"] + "ALB AND AUT BEL BIH BGR HRV CYP CZE DNK EST FIN FRA DEU GRC HUN ISL IRL ITA LVA LIE LTU LUX MLT MCO MNE NLD MKD NOR POL PRT ROU RUS SRB SVK SVN ESP SWE CHE GBR UKR ARG BRA CHL BRN IDN JPN QAT SGP KOR ARE AUS NZL VNM KGZ".split(separator: " ").map(String.init).sorted()

    static let flights = ["MU586", "MU578"]

    /// Destination dates: the next 11 days after today (local), labelled M/D.
    static func dateOptions() -> [Transit240DateOption] {
        let calendar = Calendar.current
        let now = Date()
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        return (0..<11).compactMap { index in
            guard let date = calendar.date(byAdding: .day, value: index + 1, to: noon) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
            return Transit240DateOption(value: String(format: "%04d-%02d-%02d", year, month, day), label: "\(month)/\(day)")
        }
    }

    /// The page's parseScan(): passenger name, seat and BN from a boarding pass barcode.
    static func parseScan(_ raw: String) -> (name: String, seat: String, bn: String) {
        let text = raw as NSString
        let whole = NSRange(location: 0, length: text.length)
        var seat = ""
        var bn = ""
        if let regex = try? NSRegularExpression(pattern: "(?:^|\\D)(0*INF|0*\\d{1,3}[A-Z])(\\d{3,4})\\b", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: raw, options: [], range: whole),
           match.range(at: 1).location != NSNotFound, match.range(at: 2).location != NSNotFound {
            seat = text.substring(with: match.range(at: 1)).uppercased()
                .replacingOccurrences(of: "^0+(?=\\d)", with: "", options: .regularExpression)
            bn = String(text.substring(with: match.range(at: 2)).suffix(3))
        }
        var name = ""
        if let regex = try? NSRegularExpression(pattern: "M1([A-Z][A-Z/-]{2,40}?)(?:\\s{2,}|[A-Z0-9]{6}\\s|MU\\s*\\d{3,4})", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: raw, options: [], range: whole),
           match.range(at: 1).location != NSNotFound {
            name = text.substring(with: match.range(at: 1))
                .replacingOccurrences(of: "/", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (name, seat, bn)
    }
}

struct Transit240Option: Identifiable {
    let label: String
    let value: String
    var id: String { value }
}

struct Transit240DateOption: Identifiable {
    let value: String
    let label: String
    var id: String { value }
}

struct Transit240Stop: Identifiable {
    let id = UUID()
    var code: String
    let fixed: Bool
    let needsDate: Bool
    var date = ""

    var normalized: String { code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
}

struct Transit240File: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let data: Data
    let image: UIImage?
}

struct Transit240Dialog {
    let title: String
    let message: String
    let showsOK: Bool
}

enum Transit240StatusKind { case plain, ok, err }

/// A required field left empty (the browser's "Please fill out this field." bubble).
enum Transit240Required: Hashable {
    case name, seat, bn, year, month, day
    case stop(UUID)

    var message: String {
        switch self {
        case .year, .month, .day: return "Please select an item in the list."
        default: return "Please fill out this field."
        }
    }
}

enum Transit240Focus: Hashable {
    case name, seat, bn
    case stop(UUID)
}

enum Transit240RowState { case normal, active, invalid }

struct Transit240Failure: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

// MARK: - Model

@MainActor
final class Transit240Model: ObservableObject {
    @Published var flightNo = "MU586"
    @Published var passengerName = ""
    @Published var seatNumber = ""
    @Published var bnNumber = ""
    @Published private(set) var nationality = ""
    @Published private(set) var nationalityError = "Please select one."
    @Published private(set) var passportYear = ""
    @Published private(set) var passportMonth = ""
    @Published private(set) var passportDay = ""
    @Published private(set) var passportError = ""
    @Published private(set) var stops: [Transit240Stop] = []
    @Published private(set) var activeStop: UUID?
    @Published private(set) var invalidCodes: Set<UUID> = []
    @Published private(set) var invalidDate: UUID?
    @Published private(set) var itineraryError = ""
    @Published private(set) var attachments: [Transit240File] = []
    @Published private(set) var status = "Scan is optional. You can enter passenger details manually."
    @Published private(set) var statusKind = Transit240StatusKind.plain
    @Published var dialog: Transit240Dialog?
    @Published var showsNationality = false
    @Published private(set) var scanning = false
    @Published private(set) var scannerStarting = false
    @Published private(set) var submitting = false
    @Published var missing: Transit240Required?

    let scanner = Transit240Scanner()
    private var generation = 0
    private var scanBusy = false
    private var requiredTask: Task<Void, Never>?
    private var photoCount = 0

    init() {
        resetItinerary()
        scanner.onCode = { [weak self] text in
            Task { @MainActor in self?.handleScan(text) }
        }
    }

    // MARK: Status and dialog

    func setStatus(_ text: String, _ kind: Transit240StatusKind = .plain) {
        status = text
        statusKind = kind
    }

    private func show(_ message: String, title: String = "Message") {
        dialog = Transit240Dialog(title: title, message: message, showsOK: true)
    }

    // MARK: Passport date

    var yearOptions: [String] {
        let year = Calendar.current.component(.year, from: Date())
        return (year...(year + 30)).map { String(format: "%02d", $0) }
    }
    let monthOptions = (1...12).map { String(format: "%02d", $0) }
    var dayOptions: [String] { (1...daysInMonth).map { String(format: "%02d", $0) } }

    private var daysInMonth: Int {
        guard let month = Int(passportMonth) else { return 31 }
        let year = Int(passportYear) ?? 2001
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = 1
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: parts),
              let range = calendar.range(of: .day, in: .month, for: date) else { return 31 }
        return range.count
    }

    var passportExpiry: String {
        guard !passportYear.isEmpty, !passportMonth.isEmpty, !passportDay.isEmpty else { return "" }
        return "\(passportYear)-\(passportMonth)-\(passportDay)"
    }

    func setYear(_ value: String) { passportYear = value; syncPassportDays(); clearRequired() }
    func setMonth(_ value: String) { passportMonth = value; syncPassportDays(); clearRequired() }
    func setDay(_ value: String) { passportDay = value; _ = validatePassport(); clearRequired() }

    private func syncPassportDays() {
        if (Int(passportDay) ?? 0) > daysInMonth { passportDay = "" }
        _ = validatePassport()
    }

    @discardableResult
    func validatePassport() -> Bool {
        passportError = ""
        let expiry = passportExpiry
        guard !expiry.isEmpty else { return false }
        let minimum = Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: expiry) else { return true }
        if date < minimum {
            passportError = "Passport must be valid for at least 3 months."
            return false
        }
        return true
    }

    // MARK: Nationality

    func chooseNationality(_ code: String) {
        nationality = code
        _ = validateNationality()
        showsNationality = false
    }

    @discardableResult
    func validateNationality() -> Bool {
        let valid = !nationality.isEmpty
        nationalityError = valid ? "" : "Please select one."
        return valid
    }

    // MARK: Itinerary

    private func resetItinerary() {
        stops = [Transit240Stop(code: "LAX", fixed: true, needsDate: false),
                 Transit240Stop(code: "PVG", fixed: true, needsDate: false),
                 Transit240Stop(code: "", fixed: false, needsDate: true)]
        invalidCodes = []
        invalidDate = nil
        activeStop = defaultActiveStop
    }

    private var defaultActiveStop: UUID? {
        stops.last(where: { !$0.normalized.isEmpty })?.id
    }

    func addStop() {
        stops.append(Transit240Stop(code: "", fixed: false, needsDate: true))
        activeStop = defaultActiveStop
    }

    func removeStop(_ id: UUID) {
        stops.removeAll { $0.id == id }
        invalidCodes.remove(id)
        if invalidDate == id { invalidDate = nil }
        if missing == .stop(id) { missing = nil }
        activeStop = defaultActiveStop
        _ = validateItinerary()
    }

    func code(_ id: UUID) -> String {
        stops.first(where: { $0.id == id })?.code ?? ""
    }

    func setCode(_ id: UUID, _ value: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        guard stops[index].code != value else { return }
        stops[index].code = value
        activeStop = id
        if missing == .stop(id) { clearRequired() }
        _ = validateItinerary()
    }

    func focusStop(_ id: UUID) {
        guard stops.contains(where: { $0.id == id }) else { return }
        activeStop = id
    }

    func chooseDate(_ id: UUID, _ value: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].date = value
        _ = validateItinerary()
    }

    /// The page's updateDestinationStates(): the last stop must be a third country, the
    /// stops in between must be on the China whitelist.
    func isInvalidDestination(at index: Int) -> Bool {
        guard stops.indices.contains(index), !stops[index].fixed else { return false }
        let code = stops[index].normalized
        guard code.count == 3 else { return false }
        if index == stops.count - 1 {
            return Transit240Data.allowedChina.contains(code) || code == "USA" || Transit240Data.usAirports.contains(code)
        }
        return !Transit240Data.allowedChina.contains(code)
    }

    private var itineraryValues: [String] { stops.map(\.normalized).filter { !$0.isEmpty } }

    @discardableResult
    func validateItinerary() -> Bool {
        invalidCodes = []
        invalidDate = nil
        itineraryError = ""
        let dated = stops.filter(\.needsDate)
        if let empty = dated.first(where: { $0.date.isEmpty }) {
            invalidDate = empty.id
            itineraryError = "Please select dates for each destination stop."
            return false
        }
        for index in dated.indices.dropFirst() where dated[index].date < dated[index - 1].date {
            invalidDate = dated[index].id
            itineraryError = "Destination dates must be in chronological order."
            return false
        }
        let available = Set(Transit240Data.dateOptions().map(\.value))
        if let outside = dated.first(where: { !available.contains($0.date) }) {
            invalidDate = outside.id
            itineraryError = "Choose a departure date within the next 11 days."
            return false
        }
        let wrongLength = stops.filter { $0.normalized.count != 3 }
        if !wrongLength.isEmpty {
            invalidCodes = Set(wrongLength.filter { !$0.fixed }.map(\.id))
            itineraryError = "Airport codes must be exactly 3 letters."
            return false
        }
        var bad: [String] = []
        var badRows: Set<UUID> = []
        if stops.count > 2 {
            for stop in stops[1..<(stops.count - 1)] {
                let code = stop.normalized
                if !code.isEmpty && !Transit240Data.allowedChina.contains(code) {
                    bad.append(code)
                    if !stop.fixed { badRows.insert(stop.id) }
                }
            }
        }
        if !bad.isEmpty {
            invalidCodes = badRows
            itineraryError = "Not in whitelist: \(bad.joined(separator: ", "))"
            return false
        }
        let last = itineraryValues.last ?? ""
        if last.isEmpty || Transit240Data.allowedChina.contains(last) || last == "USA" || Transit240Data.usAirports.contains(last) {
            if let lastInput = stops.last(where: { !$0.fixed }) { invalidCodes = [lastInput.id] }
            itineraryError = "Final destination must be a third-country airport outside China and the United States."
            return false
        }
        return true
    }

    // MARK: Attachments

    func addPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { continue }
            photoCount += 1
            attachments.append(Transit240File(name: "photo-\(photoCount).jpg", type: "image/jpeg", data: data, image: image))
        }
    }

    func addCameraImage(_ image: UIImage) {
        attachments.append(Transit240File(name: "image.jpg", type: "image/jpeg", data: Data(), image: image))
    }

    func addFiles(_ urls: [URL]) {
        var tooLarge = false
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            if data.count > 30 * 1024 * 1024 { tooLarge = true; continue }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let image = type.hasPrefix("image/") ? UIImage(data: data) : nil
            attachments.append(Transit240File(name: url.lastPathComponent, type: type, data: data, image: image))
        }
        if tooLarge { show("Attachments can be up to 30 MB each.", title: "Error") }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    /// The page's readFile(): images become JPEG (max 1000 px, quality 0.6), other files
    /// are sent as they are; all base64.
    nonisolated static func encode(_ files: [Transit240File]) throws -> [[String: String]] {
        try files.map { file -> [String: String] in
            if file.type.hasPrefix("image/") {
                guard let image = file.image, let jpeg = jpegData(image) else {
                    throw Transit240Failure(text: "Attachment image load failed.")
                }
                let base = (file.name.isEmpty ? "attachment.jpg" : file.name)
                    .replacingOccurrences(of: "\\.[^.]+$", with: "", options: .regularExpression)
                return ["name": base + ".jpg", "type": "image/jpeg", "data": jpeg.base64EncodedString()]
            }
            var name = String(file.name.replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "_", options: .regularExpression).prefix(80))
            if name.isEmpty { name = "attachment" }
            return ["name": name, "type": file.type.isEmpty ? "application/octet-stream" : file.type, "data": file.data.base64EncodedString()]
        }
    }

    nonisolated private static func jpegData(_ image: UIImage) -> Data? {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, 1000 / width, 1000 / height)
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.6)
    }

    // MARK: Clear

    func clear() {
        guard !submitting else { return }
        passengerName = ""
        seatNumber = ""
        bnNumber = ""
        nationality = ""
        nationalityError = "Please select one."
        passportYear = ""
        passportMonth = ""
        passportDay = ""
        syncPassportDays()
        passportError = ""
        itineraryError = ""
        resetItinerary()
        attachments = []
        missing = nil
        setStatus("Cleared. Manual entry is available.")
        dialog = nil
    }

    // MARK: Submit

    func clearRequired() {
        requiredTask?.cancel()
        missing = nil
    }

    private func showRequired(_ field: Transit240Required) {
        requiredTask?.cancel()
        missing = field
        requiredTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.missing = nil
        }
    }

    /// The browser's missing-field check, in page order.
    private var firstMissing: Transit240Required? {
        if passengerName.isEmpty { return .name }
        if seatNumber.isEmpty { return .seat }
        if bnNumber.isEmpty { return .bn }
        if passportYear.isEmpty { return .year }
        if passportMonth.isEmpty { return .month }
        if passportDay.isEmpty { return .day }
        if let stop = stops.first(where: { !$0.fixed && $0.code.isEmpty }) { return .stop(stop.id) }
        return nil
    }

    func submit() {
        guard !submitting else { return }
        if let missing = firstMissing {
            showRequired(missing)
            return
        }
        clearRequired()
        let nationalityOK = validateNationality()
        let passportOK = validatePassport()
        let itineraryOK = validateItinerary()
        guard nationalityOK, passportOK, itineraryOK else { return }

        submitting = true
        setStatus("Submitting...")
        dialog = Transit240Dialog(title: "Submitting", message: "Please wait. Do not submit again.", showsOK: false)
        let fields: [String: Any] = [
            "flightNo": flightNo,
            "passengerName": passengerName.trimmingCharacters(in: .whitespacesAndNewlines),
            "seatNumber": seatNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            "bnNumber": bnNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "nationalityCode": nationality,
            "passportExpiry": passportExpiry,
            "itinerary": itineraryValues,
            "itineraryDates": stops.filter(\.needsDate).map(\.date)
        ]
        let files = attachments
        Task {
            do {
                let encoded = try await Task.detached(priority: .userInitiated) { try Transit240Model.encode(files) }.value
                if encoded.reduce(0, { $0 + ($1["data"]?.count ?? 0) / 4 * 3 }) > 90 * 1024 * 1024 {
                    throw Transit240Failure(text: "Attachments can be up to 90 MB in total.")
                }
                var payload = fields
                payload["attachments"] = encoded
                let response: NativeAPI.Response
                do {
                    // The web page posts without sign-in headers; so does the app, but for the review account.
                    response = try await NativeAPI.request("/transit-240", method: "POST", json: payload, auth: await NativeAuth.shared.isReviewAccount())
                } catch {
                    throw Transit240Failure(text: "Load failed")
                }
                guard response.ok else {
                    let message = response.object["error"] as? String ?? ""
                    throw Transit240Failure(text: message.isEmpty ? "Submit failed" : message)
                }
                setStatus("Submitted.", .ok)
                attachments = []
                show("240 record submitted.", title: "Success")
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                let text = message.isEmpty ? "Submit failed" : message
                let friendly = text.range(of: "load failed", options: .caseInsensitive) != nil
                    ? "Submit failed. Please retry; if attachments are large, remove one and submit again."
                    : text
                setStatus(friendly, .err)
                show(friendly, title: "Error")
            }
            submitting = false
        }
    }

    // MARK: Scanner

    func startScan() {
        guard !scannerStarting, !scanning else { return }
        scannerStarting = true
        generation += 1
        let current = generation
        setStatus("Starting scanner...")
        Task {
            let started = await scanner.start()
            scannerStarting = false
            guard current == generation else {
                if started && !scanning { scanner.stop() }
                return
            }
            if started {
                scanning = true
                setStatus("Scanning")
            } else {
                setStatus("Scanner unavailable. Manual entry is available.")
            }
        }
    }

    func stopScan() {
        generation += 1
        scanner.stop()
        scanning = false
        setStatus("Stopped. Manual entry is available.")
    }

    func leave() {
        generation += 1
        scanner.stop()
        scanning = false
        requiredTask?.cancel()
    }

    private func handleScan(_ text: String) {
        guard scanning, !scanBusy else { return }
        scanBusy = true
        let scan = Transit240Data.parseScan(text)
        if !scan.name.isEmpty { passengerName = scan.name }
        if !scan.seat.isEmpty { seatNumber = scan.seat }
        if !scan.bn.isEmpty { bnNumber = String(scan.bn.suffix(3)) }
        setStatus("Scanned BN \(scan.bn)", .ok)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            self?.scanBusy = false
        }
    }
}

// MARK: - Camera (the page's ZXing PDF417 reader)

final class Transit240Scanner: NSObject, ObservableObject, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    var onCode: ((String) -> Void)?
    private let queue = DispatchQueue(label: "net.mufcapp.transit240.scanner")
    private var configured = false

    func start() async -> Bool {
        var granted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            granted = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard granted else { return false }
        return await withCheckedContinuation { continuation in
            queue.async {
                let ready = self.configure()
                if ready && !self.session.isRunning { self.session.startRunning() }
                continuation.resume(returning: ready)
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure() -> Bool {
        if configured { return true }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.pdf417) {
            output.metadataObjectTypes = [.pdf417]
        }
        session.commitConfiguration()
        configured = true
        return true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for object in metadataObjects {
            if let code = object as? AVMetadataMachineReadableCodeObject, let text = code.stringValue {
                onCode?(text)
                return
            }
        }
    }
}

final class Transit240PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
}

struct Transit240CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> Transit240PreviewView {
        let view = Transit240PreviewView()
        view.backgroundColor = .clear
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = .resizeAspectFill
        }
        return view
    }

    func updateUIView(_ uiView: Transit240PreviewView, context: Context) {}
}

/// "Take Photo" for attachments.
struct Transit240CameraPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: Transit240CameraPicker
        init(_ parent: Transit240CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.isPresented = false
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.isPresented = false
        }
    }
}

// MARK: - Look

private enum Transit240Style {
    static let page = Color.css(0xf8f7f3)
    static let ink = Color.css(0x161d68)
    static let muted = Color.css(0x515ba0)
    static let label = Color.css(0x454e99)
    static let line = Color.css(0xcdd3ff)
    static let violet = Color.css(0x4030ff)
    static let secondaryText = Color.css(0x202779)
    static let error = Color.css(0xb42318)
    static let ok = Color.css(0x087443)
    static let placeholder = Color.css(0x617da4)
    static let field = Color.white.opacity(0.88)

    static let activeFill = LinearGradient(colors: [.css(0x2738a4), .css(0x171364)],
                                           startPoint: UnitPoint(x: 0, y: 0.2), endPoint: UnitPoint(x: 1, y: 0.8))
    static let invalidFill = LinearGradient(colors: [.css(0xdc2626), .css(0x991b1b)],
                                            startPoint: UnitPoint(x: 0, y: 0.2), endPoint: UnitPoint(x: 1, y: 0.8))
    static let airportFill = LinearGradient(colors: [.css(0xfafbff), .css(0xe9edff)],
                                            startPoint: UnitPoint(x: 0, y: 0.2), endPoint: UnitPoint(x: 1, y: 0.8))
}

/// Buttons: the app's navy primary (AppStyle .mufc-primary), the page's secondary, and the
/// page's violet gradient (dialogs, outside <main>).
struct Transit240ButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, violet }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        Transit240ButtonBody(kind: kind, configuration: configuration)
    }
}

struct Transit240ButtonBody: View {
    let kind: Transit240ButtonStyle.Kind
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(kind == .secondary ? Transit240Style.secondaryText : .white)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(minHeight: 46)
            .background(background)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.55)
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        switch kind {
        case .primary:
            shape.fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(Color.css(0x6fc0ff), lineWidth: 1.5))
                .shadow(color: .css(0x3d9bff, 0.35), radius: 8)
        case .secondary:
            shape.fill(Color.css(0xf5f6ff))
                .overlay(shape.strokeBorder(Color.css(0xd4d9ff), lineWidth: 1))
        case .violet:
            shape.fill(LinearGradient(colors: [.css(0x5145ff), .css(0x3929ff)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(Color.white.opacity(0.73), lineWidth: 1))
                .shadow(color: .css(0x0954ec, 0.15), radius: 8.5, y: 7)
        }
    }
}

/// The page's passport icon (viewBox 0 0 32 32, stroked).
struct Transit240PassportIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 32
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.addRoundedRect(in: CGRect(origin: p(6, 3), size: CGSize(width: 21 * s, height: 26 * s)),
                            cornerSize: CGSize(width: 3 * s, height: 3 * s))
        path.move(to: p(10, 3)); path.addLine(to: p(10, 29))
        path.move(to: p(14, 24)); path.addLine(to: p(23, 24))
        path.addEllipse(in: CGRect(origin: p(13, 7.5), size: CGSize(width: 11 * s, height: 11 * s)))
        path.addEllipse(in: CGRect(origin: p(16, 7.5), size: CGSize(width: 5 * s, height: 11 * s)))
        path.move(to: p(13, 13)); path.addLine(to: p(24, 13))
        return path
    }
}

/// The itinerary tile's aircraft (transit-240-restore.css mask, viewBox 0 0 24 24).
struct Transit240PlaneShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.move(to: p(21, 16))
        path.addLine(to: p(21, 14))
        path.addLine(to: p(13, 9))
        path.addLine(to: p(13, 3.5))
        path.addCurve(to: p(11.5, 2), control1: p(13, 2.672), control2: p(12.328, 2))
        path.addCurve(to: p(10, 3.5), control1: p(10.672, 2), control2: p(10, 2.672))
        path.addLine(to: p(10, 9))
        path.addLine(to: p(2, 14))
        path.addLine(to: p(2, 16))
        path.addLine(to: p(10, 13.5))
        path.addLine(to: p(10, 19))
        path.addLine(to: p(8, 20.5))
        path.addLine(to: p(8, 22))
        path.addLine(to: p(11.5, 21))
        path.addLine(to: p(15, 22))
        path.addLine(to: p(15, 20.5))
        path.addLine(to: p(13, 19))
        path.addLine(to: p(13, 13.5))
        path.closeSubpath()
        return path
    }
}

/// Wrapping row of date choices (flex-wrap, gap 6).
struct Transit240Flow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Text input with the page's maxlength / input filters applied as the person types.
struct Transit240TextInput: View {
    @Binding var text: String
    let placeholder: String
    let focus: FocusState<Transit240Focus?>.Binding
    let field: Transit240Focus
    var keyboard: UIKeyboardType = .default
    var capitalization: TextInputAutocapitalization = .sentences
    var autocorrect = true
    var filter: ((String) -> String)?

    var body: some View {
        ZStack(alignment: .leading) {
            if text.isEmpty {
                Text(placeholder)
                    .foregroundColor(Transit240Style.placeholder)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
            TextField("", text: $text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(capitalization)
                .autocorrectionDisabled(!autocorrect)
                .focused(focus, equals: field)
        }
        .onChange(of: text) { value in
            guard let filter = filter else { return }
            let filtered = filter(value)
            if filtered != value { text = filtered }
        }
    }
}

// MARK: - Page

struct NativeTransit240View: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = Transit240Model()
    @FocusState private var focus: Transit240Focus?
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var showCamera = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Transit240Style.page.ignoresSafeArea()
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 16) {
                            scanCard
                            formCard
                        }
                        .frame(maxWidth: 804)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 14)
                        .padding(.top, 34)
                        .padding(.bottom, 120)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.missing) { field in
                        guard let field = field else { return }
                        let target: Transit240Required = (field == .month || field == .day) ? .year : field
                        withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(target, anchor: .center) }
                        switch field {
                        case .name: focus = .name
                        case .seat: focus = .seat
                        case .bn: focus = .bn
                        case .stop(let id): focus = .stop(id)
                        default: focus = nil
                        }
                    }
                }
                if model.showsNationality {
                    nationalityPicker(size: proxy.size)
                }
                if let dialog = model.dialog {
                    dialogView(dialog, size: proxy.size)
                }
            }
        }
        .environment(\.colorScheme, .light)
        .onChange(of: focus) { value in
            if case .stop(let id)? = value { model.focusStop(id) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            Transit240CameraPicker(isPresented: $showCamera) { image in model.addCameraImage(image) }
                .ignoresSafeArea()
        }
        .onDisappear { model.leave() }
    }

    // MARK: Card

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return content()
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.css(0xfafbff, 0.88))
                .shadow(color: .css(0x2b60b8, 0.09), radius: 15, y: 12))
            .overlay(shape.strokeBorder(Color.white.opacity(0.93), lineWidth: 1))
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(Transit240Style.label)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldBox<Content: View>(height: CGFloat = 50, @ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return content()
            .frame(height: height)
            .background(shape.fill(Transit240Style.field))
            .overlay(shape.strokeBorder(Transit240Style.line, lineWidth: 1))
    }

    private func selectLabel(_ text: String, leading: CGFloat = 13, trailing: CGFloat = 13) -> some View {
        fieldBox {
            HStack(spacing: 4) {
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Transit240Style.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Transit240Style.ink)
            }
            .padding(.leading, leading)
            .padding(.trailing, trailing)
        }
        .contentShape(Rectangle())
    }

    private func optionMenu(_ options: [Transit240Option], selected: String,
                            choose: @escaping (String) -> Void) -> some View {
        ForEach(options) { option in
            Button {
                choose(option.value)
            } label: {
                if option.value == selected {
                    Label(option.label, systemImage: "checkmark")
                } else {
                    Text(option.label)
                }
            }
        }
    }

    @ViewBuilder private func requiredBubble(_ field: Transit240Required) -> some View {
        if model.missing == field {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.square.fill")
                    .foregroundColor(.orange)
                Text(field.message)
                    .font(.system(size: 14))
                    .foregroundColor(.black)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2))
            .transition(.opacity)
        }
    }

    // MARK: Scan card

    private var scanCard: some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                NativeTitle(nav: nav) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("240 TWOV Verification")
                            .font(.system(size: 26, weight: .bold))
                            .tracking(-0.6)
                            .foregroundColor(Transit240Style.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Scan boarding pass to verify eligibility. You can also enter passenger details manually.")
                            .font(.system(size: 12))
                            .lineSpacing(6)
                            .foregroundColor(Transit240Style.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 20)

                cameraWrap

                HStack(spacing: 10) {
                    Button {
                        model.startScan()
                    } label: {
                        HStack(spacing: 12) {
                            Text("\u{25B6}\u{FE0E}")
                            Text("Start Scan")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Transit240ButtonStyle(kind: .primary))
                    .disabled(model.scannerStarting)
                    Button {
                        model.stopScan()
                    } label: {
                        HStack(spacing: 12) {
                            Text("\u{25A0}\u{FE0E}")
                            Text("Stop")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Transit240ButtonStyle(kind: .secondary))
                }
                .padding(.top, 14)

                Text(model.status)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(statusColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
    }

    private var statusColor: Color {
        switch model.statusKind {
        case .plain: return Transit240Style.muted
        case .ok: return Transit240Style.ok
        case .err: return Transit240Style.error
        }
    }

    private var cameraWrap: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return ZStack {
            LinearGradient(colors: [.css(0xb5dafa), .css(0x76acf0)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if model.scanning {
                Transit240CameraPreview(session: model.scanner.session)
            } else {
                Button {
                    model.startScan()
                } label: {
                    HStack(spacing: 8) {
                        Text("\u{25A5}").font(.system(size: 28))
                        Text("Scan Boarding Pass Here").font(.system(size: 14, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.scannerStarting)
                .opacity(model.scannerStarting ? 0.55 : 1)
                .padding(.horizontal, 18)
                .accessibilityLabel("Start boarding pass scan")
            }
        }
        .frame(height: model.scanning ? 260 : 120)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
        .animation(.easeOut(duration: 0.2), value: model.scanning)
    }

    // MARK: Form card

    private var formCard: some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Transit240PassportIcon()
                            .stroke(Transit240Style.violet, style: StrokeStyle(lineWidth: 1.575, lineCap: .round, lineJoin: .round))
                            .frame(width: 28, height: 28)
                            .frame(width: 42, height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.css(0xeceeff)))
                        Text("240 Form")
                            .font(.system(size: 20, weight: .bold))
                            .tracking(-0.7)
                            .foregroundColor(Transit240Style.ink)
                    }
                    Spacer(minLength: 0)
                    Button {
                        focus = nil
                        model.clear()
                    } label: {
                        HStack(spacing: 10) {
                            Text("\u{21BB}").font(.system(size: 20))
                            Text("Clear")
                        }
                    }
                    .buttonStyle(Transit240ButtonStyle(kind: .secondary))
                }
                .padding(.bottom, 20)

                VStack(alignment: .leading, spacing: 16) {
                    fieldGrid
                    label("WHOLE ITINERARY")
                    itinerary
                        .padding(.top, 2)
                    Button {
                        model.addStop()
                    } label: {
                        Text("+ Add Stop").frame(minWidth: 168)
                    }
                    .buttonStyle(Transit240ButtonStyle(kind: .primary))
                    .padding(.top, 6)
                    label("ATTACHMENTS")
                    attachmentsSection
                    if !model.itineraryError.isEmpty {
                        Text(model.itineraryError)
                            .font(.system(size: 12))
                            .foregroundColor(Transit240Style.error)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 12)
                    }
                    Button {
                        focus = nil
                        model.submit()
                    } label: {
                        HStack(spacing: 22) {
                            Text("\u{27A4}\u{FE0E}")
                            Text("Submit")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Transit240ButtonStyle(kind: .primary))
                    .disabled(model.submitting)
                    .padding(.top, 14)
                }
            }
        }
    }

    // MARK: Fields

    private var fieldGrid: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                label("FLIGHT")
                Menu {
                    optionMenu(Transit240Data.flights.map { Transit240Option(label: $0, value: $0) }, selected: model.flightNo) { value in
                        model.flightNo = value
                    }
                } label: {
                    selectLabel(model.flightNo)
                }
                .menuOrder(.fixed)
            }
            textField("PASSENGER NAME", text: $model.passengerName, placeholder: "Enter passenger name", field: .name, missing: .name)
            textField("SEAT NUMBER", text: $model.seatNumber, placeholder: "e.g. 52A", field: .seat, missing: .seat)
            textField("BN NUMBER", text: $model.bnNumber, placeholder: "e.g. 006", field: .bn, missing: .bn, keyboard: .numberPad) { value in
                String(value.filter { ("0"..."9").contains($0) }.prefix(3))
            }
            nationalityField
            passportField
        }
    }

    private func textField(_ title: String, text: Binding<String>, placeholder: String, field: Transit240Focus,
                           missing: Transit240Required, keyboard: UIKeyboardType = .default,
                           filter: ((String) -> String)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label(title)
            fieldBox {
                Transit240TextInput(text: text, placeholder: placeholder, focus: $focus, field: field,
                                    keyboard: keyboard, autocorrect: keyboard != .numberPad, filter: filter)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Transit240Style.ink)
                    .padding(.horizontal, 13)
            }
            .onTapGesture { focus = field }
            requiredBubble(missing)
        }
        .id(missing)
        .onChange(of: text.wrappedValue) { _ in
            if model.missing == missing { model.clearRequired() }
        }
    }

    private var nationalityField: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("PASSPORT NATIONALITY CODE")
            Button {
                focus = nil
                model.showsNationality = true
            } label: {
                HStack {
                    Text(model.nationality.isEmpty ? "Please select one" : model.nationality)
                    Spacer(minLength: 0)
                    Text("\u{2304}")
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Transit240Style.ink)
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.73)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Transit240Style.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !model.nationalityError.isEmpty {
                Text(model.nationalityError.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Transit240Style.error)
            }
        }
    }

    private var passportField: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("PASSPORT EXPIRATION DATE")
            GeometryReader { geo in
                let width = min(geo.size.width, 280)
                let unit = (width - 12) / 3.2
                HStack(spacing: 6) {
                    passportMenu(placeholder: "Year", options: model.yearOptions, selected: model.passportYear) { value in
                        model.setYear(value)
                    }
                    .frame(width: unit * 1.2)
                    passportMenu(placeholder: "Month", options: model.monthOptions, selected: model.passportMonth) { value in
                        model.setMonth(value)
                    }
                    .frame(width: unit)
                    passportMenu(placeholder: "Day", options: model.dayOptions, selected: model.passportDay) { value in
                        model.setDay(value)
                    }
                    .frame(width: unit)
                }
            }
            .frame(height: 50)
            if let field = [Transit240Required.year, .month, .day].first(where: { model.missing == $0 }) {
                requiredBubble(field)
            }
            if !model.passportError.isEmpty {
                Text(model.passportError.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Transit240Style.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .id(Transit240Required.year)
    }

    private func passportMenu(placeholder: String, options: [String], selected: String,
                              choose: @escaping (String) -> Void) -> some View {
        Menu {
            optionMenu([Transit240Option(label: placeholder, value: "")] + options.map { Transit240Option(label: $0, value: $0) },
                       selected: selected, choose: choose)
        } label: {
            selectLabel(selected.isEmpty ? placeholder : selected, leading: 10, trailing: 8)
        }
        .menuOrder(.fixed)
    }

    // MARK: Itinerary

    private var itinerary: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(Array(model.stops.enumerated()), id: \.element.id) { index, stop in
                if stop.fixed {
                    fixedRow(stop)
                } else {
                    stopRow(stop, index: index)
                }
            }
        }
        .padding(.bottom, 12)
    }

    private func rowState(_ stop: Transit240Stop, index: Int) -> Transit240RowState {
        if model.isInvalidDestination(at: index) { return .invalid }
        return model.activeStop == stop.id ? .active : .normal
    }

    @ViewBuilder private func fill(_ state: Transit240RowState, normal: Color) -> some View {
        switch state {
        case .normal: normal
        case .active: Transit240Style.activeFill
        case .invalid: Transit240Style.invalidFill
        }
    }

    private func border(_ state: Transit240RowState, normal: Color) -> Color {
        switch state {
        case .normal: return normal
        case .active: return .css(0x3430a4)
        case .invalid: return .css(0xb91c1c)
        }
    }

    private func stopTitle(_ state: Transit240RowState, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return ZStack {
            fill(state, normal: Color.css(0xf6f7ff))
            Transit240PlaneShape()
                .fill(state == .normal ? Color.css(0x34308b) : .white)
                .frame(width: 28, height: 28)
                .rotationEffect(.degrees(90))
        }
        .frame(width: 40, height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(border(state, normal: .css(0xdce0ff)), lineWidth: 1))
    }

    private func fixedRow(_ stop: Transit240Stop) -> some View {
        let state: Transit240RowState = model.activeStop == stop.id ? .active : .normal
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 0) {
            stopTitle(state, height: 66)
            Text(stop.code)
                .font(.system(size: 28, weight: .black))
                .foregroundColor(state == .normal ? Color.css(0x192465) : .white)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: 66, maxHeight: 66, alignment: .leading)
                .background(fill(state, normal: .clear).background(Transit240Style.airportFill))
                .clipShape(shape)
                .overlay(shape.strokeBorder(border(state, normal: .css(0xd4d9ff)), lineWidth: 1))
        }
    }

    private func stopRow(_ stop: Transit240Stop, index: Int) -> some View {
        let state = rowState(stop, index: index)
        let filled = !stop.code.isEmpty
        let inputHeight: CGFloat = filled ? 66 : 44
        let invalidInput = model.invalidCodes.contains(stop.id)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let codeBinding = Binding<String>(get: { model.code(stop.id) }, set: { model.setCode(stop.id, $0) })
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                stopTitle(state, height: max(64, inputHeight))
                Transit240TextInput(text: codeBinding, placeholder: "Next destination airport (e.g. HKG)",
                                    focus: $focus, field: .stop(stop.id),
                                    capitalization: .characters, autocorrect: false) { value in
                    String(value.uppercased().filter { ("A"..."Z").contains($0) }.prefix(3))
                }
                .font(.system(size: filled ? 28 : 14, weight: filled ? .black : .medium))
                .foregroundColor(state == .normal ? Transit240Style.ink : .white)
                .padding(.horizontal, filled ? 24 : 13)
                .frame(maxWidth: .infinity)
                .frame(height: inputHeight)
                .background(
                    Group {
                        if state == .normal {
                            shape.fill(invalidInput ? Color.css(0xfff3f3) : Transit240Style.field)
                        } else {
                            fill(state, normal: .clear).clipShape(shape)
                        }
                    }
                )
                .overlay(shape.strokeBorder(state == .normal ? (invalidInput ? Transit240Style.error : Transit240Style.line)
                                                             : border(state, normal: .clear), lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture { focus = .stop(stop.id) }
                .accessibilityLabel("Destination airport code")
                Button {
                    if focus == .stop(stop.id) { focus = nil }
                    model.removeStop(stop.id)
                } label: {
                    Text("\u{2212}")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color.css(0xc6223c))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.css(0xffd5d9)).shadow(color: .css(0x0954ec, 0.15), radius: 8.5, y: 7))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.73), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove stop")
            }
            .frame(height: max(64, inputHeight))
            requiredBubble(.stop(stop.id))
            HStack(alignment: .center, spacing: 8) {
                Text("Date")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Transit240Style.label)
                    .frame(width: 40)
                Transit240Flow(spacing: 6) {
                    ForEach(Transit240Data.dateOptions()) { option in
                        dateChoice(option, selected: stop.date == option.value) { model.chooseDate(stop.id, option.value) }
                    }
                }
                .padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(Transit240Style.error, lineWidth: 1)
                        .padding(-4)
                        .opacity(model.invalidDate == stop.id ? 1 : 0)
                )
            }
        }
        .id(Transit240Required.stop(stop.id))
    }

    private func dateChoice(_ option: Transit240DateOption, selected: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button(action: action) {
            Text(option.label)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(selected ? .white : Color.css(0x202779))
                .padding(8)
                .frame(minWidth: 54, minHeight: 44)
                .background(shape.fill(selected ? Transit240Style.violet : Color.css(0xf6f7ff)))
                .overlay(shape.strokeBorder(selected ? Transit240Style.violet : Transit240Style.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.value)
    }

    // MARK: Attachments

    private var attachmentsSection: some View {
        VStack(spacing: 8) {
            ForEach(model.attachments) { file in
                attachmentTile(file)
            }
            uploadTile
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.addFiles(urls) }
        }
    }

    private func attachmentTile(_ file: Transit240File) -> some View {
        let tile = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 5) {
                Color.css(0xeef5fe)
                    .frame(height: 66)
                    .overlay(
                        Group {
                            if let image = file.image {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Text("DOC")
                                    .font(.system(size: 13, weight: .heavy))
                                    .tracking(0.78)
                                    .foregroundColor(Transit240Style.violet)
                                    .frame(width: 48, height: 48)
                                    .background(Circle().fill(Color.white).shadow(color: .css(0x16304c, 0.1), radius: 9, y: 8))
                                    .overlay(Circle().strokeBorder(Transit240Style.line, lineWidth: 1))
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(file.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Transit240Style.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, minHeight: 16)
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .top)
            .background(tile.fill(Color.white))
            .overlay(tile.strokeBorder(Color.css(0xc6d5e6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            Button {
                model.removeAttachment(file.id)
            } label: {
                Text("\u{00D7}")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.css(0xc52238)).shadow(color: .css(0x0954ec, 0.15), radius: 8.5, y: 7))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.73), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(2)
            .accessibilityLabel("Remove \(file.name)")
        }
    }

    private var uploadTile: some View {
        let tile = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Menu {
            Button {
                showPhotos = true
            } label: {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    showCamera = true
                } label: {
                    Label("Take Photo", systemImage: "camera")
                }
            }
            Button {
                showFiles = true
            } label: {
                Label("Choose File", systemImage: "folder")
            }
        } label: {
            VStack(spacing: 4) {
                Text("\u{2191}")
                    .font(.system(size: 20))
                    .foregroundColor(.white)
                    .frame(width: 27, height: 27)
                    .background(Circle().fill(Transit240Style.violet))
                    .frame(height: 28)
                Text("ADD ATTACHMENT")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Transit240Style.ink)
                Text("Up to 30 MB each · click +")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Transit240Style.muted)
                    .multilineTextAlignment(.center)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(tile.fill(Color.css(0xf8fbff)))
            .overlay(tile.strokeBorder(Color.css(0xc4caff), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, matching: .images)
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            Task {
                await model.addPhotos(items)
                photoItems = []
            }
        }
    }

    // MARK: Pop-ups

    private func nationalityPicker(size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let grid = LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(Transit240Data.countryCodes, id: \.self) { code in
                let selected = model.nationality == code
                Button {
                    model.chooseNationality(code)
                } label: {
                    Text(code)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(selected ? .white : Color.css(0x202779))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Transit240Style.violet : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Transit240Style.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        return ZStack {
            Color.css(0x171364, 0.33).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Passport Nationality Code")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Transit240Style.ink)
                    Spacer(minLength: 0)
                    Button {
                        model.showsNationality = false
                    } label: {
                        Text("\u{00D7}").font(.system(size: 24, weight: .bold))
                    }
                    .buttonStyle(Transit240IconButtonStyle())
                    .accessibilityLabel("Close nationality choices")
                }
                ViewThatFits(in: .vertical) {
                    grid
                    ScrollView { grid }
                }
            }
            .padding(16)
            .frame(width: min(440, size.width - 24))
            .background(shape.fill(Color.css(0xf8f9ff)).shadow(color: .css(0x171364, 0.25), radius: 30, y: 18))
            .overlay(shape.strokeBorder(Transit240Style.line, lineWidth: 1))
            .padding(.bottom, 84)
            .padding(.top, 12)
        }
        .transition(.opacity)
    }

    private func dialogView(_ dialog: Transit240Dialog, size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return ZStack {
            Color.css(0x0c1420, 0.48).ignoresSafeArea()
            VStack(spacing: 0) {
                Text(dialog.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Transit240Style.ink)
                Text(dialog.message)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(Transit240Style.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 18)
                if dialog.showsOK {
                    Button {
                        model.dialog = nil
                    } label: {
                        Text("OK").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Transit240ButtonStyle(kind: .violet))
                }
            }
            .padding(28)
            .frame(width: min(420, size.width * 0.92))
            .background(shape.fill(Color.white.opacity(0.96)).shadow(color: .black.opacity(0.28), radius: 35, y: 22))
            .padding(.bottom, 84)
        }
        .transition(.opacity)
    }
}

/// The nationality picker's close button: a 40 pt violet circle.
struct Transit240IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white)
            .frame(width: 40, height: 40)
            .background(Circle().fill(LinearGradient(colors: [.css(0x5145ff), .css(0x3929ff)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.73), lineWidth: 1))
            .shadow(color: .css(0x0954ec, 0.15), radius: 8.5, y: 7)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
