import SwiftUI

struct NativeBoardingView: View {
    @ObservedObject var nav: WebNavigator
    var body: some View {
        Color.clear.onAppear { nav.showWebVersion() }
    }
}

struct NativeBABView: View {
    @ObservedObject var nav: WebNavigator
    var body: some View {
        Color.clear.onAppear { nav.showWebVersion() }
    }
}
