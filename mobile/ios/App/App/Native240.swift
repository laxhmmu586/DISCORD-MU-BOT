import SwiftUI

struct NativeTransit240View: View {
    @ObservedObject var nav: WebNavigator
    var body: some View {
        Color.clear.onAppear { nav.showWebVersion() }
    }
}
