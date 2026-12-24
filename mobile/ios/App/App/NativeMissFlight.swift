import SwiftUI
import UIKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

// Native "MISS FLT" page: public/public/contact-form.html (+ cbs-data.js submit overlay and
// attachment-drop.js hint) as the app shows it at phone width: header hidden (AppStyle
// `html.mufc-form`), pearl-white canvas, aviation-glass card and inputs, mufc-primary submit.

// MARK: - Look (aviation-glass.css / pearl-white.css / inline styles at <= 600px)

private enum MissFlightStyle {
    static let canvas = Color.css(0xf8f7f3)          // pearl-white page
    static let ink = Color.css(0x092352)             // --ink / --navy on .aviation-page
    static let muted = Color.css(0x49658c)           // --muted on .aviation-page
    static let required = Color.css(0xdc2538)        // :root --red
    static let error = Color.css(0xb42318)           // #status.error
    static let placeholder = Color.css(0x617da4)
    static let inputBorder = Color.css(0x7896c5, 0x38 / 255)
    static let dashed = Color.css(0x92b3e0, 0x5c / 255)
    static let tileDashed = Color.css(0xc5d5e7)
    static let dash = StrokeStyle(lineWidth: 1, dash: [3, 3])
}

// MARK: - Data

private enum MissFlightField: String, CaseIterable, Hashable {
    // Same names and order as the form's inputs (the date comes first and always has a value).
    case flightNo, name, seatNumber, ticketNumber, email, phone

    var maxLength: Int {
        switch self {
        case .flightNo: return 6
        case .name: return 160
        case .seatNumber: return 20
        case .ticketNumber: return 40
        case .email: return 160
        case .phone: return 80
        }
    }
}

/// A picked file as the web page holds it (File: name, type, bytes).
private struct MissFlightRaw: Sendable {
    let filename: String
    let mimeType: String
    let data: Data
}

/// One `attachments[]` item of the request body.
private struct MissFlightEncoded: Sendable {
    let filename: String
    let mimeType: String
    let base64: String
}

private struct MissFlightAttachment: Identifiable {
    let id = UUID()
    let raw: MissFlightRaw
    let thumbnail: UIImage?
    var isImage: Bool { raw.mimeType.hasPrefix("image/") }
}

private struct MissFlightError: Error {
    let message: String
}

private enum MissFlightImages {
    /// Small preview (the web shows the picked file itself, object-fit: cover).
    static func thumbnail(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 480
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// fileToAttachment(): images are redrawn at most 1600 px on the long side as JPEG 0.72;
    /// other files are sent as they are. The filename is kept.
    static func encode(_ raw: MissFlightRaw) -> MissFlightEncoded {
        if raw.mimeType.hasPrefix("image/"), let image = UIImage(data: raw.data),
           image.size.width > 0, image.size.height > 0 {
            let scale = min(1, 1600 / max(image.size.width, image.size.height))
            let size = CGSize(width: max(1, (image.size.width * scale).rounded()),
                              height: max(1, (image.size.height * scale).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            let jpeg = renderer.jpegData(withCompressionQuality: 0.72) { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            return MissFlightEncoded(filename: raw.filename, mimeType: "image/jpeg", base64: jpeg.base64EncodedString())
        }
        return MissFlightEncoded(filename: raw.filename, mimeType: raw.mimeType, base64: raw.data.base64EncodedString())
    }

    /// The real format of photo-library data (the picker may hand over JPEG for a HEIC photo).
    static func sniff(_ data: Data, fallback: UTType?) -> (mime: String, ext: String) {
        let bytes = [UInt8](data.prefix(4))
        if bytes.count >= 2, bytes[0] == 0xff, bytes[1] == 0xd8 { return ("image/jpeg", "jpg") }
        if bytes.count >= 4, bytes == [0x89, 0x50, 0x4e, 0x47] { return ("image/png", "png") }
        if bytes.count >= 4, bytes == [0x47, 0x49, 0x46, 0x38] { return ("image/gif", "gif") }
        return (fallback?.preferredMIMEType ?? "image/jpeg", fallback?.preferredFilenameExtension ?? "jpg")
    }
}

@MainActor
private final class MissFlightModel: ObservableObject {
    @Published var language = "zh-CN"            // <html lang="zh-CN"> by default
    @Published var date = Date()                 // dateInput.value = localToday()
    @Published var values: [MissFlightField: String] = [:]
    @Published var attachments: [MissFlightAttachment] = []
    @Published var status = ""
    @Published var statusIsError = false
    @Published var sending = false               // submitButton.disabled
    @Published var saving = false                // cbs-data.js "Submitting" dialog
    @Published var submitted = false             // #success-dialog
    @Published var invalid: MissFlightField?
    @Published var invalidMessage = ""
    @Published var invalidTick = 0
    private var photoCount = 0

    var isEnglish: Bool { language == "en" }
    func t(_ zh: String, _ en: String) -> String { isEnglish ? en : zh }

    func toggleLanguage() { language = isEnglish ? "zh-CN" : "en" }

    var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: isEnglish ? "en_US" : "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// The date input's value, YYYY-MM-DD in this device's time zone.
    var dateValue: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func value(_ field: MissFlightField) -> String {
        let text = values[field] ?? ""
        // type=email values are sanitized (surrounding white space removed) by the browser.
        return field == .email ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    func set(_ field: MissFlightField, _ text: String) {
        values[field] = String(text.prefix(field.maxLength))
        if invalid == field { invalid = nil }
    }

    // MARK: Attachments

    func add(_ raws: [MissFlightRaw]) {
        attachments += raws.map { raw in
            MissFlightAttachment(raw: raw, thumbnail: raw.mimeType.hasPrefix("image/") ? MissFlightImages.thumbnail(raw.data) : nil)
        }
    }

    func remove(_ id: UUID) { attachments.removeAll { $0.id == id } }

    func addPhotos(_ items: [PhotosPickerItem]) async {
        var raws: [MissFlightRaw] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else { continue }
            let kind = MissFlightImages.sniff(data, fallback: item.supportedContentTypes.first(where: { $0.conforms(to: .image) }))
            photoCount += 1
            raws.append(MissFlightRaw(filename: String(format: "IMG_%04d.%@", photoCount, kind.ext), mimeType: kind.mime, data: data))
        }
        add(raws)
    }

    func addCamera(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.9) else { return }
        add([MissFlightRaw(filename: "image.jpg", mimeType: "image/jpeg", data: data)])
    }

    func addFiles(_ urls: [URL]) {
        var raws: [MissFlightRaw] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            raws.append(MissFlightRaw(filename: url.lastPathComponent, mimeType: mime, data: data))
        }
        add(raws)
    }

    // MARK: Submit

    /// The browser's constraint validation, in the form's order (required, pattern, type=email).
    private func firstInvalid() -> (field: MissFlightField, message: String)? {
        let emailPattern = #"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$"#
        for field in MissFlightField.allCases {
            let text = value(field)
            if text.isEmpty { return (field, t("请填写此字段。", "Fill out this field.")) }
            if field == .flightNo, text.range(of: "^MU[0-9]{3,4}$", options: .regularExpression) == nil {
                return (field, t("请与所请求的格式保持一致。", "Match the requested format."))
            }
            if field == .email, text.range(of: emailPattern, options: .regularExpression) == nil {
                return (field, t("请输入电子邮件地址。", "Enter an email address."))
            }
        }
        return nil
    }

    func submit() async {
        guard !sending, !saving else { return }
        if let bad = firstInvalid() {
            invalid = bad.field
            invalidMessage = bad.message
            invalidTick += 1
            return
        }
        let english = isEnglish
        statusIsError = false
        status = english ? "Submitting…" : "正在提交…"
        sending = true
        defer { sending = false }
        do {
            let files = attachments.map { $0.raw }
            let tooLarge = MissFlightError(message: english ? "Up to 10 files, 30 MB each and 90 MB total."
                                                            : "附件最多 10 个，每个不超过 30 MB，总计不超过 90 MB。")
            if files.count > 10 || files.contains(where: { $0.data.count > 30 * 1024 * 1024 }) { throw tooLarge }
            var fields: [String: Any] = ["date": dateValue]
            for field in MissFlightField.allCases { fields[field.rawValue] = value(field) }
            fields["language"] = english ? "en" : "zh"
            let encoded = await Task.detached(priority: .userInitiated) { files.map(MissFlightImages.encode) }.value
            // The total counts what is sent: photos are already compressed here.
            if encoded.reduce(0, { $0 + $1.base64.count / 4 * 3 }) > 90 * 1024 * 1024 { throw tooLarge }
            fields["attachments"] = encoded.map { ["filename": $0.filename, "mimeType": $0.mimeType, "contentBase64": $0.base64] }

            saving = true
            let response: NativeAPI.Response
            do {
                // The page posts with no Authorization header; only the review account sends one.
                response = try await NativeAPI.request("/contact-form-submissions", method: "POST", json: fields, auth: await NativeAuth.shared.isReviewAccount())
            } catch {
                saving = false
                throw MissFlightError(message: english ? "Unable to reach the server. Please check your connection and try again."
                                                       : "无法连接服务器，请检查网络后重试。")
            }
            saving = false
            guard response.ok else {
                let serverError = (response.object["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                throw MissFlightError(message: english ? (serverError ?? "Submission failed; please try again.") : "提交失败，请稍后重试。")
            }
            // form.reset(); clearAttachments(); dateInput.value = localToday(); status = ''
            values = [:]
            attachments = []
            date = Date()
            invalid = nil
            status = ""
            submitted = true
        } catch let error as MissFlightError {
            statusIsError = true
            status = error.message
        } catch {
            statusIsError = true
            status = error.localizedDescription
        }
    }
}

// MARK: - Page

struct NativeMissFlightView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = MissFlightModel()
    @FocusState private var focus: MissFlightField?
    @State private var choosingSource = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var showDate = false
    @State private var photoItems: [PhotosPickerItem] = []

    private func t(_ zh: String, _ en: String) -> String { model.t(zh, en) }

    var body: some View {
        ZStack {
            MissFlightStyle.canvas.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        languageRow
                        card
                    }
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 14)
                    .padding(.top, 14)
                    .padding(.bottom, 120)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.invalidTick) { _ in
                    guard let field = model.invalid else { return }
                    withAnimation { proxy.scrollTo(field.rawValue, anchor: .center) }
                    focus = field
                }
            }
            .blur(radius: model.saving || model.submitted ? 4 : 0)

            if model.saving { savingDialog }
            if model.submitted { successDialog }
        }
        .environment(\.colorScheme, .light)
        .onChange(of: model.saving || model.submitted) { covered in nav.pageHidesTabs = covered }
        .onDisappear { if model.saving || model.submitted { nav.pageHidesTabs = false } }
        .fullScreenCover(isPresented: $showCamera) {
            MissFlightCameraPicker(onImage: { model.addCamera($0) }, onDone: { showCamera = false })
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showDate) { dateSheet }
    }

    // MARK: Header pieces

    /// The page's English / 中文 toggle (its header row is hidden in the app, the toggle is kept).
    private var languageRow: some View {
        HStack {
            Spacer()
            Button { model.toggleLanguage() } label: {
                Text(model.isEnglish ? "中文" : "English")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.css(0x064fca))
                    .padding(.horizontal, 18)
                    .frame(minHeight: 46)
                    .background(Capsule().fill(Color.white.opacity(0xb3 / 255)))
                    .overlay(Capsule().strokeBorder(Color.white, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 12)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            intro
            Rectangle().fill(Color.css(0x92aed3, 0x2b / 255)).frame(height: 1)
            form
        }
        .padding(20) // 19px padding + 1px border
        .background(RoundedRectangle(cornerRadius: 24).fill(Color.white.opacity(0xad / 255)))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.white.opacity(0xed / 255), lineWidth: 1))
        .shadow(color: .css(0x2b60b8, 0x17 / 255), radius: 15, x: 0, y: 12)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 9) {
            NativeTitle(nav: nav) {
                Group {
                    if model.isEnglish {
                        Text("Misconnection Passenger Assistance")
                            .font(.system(size: 20, weight: .bold))
                            .tracking(-0.5)
                            .lineSpacing(2)
                    } else {
                        Text("未能衔接后续航班旅客协助")
                            .font(.system(size: 24, weight: .bold))
                            .tracking(-0.6)
                    }
                }
                .foregroundColor(MissFlightStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(t("本服务仅限联程客票旅客使用，请完整填写以下必填信息。",
                   "This service is available only to passengers traveling on a through ticket. Please complete all required fields below."))
                .font(.system(size: 16))
                .foregroundColor(MissFlightStyle.muted)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24)
        .padding(.horizontal, 19)
        .padding(.bottom, 20)
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 21) {
            VStack(alignment: .leading, spacing: 18) {
                fieldBlock("日期", "Date", required: true, field: nil) { dateInput }
                fieldBlock("航班号", "Flight number", required: false, field: .flightNo) {
                    textInput(.flightNo, placeholder: "MU586")
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                fieldBlock("姓名", "Name", required: true, field: .name) {
                    textInput(.name).textContentType(.name)
                }
                fieldBlock("座位号", "Seat number", required: true, field: .seatNumber) {
                    textInput(.seatNumber, placeholder: "32A")
                }
                fieldBlock("护照号", "Passport number", required: true, field: .ticketNumber) {
                    textInput(.ticketNumber)
                }
                fieldBlock("电子邮箱", "Email", required: true, field: .email) {
                    textInput(.email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                fieldBlock("手机号码-美国", "Mobile number - US", required: true, field: .phone) {
                    textInput(.phone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                }
            }
            uploadSection
            actions
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 19)
    }

    private func fieldBlock<Content: View>(_ zh: String, _ en: String, required: Bool, field: MissFlightField?,
                                           @ViewBuilder input: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            (Text(t(zh, en)) + (required ? Text(" *").foregroundColor(MissFlightStyle.required) : Text("")))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(MissFlightStyle.muted)
            input()
            if let field = field, model.invalid == field {
                Text(model.invalidMessage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MissFlightStyle.error)
            }
        }
        .id(field?.rawValue ?? "date")
    }

    private func binding(_ field: MissFlightField) -> Binding<String> {
        Binding(get: { model.values[field] ?? "" }, set: { model.set(field, $0) })
    }

    private func textInput(_ field: MissFlightField, placeholder: String = "") -> some View {
        TextField("", text: binding(field), prompt: Text(placeholder).foregroundColor(MissFlightStyle.placeholder))
            .font(.system(size: 16, weight: .medium))
            .foregroundColor(MissFlightStyle.ink)
            .focused($focus, equals: field)
            .padding(.horizontal, 13)
            .frame(minHeight: 50)
            .background(MissFlightInputBox(focused: focus == field))
    }

    private var dateInput: some View {
        Button {
            focus = nil
            showDate = true
        } label: {
            Text(model.dateText)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(MissFlightStyle.ink)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(MissFlightInputBox(focused: showDate))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var dateSheet: some View {
        VStack(spacing: 8) {
            HStack {
                Spacer()
                Button(t("完成", "Done")) { showDate = false }
                    .font(.system(size: 16, weight: .semibold))
            }
            DatePicker("", selection: $model.date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            Spacer(minLength: 0)
        }
        .padding(16)
        .environment(\.locale, Locale(identifier: model.isEnglish ? "en_US" : "zh_CN"))
        .presentationDetents([.height(480)])
        .onChange(of: model.date) { _ in showDate = false }
    }

    // MARK: Attachments

    private var uploadSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t("上传补充资料", "Attachments"))
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(MissFlightStyle.ink)
            attachmentGroup
            Text(t("附件为可选项目。最多 10 个文件，每个不超过 30 MB，总计不超过 90 MB。",
                   "Attachments are optional: up to 10 files, 30 MB each and 90 MB total."))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(MissFlightStyle.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18) // 17px + border
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0x70 / 255)))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(MissFlightStyle.dashed, style: MissFlightStyle.dash))
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.addFiles(urls) }
        }
    }

    private var attachmentGroup: some View {
        VStack(spacing: 8) {
            if model.attachments.isEmpty {
                Color.clear.frame(height: 0) // the empty [data-attachment-items] row
            } else {
                VStack(spacing: 8) {
                    ForEach(model.attachments) { item in attachmentTile(item) }
                }
            }
            uploadTile
        }
        .padding(10) // 9px + border
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0x70 / 255)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(MissFlightStyle.dashed, style: MissFlightStyle.dash))
    }

    private func tileFrame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 7) { content() }
            .padding(9) // 8px + border
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 13).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(MissFlightStyle.tileDashed, style: MissFlightStyle.dash))
    }

    private var uploadTile: some View {
        Button { choosingSource = true } label: {
            tileFrame {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(Color.css(0xeaf2fd))
                    ZStack {
                        Circle().fill(Color.white)
                            .shadow(color: .css(0x173b5d, 0x18 / 255), radius: 10, x: 0, y: 8)
                        Circle().strokeBorder(Color.css(0xb8cceb, 0x66 / 255), lineWidth: 1)
                        Text("+")
                            .font(.system(size: 31, weight: .black))
                            .foregroundColor(MissFlightStyle.ink)
                            .offset(y: -1)
                    }
                    .frame(width: 42, height: 42)
                }
                .frame(height: 92)
                Text(t("选择附件", "Choose attachments"))
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(MissFlightStyle.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Color.clear.frame(height: 15) // empty .attachment-filename
                Text("Drag & drop files here or click +") // attachment-drop.js hint
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.css(0x667085))
                    .multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .confirmationDialog("", isPresented: $choosingSource, titleVisibility: .hidden) {
            Button("Photo Library") { showPhotos = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo") { showCamera = true }
            }
            Button("Choose File") { showFiles = true }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: nil,
                      matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task { await model.addPhotos(items) }
        }
    }

    private func attachmentTile(_ item: MissFlightAttachment) -> some View {
        tileFrame {
            Group {
                if item.isImage, let image = item.thumbnail {
                    Color.clear
                        .overlay(Image(uiImage: image).resizable().scaledToFill())
                        .clipped()
                } else {
                    ZStack {
                        Color.css(0xeaf2fd)
                        Text("DOC")
                            .font(.system(size: 12, weight: .black))
                            .foregroundColor(MissFlightStyle.ink)
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(Color.white))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            Text(item.raw.filename)
                .font(.system(size: 10))
                .foregroundColor(MissFlightStyle.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minHeight: 15)
        }
        .overlay(alignment: .topTrailing) {
            Button { model.remove(item.id) } label: {
                Text("×")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.css(0xc52238)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0xba / 255), lineWidth: 1))
                    .shadow(color: .css(0x0954ec, 0x26 / 255), radius: 8.5, x: 0, y: 7)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(item.raw.filename)")
            .padding(4) // top:3px; right:3px inside the 1px border
        }
    }

    // MARK: Submit

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                focus = nil
                Task { await model.submit() }
            } label: {
                Text(t("提交", "Submit"))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Capsule().fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)],
                                                              startPoint: .top, endPoint: .bottom)))
                    .overlay(Capsule().strokeBorder(Color.css(0x6fc0ff), lineWidth: 1.5))
                    .shadow(color: .css(0x3d9bff, 0x59 / 255), radius: 8)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(model.sending)
            .opacity(model.sending ? 0.55 : 1)

            if model.status.isEmpty {
                Color.clear.frame(height: 0)
            } else {
                Text(model.status)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(model.statusIsError ? MissFlightStyle.error : MissFlightStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Dialogs

    /// cbs-data.js: shown while the submission is being sent.
    private var savingDialog: some View {
        ZStack {
            Color.css(0x365779, 0x55 / 255).ignoresSafeArea()
            VStack(spacing: 0) {
                MissFlightSpinner()
                Text("Submitting")
                    .font(.custom("Arial-BoldMT", fixedSize: 20))
                    .foregroundColor(MissFlightStyle.ink)
                    .padding(.top, 16.6)
                    .padding(.bottom, 16.6)
                Text("Please wait. Do not submit again.")
                    .font(.custom("ArialMT", fixedSize: 14))
                    .foregroundColor(.css(0x214773))
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .padding(.bottom, 14)
            }
            .padding(33)
            .frame(maxWidth: 340)
            .background(RoundedRectangle(cornerRadius: 24).fill(Color.css(0xf4f8ff)))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.css(0xdce8f8), lineWidth: 1))
            .shadow(color: .css(0x17375a, 0x33 / 255), radius: 40, x: 0, y: 20)
            .padding(.horizontal, 24)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Submitting")
    }

    private var successDialog: some View {
        ZStack {
            Color.css(0x071b31, 0x80 / 255).ignoresSafeArea()
            VStack(spacing: 0) {
                Text("✓")
                    .font(.system(size: 30))
                    .foregroundColor(.white)
                    .frame(width: 62, height: 62)
                    .background(Circle().fill(Color.css(0x16835b)))
                    .padding(.bottom, 18)
                Text(t("提交成功", "Submitted"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(MissFlightStyle.ink)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 16)
                Text(t("请耐心等待工作人员与您取得联系。",
                       "Please wait for a China Eastern Airlines - LAX representative to contact you."))
                    .font(.system(size: 16))
                    .foregroundColor(MissFlightStyle.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(7)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 24)
                Button { model.submitted = false } label: {
                    Text(t("好的", "OK"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .frame(minWidth: 150, minHeight: 46)
                        .background(Capsule().fill(LinearGradient(stops: [
                            .init(color: .css(0x5145ff), location: 0),
                            .init(color: .css(0x0462f8), location: 0.65),
                            .init(color: .css(0x15b8f6), location: 1)
                        ], startPoint: UnitPoint(x: 0, y: 0.32), endPoint: UnitPoint(x: 1, y: 0.68))))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0xba / 255), lineWidth: 1))
                        .shadow(color: .css(0x0954ec, 0x26 / 255), radius: 8.5, x: 0, y: 7)
                }
                .buttonStyle(.plain)
            }
            .padding(32)
            .frame(maxWidth: 500)
            .background(RoundedRectangle(cornerRadius: 24).fill(Color.white))
            .shadow(color: .css(0x071b31, 0x55 / 255), radius: 40, x: 0, y: 30)
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Pieces

/// aviation-glass input: white 88 %, 1px #7896c538 border, 13pt corners; focus adds the 4px
/// blue halo and the 3px focus-visible outline 3px outside.
private struct MissFlightInputBox: View {
    let focused: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 13)
            .fill(Color.white.opacity(0.88))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(MissFlightStyle.inputBorder, lineWidth: 1))
            .overlay {
                if focused {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15).stroke(Color.css(0x1768b5, 0x19 / 255), lineWidth: 4).padding(-2)
                        RoundedRectangle(cornerRadius: 17.5).stroke(Color.css(0x397bd6), lineWidth: 3).padding(-4.5)
                    }
                }
            }
    }
}

private struct MissFlightSpinner: View {
    @State private var spinning = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.css(0xd7e6fa), lineWidth: 3)
            Circle().trim(from: 0, to: 0.25)
                .stroke(Color.css(0x4386d1), lineWidth: 3)
                .rotationEffect(.degrees(-135))
        }
        .frame(width: 33, height: 33)
        .padding(1.5)
        .rotationEffect(.degrees(spinning ? 360 : 0))
        .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
        .onAppear { spinning = true }
    }
}

/// "Take Photo" of the file input's menu.
private struct MissFlightCameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: MissFlightCameraPicker
        init(_ parent: MissFlightCameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.onDone()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.onDone() }
    }
}
