import SwiftUI

// Add Rush and Unload Bag of Bag Room (NativeBCU.swift), in the look of LBS. They were Departure Rush Bag
// and Outbound of Baggage (LAKE, 2026-12-30). Calls: POST /cbs-worldtracer-cases, GET /test-baggage/:tag
// and POST /test-baggage, with the bodies of the website's baggage-rush.js and baggage.js.

private func bagRoomDiscordNote(_ result: ReportJSON) -> String {
    if let failure = result["discordError"], failure.truthy { return " Discord notification failed: \(failure.text)" }
    if result["discord"]?["sent"]?.truthy == true { return " Discord notification sent." }
    if let reason = result["discord"]?["reason"], reason.truthy { return " \(reason.text)" }
    return ""
}

/// The page of a form: one white card that scrolls clear of the tab bar.
private struct BagRoomPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            LBSPanel {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(LBSStyle.font(26, .heavy)).foregroundColor(LBSStyle.ink).accessibilityAddTraits(.isHeader)
                    content()
                }
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 124)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Add Rush

@MainActor
final class BagRoomRushModel: ObservableObject {
    @Published var form = LBSRushForm()
    @Published private(set) var status = ""
    @Published private(set) var failed = false
    @Published private(set) var saving = false

    func submit() {
        guard !saving else { return }
        if let problem = form.problem { failed = true; status = problem; return }
        let payload = form.payload
        saving = true
        failed = false
        status = "Saving case…"
        Task {
            defer { saving = false }
            do {
                // The server keeps the case and tells Discord. A case that is already there is updated.
                let result = try await bagApi("/cbs-worldtracer-cases", body: payload)
                let updated = result["updated"]?.truthy == true
                guard result["record"]?.truthy == true, updated || result["created"]?.truthy == true else {
                    throw NativeAPI.Failure.message("Rush Bag save was not confirmed. Please check the case before trying again.")
                }
                form = LBSRushForm()
                failed = result["discordError"]?.truthy == true
                status = (updated ? "Rush Bag updated in LBS." : "Rush Bag saved to LBS.") + bagRoomDiscordNote(result)
            } catch {
                failed = true
                status = bagMessage(error, "Rush Bag save failed. Please try again.")
            }
        }
    }
}

struct BagRoomRushForm: View {
    @ObservedObject var model: BagRoomRushModel

    var body: some View {
        BagRoomPage(title: "Add Rush") {
            LBSRushFields(form: $model.form).disabled(model.saving)
            LBSToolMessage(text: model.status, failed: model.failed)
            LBSPurpleButton(title: "Create Case", size: 16, height: 50, fill: true, busy: model.saving) { model.submit() }
        }
    }
}

// MARK: - Unload Bag

private struct BagRoomTag: Identifiable {
    let id = UUID()
    var text = ""
}

private struct BagRoomUnload {
    var flight = "MU578"
    var date = bagToday()
    var type = "Not load bags"
    var location = ""
    var tags = [BagRoomTag()]
    var rushTag = ""
    var rushTo = ""
    var ake = ""
    var worldTracer = ""
    var comment = ""

    var needsLocation: Bool { type != "Not load bags" }
    var isRush: Bool { type == "Outbound rush" }

    var problem: String? {
        let numbers = tags.map { bagNormalize($0.text) }
        for number in numbers {
            if number.isEmpty { return "Please fill out the bag tag number." }
            if !bagValid(number) { return "Use MU123456, B6123456, or 3U515289 format" }
        }
        if Set(numbers).count < numbers.count { return "The same bag tag is entered twice." }
        if needsLocation, location.trimmingCharacters(in: .whitespaces).isEmpty { return "Please fill out the current location." }
        if isRush {
            if rushTag.isEmpty { return "Please fill out the rush tag number." }
            if rushTo.isEmpty { return "Please fill out Rush To where?" }
            if ake.isEmpty { return "Please fill out the AKE number." }
            if tags.count > 1 { return "Each bag has its own rush tag. Please save rush bags one at a time." }
        }
        return nil
    }

    func payload(_ tag: String, user: String) -> [String: Any] {
        [
            "direction": "outbound",
            "noTag": false,
            "bagTag": tag,
            "flight": flight,
            "date": date,
            "bagType": "",
            "location": needsLocation ? location : "",
            "status": type,
            "comment": comment,
            "rushTagNumber": isRush ? bagNormalize(rushTag) : "",
            "rushToWhere": isRush ? rushTo : "",
            "akeNumber": isRush ? ake : "",
            "worldTracerFileNumber": isRush ? worldTracer : "",
            "submittedBy": user,
        ]
    }
}

@MainActor
final class BagRoomUnloadModel: ObservableObject {
    struct Saved {
        let title: String
        let text: String
        /// Opens its case in LBS, when it was one bag.
        var tag = ""
    }

    @Published fileprivate var form = BagRoomUnload()
    @Published private(set) var saved: Saved?
    @Published private(set) var status = ""
    @Published private(set) var failed = false
    @Published private(set) var saving = false
    /// The row whose tag is being looked up.
    @Published private(set) var checking: UUID?
    private var lookup: Task<Void, Never>?
    /// The bags still to add when one of several opened LBS; they are there again on the next visit.
    private static var kept: BagRoomUnload?

    /// True when such bags were waiting.
    func restore() -> Bool {
        guard let kept = Self.kept else { return false }
        Self.kept = nil
        form = kept
        return true
    }

    /// Looked up as soon as it is complete: a bag that is already there opens in LBS.
    func setTag(_ id: UUID, _ value: String) {
        let tag = String(bagNormalize(value).prefix(8))
        guard let index = form.tags.firstIndex(where: { $0.id == id }), form.tags[index].text != tag else { return }
        form.tags[index].text = tag
        status = ""
        lookup?.cancel()
        checking = nil
        guard bagValid(tag) else { return }
        checking = id
        lookup = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            // Without an answer the tag is looked up again on Submit.
            let known = (try? await bagExists(tag)) ?? false
            guard !Task.isCancelled else { return }
            checking = nil
            if known, !saving { openInLBS(tag) }
        }
    }

    /// Its case in LBS. The other tags of the form wait for the next visit.
    func openInLBS(_ tag: String) {
        if saved == nil {
            var rest = form
            rest.tags.removeAll { $0.text == tag || $0.text.isEmpty }
            if !rest.tags.isEmpty { Self.kept = rest }
        }
        WebNavigator.shared.load(path: "/cbs.html?bag=\(bagEncode(tag))")
    }

    /// Another bag of the same flight.
    func addAnother() {
        var next = BagRoomUnload()
        next.flight = form.flight
        next.date = form.date
        form = next
        saved = nil
        status = ""
    }

    func submit() {
        guard !saving else { return }
        if let problem = form.problem { failed = true; status = problem; return }
        lookup?.cancel()
        checking = nil
        saving = true
        failed = false
        status = "Saving…"
        let bag = form, tags = bag.tags.map { bagNormalize($0.text) }
        Task {
            defer { saving = false }
            var done: [String] = []
            do {
                let user = await bagUserName()
                for tag in tags where try await bagExists(tag) {
                    status = ""
                    openInLBS(tag)
                    return
                }
                var note = ""
                for tag in tags {
                    let answer = try await bagApi("/test-baggage", body: bag.payload(tag, user: user))
                    done.append(tag)
                    if bag.isRush { note = rushNote(answer) }
                }
                status = ""
                saved = Saved(title: tags.joined(separator: ", "), text: "Saved \(tags.count) bag\(tags.count == 1 ? "" : "s") to LBS." + note,
                              tag: tags.count == 1 ? tags[0] : "")
            } catch {
                // What was saved must not be sent again: it would count as a bag that is already there.
                form.tags.removeAll { done.contains(bagNormalize($0.text)) }
                failed = true
                status = (done.isEmpty ? "" : "Saved \(done.joined(separator: ", ")). ") + bagMessage(error, "Save failed.")
            }
        }
    }

    /// The server also makes the LBS Rush Bag case of an Outbound rush bag and tells Discord.
    private func rushNote(_ answer: ReportJSON) -> String {
        if let failure = answer["rushBagError"], failure.truthy { return " The LBS Rush Bag case was not saved: \(failure.text)" }
        guard let rush = answer["rushBag"], rush.truthy else { return "" }
        return (rush["created"]?.truthy == true ? " Added to LBS Rush Bag." : "") + bagRoomDiscordNote(rush)
    }
}

struct BagRoomUnloadForm: View {
    @ObservedObject var model: BagRoomUnloadModel

    var body: some View {
        BagRoomPage(title: "Unload Bag") {
            if let saved = model.saved {
                VStack(alignment: .leading, spacing: 6) {
                    Label(saved.title, systemImage: "checkmark.circle.fill").font(LBSStyle.font(18, .heavy)).foregroundColor(.css(0x067647))
                    LBSToolMessage(text: saved.text)
                }
                HStack(spacing: 10) {
                    LBSPurpleButton(title: "Add another") { model.addAnother() }
                    if !saved.tag.isEmpty { LBSPlainButton(title: "Open in LBS") { model.openInLBS(saved.tag) } }
                }
            } else {
                fields.disabled(model.saving)
                LBSToolMessage(text: model.status, failed: model.failed)
                LBSPurpleButton(title: "Submit", size: 16, height: 50, fill: true, busy: model.saving) { model.submit() }
            }
        }
    }

    @ViewBuilder private var fields: some View {
        menu("Flight", ["MU586", "MU578"], $model.form.flight)
        LBSLabelled(title: "Date") { LBSDateField(text: $model.form.date) }
        menu("Type", ["Not load bags", "Outbound rush", "Gate bag"], $model.form.type)
        if model.form.needsLocation {
            LBSTextInput(title: "Current Location", text: $model.form.location, suggestions: ["Office", "Transfer", "CBS"], caps: false)
        }
        ForEach(model.form.tags) { tag in tagRow(tag) }
        if model.form.isRush {
            LBSTextInput(title: "RUSH Tag Number", text: $model.form.rushTag, placeholder: "MU123456")
            LBSTextInput(title: "Rush To Where", text: $model.form.rushTo, placeholder: "PVG")
            LBSTextInput(title: "AKE Number", text: $model.form.ake)
            LBSTextInput(title: "WorldTracer File Number (Optional)", text: $model.form.worldTracer)
        }
        LBSTextInput(title: "Comment", text: $model.form.comment,
                     suggestions: ["Expected", "Not Received", "Force loaded", "Gate Bag", "Bag Delete and Add back", "Passenger Showed Up, but baggage not received"],
                     caps: false)
    }

    private func menu(_ title: String, _ values: [String], _ value: Binding<String>) -> some View {
        LBSLabelled(title: title) {
            LBSMenuField(options: values.map { LBSOption(value: $0, label: $0) }, value: value.wrappedValue) { value.wrappedValue = $0 }
        }
    }

    private func tagRow(_ tag: BagRoomTag) -> some View {
        let first = tag.id == model.form.tags.first?.id
        return HStack(alignment: .bottom, spacing: 8) {
            LBSTextInput(title: "Bag Tag Number", text: Binding(get: { tag.text }, set: { model.setTag(tag.id, $0) }), placeholder: "MU123456")
                .overlay(alignment: .bottomTrailing) { if model.checking == tag.id { ProgressView().padding(12) } }
            LBSPlainButton(title: first ? "+" : "−") {
                if first { model.form.tags.append(BagRoomTag()) } else { model.form.tags.removeAll { $0.id == tag.id } }
            }
            .accessibilityLabel(first ? "Add another bag tag" : "Remove bag tag")
        }
    }
}
