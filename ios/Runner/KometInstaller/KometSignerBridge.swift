#if !KOMET_APPSTORE
// Komet — Copyright (C) 2026 inukaasith. GPL-3.0, see LICENSE.
// Ported from TwinDesk ios/TwinDesk/Core/SignerFeature.swift.
import Flutter
import Foundation
import UIKit

final class KometSignerBridge: NSObject {
    static let methodChannel = "ru.komet.app/ios_signer"
    static let eventChannel = "ru.komet.app/ios_signer_events"

    private let transport = KometSignerTransport()
    private let bluetooth = KometSignerBluetooth()
    private let scanner = KometSignerBleScanner()
    private var sink: FlutterEventSink?
    private var exportSeal: KometSignerSeal?

    override init() {
        super.init()
        transport.onEvent = { [weak self] event in self?.emit(event) }
        bluetooth.onEvent = { [weak self] event in
            guard let self = self else { return }
            var value = event
            value["type"] = "invite"
            self.emit(value)
        }
        scanner.onEvent = { [weak self] event in self?.emit(event) }
    }

    func attach(_ sink: FlutterEventSink?) {
        self.sink = sink
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "status":
            result(status())
        case "facts":
            result(facts())
        case "exportState":
            exportState(arguments, result: result)
        case "importState":
            importState(arguments, result: result)
        case "signOut":
            signOut(arguments, result: result)
        case "connect":
            connect(arguments, result: result)
        case "disconnect":
            transport.disconnect()
            result(nil)
        case "discover":
            transport.discover()
            result(nil)
        case "startInvite":
            bluetooth.start()
            result(bluetooth.invite)
        case "stopInvite":
            bluetooth.stop()
            result(bluetooth.invite)
        case "startBleScan":
            scanner.start()
            result(nil)
        case "stopBleScan":
            scanner.stop()
            result(nil)
        case "startSign":
            startSign(arguments, result: result)
        case "submitBox":
            submitBox(arguments, result: result)
        case "stopSign":
            transport.stopSign()
            result(nil)
        case "want":
            transport.want((arguments["what"] as? String) ?? "state")
            result(nil)
        case "setAutomation":
            let settings = KometSignerAutomationSettings(
                dictionary: arguments) ?? KometSignerAutomationSettings()
            transport.updateAutomation(settings)
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func status() -> [String: Any] {
        let facts = self.facts()
        let transport = self.transport.snapshot()
        return [
            "signedIn": facts["signedIn"] ?? false,
            "email": facts["email"] ?? "",
            "until": facts["until"] ?? 0,
            "connected": transport["connected"] ?? false,
            "connection": transport["state"] ?? "idle",
            "running": transport["running"] ?? false,
            "desktop": transport["desktop"] ?? "",
            "helperVersion": transport["helperVersion"] ?? "",
            "beacon": transport["beacon"] ?? NSNull(),
            "invite": bluetooth.invite,
            "installedByComputer": KometSignerVault.installedByComputer,
            "automation": transport.snapshot()["automation"] ?? [String: Any]()
        ]
    }

    private func facts() -> [String: Any] {
        let facts = KometSignerVault.facts
        return ["signedIn": facts.signedIn, "email": facts.email, "until": facts.until]
    }

    private func exportState(_ arguments: [String: Any], result: @escaping FlutterResult) {
        guard let helperPublicKey = arguments["helperPub"] as? String,
              let seal = KometSignerSeal(helperKey: helperPublicKey) else {
            result(FlutterError(code: "BAD_KEY", message: "The helper public key is invalid", details: nil))
            return
        }
        let facts = KometSignerVault.facts
        let package = KometSignerExportPackage(state: KometSignerVault.state,
                                               email: facts.email,
                                               expiresAt: facts.until)
        guard let data = try? JSONEncoder().encode(package),
              let box = seal.seal(data: data) else {
            result(FlutterError(code: "BAD_STATE", message: "The signing state could not be sealed", details: nil))
            return
        }
        exportSeal = seal
        result(["pub": seal.publicKey, "box": box])
    }

    private func importState(_ arguments: [String: Any], result: @escaping FlutterResult) {
        guard let box = arguments["box"] as? String, let seal = exportSeal else {
            result(FlutterError(code: "NO_EXPORT", message: "Export the state first", details: nil))
            return
        }
        guard let data = seal.open(box: box) else {
            result(FlutterError(code: "BAD_BOX", message: "The sealed state could not be opened", details: nil))
            return
        }
        let package = try? JSONDecoder().decode(KometSignerExportPackage.self, from: data)
        let state = package?.state ?? (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        guard !state.isEmpty else {
            result(FlutterError(code: "BAD_STATE", message: "The sealed state is empty", details: nil))
            return
        }
        KometSignerVault.save(state: state)
        let facts = self.facts()
        emit(["type": "status", "signedIn": facts["signedIn"] ?? false,
              "email": facts["email"] ?? "", "until": facts["until"] ?? 0])
        result(facts)
    }

    private func signOut(_ arguments: [String: Any], result: @escaping FlutterResult) {
        KometSignerVault.signOut(everything: flag(arguments["everything"]))
        let facts = self.facts()
        emit(["type": "status", "signedIn": facts["signedIn"] ?? false,
              "email": facts["email"] ?? "", "until": facts["until"] ?? 0])
        result(facts)
    }

    private func connect(_ arguments: [String: Any], result: @escaping FlutterResult) {
        let host = (arguments["host"] as? String) ?? ""
        guard let port = self.port(arguments["port"]), port > 0 else {
            result(FlutterError(code: "BAD_ARGS", message: "A TCP port is required", details: nil))
            return
        }
        let pairingCode = (arguments["pairingCode"] as? String) ?? ""
        transport.connect(host: host, port: port, pairingCode: pairingCode)
        result(nil)
    }

    private func startSign(_ arguments: [String: Any], result: @escaping FlutterResult) {
        let udid = (arguments["udid"] as? String) ?? ""
        transport.startSign(udid: udid,
                            newCert: flag(arguments["newCert"]),
                            profileOnly: arguments["profileOnly"] as? String,
                            kometIpa: arguments["kometIpa"] as? String,
                            email: arguments["email"] as? String,
                            password: arguments["password"] as? String)
        result(nil)
    }

    private func submitBox(_ arguments: [String: Any], result: @escaping FlutterResult) {
        if let box = arguments["box"] as? String {
            transport.submitBox(box)
        } else if let answer = arguments["box"] as? [String: Any] {
            transport.answer(answer)
        } else if !arguments.isEmpty {
            transport.answer(arguments)
        } else {
            result(FlutterError(code: "BAD_ARGS", message: "A sealed box or an answer is required", details: nil))
            return
        }
        result(nil)
    }

    private func port(_ value: Any?) -> UInt16? {
        if let number = value as? NSNumber {
            return UInt16(exactly: number.intValue)
        }
        if let value = value as? String {
            return UInt16(value)
        }
        return nil
    }

    private func flag(_ value: Any?) -> Bool {
        if let value = value as? Bool {
            return value
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return false
    }

    private func emit(_ event: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            self?.sink?(event)
        }
    }
}
#endif
