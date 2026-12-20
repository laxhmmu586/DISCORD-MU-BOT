# MUFC iOS App

把 https://www.mufcapp.net 包成原生 iOS App（Capacitor 9），全程不需要 Mac：
打包、签名、上传都在 GitHub Actions 的云端 Mac 上完成。

| 项目 | 值 |
| --- | --- |
| App 显示名（图标下） | MUFC |
| Bundle ID | `net.mufcapp.app` |
| 打开的页面 | `https://www.mufcapp.net/login.html` |
| 设备 | 仅 iPhone（竖屏） |
| 最低系统 | iOS 16 |

## App 里有什么（比网页多的原生功能）

- **Face ID 解锁**：冷启动、或离开 App 超过 30 秒再回来，要先 Face ID（失败可用手机密码）才显示内容；切到后台时内容会被遮住，多任务界面看不到员工数据。代码在 `ios/App/App/App.swift`。
- **Face ID 登录**：第一次用邮箱密码登录成功后，App 询问是否启用 Face ID 登录。账号密码存进 iPhone 钥匙串，并设置为「只有 Face ID / Touch ID 通过才能读取」。之后登录页会出现「使用 Face ID 登录」按钮并自动弹出。代码在 `public/public/native-app.js`，由 `login.html` 加载；普通浏览器里这个脚本什么都不做。
- **断网页面**：打不开网站时显示原生的「无法连接 / 重试」页面，网络恢复自动重连（`www/offline.html`）。
- **外部链接**用 App 内 Safari 打开，不会把 App 页面替换掉。
- **原生底部导航栏**：登录后底部是浮动的玻璃质感导航条：Flights / Briefing / Schedule / Read & Sign / LBS。Schedule 和 Read & Sign 页面全屏、不显示导航条。Briefing、Schedule、Read & Sign 等页面去掉了顶部菜单行和 Permissions 按钮，在屏幕左半边任意位置往右滑打开侧栏菜单，往左滑关闭。其它功能从网页里的按钮进入（Flights 页面两排按钮：Baggage、Report、DA / 240、CBS Form、Miss FLT）。代码在 `ios/App/App/App.swift`。
- **Report 和 LBS（和 MUFC Desktop 同样的授权方式）**：网站本身从不提供这两个页面，App 和桌面版一样把页面文件打包在 App 里（云端打包时从 `public/public` 复制）。它们调用的受保护接口由 App 原生层签名后发出：每台 iPhone 在钥匙串里有自己的设备密钥。**LBS 不需要管理员**：任何员工账号第一次打开 LBS 时，这台 iPhone 会自动登记，只能用 LBS（服务器里记为 scope "lbs"）。**Report 仍需管理员**：管理员账号在这台 iPhone 的 App 里登录并打开一次 Report，这台设备才会被完整批准，之后员工账号也能用 Report。注意：因为任何员工都能登记 iPhone，LBS 数据的保护等于“员工登录”，复制 App 签名方式的人也能用员工账号访问 LBS。撤销方法和撤销电脑一样（服务器 `data/desktop-devices.json` 里把该设备标记 revoked，设备名是 "MUFC iPhone app"）。代码在 `ios/App/App/CapacitorView.swift`。
- **DA**：在 App 内的 Safari 页面打开 HAS Station。
- **不在 App 里的页面**：航班准备主控页（Operations Overview，`/index.html`）、Checklist 和桌面版才有的 Notes。
- App 内**隐藏 Google 登录**：Google 禁止在内嵌网页里登录；同时这样也不触发审核条款 4.8（用第三方登录必须同时提供「通过 Apple 登录」）。只用 Google 登录的同事，需要先在网页上设置一个密码。

## 第一次上架：一步步做（只要浏览器）

### 1. 注册 Bundle ID
developer.apple.com → Certificates, IDs & Profiles → Identifiers → **+** → App IDs → App
→ Bundle ID 选 Explicit，填 `net.mufcapp.app`，描述 `MUFC`。不用勾任何 Capability（Face ID 和钥匙串不需要）。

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
GitHub → Actions → **iOS app (MUFC)** → Run workflow → 版本号填 `1.0.0` → Run。
约 10–20 分钟后，构建出现在 App Store Connect → TestFlight（Apple 处理还要 5–30 分钟）。
之后每次更新：改版本号再跑一次，Build 号自动递增。

> 只有网页内容改了（网站重新部署），**不用**重新提交 App，App 打开的就是线上网站。只有改 `mobile/` 里的东西才需要重新打包。

### 6. 用 TestFlight 在 iPhone 上试
TestFlight → Internal Testing → 建组、加自己 → iPhone 装 TestFlight App 安装 MUFC。
重点试：首次登录 → 启用 Face ID → 杀掉 App 重开（应先 Face ID 解锁）→ 退出登录后用 Face ID 登录 → 开飞行模式看断网页 → 扫码/拍照上传。

### 7. 提交审核要填的
- **Privacy Policy URL**：`https://www.mufcapp.net/privacy.html`（本次已加，部署网站后生效）
- **App Privacy（隐私标签）**：收集 → Contact Info（Name, Email）、Identifiers（User ID）、User Content（Photos, Other User Content）；全部「Linked to user」，用途「App Functionality」；**不用于追踪**。
- **Category**：Business
- **Age rating**：全部选 None
- **截图**：6.9 寸 iPhone（1320×2868）至少 3 张。没有大屏 iPhone 的话，用 TestFlight 装好后手机截图，再按尺寸缩放即可。截图不能出现真实旅客姓名、票号等个人信息。
- **App Review Information → Sign-in required**：务必给一个**审核专用账号**（只有演示数据、不能看到真实旅客信息），否则必被拒（2.1）。
- **Notes**：贴下面的英文说明。

## 关于审核的重点风险

1. **内部员工 App（条款 3.2 / 2.1）**：只给公司员工用、需要公司开通账号的 App，公开上架常被要求改用「非公开发布」。建议：首次提交前申请 **Unlisted App Distribution**（https://developer.apple.com/support/unlisted-app-distribution/ ），获批后 App 不出现在搜索里，只能通过链接安装，审核标准对内部工具友好得多。或者走 Apple Business Manager 的 Custom App。
2. **不做网页壳（条款 4.2）**：目标是原生 App，不是把网站套一层。现在已经由 App 自己（不靠网站）完成的部分：
   - 原生玻璃底部导航（Flights / Briefing / Schedule / Read & Sign / LBS），Schedule、Read & Sign 全屏无导航条；
   - Face ID 解锁和 Face ID 登录（账号密码只存在 iPhone 钥匙串，必须通过 Face ID 才能读取）；
   - 原生推送通知（APNs / Firebase），首次登录时询问是否打开；
   - LBS 和 Report 页面打包在 App 里，用 iPhone 自己的设备密钥签名请求（和桌面版同一套保护）；
   - Briefing 右滑拉出 Today's Team，长按拖人到排班；其它页面右滑出侧栏；
   - 断网页、原生启动页，禁止页面缩放。
   以后的方向：把最常用的页面（Flights、登机扫描/BAB、240、Miss FLT、CBS Form）逐个改成原生 SwiftUI 界面，剩下的再一页页替换。审核备注里要把这些原生功能写清楚（下面英文说明已经写好）。
3. **商标（条款 5.2）**：App 图标、背景图和页面里的东航（MU / China Eastern）标志都已经去掉，原图里的飞机改成无涂装或换掉了。唯一保留的是两张 Flight Risk 表格（中英文），那是东航自己的旅客表格，原样保留。如果审核问到，说明这是航司提供的旅客表格；你们是东航的地服代理的话，可以把授权证明上传到 Resolution Center。商店截图里避开这两张表格。
4. **账户删除（条款 5.1.1(v)）**：App 内不能注册，所以不要求 App 内删除账户；说明里写清楚账户由公司开通和删除。

### 审核备注（英文，复制到 App Review Notes）

```
MUFC is an internal operations tool for authorised ground-handling staff at our airport station (flight, baggage, rostering and incident reporting). Accounts are issued and removed by station administrators; there is no public sign-up and no in-app purchase.

Demo account for review (demo data only):
  Email: <REVIEW ACCOUNT EMAIL>
  Password: <REVIEW ACCOUNT PASSWORD>

Native features beyond the website:
- Native tab bar navigation (Flights, Briefing, Schedule, Read & Sign, LBS) built in SwiftUI.
- Face ID / passcode app lock: content is hidden in the app switcher and Face ID is required on launch and when returning after 30 seconds.
- Face ID sign-in: after the first email/password sign-in the user can enable Face ID login; credentials are stored only in the iOS Keychain with biometric access control.
- Native push notifications (APNs) for schedule approvals and new Read & Sign memos; permission is requested on first sign-in.
- Baggage (LBS) and Report screens are bundled in the app and authenticate with a per-device key held in the iOS Keychain.
- Briefing: swipe in the Today's Team panel and long-press to drag staff onto assignments.
- Native offline screen with automatic reconnect, with external links opened in Safari.

Camera / photo access is used only to scan bag tags and attach photos to reports. Face ID data never leaves the device.
```

## 本地开发

```powershell
cd mobile
npm install
npx cap sync ios
```

Windows 上 `cap sync` 会在最后一步（建 SPM 符号链接）报 EPERM，这是正常的；那一步在云端 Mac 上会完成。改了 `capacitor.config.json` 或插件后提交即可，Actions 会重新生成。
