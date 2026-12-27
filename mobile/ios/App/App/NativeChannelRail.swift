import SwiftUI

// The section menu of Briefing, Schedule and Baggage, as LBS has it (Report has its icons in a row, ChannelRow):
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
    /// Under the icon in a ChannelRow, and in the rail when it is set.
    var shortTitle = ""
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
    var isDark = false

    static let light = ChannelTheme(panel: [.css(0xf8fbff), .css(0xeaf2fd)], edge: Color.white.opacity(0.9),
                                    row: .white, rowEdge: .css(0xe6ecf7), selected: .css(0xdfecff), accent: .css(0x2f79e6),
                                    ink: .css(0x10264a), muted: .css(0x56688a), button: .css(0xdbe8fc))
    /// The dark pages: Report and Baggage.
    static let dark = ChannelTheme(panel: [.css(0x14304f, 0.92), .css(0x081a30, 0.94)], edge: .css(0x9fc6ff, 0.18),
                                   row: .css(0x163557, 0.85), rowEdge: .css(0x9fc6ff, 0.22), selected: .css(0x1f4f86), accent: .css(0x6fc0ff),
                                   ink: .css(0xf2f6ff), muted: .css(0x9eb2d1), button: .css(0x1a3c64), isDark: true)
}

/// True beside the rail, where the page is narrower.
private struct ChannelCompactKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var channelCompact: Bool {
        get { self[ChannelCompactKey.self] }
        set { self[ChannelCompactKey.self] = newValue }
    }
}

/// The width that the rail takes at the left of the page.
let channelRailSpace: CGFloat = 70

/// How far down the rail starts, for a page with something of the full width above it (Schedule's
/// Quick Access). An object of its own, so that scrolling redraws the rail and not the page.
final class ChannelRailTop: ObservableObject {
    @Published private(set) var y: CGFloat = 0

    func set(_ value: CGFloat) {
        let next = max(0, value.rounded())
        if next != y { y = next }
    }
}

private struct ChannelRailOffset: ViewModifier {
    @ObservedObject var top: ChannelRailTop
    let used: Bool

    func body(content: Content) -> some View { content.padding(.top, used ? top.y : 0) }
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

// MARK: - Water drop (the chosen icon of a rail, LBS too)

/// A clear drop behind the chosen icon. It glides from the icon chosen before and wobbles as it lands.
struct WaterDrop: View {
    static let glide = Animation.spring(response: 0.42, dampingFraction: 0.68)

    var dark = false
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func placed(in drops: Namespace.ID) -> some View {
        matchedGeometryEffect(id: "drop", in: drops).frame(width: 52, height: 52).allowsHitTesting(false)
    }

    var body: some View {
        let shape = Circle()
        let tint = Color.css(dark ? 0x4fb0ff : 0x5aa8f8)
        ZStack {
            // Clear in the middle, deeper towards the lower edge.
            shape.fill(RadialGradient(stops: [
                .init(color: Color.white.opacity(dark ? 0.10 : 0.70), location: 0),
                .init(color: tint.opacity(dark ? 0.22 : 0.34), location: 0.62),
                .init(color: tint.opacity(dark ? 0.55 : 0.80), location: 1)
            ], center: UnitPoint(x: 0.42, y: 0.32), startRadius: 2, endRadius: 36))
            // Light collected at the bottom.
            Ellipse().fill(Color.white.opacity(dark ? 0.30 : 0.75)).frame(width: 26, height: 9).blur(radius: 4).offset(y: 18)
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(dark ? 0.75 : 1), tint.opacity(dark ? 0.45 : 0.9), Color.white.opacity(dark ? 0.45 : 0.9)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.3)
            // The gleam at the upper left.
            Capsule().fill(Color.white.opacity(dark ? 0.75 : 0.95)).frame(width: 13, height: 5).blur(radius: 0.6)
                .rotationEffect(.degrees(-38)).offset(x: -15, y: -17)
        }
        .shadow(color: tint.opacity(dark ? 0.45 : 0.38), radius: 6, x: 0, y: 4)
        .scaleEffect(x: landed || reduceMotion ? 1 : 0.82, y: landed || reduceMotion ? 1 : 1.2)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.42)) { landed = true } }
    }
}

/// Pressing an icon squeezes it and sends out a ring, like touching water.
struct WaterPress: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        WaterPressBody(label: configuration.label, pressed: configuration.isPressed, tint: tint)
    }
}

private struct WaterPressBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    let tint: Color
    @State private var wave: CGFloat = 1 // 0 when touched, 1 when the ring is gone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .scaleEffect(x: pressed ? 0.94 : 1, y: pressed ? 0.86 : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.45), value: pressed)
            .overlay {
                Circle().strokeBorder(tint, lineWidth: 2.5 * (1 - wave) + 0.5)
                    .frame(width: 54, height: 54)
                    .scaleEffect(0.45 + 0.75 * wave)
                    .opacity(0.7 * (1 - wave))
                    .allowsHitTesting(false)
            }
            .onChange(of: pressed) { down in
                guard down, !reduceMotion else { return }
                wave = 0
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.55)) { wave = 1 } }
            }
    }
}

private struct ChannelIcon: View {
    let channel: Channel
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        shape.fill(Color.css(channel.color))
            .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom)))
            .overlay(Image(systemName: channel.symbol).font(.system(size: size * 0.47, weight: .semibold)).foregroundColor(.white))
            .frame(width: size, height: size)
            .shadow(color: Color.css(channel.color, 0.28), radius: 4, x: 0, y: 3)
    }
}

/// The menu as one row under the header; the page has the whole width. No back arrow: MUFC in the
/// header and the tab bar open Flights.
struct ChannelRow: View {
    let channels: [Channel]
    let theme: ChannelTheme
    @Namespace private var drops
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(channels) { channel in
                Button(action: channel.action) {
                    VStack(spacing: 1) {
                        ChannelIcon(channel: channel, size: 34)
                            .frame(width: 52, height: 52)
                            .background { if channel.selected { WaterDrop(dark: theme.isDark).placed(in: drops) } }
                        Text(channel.shortTitle)
                            .font(.system(size: 11, weight: channel.selected ? .bold : .medium))
                            .foregroundColor(channel.selected ? theme.ink : theme.muted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WaterPress(tint: theme.accent))
                .accessibilityLabel(channel.title)
                .accessibilityAddTraits(channel.selected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : WaterDrop.glide, value: channels.first { $0.selected }?.id)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .overlay(Rectangle().fill(theme.edge).frame(height: 1), alignment: .bottom)
    }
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
    /// Set by a page that goes under the rail: it has the whole width and leaves channelRailSpace free itself.
    let railTop: ChannelRailTop?
    let header: () -> Header
    let page: () -> Page

    @State private var hidForWork = false
    @Namespace private var drops
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var areas = ChannelScrollAreas()
    @StateObject private var noTop = ChannelRailTop()
    private let railWidth = channelRailSpace - 8

    init(menu: Binding<ChannelMenu>, name: String, groups: [ChannelGroup], theme: ChannelTheme = .light, working: Bool = false,
         canSwipe: @escaping () -> Bool = { true }, railTop: ChannelRailTop? = nil,
         @ViewBuilder header: @escaping () -> Header, @ViewBuilder page: @escaping () -> Page) {
        _menu = menu
        self.name = name
        self.groups = groups
        self.theme = theme
        self.working = working
        self.canSwipe = canSwipe
        self.railTop = railTop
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
                        .padding(.leading, menu == .hidden || railTop != nil ? 0 : channelRailSpace)
                        .opacity(menu == .browser ? 0 : 1)
                        .allowsHitTesting(menu != .browser)
                        .accessibilityHidden(menu == .browser)
                    if menu == .browser {
                        browser
                            .padding(.leading, channelRailSpace)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    if menu != .hidden { rail.transition(.move(edge: .leading).combined(with: .opacity)) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, menu == .hidden ? 12 : 0) // the page scrolls away below the path, not against it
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

    private func icon(_ channel: Channel, _ size: CGFloat) -> some View { ChannelIcon(channel: channel, size: size) }

    /// The icons stay where they are while the page scrolls. On a small iPhone they move closer together.
    private var rail: some View {
        VStack(spacing: 0) {
            ForEach(channels) { channel in
                Button { go(channel) } label: {
                    VStack(spacing: 0) {
                        icon(channel, 34)
                            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: channel.shortTitle.isEmpty ? 64 : 52)
                            .background { if channel.selected { WaterDrop(dark: theme.isDark).placed(in: drops) } }
                        if !channel.shortTitle.isEmpty {
                            Text(channel.shortTitle)
                                .font(.system(size: 11, weight: channel.selected ? .bold : .semibold))
                                .foregroundColor(channel.selected ? theme.ink : theme.muted)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.bottom, 4)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(WaterPress(tint: theme.accent))
                .accessibilityLabel(channel.title)
                .accessibilityAddTraits(channel.selected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : WaterDrop.glide, value: channels.first { $0.selected }?.id)
        .padding(4)
        .frame(width: railWidth)
        .background(panel(22))
        .padding(.leading, 8)
        .padding(.top, 12)
        .padding(.bottom, 100) // above the tab bar
        .modifier(ChannelRailOffset(top: railTop ?? noTop, used: menu == .rail))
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
