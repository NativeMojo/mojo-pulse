import Foundation
import IOBluetooth

/// One Bluetooth device currently paired with this Mac. A plain Sendable value
/// snapshotted from IOBluetooth so no framework type ever crosses an actor
/// boundary.
struct PairedBluetoothDevice: Sendable, Equatable, Identifiable {
    let name: String
    let address: String
    let connected: Bool
    /// What it says it is: phone, headphones, keyboard. 0 when it does not say.
    var major: UInt32 = 0, minor: UInt32 = 0
    /// How strong its signal is, while connected.
    var strength: Int?
    var lastUsed: Date?
    var id: String { address }
}

/// Reads the Mac's paired-Bluetooth registry via the classic IOBluetooth API
/// (no CoreBluetooth central-manager lifecycle to manage). Opt-in: enumerating
/// paired devices can prompt for Bluetooth access the first time, so it's gated
/// behind a Settings toggle and only called when the user has turned it on.
@MainActor
enum BluetoothInventory {
    /// Whether others can find this Mac now. macOS turns that on only while the
    /// Bluetooth settings are open. Nil when it cannot be read.
    static func isVisible() -> Bool? {
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOBluetoothPreferenceGetDiscoverableState") else { return nil }
        return unsafeBitCast(f, to: (@convention(c) () -> Int32).self)() != 0
    }

    /// How strong one connected device is right now.
    static func strength(_ address: String) -> Double? {
        guard let d = IOBluetoothDevice(addressString: address), d.isConnected() else { return nil }
        let raw = Int(d.rawRSSI()); return raw < 0 && raw > -127 ? Double(raw) : nil
    }

    static func pairedDevices() -> [PairedBluetoothDevice] {
        guard let raw = IOBluetoothDevice.pairedDevices() else { return [] }
        return raw.compactMap { entry in
            guard let device = entry as? IOBluetoothDevice else { return nil }
            let address = device.addressString ?? "—"
            let trimmed = device.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (trimmed?.isEmpty == false) ? trimmed! : address
            let on = device.isConnected(), raw = on ? Int(device.rawRSSI()) : 127
            return PairedBluetoothDevice(
                name: name,
                address: address,
                connected: on,
                major: UInt32(device.deviceClassMajor), minor: UInt32(device.deviceClassMinor),
                strength: raw < 0 && raw > -127 ? raw : nil,
                lastUsed: device.recentAccessDate()
            )
        }
    }
}
