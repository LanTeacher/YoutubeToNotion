import Foundation
import IOKit

enum MachineIdentifier {
    static func uuid() -> String {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        defer { IOObjectRelease(service) }
        guard service != 0 else { return "unknown" }
        let cfValue = IORegistryEntryCreateCFProperty(
            service,
            "IOPlatformUUID" as CFString,
            kCFAllocatorDefault,
            0
        )
        return (cfValue?.takeRetainedValue() as? String) ?? "unknown"
    }
}
