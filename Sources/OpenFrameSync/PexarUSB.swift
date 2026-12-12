import Foundation
import IOKit

enum PexarUSB {
    case transferOff
    case transferOn
    case absent

    static func detectedMode() -> Self {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator
        ) == KERN_SUCCESS else { return .absent }
        defer { IOObjectRelease(iterator) }

        var foundTransferOff = false
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            guard property("idVendor", on: device) as? NSNumber == 0x0e8d,
                  property("USB Product Name", on: device) as? String == "Pexar Frame" else { continue }
            switch property("idProduct", on: device) as? NSNumber {
            case 0x200b: return .transferOn
            case 0x2008: foundTransferOff = true
            default: break
            }
        }
        return foundTransferOff ? .transferOff : .absent
    }

    private static func property(_ key: String, on device: io_service_t) -> Any? {
        IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}
