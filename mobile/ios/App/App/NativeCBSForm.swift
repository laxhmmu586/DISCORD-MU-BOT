import SwiftUI

struct NativeCBSFormView: View {
    @ObservedObject var nav: WebNavigator
    var body: some View {
        Color.clear.onAppear { nav.showWebVersion() }
    }
}
