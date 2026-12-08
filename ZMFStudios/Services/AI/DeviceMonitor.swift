import Foundation
import UIKit
import os

/// Thermal, memory and storage telemetry used to gate heavy jobs.
@Observable
final class DeviceMonitor {
    var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    var availableMemoryMB: Double = 0
    var freeStorageGB: Double = 0
    var lowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() })
    }

    func refresh() {
        thermalState = ProcessInfo.processInfo.thermalState
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        availableMemoryMB = Double(os_proc_available_memory()) / 1_048_576
        if let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let cap = values.volumeAvailableCapacityForImportantUsage {
            freeStorageGB = Double(cap) / 1_073_741_824
        }
    }

    var thermalLabel: String {
        switch thermalState {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious — heavy jobs paused"
        case .critical: "Critical — heavy jobs paused"
        @unknown default: "Unknown"
        }
    }
    var canRunHeavyJob: Bool { thermalState == .nominal || thermalState == .fair }

    var totalMemoryGB: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 }
    var deviceModel: String {
        var sys = utsname(); uname(&sys)
        return withUnsafePointer(to: &sys.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
    }
}
