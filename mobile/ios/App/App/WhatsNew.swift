import SwiftUI

/// What a version added, with a picture each: shown once after the app was updated, and again from
/// the account menu. Write the pages of the next version in `releases`; the pictures are
/// screenshots with made-up content only (Assets.xcassets/WhatsNew*), as everyone sees them.
@MainActor
final class WhatsNew {
    static let shared = WhatsNew()

    struct Item: Identifiable {
        enum Picture {
            case screen(String)
            /// The account menu with this row marked, over a screen.
            case menu(row: String, over: String)
            /// A notification as the iPhone shows it, over a screen.
            case notification(title: String, body: String, over: String)
        }
        let id: Int
        let picture: Picture
        let title: String
        let text: String
    }

    private static let seenKey = "mufc.whatsnew.seen"

    /// Waiting to come up by itself: the app's other questions let it go first.
    private(set) var isWaiting = false

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// In the iPhone's own language: Chinese, or English for every other one.
    static var chinese: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") ?? false }

    /// Safe to call often: comes up once for each version, when a page is on screen.
    func check() {
        guard !isWaiting, NativeAuth.shared.hasSession, !Self.items(for: Self.version).isEmpty,
              UserDefaults.standard.string(forKey: Self.seenKey) != Self.version else { return }
        isWaiting = true
        Task {
            defer { isWaiting = false }
            guard await NativePushCenter.shared.readyToAsk(first: true), show() else { return }
            UserDefaults.standard.set(Self.version, forKey: Self.seenKey)
        }
    }

    /// True once it is on screen.
    @discardableResult
    func show() -> Bool {
        let items = Self.items(for: Self.version)
        guard !items.isEmpty, let top = WebNavigator.topViewController() else { return false }
        let page = UIHostingController(rootView: WhatsNewView(items: items, version: Self.version, chinese: Self.chinese) { [weak top] in
            top?.dismiss(animated: true)
        })
        page.overrideUserInterfaceStyle = .dark
        top.present(page, animated: true)
        return page.presentingViewController != nil
    }

    static func items(for version: String) -> [Item] {
        guard let pages = releases[version] else { return [] }
        return pages.enumerated().map { index, page in
            let words = chinese ? page.zh : page.en
            return Item(id: index, picture: page.picture, title: words.title, text: words.text)
        }
    }

    private typealias Words = (title: String, text: String)

    private static let releases: [String: [(picture: Item.Picture, en: Words, zh: Words)]] = [
        "1.1.4": [
            (.screen("WhatsNewHomeRequest"),
             ("New on the home page: Request", "Request is next to Bag Room, for passengers who want another seat. The bottom row is now Notes, Report, Auth and Form."),
             ("首页新按钮 Request", "Request 在 Bag Room 旁边，旅客想换座位时用。最下面一排现在是 Notes、Report、Auth 和 Form。")),
            (.screen("WhatsNewSeatRequest"),
             ("Request a seat", "Scan the boarding pass, then tap a green seat or type its number. PAY and Platinum are optional. Only seats of the passenger's own cabin can be requested."),
             ("申请换座位", "先扫登机牌，再点绿色座位或输入座位号，可以选 PAY 或 Platinum。只能申请和旅客同一个舱位的座位，提交后 Flight Control 马上看到。")),
            (.screen("WhatsNewSeatRow"),
             ("Several seats at once", "For seats in one row, type the row and all letters, such as 31DFGH. One boarding pass is enough for the whole request."),
             ("一次申请几个座位", "同一排的座位可以连着写，比如 31DFGH。只要扫一张登机牌，就能一起申请。")),
            (.screen("WhatsNewSeatOffered"),
             ("The answer, or an Offer", "You get a notification when Flight Control answers. If another seat is offered, tap Accept to take it or Decline to refuse it."),
             ("结果和 Offer", "Flight Control 处理后，你会收到通知。如果给的是另一个座位，点 Accept 接受，点 Decline 拒绝。")),
            (.screen("WhatsNewCaseForm"),
             ("New form: Case", "For special events of the day. Tap Form, then Case, and write what happened. On the next page you can add a photo of the record, pictures and PDFs, or leave them out."),
             ("新表格 Case", "记录当天的特殊事件。点 Form，再选 Case，写下经过。下一页可以拍 Record、加照片和 PDF，也可以不加。")),
            (.screen("WhatsNewReportMore"),
             ("Notes and Report for everyone", "Every employee can open Notes and Report now. In Report, tap More for Reissue, S-REQ and Case."),
             ("Notes 和 Report 对所有人开放", "所有员工现在都能打开 Notes 和 Report。在 Report 里点 More，可以看到 Reissue、S-REQ 和 Case。")),
            (.screen("WhatsNewCaseReport"),
             ("Report: Case", "All cases of the day. Tap one to see the record and the files. Tap Comments to write to each other and send photos, as in LBS."),
             ("Report 里的 Case", "当天的全部事件都在这里。点开可以看 Record 和附件，点 Comments 可以留言、发照片，和 LBS 一样。")),
            (.screen("WhatsNewSeatReport"),
             ("Report: S-REQ", "Every seat request, with who asked, who answered and when."),
             ("Report 里的 S-REQ", "每个换座申请都在这里，能看到谁提的、谁处理的，还有时间。"))
        ],
        "1.1.3": [
            (.screen("WhatsNewCTC"),
             ("One CTC button", "Coming Late and Call Off are now together on the Schedule page. Tap CTC, then choose the tab. Lead and above get a notification when you submit."),
             ("CTC 合并成一个按钮", "Schedule 页面的 Coming Late 和 Call Off 放在一起了。点 CTC，再选左边或右边的标签。提交后，Lead 及以上会收到通知。")),
            (.screen("WhatsNewShiftChange"),
             ("New: Shift Change", "Give Away: a colleague who is off that day takes your shift. Swap Shifts: you and a colleague change places. The schedule changes after your colleague accepts and a manager approves."),
             ("新功能 Shift Change", "Give Away 是让当天休息的同事代班，Swap Shifts 是两个人互换。对方接受、管理员批准以后，班表才会改。")),
            (.notification(title: "Shift Change Request", body: "Anna wants to swap shifts with you: F on 2027-01-04 for your C on 2027-01-07. Open it to accept or decline.", over: "WhatsNewQuickAccess"),
             ("When a colleague asks you", "You get a notification, and the bell shows it too. Tap it to see the days before and after, then tap Accept or Decline."),
             ("同事找你换班时", "你会收到通知，小铃铛里也有提醒。点开就能看到换班前后的安排，再点 Accept 或 Decline。"))
        ],
        "1.1.2": [
            (.screen("WhatsNewHomeBagRoom"),
             ("A new home page", "Bag Room and Auth are new. Baggage is now inside Form, next to 240, and Broadcast is inside Notes."),
             ("首页有新按钮", "新增 Bag Room 和 Auth。Baggage 移到 Form 里，在 240 旁边；Broadcast 合并到 Notes 里。")),
            (.screen("WhatsNewBCU"),
             ("Bag Room: BCU", "The containers of the day, read from the daily BCU email. Type or scan the number, enter the count and tick the box. Everything saves by itself, and everyone sees the same page."),
             ("Bag Room 的 BCU", "当天的行李箱板，自动来自每天的 BCU 邮件。填或扫箱号，输入数量，再打勾。内容自动保存，所有人看到的是同一份。")),
            (.screen("WhatsNewBCUDrag"),
             ("BCU: move, add, delete", "Hold AKE and drag a container to another place or group. Tap + for a new row at the top, then drag it into its group. Swipe a row to the left and tap the red minus to delete it."),
             ("BCU 可以拖动、添加、删除", "长按 AKE，把箱子拖到别的位置或类别。点 + 会在最上面加一行，再拖到要放的类别。把一行往左滑，点红色减号就能删除。")),
            (.screen("WhatsNewAuth"),
             ("New page: AUTH", "Tap Auth on the home page for DENIED, INVOL, SEAT/PDUG and PSM/MSG. Choose a day or a range of dates. An iPhone approved for Report can also write remarks and download the PDF."),
             ("新页面 AUTH", "在首页点 Auth，看 DENIED、INVOL、SEAT/PDUG 和 PSM/MSG，日期可以选一天或一段。批准过看 Report 的 iPhone 还可以写 Remark、下载 PDF。")),
            (.screen("WhatsNewLBS"),
             ("LBS: four buttons", "Open and Close have AHL, DPR, OHL and Unload. Closed cases are sorted by closing time, newest first."),
             ("LBS 分成四个按钮", "Open 和 Close 里都有 AHL、DPR、OHL 和 Unload。已关闭的案件按关闭时间排，最新的在最上面。")),
            (.screen("WhatsNewReportDetails"),
             ("Report has a new look", "Light blue, like LBS. Each passenger and each sale is one line: tap it for the rest. Auth is on its own page now."),
             ("Report 换了新样式", "和 LBS 一样的浅蓝色。每位旅客、每笔销售都是一行，点一下看详细资料。Auth 移到单独的页面。")),
            (.screen("WhatsNewDenied"),
             ("New form: DENIED", "For a passenger who was denied boarding. Tap Form on the home page, then DENIED. Scan passport fills in the passenger; on the last page choose Counter, Late or Gate."),
             ("新表格 DENIED", "登记被拒载的旅客。在首页点 Form，再选 DENIED。点 Scan passport 会自动填好旅客资料，最后一页选 Counter、Late 或 Gate。")),
            (.screen("WhatsNewDeniedRecord"),
             ("DENIED: a photo becomes text", "Take a photo of the record and of the ticket on the Eterm screen. The app turns it into text you can correct; the photo is not saved."),
             ("DENIED 拍照转文字", "拍下 Eterm 屏幕上的 Record 和票面，app 会转成文字，可以修改，照片不保存。")),
            (.screen("WhatsNewAuthReview"),
             ("DENIED: review in AUTH", "The station manager gets a notification for each form, and can comment and tap Acknowledge there or on the AUTH page. Everyone sees the result."),
             ("DENIED 在 AUTH 页审阅", "每张表格提交后站长会收到通知，可以在通知里或 AUTH 页写 Comment、点 Acknowledge。大家都能看到结果。")),
            (.screen("WhatsNew240Passport"),
             ("240: scan the passport", "The 240 form has four pages now. After the boarding pass, tap Scan passport: number, nationality, birth date and expiry are filled in. The itinerary is next."),
             ("240 可以扫护照", "240 表格分成四页。扫完登机牌，点 Scan passport，护照号、国籍、生日和有效期会自动填好，下一页填行程。")),
            (.screen("WhatsNew240Review"),
             ("240: check, then submit", "The last page shows everything you filled in. Tap Edit to change a part, then Submit."),
             ("240 核对后再提交", "最后一页列出填好的全部资料。要改哪一块就点 Edit，没问题再点 Submit。")),
        ],
        "1.1.0": [
            (.screen("WhatsNewHome"),
             ("New home page", "Tap a flight number at the top, or swipe, to change the flight. SY is next to it, and FC Dashboard opens Flight Control of that flight."),
             ("首页新样子", "点最上面的航班号，或左右滑，切换航班。旁边是 SY，点 FC Dashboard 打开这班的 Flight Control。")),
            (.screen("WhatsNewFlightControl"),
             ("Flight Control: red is not done", "Flight Control has the new look too. Blue with a green check is done, yellow has a problem, and red is not done yet. It was grey before."),
             ("Flight Control：红色是没完成", "Flight Control 也换了新样子。蓝色带绿勾是完成，黄色是有问题，红色是还没完成，以前是灰色。")),
            (.screen("WhatsNewLogin"),
             ("New logo and login page", "The app has a new icon and a new MUFC logo. The login page and the Face ID page match the new home page. You sign in as before."),
             ("新 logo 和登录页", "app 图标和 MUFC logo 换成新的，登录页和 Face ID 解锁页也和首页一样。登录方法不变。")),
            (.screen("WhatsNewBroadcast"),
             ("One look for every card", "Baggage, Broadcast, Notes and Report have the same blue as the home page now. The buttons are where they were."),
             ("卡片里的页面也换了", "Baggage、Broadcast、Notes 和 Report 点进去也是和首页一样的蓝色，按钮位置不变。")),
            (.screen("WhatsNewSchedule"),
             ("Icons at the top", "Live, History, Req and the others are now one row at the top, above the four quick buttons. Briefing and LBS have their icons in such a row too, with a name under each. Tap More there for the others."),
             ("图标都在上面", "Live、History、Req 等按钮在最上面排成一排，下面是四个快捷按钮。Briefing 和 LBS 的图标也改成横排，每个下面写了名字。这两页点 More（九宫格）展开其余的。")),
            (.screen("WhatsNewCasePhotos"),
             ("LBS: photos in a case", "Open a case and tap the photo button of Records, at the bottom of the case. Take a photo, or choose some from your library. Tap a photo to enlarge or delete it."),
             ("LBS 案件可以加照片", "打开案件，在最下面的 Records 右上角点照片按钮，拍照或从相册选。点照片可以放大或删除。")),
            (.screen("WhatsNewCaseProgress"),
             ("LBS: progress at the left", "The coloured dots at the left of an open case are its steps. Swipe them to the right to see the whole Case Progress, with the sent emails under Email. Swipe to the left or tap × to close."),
             ("LBS 进度条在左侧", "打开案件后，左侧的彩色圆点就是进度。向右滑展开完整的 Case Progress，Email 标签里是发过的邮件。向左滑或点 × 关闭。")),
            (.screen("WhatsNewCaseProgress"),
             ("LBS: edit the delivery", "Tap Edit on Delivery Information in a case to change how the passenger gets the bag, by delivery or pickup at the airport, and the address."),
             ("LBS 可以改取件信息", "打开案件，点 Delivery Information 上的 Edit，可以改取件方式（寄送或机场自取）和地址。")),
            (.screen("WhatsNewCaseChat"),
             ("LBS: comments as a chat", "Tap the blue chat button at the left of a case, under the dots. Your own comments are at the right. Tap the four squares to send pictures. Hold a comment to copy or delete it."),
             ("LBS comment 变成聊天", "点案件左侧圆点下面的蓝色聊天按钮，自己的在右边。点四宫格可以发图片。长按一条可以复制或删除。")),
            (.screen("WhatsNewCaseUpdate"),
             ("LBS: one button for updates", "Tap the four squares at the left of a case, or in the chat, and choose what to update: WorldTracer, Rush, Shipping, Email and the others."),
             ("LBS 更新都在一个按钮里", "点案件左侧或聊天页的四宫格按钮，选择要更新的内容：WorldTracer、Rush、Shipping、Email 等。")),
            (.screen("WhatsNewRushList"),
             ("Rush Bag: list first", "Rush Bag opens on the cases. Tap New for a new one: the form has its own page, also for Update."),
             ("Rush Bag 先看记录", "Rush Bag 打开就是案件列表。点 New 新建，表格在单独的页面，Update 也一样。")),
        ],
        "1.0.2": [
            (.screen("WhatsNewBaggage"),
             ("Baggage: straight to adding", "Choose Inbound, Outbound, No Tag or Rush Bag at the top and fill in the form. If the bag is already there, the app opens its case in LBS."),
             ("Baggage 直接添加", "在最上面选 Inbound、Outbound、No Tag 或 Rush Bag，直接填表格。如果这件行李已经有了，会自动打开它在 LBS 里的案件。")),
            (.screen("WhatsNewRush"),
             ("Outbound rush goes to LBS", "A bag saved in Baggage as Outbound rush now also appears in LBS Rush Bag and is sent to Discord. No need to enter it twice."),
             ("Outbound rush 自动进 LBS", "在 Baggage 里存成 Outbound rush 的行李，会自动出现在 LBS 的 Rush Bag，并发到 Discord，不用再录一次。")),
            (.screen("WhatsNewForm"),
             ("One FORM button", "240, CBS Form and Miss FLT are now together. Tap FORM on the Flights page, then choose the form."),
             ("三个表格合并成 FORM", "240、CBS Form 和 Miss FLT 放在一起了。在 Flights 页面点 FORM，再选要填的表格。")),
            (.screen("WhatsNewReport"),
             ("Report, all in one row", "The six reports are icons at the top now, so the results have the whole width. Tap an icon to change the report."),
             ("Report 图标排成一排", "六种报表的图标移到最上面一排，内容用满整个宽度。点图标换报表。")),
            (.screen("WhatsNewNotes"),
             ("Notes", "The same notes as in MUFC Desktop. Choose a section at the left, or search all notes. Administrators can add pages and photos, and reorder or delete sections."),
             ("Notes 笔记", "和电脑客户端是同一份笔记。左边选分区，也可以搜索全部笔记。管理员可以添加页面和照片，也可以排序、删除分区。")),
            (.screen("WhatsNewBroadcast"),
             ("Broadcast", "The announcements for Departure and Arrival, each language on its own card in large text. Administrators edit them box by box and sort them by category."),
             ("Broadcast 广播词", "Departure 和 Arrival 的广播词，每种语言一张卡片，字体放大，方便照着读。管理员可以一个框一个框地编辑，也可以创建、排序、删除分类。")),
            (.notification(title: "Your position today", body: "Gate Bag / Boxcount · MU586", over: "WhatsNewFlights"),
             ("Your position at 10 AM", "Every morning at 10:00, today's Gate Bag, Spotter and Jet-Bridge staff of the departure flight get a notification with their position. Notifications must be on."),
             ("10 点岗位提醒", "每天早上 10 点，出发航班的 Gate Bag、Spotter 和 Jet-Bridge 会收到通知，告诉你今天的岗位。要先打开通知才收得到。")),
            (.menu(row: "Memo", over: "WhatsNewFlights"),
             ("Read & Sign is now Memo", "You find it in the menu of your photo, at the top right. What's New is in the same menu, to read this again."),
             ("Read & Sign 改名为 Memo", "点右上角的头像就能找到。想再看一遍这些介绍，点同一个菜单里的 What's New。"))
        ]
    ]
}

private struct WhatsNewView: View {
    let items: [WhatsNew.Item]
    let version: String
    let chinese: Bool
    let close: () -> Void
    @State private var page = 0

    private var isLast: Bool { page >= items.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("MUFC " + version).font(.system(size: 12, weight: .semibold)).foregroundColor(.css(0x7fb8ff))
                    Text(chinese ? "新功能" : "What's New").font(.system(size: 24, weight: .bold)).foregroundColor(.white)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.css(0xb9c8de))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(chinese ? "关闭" : "Close")
            }
            .padding(.leading, 24)
            .padding(.trailing, 14)
            .padding(.top, 18)

            TabView(selection: $page) {
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        WhatsNewPicture(picture: item.picture)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.vertical, 16)
                        VStack(spacing: 8) {
                            Text(item.title).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                            Text(item.text).font(.system(size: 15)).foregroundColor(.css(0xc3d0e4)).lineSpacing(3)
                        }
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(height: 138, alignment: .top)
                        .padding(.horizontal, 26)
                        .accessibilityElement(children: .combine)
                    }
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 7) {
                ForEach(items) { item in
                    Capsule().fill(item.id == page ? Color.css(0x4ea1ff) : Color.white.opacity(0.22))
                        .frame(width: item.id == page ? 20 : 7, height: 7)
                }
            }
            .animation(.easeOut(duration: 0.2), value: page)
            .accessibilityHidden(true)
            .padding(.bottom, 16)

            Button {
                if isLast { close() } else { withAnimation { page += 1 } }
            } label: {
                Text(isLast ? (chinese ? "开始使用" : "Done") : (chinese ? "下一个" : "Next"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0x1763c6)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
        }
        .background(LinearGradient(colors: [.css(0x10233f), .css(0x08172a)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        #if DEBUG
        .onAppear { page = Int(ProcessInfo.processInfo.environment["MUFC_PAGE"] ?? "") ?? 0 }
        #endif
    }
}

private struct WhatsNewPicture: View {
    let picture: WhatsNew.Item.Picture

    var body: some View {
        switch picture {
        case .screen(let name):
            phone(name)
        case .menu(let row, let screen):
            phone(screen, dimmed: true)
                .overlay {
                    GeometryReader { proxy in
                        menu(marked: row, width: proxy.size.width * 0.74)
                            .position(x: proxy.size.width * 0.57, y: proxy.size.height * 0.4)
                    }
                }
        case .notification(let title, let body, let screen):
            phone(screen, dimmed: true)
                .overlay {
                    GeometryReader { proxy in
                        banner(title, body, width: proxy.size.width * 1.16)
                            .position(x: proxy.size.width / 2, y: proxy.size.height * 0.19)
                    }
                }
        }
    }

    private func phone(_ name: String, dimmed: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Image(name)
            .resizable()
            .scaledToFit()
            .overlay(Color.black.opacity(dimmed ? 0.45 : 0))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
            .accessibilityHidden(true)
    }

    /// Wider than the phone, so that its text is easy to read.
    private func banner(_ title: String, _ body: String, width: CGFloat) -> some View {
        HStack(spacing: width * 0.04) {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: width * 0.075, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: width * 0.15, height: width * 0.15)
                .background(RoundedRectangle(cornerRadius: width * 0.035, style: .continuous).fill(Color.css(0x1763c6)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: width * 0.062, weight: .bold))
                Text(body).font(.system(size: width * 0.055))
            }
            .foregroundColor(.css(0x172645))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(width * 0.04)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: width * 0.075, style: .continuous).fill(Color.css(0xeef4fa)))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
        .accessibilityHidden(true)
    }

    private func menu(marked: String, width: CGFloat) -> some View {
        let rows = [("Profile", "person.crop.circle"), ("Change Password", "key"), ("Memo", "signature"), ("What's New", "sparkles"), ("Notifications", "bell")]
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.0) { row in
                HStack(spacing: width * 0.05) {
                    Image(systemName: row.1).frame(width: width * 0.12)
                    Text(row.0).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .font(.system(size: width * 0.078, weight: row.0 == marked ? .bold : .regular))
                .foregroundColor(row.0 == marked ? .white : .css(0x172645))
                .padding(.horizontal, width * 0.06)
                .frame(height: width * 0.19)
                .background(row.0 == marked ? Color.css(0x1763c6) : .clear)
            }
        }
        .padding(.vertical, width * 0.03)
        .frame(width: width)
        .background(Color.css(0xeef4fa))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }
}
