import Foundation
import ELFMN1

do {
    print("Panel:", try Panel.viewport())
    if CommandLine.arguments.contains("--offline") {
        print("Default stereo mask:", try Viewpoint().mask())
    } else {
        // Run off the main thread when integrating into a GUI app.
        let tracker = try HeadTracker()
        defer { tracker.close() }
        let start = ProcessInfo.processInfo.systemUptime
        var next = start
        while ProcessInfo.processInfo.systemUptime - start < 5 {
            let position = try tracker.read()
            let now = ProcessInfo.processInfo.systemUptime
            guard now >= next else { continue }
            next = now + 0.25
            if let p = position {
                let mask = try p.mask()
                print(String(format: "x %+.1f  y %+.1f  z %.1f mm   mask %08x", p.x, p.y, p.z, mask.green))
            } else { print("Waiting for a face…") }
        }
    }
} catch {
    fputs("ELF-MN1: \(error.localizedDescription). Close any other sensor reader.\n", stderr)
    exit(1)
}
