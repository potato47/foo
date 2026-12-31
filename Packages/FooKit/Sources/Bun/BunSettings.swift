import AppKit
import FooCore
import FooUI
import SwiftUI

struct BunSettings: View {
    let bun: BunRuntime

    var body: some View {
        let users = bun.currentUsers
        Form {
            Section {
                if bun.state == .ready { program(isUsed: !users.isEmpty) } else { BunStatus(bun: bun) }
            } footer: {
                Text(tr(
                    "Bun runs programs in TypeScript and JavaScript. Foo downloads it from GitHub (\(bun.size)) when something needs it, and does not use a Bun that you have installed yourself.",
                ))
                .foregroundStyle(.secondary)
            }
            Section(tr("Used By")) {
                // Two plugins may have the same name.
                ForEach(users.indices, id: \.self) { Text(verbatim: users[$0]) }
                if users.isEmpty { Text(tr("Nothing at the moment")).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private func program(isUsed: Bool) -> some View {
        LabeledContent {
            Button(tr("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([bun.program]) }
            Button(tr("Remove")) {
                do { try bun.remove() } catch { Toast.showError(error.localizedDescription) }
            }
            .disabled(isUsed)
        } label: {
            Text(verbatim: "Bun \(bun.release.version)")
            let path = bun.program.path(percentEncoded: false)
            Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
        }
    }
}

/// The download, or why there is none. For the settings of everything that
/// needs Bun, while it is not ready.
public struct BunStatus: View {
    private let bun: BunRuntime

    public init(bun: BunRuntime) {
        self.bun = bun
    }

    public var body: some View {
        switch bun.state {
        case .ready: EmptyView()
        case .missing: row(tr("Bun has not been downloaded."), isProblem: false)
        case let .failed(problem): row(problem, isProblem: true)
        case let .downloading(fraction):
            ProgressView(value: fraction) { Text(tr("Downloading Bun \(bun.release.version)…")) }
        }
    }

    private func row(_ message: String, isProblem: Bool) -> some View {
        LabeledContent {
            Button(tr("Download")) { Task { try? await bun.executable() } }
        } label: {
            Text(verbatim: message).foregroundStyle(isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
        }
    }
}
