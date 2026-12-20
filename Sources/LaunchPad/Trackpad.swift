import Foundation
import LaunchCore

/// Optional global gesture source for local builds. AppKit only delivers
/// NSTouch to the focused window. Missing private APIs leave the hotkey intact.
final class Trackpad {
    private let onPinch: () -> Void
    private let onSpread: () -> Void
    private var deviceList: CFArray? // Owns the CF objects referenced by devices.
    private var devices: [Device] = []

    init(onPinch: @escaping () -> Void, onSpread: @escaping () -> Void) {
        self.onPinch = onPinch
        self.onSpread = onSpread
    }

    @discardableResult
    func start() -> Bool {
        guard devices.isEmpty else { return true }
        guard let api = Multitouch.shared, let list = api.createList()?.takeRetainedValue() else {
            return false
        }
        for index in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, index) else { continue }
            var width: Int32 = 0, height: Int32 = 0
            // The sensor reports hundredths of a millimetre. Skip the narrow
            // surfaces of a Magic Mouse or Touch Bar.
            guard api.size(device, &width, &height) == 0, width >= 7000, height >= 4000 else {
                continue
            }
            let stream = GestureStream(aspect: Double(height) / Double(width)) { [weak self] gesture in
                switch gesture {
                case .pinch: self?.onPinch()
                case .spread: self?.onSpread()
                }
            }
            guard stream.attach(to: device) else { continue }
            api.register(device, receiveFrame, device)
            if api.start(device, 0) == 0 {
                devices.append(device)
            } else {
                GestureStream.detach(from: device)
                api.unregister(device, receiveFrame)
            }
        }
        if !devices.isEmpty { deviceList = list }
        return !devices.isEmpty
    }

    func stop() {
        guard !devices.isEmpty, let api = Multitouch.shared else { return }
        for device in devices {
            GestureStream.detach(from: device)
            _ = api.stop(device)
            api.unregister(device, receiveFrame)
        }
        devices.removeAll()
        deviceList = nil
    }

    deinit { stop() }
}

private typealias Device = UnsafeRawPointer
private typealias Callback = @convention(c) (
    Device?, UnsafeRawPointer?, Int32, Double, Int32, Device?
) -> Int32

private let receiveFrame: Callback = { _, records, count, time, _, context in
    if let context {
        GestureStream.receive(on: context, records: records, count: count, time: time)
    }
    return 0 // Never consume the event or suppress system gestures.
}

/// The framework owns its callback threads. Look up the stream under a lock
/// instead of dereferencing an unretained Swift object during shutdown.
private final class GestureStream {
    private static let lock = NSLock()
    private static var active: [Device: GestureStream] = [:]
    private let aspect: Double
    private let emit: (PinchRecognizer.Gesture) -> Void
    private var detector = PinchRecognizer()

    init(aspect: Double, emit: @escaping (PinchRecognizer.Gesture) -> Void) {
        self.aspect = aspect
        self.emit = emit
    }

    func attach(to device: Device) -> Bool {
        Self.lock.withLock {
            guard Self.active[device] == nil else { return false }
            Self.active[device] = self
            return true
        }
    }

    static func detach(from device: Device) {
        lock.withLock { active[device] = nil }
    }

    static func receive(on device: Device, records: UnsafeRawPointer?, count: Int32, time: Double) {
        lock.withLock {
            guard let stream = active[device] else { return }
            guard count == 4, let records, let points = stream.readPositions(records) else {
                stream.detector.interrupt(contactCount: Int(count))
                return
            }
            if let gesture = stream.detector.update(points, at: time) {
                DispatchQueue.main.async { [weak stream] in stream?.emit(gesture) }
            }
        }
    }

    private func readPositions(_ records: UnsafeRawPointer) -> [PinchRecognizer.Point]? {
        // Private MTTouch ABI. Only read state and normalized x/y, and
        // reject the whole frame on an unexpected state or coordinate.
        var points: [PinchRecognizer.Point] = []
        for i in 0..<4 {
            let record = records.advanced(by: 96 * i)
            let state = record.loadUnaligned(fromByteOffset: 20, as: Int32.self)
            let x = record.loadUnaligned(fromByteOffset: 32, as: Float.self)
            let y = record.loadUnaligned(fromByteOffset: 36, as: Float.self)
            guard state == 3 || state == 4, (-0.05...1.05).contains(x), (-0.05...1.05).contains(y)
            else { return nil }
            points.append(.init(Double(x), Double(y) * aspect))
        }
        return points
    }
}

private struct Multitouch {
    static let shared = Multitouch()
    let createList: @convention(c) () -> Unmanaged<CFArray>?
    let size: @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    let register: @convention(c) (Device, Callback, Device) -> Void
    let unregister: @convention(c) (Device, Callback) -> Void
    let start: @convention(c) (Device, Int32) -> Int32
    let stop: @convention(c) (Device) -> Int32

    private init?() {
        // Process-lifetime handle. FileManager.fileExists is unreliable for
        // frameworks resident in the dyld shared cache.
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LOCAL | RTLD_NOW),
              let list = dlsym(handle, "MTDeviceCreateList"),
              let dimensions = dlsym(handle, "MTDeviceGetSensorSurfaceDimensions"),
              let add = dlsym(handle, "MTRegisterContactFrameCallbackWithRefcon"),
              let remove = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let begin = dlsym(handle, "MTDeviceStart"),
              let end = dlsym(handle, "MTDeviceStop")
        else { return nil }
        func bind<T>(_ symbol: UnsafeMutableRawPointer) -> T { unsafeBitCast(symbol, to: T.self) }
        createList = bind(list)
        size = bind(dimensions)
        register = bind(add)
        unregister = bind(remove)
        start = bind(begin)
        stop = bind(end)
    }
}
