import SwiftUI
import UIKit
import PhotosUI

// The comments of a case in Report, as the chat of an LBS case (LBSChatPage): oldest first, one's own at the
// right, the keyboard's blue key sends, the four squares hold Album and Camera. Everyone may write.

private struct CaseComment: Decodable {
    let id: String
    let who: String
    let mine: Bool
    let comment: String
    let photo: Bool
    let at: String
}

private struct CasePerson: Decodable {
    let who: String
    let name: String
    var avatar: String?
}

private struct CaseChatAnswer: Decodable {
    let comments: [CaseComment]
    let people: [CasePerson]
}

private struct CaseSaved: Decodable {
    let comment: CaseComment
}

/// Shows in the chat as soon as it is sent. One that fails stays, to be sent again or removed.
private struct CaseDraft {
    /// The id it gets on the server too, so that it is saved once.
    let id = UUID().uuidString.lowercased()
    let at = ISO8601DateFormatter().string(from: Date())
    var text = ""
    var jpeg: Data?
    var failed = false
}

/// One line of the chat: saved, or on its way.
private struct CaseMessage: Identifiable {
    let id: String
    let who: String
    let mine: Bool
    let text: String
    let isPhoto: Bool
    let at: String
    var draft: CaseDraft?
}

@MainActor
private final class CaseChatModel: ObservableObject {
    static let maxText = 1000

    let key: String
    @Published var text = ""
    @Published private(set) var loaded = false
    @Published var error: String?
    @Published private(set) var photos: [String: UIImage] = [:]
    @Published private(set) var names: [String: String] = [:]
    @Published private(set) var avatars: [String: UIImage] = [:]
    @Published private var comments: [CaseComment] = []
    @Published private var drafts: [CaseDraft] = []
    /// A list read before a comment was saved or deleted here is not shown.
    private var changes = 0
    private var sending = false
    private var askedAvatars = Set<String>()
    private var loadingPhotos = Set<String>()

    init(key: String) { self.key = key }

    var count: Int { comments.count }

    var messages: [CaseMessage] {
        comments.map { CaseMessage(id: $0.id, who: $0.who, mine: $0.mine, text: $0.comment, isPhoto: $0.photo, at: $0.at) }
            + drafts.map { CaseMessage(id: $0.id, who: comments.first { $0.mine }?.who ?? "", mine: true, text: $0.text, isPhoto: $0.jpeg != nil, at: $0.at, draft: $0) }
    }

    /// New comments of others come by themselves while the chat is open.
    func follow() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        }
    }

    private func load() async {
        let before = changes
        do {
            let known = askedAvatars.sorted().joined(separator: ",").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            let response = try await NativeAPI.request("/case-report/comments/\(key)?known=\(known)").check("The comments could not be loaded.")
            let answer = try JSONDecoder().decode(CaseChatAnswer.self, from: response.body)
            guard !Task.isCancelled else { return }
            for person in answer.people {
                names[person.who] = person.name
                askedAvatars.insert(person.who)
                if let image = person.avatar.flatMap(CaseFace.image) { avatars[person.who] = image }
            }
            guard before == changes else { return }
            comments = answer.comments
            if !loaded { error = nil }
            loaded = true
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            // Later rounds try again quietly.
            if !loaded, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func loadPhoto(_ id: String) async {
        guard photos[id] == nil, loadingPhotos.insert(id).inserted else { return }
        defer { loadingPhotos.remove(id) }
        if let response = try? await NativeAPI.request("/case-report/comment-photo/\(id)"), response.ok { photos[id] = UIImage(data: response.body) }
    }

    // MARK: Sending, one at a time and in order

    func send() {
        let text = self.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        self.text = ""
        add(CaseDraft(text: text))
    }

    func send(_ image: UIImage) async {
        guard let jpeg = await LBSPhotoFile.jpeg(image) else { error = "The photo could not be opened."; return }
        let draft = CaseDraft(jpeg: jpeg)
        photos[draft.id] = UIImage(data: jpeg)
        add(draft)
    }

    private func add(_ draft: CaseDraft) {
        error = nil
        drafts.append(draft)
        Task { await sendDrafts() }
    }

    func retry(_ id: String) {
        error = nil
        if let index = drafts.firstIndex(where: { $0.id == id }) { drafts[index].failed = false }
        Task { await sendDrafts() }
    }

    func remove(_ id: String) { drafts.removeAll { $0.id == id } }

    private func sendDrafts() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        while let draft = drafts.first(where: { !$0.failed }) {
            var body: [String: Any] = ["id": draft.id, "caseKey": key]
            if let jpeg = draft.jpeg { body["photoBase64"] = jpeg.base64EncodedString() } else { body["comment"] = draft.text }
            do {
                let response = try await NativeAPI.request("/case-report/comments", method: "POST", json: body).check("The comment was not sent.")
                let saved = try JSONDecoder().decode(CaseSaved.self, from: response.body).comment
                changes += 1
                if !comments.contains(where: { $0.id == saved.id }) { comments.append(saved) }
                remove(draft.id)
            } catch NativeAPI.Failure.signedOut {
                WebNavigator.shared.nativeSignedOutLocally()
                return
            } catch {
                if let index = drafts.firstIndex(where: { $0.id == draft.id }) { drafts[index].failed = true }
                self.error = error.localizedDescription
            }
        }
    }

    func delete(_ id: String) async {
        error = nil
        do {
            try await NativeAPI.request("/case-report/comments/delete", method: "POST", json: ["id": id]).check("The comment was not deleted.")
            changes += 1
            comments.removeAll { $0.id == id }
        } catch NativeAPI.Failure.signedOut {
            WebNavigator.shared.nativeSignedOutLocally()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Who wrote a case or a comment: the profile photo, or the first letter. The caller gives the size and shape.
struct CaseFace: View {
    let image: UIImage?
    let name: String

    var body: some View {
        if let image = image {
            Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
        } else {
            Color.css(0x6f82b8)
                .overlay {
                    if let letter = name.first {
                        Text(String(letter).uppercased()).font(LBSStyle.font(17, .heavy)).foregroundColor(.white)
                    } else {
                        Image(systemName: "person.fill").font(.system(size: 17)).foregroundColor(.white)
                    }
                }
                .accessibilityHidden(true)
        }
    }

    /// The server sends photos as data:image/…;base64,….
    static func image(_ text: String) -> UIImage? {
        text.firstIndex(of: ",").flatMap { Data(base64Encoded: String(text[text.index(after: $0)...])) }.flatMap { UIImage(data: $0) }
    }
}

/// Over the whole Report page. `close` gets the number of comments, nil when they were never read.
struct CaseChatPage: View {
    let title: String
    let close: (Int?) -> Void
    @StateObject private var model: CaseChatModel
    @State private var showTiles = false
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var viewing: CaseMessage?
    @State private var deleting: CaseMessage?
    /// Whether the newest message is in sight; if not, a new one does not move what is being read.
    @State private var atEnd = true
    @State private var unseen = false
    @FocusState private var writing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(key: String, title: String, close: @escaping (Int?) -> Void) {
        self.title = title
        self.close = close
        _model = StateObject(wrappedValue: CaseChatModel(key: key))
    }

    private struct Tail: Equatable {
        let count: Int
        let mine: Bool
    }

    var body: some View {
        let list = model.messages
        let tail = Tail(count: list.count, mine: list.last?.mine ?? false)
        VStack(spacing: 0) {
            head
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if list.isEmpty {
                            if model.loaded {
                                Text("No comments yet.").font(LBSStyle.font(14)).foregroundColor(.css(0x65728a)).padding(.top, 40)
                            } else if model.error == nil {
                                ProgressView().padding(.top, 40)
                            }
                        }
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                            if let time = Self.time(item, after: index > 0 ? list[index - 1] : nil) {
                                Text(time).font(LBSStyle.font(12, .medium)).foregroundColor(.css(0x65728a)).padding(.top, index > 0 ? 4 : 0)
                            }
                            message(item)
                        }
                        Color.clear.frame(height: 1).id("end")
                            .onAppear { atEnd = true; unseen = false }
                            .onDisappear { atEnd = false }
                    }
                    .padding(.horizontal, 12).padding(.top, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: tail) { [tail] next in
                    guard next.count > tail.count else { return }
                    guard tail.count == 0 || atEnd || next.mine else { unseen = true; return }
                    scrollToEnd(reader)
                }
                .onChange(of: writing) { on in
                    guard on else { return }
                    showTiles = false
                    // After the keyboard has moved.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { scrollToEnd(reader) }
                }
                .overlay(alignment: .bottom) {
                    if unseen {
                        Button { unseen = false; scrollToEnd(reader) } label: {
                            Label("New message", systemImage: "arrow.down").font(LBSStyle.font(13, .semibold)).foregroundColor(.white)
                                .padding(.horizontal, 14).frame(height: 34).background(Capsule().fill(LBSStyle.blue))
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 10)
                    }
                }
            }
            if let error = model.error {
                Text(error).font(LBSStyle.font(13, .semibold)).foregroundColor(.css(0xb42318))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.css(0xfef3f2))
            }
            bar
        }
        .background(Color.css(0xe9edf4).ignoresSafeArea())
        // Not while the app is in the background.
        .task(id: scenePhase == .background) { if scenePhase != .background { await model.follow() } }
        .photosPicker(isPresented: $showLibrary, selection: $picked, maxSelectionCount: 10, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: picked) { items in
            guard !items.isEmpty else { return }
            picked = []
            Task { for item in items { for image in await RefuseImage.load([item]) { await model.send(image) } } }
        }
        .fullScreenCover(isPresented: $showCamera) {
            MissFlightCameraPicker(onImage: { image in Task { await model.send(image) } }, onDone: { showCamera = false }).ignoresSafeArea()
        }
        .background(EmptyView().fullScreenCover(item: $viewing) { item in viewer(item) })
        .confirmationDialog(deleting?.isPhoto == true ? "Delete this photo?" : "Delete this comment?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete", role: .destructive) { Task { await model.delete(item.id) } }
        }
    }

    private func scrollToEnd(_ reader: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) }
    }

    private var head: some View {
        HStack(spacing: 0) {
            Button { writing = false; close(model.loaded ? model.count : nil) } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundColor(LBSStyle.ink)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the case")
            VStack(spacing: 2) {
                Text("Comments").font(LBSStyle.font(17, .bold)).foregroundColor(LBSStyle.ink)
                Text(title).font(LBSStyle.font(12, .medium)).foregroundColor(LBSStyle.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Color.clear.frame(width: 48, height: 48)
        }
        .padding(.horizontal, 4)
        .background(Color.css(0xf3f7fd).ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Color.css(0xd3deee).frame(height: 1) }
    }

    // MARK: Messages

    /// The time stands above a comment that comes more than five minutes after the one before.
    private static func time(_ item: CaseMessage, after last: CaseMessage?) -> String? {
        guard let date = LBSDate.parse(item.at) else { return nil }
        if let last = last, let before = LBSDate.parse(last.at), date.timeIntervalSince(before) < 300 { return nil }
        let day = LBSDate.day(item.at), time = LBSDate.event(item.at).time
        return day == "Today" ? time : day + " " + time
    }

    private func name(_ item: CaseMessage) -> String { model.names[item.who] ?? "" }

    private func message(_ item: CaseMessage) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if item.mine { Spacer(minLength: 36) } else { face(item) }
            VStack(alignment: .leading, spacing: 3) {
                if !item.mine { Text(name(item)).font(LBSStyle.font(12, .semibold)).foregroundColor(.css(0x56637d)) }
                if let draft = item.draft { onItsWay(item, draft) } else {
                    content(item).contextMenu {
                        if !item.isPhoto { Button { UIPasteboard.general.string = item.text } label: { Label("Copy", systemImage: "doc.on.doc") } }
                        if item.mine { Button(role: .destructive) { deleting = item } label: { Label("Delete", systemImage: "trash") } }
                    }
                }
            }
            if item.mine { face(item) } else { Spacer(minLength: 36) }
        }
    }

    private func face(_ item: CaseMessage) -> some View {
        CaseFace(image: model.avatars[item.who], name: name(item))
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    @ViewBuilder private func content(_ item: CaseMessage) -> some View {
        if item.isPhoto {
            Button { if model.photos[item.id] != nil { viewing = item } } label: {
                Group {
                    if let image = model.photos[item.id] {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 190, maxHeight: 220)
                    } else {
                        ProgressView().frame(width: 150, height: 150).background(Color.white)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel("Photo, " + name(item))
            .task { await model.loadPhoto(item.id) }
        } else {
            Text(item.text)
                .font(LBSStyle.font(16)).foregroundColor(item.mine ? .white : .css(0x101828))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background(LBSBubble(mine: item.mine).fill(item.mine ? Color.css(0x1d5fb4) : Color.white))
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(name(item) + ": " + item.text)
        }
    }

    /// On its way, or not sent: tap it to try again or to remove it.
    @ViewBuilder private func onItsWay(_ item: CaseMessage, _ draft: CaseDraft) -> some View {
        if draft.failed {
            Menu {
                Button { model.retry(draft.id) } label: { Label("Send again", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { model.remove(draft.id) } label: { Label("Remove", systemImage: "trash") }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 22)).foregroundColor(.css(0xe5382c))
                    content(item).allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Not sent: " + (item.isPhoto ? "photo" : item.text))
        } else {
            HStack(spacing: 8) {
                ProgressView().accessibilityLabel("Sending")
                content(item).allowsHitTesting(false)
            }
        }
    }

    private func viewer(_ item: CaseMessage) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image = model.photos[item.id] { NotesZoom(image: image).ignoresSafeArea() }
            Button { viewing = nil } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(Circle().fill(Color.black.opacity(0.55)))
            }
            .padding(14)
            .accessibilityLabel("Close")
        }
    }

    // MARK: Writing

    private var bar: some View {
        VStack(spacing: 0) {
            Color.css(0xd3deee).frame(height: 1)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Write a comment...", text: Binding(get: { model.text }, set: typed), axis: .vertical)
                    .submitLabel(.send)
                    .lineLimit(1...5).font(LBSStyle.font(16)).foregroundColor(LBSStyle.ink)
                    .focused($writing)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                    .contentShape(Rectangle())
                    .onTapGesture { writing = true }
                Button { writing = false; showTiles.toggle() } label: {
                    Image(systemName: showTiles ? "xmark" : "square.grid.2x2.fill").font(.system(size: 25, weight: .semibold)).foregroundColor(LBSStyle.blue)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showTiles ? "Close the panel" : "Photos")
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 8))
            if showTiles {
                Color.css(0xdfe7f3).frame(height: 1)
                HStack(spacing: 18) {
                    tile("Album", "photo.fill") { showLibrary = true }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { tile("Camera", "camera.fill") { showCamera = true } }
                    Spacer(minLength: 0)
                }
                .padding(EdgeInsets(top: 14, leading: 18, bottom: 12, trailing: 12))
            }
        }
        .background(Color.css(0xf3f7fd).ignoresSafeArea(edges: .bottom))
    }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { showTiles = false; action() } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 21, weight: .medium)).foregroundColor(.css(0x3b4a63))
                    .frame(width: 54, height: 54)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                Text(title).font(LBSStyle.font(11, .medium)).foregroundColor(.css(0x4a5b77))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The keyboard's blue key sends, as in LBS: in a field of several lines it types a new line.
    private func typed(_ text: String) {
        let sent = LBSReturnKey.removed(from: text, after: model.text)
        model.text = String(text.prefix(CaseChatModel.maxText)) // the field shows the new line; the next step takes it out again
        guard let sent = sent else { return }
        DispatchQueue.main.async {
            model.text = String(sent.prefix(CaseChatModel.maxText))
            model.send()
        }
    }
}
