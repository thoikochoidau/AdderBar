import CoreBluetooth
import Foundation

/// One command or reply in Razer's Bluetooth LE vendor protocol.
///
/// A request is an 8-byte header (id, payload length, 0, 0, 4-byte key) followed by the payload in
/// 20-byte pieces. The reply is a header with the same id, the payload length and a status in byte 7,
/// followed by the payload in one or more notifications.
struct BluetoothReply {
    private let id: UInt8
    private var header: [UInt8]?
    private var body: [UInt8] = []

    init(id: UInt8) { self.id = id }

    mutating func append(_ bytes: [UInt8]) {
        if header == nil {
            // The mouse sometimes sends notifications nobody asked for; only our id starts a reply.
            if bytes.count >= 8, bytes[0] == id, [2, 3, 5].contains(bytes[7]) { header = bytes }
        } else {
            body += bytes
        }
    }

    enum Outcome: Equatable { case incomplete, ok([UInt8]), refused(UInt8) }

    var outcome: Outcome {
        guard let header else { return .incomplete }
        guard header[7] == 2 else { return .refused(header[7]) }
        let length = Int(header[1])
        return body.count >= length ? .ok(Array(body.prefix(length))) : .incomplete
    }

    static func packets(id: UInt8, key: [UInt8], payload: [UInt8]) -> [[UInt8]] {
        precondition(key.count == 4 && payload.count <= 255)
        let header = [id, UInt8(payload.count), 0, 0] + key
        return [header] + stride(from: 0, to: payload.count, by: 20).map { Array(payload[$0..<min($0 + 20, payload.count)]) }
    }
}

/// Talks to one Bluetooth mouse. All state lives on `queue`; exchanges run strictly one at a time.
public final class BluetoothChannel: NSObject, @unchecked Sendable {
    private static let service = CBUUID(string: "52401523-F97C-7F90-0E7F-6C6F4E36DB1C")
    private static let writeID = CBUUID(string: "52401524-F97C-7F90-0E7F-6C6F4E36DB1C")
    private static let notifyID = CBUUID(string: "52401525-F97C-7F90-0E7F-6C6F4E36DB1C")

    private struct Request {
        let key: [UInt8], payload: [UInt8]
        let done: (Result<[UInt8], Error>) -> Void
    }

    private let queue = DispatchQueue(label: "adderbar.bluetooth")
    private let target: UUID
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writer: CBCharacteristic?
    private var ready = false
    private var closed = false
    private var fatal: LinkError?
    private var waiting: [Request] = []
    private var current: (request: Request, reply: BluetoothReply, serial: Int)?
    private var nextID: UInt8 = 0x30
    private var serial = 0

    /// - Parameter target: the CoreBluetooth identifier of the mouse, taken from its HID registration.
    public init(target: UUID) {
        self.target = target
        super.init()
        central = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    public static var permissionDenied: Bool { [.denied, .restricted].contains(CBCentralManager.authorization) }

    public func exchange(_ key: [UInt8], _ payload: [UInt8] = []) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let request = Request(key: key, payload: payload) { continuation.resume(with: $0) }
                if let fatal = self.fatal { return request.done(.failure(fatal)) }
                if self.closed { return request.done(.failure(LinkError.disconnected)) }
                self.waiting.append(request)
                self.pump()
                self.queue.asyncAfter(deadline: .now() + 12) { [weak self] in self?.expireIfStillConnecting() }
            }
        }
    }

    public func close() {
        queue.async {
            self.closed = true
            self.failAll(.disconnected)
            // Drops only this app's use of the link; the mouse stays connected to macOS.
            if let p = self.peripheral { self.central.cancelPeripheralConnection(p) }
        }
    }

    private func pump() {
        guard ready, current == nil, !waiting.isEmpty, let peripheral, let writer else { return }
        let request = waiting.removeFirst()
        let id = nextID
        nextID &+= 1
        serial += 1
        let mine = serial
        current = (request, BluetoothReply(id: id), mine)
        for packet in BluetoothReply.packets(id: id, key: request.key, payload: request.payload) {
            peripheral.writeValue(Data(packet), for: writer, type: .withResponse)
        }
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.current?.serial == mine else { return }
            self.finish(.failure(LinkError.noAnswer))
        }
    }

    private func finish(_ result: Result<[UInt8], Error>) {
        guard let done = current?.request.done else { return }
        current = nil
        done(result)
        pump()
    }

    private func expireIfStillConnecting() { if !ready, !waiting.isEmpty { failAll(.noAnswer) } }

    private func failAll(_ error: LinkError) {
        let pending = waiting
        waiting = []
        if let current { self.current = nil; current.request.done(.failure(error)) }
        pending.forEach { $0.done(.failure(error)) }
    }

    private func attach() {
        guard !closed, let found = central.retrievePeripherals(withIdentifiers: [target]).first else { return failAll(.disconnected) }
        peripheral = found
        found.delegate = self
        central.connect(found)
    }
}

extension BluetoothChannel: CBCentralManagerDelegate, CBPeripheralDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: fatal = nil; attach()
        case .unauthorized: fatal = .bluetoothPermission; failAll(.bluetoothPermission)
        case .unsupported, .poweredOff: ready = false; failAll(.disconnected)
        default: break
        }
    }
    public func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([Self.service]) }
    public func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { failAll(.disconnected) }
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        ready = false
        writer = nil
        failAll(.disconnected)
        // Mice drop the link to sleep. A pending connect completes by itself when it wakes.
        if !closed { central.connect(p) }
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = p.services?.first(where: { $0.uuid == Self.service }) else {
            fatal = .unsupported
            return failAll(.unsupported)
        }
        p.discoverCharacteristics([Self.writeID, Self.notifyID], for: service)
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        writer = service.characteristics?.first { $0.uuid == Self.writeID }
        guard writer != nil, let notify = service.characteristics?.first(where: { $0.uuid == Self.notifyID }) else {
            fatal = .unsupported
            return failAll(.unsupported)
        }
        p.setNotifyValue(true, for: notify)
    }
    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard error == nil, c.isNotifying else { return failAll(.noAnswer) }
        ready = true
        pump()
    }
    public func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if error != nil { finish(.failure(LinkError.noAnswer)) }
    }
    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let data = c.value, current != nil else { return }
        current!.reply.append([UInt8](data))
        switch current!.reply.outcome {
        case .incomplete: break
        case .ok(let payload): finish(.success(payload))
        case .refused: finish(.failure(LinkError.refused))
        }
    }
}
