import SwiftUI

// The section menu of Briefing, Schedule and Report, as LBS has it:
//   A  the icon rail beside the page (the page opens like this)
//   B  swipe right: the sections by group, with their names
//   C  swipe left, or while working: no rail, the page has the whole width

enum ChannelMenu {
    case rail, browser, hidden
}

/// One entry of the menu: a part of the page, or a window it opens.
struct Channel: Identifiable {
    let title: String
    let symbol: String
    let color: UInt32
    var selected = false
    let action: () -> Void
    var id: String { title }
}

struct ChannelGroup: Identifiable {
    let title: String
    let channels: [Channel]
    var id: String { title }
}

struct ChannelTheme {
    let panel: [Color]
    let edge: Color
    let row: Color
    let rowEdge: Color
    let selected: Color
    let accent: Color
    let ink: Color
    let muted: Color
    let button: Color

    static let light = ChannelTheme(panel: [.css(0xf8fbff), .css(0xeaf2fd)], edge: Color.white.opacity(0.9),
                                    row: .white, rowEdge: .css(0xe6ecf7), selected: .css(0xdfecff), accent: .css(0x2f79e6),
                                    ink: .css(0x10264a), muted: .css(0x56688a), button: .css(0xdbe8fc))
    /// Report's dark page.
    static let dark = ChannelTheme(panel: [.css(0x14304f, 0.92), .css(0x081a30, 0.94)], edge: .css(0x9fc6ff, 0.18),
                                   row: .css(0x163557, 0.85), rowEdge: .css(0x9fc6ff, 0.22), selected: .css(0x1f4f86), accent: .css(0x6fc0ff),
                                   ink: .css(0xf2f6ff), muted: .css(0x9eb2d1), button: .css(0x1a3c64))
}

/// True beside the rail, where the page is narrower.
private struct ChannelCompactKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var channelCompact: Bool {
        get { self[ChannelCompactKey.self] }
        set { self[ChannelCompactKey.self] = newValue }
    }
}

private struct ChannelScrollKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// Something that scrolls sideways: swipes that start on it do not change the menu.
    func channelScrollsSideways() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: ChannelScrollKey.self, value: [proxy.frame(in: .global)])
        })
    }
}

/// Where the sideways scrolling parts are. Not published: only a swipe reads it.
private final class ChannelScrollAreas {
    var frames: [CGRect] = []
}

/// Header, then the page with the menu at its left.
struct ChannelLayout<Header: View, Page: View>: View {
    @Binding var menu: ChannelMenu
    /// The first part of the path that shows without the rail ("Briefing / Duty").
    let name: String
    let groups: [ChannelGroup]
    let theme: ChannelTheme
    /// While true the rail is away; it returns afterwards.
    let working: Bool
    let canSwipe: () -> Bool
    let header: () -> Header
    let page: () -> Page

    @State private var hidForWork = false
    @State private var areas = ChannelScrollAreas()
    private let railWidth: CGFloat = 62

    init(menu: Binding<ChannelMenu>, name: String, groups: [ChannelGroup], theme: ChannelTheme = .light, working: Bool = false,
         canSwipe: @escaping () -> Bool = { true }, @ViewBuilder header: @escaping () -> Header, @ViewBuilder page: @escaping () -> Page) {
        _menu = menu
        self.name = name
        self.groups = groups
        self.theme = theme
        self.working = working
        self.canSwipe = canSwipe
        self.header = header
        self.page = page
    }

    private var channels: [Channel] { groups.flatMap { $0.channels } }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header()
                if menu == .hidden { path }
                ZStack(alignment: .topLeading) {
                    // Stays in place under the list of names, so nothing typed is lost.
                    page()
                        .environment(\.channelCompact, menu != .hidden)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.leading, menu == .hidden ? 0 : railWidth + 8)
                        .opacity(menu == .browser ? 0 : 1)
                        .allowsHitTesting(menu != .browser)
                        .accessibilityHidden(menu == .browser)
                    if menu == .browser {
                        browser
                            .padding(.leading, railWidth + 8)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    if menu != .hidden { rail.transition(.move(edge: .leading).combined(with: .opacity)) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(swipe(proxy.frame(in: .global)))
        }
        .onPreferenceChange(ChannelScrollKey.self) { [areas] frames in areas.frames = frames }
        .onChange(of: working) { workChanged($0) }
    }

    /// Right: rail, then the list of names. Left: back to the rail, then no rail. It starts on the
    /// left half (from the list of names anywhere).
    private func swipe(_ frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 30, coordinateSpace: .global).onEnded { value in
            let dx = value.translation.width, dy = value.translation.height
            guard abs(dx) >= 60, abs(dy) <= abs(dx) * 0.6, canSwipe() else { return }
            let start = value.startLocation
            guard menu == .browser || (start.x < frame.midX && !areas.frames.contains { $0.contains(start) }) else { return }
            switch menu {
            case .rail: setMenu(dx > 0 ? .browser : .hidden)
            case .browser: if dx < 0 { setMenu(.rail) }
            case .hidden: if dx > 0 { setMenu(.rail) }
            }
        }
    }

    private func setMenu(_ next: ChannelMenu) {
        hidForWork = false
        withAnimation(.easeOut(duration: 0.25)) { menu = next }
    }

    private func workChanged(_ now: Bool) {
        if now, menu != .hidden {
            setMenu(.hidden)
            hidForWork = true
        } else if !now, hidForWork, menu == .hidden {
            setMenu(.rail)
        }
    }

    private func go(_ channel: Channel) {
        setMenu(.rail)
        channel.action()
    }

    private func icon(_ channel: Channel, _ size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(Color.css(channel.color))
            .overlay(RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom)))
            .overlay(Image(systemName: channel.symbol).font(.system(size: size * 0.47, weight: .semibold)).foregroundColor(.white))
            .frame(width: size, height: size)
            .shadow(color: Color.css(channel.color, 0.28), radius: 4, x: 0, y: 3)
    }

    /// The icons stay where they are while the page scrolls. On a small iPhone they move closer together.
    private var rail: some View {
        VStack(spacing: 0) {
            ForEach(channels) { channel in
                Button { go(channel) } label: {
                    icon(channel, 34)
                        .frame(maxWidth: .infinity, maxHeight: 64)
                        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(channel.selected ? theme.selected : Color.clear))
                        .overlay(alignment: .leading) {
                            Capsule().fill(channel.selected ? theme.accent : Color.clear).frame(width: 3, height: 34)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(channel.title)
                .accessibilityAddTraits(channel.selected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(width: railWidth)
        .background(panel(22))
        .padding(.leading, 8)
        .padding(.top, 12)
        .padding(.bottom, 100) // above the tab bar
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show section names") { setMenu(.browser) }
        .accessibilityAction(named: "Hide sections") { setMenu(.hidden) }
    }

    private func panel(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(colors: theme.panel, startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.css(0x3a5a9a, 0.12), radius: 10, x: 0, y: 6)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(theme.edge))
    }

    /// The sections by group, with their names.
    private var browser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(groups) { group in
                    Text(group.title).font(.system(size: 12, weight: .heavy)).tracking(2).foregroundColor(theme.muted)
                        .padding(.leading, 6).padding(.top, 12).padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.channels) { channel in browserRow(channel) }
                }
            }
            .padding(EdgeInsets(top: 6, leading: 10, bottom: 18, trailing: 10))
            .background(panel(24))
            .padding(EdgeInsets(top: 12, leading: 6, bottom: 110, trailing: 10))
        }
    }

    private func browserRow(_ channel: Channel) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button { go(channel) } label: {
            HStack(spacing: 14) {
                icon(channel, 32)
                Text(channel.title).font(.system(size: 16, weight: .bold)).foregroundColor(theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(shape.fill(channel.selected ? theme.selected : theme.row))
            .overlay(shape.strokeBorder(channel.selected ? theme.accent : theme.rowEdge, lineWidth: channel.selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(channel.selected ? .isSelected : [])
    }

    /// Without the rail: the button that brings it back, and where you are.
    private var path: some View {
        HStack(spacing: 10) {
            Button { setMenu(.rail) } label: {
                Image(systemName: "line.3.horizontal").font(.system(size: 18, weight: .semibold)).foregroundColor(theme.accent)
                    .frame(width: 44, height: 40)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.button))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show sections")
            HStack(spacing: 6) {
                Text(name + " /").font(.system(size: 15)).foregroundColor(theme.muted)
                Text(channels.first { $0.selected }?.title ?? "").font(.system(size: 15, weight: .bold)).foregroundColor(theme.accent)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.row.opacity(0.6)))
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .transition(.opacity)
    }
}
