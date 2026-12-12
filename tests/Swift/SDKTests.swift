import simd
import CoreGraphics
import XCTest
import ELFMN1
import MN1

final class SDKTests: XCTestCase {
    func testViewport() throws {
        XCTAssertEqual(try Panel.viewport(), CGRect(x: 1380, y: 0, width: 1080, height: 2160))
        XCTAssertThrowsError(try Panel.viewport(width: 20))
    }

    func testMask() throws {
        let normal = try Viewpoint().mask()
        let reversed = try Viewpoint().mask(phase: 0.5)
        XCTAssertNotEqual(normal, try Viewpoint(x: 60).mask())
        XCTAssertThrowsError(try Viewpoint(z: 0).mask())
        XCTAssertEqual(MemoryLayout<StereoMask>.stride, MemoryLayout<MN1Mask>.stride)
        for y: UInt32 in [0, 509, 2159] {
            for x: UInt32 in [0, 351, 1079] {
                XCTAssertNotEqual(normal.isRight(x: x, y: y, channel: normal.green),
                                  reversed.isRight(x: x, y: y, channel: reversed.green))
            }
        }
    }

    func testProjection() throws {
        let eye = Viewpoint(x: -31.5)
        let clip = try eye.projection() * SIMD4<Float>(31.5, 0, -380, 1)
        XCTAssertEqual(clip.x / clip.w, 0, accuracy: 0.0001)
        XCTAssertThrowsError(try eye.projection(near: 12, far: 10))
    }
}
