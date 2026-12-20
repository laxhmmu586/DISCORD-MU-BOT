import SwiftUI

/// Placeholder: shows the web version until the native page is written.
struct NativeScheduleView: View {
    @ObservedObject var nav: WebNavigator
    var body: some View { Color.clear.onAppear { nav.showWebVersion() } }
}
