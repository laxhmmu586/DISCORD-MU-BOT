import SwiftUI
import PhotosUI
import UIKit

// MARK: - Native Notes
//
// The shared notebook of MUFC Desktop (server notesBook.js), laid out like Discord: the sections are
// the icon rail, the pages of the chosen section are its channels, and a page opens over them.
// Broadcast (the announcements) is a second book on the same page: the header changes between the two.
// Everyone reads it; only the server owners' accounts can add and edit (`canEdit` from the server).
// The app loads the pages without their pictures and sends one change at a time.

// MARK: Data

struct NotesMark: Identifiable, Equatable {
    enum Kind: String { case color, highlight, annotation, image }
    var id: String
    /// UTF-16 offsets in the body, as in JavaScript and NSString.
    var start: Int
    var end: Int
    let kind: Kind
    /// #rrggbb, the annotation's text, or the data URL of a picture that is not saved yet.
    var value: String?

    init(id: String = UUID().uuidString.lowercased(), start: Int, end: Int, kind: Kind, value: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.kind = kind
        self.value = value
    }

    init?(_ json: [String: Any]) {
        guard let id = json["id"] as? String, let start = json["start"] as? Int, let end = json["end"] as? Int,
              let kind = Kind(rawValue: json["type"] as? String ?? "") else { return nil }
        self.init(id: id, start: start, end: end, kind: kind, value: json["value"] as? String)
    }

    var json: [String: Any] {
        var out: [String: Any] = ["id": id, "start": start, "end": end, "type": kind.rawValue]
        if let value = value { out["value"] = value }
        return out
    }

    /// Keeps marks on their text as it changes (NotesFormat.rebase on the server).
    static func rebase(_ marks: [NotesMark], from before: String, to after: String) -> [NotesMark] {
        let old = Array(before.utf16), new = Array(after.utf16)
        if old == new { return marks }
        var start = 0, end = old.count, next = new.count
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        while end > start, next > start, old[end - 1] == new[next - 1] { end -= 1; next -= 1 }
        let delta = next - end
        return marks.compactMap { mark in
            var moved = mark
            if mark.end <= start { return mark }
            if mark.start >= end {
                moved.start += delta
                moved.end += delta
                return moved
            }
            if mark.kind == .image || (mark.start >= start && mark.end <= end) { return nil }
            moved.start = mark.start < start ? mark.start : next
            moved.end = mark.end > end ? mark.end + delta : start
            return moved.end > moved.start ? moved : nil
        }
    }
}

struct NotesPage: Identifiable, Equatable {
    let id: String
    var title: String
    var body: String
    /// The server's fingerprint of the page as it was loaded; empty for a new page.
    var tag = ""
    var marks: [NotesMark] = []
}

extension NotesPage {
    /// The page cut at its divider lines (➖➖➖ or ---): one part for each language.
    var parts: [NotesPage] {
        let text = body as NSString
        guard let divider = try? NSRegularExpression(pattern: "(?m)^[ \\t]*(?:(?:\\u2796[ \\t]*){3,}|-{3,}[ \\t]*)$") else { return [self] }
        var out: [NotesPage] = [], from = 0
        func add(_ end: Int) {
            guard end > from else { return }
            let piece = cut(from, end, id: id + "-\(out.count)")
            guard !piece.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            out.append(piece)
        }
        for match in divider.matches(in: body, range: NSRange(location: 0, length: text.length)) {
            add(match.range.location)
            from = match.range.location + match.range.length
        }
        add(text.length)
        return out
    }

    /// A piece of the page with its marks.
    private func cut(_ from: Int, _ end: Int, id: String) -> NotesPage {
        let own = marks.compactMap { mark -> NotesMark? in
            guard mark.start < end, mark.end > from else { return nil }
            var moved = mark
            moved.start = max(mark.start, from) - from
            moved.end = min(mark.end, end) - from
            return moved
        }
        return NotesPage(id: id, title: title, body: (body as NSString).substring(with: NSRange(location: from, length: end - from)), marks: own)
    }

    /// Without the empty lines before and after the text.
    var trimmed: NotesPage {
        let text = Array(body.utf16)
        var from = 0, end = text.count
        while from < end, text[from] == 10 || text[from] == 13 { from += 1 }
        while end > from, text[end - 1] == 10 || text[end - 1] == 13 { end -= 1 }
        return cut(from, end, id: id)
    }

    // Broadcast: "【BOARDING】Pre-Board" is Pre-Board in the category BOARDING (splitTitle on the server).

    static func groupName(_ text: String) -> String {
        text.filter { $0 != "【" && $0 != "】" }.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func split(_ title: String) -> (group: String, name: String) {
        guard title.hasPrefix("【"), let end = title.firstIndex(of: "】") else { return ("", title) }
        let group = groupName(String(title[..<end]))
        let name = title[title.index(after: end)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return group.isEmpty || name.isEmpty ? ("", title) : (group, name)
    }

    static func title(_ group: String, _ name: String) -> String { group.isEmpty ? name : "【\(group)】\(name)" }
}

struct NotesSection: Identifiable, Equatable {
    let id: String
    var title: String
    var pages: [NotesPage]
    /// Only the server owners get this section.
    var isPrivate = false
    /// Broadcast: the categories in their order, also the empty ones.
    var groups: [String] = []

    /// With the categories that only page names have.
    var allGroups: [String] {
        var out = groups
        for page in pages {
            let group = NotesPage.split(page.title).group
            if !group.isEmpty, !out.contains(group) { out.append(group) }
        }
        return out
    }

    var deleteQuestion: String {
        let pages = self.pages.count
        let what = pages == 0 ? "" : pages == 1 ? " and its page" : " and its \(pages) pages"
        return "Delete section “\(title)”\(what)? It is also deleted from MUFC Desktop."
    }

    /// The server refuses it when the section has another number of pages by now.
    var deletion: [String: Any] { ["type": "deleteSection", "sectionId": id, "pages": pages.count] }
}

/// The two books this page shows.
enum NotesBook: String, CaseIterable {
    /// The notebook of MUFC Desktop.
    case notes
    /// Announcements for the gate and arrivals: two fixed sections; pages named 【GROUP】 are grouped.
    case broadcast

    var title: String { self == .notes ? "Notes" : "Broadcast" }
    var symbol: String { self == .notes ? "note.text" : "megaphone.fill" }
    var path: String { self == .notes ? "/notes-book" : "/notes-broadcast" }
}

@MainActor
final class NotesModel: ObservableObject {
    let book: NotesBook
    init(_ book: NotesBook) { self.book = book }

    @Published private(set) var sections: [NotesSection] = []
    @Published private(set) var canEdit = false
    @Published private(set) var loaded = false
    @Published private(set) var problem: String?
    @Published private(set) var busy = false

    func load() async {
        do {
            let response = try await NativeAPI.request(book.path + "?view=app").check("\(book.title) could not be loaded.")
            take(response.object)
            problem = nil
        } catch {
            // What was loaded before stays readable.
            if sections.isEmpty { problem = error.localizedDescription }
        }
        loaded = true
    }

    /// Sends one change; the answer is the whole notebook as it is now.
    func send(_ change: [String: Any]) async throws {
        guard !busy else { throw NativeAPI.Failure.message("Still saving. Please wait a moment.") }
        busy = true
        defer { busy = false }
        take(try await NativeAPI.request(book.path, method: "POST", json: ["change": change]).check("\(book.title) could not be saved.").object)
    }

    private func take(_ state: [String: Any]) {
        canEdit = state["canEdit"] as? Bool ?? false
        let list = (state["notebook"] as? [String: Any])?["sections"] as? [[String: Any]] ?? []
        sections = list.map { section in
            NotesSection(id: section["id"] as? String ?? "", title: section["title"] as? String ?? "",
                         pages: (section["pages"] as? [[String: Any]] ?? []).map { page in
                NotesPage(id: page["id"] as? String ?? "", title: page["title"] as? String ?? "", body: page["body"] as? String ?? "",
                          tag: page["tag"] as? String ?? "", marks: (page["marks"] as? [[String: Any]] ?? []).compactMap(NotesMark.init))
            }, isPrivate: section["private"] as? Bool ?? false, groups: section["groups"] as? [String] ?? [])
        }
    }

    #if DEBUG
    func preview(_ list: [NotesSection]) {
        sections = list
        canEdit = true
        loaded = true
    }
    #endif
}

// MARK: Look

private enum NotesStyle {
    static let ink = Color.css(0xf2f6ff)
    static let text = Color.css(0xdce6f7)
    static let muted = Color.css(0xabb9e2)
    static let accent = Color.css(0x8fb4ff)
    static let panel = LinearGradient(colors: [.css(0x263a70, 0.92), .css(0x0b1440, 0.94)], startPoint: .top, endPoint: .bottom)
    static let edge = Color.css(0xa9c2ff, 0.18)
    static let row = Color.css(0x1b2b66, 0.85)
    static let background = LinearGradient(colors: [.css(0x14204f), .css(0x030930)], startPoint: .top, endPoint: .bottom)
    /// The height that the tab bar and its Scan button cover.
    static let tabBar: CGFloat = 104

    private static let tiles: [UInt32] = [0x2f79e6, 0x7a5af0, 0xe08a1e, 0x1fa37a, 0xd9486e, 0x1797b8, 0x5b6cf0, 0xc2571f]
    static func tile(_ index: Int) -> UInt32 { tiles[index % tiles.count] }

    static func group(_ title: String, _ all: [String]) -> Color {
        switch title {
        case "LOUNGE": return .css(0x55acee)
        case "DEPARTURE": return .css(0x78b159)
        case "BOARDING": return .css(0xaa8ed6)
        case "DELAY": return .css(0xe5484d)
        case "ARRIVAL": return .css(0xf4900c)
        case "": return muted
        default: return .css(tile(all.firstIndex(of: title) ?? all.count))
        }
    }

    /// A symbol for the section names in use; other sections show their first letters.
    static func symbol(_ title: String) -> String? {
        switch title.trimmingCharacters(in: .whitespaces).uppercased() {
        case "FLIGHT CONTROL": return "airplane"
        case "ERROR": return "exclamationmark.triangle.fill"
        case "DELAY": return "clock.fill"
        case "CODE": return "terminal.fill"
        case "DEPARTURE": return "airplane.departure"
        case "ANNOUNCEMENT": return "megaphone.fill"
        case "PROMOTION": return "tag.fill"
        case "PASSPORT": return "person.text.rectangle.fill"
        case "VISA": return "globe"
        case "RESERVATION": return "ticket.fill"
        case "ARRIVAL": return "airplane.arrival"
        case "GATE": return "door.left.hand.open"
        case "备降": return "airplane.arrival"
        case "非自愿改签": return "arrow.triangle.2.circlepath"
        case "ENROLLMENT": return "person.badge.plus"
        default: return nil
        }
    }

    static func initials(_ title: String) -> String {
        let words = title.split(separator: " ")
        if words.count > 1, words[0].first?.isASCII == true { return words.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased() }
        return String(title.prefix(2)).uppercased()
    }

    static func rgb(_ hex: String?) -> (Double, Double, Double)? {
        guard let hex = hex, hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return (Double((value >> 16) & 0xff) / 255, Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255)
    }

    /// Text colours were chosen on MUFC Desktop's page; dark ones are lightened to be read on the dark one here.
    static func textColor(_ hex: String?) -> Color? {
        guard let (r, g, b) = rgb(hex) else { return nil }
        let light = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let mix = light >= 0.45 ? 0 : min(0.62, (0.45 - light) / (1 - light) + 0.15)
        return Color(red: r + (1 - r) * mix, green: g + (1 - g) * mix, blue: b + (1 - b) * mix)
    }

    static func fill(_ hex: String?) -> Color? {
        guard let (r, g, b) = rgb(hex) else { return nil }
        return Color(red: r, green: g, blue: b)
    }
}

/// The body cut into runs of text and pictures.
private struct NotesBlock: Identifiable {
    enum Content {
        case text(AttributedString, notes: [String])
        case image(NotesMark)
    }
    let id: Int
    let content: Content

    static func blocks(_ page: NotesPage) -> [NotesBlock] {
        let body = page.body as NSString
        var out: [NotesBlock] = [], from = 0
        func text(_ end: Int) {
            guard end > from else { return }
            let marks = page.marks.filter { $0.kind != .image && $0.start < end && $0.end > from }
            var cuts = Set([from, end])
            for mark in marks {
                cuts.insert(max(mark.start, from))
                cuts.insert(min(mark.end, end))
            }
            let points = cuts.sorted()
            var string = AttributedString()
            for (a, b) in zip(points, points.dropFirst()) {
                var run = AttributedString(body.substring(with: NSRange(location: a, length: b - a)))
                let here = marks.filter { $0.start <= a && $0.end >= b }
                let color = here.last { $0.kind == .color }?.value
                if let light = NotesStyle.fill(here.last(where: { $0.kind == .highlight })?.value) {
                    // On a highlight the original colour is the readable one.
                    let ink: Color = NotesStyle.fill(color) ?? .css(0x10213f)
                    run.swiftUI.backgroundColor = light
                    run.swiftUI.foregroundColor = ink
                } else if let ink = NotesStyle.textColor(color) {
                    run.swiftUI.foregroundColor = ink
                }
                if here.contains(where: { $0.kind == .annotation }) { run.swiftUI.underlineStyle = Text.LineStyle.single }
                string += run
            }
            let plain = String(string.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty {
                let notes = marks.filter { $0.kind == .annotation }.sorted { $0.start < $1.start }.map { mark in
                    let a = max(mark.start, from), b = min(mark.end, end)
                    return "“" + body.substring(with: NSRange(location: a, length: b - a)) + "”  " + (mark.value ?? "")
                }
                out.append(NotesBlock(id: out.count, content: .text(trimmed(string), notes: notes)))
            }
        }
        for image in page.marks.filter({ $0.kind == .image }).sorted(by: { $0.start < $1.start })
        where image.start >= from && image.end <= body.length {
            text(image.start)
            out.append(NotesBlock(id: out.count, content: .image(image)))
            from = image.end
        }
        text(body.length)
        return out
    }

    private static func trimmed(_ string: AttributedString) -> AttributedString {
        var out = string
        while let last = out.characters.last, last.isWhitespace { out.characters.removeLast() }
        while let first = out.characters.first, first.isNewline { out.characters.removeFirst() }
        return out
    }
}

/// A picture of a page. A mark that is not saved yet carries its data; others come from the server.
private struct NotesPicture: View {
    let mark: NotesMark
    let book: NotesBook
    var open: ((UIImage) -> Void)?
    @State private var image: UIImage?
    @State private var failed = false
    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NotesStyle.edge))
                    .onTapGesture { open?(image) }
                    .accessibilityLabel("Picture")
                    .accessibilityAddTraits(.isButton)
            } else {
                Button { Task { await load() } } label: {
                    Group {
                        if failed {
                            Label("Picture not loaded. Tap to try again.", systemImage: "arrow.clockwise")
                                .font(.system(size: 13)).foregroundColor(NotesStyle.muted)
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NotesStyle.row))
                }
                .buttonStyle(.plain)
                .disabled(!failed)
            }
        }
        .task(id: mark.id) { await load() }
    }

    private func load() async {
        if let saved = Self.cache.object(forKey: mark.id as NSString) { image = saved; return }
        failed = false
        do {
            let data: Data?
            if let value = mark.value, let comma = value.firstIndex(of: ",") {
                data = Data(base64Encoded: String(value[value.index(after: comma)...]))
            } else {
                let id = mark.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? mark.id
                data = try await NativeAPI.request(book.path + "/image/" + id).check().body
            }
            guard let data = data, let picture = UIImage(data: data) else { failed = true; return }
            Self.cache.setObject(picture, forKey: mark.id as NSString)
            image = picture
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

private struct NotesPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: - Page

/// Notes and Broadcast on one page. It opens with the book that was used last.
struct NativeNotesView: View {
    @ObservedObject var nav: WebNavigator
    @AppStorage("mufc.notes.book") private var book: NotesBook = .notes
    @StateObject private var notes = NotesModel(.notes)
    @StateObject private var broadcast = NotesModel(.broadcast)

    var body: some View {
        NotesBookView(nav: nav, model: book == .notes ? notes : broadcast, book: $book)
            .id(book)
    }
}

private struct NotesBookView: View {
    private struct Place: Equatable {
        let section: String
        let page: String
    }
    private struct Editing: Identifiable {
        let section: String
        let page: NotesPage
        var id: String { page.id }
    }
    private enum Naming {
        case add
        case rename(String)
    }

    @ObservedObject var nav: WebNavigator
    @ObservedObject var model: NotesModel
    @Binding var book: NotesBook
    @AppStorage private var chosen: String
    @State private var place: Place?
    @State private var query = ""
    @State private var editing: Editing?
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deletingSection = false
    @State private var arranging = false
    @State private var deletingPage = false
    @State private var failure: String?
    @State private var photo: NotesPhoto?
    @FocusState private var searching: Bool
    @Namespace private var drops
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(nav: WebNavigator, model: NotesModel, book: Binding<NotesBook>) {
        self.nav = nav
        self.model = model
        _book = book
        _chosen = AppStorage(wrappedValue: "", model.book == .notes ? "mufc.notes.section" : "mufc.broadcast.section")
    }

    /// Broadcast always has Departure and Arrival; in Notes the sections can be changed.
    private var canEditSections: Bool { model.canEdit && model.book == .notes }

    private var section: NotesSection? { model.sections.first { $0.id == chosen } ?? model.sections.first }
    private var openPage: NotesPage? {
        guard let place = place else { return nil }
        return model.sections.first { $0.id == place.section }?.pages.first { $0.id == place.page }
    }
    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                browser
                    .accessibilityHidden(openPage != nil)
                if let page = openPage {
                    reader(page)
                        .background(IndigoBackdrop().ignoresSafeArea())
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .background(IndigoBackdrop().ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .task { await start() }
        .fullScreenCover(item: $editing) { item in
            NotesEditor(page: item.page, isNew: item.page.tag.isEmpty, book: model.book,
                        groups: model.sections.first { $0.id == item.section }?.allGroups ?? []) { page in try await save(page, in: item.section) }
        }
        .sheet(isPresented: $arranging) { arranger }
        .fullScreenCover(item: $photo) { item in NotesPhotoView(image: item.image) }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Section name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveName() }
        }
        .alert(model.book.title, isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func start() async {
        #if DEBUG
        if let shot = ProcessInfo.processInfo.environment["MUFC_SHOT"] { preview(shot); return }
        #endif
        if !model.loaded || model.sections.isEmpty { await model.load() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            // The only back button: from a page to the list, from the list to Flights.
            Button { if openPage != nil { close() } else { nav.load(path: "/flights.html") } } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                    .foregroundColor(NotesStyle.accent)
                    .frame(width: 44, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(openPage != nil ? "Back to pages" : "Open Flights")
            if openPage != nil {
                Text(model.book.title).font(.system(size: 22, weight: .bold)).foregroundColor(NotesStyle.ink)
                    .accessibilityAddTraits(.isHeader)
            } else {
                bookSwitch
            }
            if model.busy { ProgressView().tint(.white) }
            Spacer(minLength: 0)
            AccountAvatarButton(nav: nav)
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .frame(height: 60)
        .overlay(Rectangle().fill(NotesStyle.edge).frame(height: 1), alignment: .bottom)
    }

    /// Changes between Notes and Broadcast.
    private var bookSwitch: some View {
        HStack(spacing: 2) {
            ForEach(NotesBook.allCases, id: \.self) { item in
                let selected = item == model.book
                Button { searching = false; book = item } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol).font(.system(size: 13, weight: .semibold))
                        Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundColor(selected ? IndigoButtonGlass.ink : NotesStyle.muted)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background { if selected { IndigoButtonGlass(radius: 12) } }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.css(0x050c33, 0.7)))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(NotesStyle.edge))
    }

    // MARK: Sections and their pages

    @ViewBuilder private var browser: some View {
        if !model.loaded {
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let problem = model.problem {
            VStack {
                NativeErrorCard(title: "\(model.book.title) unavailable", message: problem) { Task { await model.load() } }
                Spacer()
            }
            .padding(20)
        } else {
            HStack(alignment: .top, spacing: 8) {
                rail
                channels
            }
            .padding(.leading, 8)
        }
    }

    private var rail: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, item in
                        railButton(item, index)
                    }
                    if canEditSections {
                        Button { name = ""; naming = .add } label: {
                            railLabel("Add") {
                                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundColor(.css(0x4fd08b))
                                    .frame(width: 38, height: 38)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(NotesStyle.row))
                            }
                        }
                        .buttonStyle(WaterPress(tint: .css(0x4fd08b)))
                        .accessibilityLabel("Add section")
                        if !model.sections.isEmpty {
                            Button { arranging = true } label: {
                                railLabel("Edit") {
                                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 15, weight: .semibold)).foregroundColor(NotesStyle.accent)
                                        .frame(width: 38, height: 38)
                                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(NotesStyle.row))
                                }
                            }
                            .buttonStyle(WaterPress(tint: NotesStyle.accent))
                            .accessibilityLabel("Reorder or delete sections")
                        }
                    }
                }
                .padding(.vertical, 8)
                .animation(reduceMotion ? nil : WaterDrop.glide, value: section?.id)
            }
            .onAppear { if let id = section?.id { reader.scrollTo(id) } }
        }
        .frame(width: 68)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(NotesStyle.panel)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(NotesStyle.edge)))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.top, 12)
        .padding(.bottom, NotesStyle.tabBar)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private func railButton(_ item: NotesSection, _ index: Int) -> some View {
        let selected = words.isEmpty && item.id == section?.id
        return Button {
            query = ""
            searching = false
            chosen = item.id
        } label: {
            railLabel(item.title, selected: selected) {
                tile(item.title, index, 36)
                    .overlay(alignment: .bottomTrailing) {
                        if item.isPrivate {
                            Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)).foregroundColor(.white)
                                .frame(width: 16, height: 16).background(Circle().fill(Color.css(0x0a1238))).offset(x: 5, y: 5)
                        }
                    }
            }
        }
        .buttonStyle(WaterPress(tint: NotesStyle.accent))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(item.id)
    }

    private func railLabel<Icon: View>(_ title: String, selected: Bool = false, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 3) {
            icon()
                .frame(width: 54, height: 52)
                .background { if selected { WaterDrop(dark: true).placed(in: drops) } }
            Text(title)
                .font(.system(size: 9.5, weight: selected ? .bold : .medium))
                .foregroundColor(selected ? NotesStyle.ink : NotesStyle.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 62)
        }
        .padding(.bottom, 4)
        .contentShape(Rectangle())
    }

    private func tile(_ title: String, _ index: Int, _ size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        return shape.fill(Color.css(NotesStyle.tile(index)))
            .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom)))
            .overlay {
                if let symbol = NotesStyle.symbol(title) {
                    Image(systemName: symbol).font(.system(size: size * 0.44, weight: .semibold)).foregroundColor(.white)
                } else {
                    Text(NotesStyle.initials(title)).font(.system(size: size * 0.38, weight: .heavy)).foregroundColor(.white)
                }
            }
            .frame(width: size, height: size)
    }

    private var channels: some View {
        VStack(spacing: 10) {
            search
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if !words.isEmpty {
                        results
                    } else if let section = section {
                        sectionHeader(section)
                        ForEach(groups(section)) { group in
                            if !group.title.isEmpty || !section.allGroups.isEmpty { groupHeader(group.title, section) }
                            ForEach(group.pages) { page in
                                row(page, title: name(page)) { open(page, in: section) }
                            }
                        }
                        if section.pages.isEmpty { hint(model.canEdit ? "Nothing here yet. Tap + to add." : "Nothing here yet.") }
                    } else {
                        hint(model.canEdit ? "Tap + to add the first section." : "There are no notes yet.")
                    }
                }
                .padding(.bottom, NotesStyle.tabBar + 10)
            }
            .scrollDismissesKeyboard(.immediately)
            .pullToRefresh { await model.load() }
        }
        .padding(.top, 12)
        .padding(.trailing, 12)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundColor(NotesStyle.muted)
            TextField("", text: $query, prompt: Text(model.book == .notes ? "Search all notes" : "Search broadcasts").foregroundColor(NotesStyle.muted))
                .font(.system(size: 16)).foregroundColor(NotesStyle.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($searching)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(NotesStyle.muted).frame(width: 30, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.css(0x050c33, 0.7)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(NotesStyle.edge))
    }

    private func sectionHeader(_ section: NotesSection) -> some View {
        HStack(spacing: 4) {
            Text(section.title).font(.system(size: 18, weight: .bold)).foregroundColor(NotesStyle.ink)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            if section.isPrivate {
                Image(systemName: "lock.fill").font(.system(size: 12)).foregroundColor(NotesStyle.muted)
                    .accessibilityLabel("Only administrators see this section")
            }
            Spacer(minLength: 0)
            if canEditSections {
                Menu {
                    Button { name = section.title; naming = .rename(section.id) } label: { Label("Rename section", systemImage: "pencil") }
                    Button { send(["type": "setPrivate", "sectionId": section.id, "private": !section.isPrivate]) } label: {
                        if section.isPrivate { Label("Show to everyone", systemImage: "lock.open") } else { Label("Only administrators", systemImage: "lock") }
                    }
                    Button { arranging = true } label: { Label("Reorder sections", systemImage: "arrow.up.arrow.down") }
                    Button(role: .destructive) { deletingSection = true } label: { Label("Delete section", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundColor(NotesStyle.muted)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Section options")
            }
            if model.canEdit, model.book == .broadcast {
                Button { arranging = true } label: {
                    Image(systemName: "folder.badge.gearshape").font(.system(size: 16, weight: .semibold)).foregroundColor(NotesStyle.accent)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit categories")
            }
            if model.canEdit {
                Button { editing = Editing(section: section.id, page: NotesPage(id: UUID().uuidString.lowercased(), title: "", body: "")) } label: {
                    Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundColor(NotesStyle.accent)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add page")
            }
        }
        .padding(.leading, 8)
        .frame(minHeight: 44)
        .confirmationDialog(section.deleteQuestion, isPresented: $deletingSection, titleVisibility: .visible) {
            Button("Delete section", role: .destructive) { send(section.deletion) }
        }
    }

    private struct PageGroup: Identifiable {
        let title: String
        var pages: [NotesPage]
        var id: String { title }
    }

    private func name(_ page: NotesPage) -> String { model.book == .broadcast ? NotesPage.split(page.title).name : page.title }

    /// The pages by category; pages without one come last.
    private func groups(_ section: NotesSection) -> [PageGroup] {
        guard model.book == .broadcast else { return [PageGroup(title: "", pages: section.pages)] }
        return (section.allGroups + [""]).map { group in
            PageGroup(title: group, pages: section.pages.filter { NotesPage.split($0.title).group == group })
        }
        .filter { !$0.pages.isEmpty || (model.canEdit && !$0.title.isEmpty) }
    }

    private func pageCount(_ count: Int, _ one: String) -> String { count == 1 ? "1 \(one)" : "\(count) \(one)s" }

    @ViewBuilder private var arranger: some View {
        if model.book == .notes {
            NotesArranger(model: model, title: "Sections", one: "section", footer: "Drag to reorder. Changes also appear in MUFC Desktop.", rows: {
                model.sections.enumerated().map { index, item in
                    .init(id: item.id, title: item.title, detail: pageCount(item.pages.count, "page"), isPrivate: item.isPrivate,
                          icon: AnyView(tile(item.title, index, 32)), deleteQuestion: item.deleteQuestion, deletion: item.deletion)
                }
            }, order: { ["type": "orderSections", "sectionIds": $0] },
               add: { ["type": "addSection", "sectionId": UUID().uuidString.lowercased(), "title": $0] },
               rename: { ["type": "renameSection", "sectionId": $0, "title": $1] })
        } else if let id = section?.id {
            NotesArranger(model: model, title: "Categories", one: "category", footer: "Drag to reorder. Broadcasts of a deleted category are kept under OTHER.", rows: {
                guard let section = model.sections.first(where: { $0.id == id }) else { return [] }
                return section.allGroups.map { group in
                    let count = section.pages.filter { NotesPage.split($0.title).group == group }.count
                    return .init(id: group, title: group, detail: pageCount(count, "broadcast"),
                                 icon: AnyView(Circle().fill(NotesStyle.group(group, section.allGroups)).frame(width: 14, height: 14)),
                                 deleteQuestion: "Delete category “\(group)”?" + (count == 0 ? "" : " Its broadcasts are kept under OTHER."),
                                 deletion: ["type": "deleteGroup", "sectionId": id, "group": group])
                }
            }, order: { ["type": "orderGroups", "sectionId": id, "groups": $0] },
               add: { ["type": "addGroup", "sectionId": id, "title": $0] },
               rename: { ["type": "renameGroup", "sectionId": id, "group": $0, "title": $1] })
        }
    }

    private func groupHeader(_ title: String, _ section: NotesSection) -> some View {
        HStack(spacing: 8) {
            Circle().fill(NotesStyle.group(title, section.allGroups)).frame(width: 9, height: 9)
            Text(title.isEmpty ? "OTHER" : title).font(.system(size: 12, weight: .heavy)).tracking(1.5).foregroundColor(NotesStyle.muted)
        }
        .padding(.leading, 10)
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ page: NotesPage, title: String? = nil, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("#").font(.system(size: 19, weight: .semibold)).foregroundColor(NotesStyle.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title ?? page.title).font(.system(size: 16, weight: .medium)).foregroundColor(NotesStyle.text)
                        .multilineTextAlignment(.leading)
                    if let detail = detail {
                        Text(detail).font(.system(size: 13)).foregroundColor(NotesStyle.muted).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NotesRowPress())
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).foregroundColor(NotesStyle.muted).padding(.horizontal, 10).padding(.vertical, 14)
    }

    @ViewBuilder private var results: some View {
        let found = model.sections.flatMap { section in
            section.pages.filter { $0.title.localizedCaseInsensitiveContains(words) || $0.body.localizedCaseInsensitiveContains(words) }
                .map { (section, $0) }
        }
        if found.isEmpty { hint("Nothing found for “\(words)”.") }
        ForEach(found, id: \.1.id) { section, page in
            row(page, title: name(page), detail: section.title + snippet(page)) { open(page, in: section) }
        }
    }

    /// The line of the page that has the searched words.
    private func snippet(_ page: NotesPage) -> String {
        guard let line = page.body.components(separatedBy: .newlines).first(where: { $0.localizedCaseInsensitiveContains(words) }) else { return "" }
        return " · " + line.trimmingCharacters(in: .whitespaces)
    }

    // MARK: One page

    private func open(_ page: NotesPage, in section: NotesSection) {
        searching = false
        withAnimation(.easeOut(duration: 0.25)) { place = Place(section: section.id, page: page.id) }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.22)) { place = nil }
    }

    private func reader(_ page: NotesPage) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("#").font(.system(size: 19, weight: .semibold)).foregroundColor(NotesStyle.muted)
                Text(name(page)).font(.system(size: 17, weight: .bold)).foregroundColor(NotesStyle.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { UIPasteboard.general.string = page.body } label: { tool("doc.on.doc") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy page text")
                if model.canEdit, let place = place {
                    Button { editing = Editing(section: place.section, page: page) } label: { tool("pencil") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit page")
                    Button { deletingPage = true } label: { tool("trash") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete page")
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .frame(minHeight: 52)
            .overlay(Rectangle().fill(NotesStyle.edge).frame(height: 1), alignment: .bottom)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let parts = model.book == .broadcast ? page.parts : [page]
                    if parts.allSatisfy({ NotesBlock.blocks($0).isEmpty }) { hint("This page is empty.") }
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        if model.book == .broadcast { card(part) } else { content(part, size: 16) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, NotesStyle.tabBar + 16)
            }
            .pullToRefresh { await model.load() }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 30, coordinateSpace: .global).onEnded { value in
            if value.startLocation.x < 60, value.translation.width > 60, abs(value.translation.height) < value.translation.width * 0.6 { close() }
        })
        .confirmationDialog("Delete page “\(name(page))”? \(model.book == .notes ? "It is also deleted from MUFC Desktop." : "")", isPresented: $deletingPage, titleVisibility: .visible) {
            Button("Delete page", role: .destructive) {
                guard let place = place else { return }
                send(["type": "deletePage", "sectionId": place.section, "pageId": page.id, "tag": page.tag]) { self.place = nil }
            }
        }
    }

    @ViewBuilder private func content(_ page: NotesPage, size: CGFloat) -> some View {
        ForEach(NotesBlock.blocks(page)) { block in
            switch block.content {
            case let .text(text, notes):
                Text(text).font(.system(size: size)).foregroundColor(NotesStyle.text).lineSpacing(size * 0.32)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in annotation(note) }
            case let .image(mark):
                NotesPicture(mark: mark, book: model.book) { photo = NotesPhoto(image: $0) }
            }
        }
    }

    /// One language of an announcement, large enough to read aloud from.
    private func card(_ page: NotesPage) -> some View {
        VStack(alignment: .leading, spacing: 14) { content(page, size: 20) }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HomeGlass(radius: 18))
    }

    private func tool(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundColor(NotesStyle.accent)
            .frame(width: 40, height: 44).contentShape(Rectangle())
    }

    private func annotation(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "text.bubble.fill").font(.system(size: 12)).foregroundColor(NotesStyle.accent)
            Text(text).font(.system(size: 14)).foregroundColor(NotesStyle.muted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(NotesStyle.row))
        .accessibilityElement(children: .combine)
    }

    // MARK: Changes

    private var namingTitle: String {
        if case .rename = naming { return "Rename section" }
        return "New section"
    }

    private func saveName() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if case let .rename(id) = naming {
            send(["type": "renameSection", "sectionId": id, "title": title])
        } else {
            let id = UUID().uuidString.lowercased()
            send(["type": "addSection", "sectionId": id, "title": title]) { chosen = id }
        }
    }

    private func send(_ change: [String: Any], then done: @escaping () -> Void = {}) {
        Task {
            do {
                try await model.send(change)
                done()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func save(_ page: NotesPage, in section: String) async throws {
        var change: [String: Any] = ["type": page.tag.isEmpty ? "addPage" : "savePage", "sectionId": section, "pageId": page.id,
                                     "title": page.title, "body": page.body, "marks": page.marks.map { $0.json }]
        if !page.tag.isEmpty { change["tag"] = page.tag }
        try await model.send(change)
        place = Place(section: section, page: page.id)
    }

    #if DEBUG
    /// Made-up pages for the layout pictures.
    private func preview(_ shot: String) {
        if model.book == .broadcast {
            let body = "请乘坐 MU000 的旅客前往 ____ 号登机口登机。感谢您的配合。\n➖➖➖➖➖\n請乘坐 MU000 的旅客前往 ____ 號登機口登機。感謝您的配合。\n➖➖➖➖➖\nLadies and gentlemen, MU000 is now boarding at Gate ____. Thank you for your cooperation."
            let titles = ["【LOUNGE】贵宾室广播", "【DEPARTURE】Duty Free", "【DEPARTURE】登机顺序", "【DEPARTURE】GATE CHANGE", "【BOARDING】Pre-Board", "【BOARDING】ALL PASSENGERS", "【DELAY】Delay Boarding Announcement"]
            let pages = titles.map { NotesPage(id: $0, title: $0, body: body, tag: "x") }
            model.preview([NotesSection(id: "departure", title: "Departure", pages: pages), NotesSection(id: "arrival", title: "Arrival", pages: [])])
            if shot.contains("page") { place = Place(section: "departure", page: titles[0]) }
            if shot.contains("edit") { editing = Editing(section: "departure", page: pages[0]) }
            if shot.contains("new") { editing = Editing(section: "departure", page: NotesPage(id: "new", title: "", body: "")) }
            if shot.contains("arrange") { arranging = true }
            return
        }
        let body = "BEFORE\nStep 1      Open the counter\nStep 2      Check the list\n\nDURING THE FLIGHT\nAsk at the desk\n\nWHAT TO DO AFTERWARDS"
        let marks = [NotesMark(start: 0, end: 6, kind: .highlight, value: "#fff1a8"), NotesMark(start: 7, end: 13, kind: .color, value: "#c62828"),
                     NotesMark(start: 64, end: 81, kind: .color, value: "#2b29c7"), NotesMark(start: 110, end: 120, kind: .annotation, value: "Ask the supervisor first")]
        let page = NotesPage(id: "p1", title: "Sample page", body: body, tag: "x", marks: marks)
        let names = ["Opening the counter", "Boarding steps", "Baggage questions", "Delay checklist", "示例页面"]
        let pages = [page] + names.map { NotesPage(id: $0, title: $0, body: "Text", tag: "x") }
        model.preview(["Check-in", "Gate", "DELAY", "CODE", "Arrival", "Training"]
            .map { NotesSection(id: $0, title: $0, pages: pages, isPrivate: $0 == "Training") })
        chosen = "CODE"
        if shot.contains("page") { place = Place(section: "CODE", page: "p1") }
        if shot.contains("edit") { editing = Editing(section: "CODE", page: page) }
        if shot.contains("search") { query = "boarding" }
        if shot.contains("arrange") { arranging = true }
    }
    #endif
}

/// Sections or categories in a list: drag to reorder, the red button to delete, the pencil to rename.
/// Only for who can edit.
private struct NotesArranger: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        let detail: String
        var isPrivate = false
        let icon: AnyView
        let deleteQuestion: String
        let deletion: [String: Any]
    }

    @ObservedObject var model: NotesModel
    let title: String
    let one: String
    let footer: String
    let rows: () -> [Row]
    let order: ([String]) -> [String: Any]
    let add: (String) -> [String: Any]
    let rename: (String, String) -> [String: Any]
    @Environment(\.dismiss) private var dismiss
    @State private var list: [Row] = []
    @State private var deleting: Row?
    @State private var renaming: Row?
    @State private var naming = false
    @State private var name = ""
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(list) { row in line(row).listRowBackground(Color.css(0x1b2b66)) }
                        .onMove { from, to in
                            list.move(fromOffsets: from, toOffset: to)
                            send(order(list.map(\.id)))
                        }
                        .onDelete { places in deleting = places.first.map { list[$0] } }
                } footer: {
                    Text(footer).foregroundColor(NotesStyle.muted)
                }
                Section {
                    Button { ask(nil) } label: { Label("Add \(one)", systemImage: "plus").font(.system(size: 16, weight: .semibold)) }
                        .foregroundColor(.css(0x4fd08b))
                        .listRowBackground(Color.css(0x1b2b66))
                }
            }
            .environment(\.editMode, .constant(.active))
            .disabled(model.busy)
            .scrollContentBackground(.hidden)
            .background(NotesStyle.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { if model.busy { ProgressView().tint(.white) } }
            }
        }
        .tint(NotesStyle.accent)
        .preferredColorScheme(.dark)
        .onAppear { list = rows() }
        .alert(deleting?.deleteQuestion ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { row in
            Button("Cancel", role: .cancel) { list = rows() }
            Button("Delete", role: .destructive) { send(row.deletion) }
        }
        .alert(renaming == nil ? "New \(one)" : "Rename \(one)", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                send(renaming.map { rename($0.id, text) } ?? add(text))
            }
        }
        .alert(model.book.title, isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func line(_ row: Row) -> some View {
        HStack(spacing: 12) {
            row.icon
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 16, weight: .semibold)).foregroundColor(NotesStyle.ink).lineLimit(2)
                Text(row.detail).font(.system(size: 13)).foregroundColor(NotesStyle.muted)
            }
            Spacer(minLength: 0)
            if row.isPrivate {
                Image(systemName: "lock.fill").font(.system(size: 12)).foregroundColor(NotesStyle.muted)
                    .accessibilityLabel("Only administrators see this section")
            }
            Button { ask(row) } label: {
                Image(systemName: "pencil").font(.system(size: 15, weight: .semibold)).foregroundColor(NotesStyle.accent)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Rename \(row.title)")
        }
        .padding(.vertical, 2)
    }

    private func ask(_ row: Row?) {
        renaming = row
        name = row?.title ?? ""
        naming = true
    }

    /// The list then shows what the server has, also when it refused the change.
    private func send(_ change: [String: Any]) {
        Task {
            do { try await model.send(change) } catch {
                failure = error.localizedDescription
                await model.load()
            }
            list = rows()
        }
    }
}

private struct NotesRowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(configuration.isPressed ? NotesStyle.row : .clear))
    }
}

/// A picture on the whole screen; pinch or double tap to enlarge.
private struct NotesPhotoView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            NotesZoom(image: image).ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.black.opacity(0.55)))
            }
            .padding(14)
            .accessibilityLabel("Close")
        }
    }
}

struct NotesZoom: UIViewRepresentable {
    let image: UIImage

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()

        init(image: UIImage) {
            super.init(frame: .zero)
            picture.image = image
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            delegate = self
            maximumZoomScale = 6
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            let twice = UITapGestureRecognizer(target: self, action: #selector(toggle))
            twice.numberOfTapsRequired = 2
            addGestureRecognizer(twice)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            if zoomScale == 1, picture.frame.size != bounds.size {
                picture.frame = CGRect(origin: .zero, size: bounds.size)
                contentSize = bounds.size
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func toggle() { setZoomScale(zoomScale > 1 ? 1 : 2.5, animated: true) }
    }

    func makeUIView(context: Context) -> ZoomView { ZoomView(image: image) }
    func updateUIView(_ view: ZoomView, context: Context) {}
}

// MARK: - Editor

private struct NotesEditor: View {
    let isNew: Bool
    let book: NotesBook
    /// Broadcast: the categories to choose from.
    let groups: [String]
    let save: (NotesPage) async throws -> Void
    private let original: NotesPage
    /// Broadcast has a box for each language; a page of Notes is one box.
    @State private var boxes: [NotesPage]
    @State private var current: String
    @State private var focusing: String?
    @State private var title: String
    @State private var group: String
    @State private var newGroup: String?
    @State private var namingGroup = false
    @State private var name = ""
    @State private var deletingBox: String?
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var saving = false
    @State private var leaving = false
    @State private var status = ""
    @State private var photo: PhotosPickerItem?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(page: NotesPage, isNew: Bool, book: NotesBook, groups: [String], save: @escaping (NotesPage) async throws -> Void) {
        self.isNew = isNew
        self.book = book
        self.groups = groups
        self.save = save
        var boxes = [page]
        var named = (group: "", name: page.title)
        if book == .broadcast {
            boxes = page.parts.map(\.trimmed)
            if boxes.isEmpty { boxes = [Self.emptyBox()] }
            named = NotesPage.split(page.title)
        }
        original = Self.join(boxes, page, title: NotesPage.title(named.group, named.name), book)
        _boxes = State(initialValue: boxes)
        _current = State(initialValue: boxes[0].id)
        _title = State(initialValue: named.name)
        _group = State(initialValue: named.group)
    }

    private static func emptyBox() -> NotesPage { NotesPage(id: UUID().uuidString, title: "", body: "") }

    /// The page as it is saved: the boxes with a divider line between them.
    private static func join(_ boxes: [NotesPage], _ page: NotesPage, title: String, _ book: NotesBook) -> NotesPage {
        var out = page
        out.title = title
        if book == .notes {
            out.body = boxes[0].body
            out.marks = boxes[0].marks
            return out
        }
        out.body = ""
        out.marks = []
        var ids = Set<String>()
        for box in boxes.map(\.trimmed) where !box.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !out.body.isEmpty { out.body += "\n➖➖➖➖➖\n" }
            let from = out.body.utf16.count
            out.body += box.body
            for mark in box.marks {
                // A colour that ran over a divider is in two boxes now.
                let id = ids.insert(mark.id).inserted ? mark.id : UUID().uuidString.lowercased()
                out.marks.append(NotesMark(id: id, start: mark.start + from, end: mark.end + from, kind: mark.kind, value: mark.value))
            }
        }
        return out
    }

    private var edited: NotesPage {
        Self.join(boxes, original, title: NotesPage.title(group, title.trimmingCharacters(in: .whitespacesAndNewlines)), book)
    }

    /// The box that the colours and pictures go to.
    private var page: NotesPage {
        get { boxes.first { $0.id == current } ?? boxes[0] }
        nonmutating set { if let index = boxes.firstIndex(where: { $0.id == newValue.id }) { boxes[index] = newValue } }
    }

    private func binding<Value>(_ box: NotesPage, _ key: WritableKeyPath<NotesPage, Value>) -> Binding<Value> {
        Binding(get: { (boxes.first { $0.id == box.id } ?? box)[keyPath: key] },
                set: { value in if let index = boxes.firstIndex(where: { $0.id == box.id }) { boxes[index][keyPath: key] = value } })
    }

    private var heading: String {
        let what = book == .notes ? "page" : "broadcast"
        return isNew ? "New \(what)" : "Edit \(what)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { if edited == original { dismiss() } else { leaving = true } }
                    .foregroundColor(NotesStyle.accent)
                    .disabled(saving)
                Spacer()
                Text(heading).font(.system(size: 17, weight: .bold)).foregroundColor(NotesStyle.ink)
                Spacer()
                Button { submit() } label: {
                    if saving { ProgressView().tint(.white) } else { Text("Save").bold() }
                }
                .foregroundColor(NotesStyle.accent)
                .disabled(saving || edited == original)
            }
            .font(.system(size: 17))
            .padding(.horizontal, 18)
            .frame(height: 54)
            .overlay(Rectangle().fill(NotesStyle.edge).frame(height: 1), alignment: .bottom)
            if book == .broadcast { categories }
            HStack(spacing: 10) {
                Text("#").font(.system(size: 21, weight: .semibold)).foregroundColor(NotesStyle.muted)
                TextField("", text: $title, prompt: Text(book == .notes ? "Page name" : "Title").foregroundColor(NotesStyle.muted))
                    .font(.system(size: 19, weight: .bold)).foregroundColor(NotesStyle.ink)
                    .focused($titleFocused)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            if !status.isEmpty {
                Text(status).font(.system(size: 14, weight: .medium)).foregroundColor(.css(0xff9c93))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 8)
            }
            if book == .notes {
                NotesTextView(text: binding(boxes[0], \.body), marks: binding(boxes[0], \.marks), selection: $selection)
                    .background(Color.css(0x050c33, 0.6))
            } else {
                boxList
            }
            tools
        }
        .background(NotesStyle.background.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled()
        // A new broadcast starts with its category.
        .onAppear { if isNew, book == .notes || groups.isEmpty { titleFocused = true } }
        .onChange(of: photo) { item in
            guard let item = item else { return }
            photo = nil
            Task { await add(item) }
        }
        .confirmationDialog("Discard your changes?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .alert("New category", isPresented: $namingGroup) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                let text = NotesPage.groupName(name)
                guard !text.isEmpty else { return }
                if !groups.contains(text) { newGroup = text }
                choose(text)
            }
        }
        .alert("Delete this box?", isPresented: Binding(get: { deletingBox != nil }, set: { if !$0 { deletingBox = nil } }), presenting: deletingBox) { id in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { remove(id) }
        }
    }

    // MARK: Broadcast: category and boxes

    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groups + (newGroup.map { [$0] } ?? []), id: \.self) { item in
                    chip(item, color: NotesStyle.group(item, groups), selected: item == group) { choose(item == group ? "" : item) }
                }
                chip("New category", symbol: "plus", color: .css(0x4fd08b), selected: false) { name = ""; namingGroup = true }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 4)
        }
    }

    private func chip(_ text: String, symbol: String? = nil, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol = symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundColor(color)
                } else {
                    Circle().fill(color).frame(width: 9, height: 9)
                }
                Text(text).font(.system(size: 14, weight: .semibold)).foregroundColor(selected ? .white : NotesStyle.text).lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(height: 38)
            .background(Capsule().fill(selected ? Color.css(0x3b60dc) : NotesStyle.row))
            .overlay(Capsule().strokeBorder(selected ? NotesStyle.accent : NotesStyle.edge, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ value: String) {
        group = value
        status = ""
        if title.isEmpty, !value.isEmpty { titleFocused = true }
    }

    private var boxList: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(Array(boxes.enumerated()), id: \.element.id) { index, box in boxCard(box, index) }
                Button {
                    let box = Self.emptyBox()
                    boxes.append(box)
                    focusing = box.id
                } label: {
                    Label("Add box", systemImage: "plus")
                        .font(.system(size: 16, weight: .semibold)).foregroundColor(NotesStyle.accent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(NotesStyle.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.css(0x050c33, 0.6))
    }

    private func boxCard(_ box: NotesPage, _ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 0) {
            HStack {
                Text("\(index + 1)").font(.system(size: 13, weight: .heavy)).foregroundColor(NotesStyle.muted)
                Spacer(minLength: 0)
                if boxes.count > 1 {
                    Button {
                        if box.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { remove(box.id) } else { deletingBox = box.id }
                    } label: {
                        Image(systemName: "trash").font(.system(size: 15, weight: .semibold)).foregroundColor(.css(0xff9c93))
                            .frame(width: 44, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete box \(index + 1)")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .frame(height: 40)
            NotesTextView(text: binding(box, \.body), marks: binding(box, \.marks),
                          selection: Binding(get: { box.id == current ? selection : NSRange(location: 0, length: 0) },
                                             set: { if box.id == current { selection = $0 } }),
                          grows: true, focus: focusing == box.id) { range in
                current = box.id
                selection = range
                focusing = nil
            }
        }
        .background(shape.fill(NotesStyle.row))
        .overlay(shape.strokeBorder(box.id == current ? NotesStyle.accent.opacity(0.7) : NotesStyle.edge))
    }

    private func remove(_ id: String) {
        guard boxes.count > 1 else { return }
        boxes.removeAll { $0.id == id }
        if current == id {
            current = boxes[0].id
            selection = NSRange(location: 0, length: 0)
        }
    }

    /// Select text, then a colour. The colours are MUFC Desktop's.
    private var tools: some View {
        HStack(spacing: 0) {
            swatch("#c62828", .color, "Red text")
            swatch("#2b29c7", .color, "Blue text")
            swatch("#fff1a8", .highlight, "Yellow highlight")
            swatch("#a8ffd7", .highlight, "Green highlight")
            Button { clear() } label: { Image(systemName: "eraser").frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle()) }
                .accessibilityLabel("Remove colour")
                .disabled(selection.length == 0)
                .opacity(selection.length == 0 ? 0.4 : 1)
            PhotosPicker(selection: $photo, matching: .images) {
                Image(systemName: "photo").frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityLabel("Add picture")
        }
        .font(.system(size: 19, weight: .semibold))
        .foregroundColor(NotesStyle.accent)
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .background(Color.css(0x1a2a63))
    }

    private func swatch(_ value: String, _ kind: NotesMark.Kind, _ label: String) -> some View {
        Button { mark(kind, value) } label: {
            Text("A").font(.system(size: 19, weight: .heavy))
                .foregroundColor(kind == .color ? NotesStyle.textColor(value) : .css(0x10213f))
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(kind == .highlight ? NotesStyle.fill(value) ?? .clear : NotesStyle.row))
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .disabled(selection.length == 0)
        .opacity(selection.length == 0 ? 0.4 : 1)
    }

    private func mark(_ kind: NotesMark.Kind, _ value: String) {
        let start = selection.location, end = selection.location + selection.length
        guard end > start, end <= page.body.utf16.count else { return }
        cut(start, end, kinds: [kind])
        page.marks.append(NotesMark(start: start, end: end, kind: kind, value: value))
    }

    private func clear() {
        cut(selection.location, selection.location + selection.length, kinds: [.color, .highlight])
    }

    /// Takes the range out of the marks of these kinds; what is left of them on either side stays.
    private func cut(_ start: Int, _ end: Int, kinds: [NotesMark.Kind]) {
        page.marks = page.marks.flatMap { mark -> [NotesMark] in
            guard kinds.contains(mark.kind), mark.start < end, mark.end > start else { return [mark] }
            var left: [NotesMark] = []
            if mark.start < start { left.append(NotesMark(id: mark.id, start: mark.start, end: start, kind: mark.kind, value: mark.value)) }
            if mark.end > end { left.append(NotesMark(start: end, end: mark.end, kind: mark.kind, value: mark.value)) }
            return left
        }
    }

    private func add(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let picture = UIImage(data: data) else {
            status = "This picture could not be read."
            return
        }
        let longest = max(picture.size.width, picture.size.height)
        let scale = min(1, 1800 / max(longest, 1))
        let size = CGSize(width: (picture.size.width * scale).rounded(), height: (picture.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            picture.draw(in: CGRect(origin: .zero, size: size))
        }
        // The same placeholder as MUFC Desktop: the picture stands where this text is.
        let id = UUID().uuidString.lowercased()
        let placeholder = "[Screenshot \(id.prefix(8))]"
        let body = page.body as NSString
        let at = min(selection.location + selection.length, body.length)
        let lead = at == 0 || body.substring(with: NSRange(location: at - 1, length: 1)) == "\n" ? "" : "\n"
        let next = body.replacingCharacters(in: NSRange(location: at, length: 0), with: lead + placeholder + "\n")
        let start = at + lead.utf16.count
        page.marks = NotesMark.rebase(page.marks, from: page.body, to: next)
            + [NotesMark(id: id, start: start, end: start + placeholder.utf16.count, kind: .image, value: "data:image/jpeg;base64," + jpeg.base64EncodedString())]
        page.body = next
        selection = NSRange(location: start + placeholder.utf16.count + 1, length: 0)
    }

    private func submit() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = book == .notes ? "Enter a page name." : "Enter a title."
            titleFocused = true
            return
        }
        if isNew, book == .broadcast, group.isEmpty, !groups.isEmpty {
            status = "Choose a category."
            return
        }
        let page = edited
        saving = true
        status = ""
        Task {
            defer { saving = false }
            do {
                try await save(page)
                dismiss()
            } catch {
                status = error.localizedDescription
            }
        }
    }
}

/// The body as plain text with its colours; marks move with the text while typing.
private struct NotesTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var marks: [NotesMark]
    @Binding var selection: NSRange
    /// As high as its text, inside a scrolling page.
    var grows = false
    var focus = false
    var began: (NSRange) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        view.textContainerInset = UIEdgeInsets(top: 14, left: 13, bottom: 20, right: 13)
        view.alwaysBounceVertical = !grows
        view.isScrollEnabled = !grows
        if grows { view.textContainerInset = UIEdgeInsets(top: 2, left: 11, bottom: 14, right: 11) }
        view.keyboardDismissMode = .interactive
        view.tintColor = UIColor(NotesStyle.accent)
        view.keyboardAppearance = .dark
        // Commands are typed as they are.
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.accessibilityLabel = "Page text"
        view.typingAttributes = Self.plain
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        // Never touch the text while Chinese input is being composed.
        guard view.markedTextRange == nil else { return }
        let changed = view.text != text
        if changed {
            context.coordinator.setting = true
            view.text = text
            view.selectedRange = NSRange(location: min(selection.location, text.utf16.count), length: 0)
            context.coordinator.setting = false
        }
        if changed || context.coordinator.styled != marks { context.coordinator.style(view) }
        if focus, !view.isFirstResponder { DispatchQueue.main.async { view.becomeFirstResponder() } }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard grows, let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: max(84, uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    static let plain: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        return [.font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor(NotesStyle.text), .paragraphStyle: paragraph]
    }()

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NotesTextView
        var styled: [NotesMark]?
        var setting = false

        init(_ parent: NotesTextView) { self.parent = parent }

        func textViewDidBeginEditing(_ view: UITextView) {
            let range = view.selectedRange
            DispatchQueue.main.async {
                self.parent.began(range)
                self.reveal(view)
            }
        }

        /// A box does not scroll itself: the page around it follows the cursor.
        private func reveal(_ view: UITextView) {
            guard parent.grows, view.isFirstResponder, let end = view.selectedTextRange?.end else { return }
            var outer = view.superview
            while let next = outer, !(next is UIScrollView) { outer = next.superview }
            guard let page = outer as? UIScrollView else { return }
            let caret = view.caretRect(for: end)
            guard caret.minY.isFinite else { return }
            page.scrollRectToVisible(view.convert(caret, to: page).insetBy(dx: 0, dy: -24), animated: false)
        }

        func textViewDidChange(_ view: UITextView) {
            if parent.grows {
                view.invalidateIntrinsicContentSize()
                DispatchQueue.main.async { self.reveal(view) }
            }
            guard !setting, view.markedTextRange == nil, let text = view.text, text != parent.text else { return }
            parent.marks = NotesMark.rebase(parent.marks, from: parent.text, to: text)
            parent.text = text
            style(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard !setting, view.markedTextRange == nil else { return }
            let range = view.selectedRange
            if range != parent.selection { DispatchQueue.main.async { self.parent.selection = range } }
        }

        func style(_ view: UITextView) {
            let marks = parent.marks
            styled = marks
            let storage = view.textStorage
            storage.beginEditing()
            storage.setAttributes(NotesTextView.plain, range: NSRange(location: 0, length: storage.length))
            for mark in marks.sorted(by: { ($0.kind == .highlight ? 0 : 1) < ($1.kind == .highlight ? 0 : 1) }) {
                guard mark.start >= 0, mark.end <= storage.length, mark.end > mark.start else { continue }
                let range = NSRange(location: mark.start, length: mark.end - mark.start)
                switch mark.kind {
                case .highlight:
                    if let color = NotesStyle.fill(mark.value) {
                        storage.addAttributes([.backgroundColor: UIColor(color), .foregroundColor: UIColor(Color.css(0x10213f))], range: range)
                    }
                case .color: if let color = NotesStyle.textColor(mark.value) { storage.addAttribute(.foregroundColor, value: UIColor(color), range: range) }
                case .annotation: storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                case .image: storage.addAttribute(.foregroundColor, value: UIColor(NotesStyle.accent), range: range)
                }
            }
            storage.endEditing()
            view.typingAttributes = NotesTextView.plain
        }
    }
}
