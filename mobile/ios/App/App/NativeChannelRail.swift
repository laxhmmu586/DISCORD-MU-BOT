import SwiftUI

// The section menu of Briefing, Schedule, LBS, Report and Baggage: icons in a row above the page.

/// One entry of the menu: a part of the page, or a window it opens.
struct Channel: Identifiable {
    let title: String
    let symbol: String
    let color: UInt32
    var selected = false
    /// Under the icon in a ChannelRow.
    var shortTitle = ""
    /// A drawing of our own on the tile, in place of the symbol.
    var drawing: AnyShape?
    /// LBS and AUTH: its picture, in place of the coloured tile.
    var art: String?
    let action: () -> Void
    var id: String { title }
}

struct ChannelTheme {
    let edge: Color
    let accent: Color
    let ink: Color
    let muted: Color
    var isDark = false

    static let light = ChannelTheme(edge: Color.white.opacity(0.9), accent: .css(0x2f79e6), ink: .css(0x10264a), muted: .css(0x56688a))
    /// For a dark page; none uses it now.
    static let dark = ChannelTheme(edge: .css(0xa9c2ff, 0.2), accent: .css(0x8fb4ff), ink: .css(0xf5f8ff), muted: .css(0xb7c5ee), isDark: true)
}

// MARK: - Water drop (the chosen icon)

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
        let tint = Color.css(dark ? 0x6f97ff : 0x5aa8f8)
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

/// The coloured tile. Report has it in its headings and cards too.
struct ChannelIcon: View {
    let channel: Channel
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        shape.fill(Color.css(channel.color))
            .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom)))
            .overlay {
                if let drawing = channel.drawing {
                    drawing.fill(Color.white, style: FillStyle(eoFill: true))
                } else {
                    Image(systemName: channel.symbol).font(.system(size: size * 0.47, weight: .semibold)).foregroundColor(.white)
                }
            }
            .frame(width: size, height: size)
            .shadow(color: Color.css(channel.color, 0.28), radius: 4, x: 0, y: 3)
    }
}

/// Passport control: an officer with a passport in the hand. Drawn on a 24 x 24 tile.
struct PassportOfficerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 12) * s, y: rect.midY + (y - 12) * s) }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(origin: p(x, y), size: CGSize(width: width * s, height: height * s))
        }
        var path = Path()
        func poly(_ points: [(CGFloat, CGFloat)]) {
            path.addLines(points.map { p($0.0, $0.1) })
            path.closeSubpath()
        }
        // The passport, with its open page.
        path.addRoundedRect(in: box(4.4, 5.2, 5.2, 6), cornerSize: CGSize(width: 0.8 * s, height: 0.8 * s))
        path.addRect(box(7.4, 6.2, 1.2, 4))
        // The cap with its brim, then the face.
        poly([(13, 3.2), (19.8, 3.2), (19.8, 6.4), (12.6, 6.4), (11.6, 5.7), (13, 5)])
        path.move(to: p(13.3, 7.2))
        path.addLine(to: p(19.7, 7.2))
        path.addCurve(to: p(13.3, 7.2), control1: p(19.7, 11.9), control2: p(13.3, 11.9))
        path.closeSubpath()
        // The arm and the chest down to the sash.
        path.move(to: p(9.3, 14.5))
        path.addLine(to: p(12.4, 11.6))
        path.addLine(to: p(19.8, 11.6))
        path.addLine(to: p(12.8, 18))
        path.addLine(to: p(12.8, 15.1))
        path.addLine(to: p(10.4, 17.3))
        path.addLine(to: p(6, 17.3))
        path.addCurve(to: p(6, 14.5), control1: p(4.1, 17.3), control2: p(4.1, 14.5))
        path.closeSubpath()
        // Below the sash.
        poly([(20.5, 13), (20.5, 20.8), (12.8, 20.8), (12.8, 20)])
        return path
    }
}

/// Case: a folder with an exclamation mark. Drawn on a 24 x 24 tile, filled even-odd.
struct CaseFolderShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 12) * s, y: rect.midY + (y - 12) * s) }
        var path = Path()
        path.move(to: p(4.7, 12))
        path.addArc(tangent1End: p(4.7, 6.2), tangent2End: p(10, 6.2), radius: 1.6 * s)
        path.addLine(to: p(10, 6.2))
        path.addLine(to: p(11.7, 8.1))
        path.addArc(tangent1End: p(19.3, 8.1), tangent2End: p(19.3, 18.3), radius: 1.6 * s)
        path.addArc(tangent1End: p(19.3, 18.3), tangent2End: p(4.7, 18.3), radius: 1.6 * s)
        path.addArc(tangent1End: p(4.7, 18.3), tangent2End: p(4.7, 12), radius: 1.6 * s)
        path.closeSubpath()
        path.addRect(CGRect(origin: p(11.1, 10), size: CGSize(width: 1.8 * s, height: 3.7 * s)))
        path.addEllipse(in: CGRect(origin: p(10.95, 14.7), size: CGSize(width: 2.1 * s, height: 2.1 * s)))
        return path
    }
}

/// The menu as one row under the header; the page has the whole width. No back arrow: MUFC in the
/// header and the tab bar open Flights.
struct ChannelRow: View {
    let channels: [Channel]
    let theme: ChannelTheme
    /// Briefing and LBS: only so many icons, then the grid that opens and closes the rest.
    var first: Int?
    @State private var unfolded = false
    @Namespace private var drops
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Smaller icons, so that every name still fits.
    private var many: Bool { first == nil && channels.count > 7 }

    /// Behind the grid. A single icon takes the place of the grid instead.
    private var rest: [Channel] {
        guard let first = first, channels.count > first + 1 else { return [] }
        return Array(channels.dropFirst(first))
    }

    var body: some View {
        VStack(spacing: 0) {
            if rest.isEmpty {
                row(channels, columns: channels.count)
            } else {
                row(channels.dropLast(rest.count) + [grid], columns: channels.count - rest.count + 1)
                if unfolded {
                    VStack(spacing: 0) {
                        row(rest, columns: channels.count - rest.count + 1)
                        arrow
                    }
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .animation(reduceMotion ? nil : WaterDrop.glide, value: channels.first { $0.selected }?.id)
        .padding(.horizontal, many ? 6 : 8)
        .padding(.top, 6)
        .padding(.bottom, unfolded && !rest.isEmpty ? 0 : 6)
        .clipped()
        .overlay(Rectangle().fill(theme.edge).frame(height: 1), alignment: .bottom)
    }

    /// Closed, it carries the drop for an icon that is behind it.
    private var grid: Channel {
        Channel(title: "More icons", symbol: "square.grid.3x3.fill", color: 0x2b4a86, selected: !unfolded && rest.contains { $0.selected }, shortTitle: "More", action: fold)
    }

    private func fold() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { unfolded.toggle() }
    }

    private var arrow: some View {
        Button(action: fold) {
            Image(systemName: "chevron.up")
                .font(.system(size: 14, weight: .bold)).foregroundColor(theme.accent)
                .frame(maxWidth: .infinity).frame(height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fewer icons")
    }

    /// The icons keep their column when the row has fewer than `columns`.
    private func row(_ shown: [Channel], columns: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(shown) { button($0) }
            ForEach(shown.count..<max(columns, shown.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
    }

    private func button(_ channel: Channel) -> some View {
        Button(action: channel.action) {
            VStack(spacing: 1) {
                Group {
                    if let art = channel.art { LBSArt(name: art, size: 34) } else { ChannelIcon(channel: channel, size: many ? 28 : 34) }
                }
                    .frame(width: many ? 38 : 52, height: many ? 42 : 52)
                    .background { if channel.selected { WaterDrop(dark: theme.isDark).placed(in: drops).scaleEffect(many ? 0.8 : 1) } }
                Text(channel.shortTitle)
                    .font(.system(size: many ? 10 : 11, weight: channel.selected ? .bold : .medium))
                    .foregroundColor(channel.selected ? theme.ink : theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 1.5)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(WaterPress(tint: theme.accent))
        .accessibilityLabel(channel.title)
        .accessibilityAddTraits(channel.selected ? .isSelected : [])
    }
}
