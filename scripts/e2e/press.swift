import AppKit

// Presses a button of a process, without the mouse. Waits up to three seconds for it.
// Exit status: 0 pressed, 1 no such button, 2 the terminal may not control other apps.
// Usage: press PROCESS TITLE

func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return value
}

func button(_ title: String, in element: AXUIElement) -> AXUIElement? {
    if value(element, kAXRoleAttribute) as? String == kAXButtonRole,
       [kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { value(element, $0) as? String == title }) {
        return element
    }
    let children = value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    return children.lazy.compactMap { button(title, in: $0) }.first
}

guard AXIsProcessTrusted() else { exit(2) }
let arguments = CommandLine.arguments
guard arguments.count == 3, let process = pid_t(arguments[1]) else { exit(1) }
for _ in 0 ..< 30 {
    let windows = value(AXUIElementCreateApplication(process), kAXWindowsAttribute) as? [AXUIElement] ?? []
    if let button = windows.lazy.compactMap({ button(arguments[2], in: $0) }).first {
        exit(AXUIElementPerformAction(button, kAXPressAction as CFString) == .success ? 0 : 1)
    }
    usleep(100_000)
}

exit(1)
