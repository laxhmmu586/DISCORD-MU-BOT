import SwiftUI
import UIKit
import AVFoundation
import Vision
import PhotosUI

// Refuse form (Form > Refuse, only in the app): a passenger we did not let board. Staff fill it in
// signed in; the records are on the AUTH page. The passport scan reads the two lines at the
// bottom of the passport's photo page (MRZ) on the phone; no picture of it is kept or sent.

/// Two forms with the same pages: a passenger who was denied boarding, and one who was authorized. An
/// authorization has no type (LAKE), and its record and ticket may be added later on the AUTH page.
enum PassengerForm {
    case denied, authorization

    var title: String { self == .denied ? "DENIED" : "AUTH" }
    /// What the addresses of the server begin with (FORMS in refuseReports.js).
    var base: String { self == .denied ? "/refuse" : "/authorization" }
}

// MARK: - Passport lines (ICAO 9303, TD3)

struct PassportDetails: Equatable {
    var surname = ""
    var given = ""
    var number = ""
    var nationality = ""
    var birthDate = ""
    var expiry = ""

    var name: String { given.isEmpty ? surname : surname + "/" + given }
}

enum PassportMRZ {
    /// The passport in lines of recognised text, when the check digits of number, birth date and expiry are right.
    static func read(_ texts: [String]) -> PassportDetails? {
        let lines = texts.map(clean).filter { $0.count >= 28 }
        for (index, line) in lines.enumerated() {
            guard var details = second(line) else { continue }
            // The name line is the one above; other text may stand between them.
            guard let names = lines[..<index].reversed().compactMap(first).first ?? lines[(index + 1)...].compactMap(first).first else { continue }
            details.surname = names.surname
            details.given = names.given
            return details
        }
        return nil
    }

    private static func clean(_ text: String) -> String {
        var out = ""
        for character in text.uppercased() {
            switch character {
            case "«", "≪", "《": out += "<<"
            case "‹", "〈", "＜": out += "<"
            case "<", "A"..."Z", "0"..."9": out.append(character)
            default: break
            }
        }
        return out
    }

    /// P<CHNTESTING<<SAMPLE<<<…
    private static func first(_ line: String) -> (surname: String, given: String)? {
        guard line.hasPrefix("P"), line.contains("<<") else { return nil }
        let parts = letters(String(line.dropFirst(5))).components(separatedBy: "<<")
        let words = parts.map { $0.split(separator: "<").joined(separator: " ") }
        guard let surname = words.first, !surname.isEmpty else { return nil }
        return (surname, words.count > 1 ? words[1] : "")
    }

    /// Number 1-9, check 10, nationality 11-13, birth 14-19, check 20, sex 21, expiry 22-27, check 28.
    private static func second(_ line: String) -> PassportDetails? {
        let c = Array(line)
        guard c.count >= 28 else { return nil }
        func part(_ from: Int, _ to: Int) -> String { String(c[from..<to]) }
        let birth = digits(part(13, 19)), expiry = digits(part(21, 27))
        guard check(birth) == digits(part(19, 20)), check(expiry) == digits(part(27, 28)),
              let born = date(birth, past: true), let expires = date(expiry, past: false) else { return nil }
        // The letter O and the digit 0 look alike: take the reading whose check digit fits.
        let printed = part(0, 9), digit = digits(part(9, 10))
        let readings = [printed, String(printed.prefix(1)) + digits(String(printed.dropFirst())), digits(printed)]
        guard let number = readings.first(where: { check($0) == digit }) else { return nil }
        return PassportDetails(number: number.replacingOccurrences(of: "<", with: ""),
                               nationality: letters(part(10, 13)).replacingOccurrences(of: "<", with: ""),
                               birthDate: born, expiry: expires)
    }

    private static func digits(_ text: String) -> String {
        let similar: [Character: Character] = ["O": "0", "Q": "0", "D": "0", "I": "1", "L": "1", "Z": "2", "S": "5", "G": "6", "B": "8"]
        return String(text.map { similar[$0] ?? $0 })
    }

    private static func letters(_ text: String) -> String {
        let similar: [Character: Character] = ["0": "O", "1": "I", "2": "Z", "5": "S", "6": "G", "8": "B"]
        return String(text.map { similar[$0] ?? $0 })
    }

    static func check(_ text: String) -> String {
        let weights = [7, 3, 1]
        var sum = 0
        for (index, character) in text.enumerated() {
            guard let ascii = character.asciiValue else { return "" }
            let value: Int
            switch ascii {
            case 48...57: value = Int(ascii) - 48
            case 65...90: value = Int(ascii) - 55
            case 60: value = 0
            default: return ""
            }
            sum += value * weights[index % 3]
        }
        return String(sum % 10)
    }

    /// YYMMDD as YYYY-MM-DD; a birth date is never in the future.
    private static func date(_ text: String, past: Bool) -> String? {
        guard text.count == 6, let value = Int(text) else { return nil }
        let year = value / 10000, month = value / 100 % 100, day = value % 100
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        let now = Calendar(identifier: .gregorian).component(.year, from: Date()) % 100
        return String(format: "%04d-%02d-%02d", past && year > now ? 1900 + year : 2000 + year, month, day)
    }
}

// MARK: - Camera

private struct RefuseError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private final class PassportCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onPassport: (@MainActor (PassportDetails) -> Void)?
    private let queue = DispatchQueue(label: "net.mufcapp.passport.camera")
    private let frames = DispatchQueue(label: "net.mufcapp.passport.frames")
    private var configured = false
    private var last: PassportDetails?
    private var done = false

    func start() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted { throw RefuseError("Camera permission denied.") }
        default:
            throw RefuseError("Camera permission denied. Allow camera access for MUFC in Settings.")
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
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configure() throws {
        if configured { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video) else {
            throw RefuseError("No camera available.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        let video = AVCaptureVideoDataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard session.canAddInput(input), session.canAddOutput(video) else { throw RefuseError("Unable to start the camera.") }
        session.addInput(input)
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        video.setSampleBufferDelegate(self, queue: frames)
        session.addOutput(video)
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }
        configured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // The sensor is landscape; the phone is held upright.
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:]).perform([request])
        // Top to bottom (Vision counts from the bottom).
        let texts = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { $0.topCandidates(1).first?.string }
        guard let details = PassportMRZ.read(texts) else { return }
        // The name has no check digit: two pictures must read the same.
        guard details == last else { last = details; return }
        done = true
        let handler = onPassport
        Task { @MainActor in handler?(details) }
    }
}

final class PassportPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}

/// Also used by the scanner of BCU.
struct PassportPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PassportPreviewUIView {
        let view = PassportPreviewUIView()
        view.previewLayer?.videoGravity = .resizeAspectFill
        view.previewLayer?.session = session
        return view
    }

    func updateUIView(_ view: PassportPreviewUIView, context: Context) {}
}

/// Also used by the 240 form.
struct PassportScanView: View {
    let onPassport: (PassportDetails) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = PassportCamera()
    @State private var problem: String?

    init(onPassport: @escaping (PassportDetails) -> Void) { self.onPassport = onPassport }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PassportPreview(session: camera.session).ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .accessibilityLabel("Close")
                }
                Spacer()
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white, lineWidth: 2)
                    .frame(height: 90)
                Text(problem ?? "Hold the two lines at the bottom of the passport photo page in the frame.\n把护照照片页最下面的两行字放进框里。")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.6)))
                Spacer()
            }
            .padding(16)
        }
        .task {
            camera.onPassport = { details in
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onPassport(details)
                dismiss()
            }
            do { try await camera.start() } catch { problem = error.localizedDescription }
        }
        .onDisappear { camera.stop() }
    }
}

/// Photos of a Refuse record as they are sent: at most 1600 px, JPEG.
enum RefuseImage {
    static func jpeg(_ image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, 1600 / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.72) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func load(_ items: [PhotosPickerItem]) async -> [UIImage] {
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { images.append(image) }
        }
        return images
    }
}

// MARK: - Text of an Eterm screen

/// Reads a photo of an Eterm screen on the phone, and puts the words back in their lines and columns.
/// The photo is not kept.
enum ScreenText {
    private struct Piece {
        var text: String
        var left: CGPoint
        var right: CGPoint
        var height: CGFloat
        var width: CGFloat { right.x - left.x }
        /// A short word says little about the direction of its line.
        var slope: CGFloat { text.count >= 8 && width > 0 ? (right.y - left.y) / width : 0 }
    }

    static func read(_ image: UIImage) async -> String {
        guard let picture = image.cgImage else { return "" }
        let orientation = orientation(of: image)
        return await Task.detached(priority: .userInitiated) { () -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            // A line of the screen is about 1/40 of the photo.
            request.minimumTextHeight = 0.006
            try? VNImageRequestHandler(cgImage: picture, orientation: orientation, options: [:]).perform([request])
            let turned = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
            let size = turned ? CGSize(width: picture.height, height: picture.width) : CGSize(width: picture.width, height: picture.height)
            return hideCards(tidy(layout((request.results ?? []).compactMap { piece($0, size) })))
        }.value
    }

    private static func orientation(of image: UIImage) -> CGImagePropertyOrientation {
        switch image.imageOrientation {
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        default: return .up
        }
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    /// One read text, with the wide gaps between its words as spaces again.
    private static func piece(_ observation: VNRecognizedTextObservation, _ size: CGSize) -> Piece? {
        guard let read = observation.topCandidates(1).first else { return nil }
        let words = read.string.split(separator: " ")
        guard !words.isEmpty else { return nil }
        let boxes = words.map { word -> CGRect? in
            guard let box = try? read.boundingBox(for: word.startIndex..<word.endIndex) else { return nil }
            return box.boundingBox
        }
        let letters = zip(words, boxes).compactMap { word, box in box.map { $0.width / CGFloat(word.count) } }
        var text = String(words[0])
        for index in words.indices.dropFirst() {
            var spaces = 1
            if let before = boxes[index - 1], let box = boxes[index], let letter = median(letters), letter > 0 {
                let gap = (box.minX - before.maxX) / letter
                // The boxes are a little wider than the words. After a stroke the reader sees spaces that are not there.
                spaces = gap < 0.55 && words[index - 1].hasSuffix("/") ? 0 : min(60, max(1, Int((gap + 0.6).rounded())))
            }
            text += String(repeating: " ", count: spaces) + words[index]
        }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2 * size.width, y: (1 - (a.y + b.y) / 2) * size.height)
        }
        return Piece(text: text, left: middle(observation.topLeft, observation.bottomLeft), right: middle(observation.topRight, observation.bottomRight),
                     height: abs(observation.topLeft.y - observation.bottomLeft.y) * size.height)
    }

    private static func layout(_ found: [Piece]) -> String {
        guard !found.isEmpty else { return "" }
        // Turn a photo that was held at an angle.
        let angle = atan(median(found.filter { $0.text.count >= 8 }.map(\.slope)) ?? 0)
        func turn(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * cos(angle) + p.y * sin(angle), y: p.y * cos(angle) - p.x * sin(angle)) }
        let pieces = found.map { Piece(text: $0.text, left: turn($0.left), right: turn($0.right), height: $0.height) }.sorted { $0.left.x < $1.left.x }
        let height = median(pieces.map(\.height)) ?? 1

        // From left to right, each text goes on the line that runs to it.
        var lines: [[Piece]] = []
        for piece in pieces {
            var best: (index: Int, distance: CGFloat)?
            for (index, line) in lines.enumerated() {
                guard let last = line.last, piece.left.x > last.right.x - height * 0.5 else { continue }
                let distance = abs(last.right.y + last.slope * (piece.left.x - last.right.x) - piece.left.y)
                if distance < height * 0.55, distance < best?.distance ?? .infinity { best = (index, distance) }
            }
            if let best = best { lines[best.index].append(piece) } else { lines.append([piece]) }
        }
        lines.sort { $0[0].left.y < $1[0].left.y }
        lines = withoutMenus(lines)
        guard !lines.isEmpty else { return "" }

        let all = lines.flatMap { $0 }
        let letter = max(1, median(all.filter { $0.text.count >= 4 }.map { $0.width / CGFloat($0.text.count) }) ?? height * 0.6)
        // The left edge of the screen: seen from the side it leans.
        let edge = margin(lines.map { $0[0].left }, letter)
        let start = lines.map { $0[0].left.x - edge * $0[0].left.y }.min() ?? 0
        let pitch = median(zip(lines.dropFirst(), lines).map { $0[0].left.y - $1[0].left.y }) ?? height
        var rows: [String] = []
        var y: CGFloat?
        for line in lines {
            if let y = y, pitch > 0 {
                let empty = Int(((line[0].left.y - y) / pitch).rounded()) - 1
                rows += Array(repeating: "", count: min(2, max(0, empty)))
            }
            y = line[0].left.y
            var row = ""
            for piece in line {
                let column = max(0, Int(((piece.left.x - edge * line[0].left.y - start) / letter - 0.15).rounded()))
                let target = row.isEmpty ? column : max(column, row.count + 1)
                row += String(repeating: " ", count: min(120, max(0, target - row.count))) + piece.text
            }
            rows.append(row)
        }
        return rows.joined(separator: "\n")
    }

    /// How far the left edge moves to the side for each step down: the line through two line starts
    /// that most others start on, with none to the left of it.
    private static func margin(_ starts: [CGPoint], _ letter: CGFloat) -> CGFloat {
        var best: (slope: CGFloat, count: Int) = (0, 0)
        for (index, a) in starts.enumerated() {
            for b in starts[(index + 1)...] where abs(b.y - a.y) > 1 {
                let slope = (b.x - a.x) / (b.y - a.y)
                guard abs(slope) < 0.3 else { continue }
                let offsets = starts.map { $0.x - a.x - slope * ($0.y - a.y) }
                guard !offsets.contains(where: { $0 < -letter * 0.6 }) else { continue }
                let count = offsets.filter { $0 < letter * 0.4 }.count
                if count > best.count || count == best.count && abs(slope) < abs(best.slope) { best = (slope, count) }
            }
        }
        return best.count >= 3 ? best.slope : 0
    }

    /// The title, menus and buttons of the Eterm window are not part of the text.
    private static func withoutMenus(_ lines: [[Piece]]) -> [[Piece]] {
        let menus: Set<String> = ["FILE", "EDIT", "NETWORK", "VIEW", "SETTINGS", "TOOLS", "WINDOW", "HELP"]
        func words(_ line: [Piece]) -> [String] { line.flatMap { $0.text.uppercased().split(separator: " ").map(String.init) } }
        guard let menu = lines.firstIndex(where: { menus.intersection(words($0)).count >= 3 }) else { return lines }
        var rest = Array(lines[(menu + 1)...])
        if let next = rest.first {
            let buttons = words(next)
            if buttons.joined().contains("123456") || buttons.count >= 3 && buttons.allSatisfy({ $0.count <= 3 }) { rest.removeFirst() }
        }
        return rest
    }

    private static let digits: [Character: Character] = ["O": "0", "Q": "0", "D": "0", "I": "1", "L": "1", "S": "5", "B": "8"]

    /// Eterm writes capitals only, and a zero with a stroke; a ticket number has digits only.
    private static func tidy(_ text: String) -> String {
        replace("(?<![0-9])781-?[0-9OQDILSB]{10}(?![0-9A-Z])", in: text.uppercased().replacingOccurrences(of: "Ø", with: "0").replacingOccurrences(of: "›", with: ">")) { run in
            String(run.map { digits[$0] ?? $0 })
        }
    }

    private static func replace(_ pattern: String, in text: String, _ change: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let out = NSMutableString(string: text)
        for match in regex.matches(in: text, range: NSRange(location: 0, length: out.length)).reversed() {
            out.replaceCharacters(in: match.range, with: change(out.substring(with: match.range)))
        }
        return out as String
    }

    /// Card numbers keep their first and last four digits. The same rules as hideCards in refuseReports.js.
    static func hideCards(_ text: String) -> String {
        func number(_ run: String) -> [Int] { run.compactMap { $0.isASCII ? $0.wholeNumberValue : nil } }
        func isCard(_ run: String) -> Bool {
            let all = number(run)
            guard let first = all.first, (2...6).contains(first) else { return false }
            let sum = all.reversed().enumerated().reduce(0) { total, item in
                let value = item.offset % 2 == 1 ? item.element * 2 : item.element
                return total + (value > 9 ? value - 9 : value)
            }
            return sum % 10 == 0
        }
        func has(_ pattern: String, _ run: String) -> Bool { run.range(of: pattern, options: .regularExpression) != nil }
        func hide(_ run: String) -> String {
            var characters = Array(run)
            let places = characters.indices.filter { characters[$0].isASCII && (characters[$0].isLetter || characters[$0].isNumber) }
            for place in places.dropFirst(4).dropLast(4) { characters[place] = "X" }
            return String(characters)
        }
        // In one piece; a few digits may have been read as letters.
        let whole = replace("(?<![0-9])[0-9][0-9OQDILBSZGoqdilbszg]{13,18}(?![0-9])", in: text) { run in
            number(run).count < 12 || has("^[0-9]{13}(?![0-9])", run) ? run : hide(run)
        }
        // In groups, then broken over two lines.
        let groups = replace("(?<![0-9])[0-9](?:[ -]?[0-9]){13,18}(?![0-9])", in: whole) { run in
            has("^[2-6][0-9]{3}([ -][0-9]{4}){3}", run) || isCard(run) ? hide(run) : run
        }
        return replace("(?<![0-9])[0-9](?:(?:[ -]|\\n[ |/]*)?[0-9]){13,18}(?![0-9])", in: groups) { run in isCard(run) ? hide(run) : run }
    }
}

/// The text as on the screen, to correct: a long line does not wrap, it is reached by moving sideways.
struct ScreenTextEditor: View {
    @Binding var text: String
    let label: String

    var body: some View {
        let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let lines = text.components(separatedBy: "\n")
        let letter = ("0" as NSString).size(withAttributes: [.font: font]).width
        let columns = max(44, (lines.map(\.count).max() ?? 0) + 2)
        return ScrollView(.horizontal) {
            TextEditor(text: $text)
                .font(Font(font))
                .foregroundColor(.css(0x4be36b))
                .tint(.css(0x4be36b))
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .accessibilityLabel("\(label) text")
                .frame(width: CGFloat(columns) * letter + 24, height: CGFloat(lines.count + 1) * (font.lineHeight + 1) + 20)
                .padding(4)
        }
        .background(Color.css(0x10151c))
        .clipShape(RoundedRectangle(cornerRadius: 13))
    }
}

// MARK: - Model

private enum RefuseField: String, CaseIterable, Hashable {
    case flightNo, passenger, passportNumber, nationality, birthDate, passportExpiry, reason, remark

    var label: String {
        switch self {
        case .flightNo: return "Flight"
        case .passenger: return "Passenger name"
        case .passportNumber: return "Passport number"
        case .nationality: return "Nationality"
        case .birthDate: return "Date of birth"
        case .passportExpiry: return "Passport expiry"
        case .reason: return "Reason"
        case .remark: return "Remark"
        }
    }

    var placeholder: String {
        switch self {
        case .flightNo: return "MU586"
        case .passenger: return "SURNAME/GIVEN"
        case .nationality: return "CHN"
        case .birthDate, .passportExpiry: return "YYYY-MM-DD"
        default: return ""
        }
    }

    var limit: Int {
        switch self {
        case .flightNo, .birthDate, .passportExpiry: return 10
        case .nationality: return 3
        case .passportNumber: return 20
        case .passenger: return 160
        case .reason: return 500
        case .remark: return 1000
        }
    }
}

/// The pages of the form, in order.
private enum RefuseStep: Int, CaseIterable {
    case passenger, record, ticket, reason

    /// Where the text of an Eterm screen is filled in: the name of it for the server.
    var textField: String? {
        switch self {
        case .record: return "recordText"
        case .ticket: return "ticketText"
        case .passenger, .reason: return nil
        }
    }
}

/// Denied at the counter or at the gate: the last page asks for the reason. Late: for the time at
/// the counter; the ticket is on the page before. The names are those of the server.
private enum RefuseKind: String, CaseIterable {
    case counter, late, gate

    var title: String { rawValue.capitalized }
}

private struct RefusePhoto: Identifiable {
    let id = UUID()
    let image: UIImage
    let data: Data
}

@MainActor
private final class RefuseModel: ObservableObject {
    static let maxPhotos = 4
    static let maxText = 8000
    let form: PassengerForm

    init(form: PassengerForm) { self.form = form }

    @Published var step = RefuseStep.passenger
    @Published var date = Date()
    @Published var values: [RefuseField: String] = [.flightNo: "MU586"]
    /// The attachments.
    @Published var photos: [RefusePhoto] = []
    /// The text of the record and of the ticket.
    @Published var texts: [RefuseStep: String] = [:]
    /// Nothing is chosen at first, and no time: neither may be sent by mistake.
    @Published var kind: RefuseKind?
    @Published var counterTime: Date?
    @Published var reading = false
    @Published var error: String?
    @Published var sending = false
    @Published var saved = false
    /// The same id when a form is sent again, so that it is saved once.
    private var id = UUID().uuidString.lowercased()

    func text(_ field: RefuseField) -> String { (values[field] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    func set(_ field: RefuseField, _ value: String) {
        values[field] = String((field == .remark || field == .reason ? value : value.uppercased()).prefix(field.limit))
    }

    func fill(_ passport: PassportDetails) {
        set(.passenger, passport.name)
        set(.passportNumber, passport.number)
        set(.nationality, passport.nationality)
        set(.birthDate, passport.birthDate)
        set(.passportExpiry, passport.expiry)
    }

    /// The photo becomes an attachment, or the text of the record or the ticket.
    func add(_ image: UIImage, to step: RefuseStep) async {
        guard step.textField == nil else { return await read(image, for: step) }
        guard photos.count < Self.maxPhotos, let data = RefuseImage.jpeg(image), let small = UIImage(data: data) else { return }
        photos.append(RefusePhoto(image: small, data: data))
        error = nil
    }

    /// A second photo, of the next page of the screen, goes below the first.
    private func read(_ image: UIImage, for step: RefuseStep) async {
        reading = true
        defer { reading = false }
        let found = await ScreenText.read(image)
        guard !found.isEmpty else {
            error = "No text could be read. Hold the phone straight in front of the screen and take the photo again."
            return
        }
        texts[step] = String((text(of: step).isEmpty ? found : texts[step, default: ""] + "\n\n" + found).prefix(Self.maxText))
        error = nil
    }

    func text(of step: RefuseStep) -> String { texts[step, default: ""].trimmingCharacters(in: .whitespacesAndNewlines) }

    /// It does not stop the form.
    func lacksTicketNumber(_ step: RefuseStep) -> Bool {
        step == .ticket && text(of: step).range(of: "(?<![0-9])[0-9]{3}-?[0-9]{10}(?![0-9])", options: .regularExpression) == nil
    }

    func choose(_ kind: RefuseKind) {
        self.kind = kind
        error = nil
    }

    func remove(_ photo: RefusePhoto) {
        photos.removeAll { $0.id == photo.id }
    }

    func add(_ items: [PhotosPickerItem], to step: RefuseStep) async {
        for image in await RefuseImage.load(items) { await add(image, to: step) }
    }

    private static func ymd(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func hourMinute(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    func next() {
        error = problem(on: step)
        guard error == nil, let next = RefuseStep(rawValue: step.rawValue + 1) else { return }
        step = next
    }

    func back() {
        guard !sending, let previous = RefuseStep(rawValue: step.rawValue - 1) else { return }
        error = nil
        step = previous
    }

    private func problem(on step: RefuseStep) -> String? {
        func matches(_ field: RefuseField, _ pattern: String) -> Bool { text(field).range(of: pattern, options: .regularExpression) != nil }
        switch step {
        case .passenger:
            if !matches(.flightNo, "^MU[0-9]{3,4}$") { return "Enter the flight number, for example MU586." }
            if text(.passenger).isEmpty { return "Enter the passenger name." }
            for field in [RefuseField.birthDate, .passportExpiry] where !text(field).isEmpty && !matches(field, "^[0-9]{4}-[0-9]{2}-[0-9]{2}$") {
                return "\(field.label): write it as YYYY-MM-DD."
            }
        case .record:
            if form == .denied, text(of: step).isEmpty { return "Take a photo of the record." }
        case .ticket:
            if form == .denied, text(of: step).isEmpty { return "Take a photo of the ticket." }
        case .reason:
            if form == .authorization { return text(.reason).isEmpty ? "Enter the reason." : nil }
            switch kind {
            case nil: return "Choose Counter, Late or Gate."
            case .counter, .gate:
                if text(.reason).isEmpty { return "Enter the reason." }
            case .late:
                if counterTime == nil { return "Enter the time at the counter." }
            }
        }
        return nil
    }

    func submit() async {
        guard !sending else { return }
        // The pages before this one were checked by Next.
        error = problem(on: .reason)
        guard error == nil else { return }
        sending = true
        defer { sending = false }
        var body: [String: Any] = ["id": id, "date": Self.ymd(date), "photos": photos.map { ["contentBase64": $0.data.base64EncodedString()] }]
        for step in RefuseStep.allCases {
            if let field = step.textField { body[field] = ScreenText.hideCards(texts[step, default: ""]) }
        }
        for field in RefuseField.allCases { body[field.rawValue] = text(field) }
        body["kind"] = kind?.rawValue
        // A reason written before Late was chosen is not sent.
        if kind == .late {
            body["reason"] = nil
            body["counterTime"] = counterTime.map(Self.hourMinute)
        }
        do {
            try await NativeAPI.request(form.base + "-submissions", method: "POST", json: body).check("The form could not be saved.")
            id = UUID().uuidString.lowercased()
            // The next passenger is mostly on the same flight.
            values = [.flightNo: text(.flightNo)]
            photos = []
            texts = [:]
            kind = nil
            counterTime = nil
            step = .passenger
            saved = true
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Page

struct NativeRefuseView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model: RefuseModel
    @FocusState private var focus: RefuseField?
    @State private var scanning = false
    @State private var showCamera = false
    @State private var picked: [PhotosPickerItem] = []

    private let ink = Color.css(0x092352)
    private let muted = Color.css(0x49658c)

    init(nav: WebNavigator, form: PassengerForm = .denied) {
        self.nav = nav
        _model = StateObject(wrappedValue: RefuseModel(form: form))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                switch model.step {
                case .passenger: passengerPage
                case .record: section { textPage("Record") }
                case .ticket: section { textPage("Ticket") }
                case .reason:
                    if model.form == .denied { kindChoice }
                    if model.kind != nil || model.form == .authorization {
                        section {
                            if model.kind == .late {
                                counterTime
                            } else {
                                longInput(.reason, required: true)
                            }
                            longInput(.remark)
                        }
                        section { attachments }
                    }
                }
                if let error = model.error {
                    Text(error).font(.system(size: 14, weight: .semibold)).foregroundColor(.css(0xb42318))
                        .fixedSize(horizontal: false, vertical: true)
                }
                mainButton
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        // Each page starts at its top.
        .id(model.step)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.css(0xf8f7f3).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .fullScreenCover(isPresented: $scanning) { PassportScanView { model.fill($0) } }
        .background {
            // A second cover needs a view of its own.
            Color.clear.fullScreenCover(isPresented: $showCamera) {
                MissFlightCameraPicker(onImage: { image in
                    let step = model.step
                    Task { await model.add(image, to: step) }
                }, onDone: { showCamera = false }).ignoresSafeArea()
            }
        }
        .onChange(of: picked) { items in
            guard !items.isEmpty else { return }
            picked = []
            let step = model.step
            Task { await model.add(items, to: step) }
        }
        .alert("Saved", isPresented: $model.saved) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The record is on the AUTH page, under \(model.form.title).")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                focus = nil
                if model.step == .passenger { nav.load(path: "/forms.html") } else { model.back() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left").font(.system(size: 13, weight: .medium))
                    Text(model.step == .passenger ? "Form" : "Back").font(.system(size: 14))
                }
                .foregroundColor(muted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text(model.form.title).font(.system(size: 26, weight: .bold)).foregroundColor(ink).accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                ForEach(RefuseStep.allCases, id: \.self) { step in
                    Capsule().fill(step.rawValue <= model.step.rawValue ? Color.css(0x183d6a) : Color.css(0x7896c5, 0.3)).frame(height: 4)
                }
            }
            .padding(.top, 8)
            .accessibilityElement()
            .accessibilityLabel("Step \(model.step.rawValue + 1) of \(RefuseStep.allCases.count)")
        }
    }

    private var passengerPage: some View {
        Group {
            scanButton
            section {
                HStack(alignment: .top, spacing: 12) {
                    input(.flightNo, required: true)
                    labelled("Date", required: true) {
                        DatePicker("", selection: $model.date, displayedComponents: .date)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    }
                }
            }
            // What the passport scan fills in, together.
            section {
                input(.passenger, required: true)
                HStack(alignment: .top, spacing: 12) { input(.passportNumber); input(.nationality).frame(width: 110) }
                HStack(alignment: .top, spacing: 12) { input(.birthDate); input(.passportExpiry) }
            }
        }
    }

    private var kindChoice: some View {
        labelled("Type", required: true) {
            HStack(spacing: 10) {
                ForEach(RefuseKind.allCases, id: \.self) { kind in
                    let isOn = model.kind == kind
                    Button { focus = nil; model.choose(kind) } label: {
                        Text(kind.title).font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundColor(isOn ? .white : ink)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(RoundedRectangle(cornerRadius: 14).fill(isOn ? Color.css(0x183d6a) : Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0x7896c5, 0.4), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.sending)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    /// Empty until it is tapped, then the time of now, to be corrected.
    private var counterTime: some View {
        labelled("Time at the counter", required: true) {
            if let time = model.counterTime {
                DatePicker("", selection: Binding(get: { time }, set: { model.counterTime = $0 }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    // 24 hours, as on the flights.
                    .environment(\.locale, Locale(identifier: "en_GB"))
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .accessibilityLabel("Time at the counter")
            } else {
                Button { focus = nil; model.counterTime = Date() } label: {
                    Label("Set time", systemImage: "clock")
                        .font(.system(size: 16, weight: .medium)).foregroundColor(ink)
                        .padding(.horizontal, 13)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .background(box)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var scanButton: some View {
        wideButton("Scan passport", "text.viewfinder") { scanning = true }
    }

    /// A camera button over the whole width: Scan passport, and the photo of the record and the ticket.
    private func wideButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { focus = nil; action() } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.css(0xe3edfb)))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0x92b3e0), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var box: some View {
        RoundedRectangle(cornerRadius: 13).fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.css(0x7896c5, 0.4), lineWidth: 1))
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white, lineWidth: 1))
            .shadow(color: .css(0x2b60b8, 0.09), radius: 12, x: 0, y: 8)
    }

    private func labelled<Content: View>(_ label: String, required: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            (Text(label) + Text(required ? " *" : "").foregroundColor(.css(0xdc2538)))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding(_ field: RefuseField) -> Binding<String> {
        Binding(get: { model.values[field] ?? "" }, set: { model.set(field, $0) })
    }

    private func input(_ field: RefuseField, required: Bool = false) -> some View {
        labelled(field.label, required: required) {
            TextField("", text: binding(field), prompt: Text(field.placeholder).foregroundColor(.css(0x9aabc4)))
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(ink)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType([.birthDate, .passportExpiry].contains(field) ? .numbersAndPunctuation : .default)
                .focused($focus, equals: field)
                .accessibilityLabel(field.label)
                .padding(.horizontal, 13)
                .frame(minHeight: 48)
                .background(box)
        }
    }

    /// Reason and Remark: free text, grows with the lines.
    private func longInput(_ field: RefuseField, required: Bool = false) -> some View {
        labelled(field.label, required: required) {
            TextField("", text: binding(field), axis: .vertical)
                .lineLimit(2...6)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(ink)
                .focused($focus, equals: field)
                .accessibilityLabel(field.label)
                .padding(13)
                .background(box)
        }
    }

    /// The record or the ticket: a photo of the screen, read into text that can be corrected.
    private func textPage(_ label: String) -> some View {
        let step = model.step
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                (Text(label) + Text(model.form == .denied ? " *" : "").foregroundColor(.css(0xdc2538)))
                    .font(.system(size: 22, weight: .bold)).foregroundColor(ink)
                Spacer(minLength: 0)
                if !model.reading, !model.text(of: step).isEmpty {
                    Button("Clear") { model.texts[step] = nil }
                        .font(.system(size: 15, weight: .semibold)).foregroundColor(.css(0xb42318))
                        .frame(minWidth: 44)
                }
            }
            .frame(minHeight: 44)
            if model.reading {
                ProgressView("Reading…").frame(maxWidth: .infinity, minHeight: 50)
            } else if UIImagePickerController.isSourceTypeAvailable(.camera) {
                // The camera only, no photo library. Another photo is added below the text.
                wideButton(model.text(of: step).isEmpty ? "Take photo" : "Add another photo", "camera.fill") { showCamera = true }
            }
            if !model.text(of: step).isEmpty {
                ScreenTextEditor(text: Binding(get: { model.texts[step, default: ""] }, set: { model.texts[step] = String($0.prefix(RefuseModel.maxText)) }), label: label)
                if model.lacksTicketNumber(step) {
                    Text("There is no 13-digit ticket number in this text.").font(.system(size: 13, weight: .semibold)).foregroundColor(.css(0xa15c00))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Other photos, below the reason.
    private var attachments: some View {
        let limit = RefuseModel.maxPhotos
        return labelled("Attachments (\(model.photos.count)/\(limit))") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.photos) { photo in
                        Image(uiImage: photo.image).resizable().scaledToFill()
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(alignment: .topTrailing) { removeButton(photo) }
                    }
                    if model.photos.count < limit { photoButtons(left: limit - model.photos.count) }
                }
            }
        }
    }

    private func removeButton(_ photo: RefusePhoto) -> some View {
        Button { model.remove(photo) } label: {
            Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                .symbolRenderingMode(.palette).foregroundStyle(Color.white, Color.css(0xc52238))
        }
        .buttonStyle(.plain)
        .disabled(model.sending)
        .accessibilityLabel("Remove photo")
    }

    @ViewBuilder private func photoButtons(left: Int) -> some View {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button { focus = nil; showCamera = true } label: { photoTile("camera.fill") }
                .buttonStyle(.plain).disabled(model.sending).accessibilityLabel("Take photo")
        }
        PhotosPicker(selection: $picked, maxSelectionCount: left, matching: .images, preferredItemEncoding: .compatible) {
            photoTile("photo.on.rectangle")
        }
        .buttonStyle(.plain).disabled(model.sending).accessibilityLabel("Choose photos")
    }

    private func photoTile(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 22)).foregroundColor(muted)
            .frame(width: 76, height: 76)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xeaf2fd)))
            .contentShape(Rectangle())
    }

    /// Next, and Submit on the last page. Skip: an authorization goes on without a record or a ticket.
    private var mainButton: some View {
        let isLast = model.step == .reason
        let skips = model.form == .authorization && model.step.textField != nil && model.text(of: model.step).isEmpty
        return Button {
            focus = nil
            if isLast { Task { await model.submit() } } else { model.next() }
        } label: {
            Text(skips ? "Skip" : !isLast ? "Next" : model.sending ? "Saving…" : "Submit")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)], startPoint: .top, endPoint: .bottom)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.sending || model.reading)
        .opacity(model.sending || model.reading ? 0.55 : 1)
    }
}
