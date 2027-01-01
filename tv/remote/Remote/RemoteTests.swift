import XCTest

/// A Siri Remote for a shell script. tvOS has no `adb shell input keyevent`; the supported way to press a remote
/// button in a simulator is XCUIRemote, which only exists inside a UI test. So this "test" is a small server: it
/// waits for one-line commands in a file, presses the button, and answers in another file.
///
///   /private/tmp/tvremote/cmd   one command (written by the script, removed here when read)
///   /private/tmp/tvremote/ack   the answer (written here, removed by the script)
///
/// Commands: up, down, left, right, select, menu, home, playpause, app <bundle id> (name the app "dump" reads),
/// dump <file> (what the screen says, as the accessibility tree, with which element has focus), quit.
final class RemoteTests: XCTestCase {
    func testServe() {
        let dir = "/private/tmp/tvremote"
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let cmdPath = dir + "/cmd"
        let ackPath = dir + "/ack"
        let remote = XCUIRemote.shared
        var app: XCUIApplication?
        let deadline = Date().addingTimeInterval(45 * 60)
        try? "ready".write(toFile: dir + "/ready", atomically: true, encoding: .utf8)

        while Date() < deadline {
            guard let data = fm.contents(atPath: cmdPath), let raw = String(data: data, encoding: .utf8) else {
                // Not Thread.sleep: the runner is an app, and once the TV app is in front of it tvOS expects it to
                // answer its own life-cycle events on this thread. A blocked main thread is killed after ~30 s.
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                continue
            }
            try? fm.removeItem(atPath: cmdPath)
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let verb = parts.first ?? ""
            let arg = parts.count > 1 ? parts[1] : ""
            var result = "ok"
            switch verb {
            case "up": remote.press(.up)
            case "down": remote.press(.down)
            case "left": remote.press(.left)
            case "right": remote.press(.right)
            case "select": remote.press(.select)
            case "menu": remote.press(.menu)
            case "home": remote.press(.home)
            case "playpause": remote.press(.playPause)
            case "app":
                // No activate(): it waits for the app to be idle, and a React Native app never is. The script
                // brings the app to the front itself (simctl launch); this only names the app for "dump".
                app = XCUIApplication(bundleIdentifier: arg)
            case "dump":
                let text = app?.debugDescription ?? "no app chosen"
                try? text.write(toFile: arg, atomically: true, encoding: .utf8)
            case "quit":
                try? "bye".write(toFile: ackPath, atomically: true, encoding: .utf8)
                return
            default:
                result = "unknown command"
            }
            try? result.write(toFile: ackPath, atomically: true, encoding: .utf8)
        }
    }
}
