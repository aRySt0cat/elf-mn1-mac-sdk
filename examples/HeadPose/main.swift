import Foundation
import ELFMN1

do {
    print("Panel:", try Panel.viewport())
    var stereo = AdaptiveStereo()
    stereo.halfDepth = 30  // Scene spans Z = -30 ... +30 mm.
    if CommandLine.arguments.contains("--offline") {
        stereo.follows = false
        let frame = try stereo.frame()
        print("Fixed view, centre RGB bits:", try frame.rightChannels(x: 540, y: 1080))
    } else {
        let stream = try EyeStream()
        defer { stream.close() }
        let start = ProcessInfo.processInfo.systemUptime
        var next = start
        while ProcessInfo.processInfo.systemUptime - start < 5 {
            let sample = stream.snapshot()
            let frame = try stereo.frame(sample)
            let now = ProcessInfo.processInfo.systemUptime
            if now >= next {
                next = now + 0.25
                if let error = sample.error { print("Retrying USB:", error.localizedDescription) }
                else if frame.tracking {
                    let p = frame.head
                    print(String(format: "x %+.1f  y %+.1f  z %.1f mm   stereo %.2f   %.0f Hz",
                                 p.x, p.y, p.z, frame.factor, sample.rate))
                } else { print("Waiting for a face…") }
            }
            Thread.sleep(forTimeInterval: 1.0 / 60)  // Use your draw callback in a GUI.
        }
    }
} catch {
    fputs("ELF-MN1: \(error.localizedDescription)\n", stderr)
    exit(1)
}
