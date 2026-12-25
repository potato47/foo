import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Who has called the command line tool.
enum AuditWindow {
    static func show() {
        AuditLog.shared.load()
        WindowCoordinator.shared.show(id: "audit") {
            let window = NSWindow.hosting(AuditView(), title: tr("Calls"), size: CGSize(width: 860, height: 480))
            window.minSize = CGSize(width: 640, height: 300)
            window.setFrameAutosaveName("Audit")
            window.collectionBehavior.insert(.fullScreenNone)
            return window
        }
    }
}

private struct AuditView: View {
    @State private var log = AuditLog.shared
    @State private var showsOnlyDenied = false
    @State private var search = ""
    @State private var isConfirmingClear = false

    private var entries: [AuditEntry] {
        log.entries.reversed().filter { entry in
            if showsOnlyDenied, entry.error != .notAllowed { return false }
            guard !search.isEmpty else { return true }
            return [entry.command, entry.detail, entry.tokenName, entry.caller?.name, entry.caller?.executable]
                .contains { $0?.localizedCaseInsensitiveContains(search) == true }
        }
    }

    var body: some View {
        let entries = entries
        Table(entries) {
            TableColumn(tr("Time")) { entry in
                Text(
                    entry.date,
                    format: Date.FormatStyle(locale: Localization.shared.locale)
                        .month(.twoDigits).day(.twoDigits).hour().minute().second(),
                )
                .monospacedDigit()
            }
            .width(min: 110, ideal: 130, max: 180)
            TableColumn(tr("Program")) { entry in
                Text(verbatim: entry.caller?.name ?? "–").help(entry.caller?.executable ?? "")
            }
            .width(min: 80, ideal: 120)
            TableColumn(tr("Token")) { entry in
                switch entry.credential {
                case .none: Text(tr("None")).foregroundStyle(.secondary)
                case .token, .plugin: Text(verbatim: entry.tokenName ?? "–")
                case .invalid: Text(tr("Invalid")).foregroundStyle(.red)
                }
            }
            .width(min: 70, ideal: 110)
            TableColumn(tr("Command")) { Text(verbatim: $0.command).monospaced() }
                .width(min: 90, ideal: 130)
            TableColumn(tr("Result")) { ResultLabel(error: $0.error) }
                .width(min: 80, ideal: 110)
            TableColumn(tr("Details")) { entry in
                Text(verbatim: entry.detail ?? "").truncationMode(.middle).help(entry.detail ?? "")
            }
            .width(min: 100, ideal: 240)
        }
        .overlay {
            if entries.isEmpty { ContentUnavailableView(tr("No Calls"), systemImage: "terminal") }
        }
        .searchable(text: $search, prompt: Text(tr("Search")))
        .navigationTitle(tr("Calls"))
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $showsOnlyDenied) {
                    Label(tr("Only Denied"), systemImage: "hand.raised")
                }
                .help(tr("Only Denied"))
                Button(tr("Show in Finder"), systemImage: "folder") {
                    NSWorkspace.shared.open(log.folder)
                }
                .help(tr("Show in Finder"))
                Button(tr("Clear…"), systemImage: "trash") { isConfirmingClear = true }
                    .help(tr("Clear…"))
            }
        }
        .confirmationDialog(tr("Clear all calls?"), isPresented: $isConfirmingClear) {
            Button(tr("Clear"), role: .destructive, action: log.clear)
            Button(tr("Cancel"), role: .cancel) {}
        }
    }
}

private struct ResultLabel: View {
    let error: RemoteError.Code?

    var body: some View {
        switch error {
        case nil: Text(tr("Succeeded"))
        case .notAllowed: Text(tr("Denied")).foregroundStyle(.red)
        case .cancelled: Text(tr("Cancelled")).foregroundStyle(.secondary)
        case .failed: Text(tr("Failed")).foregroundStyle(.orange)
        case .permissionDenied: Text(tr("Permission missing")).foregroundStyle(.orange)
        case .unavailable: Text(tr("Unavailable")).foregroundStyle(.orange)
        case .invalidRequest: Text(tr("Invalid request")).foregroundStyle(.orange)
        }
    }
}
