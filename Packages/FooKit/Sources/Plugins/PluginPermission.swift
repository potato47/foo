import FooProtocol

/// What the user reads before a plugin may use a part of Foo.
extension APIModule {
    @MainActor var permissionTitle: String {
        switch self {
        case .screenshot: tr("Screenshots")
        case .recording: tr("Recordings")
        case .preview: tr("Preview of files")
        case .speech: tr("Speech")
        case .ui: tr("Questions")
        case .ai: tr("AI models")
        case .plugin: tr("Other plugins")
        case .app: tr("Settings of Foo")
        }
    }

    /// Whoever adds a module has to say here what it lets a plugin do.
    @MainActor var permissionEffect: String {
        switch self {
        case .screenshot: tr("It can take screenshots at any time, without asking you.")
        case .recording: tr("It can record the screen and sound at any time, without asking you.")
        case .preview: tr("It can show you files and folders in a window. It does not get their content.")
        case .speech: tr("It can read text aloud at any time.")
        case .ui: tr("It can show messages and ask you questions.")
        case .ai: tr("It can send requests to AI models with your accounts, which may cost money.")
        case .plugin: tr("It can call, install, update, uninstall and restart other plugins, and run their commands.")
        case .app: tr("It can read and change the settings of Foo.")
        }
    }
}
