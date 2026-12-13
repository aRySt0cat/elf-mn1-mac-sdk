import XCTest
import ELFMN1

final class AdaptiveTests: XCTestCase {
    func testTrackingAndLoss() throws {
        var view = AdaptiveStereo()
        let sample = TrackingSnapshot(left: Viewpoint(x: -32, z: 420), right: Viewpoint(x: 32, z: 420),
                                      velocity: SIMD3(150, 0, 0), time: 1)
        let frame = try view.frame(sample, at: 1.01)
        XCTAssertTrue(frame.tracking)
        XCTAssertGreaterThan(frame.head.x, 1)
        XCTAssertEqual(frame.rightEye.x - frame.leftEye.x, 64, accuracy: 0.001)
        XCTAssertLessThan(frame.rightCamera.x - frame.leftCamera.x, 64)
        for i in 1...24 { _ = try view.frame(sample, at: 1.01 + Double(i)/60) }
        let lost = try view.frame(sample, at: 1.5)
        XCTAssertFalse(lost.tracking)
        XCTAssertEqual(lost.leftCamera, lost.rightCamera)
        XCTAssertThrowsError(try view.frame(sample, at: 1))
    }
    func testPhysicalVsVirtual() throws {
        var view = AdaptiveStereo()
        view.follows = false
        let a = try view.frame(at: 1)
        view.strength = 0.5
        let b = try view.frame(at: 2)
        XCTAssertEqual(a.rightEye, b.rightEye)
        XCTAssertEqual(a.rightCamera.x, b.rightCamera.x * 2)
        XCTAssertEqual(MemoryLayout.size(ofValue: a.mask), 56)
        XCTAssertFalse(AdaptiveStereo.sceneKitModifier.isEmpty)
        let p = try a.limitedProjection(of: Viewpoint(y: 48, z: 28))
        XCTAssertLessThan(abs(p.left.x - p.right.x), 0.34)
        view.phase = 0.5
        let swap = try view.frame(at: 3)
        for x: Int32 in [0, 514, 1079] {
            let bits = try a.rightChannels(x: x, y: 1723)
            XCTAssertEqual(bits, try b.rightChannels(x: x, y: 1723))
            XCTAssertEqual(bits ^ 7, try swap.rightChannels(x: x, y: 1723))
        }
        XCTAssertThrowsError(try a.rightChannels(x: -1, y: 0))
    }
}
