import FooCore
import SwiftUI

struct PermissionsPane: View {
    var body: some View {
        Form {
            Section {
                ForEach(Permission.allCases) { PermissionRow(permission: $0) }
            } footer: {
                Text(tr("After you turn on screen recording, macOS may ask you to reopen Foo."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
                Text(permission.title)
                Text(permission.explanation).font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if center.granted.contains(permission) {
                Label(tr("Allowed"), systemImage: "checkmark.circle.fill")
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
