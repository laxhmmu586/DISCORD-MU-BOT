import SwiftUI
import PhotosUI
import UIKit

// The Profile page (has/public/profile.html, profile.js) as a native page.
//   GET  /profile-api                  → { state: ready | external | link, profile, revision, accounts }
//   POST /profile-api                  { revision, nickname, avatar? }   (avatar: data URL, or "" to remove)
//   POST /profile-api/select-account   { revision, station, account }
// The app shows the hero card (photo, names, affiliation, Edit Profile), like the web page in the app.

@MainActor
final class ProfileModel: ObservableObject {
    @Published var profile: [String: Any] = [:]
    @Published var state = ""
    @Published var accounts: [[String: Any]] = []
    @Published var status = "Loading your profile…"
    @Published var loaded = false
    @Published var editing = false
    @Published var nickname = ""
    /// nil: keep the saved photo; "": remove it; else the new photo as a data URL.
    @Published var newAvatar: String?
    @Published var cropping: UIImage?
    @Published var saving = false
    @Published var editStatus = ""
    private var revision: Any = NSNull()

    var name: String { profile["name"] as? String ?? "" }
    var savedNickname: String { profile["nickname"] as? String ?? "" }
    var displayName: String { savedNickname.isEmpty ? name : savedNickname }
    var avatar: String? {
        if let newAvatar = newAvatar { return newAvatar.isEmpty ? nil : newAvatar }
        let saved = profile["avatar"] as? String ?? ""
        return saved.isEmpty ? nil : saved
    }
    var initials: String {
        let words = (savedNickname.isEmpty ? name : savedNickname).split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first }.map(String.init).joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    func load() async {
        status = "Loading your profile…"
        do {
            let response = try await NativeAPI.request("/profile-api").check("Unable to load your profile.")
            apply(response.object)
        } catch {
            status = error.localizedDescription
        }
    }

    private func apply(_ result: [String: Any]) {
        state = result["state"] as? String ?? ""
        revision = result["revision"] ?? NSNull()
        profile = result["profile"] as? [String: Any] ?? [:]
        accounts = result["accounts"] as? [[String: Any]] ?? []
        if accounts.isEmpty, let station = profile["station"] as? String, let account = profile["account"] as? String {
            accounts = [["station": station, "account": account]]
        }
        nickname = savedNickname
        newAvatar = nil
        loaded = true
        status = state == "external" ? "External employee account · No employee ID verification is required." : ""
        NotificationCenter.default.post(name: .profileUpdated, object: nil)
    }

    func selectAccount(_ scope: [String: Any]) async {
        do {
            var body = scope
            body["revision"] = revision
            let response = try await NativeAPI.request("/profile-api/select-account", method: "POST", json: body).check()
            apply(response.object)
        } catch {
            status = error.localizedDescription
        }
    }

    func openEditor() {
        guard state == "ready" else { return }
        if newAvatar == nil { nickname = savedNickname; editStatus = "" }
        editing = true
    }

    func closeEditor() {
        guard !saving else { return }
        nickname = savedNickname
        newAvatar = nil
        editStatus = ""
        editing = false
    }

    func choose(_ item: PhotosPickerItem?) async {
        guard let item = item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            editStatus = "Unable to open this photo. Choose a valid PNG, JPEG or WebP image."
            return
        }
        if data.count > 20 * 1024 * 1024 { editStatus = "Choose a photo up to 20 MB."; return }
        cropping = image
    }

    func useCropped(_ image: UIImage) {
        cropping = nil
        guard let jpeg = image.jpegData(compressionQuality: 0.88) else { return }
        newAvatar = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        editStatus = "Photo cropped. Save changes to update your profile."
        editing = true
    }

    func removePhoto() {
        newAvatar = ""
        editStatus = "Photo removed. Save changes to update your profile."
    }

    func save() async {
        guard !saving else { return }
        saving = true
        editStatus = "Saving…"
        defer { saving = false }
        var body: [String: Any] = ["revision": revision, "nickname": nickname]
        if let newAvatar = newAvatar { body["avatar"] = newAvatar }
        do {
            let response = try await NativeAPI.request("/profile-api", method: "POST", json: body)
            if response.status == 413 { throw NativeAPI.Failure.message("The photo upload is too large. Crop the photo and retry.") }
            try response.check("Unable to save your profile.")
            apply(response.object)
            editStatus = ""
            editing = false
            status = "Profile saved"
        } catch {
            editStatus = error.localizedDescription
        }
    }
}

extension Notification.Name {
    static let profileUpdated = Notification.Name("mufc.profileUpdated")
}

// MARK: - Page

struct NativeProfileView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = ProfileModel()

    var body: some View {
        ZStack(alignment: .top) {
            SchedBackdrop().ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ProfileHeader(model: model, nav: nav)
                    VStack(alignment: .leading, spacing: 14) {
                        if model.state == "ready" {
                            ProfileHero(model: model)
                        } else if model.loaded && model.state != "external" {
                            ProfileAccountPicker(model: model)
                        }
                        if !model.status.isEmpty {
                            Text(model.status)
                                .font(SchedStyle.font(14))
                                .foregroundColor(SchedStyle.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 28 + 90)
                }
            }
            .refreshable { await model.load() }
            if model.editing {
                ProfileEditDialog(model: model)
            }
            if let image = model.cropping {
                ProfileCropDialog(image: image, cancel: { model.cropping = nil }, use: model.useCropped)
            }
        }
        .environment(\.colorScheme, .light)
        .task { await model.load() }
    }
}

private struct ProfileHeader: View {
    @ObservedObject var model: ProfileModel
    @ObservedObject var nav: WebNavigator

    var body: some View {
        HStack(spacing: 0) {
            SchedImage(url: schedURL("/has/assets/mufc-logo-v1.png"))
                .frame(width: 110, height: 40, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 12) {
                Button { nav.showWebVersion() } label: {
                    SchedImage(url: schedURL("/has/assets/notification-bell-blue-v1.webp"))
                        .frame(width: 26, height: 29)
                        .frame(width: 44, height: 44)
                        .schedGlass(radius: 22, opacity: 0.6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Notifications")
                AccountMenu(nav: nav) {
                    ProfileAvatar(model: model, size: 40, border: 2)
                        .padding(2)
                        .schedGlass(radius: 23, opacity: 0.6)
                }
            }
        }
        .frame(height: 60)
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }
}

private struct ProfileAvatar: View {
    @ObservedObject var model: ProfileModel
    let size: CGFloat
    var border: CGFloat = 4

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [.white, .css(0xd4def3)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let picture = model.avatar {
                if picture.hasPrefix("data:"), let comma = picture.firstIndex(of: ","),
                   let data = Data(base64Encoded: String(picture[picture.index(after: comma)...])), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let url = schedURL(picture) {
                    SchedImage(url: url, fill: true)
                }
            } else {
                Text(model.initials)
                    .font(SchedStyle.font(size * 0.34, .bold))
                    .foregroundColor(.css(0x2c477d))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white, lineWidth: border))
    }
}

/// .profile-hero in the app: globe picture, photo with camera badge, names, Edit Profile.
private struct ProfileHero: View {
    @ObservedObject var model: ProfileModel
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 22) {
                ZStack(alignment: .bottomTrailing) {
                    ProfileAvatar(model: model, size: 120)
                        .shadow(color: Color.css(0x36528a, 0.13), radius: 10, x: 0, y: 5)
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "camera")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(Color.css(0x2558c0)))
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    }
                    .accessibilityLabel("Change profile photo")
                    .offset(x: -2, y: -4)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.displayName)
                        .font(.custom("Arial-BoldMT", size: 30))
                        .foregroundColor(.css(0x14254a))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(model.name)
                        .font(.custom("ArialMT", size: 16))
                        .foregroundColor(.css(0x24365c))
                    Text("HMMU · China Eastern")
                        .font(.custom("ArialMT", size: 13))
                        .foregroundColor(.css(0x24365c))
                }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button { model.openEditor() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "pencil.line").font(.system(size: 16))
                        Text("Edit Profile").font(.custom("ArialMT", size: 16))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(stops: [.init(color: .css(0x628ce1), location: 0), .init(color: .css(0x2558c0), location: 0.45),
                                                         .init(color: .css(0x244b9a), location: 1)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .shadow(color: Color.css(0x2e529a, 0.17), radius: 6, x: 0, y: 5)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xc9d6ef)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .leading)
        .background(
            ZStack {
                Color.css(0xecf1fa)
                GeometryReader { g in
                    SchedImage(url: schedURL("/has/assets/hero-globe-north-america-mobile-v1.webp"), fill: true)
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                }
                LinearGradient(stops: [.init(color: .css(0xedf1fa, 0.95), location: 0), .init(color: .css(0xecf0f9, 0.87), location: 0.52),
                                       .init(color: .css(0xe9eef9, 0.5), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.95)))
        .shadow(color: Color.css(0x3c578d, 0.12), radius: 14, x: 0, y: 6)
        .onChange(of: photoItem) { item in
            Task {
                await model.choose(item)
                photoItem = nil
            }
        }
    }
}

/// #profile-link: choose the Main Account.
private struct ProfileAccountPicker: View {
    @ObservedObject var model: ProfileModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose your account").font(SchedStyle.font(21, .bold)).foregroundColor(SchedStyle.heading)
            Text("Select your Main Account to continue.").font(SchedStyle.font(14)).foregroundColor(SchedStyle.muted)
            ForEach(Array(model.accounts.enumerated()), id: \.offset) { _, scope in
                Button { Task { await model.selectAccount(scope) } } label: {
                    Text("\(scope["station"] as? String ?? "") / \(scope["account"] as? String ?? "")").schedPill(height: 40)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .schedGlass(radius: 20, opacity: 0.7)
    }
}

// MARK: - Edit dialog (full name, nickname, photo)

private struct ProfileEditDialog: View {
    @ObservedObject var model: ProfileModel
    @State private var photoItem: PhotosPickerItem?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color.css(0x0c162a, 0.35).ignoresSafeArea()
                .onTapGesture { model.closeEditor() }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    SchedDialogTitle(title: "Edit personal information") { model.closeEditor() }
                    HStack {
                        Spacer()
                        ProfileAvatar(model: model, size: 96)
                        Spacer()
                    }
                    .padding(.top, 18)
                    label("FULL NAME")
                    Text(model.name)
                        .font(SchedStyle.font(16))
                        .foregroundColor(SchedStyle.muted)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.45)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.9)))
                    label("NICKNAME")
                    TextField("", text: Binding(get: { model.nickname }, set: { model.nickname = String($0.prefix(60)) }))
                        .font(SchedStyle.font(16))
                        .foregroundColor(SchedStyle.text)
                        .textContentType(.nickname)
                        .focused($focused)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.9)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0xd5deef)))
                    Text("Profile photo: PNG, JPEG or WebP · up to 20 MB · crop and compress before saving")
                        .font(SchedStyle.font(12))
                        .foregroundColor(SchedStyle.muted)
                        .padding(.top, 16)
                    if !model.editStatus.isEmpty {
                        Text(model.editStatus)
                            .font(SchedStyle.font(13, .semibold))
                            .foregroundColor(SchedStyle.blue)
                            .padding(.top, 10)
                    }
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $photoItem, matching: .images) { Text("Change photo").schedPill(height: 38) }
                        Button { model.removePhoto() } label: { Text("Remove photo").schedPill(height: 38) }
                            .buttonStyle(.plain)
                            .disabled(model.avatar == nil)
                    }
                    .padding(.top, 18)
                    SchedButtons(secondary: "Cancel", secondaryAction: { model.closeEditor() }, primary: model.saving ? "Saving…" : "Save changes") {
                        focused = false
                        Task { await model.save() }
                    }
                    .disabled(model.saving)
                }
                .padding(20)
                .frame(maxWidth: 420, alignment: .leading)
                .schedGlass(radius: 24, opacity: 0.85)
                .padding(.horizontal, 14)
                .padding(.vertical, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onChange(of: photoItem) { item in
            Task {
                await model.choose(item)
                photoItem = nil
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(SchedStyle.font(12, .semibold))
            .tracking(1.2)
            .foregroundColor(SchedStyle.muted)
            .padding(.top, 18)
            .padding(.bottom, 8)
    }
}

// MARK: - Crop (profile-avatar-crop.js: move and zoom inside a square, 512 px JPEG)

private struct ProfileCropDialog: View {
    let image: UIImage
    let cancel: () -> Void
    let use: (UIImage) -> Void
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    private let side: CGFloat = 280

    var body: some View {
        ZStack {
            Color.css(0x0c162a, 0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                SchedDialogTitle(title: "Crop profile photo", close: cancel)
                Text("Move and zoom the photo to fit your face inside the frame.")
                    .font(SchedStyle.font(14)).foregroundColor(SchedStyle.muted)
                ZStack {
                    Color.white
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side * zoom * fitScale.width, height: side * zoom * fitScale.height)
                        .offset(clamped(offset))
                    Circle().strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 2, dash: [6, 5])).padding(10)
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity)
                .gesture(
                    DragGesture()
                        .onChanged { value in offset = CGSize(width: baseOffset.width + value.translation.width, height: baseOffset.height + value.translation.height) }
                        .onEnded { _ in offset = clamped(offset); baseOffset = offset }
                        .simultaneously(with: MagnificationGesture()
                            .onChanged { value in zoom = min(5, max(1, baseZoom * value)) }
                            .onEnded { _ in baseZoom = zoom; offset = clamped(offset); baseOffset = offset })
                )
                HStack(spacing: 10) {
                    Text("Zoom").font(SchedStyle.font(13, .semibold)).foregroundColor(SchedStyle.muted)
                    Slider(value: Binding(get: { zoom }, set: { zoom = $0; baseZoom = $0; offset = clamped(offset); baseOffset = offset }), in: 1...5)
                }
                HStack(spacing: 10) {
                    Button { zoom = 1; baseZoom = 1; offset = .zero; baseOffset = .zero } label: { Text("Reset").schedPill(height: 38) }
                        .buttonStyle(.plain)
                    Spacer()
                    Button(action: cancel) { Text("Cancel").schedPill(height: 38) }.buttonStyle(.plain)
                    Button { use(render()) } label: {
                        Text("Use photo").font(SchedStyle.font(14, .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(Capsule().fill(SchedStyle.blue))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(maxWidth: 420)
            .schedGlass(radius: 24, opacity: 0.85)
            .padding(14)
        }
    }

    /// The picture's size relative to the square at zoom 1 (it covers the square).
    private var fitScale: CGSize {
        let w = max(image.size.width, 1), h = max(image.size.height, 1)
        return w >= h ? CGSize(width: w / h, height: 1) : CGSize(width: 1, height: h / w)
    }

    private func clamped(_ value: CGSize) -> CGSize {
        let w = side * zoom * fitScale.width, h = side * zoom * fitScale.height
        let mx = max(0, (w - side) / 2), my = max(0, (h - side) / 2)
        return CGSize(width: min(mx, max(-mx, value.width)), height: min(my, max(-my, value.height)))
    }

    private func render() -> UIImage {
        let out: CGFloat = 512, ratio = out / side
        let w = side * zoom * fitScale.width * ratio, h = side * zoom * fitScale.height * ratio
        let o = clamped(offset)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: out, height: out))
            image.draw(in: CGRect(x: (out - w) / 2 + o.width * ratio, y: (out - h) / 2 + o.height * ratio, width: w, height: h))
        }
    }
}

// MARK: - Account photo button (top right of Flights and LBS, same place as Schedule's)

@MainActor
final class AccountAvatarStore: ObservableObject {
    static let shared = AccountAvatarStore()
    @Published var avatar: String?
    @Published var name = ""
    private var loadedAt: Date?
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .profileUpdated, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.load(force: true) }
        }
    }

    func load(force: Bool = false) async {
        if !force, let at = loadedAt, Date().timeIntervalSince(at) < 300 { return }
        guard let response = try? await NativeAPI.request("/profile-api"), response.ok,
              let profile = response.object["profile"] as? [String: Any] else { return }
        loadedAt = Date()
        let nickname = (profile["nickname"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let full = profile["name"] as? String ?? ""
        name = nickname.isEmpty ? full : nickname
        let picture = profile["avatar"] as? String ?? ""
        avatar = picture.isEmpty ? nil : picture
    }
}

/// The round account photo in a glass ring (SchedHeader's), 60 pt tall row, 14 pt from the right.
/// Tapping it opens the account menu (Profile, Change Password, Read & Sign, Notifications, Log Out).
struct AccountAvatarButton: View {
    @ObservedObject var nav: WebNavigator
    @ObservedObject private var store = AccountAvatarStore.shared

    var body: some View {
        AccountMenu(nav: nav) {
            ZStack {
                Circle().fill(LinearGradient(colors: [.css(0xfafbfe), .css(0xcbd7f0)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if let picture = store.avatar, let url = schedURL(picture) {
                    SchedImage(url: url, fill: true)
                } else {
                    Text(schedInitials(store.name))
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
}

// MARK: - Account menu (the website's avatar menu, native)

/// What the account menu opens: Change Password and the Log Out confirmation are shown once,
/// at the app's root (`AccountActionsHost`), whichever page's menu asked for them.
@MainActor
final class AccountActions: ObservableObject {
    static let shared = AccountActions()
    @Published var changingPassword = false
    @Published var confirmingSignOut = false

    /// iPhone Settings → MUFC (Notifications are switched there).
    func openNotificationSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// The website's account menu as a native menu on the account photo: who is signed in,
/// Profile, Change Password, Read & Sign, Notifications and Log Out (no web page is opened).
/// From iOS 16.4 it is the app's own list, so every name stays on one line whatever the
/// iPhone's text size is (the system menu broke "Change Password" over two lines).
struct AccountMenu<Content: View>: View {
    @ObservedObject var nav: WebNavigator
    @ObservedObject private var store = AccountAvatarStore.shared
    private let content: Content
    @State private var isOpen = false
    /// What was picked, run once the list has closed (it may show a sheet or an alert).
    @State private var picked: (() -> Void)?

    init(nav: WebNavigator, @ViewBuilder label: () -> Content) {
        self.nav = nav
        self.content = label()
    }

    private static var fill: Color { .css(0xeef4fa) }

    private struct Entry: Identifiable {
        let title: String
        let icon: String
        var destructive = false
        let action: () -> Void
        var id: String { title }
    }

    private var entries: [Entry] {
        [
            Entry(title: "Profile", icon: "person.crop.circle") { nav.load(path: "/profile") },
            Entry(title: "Change Password", icon: "key") { AccountActions.shared.changingPassword = true },
            Entry(title: "Read & Sign", icon: "signature") { nav.load(path: "/read-sign") },
            Entry(title: "Notifications", icon: "bell") { AccountActions.shared.openNotificationSettings() },
            Entry(title: "Log Out", icon: "rectangle.portrait.and.arrow.right", destructive: true) { AccountActions.shared.confirmingSignOut = true }
        ]
    }

    var body: some View {
        menu
            .buttonStyle(.plain)
            .accessibilityLabel("Open account menu")
            .task { await store.load() }
    }

    @ViewBuilder private var menu: some View {
        if #available(iOS 16.4, *) {
            Button { isOpen = true } label: { content }
                .popover(isPresented: $isOpen, arrowEdge: .top) {
                    list
                        // The system's clear glass takes the page's colour: dark text on the dark blue pages.
                        // The colour is set twice so that it also fills the arrow.
                        .background(Self.fill.ignoresSafeArea())
                        .presentationBackground(Self.fill)
                        .presentationCompactAdaptation(.popover)
                        .onDisappear {
                            let action = picked
                            picked = nil
                            action?()
                        }
                }
        } else {
            Menu {
                if !store.name.isEmpty {
                    Section("Logged in as " + store.name) {}
                }
                ForEach(entries) { entry in
                    Button(role: entry.destructive ? .destructive : nil, action: entry.action) { Label(entry.title, systemImage: entry.icon) }
                }
            } label: {
                content
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !store.name.isEmpty {
                Text("Logged in as " + store.name)
                    .font(.system(size: 13))
                    .foregroundColor(.css(0x55637c))
                    .lineLimit(1)
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
            }
            ForEach(entries) { entry in
                Button {
                    picked = entry.action
                    isOpen = false
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: entry.icon).font(.system(size: 18)).frame(width: 26)
                        Text(entry.title).font(.system(size: 17)).lineLimit(1).fixedSize()
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(entry.destructive ? .css(0xd92d3a) : .css(0x172645))
                    .padding(.horizontal, 18)
                    .frame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .frame(width: 250)
        .environment(\.colorScheme, .light)
    }
}

/// Shows Change Password and the Log Out confirmation for every page's account menu.
struct AccountActionsHost: ViewModifier {
    @ObservedObject var nav: WebNavigator
    @ObservedObject private var actions = AccountActions.shared

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $actions.changingPassword) { ChangePasswordSheet(nav: nav) }
            .alert("Log out of MUFC?", isPresented: $actions.confirmingSignOut) {
                Button("Cancel", role: .cancel) {}
                Button("Log Out", role: .destructive) { nav.signOut() }
            }
    }
}

/// The website's Change Password dialog: new password twice; after the change the app signs out.
private struct ChangePasswordSheet: View {
    @ObservedObject var nav: WebNavigator
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirm = ""
    @State private var status = ""
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Change Password").font(.system(size: 20, weight: .bold)).foregroundColor(.css(0x172645))
                Spacer()
                Button { dismiss() } label: {
                    Text("×").font(.system(size: 24, weight: .semibold)).foregroundColor(.css(0x3a4f7a)).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .disabled(saving)
            }
            field("New password", $password)
            field("Confirm password", $confirm)
            Text("After the change you will be signed out. Sign in again with the new password.")
                .font(.system(size: 13)).foregroundColor(.css(0x4f6083))
                .fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty {
                Text(status).font(.system(size: 13, weight: .semibold)).foregroundColor(.css(0xc0392b))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { save() } label: {
                Text(saving ? "Saving…" : "Save password")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0x214fac)))
            }
            .buttonStyle(.plain)
            .disabled(saving)
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(Color.css(0xf3f6fc).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .interactiveDismissDisabled(saving)
        .presentationDetents([.medium, .large])
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .textContentType(.newPassword)
            .font(.system(size: 17))
            .foregroundColor(.css(0x1e2c48))
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0xd3d9e6)))
            .disabled(saving)
    }

    private func save() {
        guard !saving else { return }
        guard password.count >= 6 else { status = "Password should be at least 6 characters."; return }
        guard password == confirm else { status = "Passwords do not match."; return }
        saving = true
        status = ""
        Task {
            do {
                try await NativeAuth.shared.changePassword(password)
                saving = false
                dismiss()
                nav.signOut()
            } catch {
                status = error.localizedDescription
                saving = false
            }
        }
    }
}
