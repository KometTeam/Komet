#if !KOMET_APPSTORE
import CoreBluetooth
import Foundation

final class KometSignerBleScanner: NSObject, CBCentralManagerDelegate {
    var onEvent: (([String: Any]) -> Void)?

    private var manager: CBCentralManager?
    private var active = false
    private var seen = Set<String>()

    func start() {
        active = true
        seen.removeAll()
        if manager == nil {
            manager = CBCentralManager(delegate: self, queue: nil)
        } else if manager?.state == .poweredOn {
            scan()
        }
    }

    func stop() {
        active = false
        manager?.stopScan()
    }

    private func scan() {
        guard active, manager?.state == .poweredOn else { return }
        manager?.scanForPeripherals(
            withServices: [KometSignerBluetooth.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            central.stopScan()
            return
        }
        scan()
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let id = peripheral.identifier.uuidString
        guard !seen.contains(id) else { return }
        seen.insert(id)
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "Komet"
        onEvent?(["type": "ble", "id": id, "name": name])
    }
}
#endif
