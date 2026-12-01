#if !KOMET_APPSTORE
// Komet — Copyright (C) 2026 inukaasith. GPL-3.0, see LICENSE.
// Ported from TwinDesk ios/TwinDesk/Core/SignerFeature.swift invite flow.
import CoreBluetooth
import Foundation
import Security
import UIKit

final class KometSignerBluetooth: NSObject, CBPeripheralManagerDelegate {
    static let serviceUUID = CBUUID(string: "6B6F6D65-7421-4F4E-9C1D-494F53494E53")
    static let version: UInt8 = 1

    var onEvent: (([String: Any]) -> Void)?

    private var manager: CBPeripheralManager?
    private var nonce: Data?
    private var active = false
    private var stateText = "unknown"

    var invite: [String: Any] {
        var value: [String: Any] = [
            "active": active,
            "state": stateText,
            "name": Self.localName,
            "service": Self.serviceUUID.uuidString
        ]
        if let nonce = nonce, active {
            value["nonce"] = nonce.base64EncodedString()
        }
        return value
    }

    static var localName: String {
        let identifier = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        let hex = identifier.replacingOccurrences(of: "-", with: "").lowercased()
        return "Komet-" + String(hex.prefix(8))
    }

    func start() {
        active = true
        if nonce == nil {
            nonce = Self.randomNonce()
        }
        if manager == nil {
            manager = CBPeripheralManager(delegate: self, queue: nil, options: nil)
        }
        if let manager = manager {
            stateText = Self.text(manager.state)
            if manager.state == .poweredOn {
                advertise()
            }
        }
        emitInvite()
    }

    func stop() {
        active = false
        nonce = nil
        manager?.stopAdvertising()
        emitInvite()
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        stateText = Self.text(peripheral.state)
        if active {
            if peripheral.state == .poweredOn {
                advertise()
            } else {
                peripheral.stopAdvertising()
            }
        }
        emitInvite()
    }

    private func advertise() {
        guard active, let nonce = nonce, manager?.state == .poweredOn else { return }
        let serviceData = Data([Self.version]) + nonce
        let advertisement: [String: Any] = [
            CBAdvertisementDataServiceUUIDsKey: [Self.serviceUUID],
            CBAdvertisementDataServiceDataKey: [Self.serviceUUID: serviceData]
        ]
        manager?.startAdvertising(advertisement)
    }

    private func emitInvite() {
        let value = invite
        if Thread.isMainThread {
            onEvent?(value)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onEvent?(value)
            }
        }
    }

    private static func randomNonce() -> Data? {
        var bytes = [UInt8](repeating: 0, count: 8)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return Data(bytes)
    }

    private static func text(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "poweredOn"
        case .poweredOff: return "poweredOff"
        case .unauthorized: return "unauthorized"
        case .unsupported: return "unsupported"
        case .resetting: return "resetting"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }
}
#endif
