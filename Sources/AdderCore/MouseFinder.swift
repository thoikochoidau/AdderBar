import Foundation
import IOKit.hid

/// Watches for the mouse on every connection it can use. Listing devices needs no permission.
@MainActor
public final class MouseFinder {
    public struct Found: Equatable {
        public let kind: LinkKind
        let device: IOHIDDevice
        let bluetoothID: UUID?
    }

    private static let vendor = 0x1532
    private static let products: [Int: LinkKind] = [0x007C: .cable, 0x007D: .receiver, 0x008E: .bluetooth]

    public var onChange: (() -> Void)?
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var devices: [IOHIDDevice] = []

    public init() {
        let matches = Self.products.keys.map { [kIOHIDVendorIDKey: Self.vendor, kIOHIDProductIDKey: $0] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            let finder = Unmanaged<MouseFinder>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { finder.added(device) }
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            let finder = Unmanaged<MouseFinder>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { finder.removed(device) }
        }, me)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func added(_ device: IOHIDDevice) {
        guard !devices.contains(device), describe(device) != nil else { return }
        devices.append(device)
        onChange?()
    }
    private func removed(_ device: IOHIDDevice) {
        let before = devices.count
        devices.removeAll { $0 == device }
        if devices.count != before { onChange?() }
    }

    private func describe(_ device: IOHIDDevice) -> Found? {
        func int(_ key: String) -> Int { IOHIDDeviceGetProperty(device, key as CFString) as? Int ?? 0 }
        guard let kind = Self.products[int(kIOHIDProductIDKey)] else { return nil }
        if kind == .bluetooth {
            guard let id = (IOHIDDeviceGetProperty(device, "PhysicalDeviceUniqueID" as CFString) as? String).flatMap(UUID.init) else { return nil }
            return Found(kind: kind, device: device, bluetoothID: id)
        }
        // USB shows several interfaces; only one takes 90-byte feature reports.
        guard int(kIOHIDMaxFeatureReportSizeKey) >= Report.length else { return nil }
        return Found(kind: kind, device: device, bluetoothID: nil)
    }

    /// The way the mouse is connected now. The receiver stays visible while the mouse is on
    /// Bluetooth, so it comes last.
    public var best: Found? {
        let found = devices.compactMap(describe)
        return found.first { $0.kind == .cable } ?? found.first { $0.kind == .bluetooth } ?? found.first
    }

    public static func open(_ found: Found) throws -> MouseLink {
        if let id = found.bluetoothID { return BluetoothLink(channel: BluetoothChannel(target: id)) }
        return USBLink(kind: found.kind, channel: try HIDChannel(device: found.device, wireless: found.kind == .receiver))
    }

    public static var inputPermission: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    /// Adds the app to System Settings and shows the system prompt the first time.
    @discardableResult public static func requestInputPermission() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
}
