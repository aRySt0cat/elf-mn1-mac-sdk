import CoreGraphics
import Foundation
import MN1
import simd

public struct MN1Error: LocalizedError, Sendable {
    public let code: Int32
    public var errorDescription: String? { String(cString: strerror(code)) }
    init(_ status: Int32) { code = -status }
}

/// Millimetres from the centre of the vertical display, +X right, +Y up, +Z toward the viewer.
public struct Viewpoint: Equatable, Sendable {
    public var x, y, z: Float
    public init(x: Float = 0, y: Float = 0, z: Float = 380) {
        self.x = x; self.y = y; self.z = z
    }

    /// Off-axis Metal projection for one eye. World coordinates are in mm.
    /// Translate by minus the eye position before applying this matrix.
    public func projection(near: Float = 1, far: Float = 2000) throws -> simd_float4x4 {
        var result = MN1Projection()
        let status = mn1_eye_projection(MN1Position(x: x, y: y, z: z), near, far, 1, &result)
        guard status == 0 else { throw MN1Error(status) }
        return withUnsafeBytes(of: result.m) { $0.loadUnaligned(as: simd_float4x4.self) }
    }

    /// A phase of 0.5 exchanges the left and right views.
    public func mask(phase: Float = 0) throws -> StereoMask {
        var optical = MN1Optics(), result = MN1Mask()
        let status = mn1_view_optics(MN1Position(x: x, y: y, z: z), phase, &optical)
        guard status == 0 else { throw MN1Error(status) }
        let packed = mn1_pack_optics(&optical, &result)
        guard packed == 0 else { throw MN1Error(packed) }
        return StereoMask(stepX: result.step_x, stepY: result.step_y, red: result.red,
                          green: result.green, blue: result.blue)
    }
}

/// Fixed-point mask. Pixel coordinates start at the top left of the panel area.
@frozen public struct StereoMask: Equatable, Sendable {
    public let stepX, stepY, red, green, blue: UInt32
    public func isRight(x: UInt32, y: UInt32, channel: UInt32) -> Bool {
        let p = x &* stepX &+ y &* stepY &+ channel &+ 0x40000000
        return p >= 0x80000000
    }
}

public enum Panel {
    public static var activeDisplayID: UInt32? {
        let id = mn1_active_display()
        return id == 0 ? nil : id
    }

    public static func viewport(width: Int32 = 3840, height: Int32 = 2160) throws -> CGRect {
        var rect = MN1PixelRect()
        let status = mn1_panel_viewport(width, height, &rect)
        guard status == 0 else { throw MN1Error(status) }
        return CGRect(x: Int(rect.x), y: Int(rect.y), width: Int(rect.width), height: Int(rect.height))
    }
}

/// One reader owns IF3. Opening and reading can block, so use a background thread.
/// Release the instance or call close() to let the viewer use the sensor again.
public final class HeadTracker {
    private var handle: OpaquePointer?
    private var filter = MN1Filter()
    private var lastPosition: Viewpoint?
    private var lastUpdate = -Double.infinity

    public init() throws {
        let status = mn1_tracker_open(&handle)
        guard status == 0 else { throw MN1Error(status) }
    }

    public func close() {
        if let handle { mn1_tracker_close(handle) }
        handle = nil
    }

    deinit { close() }

    /// Returns nil while acquiring or after 180 ms without a usable sample.
    public func read(timeoutMilliseconds: Int32 = 35) throws -> Viewpoint? {
        guard let handle else { throw MN1Error(-EBADF) }
        var sample = MN1Sample(), input = MN1Position(), position = MN1Position()
        let count = mn1_tracker_read(handle, &sample, timeoutMilliseconds)
        guard count >= 0 else { throw MN1Error(count) }
        let now = ProcessInfo.processInfo.systemUptime
        if count > 0, mn1_sample_position(&sample, &input) == 1,
           mn1_filter_position(&filter, input, now, &position) == 1 {
            lastPosition = Viewpoint(x: position.x, y: position.y, z: position.z)
            lastUpdate = now
        }
        return now - lastUpdate <= 0.18 ? lastPosition : nil
    }
}
