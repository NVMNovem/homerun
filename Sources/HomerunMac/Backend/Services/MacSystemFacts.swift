import Darwin
import Foundation
import HomerunCore
import IOKit.ps
import Virtualization

/// Gathers ``SystemFacts`` on this Mac. The agent adds what only it knows (configuration,
/// credential, environments).
public enum MacSystemFacts {
    public static func gather(paths: HomerunPaths) -> SystemFacts {
        let fm = FileManager.default
        let free = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage).flatMap { $0 } ?? 0
        return SystemFacts(
            macOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            isAppleSilicon: sysctlInt("hw.optional.arm64") == 1,
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            freeDiskBytes: UInt64(max(0, free)),
            kernelPresent: fm.fileExists(atPath: paths.kernel.path),
            initfsPresent: fm.fileExists(atPath: paths.initfs.path),
            helperPresent: fm.isExecutableFile(atPath: paths.helper.path),
            environments: [:],
            agentReachable: false,
            credential: .none,
            onBattery: onBattery,
            rosettaInstalled: rosettaForLinuxInstalled,
            batteryPercent: batteryPercent)
    }

    /// Rosetta for Linux VMs, which is what X64 environments use. macOS can have it without Rosetta
    /// for Mac apps, so this asks the framework that shares it into the VM.
    static var rosettaForLinuxInstalled: Bool { VZLinuxRosettaDirectoryShare.availability == .installed }

    public static var performanceCores: Int { sysctlInt("hw.perflevel0.physicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount }

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    public static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }

    /// Charge of the built-in battery, 0 to 100; nil on a Mac without one.
    public static var batteryPercent: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return current * 100 / maximum
        }
        return nil
    }
}
