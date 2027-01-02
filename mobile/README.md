# MUFC iOS App

MUFC 的原生 iOS App（Capacitor 9 + SwiftUI），全程不需要 Mac：
打包、签名、上传都在 GitHub Actions 的云端 Mac（Xcode 27.2 / iOS 27 SDK）上完成。

| 项目 | 值 |
| --- | --- |
| App 显示名（图标下） | MUFC |
| Bundle ID | `net.mufcapp.app` |
| 打开的页面 | `https://www.mufcapp.net/login.html` |
| 设备 | 仅 iPhone（竖屏） |
| 最低系统 | iOS 16 |

主要代码：`ios/App/App/App.swift`（底部导航、Face ID 锁、状态栏颜色）、`ios/App/App/CapacitorView.swift`（各页面的 App 样式和脚本、设备签名、推送）、`pages/`（打包进 App 的 LBS 页面）。

## 原生页面进度 / 交接（换账号或换会话继续时先看这里）

> 先 `git fetch`，切到 main 并更新到最新，从 main 开新分支，看这一节和 `git log`，不要重做已完成的页面。每做完一步就更新这一节并推送。

### 分支和 PR
- 每项工作从最新的 main 开一个新分支（最近的：`claude/lbs-native-rest`、`claude/native-next`）。PR #2035–#2066 已合并到 main。继续前用 `gh pr list` 看有没有开着的 PR。
- 每次推送到有 PR 的分支，GitHub Actions「iOS app (MUFC)」都会在云端 Mac 上自动编译检查（不需要自己的 Mac）：`gh run list --workflow ios-app.yml --branch <分支>`，失败时看 `gh run view <id> --log-failed | grep error:`。

### 原生页面（SwiftUI，代码在 `mobile/ios/App/App/`）
- **已完成并接上路由**：Flights、登机扫描 Scan（build 103 真机确认能识别登机牌）、BAB、BOX（`NativeBox.swift`，build 134，还没在真机上试过）、240、Miss FLT、CBS Form、PIR 表单（`NativePIRForm.swift`，build 142，还没在真机上试过；DPR 的 3D 破损标记用小网页框显示 `pir-damage.html`）、Read & Sign、Report、Baggage、Schedule（`NativeSchedule.swift`，还没在真机上试过）、Briefing（`NativeBriefing.swift`，还没在真机上试过；不能编辑的员工看到的表是服务器给的 HTML，用小网页视图显示）、登录页（`NativeLogin.swift`，build 149）、Profile（`NativeProfile.swift`，build 149）。
- **LBS**（`NativeLBS.swift`，已接路由，还没在真机上试过）：Open / Closed Case 的 AHL、DPR、OHL、Unload 四个高按钮（用户要求；不是 DPR 的都算 AHL，包括 Wrong Baggage Pickup；服务器只有 AHL + DPR 的总数，app 自己分开数；Close 按关闭时间从新到旧）、Case Progress、Current Stage / Resolution、Case Activity、Records、改旅客资料都是原生。Rush Bag、Add Baggage、Missing Bag Report、Email、Baggage Chart、Shipment 和改行李资料也是原生（`LBSTool`，build 122 之后，还没在真机上试过）；只有 Logout 打开网页版。Shipment 里来自 On-hand 的记录只能看，要在 On-hand 列表里改。
- **不在 App 里的页面（2026-12-21 用户要求去掉）**：Emergency Boarding（scan2 / m-board2）、Wrong Baggage、Lounge、Request、Feedback、Home、Attendance、My Approvals、HR、QA、Info、Contact、Uniform、Admin、HAS Form、PBB。`CapacitorView.swift` 的 `AppScope.excludedNames`：App 里打开这些地址会回到 Flights，网页里指向它们的链接也藏起来；点通知原来会去 Home / HAS Form 的，现在去 Flights。以后哪个页面做成原生了，再从这个列表里拿掉。

### What's New：每次开发好都要告诉大家新增了什么（2026-12-24 用户要求）
- 每做完一项用户看得到的改动，就在同一个 PR 里往下面「下一版」加一行，中英文各一句。写同事看得懂的话：多了什么、在哪里、怎么用。不写代码、PR 号和内部修改；小修复合成最后一句。
- 上传要提交审核的 build 后，把整理好的中英文说明一起发给用户：英文贴 App Store Connect 的「What's New in This Version」，中文发给同事。从 App Store 上现在那一版算起，不是从上一个 build 算起。
- 上架后把「下一版」改成版本号，上面再开一个新的空「下一版」。版本号每次都要更高（1.0.2、1.0.3……），不然手机上不会出现更新提示。

1.0.1 已在 2026-12-24 提交审核，说明从 1.0.2 开始写；1.0.2 在 2026-12-26 上传到 TestFlight；1.0.3 只上传过 TestFlight（最后是 build 311）；2026-12-27 用户定下一版叫 1.1.0（最后是 build 372）；2026-12-28 用户定再下一版叫 1.1.1，2026-12-29 提交审核（build 382）；同一天用户定再下一版叫 1.1.2，之后的 build 都用 1.1.2 上传（`version` 填 1.1.2）。

#### 下一版（1.1.2）
- English:
  - Bag Room: new BCU page. Tap Bag Room on the home page to see the containers of the day, read from the daily BCU email. Tick Bag for each container, type its number or tap the scan icon in the field and hold the camera on the label of the container, and type its count; the total is added up by itself, and everyone sees the same page. Containers of one kind are together with their subtotal. Everything saves by itself. Tap the paper plane to post the sheet to Discord as a picture. Hold AKE and drag a container to another place in the list or into another group, such as BJ or BT INT. Tap + to add a row: it stands at the top until you drag it into a group. Swipe a row to the left and tap the red minus to delete it; Undo brings it back.
  - Bag Room: Add Rush and Unload Bag are new icons at the top. They were Rush Bag and Outbound in Baggage, with the same fields; Baggage now has only Inbound and No Tag.
  - Bag tags: tap the scan icon in the tag field and hold the camera on the barcode or the 10-digit number of the bag tag, and the number is filled in. It is in Add Rush, in Baggage, and in LBS under Add Bag and Rush Bag.
  - Baggage: now white, like the 240 and DENIED forms.
  - Home: Baggage is now inside Form, next to 240. The bottom row is Notes, Report and Form. The Form page shows its forms as picture buttons, three in a row.
  - Notes: Broadcast is now inside Notes. Tap Notes on the home page, then Broadcast at the top. Everything in it is as before, and the page opens with the one you used last.
  - Report: VIP and INAD show each passenger as one line with the date and BN, and Details shows each sale as one line. Tap a line to see the flight, seat and bags.
  - Report: the Download CSV buttons are gone.
  - Report: Details, VIP, INAD, Sales and Reissue are at the top. Auth moved to the AUTH page on Home.
  - Report: it has the light blue look of LBS now. Everything in it works as before.
  - 240: the form now has four pages: scan the boarding pass, scan the passport, fill in the itinerary, then review everything before you submit.
  - Form: new DENIED form for passengers denied boarding. Scan passport fills in the name, passport number, nationality, birth date and expiry; then take a photo of the record and of the ticket on the Eterm screen: the app turns them into text you can check and correct, and the photos are not saved. Last, choose Counter or Gate and write the reason, or Late and enter the time at the counter; attachments if needed. The records are on the AUTH page (Home > Auth), where you can add more photos on an approved iPhone.
  - DENIED: after Submit the station manager gets a notification, opens it to see everything that was submitted, and can add a comment and tap Acknowledge (both optional). The station manager can also do this on the AUTH page, in the opened form. The AUTH page shows who submitted the form, whether it was acknowledged, and the comment.
  - Report: Details shows the flight of each sale, found by its EMD number in the passenger records. A sale that is not found there still says Not recorded.
  - Home: Auth opens the new AUTH page with the submitted DENIED forms, by Counter, Late and Gate, with search. Choose a day or a range of dates in the calendar, as in Report. INVOL, SEAT/PDUG and PSM/MSG of the Authorization Report are there too. On an iPhone approved for Report you can also write remarks and download the PDF.
  - LBS: Open and Close now have four buttons: AHL, DPR, OHL and Unload. Closed cases are sorted by closing time, newest first.
- 中文：
  - Bag Room：新的 BCU 页面。在首页点 Bag Room，就能看到当天的行李箱板，内容自动来自每天的 BCU 邮件。每个箱子可以在 Bag 打勾，填箱号，或者点号码框里的扫描图标对着箱子上的标签扫，再输入 Count，Total 自动计算，所有人看到的是同一份。同一类的箱子放在一起，有小计。填的内容自动保存。点纸飞机，会把表格做成图片发到 Discord 频道。长按 AKE 可以拖动箱子，换顺序或拖到另一个类别，比如 BJ、BT INT。点 + 加一行，新的行先放在最上面，再拖到类别里。把一行从右往左滑，点红色减号就删除，点 Undo 可以恢复。
  - Bag Room：最上面新增 Add Rush 和 Unload Bag，就是原来 Baggage 里的 Rush Bag 和 Outbound，填的内容一样。Baggage 现在只有 Inbound 和 No Tag。
  - 行李条：点号码框里的扫描图标，把行李条的条码或 10 位号码放进镜头，号码自动填好。Add Rush、Baggage、LBS 的 Add Bag 和 Rush Bag 都有。
  - Baggage：改成白色，和 240、DENIED 表格一样。
  - 首页：Baggage 移到 Form 里面，在 240 旁边。最下面一排是 Notes、Report 和 Form。Form 页改成图片按钮，一行三个。
  - Notes：Broadcast 合并到 Notes 里面。在首页点 Notes，再点最上面的 Broadcast。内容和用法不变，下次打开是上次用的那一个。
  - Report：VIP 和 INAD 里每位旅客显示成一行，带日期和 BN；Details 里每笔销售也是一行。点一下可以看航班、座位和行李。
  - Report：去掉了 Download CSV 按钮。
  - Report：最上面是 Details、VIP、INAD、Sales 和 Reissue。Auth 移到首页的 AUTH 页。
  - Report：换成和 LBS 一样的浅蓝色风格，功能不变。
  - 240：表格分成四页：扫登机牌、扫护照、填行程，最后一页核对全部资料再提交。
  - Form：新增 DENIED 表格，登记被拒载的旅客。点 Scan passport 扫护照，会自动填姓名、护照号、国籍、生日和有效期；下一步拍 Eterm 屏幕上的 Record 和票面，app 会转成文字，可以核对和修改，照片不保存；最后选 Counter（在柜台）或 Gate（在登机口）写拒载原因，或选 Late（晚到柜台）填到柜台的时间，需要时加附件。记录在首页 Auth 的 DENIED 里看，批准过的 iPhone 可以在那里再加照片。
  - DENIED：提交后只有站长会收到通知，点开能看到提交的全部资料，可以写 Comment，再点 Acknowledge（写不写、点不点都可以）。站长也可以在 AUTH 页点开表单，直接写 Comment、点 Acknowledge。AUTH 页会显示谁提交的、站长有没有知晓，还有 Comment。
  - Report：Details 里会显示每笔销售的航班号，按 EMD 号从旅客记录里找；找不到的还是显示 Not recorded。
  - 首页：点 Auth 打开新的 AUTH 页，按 Counter、Late、Gate 看提交过的 DENIED 表单，可以搜索。日期用和 Report 一样的日历选，可以选一天或一段日期。Authorization Report 的 INVOL、SEAT/PDUG 和 PSM/MSG 也在这里。批准过看 Report 的 iPhone 还可以写 Remark、下载 PDF。
  - LBS：Open 和 Close 现在有四个按钮：AHL、DPR、OHL 和 Unload。Close 里的案件按关闭时间排，最新的在最上面。

#### 1.1.4
- English:
  - Home: new Request button next to Bag Room. The bottom row is now Notes, Report, Auth and Form.
  - Seat Request: tap Request and scan the boarding pass. Pick a green seat or type a seat number, add PAY or Platinum if needed, and send it to Flight Control. Only seats of the passenger's own cabin can be requested. You get a notification with the answer.
  - Seat Request: type seats of the same row together, such as 31DFGH, to ask for them in one request.
  - Seat Request: Flight Control can offer another seat. Tap Accept or Decline.
  - Case: a new form under Form for special events of the day. Write what happened, then add a photo of the record, pictures or PDFs if needed.
  - Report: tap More for Case and S-REQ. Case shows every case, with comments and photos. S-REQ shows every seat request, who asked and who decided.
  - Notes and Report are now open to all employees.
  - Briefing: the Clear button has been removed.
- 中文：
  - 首页：Bag Room 旁边新增 Request。最下面一排现在是 Notes、Report、Auth 和 Form。
  - 换座申请：在首页点 Request，扫登机牌，点绿色座位或输入座位号，需要时选 PAY 或 Platinum，再发给 Flight Control。只能申请和旅客同一个舱位的座位。有结果会收到通知。
  - 换座申请：同一排的座位可以连着写，比如 31DFGH，一次申请。
  - 换座申请：Flight Control 可以提供另一个座位，点 Accept 接受，点 Decline 拒绝。
  - Case：Form 里新增的表格，记录当天的特殊事件。写下经过，需要时拍 Record，或添加照片和 PDF。
  - Report：点 More 可以看到 Case 和 S-REQ。Case 里能看全部事件，也能留言、发照片。S-REQ 里能看每个换座申请是谁提的、谁处理的。
  - Notes 和 Report 对所有员工开放。
  - Briefing：去掉了 Clear 按钮。

#### 1.1.3
- English:
  - Schedule: Coming Late and Call Off are now one button, CTC, with two tabs. Lead and above get a notification when one is submitted.
  - Schedule: new Shift Change. Give Away lets a colleague who is off that day take your shift; Swap Shifts exchanges two shifts. Your colleague accepts, a manager approves, then the schedule changes. The colleague gets a notification and sees it in the bell.
- 中文：
  - Schedule：Coming Late 和 Call Off 合并成一个按钮 CTC，里面是两个标签页。提交后，Lead 及以上会收到通知。
  - Schedule：新增 Shift Change。Give Away 是让当天休息的同事代班，Swap Shifts 是两个人互换。对方接受、管理员批准以后，班表才会改。对方会收到通知，小铃铛里也有提醒。

#### 1.1.1
- English:
  - @mu.com accounts can change their photo: tap the photo at the top right, then Profile, then the camera.
  - LBS: the chat of a case is live. New comments and photos from others appear by themselves, and yours show as soon as you send them. If one could not be sent, tap the red mark to send it again.
  - Briefing: everyone can now see Special Information (WCHR, WCHC, UM, VIP/CIP, AVIH and the others) at the bottom of the flight page.
- 中文：
  - @mu.com 账号可以换头像：点右上角的头像，选 Profile，再点相机。
  - LBS：案件里的聊天变成实时的。别人发的留言和照片会自己出现，自己发的马上显示。没发出去时点红色感叹号可以重发。
  - Briefing：所有人都能在航班页最下面看到 Special Information（WCHR、WCHC、UM、VIP/CIP、AVIH 等）。

#### 1.1.0
- English:
  - LBS: add photos to a case. Open the case and tap the photo button at the top right of Records, then take a photo or choose some from your library. Tap a photo to enlarge or delete it. Records is at the bottom of the case.
  - LBS: Case Progress is now a bar of coloured dots at the left of an open case. Swipe it to the right, or tap it, to see all steps and, under Email, the emails that were sent; swipe to the left or tap × to close.
  - LBS: Comments are now a chat. Open a case and tap the blue chat button at the left, under the dots: your own comments are at the right in blue, everyone else's at the left, and the newest is last. Send with the blue key of the keyboard. Tap the four squares to send pictures. Hold a comment to copy or delete it.
  - LBS: tap the four squares at the left of a case, or in the chat, to choose what to update: WorldTracer, Rush, Shipping, Email and the others.
  - LBS: tap Edit on Delivery Information to change how the passenger gets the bag (delivery or airport pickup) and the address.
  - LBS: Rush Bag opens on the list of cases. Tap New for a new case; the form has its own page, also for Update.
  - LBS: tap LAKE at the top left to go back to Open Case with all cases closed.
  - New home page: tap a flight number at the top (or swipe) to change the flight, SY is next to it, and FC Dashboard opens Flight Control of that flight. Jet Bridge, Baggage, Broadcast, Notes, Report and Form are the cards below.
  - The login page and the Face ID page have a new look.
  - Baggage, Broadcast, Notes and Report have the look of the home page.
  - The app has a new icon and a new MUFC logo.
  - Flights: today's flights stay on the page when the connection is slow or the server has a short gap.
  - Flight Control has a new look. A tile that is not done yet is now red instead of grey. Done is blue with a green check, a problem stays yellow.
  - Schedule: Live, History, Req, Rules, View and Edit are now in a row at the top, with their names; the schedule has the whole width.
  - Briefing: the icons at the left are now a row above the flight, with a name under each; the page has the whole width. The first three show; tap More for the others, and More again or the arrow to close. The team list is now in Duty: tap Team above Team Assignment to open it.
  - LBS: the icons at the left are now a row at the top too: Open, Rush, Shipment and Close. Tap More for Add Bag, Miss Bag, Email and Chart. The row stays while a case is open.
- 中文：
  - 首页换了新样子：点最上面的航班号（或左右滑）切换航班，旁边是 SY，FC Dashboard 打开这班的 Flight Control。下面的卡片是 Jet Bridge、Baggage、Broadcast、Notes、Report 和 Form。
  - 登录页和 Face ID 解锁页换了新样子。
  - Baggage、Broadcast、Notes 和 Report 里面也换成和首页一样的样子。
  - app 图标和 MUFC logo 换成新的。
  - Flights：网络慢或服务器短暂没有数据时，今天的航班会一直留在页面上。
  - LBS：可以给案件添加照片。打开案件，点 Records 右上角的照片按钮，拍照或从相册选。点照片可以放大或删除。Records 在案件的最下面。
  - LBS：Case Progress 改成案件左侧的一排彩色圆点。向右滑或点一下展开全部步骤，Email 标签里是发过的邮件，向左滑或点 × 收起。
  - LBS：Comments 改成聊天的样子。打开案件，点左侧圆点下面的蓝色聊天按钮：自己的在右边（蓝色），别人的在左边，最新的在最下面。写好后按键盘右下角的蓝色键发送。点四宫格可以发图片。长按一条可以复制或删除。
  - LBS：点案件左侧或聊天页的四宫格按钮，选择要更新的内容：WorldTracer、Rush、Shipping、Email 等。
  - LBS：点 Delivery Information 上的 Edit，可以改取件方式（寄送或机场自取）和地址。
  - LBS：Rush Bag 打开就是案件列表。点 New 新建案件，表格在单独的页面，Update 也一样。
  - LBS：点左上角的 LAKE，回到 Open Case，所有案件收起。
  - Flight Control 换了新样子，还没完成的按钮改成红色，不再是灰色。完成是蓝色带绿勾，有问题是黄色。
  - Schedule：Live、History、Req、Rules、View、Edit 移到最上面横着一排，下面写了名字，班表占满整个宽度。
  - Briefing：左侧的图标移到航班卡片上面横着一排，每个下面写了名字，内容占满整个宽度。只显示前三个，点 More（九宫格）展开其余的，再点 More 或下面的箭头收起。排班名单放进 Duty 里：点 Team Assignment 上面的 Team 打开。
  - LBS：左侧的图标也移到最上面一排，下面写了名字：Open、Rush、Shipment、Close。点 More（九宫格）展开 Add Bag、Miss Bag、Email、Chart。打开案件时也一直在。

#### 1.0.2
- English:
  - Baggage is now only for adding bags: choose Inbound, Outbound, No Tag or Rush Bag in the row at the top and fill in the form. If the bag is already there, the app opens its case in LBS. Search, updates and exchanges are in LBS. The Submit button is no longer hidden behind the tab bar.
  - Bags saved in Baggage as Outbound rush now also appear in LBS Rush Bag and are sent to Discord.
  - 240, CBS Form and Miss FLT are now together under FORM on the Flights page: tap FORM, then choose the form.
  - LBS, Briefing and Schedule: there is now a space between the menu bar at the top and the page below it.
  - Report: the reports are now a row of icons at the top, so the page has the whole width.
  - New NOTES button on the Flights page: the shared notes of MUFC Desktop, by section and page, with search over all notes and pictures you can enlarge. Administrators can add, reorder and delete sections, edit pages, colour text and add photos; changes also appear in MUFC Desktop. A section can be shown to administrators only.
  - Read & Sign is now called Memo.
  - Notifications: every day at 10:00 AM, today's Gate Bag, Spotter and Jet-Bridge staff of the departure briefing are told which position they have.
  - What's New: after an update the app shows once, with pictures, what the version added. Open it again from the menu of your photo.
  - New BROADCAST button on the Flights page: the announcements for Departure and Arrival, each language on its own card in large text. Administrators can add and edit them, box by box, and create, reorder and delete the categories.
  - Tapping your photo opens the same menu on every page, Baggage and Report included.
- 中文：
  - Baggage 现在只做添加：在最上面一排选 Inbound、Outbound、No Tag 或 Rush Bag，直接填表格。填的时候如果这件行李已经有了，会自动打开它在 LBS 里的案件。查询、更新和换行李都在 LBS 里做。提交按钮不会再被底部栏挡住。
  - 在 Baggage 里存成 Outbound rush 的行李，现在也会出现在 LBS 的 Rush Bag，并发到 Discord。
  - Flights 页面的 240、CBS Form、Miss FLT 合并成一个 FORM 按钮，点进去再选要填的表格。
  - LBS、Briefing、Schedule：顶部菜单栏和下面的内容之间加了间距。
  - Report：六种报表的图标改到最上面一排，内容用满整个宽度。
  - Flights 页面新增 NOTES 按钮：和电脑客户端同一份笔记，左边选分区、右边选页面，可以搜索全部笔记，图片可以放大。管理员可以在手机上添加、排序、删除分区，编辑页面，给文字加颜色，加照片；改完客户端也会更新。分区可以设成只有管理员能看到。
  - Read & Sign 改名为 Memo。
  - 新增通知：每天早上 10 点，提醒当天出发航班的 Gate Bag、Spotter 和 Jet-Bridge 自己是什么岗位。
  - 新增 What's New：更新后第一次打开 app 会用图片和文字介绍新功能，头像菜单里可以再看一遍。
  - Flights 页面新增 BROADCAST 按钮：Departure 和 Arrival 的广播词，每种语言一张卡片，字体放大方便照着读。管理员可以一个框一个框地添加和编辑，也可以创建、排序、删除分类。
  - 每个页面点头像弹出的都是同一个菜单（Baggage 和 Report 也一样了）。

### 下一步
- **首页（1.1.0，用户给的「A 版 Indigo Sapphire Glass」图和素材包）**：`NativeFlightsView`（App.swift），图片是 `Assets.xcassets/Home*`。
  - 两班以上时最上面显示航班号，点或左右滑切换；选中的航班也是 SCAN 用的航班。只有一班时不显示切换和圆点。FC Dashboard 打开选中航班的 Flight Control，没有航班时变灰。
  - 卡片在高的手机上会变高（总高 288 到 410），填掉航班和卡片之间的空白（用户说「这里空太多了」）；两班航班加任务时仍然不用滚动。
  - Arrival Time / Gate Time 不在用户的图里，有任务时才显示在日期下面。
  - 底部栏（`MUFCTabBar`）在深色页面是同样的深靛蓝玻璃；在白色页面（Briefing、Schedule、LBS 等，`NativePage.isLight`）用以前的白色玻璃，因为用户说这些页面色调偏白；图标还是 app 原来的，不要换成素材包里的线条图标（用户以前说很奇怪）。Form 页用同一张背景和卡片。
  - 1.1.2 用户要求的位置：FC Dashboard 下面是 Bag Room 和 Auth，最下面一排是 Notes、Report、Form（Broadcast 合并到 Notes，首页不再有它的按钮）。Bag Room 打开 BCU（`NativeBCU.swift`，`/app-bcu.html`，还没在真机上试过；服务器 `bcu.js` 每天 7:00、14:00、21:00（洛杉矶时间）读 LAXOPS 的 BCU 邮件，页面上点刷新会再读一次，识别 PDF 里的表格，打勾和数量存在服务器上）。Auth 打开 AUTH 页（见下面的 **AUTH**）；Bag Room 的图标抠自用户给的图。Form 页和首页用同一种卡片（`HomeCard`），一行三个，没有小字：240、Baggage、CBS Form、Miss FLT、DENIED。新图标的 SVG 在 `mobile/resources/form-icons`。
- **Report（1.1.2 用户要求，和 LBS 一样的风格色调）**：浅蓝背景、白色卡片，用 LBS 的 `LBSTicket`、`LBSCardHead`、`LBSPanel` 和 `LBSStyle`，图标用原来的彩色小方块（用户要求，`ChannelIcon`），标题和卡片上也是，日历和 AUTH 共用 `NativeDateRange.swift`。
- **Baggage（1.1.2，用户要求）**：和 240、DENIED 一样的白色表格（返回 Form 的链接、白卡片、深蓝 Submit），不要改回深色。
- **行李条扫描（1.1.2，用户要求）**：`NativeLabelScan.swift`，和 BCU 共用一个相机页。行李条是 10 位数字：第 1 位不用，2-4 位是航司代码，后 6 位是号码（3781123456 = MU123456）。航司代码表里没有的不猜，提示用户手动输入。代码表在 app 和 `index.js`（`CBS_BAG_TAG_AIRLINES`）各有一份，要一起改（有测试核对）。`LBSTextInput(scans: true)` 会在框里加扫描图标；还没在真机上试过。
- **Notes、Broadcast（1.1.0，用户说这四个里面的风格没变）**：和首页同一张靛蓝背景（`IndigoBackdrop`，压暗以便看清字）、同一种玻璃卡片（`HomeGlass`），主按钮是登录页的冰蓝色（`IndigoButtonGlass`）。
- **LBS 案件的照片和进度条（1.1.0，用户要求）**：
  - 照片（`LBSRecordsCard`、`LBSPhotoCase`，服务器 `cbsCasePhotos.js`）：`/cbs-case-photos` 读、加、删，图片在服务器的 `data/cbs-photos`，清单在 `cbs.db` 的 `cbs_case_photos` 表，不写进案件本身，所以网页和客户端现在看不到。每个案件最多 20 张；app 先压到 680 KB 以下，因为 nginx 对这个地址只收 1 MB。审核账号看不到照片。**先部署服务器，再发 app。**
  - 案件页（用户选定的样子）：一次只打开一个案件。左侧是进度条（用户 2026-12-27 从右边改过来的；`LBSProgressBar`，圆点用线连起来，不要九宫格），向右滑或点开 `LBSProgressPanel`，向左滑或点 × 关闭（用户 2026-12-28 要求），里面有 Progress 和 Email 两个标签。圆点下面是蓝色的 Comments 按钮（只有用户给的聊天气泡矢量图 `CaseChat`，不要文字、小字和未读数字）和四宫格图标的 Update 按钮（也没有文字），底部一直显示导航栏（用户 2026-12-28 要求，以前这两个按钮在底部、代替导航栏）。圆点按剩下的高度收紧（`sideRoom`），小屏幕上按钮也不会被导航栏挡住。点四宫格时 `LBSCaseBar` 从底部升起，这时和在聊天页里才不显示导航栏（`pageHidesTabs`）。
  - 案件里卡片的顺序（用户选定）：Delivery Information、Passenger information、Baggage information，Records 在最下面。
  - 修改 Delivery Information（用户要求，客户端也有）：`LBSDeliverySheet`，选项和 PIR 表格一样，发 `POST /cbs-cases/:row/update`，`type: "delivery"`。DPR 案件没有这一项。**先部署服务器，再发 app。**
  - 聊天页 `LBSChatPage`：盖在 LBS 页面上，不用 fullScreenCover（App Lock 盖不住 cover，alert 也弹不出来）。聊天里发的图片只在聊天里，Records 的图片只从 Records 上传（用户要求），用 `cbs_case_photos` 的 `place`（`chat` 或 `record`）区分。图片先显示再上传（`LBSPhotoDraft`），失败的留着，点一下可以重发或去掉。+ 里只有一组图标：Album、Camera 在最前面，后面是全部更新选项（用户不要 Location、Others、Pick up at LAX，也不要 Update 标题）。
  - Rush Bag 的新建和 Update 都在 `LBSRushSheet`，列表页不放表格。
- **App 里的图文 What's New（1.0.2，用户要求）**：`WhatsNew.swift`。每个版本更新后第一次打开时显示一次（在更新提示和通知询问之前），头像菜单的 What's New 可以再看；手机是中文就显示中文，其他语言显示英文。
- **Read & Sign 改名为 Memo（1.0.2，用户要求）**：app、网页、邮件和推送上的文字都改了；网址 `/read-sign`、接口和代码里的名字不变。本文下面写的 Read & Sign 就是 Memo。
- **Notes（1.0.2，用户要求 Discord 风格，可以添加和编辑）**：`NativeNotes.swift`，app 里的路径是 `/app-notes.html`（网站的 `/notes` 仍然不在 app 里）。和 Desktop 共用服务器的 `/notes-book`（`notesBook.js`）：
  - 所有在批准设备上登录的员工能看，只有 `serverOwners.js` 里的账号能改（服务器返回 `canEdit`）。
  - app 用 `GET /notes-book?view=app` 读（不含图片数据，每页带 `tag`），图片用 `/notes-book/image/:id` 单独读；保存时用 `POST /notes-book {change}` 只发一个改动。别人改过同一页时服务器返回 409，编辑框里的文字会保留。**先部署服务器，再发 app。**
  - Broadcast 是同一个页面的另一本（`NotesBook.broadcast`，在 Notes 顶部的 Notes / Broadcast 切换，1.1.2 用户要求合并；记住上次用的那一本；服务器 `/notes-broadcast`，数据在 `data/broadcast-book.json`）：分区固定是 Departure 和 Arrival；标题写成 `【BOARDING】名字` 会按前缀分组；正文里单独一行 ➖➖➖ 或 --- 把不同语言分成几张卡片。广播词内容不放进 git。
  - Broadcast 分类（用户要求可以创建、排序、删除；新建时选分类，只打标题）：分类名还是存在标题前缀 `【BOARDING】` 里，旧版 app 照常能读；分区的 `groups` 只记顺序和空的分类（`addGroup`、`renameGroup`、`deleteGroup`、`orderGroups`）。删除分类不删广播词，它们归到最后的 OTHER。`NotesPage.split` 和服务器的 `splitTitle` 是同一套规则，改的时候两边一起改。
  - Broadcast 编辑页是一个个框（用户不要用横线分段）：打开时按 ➖➖➖ 或 --- 拆成框，保存时用 ➖➖➖➖➖ 接回去，空的框不保存。
  - 分区可以设成只给管理员看（`private`，分区菜单里的锁）：其他账号读不到它的名字、内容和图片；Desktop 不认识这个设置，它保存时服务器会保留。
  - 分区排序和删除（用户要求，只有 `serverOwners.js` 的账号）：侧栏最下面的 Edit 或分区菜单打开 `NotesArranger`。`orderSections` 发全部分区 id；`deleteSection` 带 `pages`（确认时看到的页数），对不上就拒绝。删掉的有内容的分区会另存成 `data/notes-book.json.deleted-<时间>.json`，要恢复时手动加回去。
  - 打开一页时只有最上面一个返回键（回列表；在列表里才回 Flights），不要再放第二个（用户说容易误点）。
  - `NotesMark.rebase` 和 `notesFormat.js` 的 `rebase` 是同一套规则，改的时候两边一起改。
- **Baggage（1.0.2，用户要求只做添加）**：最上面一排 `ChannelRow` 是 Inbound 和 No Tag（1.1.2 用户要求把 Outbound 和 Departure Rush Bag 搬到 Bag Room，叫 Unload Bag 和 Add Rush，LBS 风格，`NativeBagRoomForms.swift`；不要加回来），一打开就是 Inbound 的表格。没有查询页、行李记录页、Update 和 Exchange，这些都在 LBS 里，不要加回来（用户说多余）。标签号填满 8 位就查 `GET /test-baggage/:tag`，提交前再查一次；已经有的不存，直接打开 `/cbs.html?bag=标签`，由 `LBSModel.openBag` 找到案件（先开着的，再 Rush Bag，再已关闭的）。Outbound 一次填几件时，其他标签留到下次打开 Bag Room。Add Rush 不跳转，因为这种行李通常已经有了，由服务器更新案件。提交按钮是卡片里的最后一项（`submitButton`）；页面底部留 `tabBar + 20` 的空位，不要做成悬浮在底部栏上面的按钮（用户说很奇怪）。
  - `POST /test-baggage` 存 Outbound rush 时，服务器会自动建 LBS Rush Bag 案件并发 Discord（`linkOutboundRushBag`，网页、LBS Add Baggage 和旧版 app 也一样）；已有的案件不会被改。行程只有这班航班，目的地不是三个字母时写 PVG。
- **Briefing、Schedule、LBS、Report、Baggage 的图标横排在上面**：共用 `ChannelRow`（`NativeChannelRail.swift`），图标下面写简称，超过 7 个时图标小一号。没有左侧栏，也不能左右滑切换（用户 2026-12-27 要求去掉左侧栏）。
  - Briefing：一排在日期和 Arrival / Departure 下面、航班卡片上面。Flight、Duty、Time（出港是 Lead，即 Gate Lead）、资料弹窗、Default / Express。只显示前三个和九宫格（More），点九宫格展开其余的，再点九宫格或下面朝上的箭头收起（`ChannelRow(first: 3)`，用户 2026-12-28 要求）。Team 不在这一排，在 Duty 里 Team Assignment 上面的横条（`BriefingTeamBar`，人数、头像和右边的箭头，用户 2026-12-28 要求），点开就是底部的 Today's Team。打开名单或在 Duty 里输入人名时这一排收起，做完再出现。
  - Schedule：六个图标在最上面，下面是一排快捷按钮。
  - Report（1.0.2 用户要求改成上面一排）：不用侧栏，报表的图标横排在顶部栏下面（`ChannelRow`）：Details、VIP、INAD、Sales、Reissue，没有四格按钮；Auth 和 DENIED 移到 AUTH 页（1.1.2 用户要求）；打开时先显示 Details。App 里没有 Download CSV（1.1.2 用户去掉）。旅客一行一张卡片（`ReportCard`）：名字、BN、日期，点开才有航班、日期、行李、MSG 和备注；Reissue 的记录没有 BN 和座位，所以那里显示日期，没有返回箭头（用户去掉了；点 MUFC 或底部栏回 Flights），页面用满宽度。标题下面不放说明文字（用户划掉了）。
  - LBS：图标是图片（`Channel.art`），名字是用户给的。上面显示 Open、Rush、Shipment、Close 和九宫格，Add Bag、Miss Bag、Email、Chart 在九宫格里（`LBSChannel.all`、`shown`，用户 2026-12-28 要求），开合和 Briefing 一样。收起时如果当前页在九宫格里，水滴在九宫格上。打开案件时这一排也在；再点一次当前的图标会收起打开的案件。
- **FedEx 账单和 Schedule 日期（2026-12-24 用户要求，还没在真机上试过）**：
  - LBS Shipment：FedEx 不再有 BDO。电脑上展开一条 FedEx 寄送，在「FedEx Invoice」框里填或改 Invoice # 和 Price（美元），已关闭的案件也能改；列表的 Shipment Details 显示 Invoice #，多一列 Price。App 只显示：卡片上方是日期（不带时间、不写寄送方式）和 Invoice #，原来 AHL 的位置是价格（没填显示「—」）。ADC / MBI 卡片上方也只有日期和 BDO。
  - 保存走 `POST /cbs-cases/:row/update`，`type: shipping_invoice`（`updateCbsShippingInvoice`）：只改 Shipping 事件里的 Invoice Number / Price，不发旅客邮件，不改寄送日期和案件状态。旧记录里的 BDO（如 0000）还存着，只是不显示。
  - `public/public/cbs.html`、`mobile/pages/cbs.html` 和 Desktop 热更新 `scripts/desktop-3.0.0/hotfix/cbs-fedex-invoice.cjs` 三处内容相同，改的时候要一起改（`test/cbsFedexInvoice.test.js` 会检查）。
  - Schedule（原生）：Coverage 标题下面、Management 上面再显示一行日期（`coverHead`）；每个周四和周五之间有一条红线，周五到周四是一个 period（`periodLines`）。
- **SCAN 底部条和原生 Flight Control（2026-12-21，用户要求，PR 2073 已合并，TestFlight 构建 177，还没在真机上试过）**：
  - 底部条（`MUFCTabBar`，App.swift）：玻璃条、图标和颜色用 app 原来的（2026-12-22 用户说 SVG 那套线条图标很奇怪，已换回；**不要**再改图标）。条的上沿在 SCAN 两侧有弧度地升起来包住圆钮（`TabBarOutline`，用户要求）。Flights / Briefing / 中间凸起的 SCAN / Schedule / LBS，Read & Sign 去掉了。看不到 Schedule 的账号右半边只有 LBS，SCAN 仍在正中。SCAN 打开原生登机扫描；还没选航班时，今天只有一班就直接用，有几班先问，没有就去 Flights（`WebNavigator.openScan`）。
  - 头像菜单（`AccountMenu`）：Read & Sign 在 Notifications 上面。iOS 16.4 起是 app 自己画的列表（popover），每一项都是一行；更旧的系统仍用系统菜单。
  - Flights 卡片的 Enter Boarding 改成 Flight Control Dashboard，选中航班并打开原生 Flight Control（`/index.html`，`NativeDashboard.swift`；`index` 已从 `AppScope.excludedNames` 拿掉）。
  - Flight Control：样式照用户 2026-12-27 给的 Cloudlight 图和素材包（1.1.0），方块的玻璃由 app 按素材包卡片的颜色画（`DashCardGlass`：蓝是完成，黄是有问题，红是没完成），完成和提醒的图标是素材包的 PNG，方块上的图标还是系统图标（素材包的是描摹版，形状一样但边缘不平）。背景图是 `Assets.xcassets/DashboardBackground`。整页是首页的靛蓝色调（用户说原来的青色「色调不对」）：背景图和 `DashboardGlassHeader` 按首页背景图的明暗配色重新上色，方块、弹窗的颜色在 `DashGlass` / `DashStyle`。**不要**那张图的底部条和 Telex Checklist（用户说没有这个 checklist）。有没确认的告警时，标题行右边出现红色警告徽章。20 个方块固定显示，5 行 × 4 列，顺序照用户的表格（`dashboard-core.js` 的 `TILE_ORDER`，2026-12-21 用户要求），所有航班都一样，没有数据时是虚线圈；5 行都露在底部栏和 SCAN 上面（`grid`）。WCH 是轮椅人数，按旅客记录里的 WCHR/WCHS/WCHC 算（服务器的 `wchList` 一直是空的），点开看各类数量和名单。
  - 顶部：流光丝带和蓝宝石 GATE 圆，BDT / ETD 在丝带里。底图 `Assets.xcassets/DashboardGlassHeader` 由素材包的 FC-BDT-ETD-GATE-Complete-Background.svg 渲染（两端淡出、底色调淡、光点调亮，更接近效果图；SVG 的模糊滤镜 iOS 不支持，所以用 PNG），文字用实际数据，位置按 862×260 设计稿比例（`DashGlassHeader`）。警告徽章在「Flight Control」标题右边、头像左边，只显示图标和数量；底图和图标是素材包的 `DashboardWarningBadge` / `DashboardWarningIcon`，数字由 app 画。
  - 警告徽章（2026-12-22，用户「warning再往左边一点」）：和标题同一行，比原来最多往左 36 点；屏幕窄时先保证标题不缩小。
  - 审核账号（test@hm.com）的方块数字和员工一样：姓名换成固定的假名、护照号换成代号，WCHR 等服务代码不打码；NO TKT 警告按用户要求保留，所以 INF TKT 会显示异常。
  - 数据：服务器从 Google Drive 读完整 Eterm log（`etermLog.js`，见 docs/google-drive-dependencies.md）。“没数据”是虚线圈，“有问题”才是黄色。
  - 数据和网页一样：`/dashboard-snapshot`、`/search?q=SY <航班>`（30 秒一次，加 `/sy-live-stream` 实时）、`/cbs-missing-bags`、`/warning-acknowledgements`、`/cbs-scan/nbrd-bns`、`/nextday-info/send`。判断规则是 `dashboard-core.js`：从 `public/public/index.html` 原样复制的函数，在 JavaScriptCore 里算，不加载网页。**改 index.html 的这些规则时要同步**，`test/nativeDashboardCore.test.js` 会检查两边是否一致。
  - 点 NEXTDAY INFO 先看状态，再按 Send，确认后才发邮件。MISSING BAG 打开 LBS 的 Missing Bag Report。
  - 这些接口要求 iPhone 是批准过的设备；只批准了 LBS 的 iPhone 会看到服务器的提示，要管理员在那台手机上登录一次。
  - 没做：网页顶部的 Form（打印用的表格模板）和 Today Team（Briefing 里有 Today's Team）；Sales Report 在 Report 页面里。
- **TestFlight build 162（2026-12-21，main `885062b`，PR #2068）**：Briefing Today's Team 长按拖人修好了（名字行的点按手势原来在拖动手势里面，SwiftUI 让里面的点按优先）。
- **App 清理和原生化（2026-12-21，本 PR，还没在真机上试过）**：
  - 头像菜单是原生的（`AccountMenu`，NativeProfile.swift；浅色实底，不用系统透明玻璃，否则深色页面上看不清字）：Logged in as、Profile、Change Password（原生弹窗，Firebase `accounts:update`，改完自动登出，和网页一样）、Notifications（打开 iPhone 设置 → MUFC）、Log Out（确认后 `WebNavigator.signOut()`：关掉这台 iPhone 的通知、Firebase 登出、回登录页，在一个站点地址的小页面里做）。Flights、LBS、Briefing、Schedule、Read & Sign、Profile 的头像和 Baggage、Report 的账号菜单都用它。
  - 更新提示（`AppUpdate.swift`）：打开 App 时用 Apple 的公开接口查 App Store 上的版本号，比手机上的新就提示，点「去更新」打开 App Store；点「以后再说」一天后再提示。只比较版本号，不看 build，所以每次上架都要用更高的版本号。
  - Briefing：Express 是原生的（`BriefingExpressDialog`：名单增删改存、Print preview 海报 PDF、Email 预览和发送，接口同 arrival-express.js）；Checklist 按钮去掉了。
  - Briefing：不能编辑的员工也看原生的 Flight / Duty / Time 页面（只读，Time 和 Notes 能填），不再显示服务器给的 HALLMARK 员工表（`employeeView` 恒为 false）。
  - Read & Sign：「＋ New Read & Sign」是原生的（`ReadSignComposeSheet`：收件范围、标题、Memo #、截止时间、正文、最多 5 个附件 10 MB、先预览再发布，POST /read-sign-api）。
- LBS：Logout 去掉了（侧栏本来已经没有这个按钮，删了没用的 `openWeb`）。
  - 还会打开网页版的：Read & Sign 的 Print / Save PDF（保持现状）。铃铛是原生通知列表（NotificationBell，不含只在网页版处理的 HR 表单申请）。Schedule 有每天各岗位人数统计表（SchedCoverage，只给能编辑班表的 Supervisor / Business Manager）和保存当月班表为图片（Photo）。Schedule 经理的 Add/Edit 已是原生弹窗：点班次、日期、姓名或 Add/Edit 按钮；调整姓名顺序和多格复制粘贴只在电脑网页版。
- **编辑权限（服务器 `has/public/employee-permissions.js`）**：Briefing 编辑只给 Business Manager、Supervisor、Lead；Schedule 编辑只给 Business Manager、Supervisor（用户 2026-12-21 要求）。管理员在权限页给个人单独开或关的设置仍然优先。
- **TestFlight build 170（2026-12-21，main `b058580`，PR #2070）**：MUFC 登录页换成新设计（用户给的背景图 `LoginBackground` 和 MUFC 弧线 `LoginSwoosh`），打开 App 和登出后都显示，加上 build 166 的全部内容。还没在真机上试过。
- TestFlight build 166（2026-12-21，main `6628969`，PR #2069）：原生头像菜单（Profile / 改密码 / 通知 / 登出）、Briefing Express 原生、去掉 Checklist、新建 Read & Sign 原生、17 个非原生页面从 App 里去掉、员工看到同一个原生 Briefing（只读）。还没在真机上试过。
- TestFlight build 162（2026-12-21，main `885062b`，PR #2068）：Today's Team 长按拖人修复。
- **TestFlight build 159（2026-12-21，main `cf44b8e2`，PR #2065、#2066）**：Schedule 打开更快、锁屏 30 秒规则、Flights 和 LBS 右上角头像，加上 build 152 的全部内容。还没在真机上试过。
- TestFlight build 157（main，PR #2065）：只有 Schedule 速度和锁屏规则。
- TestFlight build 152（2026-12-21，main `c35c2f4b`，PR #2063）：Face ID 锁屏改成 Lake Horizon 样式，加上 build 149 的全部内容。还没在真机上试过。
- TestFlight build 149（2026-12-21，main `54e2b095`，PR #2061）：原生登录页和 Profile、Schedule 点格子直接选班次字母、Briefing 三个弹窗玻璃风格，加上 build 142 及之前的全部内容。都还没在真机上试过。
- TestFlight build 142（2026-12-21，main `d542d6a8`，PR #2053）：原生 PIR 表单（AHL 和 DPR）、Schedule 标题跟着滑到的月份变、日期表头每月不同底色。
- TestFlight build 136（2026-12-21，main `2531f6e0`）：Briefing 玻璃按钮、Report 表格不折行、LBS 侧栏图标。
- TestFlight build 134（2026-12-21，main `c26ecc28`）：原生 BOX。
- TestFlight build 132（2026-12-21，main `31a6fc0a`，PR #2046 和 #2049）：Schedule 的修复（下面「build 122 之后」那些）、Come Late / Call Off 新表单、LBS 全部分区原生（只剩 Logout 打开网页版）。这些只通过了云端编译，没有在真机上运行过；先在真机上试 Schedule（只有 lake@mu.com）、Briefing、LBS 和 Flights 的两个新按钮，有问题先修这些。
- TestFlight build 122（2026-12-20，main `04f4f4da`）：Schedule、Briefing、LBS 第一版原生。
- 没做：下面「其他还不是原生的页面」。
- 发版：`gh workflow run ios-app.yml --ref main -f version=1.1.4 -f upload=true`（构建号自动加 1）。
- 网站（`has/public`）的 Schedule 改动已经部署。

### build 159（2026-12-21，main `cf44b8e2`，PR #2065、#2066）
- Schedule 打开慢的原因：服务器很快（Google 表同步是关的，数据约 200 KB），慢在 app 一次画出从本周期到排班最远月份（约 238 天）× 所有人的全部格子，而且每格都在整个列表里逐个找日期。现在表格按列懒加载（`LazyHStack`，只画屏幕附近的几天），找日期用字典（`SchedData.dayIndex`）。
- Schedule 缓存：上次的当前周期数据按登录账号存在手机 Caches（`schedule-<uid>.json`，加密），打开先显示，再从服务器更新；看历史月份和 Employee view 不用缓存。
- 锁屏（`AppLock`）：离开 30 秒以内回来什么都不显示（切换 app 的预览里能看到内容，这是用户要的）；超过 30 秒或冷启动才盖上锁屏页并要求 Face ID。锁屏页出现时不淡入，解锁后淡出。
- Flights 和 LBS 右上角加了圆形头像（`AccountAvatarButton`，NativeProfile.swift，位置同 Schedule：60 pt 高的行、离右边 14 pt），点了打开原生 Profile；头像来自 `/profile-api`（`AccountAvatarStore`，5 分钟内不重取，Profile 保存后刷新）。LBS 顶部去掉了 Form 和 Logout 两个图标。

### build 152（2026-12-21，main `c35c2f4b`，PR #2063）
- Face ID 锁屏（`AppLockView`，App.swift）照用户 2026-12-27 给的「Sapphire Security」图：云层背景 `LockBackground` 和护盾 `LockShield` 是素材包里的 PNG，MUFC、Internal Access Only 和按钮由 app 画，位置按 899×1750 设计稿比例。锁着时状态栏文字总是白色。

### build 149（2026-12-21，main `54e2b095`，PR #2061）
- 登录页（`login.html` MUFC 和 `has-login.html` HAS）是原生的（`NativeLogin.swift`）：MUFC 登录页照用户 2026-12-27 给的靛蓝云海图（和首页同色；背景图 `LoginBackground` 和图标来自用户给的 Indigo 素材包，玻璃底板 `LoginField` / `LoginButton` 直接从效果图里取出并去掉文字，因为素材包的底板亮度和效果图不一样，logo 弧线按效果图的颜色渲染，Flight Control 也用这张 `LoginLogo`），文字由 app 画，尺寸按 899×1750 设计稿比例，网页 login.html 还是旧的卡片样式）；HAS 外观照网页；登录仍在后面的网页里完成（填网页的输入框再提交），所以网页的登录状态和 Face ID 提示照旧。网页上的 Face ID 按钮去掉了，改成原生按钮。
- Profile（`/profile`）是原生的（`NativeProfile.swift`）：头像卡片（地球背景、相机按钮）、Edit Profile 只留全名（只读）和昵称，可换照片（移动和缩放裁成 512 px JPEG）、删照片。GET/POST `/profile-api`。网页版的编辑框也去掉了 Station、Account、PBB、MSC 几栏（已部署）。
- Schedule：经理点别人的格子直接弹出班次字母选择格（和网页一样：除 EK/TK 外所有班次、红色 C/X/A、不排班「—」），点了就保存（POST `/staff-schedule-api`，清空用 `/paste`）；不再有「Edit duty」去网页版。标题跟着月份变的读法改得更稳（滚动位置直接读，不只靠 preference）。
- 网页 Schedule：选中格子后小组标题行不再变高（选区紫色条是小组标题里的 span，被标题 span 的 sticky/min-height 规则套中；`schedule-grid-layout.css`，已部署）。
- Briefing：Membership / Important Info / Price 打开后是 Schedule 的玻璃弹窗（`briefingGlass` 环境值）；其他弹窗不变。

### build 142（2026-12-21，main `d542d6a8`，PR #2053）
- PIR 表单（`/pir-form.html`，从 CBS Form 的 Delayed / Lost、Damaged 卡片打开）是原生的了（`NativePIRForm.swift`）：六步和网页一样（行李牌和照片、旅客、行李 IATA 识别、配送或破损、补充、附件和签名），提交 POST /cbs-cases 的内容和网页一样。照片压到最长边 1000、JPEG 0.6。测试时没有提交过。
- DPR 的 3D 破损标记：原生页里放一个小网页框，打开新的 `public/public/pir-damage.html`（只有网页上的同一个 3D 模型和标记工具）；每件行李的标记留在网页框里，按「下一步」时读出六面图（`pirDamage.collect`）。
- Schedule（原生）：标题按屏幕最左边那一天的月份显示，滑到 1 月就变 January。日期表头按月份上不同底色（`schedMonthTint`）；手机网页版同样的颜色（`schedule-glass.css`，已部署），电脑网页不变。
- 服务器（不是 app）：LBS 的 PNR / TKT Record 自动导入恢复（PR #2054），从 Google Drive record 文件夹读；线上服务器已原地改好（备份 `*.bak-20261221-pnrsync`）。

### build 136（2026-12-21，main `2531f6e0`，PR #2051）
- Briefing（原生和手机网页）：Membership / Important Info / Price 三个按钮改成 Schedule 的玻璃胶囊样子（`schedGlass`）；Arrival 只留 Contact Info（Instructions、Lost and Found 去掉；电脑网页不变）。
- Report（Sales Details、PSM/MSG 等表格）：Arial 字不再跟着 iPhone 的「字体大小」设置变大（`Font.custom(_:fixedSize:)`，所有原生页面都改了），表格的列宽和字一致，日期、EMD、金额、BN 不再折成两行。
- Sales Details 的 Flight 显示 Not recorded：数据源（Google 表「销售日报明细表」）没有航班号，只有 ROUTING，服务器存的每一行都没有 flightNo；不是 app 的问题。
- LBS 侧栏：图标用缓存（`SchedImages`），侧栏整个一起滑出来，图标不再等侧栏到位后才出现。

### build 134（2026-12-21，main `c26ecc28`，PR #2050）
- BOX（Boarding Pass Box，`/box.html`）是原生的了（`NativeBox.swift`）：深色页面照 `public/public/box.css`，总数卡片、20 个 BN 一格的四列方格（INFANT 在左下，缺号红框，点一下变绿 = 已核对）、ADD DELETE / Restore Number、Boarding Pass Details、SY / BND 数字。接口和网页一样：GET /boarding-box（Refresh 和下拉 = refresh=1）、POST /boarding-box/confirm、POST /boarding-box/number、/boarding-box/live-stream 实时更新（断开时每 15 秒重新读）。登机扫描页的 BOX 按钮直接打开原生页。

### build 122 之后（都在 build 132 里）
- Schedule（原生）：名字和日期之间的空白去掉了（名字列顶部的 `Color.clear` 没设宽度，把整列撑宽）；Today 字在蓝框上方；app 从后台回来后图标不再消失（`SchedImages` 缓存被系统清空后不会重新下载）；日期只显示一次，点开是日历（`SchedDateField`）；Come Late 和 Call Off / Sick 的表单和网站一样（时间大字、滑杆、金色 / 粉色按钮）。
- 网站的 Come Late / Call Off 表单改成浅色框（`request-light.css`），已部署。以前的浅色样子只加在 app 的网页外壳里。

### 2026-12-20 最后做的（都在 build 122 里）
- LBS：三个数字卡片的标签都是一行（Unload Bag 改叫 Unload），数字对齐；OHL 卡片先显示行李牌号，下面是绿色 Match 标签和蓝色 Link 按钮；换过牌的大字显示新牌号，下面小字「Exchanged from 旧牌号」。网页版样式（`CapacitorView.swift`）和原生页一致。
- Flights（原生）：Arrival Time 和 Gate Time 按钮（原名 Arrival Time Record / Gate Lead Control Sheet，服务器返回的还是原名，网站和 app 自己显示短名；app 的短名在 build 122 之后）换成用户给的 SVG 底图样子（`App.swift` 的 `QuickTaskBackground`）。网站的 flights.html 也是同样的样子（`public/public/flight-briefing.js`，底图 `assets/quick-arrival.svg` / `quick-gate.svg`）。
- LBS（app 里现在的网页版）：每张 case 卡片在行李牌号右边显示 case type（`CapacitorView.swift` 的 LBS 脚本和样式）。
- 网站 Briefing：手机浏览器（820 宽以下）是 app 的样子，顶部菜单行收进侧栏（☰ 或左半边右滑）。电脑上保持网站原来的排版，但颜色、卡片、按钮、字体用 app 的（`html.mufc-briefing-desk` 规则，是 app 规则里只管外观的部分）。代码在 `has/public/briefing-app.css` / `briefing-app.js`。

### 设计规则
- 原生页面照网页版手机尺寸的 CSS 做（加上 `CapacitorView.swift` 里 `AppStyle` 对这个页面的覆盖）：颜色、字号、圆角、间距直接取网页样式，不加网页没有的东西。
- 原生页面自己取数据（`NativeBridge.swift` 的 `NativeAPI.request`：Bearer token + X-Workspace-Account + 设备签名），接口和请求内容和网页版一样，不在后台加载网页。
- **例外：Schedule 用玻璃设计**（用户给的设计图，代替「和网页一样」的规则；Briefing 和 LBS 仍照网页版）。app 在 `NativeSchedule.swift` 的 `SchedStyle` / `schedGlass`，手机网页（600 宽以下）在 `has/public/schedule-glass.css`（没有顶部菜单行，左半边右滑打开侧栏：`schedule-glass.js`），两边要同步；电脑网页（601 宽以上）保留原布局，2026-12-21 起也用同样的配色、玻璃卡片、浅色班次块，彩带改成表头里的小标签（同一个文件的 `min-width:601px` 部分）。每个人的工号在头像和名字上方；月份标题和申请图标 / Rules / History 在同一行（经理按钮多，分两行）；排班表左右滑动，姓名列固定。改班、改日期、通知和账号菜单会切到网页版。
- Schedule 最上面一排快捷按钮占满整个宽度，最后一个是 Shift Change（2026-12-31 用户要求，网页和 app 一样）：Give Away 让当天休息的同事代班，Swap Shifts 两个人互换；员工提交后对方接受、主管批准才改班表，主管点 Confirm 马上改。App 在 `NativeShiftChange.swift`，网页在 `schedule-shift-change.js`，规则见 `docs/schedule-requests.md`。以前的 Trade Shift 在 2026-12-28 按用户要求删除，旧申请还能在 Requests 的历史里看到，不要恢复。Live / History / Req / Rules / View / Edit 横着一排，在快捷按钮上面、顶部栏下面（`ChannelRow`，2026-12-27 用户要求，和 Report 一样），没有左侧菜单，也没有左右滑动切换。
- Schedule：快捷按钮上面不再写 Quick Access。Req History、Employee View、Rules、History、Add/Edit 都在最上面一排（`ChannelRow`）；标题行只留请求状态图标和 Undo。
- 原生页面不再能切到网页版（用户 2026-12-20 要求，长按标题和出错时的 Web version 按钮都去掉了）。只有原生还没做的功能会打开网页版（`nav.showWebVersion()`：LBS 的 Logout、经理编辑排班、Briefing 的 Checklist / Express、新建 Read & Sign、头像菜单等）；这些做成原生后再删对应的入口。
- Schedule 的 Requests → Completed 按年归档（按处理日期、洛杉矶时间）：默认显示今年，上面的年份按钮看旧年份；网页和 app 都有。服务器只返回最近 2 年处理的申请（`scheduleRequests.js` 的 `historyCutoff`）。
- Schedule 只有 lake@mu.com 能看到（服务器 `staffSchedule.js` 控制）。

### 发版（TestFlight，不需要 Mac）
- 发版前在 `WhatsNew.swift` 的 `releases` 加上新版本号的几页（中英文和图片）；没有这个版本号的内容，app 里就不会显示。图片放 `Assets.xcassets/WhatsNew*`，只能用示例内容的截图（仓库是公开的，所有员工也会看到）。
- 发版前先看上面的「What's New」，上传后把中英文说明发给用户。
- GitHub → Actions →「iOS app (MUFC)」→ Run workflow，选 main（或分支），填版本号 1.1.4，勾 upload。命令行：`gh workflow run ios-app.yml --ref main -f version=1.1.4 -f upload=true`。build 号自动加一。不要改 bundle id、证书、Firebase 项目名。

### 部署
- 网站：`has/public` 是源文件，`public/public/has` 是不进 git 的副本。先复制过去，再用 `diff -rq --strip-trailing-cr has/public public/public/has` 检查（只允许 `.has-generated.json` 不同）。然后 `cd public && npx -y firebase-tools@latest deploy --only hosting --project china-eastern`。改了 css/js 记得改 html 里的 `?v=` 版本号。
- 服务器（Oracle，`ubuntu@167.234.223.52`，SSH 私钥在这台电脑的 `C:\OracleSSH\MUFC\` 里）：源码在 `/home/ubuntu/DISCORD-MU-BOT`，有没提交的改动，**只能原地打补丁，不要覆盖**。改之前把文件备份到 `/tmp/<文件名>.bak-<日期>`。改完 `pm2 restart mu-bot`。测试时不要写真实数据。

## App 里现在有什么

### 导航
- **底部玻璃导航条**：Flights / Briefing / SCAN（中间凸起）/ Schedule / LBS。不在排班表里的账号看不到 Schedule。Read & Sign 在头像菜单里。
- **原生页面（SwiftUI）**：Flights、Flight Control（/index.html）、登机扫描（/scan.html）、BAB（/m-board.html）、240、Miss FLT（/contact-form.html）、CBS Form、Read & Sign（/read-sign.html）、Report（/report.html）、Baggage（/baggage.html）。样子照各自网页版的手机尺寸 CSS 做（加上 app 的样式覆盖），功能、接口、请求内容和网页版一样。打开这些页面时 app **不加载网页**（`CapacitorView.swift` 的 `AppScopePlugin` 拦下，`WebNavigator.nativePath`）；**长按页面标题**切到网页版，离开再回来又是原生。代码：`App.swift`（Flights、路由 `NativePage`）、`NativeBoarding.swift`、`Native240.swift`、`NativeMissFlight.swift`、`NativeCBSForm.swift`、`NativeReadSign.swift`、`NativeReport.swift`、`NativeBaggage.swift`。
  - **登录和取数据（`NativeBridge.swift`）**：登录还是在网站登录页。每个网站页面加载后把 Firebase 登录（uid + refresh token + 当前 workspace 账号）报给 app，refresh token 存在这台 iPhone 的钥匙串（不同步、不备份）。原生页面用它向 Firebase 换 ID token，再用 `NativeAPI.request` 直接请求 api.mufcapp.net，带同样的 Authorization / X-Workspace-Account，并用设备密钥签名（和 MUFC Desktop 一样）。退出登录或 token 失效就回登录页。新版第一次打开时 app 还没有登录，会先显示一次网页版 Flights 拿到登录。
  - **选中的航班**：Flights 的 Flight Control Dashboard 记住航班（`NativeSession`），登机扫描/BAB 的接口带 flightNo / flightDate；同时写进网页的 sessionStorage，切到网页版也知道航班。
  - Flights 卡片右上角的 SY 按钮：GET /flight-sy（`latestSy.js`，数据是 `flight_day_sections` 里今天最新的 SY；打开时每 15 秒重读）。不显示机型、机号、登机口和 BDT / SD / ED（2026-12-24 用户要求去掉）。字段沿用以前 Discord 机器人的 SY（`fbLookup.js` 的 `formatSYResponse`），RK 换行时会接起来。
  - Flights：GET /flights（每 10 秒，下拉 = refresh=1），GET /briefing-api/quick-tasks（每 20 秒），没有 Jet Bridge 图标。
  - 登机扫描：相机读登机牌 PDF417（AVFoundation 和 Vision 两个识别器同时读，谁先读到用谁；相机自动放大，登机牌拿近也能对焦），NBRD 蜂窝、Check Total Nbrd、NBRD 表单、扫描失败排队重发（存在手机里，重启 app 也在）、实时状态（/cbs-scan/live-stream）。BOX 和 Emergency 还是网页。
  - BAB：Boarding / Infant、点 BN 标记登机、Refresh、清空当前航班（要确认）。
  - 240（1.1.2 用户要求分四页）：① 扫登机牌、航班、姓名、座位、BN；② 扫护照（和 DENIED 共用 `PassportScanView`，照片不保存）、护照号、国籍、生日、有效期；③ 行程和日期、附件（相册 / 拍照 / 文件）；④ Review，看过才能 Submit。POST /transit-240，发到 Discord。护照号和生日只有 app 有，网页版没有。
  - Miss FLT：中英切换、附件，POST /contact-form-submissions（和网页一样不带登录）。CBS Form：两张卡片打开 PIR 表单（网页）。
- **侧栏菜单**：（LBS 除外：LBS 的左半边右滑打开它自己的分区菜单，不会返回上一页）Briefing、Schedule、Read & Sign 去掉了顶部菜单行，在屏幕左半边往右滑打开侧栏，往左滑关闭。
- **状态栏**：时间、电量那一条的颜色跟着页面顶部变，底部导航条下面也跟着页面底部的颜色，不再出现黑条。
- 页面不能缩放；编辑完一个框，页面会自动回到原位。

### 登录和安全
- **登录页**：你的背景图和蓝色弧线 + MUFC。**没有 Google 登录**（Google 禁止在内嵌网页登录；这样也不触发审核条款 4.8）。只用 Google 登录的同事，要先在网页上设置一个密码。
- **Face ID 登录**：第一次用邮箱密码登录成功后，App 询问是否启用。账号密码存进 iPhone 钥匙串，只有 Face ID 通过才能读取。之后登录页有「使用 Face ID 登录」按钮，每次打开 App 自动弹一次。
- **Face ID 解锁**：冷启动、或离开 App 超过 30 秒再回来，要先 Face ID（失败可用手机密码）；切到后台时内容被遮住。
- **推送通知**：登录后或打开 App 看到原生页面时，如果这台 iPhone 还没允许通知，先出说明页（`NotificationIntro`，已经登录的人也会看到）。iOS 没问过的，页面只有 Continue，点了 iOS 就询问（App 审核 5.1.1(iv) 不允许这里有 Not Now）；以前拒绝过的，可以去 iPhone 设置或点 Not Now，之后 7 天内不再出现，退出登录后下次登录会再问（头像菜单的 Notifications 行有开关，只管这台 iPhone 上的这个账号；关掉后不再询问，iOS 里拒绝过的，打开时会去 iPhone 设置；点这一行的文字：没问过就问，问过就打开设置里的通知页）。询问、向服务器登记 device token、点通知打开页面都在 `NativePushCenter.swift`，不靠网页脚本。用 Firebase Cloud Messaging + APNs，配置文件是 `ios/App/App/GoogleService-Info.plist`。

### 各功能页面
- **Briefing**：和设计稿一样的样式（Checklist / Default / Saved 一排，Membership / Important Info / Price 一排，Contact Info / Instructions / Lost and Found 一排（每个按钮左边有图标），Flight / Duty / Time 标签，深蓝航班横幅，右对齐的数值，带头像的排班行）。标签下面的 **Team** 条点开后从底部弹出 Today's Team（两列、带班次；左边缘的蓝色箭头已去掉），长按一个人拖到 assignment 上：拖的时候名单自动让开；名单开着时页面照样能滚动。Arrival 没有 Gate Lead 标签。
  - 网站上的 Briefing 在**手机浏览器**里也是同样样式（`has/public/briefing-app.css` / `briefing-app.js`），电脑上不变。**改 App 的 Briefing 样式时，记得同步这两个文件。**
- **Schedule**：标题下面的 Req History 直接打开 Requests 的 Completed；红色图标打开 Pending。Request Off 先在日历里选日期，再回答「Use CTO?」才能提交；CTC 按钮（2026-12-31 起，以前是 Come Late 和 Call Off 两个）打开一个表单，左标签页 Coming Late，右标签页 Call Off，切换时已填的原因保留。
- **Read & Sign**：没有 To sign / My history 按钮，上面 3 个统计框（待我签、我已签、我逾期）点一下就筛选下面的列表，选中的框高亮；默认显示待我签。没有 All memos 按钮。点一个 memo 就在那张卡片下面展开，一次一个；再点一次收起（手机和窄屏网页都一样，`has/public/read-sign.js` 末尾）。
- **LBS（行李管理）**：
  - 侧栏（右滑或点左边 ›）里有全部分区；顶部没有导航。
  - 案件是可折叠的票据卡片（行李图标、蓝色行李牌号），点开显示 Case Progress、Resolution、Case Activity（Comments / Emails）、History、Records。
  - 所有显示人名的地方（Updated by、Comment by、邮件记录）显示 **nickname**，没设 nickname 就显示全名（服务器 `/cbs-avatars` 提供）。
  - 长内容自动换行；History 里每一项单独一行。
- **Report**：Reissue Report、Sales Report（下载用 iPhone 的分享菜单保存或发送），日期用一个「Date range」日历选开始和结束。
- **AUTH**（1.1.2 用户要求，照 LBS 的样子）：`NativeAuthPage.swift`，首页 Auth 打开，只在 app 里有（`/app-auth.html`），左上角的箭头回首页，和 Bag Room 一样（用户要求）。只用来查看提交过的 DENIED 表单（填写在 Form 里）：用日历选一天或一段日期（用户要求，`NativeDateRange.swift`，和 Report 的日历一样，先显示这个月）、搜索，三个高按钮 Counter、Late、Gate，点一位旅客看全部资料，Record 和 Ticket 在同一个框里用左右标签切换（用户要求）；没有 `kind` 的旧表单另有一个 No type 按钮，有才显示。Review 只有站长的（用户要求）；站长自己登录时，在 Review 里可以写 Comment、点 Acknowledge，只算一次，用的是通知审核页的 `/refuse-review/:key`，由服务器决定谁能审。登录的员工都能看（用户要求），不用批准过的设备：`/refuse-list`。上面四个图标（用户要求）：DENIED、INVOL、SEAT/PDUG（原来叫 ASVC）、PSM/MSG；后三个是 Report 的 Authorization（`/auth-list`，分组用 `ReportAuthorization`），直接显示名单，没有三个按钮；写 Remark、给 DENIED 加照片、下载 Authorization PDF 也从 Report 移到这里，权限和原来一样，只有批准过的设备才显示（`/desktop-access`）。最上面四个图标是用户给的图片（`Auth…imageset`）；Counter、Late、Gate 的 SVG 在 `mobile/resources/form-icons`。
- **DENIED**（1.1.2 用户要求，拒载旅客；原来叫 Refuse，代码、地址和数据库里还是 refuse）：`NativeRefuse.swift`，在 Form 里，只在 app 里有（`/app-refuse.html`）。没有 BN 和座位（用户划掉了），拒载原因是自己写的框；分四步（用户要求）：航班日期和旅客资料、Record 文字、票面文字、原因（第四页分三类，用户要求：Counter 和 Gate 写拒载原因；Late 填到柜台的时间 `counterTime`（机票信息就是第三页的票面文字，用户划掉了单独的框）；都不预选，存在 `kind`；旧版 app 没有 `kind`，只有原因），Record 和票面只能拍照、不能从相册选（用户划掉了），两种文字都必须有（用户要求只存文字、不存照片：`ScreenText` 在手机上用 Vision 识别屏幕照片，按位置排回原来的行和列，员工核对修改后才提交；卡号只留前四位和后四位，手机和服务器各遮一次，规则在 `hideCards`，两边要一起改），没有票号框；登录的员工都能填；记录在 AUTH 页的 DENIED 里（1.1.2 起不在 Report）。护照扫描用 Vision 读照片页最下面两行（MRZ），校验位对、连续两次一样才填，不保存也不上传护照图。服务器是 `refuseReports.js`（记录在 reports.db，照片在 `data/refuse-photos/`；只有原因下面的附件存照片，填表时最多 4 张（可以不加），记录里可以再加，一共最多 10 张，每张最多 20 MB；正式服务器的 Nginx 要给 `/refuse-submissions` 和 `/refuse-report/photos` 设 `client_max_body_size 170m`，默认 1 MB 会返回 413），app 发布前要先部署服务器。
- **Case**（用户要求，今天发生的特殊事情）：`NativeCase.swift`，在 Form 里，只在 app 里有（`/app-case.html`）。分两步：写内容（必填）、Record（可以不填，拍照后只存文字，和 DENIED 一样用 `ScreenText`；下面可以加附件，用户要求：相册照片或 PDF，最多 6 个、每个 10 MB，原样保存在 `case-files`，Nginx 的 `/case-submissions` 要 `client_max_body_size 90m`，评论照片的 `/case-report/comments` 要 `client_max_body_size 20m`），然后提交。没有航班和日期，日期由服务器按洛杉矶时间记。登录的员工都能填（`/case-submissions`）。记录在 Report 的 More 里的 Case（`/case-report`，`caseReports.js`），没有航班筛选。点开一个 Case 有 Comments（用户要求，和 LBS 的聊天一样，所有员工都能写，也能发图片；`NativeCaseChat.swift`，打开时每 4 秒更新一次；只能删自己的）。Report 上面一排前四个图标后面是 More，和 Briefing 一样（`ChannelRow` 的 `first: 4`）。
- **Request**（用户要求，现在只有换座）：`NativeSeatRequest.swift`，首页 Bag Room 旁边，只在 app 里有（`/app-seat.html`）；Auth 移到首页下面一排，四个按钮的顺序是 Notes、Report、Auth、Form（用户 2027-01-01 要求 Auth 和 Form 对换）。先扫登机牌，只取航班、日期、BN 和座位，**不取、不显示、不上传姓名**；然后选绿色座位或手动输入座位号（用户要求只能输入座位号，不能写别的文字；31DFGH 表示一次申请同一排的四个座位，只扫一张登机牌）。只能申请登机牌同一个舱位的座位（用户要求）：1–2 头等，6–20 商务，31–44 和 61–74 经济，页面只显示这个舱位，服务器也会拒绝别的舱位；Flight Control 仍可 Offer 其他舱位。PAY / Platinum 可以不选。已被申请的座位显示申请人的头像，关闭的座位手动输入也会被拒绝。等待页可以取消或换座（新座位发出后才代替原来的申请），关闭页面不会丢，扫描页的 My Requests 可以再打开（只显示当天航班的，用户要求）；审批后给申请人推送。Flight Control 也可以 Offer 另一个座位：推送后显示黄色的圆、Offer 和座位号，Accept 直接批准，Decline 结束这个申请。服务器 `seatRequests.js`（`/seat-requests`），审批和开关座位在 Windows 客户端（`/seat-control`）。MU586、MU9586、MU578、MU9578 用同一张 777-300ER 座位图（用户确认），默认只开 6–8、31 DFGH、32 ABCJKL、61 排。所有申请、批准、拒绝、取消和换座都在 Report 的 More 里的 S-REQ（`/seat-request-report`）。图片源文件在 `mobile/resources/seat-request/`。**先部署服务器，再发 app。**
- **表格**（240、CBS Form、Miss FLT、PIR）：白色背景，深蓝按钮，去掉了 MUFC 那一行。
- **Boarding Pass Box**：左上角用 App 图标。
- **Profile**：只显示个人信息（没有 PBB Information 和 Emergency Procedure Notification 框）。

### Report 和 LBS 的授权（和 MUFC Desktop 同一套）
网站本身不提供这两个页面，App 和桌面版一样把页面打包在 App 里（云端打包时从 `public/public` 和 `mobile/pages` 复制）。它们调用的受保护接口由 App 原生层签名：每台 iPhone 在钥匙串里有自己的设备密钥。
- **LBS 不需要管理员**：员工第一次打开 LBS 时，这台 iPhone 自动登记，只能用 LBS（服务器记为 scope "lbs"）。因此 LBS 数据的保护等于“员工登录”。
- **Report 仍需管理员**：管理员账号在这台 iPhone 的 App 里登录并打开一次 Report，设备才被完整批准。
- 撤销：服务器 `data/desktop-devices.json` 里把该设备标记 revoked（设备名 "MUFC iPhone app"）。

### 其它
- **断网页面**：打不开网站时显示原生「无法连接 / 重试」页面，网络恢复自动重连（`www/offline.html`）。
- **外部链接**用 Safari App 打开，不替换 App 页面。
- **不在 App 里的页面**：航班准备主控页（Operations Overview，`/index.html`）、EPN、Checklist、DA 和桌面版才有的 Notes。

## 第一次上架：一步步做（只要浏览器）

### 1. 注册 Bundle ID
developer.apple.com → Certificates, IDs & Profiles → Identifiers → **+** → App IDs → App
→ Bundle ID 选 Explicit，填 `net.mufcapp.app`，描述 `MUFC`。Capability 只勾 **Push Notifications**（Face ID 和钥匙串不需要）。

推送还需要：developer.apple.com → Keys → **+** → 勾 Apple Push Notifications service (APNs)（Environment 选 Sandbox & Production），下载 `.p8`；然后在 Firebase 控制台（Project settings → Cloud Messaging → Apple app configuration）上传这个 `.p8`，填 Key ID 和 Team ID。**这个 .p8 不要提交到仓库。**

### 2. 在 App Store Connect 建 App
appstoreconnect.apple.com → Apps → **+ New App**
- Platform: iOS；Bundle ID: `net.mufcapp.app`；SKU: `mufc-ios`
- **Name（商店名称）全球唯一**，「MUFC」很可能已被占用。被占用就用 `MUFC Ops` 或 `MUFC 员工`，图标下面显示的名字仍是 MUFC（由 App 里的 CFBundleDisplayName 决定）。

### 3. 建 API 密钥（给云端 Mac 签名和上传用）
App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys → **+**
- 名称 `GitHub MUFC`，Access 选 **Admin**（云端自动创建发布证书需要 Admin）
- 下载 `AuthKey_XXXXXXXXXX.p8`（只能下载一次），记下 Key ID 和页面上方的 Issuer ID
- Team ID：developer.apple.com → Membership details

### 4. 填 GitHub Secrets
GitHub 仓库 → Settings → Secrets and variables → Actions → New repository secret：

| Secret | 内容 |
| --- | --- |
| `APPLE_TEAM_ID` | Team ID（10 位） |
| `APP_STORE_CONNECT_KEY_ID` | Key ID |
| `APP_STORE_CONNECT_ISSUER_ID` | Issuer ID |
| `APP_STORE_CONNECT_KEY_P8` | 用记事本打开 .p8，整段复制（含 BEGIN/END 行） |

### 5. 打包上传
GitHub → Actions → **iOS app (MUFC)** → Run workflow → 版本号填 `1.1.0` → Run。
约 10–20 分钟后，构建出现在 App Store Connect → TestFlight（Apple 处理还要 5–30 分钟）。
之后每次更新：改版本号再跑一次，Build 号自动递增。

> 网站页面改了（重新部署网站）App 里马上生效，不用重新打包。但下面这些在 App 里面，改了要重新打包上传：`mobile/` 里的所有东西（导航、各页面的 App 样式和脚本、LBS 页面），以及打包进 App 的 `public/public/report.html` 等 Report 文件。

### 6. 用 TestFlight 在 iPhone 上试
TestFlight → Internal Testing → 建组、加自己 → iPhone 装 TestFlight App 安装 MUFC。
重点试：首次登录（应询问通知和 Face ID）→ 杀掉 App 重开（应先 Face ID 解锁）→ 退出后用 Face ID 登录 → 开飞行模式看断网页 → Briefing 拖人 → LBS 打开案件、写留言 → Report 下载 Sales Report → 扫码/拍照上传。

想重新看到首次登录的询问，要删掉 App 再从 TestFlight 装一次。

### 7. 提交审核要填的
- **App 名称**：App Store 上的名字要全球唯一，`MUFC` 很可能已被占用，而且 MUFC 是曼联（Manchester United Football Club）的常用简称和注册商标，用它单独作名字有被拒（5.2.1）或被投诉的风险。建议名称用 `MUFC Station Ops` 这类带说明的名字；手机桌面上显示的名字（`CFBundleDisplayName`）可以继续是 MUFC。
- **Support URL**：`https://www.mufcapp.net/support.html`（`public/public/support.html`，2026-12-21 已上线）
- **Privacy Policy URL**：`https://www.mufcapp.net/privacy.html`（已上线，2026-12-21 加了旅客信息和数据存放位置；App Privacy 标签要和它一致）
- **隐私清单**：`ios/App/App/PrivacyInfo.xcprivacy`（2026-12-21 加）：不追踪；声明 UserDefaults（原因 CA92.1）。里面目前只列了 Name、Email、User ID、Photos、Other User Content。
- **App Privacy（隐私标签）**（2026-12-21 按代码核对）：Name、Email Address、Phone Number、Physical Address、Photos or Videos、Other User Content、User ID、Device ID、Health（请病假）、Other Data Types（护照、票号、座位等旅客资料）；全部「Linked to user」，用途「App Functionality」；**不用于追踪**。
- **Category**：Business
- **Age rating**：全部选 None
- **截图**：6.9 寸 iPhone（1320×2868）至少 3 张。没有大屏 iPhone 的话，用 TestFlight 装好后手机截图，再按尺寸缩放即可。截图不能出现真实旅客姓名、票号等个人信息。
- **App Review Information → Sign-in required**：务必给一个**审核专用账号**（只有演示数据、不能看到真实旅客信息），否则必被拒（2.1）。注意现有的 DEMO HAS 类账号打不开 Briefing（服务器只给 LAX / MU 员工账号），审核员点到会看到报错，也可能被拒（2.1 功能不完整）。审核账号要能打开全部 5 个标签：Flights、Briefing、Schedule、Read & Sign、LBS，而且 LBS 里不能出现真实旅客姓名、电话、行李牌号。
- **审核账号已准备（2026-12-21）**：test@hm.com（LAX / MU Agent，密码只填在 App Store Connect，不写进仓库）。服务器 `reviewAccount.js` 只对这个账号生效：旅客姓名、电话、邮箱、票号、护照、地址、备注打码；除登录、通知注册、读通知、LBS 设备登记外，所有提交都返回 403「read-only demo account」。排班、Read & Sign、Profile 不打码；Briefing 只打旅客相关字段。别的账号不受影响。审核备注里要写明这是只读演示账号。
- **审核账号的三处例外（2026-12-21，要部署服务器并发新版 App 才生效）**：① 不用管理员批准 iPhone 就能读 Flight Control 和 Report（`desktopProtection.js` 先验证登录，再按 `reviewAccount.js` 的 `DEVICE_FREE` 名单放行，只读、资料照样遮挡；下载和 SY 以外的查询仍要批准）。② 240、Miss Flight、行李报告（PIR）：App 对这个账号带上登录信息，服务器直接回答成功，不保存、不发 Discord、不发邮件、不建 case。③ 不能改密码（App 和网页都拦；Firebase 本身拦不住）。注意：没登录时从登录页打开的公开表单仍会真的提交。
- **Export Compliance**：Info.plist 已写 `ITSAppUsesNonExemptEncryption = false`（只用 HTTPS），提交时不会再问。
- **Content Rights**：选「不包含第三方内容」，或者说明航班数据来自公司自己的系统。
- **Notes**：贴下面的英文说明。

## 关于审核的重点风险

1. **内部员工 App（条款 3.2 / 2.1）**：只给公司员工用、需要公司开通账号的 App，公开上架常被要求改用「非公开发布」。建议：首次提交前申请 **Unlisted App Distribution**（https://developer.apple.com/support/unlisted-app-distribution/ ），获批后 App 不出现在搜索里，只能通过链接安装，审核标准对内部工具友好得多。或者走 Apple Business Manager 的 Custom App。
2. **不做网页壳（条款 4.2）**：目标是原生 App，不是把网站套一层。现在已经由 App 自己（不靠网站）完成的部分：
   - 原生玻璃底部导航（Flights / Briefing / Schedule / Read & Sign / LBS），状态栏颜色跟随页面；
   - Face ID 解锁和 Face ID 登录（账号密码只存在 iPhone 钥匙串，必须通过 Face ID 才能读取）；
   - 原生推送通知（APNs / Firebase），首次登录时询问是否打开；
   - LBS 和 Report 页面打包在 App 里，用 iPhone 自己的设备密钥签名请求（和桌面版同一套保护）；
   - Briefing 点 Duty，再点 Team Assignment 上面的 Team，长按拖人到排班；
   - Report 的 Sales Report 用 iOS 分享菜单下载；
   - 断网页、原生启动页，禁止页面缩放。
   以后的方向：把最常用的页面（Flights、登机扫描/BAB、240、Miss FLT、CBS Form）逐个改成原生 SwiftUI 界面，剩下的再一页页替换。审核备注里要把这些原生功能写清楚（下面英文说明已经写好）。
3. **商标（条款 5.2）**：App 图标、背景图和页面里的东航（MU / China Eastern）标志都已经去掉，原图里的飞机改成无涂装或换掉了。唯一保留的是两张 Flight Risk 表格（中英文），那是东航自己的旅客表格，原样保留。如果审核问到，说明这是航司提供的旅客表格；你们是东航的地服代理的话，可以把授权证明上传到 Resolution Center。商店截图里避开这两张表格。
4. **账户删除（条款 5.1.1(v)）**：App 内不能注册，所以不要求 App 内删除账户；说明里写清楚账户由公司开通和删除。

### 审核备注（英文，复制到 App Review Notes）

```
MUFC is an internal operations tool for authorised ground-handling staff at our airport station (flight, baggage, rostering and incident reporting). Accounts are issued and removed by station administrators; there is no public sign-up and no in-app purchase.

Demo account for review (read-only; passenger details are masked, and submitting forms, sending emails or editing cases shows "read-only demo account"):
  Email: <REVIEW ACCOUNT EMAIL>
  Password: <REVIEW ACCOUNT PASSWORD>

Native features beyond the website:
- Native tab bar navigation (Flights, Briefing, Scan, Schedule, LBS) built in SwiftUI; the status bar follows each screen.
- Face ID / passcode app lock: content is hidden in the app switcher and Face ID is required on launch and when returning after 30 seconds.
- Face ID sign-in: after the first email/password sign-in the user can enable Face ID login; credentials are stored only in the iOS Keychain with biometric access control.
- Native push notifications (APNs) for schedule approvals and new Read & Sign memos; after sign-in the app explains what they are for, then iOS asks for permission.
- Baggage (LBS) and Report screens are bundled in the app and authenticate with a per-device key held in the iOS Keychain.
- Briefing: open Duty, tap Team above Team Assignment and long-press to drag staff onto assignments.
- Sales reports are exported through the iOS share sheet.
- Native account menu (profile, change password, notification settings, sign out), native Read & Sign memo composer with file attachments, and native Briefing express / PDF preview with the iOS share sheet.
- Native offline screen with automatic reconnect; external links open in Safari.

Camera / photo access is used only to scan bag tags and attach photos to reports. Face ID data never leaves the device.
```

## 本地开发

```powershell
cd mobile
npm install
npx cap sync ios
```

Windows 上 `cap sync` 会在最后一步（建 SPM 符号链接）报 EPERM，这是正常的；那一步在云端 Mac 上会完成。改了 `capacitor.config.json` 或插件后提交即可，Actions 会重新生成。
