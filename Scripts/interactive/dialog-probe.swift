// Run only against the disposable app used by the interactive browser checks.
import AppKit
import ApplicationServices

let args = Array(CommandLine.arguments.dropFirst())
if args == ["--preflight"] {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    guard session?["CGSSessionScreenIsLocked"] as? Bool != true, AXIsProcessTrusted() else {
        fputs("Unlock the macOS desktop and grant the test runner Accessibility access to test foreground dialogs.\n", stderr)
        exit(2)
    }
    exit(0)
}
guard args.count >= 2, AXIsProcessTrusted() else { exit(2) }
let appURL = URL(fileURLWithPath: args[0]).standardizedFileURL
guard Bundle(url: appURL)?.bundleIdentifier?.hasPrefix("com.amayakite.velodrop.dialog-check-") == true else { exit(2) }

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func elements(_ root: AXUIElement) -> [AXUIElement] {
    [root] + ((attribute(root, kAXChildrenAttribute) as? [AXUIElement]) ?? []).flatMap(elements)
}
let deadline = Date().addingTimeInterval(12)
repeat {
    if let app = NSWorkspace.shared.frontmostApplication, app.bundleURL?.standardizedFileURL == appURL,
       let w = attribute(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute) {
        let window = w as! AXUIElement
        let all = elements(window)
        for node in all {
            let values = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute].compactMap { attribute(node, $0) as? String }
            guard values.contains(args[1]) else { continue }
            if args.count == 4 && args[2] == "edit" {
                guard attribute(node, kAXRoleAttribute) as? String == kAXTextFieldRole,
                      AXUIElementSetAttributeValue(node, kAXValueAttribute as CFString,
                                                   args[3] as CFString) == .success else { continue }
            }
            if args.count > 2 && args[2] == "press" {
                guard AXUIElementPerformAction(node, kAXPressAction as CFString) == .success else { continue }
            }
            exit(0)
        }
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
} while Date() < deadline
if let expected = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle(url: appURL)!.bundleIdentifier!).first {
    let ax = AXUIElementCreateApplication(expected.processIdentifier)
    let windows = attribute(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []
    let titles = windows.map { attribute($0, kAXTitleAttribute) as? String ?? "" }
    fputs("Test app active=\(expected.isActive) windows=\(titles)\n", stderr)
}
fputs("No matching foreground control: " + args[1] + "\n", stderr)
exit(1)
