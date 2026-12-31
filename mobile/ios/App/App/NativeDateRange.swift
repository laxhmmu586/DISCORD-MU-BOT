import SwiftUI

// The calendar for a stretch of dates, as Report has it, in the look of LBS (LAKE, 2026-12-31): one tap is one day, a second tap
// makes it a range. A page lays DateRangeSheet over itself and hides the tab bar while it is open.

/// The button with the chosen dates.
struct DateRangeField: View {
    let from: String
    let to: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text(Self.text(from, to)).font(LBSStyle.font(15, .semibold)).foregroundColor(.css(0x142f59))
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                Image(systemName: "calendar").font(.system(size: 17, weight: .medium)).foregroundColor(.css(0x526e93))
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0xcfdaea)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Date range, " + Self.text(from, to))
    }

    /// "Dec 24, 2026 – Dec 30, 2026", or one day.
    static func text(_ from: String, _ to: String) -> String {
        guard let start = ReportDates.parse(from) else { return "Select dates" }
        guard from != to, let end = ReportDates.parse(to) else { return ReportDates.nice(start) }
        return ReportDates.nice(start) + " – " + ReportDates.nice(end)
    }
}

struct DateRangeSheet: View {
    /// The chosen days as YYYY-MM-DD, the earlier one first.
    let confirm: (String, String) -> Void
    let close: () -> Void
    @State private var start: Date
    @State private var end: Date
    /// The first day of a range was tapped.
    @State private var picking = false
    /// The first of the month that is shown.
    @State private var month: Date

    init(from: String, to: String, confirm: @escaping (String, String) -> Void, close: @escaping () -> Void) {
        self.confirm = confirm
        self.close = close
        let cal = ReportDates.calendar
        let first = ReportDates.parse(from) ?? cal.startOfDay(for: Date()), last = ReportDates.parse(to) ?? first
        _start = State(initialValue: first)
        _end = State(initialValue: last)
        _month = State(initialValue: cal.date(from: cal.dateComponents([.year, .month], from: last)) ?? last)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.css(0x0f1f44, 0.38).ignoresSafeArea().onTapGesture(perform: close)
            panel.frame(maxWidth: 440)
        }
    }

    private var panel: some View {
        let cal = ReportDates.calendar
        let year = cal.component(.year, from: month), number = cal.component(.month, from: month)
        return VStack(spacing: 0) {
            HStack {
                step("‹", -1, "Previous month")
                Spacer()
                Text(verbatim: "\(year) / \(ReportDates.months[number - 1])")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundColor(LBSStyle.ink)
                Spacer()
                step("›", 1, "Next month")
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
            .overlay(Rectangle().fill(Color.css(0xdfe7f3)).frame(height: 1), alignment: .bottom)
            grid
                .padding(.top, 12)
                .padding(.bottom, 8)
            HStack(spacing: 18) {
                quickButton("Today", "today")
                quickButton("Last 7 days", "7")
                quickButton("This month", "month")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .padding(.bottom, 14)
            .overlay(Rectangle().fill(Color.css(0xdfe7f3)).frame(height: 1), alignment: .top)
            HStack(spacing: 12) {
                Button { close() } label: {
                    Text("Cancel")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.css(0x142f59))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.css(0xcfdaea), lineWidth: 1))
                }
                .buttonStyle(.plain)
                Button {
                    confirm(ReportDates.ymd(start), ReportDates.ymd(end))
                    close()
                } label: {
                    Text("Confirm")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LBSStyle.blue))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 18)
        .background(
            SheetTopShape(radius: 24)
                .fill(LinearGradient(colors: [.white, .css(0xf3f7fe)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .css(0x3a5a9a, 0.22), radius: 20, y: -10)
                .ignoresSafeArea(edges: .bottom)
        )
        .accessibilityLabel("Choose dates")
    }

    private func step(_ symbol: String, _ by: Int, _ label: String) -> some View {
        Button {
            month = ReportDates.calendar.date(byAdding: .month, value: by, to: month) ?? month
        } label: {
            Text(symbol)
                .font(.system(size: 26))
                .foregroundColor(.css(0x345780))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func quickButton(_ title: String, _ kind: String) -> some View {
        Button {
            let cal = ReportDates.calendar
            let now = cal.startOfDay(for: Date())
            switch kind {
            case "today": start = now; end = now
            case "7": start = cal.date(byAdding: .day, value: -6, to: now) ?? now; end = now
            default: start = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now; end = now
            }
            picking = false
            month = cal.date(from: cal.dateComponents([.year, .month], from: end)) ?? end
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(LBSStyle.blue)
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private var grid: some View {
        let cal = ReportDates.calendar
        let lead = (cal.component(.weekday, from: month) + 5) % 7
        let days = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let year = cal.component(.year, from: month), number = cal.component(.month, from: month)
        let first = ReportDates.ymd(start), last = ReportDates.ymd(end)
        let today = ReportDates.today
        let cells: [String?] = Array(repeating: nil, count: lead) + (1...days).map { String(format: "%04d-%02d-%02d", year, number, $0) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 6) {
            ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { name in
                Text(name)
                    .font(.system(size: 13))
                    .foregroundColor(LBSStyle.muted)
                    .padding(.bottom, 6)
            }
            ForEach(cells.indices, id: \.self) { index in
                if let key = cells[index] {
                    day(key, first: first, last: last, today: today)
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
    }

    private func day(_ key: String, first: String, last: String, today: String) -> some View {
        let isStart = key == first, isEnd = key == last
        let inRange = key > first && key < last
        let band = Color.css(0xdbe8fd)
        let number = Int(key.suffix(2)) ?? 0
        return Button {
            guard let date = ReportDates.parse(key) else { return }
            if picking {
                if date < start { end = start; start = date } else { end = date }
                picking = false
            } else {
                start = date
                end = date
                picking = true
            }
        } label: {
            ZStack {
                if inRange {
                    band
                } else if isStart && !isEnd {
                    HStack(spacing: 0) { Color.clear; band }
                } else if isEnd && !isStart {
                    HStack(spacing: 0) { band; Color.clear }
                }
                Circle()
                    .fill(isStart || isEnd ? LBSStyle.blue : Color.clear)
                    .frame(width: 40, height: 40)
                Text("\(number)")
                    .font(.system(size: 17, weight: isStart || isEnd ? .heavy : .medium))
                    .foregroundColor(isStart || isEnd ? .white : (inRange ? LBSStyle.blue : LBSStyle.ink))
                if key == today {
                    Circle()
                        .fill(isStart || isEnd ? Color.white : (inRange ? LBSStyle.blue : LBSStyle.ink))
                        .frame(width: 4, height: 4)
                        .offset(y: 14)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SheetTopShape: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
