import Foundation
import MN1

private extension Viewpoint {
    init(_ p: MN1Position) { self.init(x: p.x, y: p.y, z: p.z) }
    var position: MN1Position { MN1Position(x: x, y: y, z: z) }
}

/// A copy of the latest sensor state. A nonzero rate can coexist with no face.
public struct TrackingSnapshot: Sendable {
    fileprivate var raw: MN1StreamState
    public var rate: Float { raw.rate }
    public var error: MN1Error? { raw.error < 0 ? MN1Error(raw.error) : nil }
    public var hasFace: Bool {
        var pose = raw.pose
        return mn1_pose_is_current(&pose, mn1_now()) != 0
    }
    public var lastUpdate: Double? { raw.pose.updated > 0 ? raw.pose.updated : nil }

    fileprivate init(_ state: MN1StreamState) { raw = state }

    /// Use for replay or a separate source of measured eye positions.
    public init(left: Viewpoint, right: Viewpoint, velocity: SIMD3<Float> = .zero,
                time: Double = mn1_now()) {
        raw = MN1StreamState()
        raw.pose.head = MN1Position(x: (left.x + right.x)/2, y: (left.y + right.y)/2, z: (left.z + right.z)/2)
        raw.pose.span = MN1Position(x: right.x - left.x, y: right.y - left.y, z: right.z - left.z)
        raw.pose.velocity = MN1Position(x: velocity.x, y: velocity.y, z: velocity.z)
        raw.pose.updated = time
    }
}

/// Own one instance. Its worker retries missing, busy or stalled USB connections.
/// Serialize calls to snapshot and close on the owning thread.
public final class EyeStream {
    private var stream: OpaquePointer?
    public init() throws {
        let status = mn1_stream_start(&stream)
        guard status == 0 else { throw MN1Error(status) }
    }
    public func snapshot() -> TrackingSnapshot {
        TrackingSnapshot(mn1_stream_snapshot(stream, nil))
    }
    public func close() {
        mn1_stream_stop(stream)
        stream = nil
    }
    deinit { close() }
}

public struct StereoFrame: Sendable {
    fileprivate let raw: MN1StereoFrame
    /// Bind this value directly to a Metal buffer of type MN1AdaptiveMask.
    public var mask: MN1AdaptiveMask
    public var head: Viewpoint { Viewpoint(raw.head) }
    public var leftEye: Viewpoint { Viewpoint(raw.eyes.left) }
    public var rightEye: Viewpoint { Viewpoint(raw.eyes.right) }
    public var leftCamera: Viewpoint { Viewpoint(raw.cameras.left) }
    public var rightCamera: Viewpoint { Viewpoint(raw.cameras.right) }
    public var factor: Float { raw.factor }
    public var tracking: Bool { raw.tracking != 0 }

    /// Bits 0, 1 and 2 select the right eye for red, green and blue.
    public func rightChannels(x: Int32, y: Int32) throws -> UInt8 {
        var copy = mask
        let result = mn1_adaptive_channels(&copy, x, y)
        guard result >= 0 else { throw MN1Error(result) }
        return UInt8(result)
    }
    /// Project a vertex with soft disparity limiting. Output is in panel mm.
    public func limitedProjection(of point: Viewpoint) throws -> (left: Viewpoint, right: Viewpoint) {
        var pair = MN1Eyes()
        let status = mn1_limit_disparity(raw.cameras, point.position, &pair)
        guard status == 0 else { throw MN1Error(status) }
        return (Viewpoint(pair.left), Viewpoint(pair.right))
    }
}

/// Keep this state across frames, including frames with no visible face.
public struct AdaptiveStereo {
    private var state = MN1ViewState()
    public var follows = true
    public var fixedDistance: Float = 400
    public var strength: Float = 1
    public var depth: Float = 0
    public var halfDepth: Float = 0
    public var phase: Float = 0
    public init() {}

    public mutating func frame(_ snapshot: TrackingSnapshot? = nil,
                               at time: Double = mn1_now()) throws -> StereoFrame {
        guard phase.isFinite else { throw MN1Error(-EINVAL) }
        var pose = snapshot?.raw.pose ?? MN1Pose()
        var raw = MN1StereoFrame(), mask = MN1AdaptiveMask()
        let options = MN1ViewOptions(fixed_distance_mm: fixedDistance, strength: strength,
                                     depth_mm: depth, half_depth_mm: halfDepth, follows: follows ? 1 : 0)
        let status = mn1_update_view(&state, &pose, time, options, &raw)
        guard status == 0 else { throw MN1Error(status) }
        let result = mn1_adaptive_mask(raw.eyes, phase, &mask)
        guard result == 0 else { throw MN1Error(result) }
        return StereoFrame(raw: raw, mask: mask)
    }

    public static var sceneKitModifier: String { String(cString: mn1_scenekit_modifier()) }
}
