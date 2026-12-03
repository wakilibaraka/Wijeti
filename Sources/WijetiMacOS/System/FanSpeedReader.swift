import Foundation
import IOKit

/// Reads fan speed from the System Management Controller.
///
/// A fan is not a universal Mac component: fanless MacBooks have no keys at all, and Apple silicon
/// does not publish fan RPM through the SMC's `F0Ac` key. `nil` is therefore the honest answer on
/// most modern Macs and must render as "—", never as "0 rpm".
///
/// The struct layouts below mirror `SMCKeyData_t` from Apple's `SMC.h`. Nothing is forced: a failed
/// open, a failed key lookup or an unexpected data type all return `nil`.
final class FanSpeedReader {
    static let shared = FanSpeedReader()

    /// The index Apple's SMC driver uses for the key-data call.
    private static let kernelIndexSMC: UInt32 = 2
    private static let commandReadBytes: UInt8 = 5
    private static let commandReadKeyInfo: UInt8 = 9

    private var connection: io_connect_t = 0

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    /// The first fan's actual speed in RPM, or `nil` when this Mac does not publish one.
    func currentRPM() -> Double? {
        for key in ["F0Ac", "F1Ac", "F2Ac"] {
            if let value = readNumber(key), value > 0 { return value }
        }
        return nil
    }

    // MARK: - SMC plumbing

    struct SMCVersion {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    struct SMCPLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    struct SMCKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var padding0: UInt8 = 0
        var padding1: UInt8 = 0
        var padding2: UInt8 = 0
    }

    struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCVersion()
        var pLimitData = SMCPLimitData()
        var keyInfo = SMCKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    private func openIfNeeded() -> Bool {
        if connection != 0 { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS && connection != 0
    }

    private func call(_ input: inout SMCKeyData, _ output: inout SMCKeyData) -> kern_return_t {
        var outputSize = MemoryLayout<SMCKeyData>.stride
        return IOConnectCallStructMethod(
            connection,
            Self.kernelIndexSMC,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outputSize
        )
    }

    static func fourCharCode(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    /// The key's type tag and byte width.
    private func keyInfo(_ code: UInt32) -> (dataType: UInt32, size: UInt32)? {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = code
        input.data8 = Self.commandReadKeyInfo
        guard call(&input, &output) == KERN_SUCCESS, output.result == 0 else { return nil }
        let size = output.keyInfo.dataSize
        guard size > 0, size <= 32 else { return nil }
        return (output.keyInfo.dataType, size)
    }

    private func rawBytes(_ code: UInt32, size: UInt32) -> [UInt8]? {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = code
        input.keyInfo.dataSize = size
        input.data8 = Self.commandReadBytes
        guard call(&input, &output) == KERN_SUCCESS, output.result == 0 else { return nil }
        return withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(size))) }
    }

    /// Decodes the three encodings fans actually use: `flt ` (little-endian float), `fpe2` (fixed
    /// point, quarter steps) and `sp78` (signed fixed point, 1/256 steps).
    static func decodeNumber(dataType: UInt32, bytes: [UInt8]) -> Double? {
        switch dataType {
        case fourCharCode("flt "):
            guard bytes.count >= 4 else { return nil }
            let raw = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let value = Float(bitPattern: raw)
            return value.isFinite ? Double(value) : nil
        case fourCharCode("fpe2"):
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case fourCharCode("sp78"):
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(raw) / 256
        default:
            return nil
        }
    }

    private func readNumber(_ key: String) -> Double? {
        guard openIfNeeded() else { return nil }
        let code = Self.fourCharCode(key)
        guard let info = keyInfo(code), let bytes = rawBytes(code, size: info.size) else { return nil }
        return Self.decodeNumber(dataType: info.dataType, bytes: bytes)
    }
}
