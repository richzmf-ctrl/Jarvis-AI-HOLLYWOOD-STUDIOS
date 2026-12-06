import UIKit
import JarvisCore

/// Live device capability, thermal, power and disk monitoring.
final class HardwareMonitor: ObservableObject {
    @Published private(set) var profile: HardwareProfile

    init() {
        profile = HardwareMonitor.detect()
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.profile = HardwareMonitor.detect() }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in self?.profile = HardwareMonitor.detect() }
    }

    static func machineIdentifier() -> String {
        var info = utsname(); uname(&info)
        return withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
    }

    static func detect() -> HardwareProfile {
        let pi = ProcessInfo.processInfo
        let thermal: HardwareProfile.ThermalState
        switch pi.thermalState { case .nominal: thermal = .nominal; case .fair: thermal = .fair; case .serious: thermal = .serious; case .critical: thermal = .critical; @unknown default: thermal = .fair }
        var free: UInt64 = 0
        if let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage { free = UInt64(max(0, v)) }
        let id = machineIdentifier()
        // iPhone15,2 and later (A16+) ship a 16-core Neural Engine; Apple Intelligence needs iPhone 15 Pro (iPhone16,1) or newer.
        let major = Int(id.replacingOccurrences(of: "iPhone", with: "").split(separator: ",").first ?? "") ?? 0
        return HardwareProfile(deviceModel: id, physicalMemoryBytes: pi.physicalMemory, processorCount: pi.activeProcessorCount,
                               hasNeuralEngine: major >= 11, supportsAppleIntelligence: LocalModels.foundationModelAvailable(),
                               freeDiskBytes: free, thermalState: thermal, lowPowerMode: pi.isLowPowerModeEnabled)
    }

    var summary: String {
        let p = profile
        return "\(p.deviceModel) · \(p.physicalMemoryBytes >> 30) GB RAM · \(p.processorCount) cores · Neural Engine: \(p.hasNeuralEngine ? "yes" : "no") · Apple Intelligence model: \(p.supportsAppleIntelligence ? "available" : "unavailable") · thermal \(p.thermalState.rawValue) · free \(p.freeDiskBytes >> 30) GB\(p.lowPowerMode ? " · Low Power" : "")"
    }
}
