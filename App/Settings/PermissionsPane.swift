import FooCore
import FooUI
import SwiftUI

struct PermissionsPane: View {
    var body: some View {
        SettingsPage(title: tr("Permissions")) {
            SettingsSection(
                footer: tr("After you turn on screen recording, macOS may ask you to reopen Foo."),
            ) {
                ForEach(Permission.allCases) { PermissionRow(permission: $0) }
            }
        }
        .task { await PermissionCenter.shared.watch() }
    }
}

struct PermissionRow: View {
    let permission: Permission
    @State private var center = PermissionCenter.shared
    /// macOS shows its prompt only once.
    @State private var didAsk = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: permission.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).font(.system(size: 13.5))
                Text(permission.explanation).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if center.granted.contains(permission) {
                Label(tr("Allowed"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.green)
            } else {
                Button(tr("Allow…"), action: ask)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func ask() {
        if didAsk {
            permission.openSettings()
            return
        }
        didAsk = true
        Task { await center.request(permission) }
    }
}
