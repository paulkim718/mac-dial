
import Foundation
import AppKit
import Cocoa
import SwiftUI

extension NSString {
    convenience init(wcharArray: UnsafeMutablePointer<wchar_t>) {
        self.init(bytes: UnsafePointer(wcharArray),
                        length: wcslen(wcharArray) * MemoryLayout<wchar_t>.stride,
                        encoding: String.Encoding.utf32LittleEndian.rawValue)!
    }
}

/// Counts HID input reports to show the real-world report rate.
final class ReportStats
{
    private let lock = NSLock()
    private var windowStart = ProcessInfo.processInfo.systemUptime
    private var windowCount = 0
    private var lastReport: TimeInterval = 0
    private(set) var reportsPerSecond: Double = 0
    private(set) var peakReportsPerSecond: Double = 0
    private(set) var shortestIntervalMs: Double = .infinity
    
    func record() {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if lastReport > 0 {
            let interval = (now - lastReport) * 1000
            if interval > 0.05 { shortestIntervalMs = min(shortestIntervalMs, interval) }
        }
        lastReport = now
        windowCount += 1
        let elapsed = now - windowStart
        if elapsed >= 0.5 {
            reportsPerSecond = Double(windowCount) / elapsed
            peakReportsPerSecond = max(peakReportsPerSecond, reportsPerSecond)
            windowCount = 0
            windowStart = now
        }
    }
    
    /// Current rate, decaying to 0 when the dial is idle.
    var currentRate: Double {
        lock.lock(); defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - lastReport > 1.0 ? 0 : reportsPerSecond
    }
    
    func reset() {
        lock.lock(); defer { lock.unlock() }
        peakReportsPerSecond = 0
        shortestIntervalMs = .infinity
    }
}

class Dial
{
    enum ButtonState {
        case pressed
        case released
    }
    
    enum Rotation {
        case Clockwise (Int)
        case CounterClockwise (Int)
    }
    
    enum InputReport
    {
        case dial(ButtonState, Rotation?)
        case unknown
    }
    
    class Device
    {
        private struct ReadBuffer {
            let pointer: UnsafeMutablePointer<UInt8>
            let size: Int
            init(size: Int) {
                self.size = size
                pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            }
        }
        
        // Identifiers for the Surface Dial
        static let VendorId: UInt16 = 0x045E
        static let ProductId: UInt16 = 0x091B
        private var dev: OpaquePointer?
        private let readBuffer = ReadBuffer(size: 1024)
        
        var wheelSensivitity = 36
        
        var scrollDirection = 1
        
        var haptics = false
        
        /// Measures how fast input reports actually arrive from the dial.
        let stats = ReportStats()
        
        init() {
            
        }
        
        var isConnected: Bool {
            get {
                return dev != nil
            }
        }
        
        var manufacturer: String {
            get {
                
                guard let dev = self.dev else {
                    return ""
                }
                
                let buffer = UnsafeMutablePointer<wchar_t>.allocate(capacity: 255)
                
                hid_get_manufacturer_string(dev, buffer, 255)
                
                return NSString(wcharArray: buffer) as String
            }
        }
        
        var serialNumber: String {
            get {
                guard let dev = self.dev else {
                    return ""
                }
                
                let buffer = UnsafeMutablePointer<wchar_t>.allocate(capacity: 255)
                hid_get_serial_number_string(dev, buffer, 255)
                    
                return NSString(wcharArray: buffer) as String
            }
        }
        
        @discardableResult
        func connect() -> Bool {
            dev = hid_open(Dial.Device.VendorId, Dial.Device.ProductId, nil)
            return isConnected
        }
        
        
        func disconnect() {
            if let dev = self.dev {
                hid_close(dev)
            }
            dev = nil
        }
        
        // https://github.com/daniel5151/surface-dial-linux/blob/main/src/dial_device/haptics.rs
        func updateSensitivity() {
            if isConnected {
                let steps_lo = wheelSensivitity & 0xff;
                let steps_hi = (wheelSensivitity >> 8) & 0xff;
                var buf: Array<UInt8> = []
                buf.append(1)
                buf.append(UInt8(steps_lo)) // steps
                buf.append(UInt8(steps_hi)) // steps
                buf.append(0x00) // Repeat Count
                buf.append(self.haptics ? 0x03 : 0x02) // auto trigger
                buf.append(0x00) // Waveform Cutoff Time
                buf.append(0x00) // retrigger period
                buf.append(0x00) // retrigger period
                
                hid_send_feature_report(dev, buf, 8)
            }
        }
        
        func impact(repeatCount: UInt8 = 0) {
            if isConnected {
                var buf: Array<UInt8> = []
                buf.append(0x01) // Report ID
                buf.append(repeatCount) // RepeatCount
                buf.append(0x03) // ManualTrigger
                buf.append(0x00) // RetriggerPeriod (lo)
                buf.append(0x00) // RetriggerPeriod (hi)
                hid_write(dev, buf, 5)
            }
        }
        
        private func parse(bytes: UnsafeMutableBufferPointer<UInt8>) -> InputReport {
            switch bytes[0] {
            case 1 where bytes.count >= 4:
                
                let buttonState = bytes[1]&1 == 1 ? ButtonState.pressed : .released
                
                // Bytes 2-3 are a signed 16-bit little-endian rotation delta.
                // The original code only accepted exactly +1 / -1, so when the dial
                // batched several steps into one report (fast spins) they were dropped.
                let delta = Int(Int16(bitPattern: UInt16(bytes[2]) | (UInt16(bytes[3]) << 8)))
                let rotation: Rotation? = delta > 0 ? .Clockwise(delta)
                                        : delta < 0 ? .CounterClockwise(-delta)
                                        : nil
                
                return .dial(buttonState, rotation)
            default:
                return .unknown
            }
        }
        
        func read() -> InputReport?
        {
            guard let dev = self.dev else {
                return nil
            }
            
            let readBytes = hid_read(dev, readBuffer.pointer, readBuffer.size)
            
            if readBytes <= 0 {
                print("Device disconnected")
                self.dev = nil;
                return nil;
            }
            
            let array = UnsafeMutableBufferPointer(start: readBuffer.pointer, count: Int(readBytes))
            
            stats.record()
            
            #if DEBUG_HID
            let dataStr = array.map({ String(format:"%02X", $0)}).joined(separator: " ")
            print("Read data from device: \(dataStr)")
            #endif
            
            return parse(bytes: array)
        }
    }
    
    private var thread: Thread?
    private var run: Bool = false
    let device = Device()
    private let semaphore = DispatchSemaphore(value: 0)
    private var lastButtonState = ButtonState.released
    
    var onButtonStateChanged: ((ButtonState) -> Void)?
    var onRotation: ((Rotation, Int) -> Void)?
    
    var wheelSensitivity: Int {
        get {
            return device.wheelSensivitity
        }
        
        set (value) {
            device.wheelSensivitity = value
            device.updateSensitivity()
        }
    }
    
    var scrollDirection: Int {
        get {
            return device.scrollDirection
        }
        
        set (value) {
            device.scrollDirection = value
        }
    }
    
    var haptics: Bool {
        get {
            return device.haptics
        }
        
        set (value) {
            device.haptics = value
            device.updateSensitivity()
        }
    }
    
    init() {
        hid_init()
    }
    
    deinit {
        stop()
        hid_exit()
    }
    
    func start() {
        self.thread = Thread(target: self, selector: #selector(threadProc(arg:)), object: nil);
        
        run = true;
        thread!.start()
    }
    
    func stop() {
        self.haptics = false
        self.wheelSensitivity = 36
        run = false;
        if let thread = self.thread {
            semaphore.signal()
            device.disconnect()
            while !thread.isFinished { }
            self.thread = nil;
        }
        
    }
    
    private func connect() -> Bool
    {
        return false
    }
    
    @objc
    private func threadProc(arg: NSObject) {
        
        hid_monitor { vendorId, productId, serialNumber in
            if (vendorId==Device.VendorId && productId==Device.ProductId) {
                DispatchQueue.main.async {
                    // We cannot capture 'self' here since this is a c function pointer
                    // Luckily we can find ourselves again through the AppDelegate
                    let app = NSApplication.shared.delegate as! AppDelegate
                    app.dial.semaphore.signal()
                }

            }
        }
        
        while run {
            
            if !device.isConnected {
                print("Trying to open device...")
                if device.connect() {
                    print("Device \(device.serialNumber) opened.")
                    device.updateSensitivity() // thanks @bernhard-adobe
                } else {
                    print("Device couldn't be opened.")
                }
            }
            
            while device.isConnected {
                
                switch device.read() {
                
                case .dial(let buttonState, let rotation):
                    
                    switch buttonState {
                    case .pressed where lastButtonState == .released:
                        onButtonStateChanged?(.pressed)
                    case .released where lastButtonState == .pressed:
                        onButtonStateChanged?(.released)
                    default: break
                    }
                    
                    if rotation != nil {
                        onRotation?(rotation!, scrollDirection)
                    }
                    
                    self.lastButtonState = buttonState
                
                case .unknown:
                    print("Unknown input report.")
                case nil:
                    print("Device disconnected.")
                }
            }
            
            let _ = semaphore.wait(timeout: .now().advanced(by: .seconds(60)))
        }
    }
}
