import AppKit
import FooCore
import SwiftUI

/// The window at the first launch.
enum Onboarding {
    static func show() {
        WindowCoordinator.shared.show(id: "onboarding") {
            // Not the key window: Foo may be in the background when the button is clicked.
            weak var openWindow: NSWindow?
            let window = NSWindow.hosting(
                OnboardingView { openWindow?.close() },
                title: "", size: CGSize(width: 480, height: 570), style: [.titled, .closable, .fullSizeContentView],
            )
            openWindow = window
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            return window
        }
    }
}

private struct OnboardingView: View {
    let close: () -> Void
    @State private var permissions = PermissionCenter.shared

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 92, height: 92)
                    .accessibilityHidden(true)
                Text(tr("Welcome to Foo"))
                    .font(.largeTitle.bold())
            }
            VStack(alignment: .leading, spacing: 18) {
                feature("camera.viewfinder", tr("Screenshots"), tr("Annotate, pin, copy text and capture long pages."))
                feature("record.circle", tr("Screen recordings"), tr("Pause, trim and export as MP4 or GIF."))
                feature(
                    "menubar.rectangle",
                    tr("Always in the menu bar"),
                    tr("Click the icon, use a shortcut or the command line."),
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GroupBox {
                PermissionRow(permission: .screenRecording).padding(8)
            }
            Button {
                SettingsStore.shared[.didOnboard] = true
                close()
            } label: {
                Text(permissions.granted
                    .contains(.screenRecording) ? tr("Get Started") : tr("Continue Without Permission"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
        }
        .padding(36)
        .frame(width: 480)
        .frame(maxHeight: .infinity)
        .ignoresSafeArea()
        .task { await permissions.watch() }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
