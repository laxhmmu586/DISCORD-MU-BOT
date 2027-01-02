import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// Case form (Form > Case, only in the app): something special that happened today. First what happened,
// then, if it helps, the text of the record from a photo of the screen, and attachments (photos, PDF). The cases are in Report, under More.

private struct CaseFile: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
    /// Nil for a PDF.
    let image: UIImage?
}

@MainActor
private final class CaseModel: ObservableObject {
    static let maxText = 8000
    static let maxFiles = 6
    static let maxBytes = 10 * 1024 * 1024

    enum Step: Int, CaseIterable { case content, record }

    @Published var step = Step.content
    @Published var content = ""
    @Published var record = ""
    @Published var files: [CaseFile] = []
    @Published var reading = false
    @Published var error: String?
    @Published var sending = false
    @Published var saved = false
    /// The same id when a form is sent again, so that it is saved once.
    private var id = UUID().uuidString.lowercased()

    var hasRecord: Bool { !Self.isEmpty(record) }

    private static func isEmpty(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func next() {
        error = Self.isEmpty(content) ? "Write what happened." : nil
        if error == nil { step = .record }
    }

    func back() {
        guard !sending else { return }
        error = nil
        step = .content
    }

    /// A second photo, of the next page of the screen, goes below the first. The photo is not kept.
    func read(_ image: UIImage) async {
        reading = true
        defer { reading = false }
        let found = await ScreenText.read(image)
        guard !found.isEmpty else {
            error = "No text could be read. Hold the phone straight in front of the screen and take the photo again."
            return
        }
        record = String((hasRecord ? record + "\n\n" + found : found).prefix(Self.maxText))
        error = nil
    }

    private func add(_ image: UIImage, name: String) {
        guard files.count < Self.maxFiles else { return error = "Up to \(Self.maxFiles) attachments." }
        guard let data = RefuseImage.jpeg(image), let small = UIImage(data: data) else { return }
        files.append(CaseFile(name: name, data: data, image: small))
    }

    func add(_ items: [PhotosPickerItem]) async {
        error = nil
        let images = await RefuseImage.load(items)
        for image in images { add(image, name: "Photo") }
        if images.count < items.count { error = "A photo could not be opened." }
    }

    func add(_ urls: [URL]) {
        error = nil
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            guard let data = try? Data(contentsOf: url) else { error = "\(name) could not be opened."; continue }
            if data.starts(with: Data("%PDF-".utf8)) {
                if data.count > Self.maxBytes { error = "\(name) is over 10 MB."; continue }
                guard files.count < Self.maxFiles else { error = "Up to \(Self.maxFiles) attachments."; return }
                files.append(CaseFile(name: name, data: data, image: nil))
            } else if let image = UIImage(data: data) {
                add(image, name: name)
            } else {
                error = "\(name) is not a photo or a PDF."
            }
        }
    }

    func submit() async {
        guard !sending, !reading else { return }
        error = nil
        sending = true
        defer { sending = false }
        let body: [String: Any] = ["id": id, "caseText": ScreenText.hideCards(content), "recordText": ScreenText.hideCards(record),
                                   "attachments": files.map { ["name": $0.name, "contentBase64": $0.data.base64EncodedString()] }]
        do {
            try await NativeAPI.request("/case-submissions", method: "POST", json: body).check("The case could not be saved.")
            id = UUID().uuidString.lowercased()
            content = ""
            record = ""
            files = []
            step = .content
            saved = true
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct NativeCaseView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = CaseModel()
    @FocusState private var writing: Bool
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var picked: [PhotosPickerItem] = []

    private let ink = Color.css(0x092352)
    private let muted = Color.css(0x49658c)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                section {
                    switch model.step {
                    case .content: contentPage
                    case .record: recordPage
                    }
                }
                if model.step == .record { section { attachments } }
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
        .fullScreenCover(isPresented: $showCamera) {
            MissFlightCameraPicker(onImage: { image in Task { await model.read(image) } }, onDone: { showCamera = false }).ignoresSafeArea()
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.add(urls) }
        }
        .onChange(of: picked) { items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await model.add(items) }
        }
        .alert("Saved", isPresented: $model.saved) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The case is in Report, under More > Case.")
        }
    }

    private var heading: some View {
        let isFirst = model.step == .content
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                writing = false
                if isFirst { nav.load(path: "/forms.html") } else { model.back() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left").font(.system(size: 13, weight: .medium))
                    Text(isFirst ? "Form" : "Back").font(.system(size: 14))
                }
                .foregroundColor(muted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text("Case").font(.system(size: 26, weight: .bold)).foregroundColor(ink).accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                ForEach(CaseModel.Step.allCases, id: \.self) { step in
                    Capsule().fill(step.rawValue <= model.step.rawValue ? Color.css(0x183d6a) : Color.css(0x7896c5, 0.3)).frame(height: 4)
                }
            }
            .padding(.top, 8)
            .accessibilityElement()
            .accessibilityLabel("Step \(model.step.rawValue + 1) of \(CaseModel.Step.allCases.count)")
        }
    }

    private func title(_ text: String, mark: Text) -> some View {
        (Text(text).font(.system(size: 22, weight: .bold)).foregroundColor(ink) + mark)
            .frame(minHeight: 44, alignment: .leading)
    }

    @ViewBuilder private var contentPage: some View {
        title("What happened today", mark: Text(" *").font(.system(size: 22, weight: .bold)).foregroundColor(.css(0xdc2538)))
        TextField("", text: Binding(get: { model.content }, set: { model.content = String($0.prefix(CaseModel.maxText)) }), axis: .vertical)
            .lineLimit(8...20)
            .font(.system(size: 16, weight: .medium))
            .foregroundColor(ink)
            .focused($writing)
            .accessibilityLabel("What happened today")
            .padding(13)
            .background(RoundedRectangle(cornerRadius: 13).fill(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.css(0x7896c5, 0.4), lineWidth: 1)))
            .contentShape(Rectangle())
            .onTapGesture { writing = true }
    }

    /// The camera only, as in DENIED; the page may stay empty.
    @ViewBuilder private var recordPage: some View {
        HStack {
            title("Record", mark: Text("  optional").font(.system(size: 14, weight: .medium)).foregroundColor(muted))
            Spacer(minLength: 0)
            if !model.reading, model.hasRecord {
                Button("Clear") { model.record = "" }
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(.css(0xb42318))
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(model.sending)
            }
        }
        if model.reading {
            ProgressView("Reading…").frame(maxWidth: .infinity, minHeight: 50)
        } else if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button { showCamera = true } label: {
                Label(model.hasRecord ? "Add another photo" : "Take photo", systemImage: "camera.fill")
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.css(0xe3edfb)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.css(0x92b3e0), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.sending)
        }
        if model.hasRecord {
            ScreenTextEditor(text: Binding(get: { model.record }, set: { model.record = String($0.prefix(CaseModel.maxText)) }), label: "Record")
                .disabled(model.sending)
        }
    }

    /// Kept as they are, unlike the photo of the record: from the photo library or from Files.
    @ViewBuilder private var attachments: some View {
        let left = CaseModel.maxFiles - model.files.count
        Text("Attachments (\(model.files.count)/\(CaseModel.maxFiles))").font(.system(size: 13, weight: .semibold)).foregroundColor(muted)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(model.files) { file in
                    fileTile(file)
                        .overlay(alignment: .topTrailing) {
                            Button { model.files.removeAll { $0.id == file.id } } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                                    .symbolRenderingMode(.palette).foregroundStyle(Color.white, Color.css(0xc52238))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(file.name)")
                        }
                }
                if left > 0 {
                    PhotosPicker(selection: $picked, maxSelectionCount: left, matching: .images, preferredItemEncoding: .compatible) {
                        addTile("photo.on.rectangle", "Photos")
                    }
                    .buttonStyle(.plain).accessibilityLabel("Choose photos")
                    Button { showFiles = true } label: { addTile("paperclip", "Files") }
                        .buttonStyle(.plain).accessibilityLabel("Choose files")
                }
            }
        }
        .disabled(model.sending)
    }

    @ViewBuilder private func fileTile(_ file: CaseFile) -> some View {
        if let image = file.image {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            addTile("doc.text.fill", file.name)
        }
    }

    private func addTile(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 22))
            Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
        }
        .foregroundColor(muted)
        .padding(.horizontal, 6)
        .frame(width: 76, height: 76)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.css(0xeaf2fd)))
        .contentShape(Rectangle())
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white, lineWidth: 1))
            .shadow(color: .css(0x2b60b8, 0.09), radius: 12, x: 0, y: 8)
    }

    /// Next, and Submit on the second page.
    private var mainButton: some View {
        let isLast = model.step == .record, isBusy = model.sending || model.reading
        return Button {
            writing = false
            if isLast { Task { await model.submit() } } else { model.next() }
        } label: {
            Text(!isLast ? "Next" : model.sending ? "Saving…" : "Submit")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(LinearGradient(colors: [.css(0x183d6a), .css(0x0b2546)], startPoint: .top, endPoint: .bottom)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .opacity(isBusy ? 0.55 : 1)
    }
}
