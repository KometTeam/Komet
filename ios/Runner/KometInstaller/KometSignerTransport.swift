#if !KOMET_APPSTORE
// Komet — Copyright (C) 2026 inukaasith. GPL-3.0, see LICENSE.
// Ported from TwinDesk ios/TwinDesk/Core/Signer.swift (SignerSeal) and SignerFeature.swift.
import Foundation
import Network

final class KometSignerTransport {
    enum ConnectionState: String {
        case idle
        case discovering
        case connecting
        case handshake
        case connected
        case signing
        case reconnecting
        case closed
    }

    static let discoveryPort: UInt16 = 47655
    static let lineLimit = 1024 * 1024

    var onEvent: (([String: Any]) -> Void)?

    private let queue = DispatchQueue(label: "ru.komet.app.ios-signer.transport")
    private let device: KometSignerDeviceFacts
    private var state: ConnectionState = .idle
    private var wanted = false
    private var host = ""
    private var port: UInt16 = 0
    private var code = ""
    private var connection: NWConnection?
    private var listener: NWListener?
    private var probeConnection: NWConnection?
    private var probeReady = false
    private var probeTimer: DispatchSourceTimer?
    private var beacon: KometSignerBeacon?
    private var beaconHost = ""
    private var session: KometSignerSession?
    private var helperSeal: KometSignerSeal?
    private var receiveBuffer = Data()
    private var handshakeTimer: DispatchWorkItem?
    private var retryTimer: DispatchWorkItem?
    private var retries = 0
    private var pendingStart: [String: Any]?
    private var pendingEmail: String?
    private var pendingPassword: String?
    private var awaitingState = false
    private(set) var automation = KometSignerAutomationSettings()
    private var running = false
    private var desktopName = ""
    private var helperVersion = ""

    init(device: KometSignerDeviceFacts = .current) {
        self.device = device
    }

    func connect(host: String, port: UInt16, pairingCode: String) {
        queue.async {
            self.wanted = true
            self.host = host
            self.port = port
            self.code = pairingCode
            self.retries = 0
            self.beacon = nil
            self.beaconHost = ""
            self.startDiscovery()
            self.open()
        }
    }

    func discover() {
        queue.async {
            self.wanted = true
            self.startDiscovery()
            self.setState(.discovering)
        }
    }

    func disconnect() {
        queue.async {
            self.wanted = false
            self.retryTimer?.cancel()
            self.retryTimer = nil
            self.handshakeTimer?.cancel()
            self.handshakeTimer = nil
            self.stopDiscovery()
            self.connection?.cancel()
            self.connection = nil
            self.session = nil
            self.helperSeal = nil
            self.pendingStart = nil
            self.pendingEmail = nil
            self.pendingPassword = nil
            self.awaitingState = false
            self.running = false
            self.receiveBuffer.removeAll()
            self.setState(.idle)
        }
    }

    func startSign(udid: String, newCert: Bool, profileOnly: String?, kometIpa: String?,
                   email: String? = nil, password: String? = nil) {
        queue.async {
            KometSignerNotifications.request()
            guard !self.running else {
                self.emitError(code: "BUSY", message: "Signing is already running")
                return
            }
            self.pendingEmail = email?.isEmpty == true ? nil : email
            self.pendingPassword = password?.isEmpty == true ? nil : password
            var fields: [String: Any] = ["udid": udid, "newCert": newCert]
            if let profileOnly = profileOnly, !profileOnly.isEmpty {
                fields["profileOnly"] = profileOnly
            }
            if let kometIpa = kometIpa, !kometIpa.isEmpty {
                fields["kometIpa"] = kometIpa
            }
            self.pendingStart = fields
            self.running = true
            self.helperSeal = nil
            switch self.state {
            case .connected:
                self.flushStart()
            case .connecting, .discovering, .handshake, .reconnecting:
                break
            default:
                self.pendingStart = nil
                self.pendingEmail = nil
                self.pendingPassword = nil
                self.running = false
                self.emitError(code: "NOT_CONNECTED", message: "Connect to the computer first")
            }
        }
    }

    func submitBox(_ box: String) {
        queue.async {
            guard !box.isEmpty, box.utf8.count <= Self.lineLimit else {
                self.emitError(code: "BAD_BOX", message: "The sealed box is empty or too large")
                return
            }
            self.send("sign.box", fields: ["box": box])
        }
    }

    func answer(_ message: [String: Any]) {
        queue.async {
            guard let seal = self.helperSeal, let box = seal.answer(message) else {
                self.emitError(code: "NO_SESSION", message: "No signing session is open")
                return
            }
            self.send("sign.box", fields: box)
        }
    }

    func stopSign() {
        queue.async {
            self.pendingStart = nil
            self.pendingEmail = nil
            self.pendingPassword = nil
            self.running = false
            self.helperSeal = nil
            if self.connection != nil {
                self.send("sign.stop")
            }
            if self.state == .signing {
                self.setState(.connected)
            }
        }
    }

    func want(_ what: String) {
        queue.async {
            guard let session = self.session, let box = session.seal(["what": what]) else { return }
            self.send("sign.want", fields: ["box": box])
        }
    }

    func updateAutomation(_ settings: KometSignerAutomationSettings) {
        queue.async {
            guard self.connection != nil else { return }
            self.send("sign.set", fields: settings.dictionary)
        }
    }

    func snapshot() -> [String: Any] {
        queue.sync {
            var value: [String: Any] = [
                "state": state.rawValue,
                "connected": state == .connected || state == .signing,
                "running": running,
                "desktop": desktopName,
                "helperVersion": helperVersion,
                "discovering": listener != nil,
                "pairingRequired": false
            ]
            value["automation"] = automation.dictionary
            if let beacon = beacon {
                value["beacon"] = ["name": beacon.name, "port": beacon.port, "host": beaconHost]
            }
            return value
        }
    }

    private func startDiscovery() {
        startProbing()
        guard listener == nil else { return }
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: Self.discoveryPort),
              let listener = try? NWListener(using: parameters, on: port) else {
            emitError(code: "NETWORK", message: "Cannot listen for the computer's beacon")
            return
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self = self else {
                connection.cancel()
                return
            }
            connection.start(queue: self.queue)
            self.receiveBeacon(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case let .failed(error) = state {
                self?.emitError(code: "NETWORK", message: error.localizedDescription)
            }
        }
        listener.start(queue: queue)
    }

    private func stopDiscovery() {
        probeTimer?.cancel()
        probeTimer = nil
        probeConnection?.cancel()
        probeConnection = nil
        probeReady = false
        listener?.cancel()
        listener = nil
    }

    private func startProbing() {
        if probeTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 2)
            timer.setEventHandler { [weak self] in self?.sendProbe() }
            timer.resume()
            probeTimer = timer
        }
        guard probeConnection == nil, let port = NWEndpoint.Port(rawValue: Self.discoveryPort) else { return }
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        let connection = NWConnection(to: .hostPort(host: "255.255.255.255", port: port), using: parameters)
        probeConnection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self, self.probeConnection === connection else { return }
            switch state {
            case .ready:
                self.probeReady = true
                self.sendProbe()
            case .failed, .cancelled:
                self.probeReady = false
                self.probeConnection = nil
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveProbe(connection)
    }

    private func sendProbe() {
        guard let connection = probeConnection, probeReady else { return }
        let payload = Data("{\"probe\":\"komet-signer\"}".utf8)
        connection.send(content: payload, completion: .contentProcessed { _ in })
    }

    private func receiveProbe(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self = self, self.probeConnection === connection else { return }
            if let data = data, !data.isEmpty {
                self.handleBeacon(data, from: connection.endpoint)
            }
            if error == nil {
                self.receiveProbe(connection)
            } else {
                connection.cancel()
            }
        }
    }

    private func receiveBeacon(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            if let data = data, !data.isEmpty {
                self.handleBeacon(data, from: connection.endpoint)
            }
            if error == nil {
                self.receiveBeacon(connection)
            } else {
                connection.cancel()
            }
        }
    }

    private func handleBeacon(_ data: Data, from endpoint: NWEndpoint) {
        guard let beacon = try? JSONDecoder().decode(KometSignerBeacon.self, from: data),
              beacon.valid,
              let host = Self.hostString(endpoint) else { return }
        let first = self.beacon == nil
        if first {
            self.beacon = beacon
            self.beaconHost = host
            emit(["type": "connection", "state": "discovered", "desktop": beacon.name,
                  "port": beacon.port, "host": host, "pairingRequired": beacon.code ?? false])
        }
        if self.host.isEmpty, wanted, connection == nil, !self.code.isEmpty {
            retryTimer?.cancel()
            retryTimer = nil
            open()
        }
    }

    private static func hostString(_ endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        let value = "\(host)"
        return value.isEmpty ? nil : value
    }

    private func open() {
        guard wanted else { return }
        retryTimer?.cancel()
        retryTimer = nil
        connection?.cancel()
        connection = nil
        session = nil
        helperSeal = nil
        receiveBuffer.removeAll()
        let targetHost = host.isEmpty ? beaconHost : host
        let targetPort = host.isEmpty ? UInt16(beacon?.port ?? 0) : port
        guard !targetHost.isEmpty, let nwPort = NWEndpoint.Port(rawValue: targetPort) else {
            setState(.discovering)
            scheduleRetry()
            return
        }
        setState(.connecting)
        let connection = NWConnection(to: .hostPort(host: NWEndpoint.Host(targetHost), port: nwPort), using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self, self.connection === connection else { return }
            switch state {
            case .ready:
                self.beginHandshake(connection)
            case .waiting(let error):
                self.emit(["type": "connection", "state": "waiting", "detail": error.localizedDescription])
            case .failed(let error):
                self.closed(connection, detail: error.localizedDescription)
            case .cancelled:
                self.closed(connection, detail: nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(connection)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.connection === connection else { return }
            guard self.state == .handshake || self.state == .connecting else { return }
            self.fail(connection, code: "TIMEOUT", message: "The computer did not answer", retry: true)
        }
        handshakeTimer = work
        queue.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func beginHandshake(_ connection: NWConnection) {
        handshakeTimer?.cancel()
        let session = KometSignerSession()
        self.session = session
        setState(.handshake)
        send("sign.hello", fields: ["pub": session.publicKeyBase64,
                                    "proof": session.proof(code: code),
                                    "device": device.dictionary])
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.connection === connection, self.state == .handshake else { return }
            self.fail(connection, code: "TIMEOUT", message: "The computer did not answer", retry: true)
        }
        handshakeTimer = work
        queue.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func requestInfo() {
        send("sign.info")
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self, self.connection === connection else { return }
            if let data = data, !data.isEmpty {
                self.receiveBuffer.append(data)
                self.drain(connection)
            }
            if let error = error {
                self.fail(connection, code: "NETWORK", message: error.localizedDescription, retry: true)
                return
            }
            if isComplete {
                self.closed(connection, detail: nil)
                return
            }
            if self.connection === connection {
                self.receive(connection)
            }
        }
    }

    private func drain(_ connection: NWConnection) {
        while let index = receiveBuffer.firstIndex(of: 0x0A) {
            let line = receiveBuffer.subdata(in: receiveBuffer.startIndex..<index)
            receiveBuffer.removeSubrange(receiveBuffer.startIndex...index)
            if line.count > Self.lineLimit {
                fail(connection, code: "BAD_PROTOCOL", message: "Message is too large", retry: false)
                return
            }
            if line.isEmpty { continue }
            handle(line, on: connection)
            if self.connection !== connection { return }
        }
        if receiveBuffer.count > Self.lineLimit {
            fail(connection, code: "BAD_PROTOCOL", message: "Message is too large", retry: false)
        }
    }

    private func handle(_ line: Data, on connection: NWConnection) {
        guard let envelope = try? JSONDecoder().decode(KometSignerEnvelope.self, from: line) else {
            fail(connection, code: "BAD_PROTOCOL", message: "Malformed message", retry: false)
            return
        }
        guard envelope.v == KometSignerEnvelope.version else {
            fail(connection, code: "BAD_PROTOCOL", message: "Unsupported protocol version", retry: false)
            return
        }
        switch envelope.type {
        case "sign.hello":
            guard envelope["ok"]?.bool == true else {
                let message = envelope["error"]?.string ?? "The computer rejected the pairing code"
                fail(connection, code: "PAIRING_FAILED", message: message, retry: false)
                return
            }
            guard let desktopKey = envelope["pub"]?.string,
                  let proof = envelope["proof"]?.string,
                  let session = session,
                  session.accept(desktopKey: desktopKey, proof: proof, code: code) else {
                fail(connection, code: "PAIRING_FAILED", message: "The computer's proof did not match", retry: false)
                return
            }
            desktopName = envelope["desktopName"]?.string ?? desktopName
            handshakeTimer?.cancel()
            requestInfo()
        case "sign.info":
            handshakeTimer?.cancel()
            helperVersion = envelope["helperVersion"]?.string ?? helperVersion
            desktopName = envelope["desktopName"]?.string ?? desktopName
            if let raw = envelope["automation"]?.object {
                let dictionary = raw.mapValues { $0.any }
                if let parsed = KometSignerAutomationSettings(dictionary: dictionary) {
                    automation = parsed
                }
            }
            setState(.connected)
            emit(["type": "connection", "state": "connected", "desktop": desktopName,
                  "helperVersion": helperVersion, "signing": envelope["signing"]?.any ?? [String: Any](),
                  "automation": automation.dictionary])
            if let apps = envelope["apps"]?.array {
                emit(["type": "apps", "apps": apps.map { $0.any }])
                scheduleExpiry(apps.map { $0.any })
            }
            want("settings")
            want("apps")
            flushStart()
        case "sign.key":
            guard let pub = envelope["pub"]?.string else {
                fail(connection, code: "BAD_PROTOCOL", message: "Missing helper key", retry: false)
                return
            }
            beginHelper(pub)
        case "sign.state":
            guard let box = envelope["box"]?.string else {
                fail(connection, code: "BAD_PROTOCOL", message: "Missing sealed state", retry: false)
                return
            }
            applyHelperState(box)
        case "sign.keep":
            guard let box = envelope["box"]?.string,
                  let session = session,
                  let payload = session.open(box: box) else {
                fail(connection, code: "BAD_BOX", message: "The computer's answer could not be opened", retry: false)
                return
            }
            applyKeep(payload)
        case "sign.want":
            var event: [String: Any] = ["type": "connection", "state": "want"]
            for (key, value) in envelope.fields where key != "box" {
                event[key] = value.any
            }
            emit(event)
        case "sign.ev":
            guard let value = envelope["event"], let object = value.object else {
                fail(connection, code: "BAD_PROTOCOL", message: "Missing helper event", retry: false)
                return
            }
            let event = object.mapValues { $0.any }
            let name = object["ev"]?.string ?? ""
            if name == "key", let pub = object["pub"]?.string {
                beginHelper(pub)
            } else if name == "state", let box = object["box"]?.string {
                applyHelperState(box)
            }
            if name == "done" {
                KometSignerNotifications.result(success: true, message: object["bundleId"]?.string ?? "Komet")
            } else if name == "error" {
                KometSignerNotifications.result(success: false, message: object["message"]?.string ?? "")
            }
            if name == "done" || name == "error" {
                running = false
                helperSeal = nil
                pendingStart = nil
                if state == .signing {
                    setState(.connected)
                }
                emitStatus()
            }
            emit(["type": "helper", "event": event])
        default:
            emitError(code: "BAD_PROTOCOL", message: "Unknown message type")
        }
    }

    private func beginHelper(_ pub: String) {
        guard let seal = KometSignerSeal(helperKey: pub) else {
            emitError(code: "BAD_KEY", message: "The computer's signing key is invalid")
            return
        }
        var request: [String: Any] = ["state": KometSignerVault.state]
        if let email = pendingEmail { request["email"] = email }
        if let password = pendingPassword { request["password"] = password }
        pendingEmail = nil
        pendingPassword = nil
        guard let first = seal.first(request) else {
            emitError(code: "BAD_BOX", message: "The signing state could not be sealed")
            return
        }
        helperSeal = seal
        send("sign.box", fields: first)
        emit(["type": "helper", "event": ["ev": "key"]])
    }

    private func applyHelperState(_ box: String) {
        guard let seal = helperSeal, let state = seal.open(state: box), !state.isEmpty else {
            emitError(code: "BAD_BOX", message: "The signing state could not be opened")
            return
        }
        KometSignerVault.save(state: state)
        if let box = session?.seal(["state": state, "email": state["email"] ?? ""]) {
            send("sign.keep", fields: ["box": box])
        }
        emitStatus()
    }

    private func applyKeep(_ payload: [String: Any]) {
        if let state = payload["state"] as? [String: String], !state.isEmpty, state.count < 40 {
            let facts = KometSignerVault.facts
            if !facts.signedIn || facts.email == (state["email"] ?? "") {
                KometSignerVault.save(state: state)
                emitStatus()
            }
        }
        if awaitingState, !KometSignerVault.state.isEmpty {
            awaitingState = false
            flushStart()
        }
        if let settings = payload["settings"] as? [String: Any] {
            if let parsed = KometSignerAutomationSettings(dictionary: settings) {
                automation = parsed
            }
            emit(["type": "connection", "state": "settings", "settings": settings])
        }
        if let apps = payload["apps"] as? [[String: Any]] {
            emit(["type": "apps", "apps": apps])
            scheduleExpiry(apps)
        }
        if let ok = payload["ok"] as? Bool {
            emit(["type": "connection", "state": "keep", "ok": ok])
        }
    }

    private func scheduleExpiry(_ apps: [[String: Any]]) {
        for app in apps {
            guard app["bundleId"] as? String == "ru.komet.app",
                  let millis = app["expires"] as? Double,
                  millis > 0 else { continue }
            KometSignerNotifications.scheduleExpiry(
                Date(timeIntervalSince1970: millis / 1000)
            )
            return
        }
    }

    private func flushStart() {
        guard let fields = pendingStart else { return }
        if KometSignerVault.state.isEmpty, !awaitingState {
            awaitingState = true
            want("state")
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self = self, self.awaitingState else { return }
                self.awaitingState = false
                self.sendStart(fields)
            }
            return
        }
        awaitingState = false
        sendStart(fields)
    }

    private func sendStart(_ fields: [String: Any]) {
        pendingStart = nil
        setState(.signing)
        send("sign.start", fields: fields)
    }

    private func fail(_ connection: NWConnection, code: String, message: String, retry: Bool) {
        emitError(code: code, message: message)
        if !retry {
            wanted = false
            stopDiscovery()
        }
        connection.cancel()
    }

    private func closed(_ connection: NWConnection, detail: String?) {
        guard self.connection === connection else { return }
        handshakeTimer?.cancel()
        handshakeTimer = nil
        self.connection = nil
        session = nil
        helperSeal = nil
        pendingStart = nil
        running = false
        receiveBuffer.removeAll()
        if wanted {
            setState(.reconnecting)
            scheduleRetry()
        } else {
            setState(.closed)
        }
    }

    private func scheduleRetry() {
        guard wanted else { return }
        retryTimer?.cancel()
        retries += 1
        let delay = min(30, pow(2, Double(retries - 1)))
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.wanted else { return }
            self.open()
        }
        retryTimer = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setState(_ newState: ConnectionState) {
        guard state != newState else { return }
        state = newState
        emit(["type": "connection", "state": newState.rawValue])
    }

    private func send(_ type: String, fields: [String: Any] = [:]) {
        guard let connection = connection else { return }
        let envelope = KometSignerEnvelope(type: type, fields: fields)
        guard let data = try? JSONEncoder().encode(envelope), data.count <= Self.lineLimit else {
            emitError(code: "BAD_PROTOCOL", message: "Message is too large")
            return
        }
        var payload = data
        payload.append(0x0A)
        connection.send(content: payload, completion: .contentProcessed { [weak self] error in
            if let error = error {
                self?.emitError(code: "NETWORK", message: error.localizedDescription)
            }
        })
    }

    private func emitStatus() {
        let facts = KometSignerVault.facts
        emit(["type": "status", "signedIn": facts.signedIn, "email": facts.email, "until": facts.until])
    }

    private func emitError(code: String, message: String) {
        emit(["type": "error", "code": code, "message": message])
    }

    private func emit(_ event: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(event)
        }
    }
}
#endif
