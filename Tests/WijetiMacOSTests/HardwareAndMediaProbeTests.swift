import Foundation
import XCTest
@testable import WijetiMacOS

final class HardwareAndMediaProbeTests: XCTestCase {
    func testSMCKeyDataMatchesAppleCABIStructLayout() {
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.stride, 80)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.pLimitData), 12)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.keyInfo), 28)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.result), 40)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.status), 41)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.data8), 42)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.data32), 44)
        XCTAssertEqual(MemoryLayout<FanSpeedReader.SMCKeyData>.offset(of: \FanSpeedReader.SMCKeyData.bytes), 48)
    }

    func testDecodeNumberDecodesLittleEndianFloatAndFixedPoint() throws {
        let rpm: Float = 2500.0
        let fltBytes = withUnsafeBytes(of: rpm.bitPattern.littleEndian) { Array($0) }
        let decodedFlt = try XCTUnwrap(
            FanSpeedReader.decodeNumber(dataType: FanSpeedReader.fourCharCode("flt "), bytes: fltBytes)
        )
        XCTAssertEqual(decodedFlt, 2500.0, accuracy: 0.01)

        // fpe2: 2000 rpm = 8000 = 0x1F40 big-endian unsigned quarter-steps
        let decodedFpe2 = try XCTUnwrap(
            FanSpeedReader.decodeNumber(dataType: FanSpeedReader.fourCharCode("fpe2"), bytes: [0x1F, 0x40])
        )
        XCTAssertEqual(decodedFpe2, 2000.0, accuracy: 0.01)

        // sp78: 45.5 C = 45 * 256 + 128 = 0x2D80 big-endian signed / 256
        let decodedSp78 = try XCTUnwrap(
            FanSpeedReader.decodeNumber(dataType: FanSpeedReader.fourCharCode("sp78"), bytes: [0x2D, 0x80])
        )
        XCTAssertEqual(decodedSp78, 45.5, accuracy: 0.01)
    }

    func testNowPlayingProcessCollectorDrainsOver64KBWithoutDeadlock() {
        let data = NowPlayingProbe.runProcessCollectingStdout(
            executable: URL(fileURLWithPath: "/usr/bin/head"),
            arguments: ["-c", "131072", "/dev/zero"],
            timeout: 2.0
        )
        XCTAssertEqual(data?.count, 131_072)
    }
}
