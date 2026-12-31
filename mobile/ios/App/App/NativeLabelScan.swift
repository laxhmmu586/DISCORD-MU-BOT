import SwiftUI
import AVFoundation
import Vision

// MARK: - Scan a label
//
// One camera page for the labels with a barcode and a printed number: the containers of BCU and the
// airline bag tags (Add Rush, LBS Add Bag and Rush Bag, Baggage).

protocol ScanLabel: Equatable, Sendable {
    /// What to hold in the frame.
    static var hint: String { get }
    static var frameHeight: CGFloat { get }
    static func barcode(_ text: String) -> Self?
    static func printed(_ text: String) -> Self?
    /// Why this label cannot be used. The camera stays open and shows it.
    var problem: String? { get }
}

extension ScanLabel {
    var problem: String? { nil }
}

/// A bag tag: ten digits, of which the first is the kind of tag, the next three the airline and the last six
/// the number. 3781123456 is MU123456 in the app.
struct BagTagLabel: ScanLabel {
    static let hint = "Hold the barcode or the 10-digit number of the bag tag in the frame.\n把行李条的条码或 10 位号码放进框里。"
    static let frameHeight: CGFloat = 220

    let airline: String
    let serial: String

    /// Empty for an airline that is not in the list.
    var tag: String { Self.airlines[airline].map { $0 + serial } ?? "" }

    var problem: String? {
        tag.isEmpty ? "Airline \(airline) is not in the list. Please type the tag: the airline's 2 letters and \(serial).\n不认识航空公司代码 \(airline)，请手动输入：两位航司代码加 \(serial)。" : nil
    }

    static func barcode(_ text: String) -> BagTagLabel? { find("^[0-9]([0-9]{3})([0-9]{6})$", text) }

    /// Only a known airline, so a phone number or a part of a ticket number is not taken for a tag.
    static func printed(_ text: String) -> BagTagLabel? {
        find("(?<![0-9])(?<![0-9][ -])[0-9] ?([0-9]{3}) ?([0-9]{6})(?![0-9])", text).flatMap { $0.tag.isEmpty ? nil : $0 }
    }

    private static func find(_ pattern: String, _ text: String) -> BagTagLabel? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let airline = Range(match.range(at: 1), in: text), let serial = Range(match.range(at: 2), in: text) else { return nil }
        return BagTagLabel(airline: String(text[airline]), serial: String(text[serial]))
    }

    /// IATA accounting codes of the airlines at LAX. The same list as CBS_BAG_TAG_AIRLINES in index.js.
    private static let airlines: [String: String] = [
        "001": "AA", "006": "DL", "014": "AC", "016": "UA", "018": "HO", "027": "AS", "036": "Y4", "045": "LA", "047": "TP", "053": "EI",
        "055": "AZ", "057": "AF", "065": "SV", "071": "ET", "074": "KL", "075": "IB", "077": "MS", "079": "PR", "080": "LO", "081": "QF",
        "082": "SN", "086": "NZ", "098": "AI", "105": "AY", "108": "FI", "114": "LY", "117": "SK", "125": "BA", "131": "JL", "134": "AV",
        "139": "AM", "147": "AT", "157": "QR", "160": "CX", "173": "HA", "176": "EK", "177": "MX", "180": "KE", "189": "JX", "202": "TA",
        "205": "NH", "217": "TG", "220": "LH", "230": "CM", "232": "MH", "235": "TK", "244": "TN", "257": "OS", "260": "FJ", "268": "G4",
        "279": "B6", "297": "CI", "324": "SC", "328": "DY", "333": "VB", "337": "SY", "350": "YP", "378": "KX", "422": "F9", "451": "PD",
        "479": "ZH", "487": "NK", "504": "9X", "522": "LF", "526": "WN", "544": "LP", "569": "XE", "607": "EY", "618": "SQ", "695": "BR",
        "722": "TW", "724": "LX", "731": "MF", "738": "VN", "774": "FM", "781": "MU", "784": "CZ", "795": "VA", "838": "WS", "851": "HX",
        "876": "3U", "880": "HU", "881": "DE", "932": "VS", "957": "JJ", "988": "OZ", "999": "CA"
    ]
}

/// The scan icon at the right end of a bag tag field.
struct BagTagScanButton: View {
    let title: String
    var color = Color.css(0x2f79e6)
    let onTag: (String) -> Void
    @State private var scanning = false
    @State private var read: String?

    var body: some View {
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            scanning = true
        } label: {
            Image(systemName: "barcode.viewfinder").font(.system(size: 21, weight: .semibold)).foregroundColor(color)
                .frame(width: 48, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scan " + title)
        // The tag is passed on once the camera page is gone, because it can open another page.
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            guard let tag = read else { return }
            read = nil
            onTag(tag)
        }) {
            LabelScanView<BagTagLabel>(title: title) { read = $0.tag }
        }
    }
}

// MARK: - Camera

private struct LabelCameraError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Reads the barcode, or the printed number when the barcode is scratched.
private final class LabelCamera<Label: ScanLabel>: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onLabel: (@MainActor (Label) -> Void)?
    var onProblem: (@MainActor (String) -> Void)?
    private let queue = DispatchQueue(label: "net.mufcapp.label.camera")
    /// Both outputs report here, one after the other.
    private let frames = DispatchQueue(label: "net.mufcapp.label.frames")
    private var configured = false
    private var lastCode: Label?
    private var last: Label?
    private var done = false

    func start() async throws {
        let refused = LabelCameraError(message: "Camera permission denied. Allow camera access for MUFC in Settings.")
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined: if await !AVCaptureDevice.requestAccess(for: .video) { throw refused }
        default: throw refused
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configure() throws {
        if configured { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw LabelCameraError(message: "No camera available.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        let codes = AVCaptureMetadataOutput()
        let video = AVCaptureVideoDataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard session.canAddInput(input), session.canAddOutput(codes) else { throw LabelCameraError(message: "Unable to start the camera.") }
        session.addInput(input)
        session.addOutput(codes)
        codes.setMetadataObjectsDelegate(self, queue: frames)
        let wanted: [AVMetadataObject.ObjectType] = [.code39, .code39Mod43, .code93, .code128, .interleaved2of5, .itf14, .qr, .dataMatrix]
        codes.metadataObjectTypes = wanted.filter { codes.availableMetadataObjectTypes.contains($0) }
        if session.canAddOutput(video) {
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(self, queue: frames)
            session.addOutput(video)
        }
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }
        configured = true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        let labels = texts.compactMap { Label.barcode($0) }
        guard let label = labels.first(where: { $0.problem == nil }) ?? labels.first else { return }
        // The barcode of a bag tag has no check digit either.
        if label == lastCode { finish(label) } else { lastCode = label }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // The sensor is landscape; the phone is held upright.
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:]).perform([request])
        let texts = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        guard let label = texts.compactMap({ Label.printed($0) }).first else { return }
        // Print has no check digit: two pictures must read the same.
        if label == last { finish(label) } else { last = label }
    }

    private func finish(_ label: Label) {
        guard !done else { return }
        if let problem = label.problem {
            let handler = onProblem
            Task { @MainActor in handler?(problem) }
            return
        }
        done = true
        let handler = onLabel
        Task { @MainActor in handler?(label) }
    }
}

struct LabelScanView<Label: ScanLabel>: View {
    let title: String
    let onLabel: (Label) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = LabelCamera<Label>()
    @State private var problem: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PassportPreview(session: camera.session).ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    Text(title).font(LBSStyle.font(20, .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(Capsule().fill(Color.black.opacity(0.5)))
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .accessibilityLabel("Close")
                }
                Spacer()
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white, lineWidth: 2).frame(height: Label.frameHeight)
                Text(problem ?? Label.hint)
                    .font(LBSStyle.font(15, .semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.6)))
                Spacer()
            }
            .padding(16)
        }
        .task {
            camera.onLabel = { label in
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onLabel(label)
                dismiss()
            }
            camera.onProblem = { problem = $0 }
            do { try await camera.start() } catch { problem = error.localizedDescription }
        }
        .onDisappear { camera.stop() }
    }
}
