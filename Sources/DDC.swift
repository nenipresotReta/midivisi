// DDC/CI brightness control for external displays (Apple Silicon, IOAVService)
import Foundation
import IOKit

@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ dataAddress: UInt32, _ buf: UnsafeMutableRawPointer, _ len: UInt32) -> IOReturn
@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ offset: UInt32, _ buf: UnsafeMutableRawPointer, _ len: UInt32) -> IOReturn

final class DDCDisplay {
    let name: String      // display name; duplicates get " #2"
    let service: CFTypeRef
    let queue: DispatchQueue
    var maxValue = 100

    init(name: String, service: CFTypeRef) {
        self.name = name
        self.service = service
        self.queue = DispatchQueue(label: "ddc.\(name)")
    }

    /// Read a VCP code; returns (current, max)
    func read(_ vcp: UInt8 = 0x10) -> (Int, Int)? {
        var req: [UInt8] = [0x82, 0x01, vcp, 0]
        req[3] = 0x6E ^ 0x51 ^ req[0] ^ req[1] ^ req[2]
        for _ in 0..<3 {
            _ = IOAVServiceWriteI2C(service, 0x37, 0x51, &req, UInt32(req.count))
            usleep(40_000)
            var reply = [UInt8](repeating: 0, count: 12)
            if IOAVServiceReadI2C(service, 0x37, 0x51, &reply, 12) == kIOReturnSuccess,
               reply[2] == 0x02, reply[4] == vcp {
                let mx = Int(reply[6]) << 8 | Int(reply[7])
                let cur = Int(reply[8]) << 8 | Int(reply[9])
                if mx > 0 { maxValue = mx }
                return (cur, mx)
            }
            usleep(40_000)
        }
        return nil
    }

    @discardableResult
    func write(_ value: Int, vcp: UInt8 = 0x10) -> Bool {
        let v = UInt16(max(0, min(value, 0xFFFF)))
        var data: [UInt8] = [0x84, 0x03, vcp, UInt8(v >> 8), UInt8(v & 0xFF), 0]
        data[5] = 0x6E ^ 0x51 ^ data[0] ^ data[1] ^ data[2] ^ data[3] ^ data[4]
        var ok = false
        for _ in 0..<2 {
            if IOAVServiceWriteI2C(service, 0x37, 0x51, &data, UInt32(data.count)) == kIOReturnSuccess { ok = true }
            usleep(10_000)
        }
        return ok
    }

    // For faders: keep only the latest value and write serially so I2C never backs up
    private var pending: Int?
    private var busy = false
    private let lock = NSLock()
    func setPercentAsync(_ pct: Int) {
        lock.lock(); pending = pct; let start = !busy; busy = true; lock.unlock()
        guard start else { return }
        queue.async {
            while true {
                self.lock.lock()
                guard let p = self.pending else { self.busy = false; self.lock.unlock(); return }
                self.pending = nil
                self.lock.unlock()
                self.write(p * self.maxValue / 100)
                usleep(30_000)
            }
        }
    }

    /// All external displays that answer DDC
    static func all() -> [DDCDisplay] {
        var result: [DDCDisplay] = []
        var iter = io_iterator_t()
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var lastName: String?
        var counts: [String: Int] = [:]
        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            var nameBuf = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &nameBuf)
            let cls = String(cString: nameBuf)
            if cls == "AppleCLCD2" || cls == "IOMobileFramebufferShim" {
                if let attrs = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                   let prod = attrs["ProductAttributes"] as? [String: Any],
                   let n = prod["ProductName"] as? String {
                    lastName = n
                } else {
                    lastName = nil
                }
            } else if cls == "DCPAVServiceProxy" {
                let loc = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                guard loc == "External", let base = lastName,
                      let svc = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
                counts[base, default: 0] += 1
                let name = counts[base]! > 1 ? "\(base) #\(counts[base]!)" : base
                result.append(DDCDisplay(name: name, service: svc))
                lastName = nil
            }
        }
        return result
    }
}
