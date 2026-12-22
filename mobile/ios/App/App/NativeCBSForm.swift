import SwiftUI
import UIKit

// Native version of /cbs-form.html ("CBS FORM", Baggage Assistance).
//
// The web page is a chooser: a hero banner and two artwork cards that open the passenger
// report (/pir-form.html?type=AHL|DPR&lang=zh|en). It makes no API calls. Sizes and colours are
// the computed values of the page at 390 px wide with the app's overrides (CapacitorView: the
// `mufc-form` class hides the page header and pads main 14 px; the language toggle sits on the hero):
// aviation-glass.css, cbs-service-cards.css, cbs-report.css, cbs-3d-artwork.css, pearl-white.css.

/// One of the two report cards.
private struct CBSFormChoice: Identifiable {
    let type: String
    let titleZh: String
    let titleEn: String
    let art: String
    let base: Color
    let accent: Color
    let glow: Color
    var id: String { type }
}

@MainActor
final class CBSFormModel: ObservableObject {
    /// The page opens in Chinese (html lang="zh-CN") unless asked for English.
    @Published var english = false
    @Published private(set) var images: [String: UIImage] = [:]

    private static var cache: [String: UIImage] = [:]
    private var loading: Set<String> = []

    func image(_ path: String) -> UIImage? {
        images[path] ?? Self.cache[path]
    }

    func load(_ paths: [String]) {
        for path in paths where image(path) == nil && !loading.contains(path) {
            loading.insert(path)
            Task { await fetch(path) }
        }
    }

    private func fetch(_ path: String) async {
        defer { loading.remove(path) }
        guard let url = URL(string: AppScope.site + path) else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = UIImage(data: data) else { return }
            Self.cache[path] = image
            images[path] = image
        } catch {
            // The web page shows the card colour when artwork fails to load; so does this one.
        }
    }
}

/// An image drawn like CSS `object-fit: cover` / `background-size: cover` with a horizontal
/// position (0 = left, 0.5 = center, 1 = right).
private struct CBSFormCover: View {
    let image: UIImage?
    var focusX: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            if let image = image, image.size.width > 0, image.size.height > 0 {
                let scale = max(geo.size.width / image.size.width, geo.size.height / image.size.height)
                let w = image.size.width * scale
                let h = image.size.height * scale
                Image(uiImage: image)
                    .resizable()
                    .frame(width: w, height: h)
                    .offset(x: (geo.size.width - w) * focusX, y: (geo.size.height - h) / 2)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

struct NativeCBSFormView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = CBSFormModel()

    private static let heroArt = "/assets/cbs-3d-hero-v2.webp"

    private static let choices = [
        CBSFormChoice(type: "AHL", titleZh: "行李延误／遗失", titleEn: "Delayed / Lost",
                      art: "/assets/cbs-3d-delayed.webp",
                      base: .css(0x071b52), accent: .css(0x44dcff), glow: .css(0x31d9ff, 0.26)),
        CBSFormChoice(type: "DPR", titleZh: "行李损坏", titleEn: "Damaged",
                      art: "/assets/cbs-3d-damaged.webp",
                      base: .css(0x201047), accent: .css(0xcb75ff), glow: .css(0xbd79ff, 0.26))
    ]

    private var english: Bool { model.english }

    var body: some View {
        GeometryReader { proxy in
            // main: calc(100% - 16px) up to 420 px wide, calc(100% - 24px) above, max 900 px.
            let side: CGFloat = proxy.size.width <= 420 ? 8 : 12
            let width = max(min(proxy.size.width - 2 * side, 900), 0)
            ZStack {
                Color.css(0xf8f7f3).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        NativeTitle(nav: nav) {
                            hero(width: width)
                        }
                        VStack(spacing: 18) {
                            ForEach(Self.choices) { choice in
                                card(choice, width: width)
                            }
                        }
                        .padding(.top, 20)
                    }
                    .frame(width: width)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                    .padding(.bottom, 120)
                }
            }
        }
        .environment(\.colorScheme, .light)
        .onAppear { model.load([Self.heroArt] + Self.choices.map { $0.art }) }
    }

    // MARK: Hero (.service-hero)

    private func hero(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(english ? "Baggage Assistance" : "行李服务")
                .font(.system(size: 28, weight: .black))
                .tracking(-1)
                .foregroundColor(.white)
                .shadow(color: .css(0x020b30), radius: 6, x: 0, y: 2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.css(0x56cfff))
                .frame(width: 34, height: 3)
                .padding(.top, 16)
            Text(english ? "We're here to help. Choose the issue with your baggage to get started."
                         : "我们随时为您提供帮助。请选择行李问题类型，开始填写报告。")
                .font(.system(size: 13))
                .lineSpacing(3.3)
                .foregroundColor(.css(0xe1ecff))
                .shadow(color: .css(0x020b30), radius: 4, x: 0, y: 1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: max((width - 2 - 36) * 0.53, 0), alignment: .leading)
                .padding(.top, 16)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .frame(width: width, alignment: .leading)
        .frame(minHeight: 240)
        .background(
            ZStack {
                CBSFormCover(image: model.image(Self.heroArt), focusX: 0.58)
                LinearGradient(gradient: Gradient(stops: [
                    .init(color: .css(0x020c2c, 0.6), location: 0),
                    .init(color: .clear, location: 0.7)
                ]), startPoint: .leading, endPoint: .trailing)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(Color.css(0x53c7ff), lineWidth: 1))
        .overlay(alignment: .topTrailing) { languageToggle.padding(14) }
        .shadow(color: .css(0x169dff, 0.19), radius: 10, x: 0, y: 0)
    }

    /// The web page's .language-toggle (English / 中文). The app hides the web header that holds it,
    /// so the native page puts it on the hero's top-right corner.
    private var languageToggle: some View {
        Button { model.english.toggle() } label: {
            Text(english ? "中文" : "English")
                .font(.system(size: 14, weight: .heavy))
                .foregroundColor(.css(0x092d57))
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().strokeBorder(Color.css(0xd7e1ec), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(english ? "切换到中文" : "Switch to English"))
    }

    // MARK: Cards (.choice)

    private func card(_ choice: CBSFormChoice, width: CGFloat) -> some View {
        // aspect-ratio 2.7, min-height 140, 2 px border, 18 px padding.
        let height = max(140, width / 2.7)
        let inner = max(width - 4, 0)
        return Button {
            nav.load(path: "/pir-form.html?type=\(choice.type)&lang=\(english ? "en" : "zh")")
        } label: {
            ZStack(alignment: .leading) {
                choice.base
                CBSFormCover(image: model.image(choice.art), focusX: 0.5)
                LinearGradient(gradient: Gradient(stops: [
                    .init(color: .css(0x050c2d, 0.6), location: 0),
                    .init(color: .clear, location: 0.85)
                ]), startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .leading, spacing: 0) {
                    Text(english ? choice.titleEn : choice.titleZh)
                        .font(.system(size: english ? 22 : 23, weight: .black))
                        .tracking(-0.6)
                        .lineSpacing(1)
                        .foregroundColor(.white)
                        .shadow(color: .css(0x153281, 0.22), radius: 4, x: 0, y: 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: max((inner - 36) * 0.58, 0), alignment: .leading)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(english ? "Open a report" : "填写报告")
                            .font(.system(size: 15, weight: .medium))
                        Text("›")
                            .font(.system(size: 20.25, weight: .medium))
                    }
                    .foregroundColor(.white)
                    .shadow(color: .css(0x153281, 0.376), radius: 2.5, x: 0, y: 1)
                    .padding(.top, 12)
                }
                .padding(18)
            }
            .frame(width: inner, height: max(height - 4, 0))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 22).fill(choice.base))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(choice.accent, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .shadow(color: choice.glow, radius: 9, x: 0, y: 0)
        .shadow(color: .css(0x305e9e, 0.08), radius: 12, x: 0, y: 12)
        .accessibilityLabel(Text((english ? choice.titleEn : choice.titleZh) + ", " + (english ? "Open a report" : "填写报告")))
    }
}
