import FooCore
import FooUI
import SwiftUI

struct AboutPane: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(verbatim: AppInfo.name).font(.largeTitle.bold())
                Text(tr("Version \(AppInfo.version) (\(AppInfo.build))"))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Text(tr("Screenshots and screen recordings, one click away."))
                .multilineTextAlignment(.center)
            Link(destination: AppInfo.website) {
                Label { Text(verbatim: "semicoder.dev") } icon: { Image(systemName: "globe") }
            }
            .glassButton()
            .controlSize(.large)
            VStack(spacing: 2) {
                Text(verbatim: "© 2026 semicoder.dev")
                Text(tr("Uses Swift Argument Parser by Apple Inc., Apache License 2.0."))
            }
            .font(.footnote)
            .foregroundStyle(.tertiary)
            .padding(.top, 12)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
