import SwiftUI

// Shift Change on the Schedule (schedule-shift-change.js on the web, same rules and words).
//   Give Away: a colleague who rests that day takes the shift.
//   Swap Shifts: two people change places on two days.
// An employee sends a request: the colleague accepts, then a manager approves. A manager confirms at once.
//   GET  /staff-schedule-api/requests/shift-options?mode=&date=&employeeId=&partnerId=
//   POST /staff-schedule-api/requests  {type: "shift_change", mode, date, partnerId, returnDate, confirm, employeeId}

func shiftWorks(_ a: SchedAssignment?) -> Bool {
    guard let a = a else { return false }
    return !["X", "VAC", "N", "CS", "CO"].contains(a.code)
}

struct ShiftPerson {
    let id: String
    let name: String
    let avatar: String
}

/// A shift that gets a new person.
struct ShiftMove: Identifiable {
    let date: String
    let from: ShiftPerson
    let to: ShiftPerson
    let assignment: SchedAssignment
    /// The date is written once for a day on which both shifts move.
    let showsDate: Bool
    var id: String { date + "|" + from.id }

    static func rows(_ cells: [(date: String, own: SchedAssignment?, partner: SchedAssignment?)], owner: ShiftPerson, partner: ShiftPerson) -> [ShiftMove] {
        var out: [ShiftMove] = []
        for cell in cells.sorted(by: { $0.date < $1.date }) {
            var first = true
            if let a = cell.own, shiftWorks(a) {
                out.append(ShiftMove(date: cell.date, from: owner, to: partner, assignment: a, showsDate: true))
                first = false
            }
            if let a = cell.partner, shiftWorks(a) {
                out.append(ShiftMove(date: cell.date, from: partner, to: owner, assignment: a, showsDate: first))
            }
        }
        return out
    }
}

/// A colleague, or one of the colleague's days, with the reason it cannot be chosen.
struct ShiftOption: Identifiable {
    let id: String
    let name: String
    let assignment: SchedAssignment?
    let eligible: Bool
    let reason: String
    let warnings: [String]

    init(_ json: ReportJSON, key: String) {
        id = json[key]?.textOrEmpty ?? ""
        name = json["name"]?.textOrEmpty ?? ""
        if let a = json["assignment"], a.truthy { assignment = SchedAssignment(a) } else { assignment = nil }
        eligible = json["eligible"]?.truthy ?? false
        reason = json["reason"]?.textOrEmpty ?? ""
        warnings = (json["warnings"]?.list ?? []).map { $0.textOrEmpty }
    }
}

// MARK: - The form

@MainActor
final class ShiftChangeForm: ObservableObject {
    enum Mode: String { case give, swap }

    @Published private(set) var mode = Mode.swap
    @Published private(set) var employeeId = ""
    @Published private(set) var date = ""
    @Published private(set) var partnerId = ""
    @Published private(set) var returnDate = ""
    @Published private(set) var employees: [ShiftOption]?
    @Published private(set) var days: [ShiftOption]?
    @Published private(set) var data: SchedData?
    @Published private(set) var busy = false
    @Published var error = ""

    let manager: Bool
    private weak var model: ScheduleModel?
    private var requestId = UUID().uuidString.lowercased()
    private var run = 0

    init(model: ScheduleModel, data: SchedData) {
        self.model = model
        self.data = data
        manager = data.canEdit
        employeeId = data.employeeId
    }

    /// The page may show a past month: the form always works on the current schedule.
    func start() async {
        guard let model = model else { return }
        do {
            let fresh = try await model.currentSchedule()
            data = fresh
            date = workDays(employeeId).first ?? ""
            if date.isEmpty {
                if !manager { error = "You have no working shift to change." }
            } else {
                await loadOptions()
            }
        } catch {
            if !model.signedOut(error) { self.error = error.localizedDescription }
        }
    }

    func person(_ id: String) -> ShiftPerson? {
        data?.employees.first { $0.id == id }.map { ShiftPerson(id: $0.id, name: $0.display, avatar: $0.avatar) }
    }
    func shift(_ id: String, _ date: String) -> SchedAssignment? { data?.day(date)?.assignments[id] }
    func workDays(_ id: String) -> [String] {
        let today = SchedDates.today
        return (data?.days ?? []).filter { $0.date >= today && shiftWorks($0.assignments[id]) }.map { $0.date }
    }

    var partnerOption: ShiftOption? { (employees ?? []).first { $0.id == partnerId } }
    var returnOption: ShiftOption? { (days ?? []).first { $0.id == returnDate } }
    private var chosen: ShiftOption? { mode == .give ? partnerOption : returnOption }
    var ready: Bool { shiftWorks(shift(employeeId, date)) && person(partnerId) != nil && chosen != nil }
    var warnings: [String] { ready ? chosen?.warnings ?? [] : [] }

    var moves: [ShiftMove] {
        guard ready, let owner = person(employeeId), let partner = person(partnerId) else { return [] }
        var cells = [(date: date, own: shift(employeeId, date), partner: shift(partnerId, date))]
        if mode == .swap, returnDate != date {
            cells.append((date: returnDate, own: shift(employeeId, returnDate), partner: shift(partnerId, returnDate)))
        }
        return ShiftMove.rows(cells, owner: owner, partner: partner)
    }

    // MARK: Choices. Each one clears what depended on it, and asks the server who and which days are possible.

    func setMode(_ value: Mode) {
        guard value != mode else { return }
        mode = value
        returnDate = ""
        changed()
    }

    func setEmployee(_ id: String) {
        employeeId = id
        let days = workDays(id)
        if !days.contains(date) { date = days.first ?? "" }
        if partnerId == id { partnerId = "" }
        returnDate = ""
        changed()
    }

    func setDate(_ value: String) {
        date = value
        changed()
    }

    func setPartner(_ id: String) {
        partnerId = id
        returnDate = ""
        changed()
    }

    func setReturnDate(_ value: String) {
        returnDate = value
        error = ""
        requestId = UUID().uuidString.lowercased()
    }

    private func changed() {
        error = ""
        requestId = UUID().uuidString.lowercased()
        employees = nil
        days = nil
        run += 1
        guard !date.isEmpty else { return }
        Task { await loadOptions() }
    }

    private func loadOptions() async {
        guard let model = model else { return }
        run += 1
        let current = run
        var path = "/shift-options?mode=" + mode.rawValue + "&date=" + date + "&employeeId=" + Self.escaped(employeeId)
        if mode == .swap, !partnerId.isEmpty { path += "&partnerId=" + Self.escaped(partnerId) }
        do {
            let result = try await model.requestsAPI(path)
            guard current == run else { return }
            employees = (result["employees"]?.list ?? []).map { ShiftOption($0, key: "id") }
            days = mode == .swap && !partnerId.isEmpty ? (result["days"]?.list ?? []).map { ShiftOption($0, key: "date") } : nil
            if partnerOption?.eligible != true {
                partnerId = ""
                returnDate = ""
            }
            if returnOption?.eligible != true { returnDate = "" }
        } catch {
            guard current == run else { return }
            employees = []
            if !model.signedOut(error) { self.error = error.localizedDescription }
        }
    }

    private static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text
    }

    func submit() {
        guard ready, !busy, let model = model else { return }
        busy = true
        error = ""
        var body: [String: Any] = ["requestId": requestId, "type": "shift_change", "mode": mode.rawValue, "date": date, "partnerId": partnerId]
        if mode == .swap { body["returnDate"] = returnDate }
        if manager {
            body["confirm"] = true
            body["employeeId"] = employeeId
        }
        Task {
            defer { busy = false }
            do {
                let result = try await model.requestsAPI("", body: body)
                await model.shiftChangeSent(result["id"]?.textOrEmpty ?? "", applied: manager)
            } catch {
                // The same number is kept for a retry, so that the change cannot be applied twice.
                if !model.signedOut(error) { self.error = error.localizedDescription }
            }
        }
    }
}

// MARK: - The page

struct ShiftChangePage: View {
    private enum Field { case date, employee, partner, returnDate }

    @ObservedObject var model: ScheduleModel
    @ObservedObject var form: ShiftChangeForm
    @State private var open: Field?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Shift Change").font(SchedStyle.font(25, .bold)).foregroundColor(SchedStyle.heading)
                Spacer()
                Button { model.dialog = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 19, weight: .medium)).foregroundColor(SchedStyle.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    modes
                    card("Your shift") { mine }
                    card(form.mode == .swap ? "Swap with" : "Give to") { theirs }
                    if !form.moves.isEmpty { card(nil) { ShiftMoves(moves: form.moves) } }
                    foot
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SchedBackdrop().ignoresSafeArea())
        .disabled(form.busy)
    }

    private var modes: some View {
        HStack(spacing: 0) {
            modeButton("Give Away", .give)
            modeButton("Swap Shifts", .swap)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.white)
            .shadow(color: Color.css(0x3c578d, 0.13), radius: 7, x: 0, y: 4))
    }

    private func modeButton(_ title: String, _ value: ShiftChangeForm.Mode) -> some View {
        let on = form.mode == value
        return Button {
            open = nil
            form.setMode(value)
        } label: {
            Text(title)
                .font(SchedStyle.font(16, on ? .bold : .semibold))
                .foregroundColor(on ? Color.css(0x0c47c4) : SchedStyle.muted)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Color.css(0xb2d0ff) : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func card<Content: View>(_ title: String?, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = title { Text(title).font(SchedStyle.font(17, .bold)).foregroundColor(SchedStyle.heading) }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .schedGlass(radius: 18, opacity: 0.65)
    }

    // MARK: Fields

    @ViewBuilder private var mine: some View {
        HStack(spacing: 8) {
            box(.date, person: nil, text: form.date.isEmpty ? "" : Self.day(form.date), empty: "No shift")
            box(.employee, person: form.person(form.employeeId), text: form.person(form.employeeId)?.name ?? "", empty: "Choose", locked: !form.manager)
            ShiftTile(assignment: form.shift(form.employeeId, form.date), size: 40)
        }
        if open == .date {
            list(form.workDays(form.employeeId).map { date in
                Choice(id: date, text: Self.day(date), assignment: form.shift(form.employeeId, date), selected: date == form.date)
            }) { form.setDate($0) }
        }
        if open == .employee {
            list((form.data?.employees ?? []).map { employee in
                Choice(id: employee.id, text: employee.display, person: form.person(employee.id), assignment: form.shift(employee.id, form.date),
                       reason: form.workDays(employee.id).isEmpty ? "No shifts" : "", selected: employee.id == form.employeeId)
            }) { form.setEmployee($0) }
        }
    }

    @ViewBuilder private var theirs: some View {
        let swap = form.mode == .swap
        let partner = form.person(form.partnerId)
        HStack(spacing: 8) {
            box(.partner, person: partner, text: partner?.name ?? "", empty: form.employees == nil && !form.date.isEmpty ? "Loading…" : "Choose",
                locked: form.employees == nil)
            if swap {
                box(.returnDate, person: nil, text: form.returnDate.isEmpty ? "" : Self.day(form.returnDate),
                    empty: partner != nil && form.days == nil ? "Loading…" : "Choose", locked: partner == nil || form.days == nil)
                ShiftTile(assignment: form.returnOption?.assignment, size: 40)
            }
        }
        if open == .partner {
            let options = form.employees ?? []
            list((options.filter { $0.eligible } + options.filter { !$0.eligible }).map { option in
                Choice(id: option.id, text: option.name, person: form.person(option.id), assignment: option.assignment,
                       showsTile: true, reason: option.reason, selected: option.id == form.partnerId)
            }) { form.setPartner($0) }
        }
        if open == .returnDate, swap {
            list((form.days ?? []).map { option in
                Choice(id: option.id, text: Self.day(option.id), assignment: option.assignment, reason: option.reason, selected: option.id == form.returnDate)
            }) { form.setReturnDate($0) }
        }
    }

    static func day(_ date: String) -> String { SchedDates.friendly(date) + ", " + SchedDates.weekdayShort[SchedDates.weekday(date)] }

    private func box(_ field: Field, person: ShiftPerson?, text: String, empty: String, locked: Bool = false) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { open = open == field ? nil : field } } label: {
            HStack(spacing: 7) {
                if let person = person { ShiftFace(person: person, size: 30) }
                Text(text.isEmpty ? empty : text)
                    .font(SchedStyle.font(15, text.isEmpty ? .medium : .semibold))
                    .foregroundColor(text.isEmpty ? SchedStyle.muted : SchedStyle.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if !locked {
                    Image(systemName: open == field ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(SchedStyle.muted)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(locked ? 0.55 : 1)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(open == field ? SchedStyle.blue : Color.css(0xd5dfef), lineWidth: open == field ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
    }

    private struct Choice: Identifiable {
        let id: String
        let text: String
        var person: ShiftPerson?
        var assignment: SchedAssignment?
        /// A resting colleague without an X shows a dash.
        var showsTile = false
        var reason = ""
        var selected = false
    }

    private func list(_ choices: [Choice], choose: @escaping (String) -> Void) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if choices.isEmpty {
                    Text("Nothing to choose.").font(SchedStyle.font(14)).foregroundColor(SchedStyle.muted).padding(12)
                }
                ForEach(choices) { choice in
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { open = nil }
                        choose(choice.id)
                    } label: { row(choice) }
                    .buttonStyle(.plain)
                    .disabled(!choice.reason.isEmpty)
                    .accessibilityAddTraits(choice.selected ? .isSelected : [])
                }
            }
            .padding(6)
        }
        .frame(height: min(290, CGFloat(max(1, choices.count)) * 52 + 12))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xdbe4f2)))
    }

    private func row(_ choice: Choice) -> some View {
        HStack(spacing: 10) {
            if let person = choice.person { ShiftFace(person: person, size: 30) }
            VStack(alignment: .leading, spacing: 1) {
                Text(choice.text).font(SchedStyle.font(15, .semibold)).foregroundColor(SchedStyle.text).lineLimit(1)
                if !choice.reason.isEmpty {
                    Text(choice.reason).font(SchedStyle.font(11)).foregroundColor(SchedStyle.muted).lineLimit(2).minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 4)
            if choice.assignment != nil || choice.showsTile { ShiftTile(assignment: choice.assignment, size: 34) }
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(choice.selected ? Color.css(0xdbe8ff) : Color.clear))
        .opacity(choice.reason.isEmpty ? 1 : 0.5)
        .contentShape(Rectangle())
    }

    // MARK: Foot

    private var foot: some View {
        VStack(spacing: 10) {
            ForEach(form.warnings, id: \.self) { warning in
                Text(warning).font(SchedStyle.font(13)).foregroundColor(.css(0x8a5a08)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !form.manager, form.ready, let partner = form.person(form.partnerId) {
                Text(partner.name + " accepts  →  Manager approves").font(SchedStyle.font(13, .semibold)).foregroundColor(SchedStyle.heading)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            SchedError(text: form.error)
            Button {
                open = nil
                form.submit()
            } label: {
                HStack(spacing: 8) {
                    if form.busy { ProgressView().tint(.white) }
                    Text(form.manager ? "Confirm" : "Send Request").font(SchedStyle.font(17, .bold)).foregroundColor(.white)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: [.css(0x2f86ff), .css(0x0c50dc)], startPoint: .top, endPoint: .bottom)))
                .opacity(form.ready ? 1 : 0.45)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!form.ready)
            Button { model.dialog = nil } label: {
                Text("Cancel").font(SchedStyle.font(15, .semibold)).foregroundColor(SchedStyle.muted)
                    .frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }
}

// MARK: - Shared with the request cards

struct ShiftFace: View {
    let person: ShiftPerson
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [.css(0xdfe8f7), .css(0xb9cbea)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(String(person.name.prefix(2)).uppercased()).font(SchedStyle.font(size * 0.33, .bold)).foregroundColor(.css(0x34507f))
            if !person.avatar.isEmpty, let url = schedURL(person.avatar) { SchedImage(url: url, fill: true) }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct ShiftTile: View {
    let assignment: SchedAssignment?
    let size: CGFloat
    /// The person no longer works it.
    var crossed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        ZStack {
            if let a = assignment {
                let label = a.displayLabel.isEmpty ? a.code : a.displayLabel
                let red = a.color.lowercased() == "#ff0000"
                shape.fill(red ? Color.css(0xe85a5a) : schedPastel(a.color, code: a.code))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.85)))
                    .shadow(color: Color.css(0x19294b, 0.14), radius: 2.5, x: 0, y: 2)
                Text(label).font(SchedStyle.font(label.count > 2 ? size * 0.28 : size * 0.4, .bold))
                    .foregroundColor(red ? .white : schedChipInk(a.code))
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2)
                if crossed {
                    Path { path in
                        path.move(to: CGPoint(x: 1, y: size - 1))
                        path.addLine(to: CGPoint(x: size - 1, y: 1))
                    }
                    .stroke(Color.css(0xd9263f), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }
            } else {
                shape.strokeBorder(Color.css(0xb8c5db), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                Text("—").font(SchedStyle.font(size * 0.36, .medium)).foregroundColor(.css(0x8a96ad))
            }
        }
        .frame(width: size, height: size)
    }
}

/// BEFORE and AFTER: who no longer works a shift, and who works it then.
struct ShiftMoves: View {
    let moves: [ShiftMove]
    private let dateWidth: CGFloat = 50
    private let arrowWidth: CGFloat = 14

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Color.clear.frame(width: dateWidth, height: 1)
                heading("BEFORE", .css(0x52668f), .css(0xe8eef9))
                Color.clear.frame(width: arrowWidth, height: 1)
                heading("AFTER", .css(0x12813c), .css(0xdcf5e0))
            }
            ForEach(Array(moves.enumerated()), id: \.element.id) { index, move in
                if index > 0, move.showsDate { Rectangle().fill(Color.css(0xd9e2f0)).frame(height: 1) }
                row(move)
            }
        }
    }

    private func heading(_ text: String, _ ink: Color, _ fill: Color) -> some View {
        Text(text).font(SchedStyle.font(11, .bold)).kerning(0.5).foregroundColor(ink)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
    }

    private func row(_ move: ShiftMove) -> some View {
        HStack(spacing: 6) {
            if move.showsDate {
                VStack(spacing: 1) {
                    Text(SchedDates.friendly(move.date)).font(SchedStyle.font(12.5, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(SchedDates.weekdayShort[SchedDates.weekday(move.date)]).font(SchedStyle.font(11.5))
                }
                .foregroundColor(SchedStyle.heading)
                .frame(width: dateWidth, height: 44)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.css(0xdfe9fa)))
            } else {
                Color.clear.frame(width: dateWidth, height: 1)
            }
            side(move.from, move.assignment, crossed: true)
            Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundColor(SchedStyle.muted).frame(width: arrowWidth)
            side(move.to, move.assignment, crossed: false)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SchedDates.long(move.date) + ": " + move.to.name + " works " + move.assignment.code + " instead of " + move.from.name)
    }

    private func side(_ person: ShiftPerson, _ assignment: SchedAssignment, crossed: Bool) -> some View {
        HStack(spacing: 4) {
            ShiftFace(person: person, size: 24)
            Text(person.name).font(SchedStyle.font(13, .semibold)).foregroundColor(SchedStyle.text).lineLimit(1).minimumScaleFactor(0.65)
            Spacer(minLength: 0)
            ShiftTile(assignment: assignment, size: 32, crossed: crossed)
        }
        .frame(maxWidth: .infinity)
    }
}
