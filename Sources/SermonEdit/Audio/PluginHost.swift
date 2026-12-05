import AppKit
import AVFoundation
import AudioToolbox
import CoreAudioKit

/// An installed Audio Unit effect (Waves, FabFilter, iZotope, Apple, …).
struct AvailablePlugin: Identifiable, Hashable {
    var id: String { "\(manufacturerName)|\(name)|\(desc.componentSubType)|\(desc.componentManufacturer)" }
    var name: String
    var manufacturerName: String
    var desc: AudioComponentDescription

    static func == (a: AvailablePlugin, b: AvailablePlugin) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum PluginError: LocalizedError {
    case notStereo(String)
    case instantiateFailed(String)

    var errorDescription: String? {
        switch self {
        case .notStereo(let name):
            return "“\(name)” can’t process stereo audio. For Waves plugins choose the “Stereo” version (for example “C1 comp Stereo”)."
        case .instantiateFailed(let msg):
            return "The plugin could not be loaded: \(msg)"
        }
    }
}

enum PluginHost {
    /// All installed effect Audio Units. Waves plugins appear here once
    /// installed with Waves Central (they register as Audio Units).
    static func availableEffects() -> [AvailablePlugin] {
        var list: [AvailablePlugin] = []
        for type in [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] {
            let any = AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
            for c in AVAudioUnitComponentManager.shared().components(matching: any)
            where c.audioComponentDescription.componentManufacturer != CustomUnits.manufacturer {
                list.append(AvailablePlugin(name: c.name, manufacturerName: c.manufacturerName, desc: c.audioComponentDescription))
            }
        }
        return list.sorted {
            // Waves first, then alphabetical
            let aw = $0.manufacturerName.lowercased().contains("waves"), bw = $1.manufacturerName.lowercased().contains("waves")
            if aw != bw { return aw }
            return ($0.manufacturerName, $0.name) < ($1.manufacturerName, $1.name)
        }
    }

    static func description(for slot: PluginSlot) -> AudioComponentDescription {
        AudioComponentDescription(componentType: slot.componentType, componentSubType: slot.componentSubType,
                                  componentManufacturer: slot.componentManufacturer, componentFlags: 0, componentFlagsMask: 0)
    }

    /// Creates a plugin instance, checks it handles stereo, and restores saved state.
    static func instantiate(_ desc: AudioComponentDescription, name: String, state: Data?, sampleRate: Double) async throws -> AVAudioUnit {
        let unit: AVAudioUnit = try await withCheckedThrowingContinuation { cont in
            // Waves and most commercial plugins are Audio Unit v2: they load in-process.
            AVAudioUnit.instantiate(with: desc, options: []) { unit, error in
                if let unit { cont.resume(returning: unit) }
                else { cont.resume(throwing: PluginError.instantiateFailed(error?.localizedDescription ?? "unknown error")) }
            }
        }
        let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        do {
            if unit.auAudioUnit.inputBusses.count > 0 { try unit.auAudioUnit.inputBusses[0].setFormat(stereo) }
            if unit.auAudioUnit.outputBusses.count > 0 { try unit.auAudioUnit.outputBusses[0].setFormat(stereo) }
        } catch {
            throw PluginError.notStereo(name)
        }
        unit.auAudioUnit.maximumFramesToRender = 4096
        if let state { restore(state, into: unit) }
        return unit
    }

    static func captureState(_ unit: AVAudioUnit) -> Data? {
        guard let full = unit.auAudioUnit.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: full, format: .binary, options: 0)
    }

    static func restore(_ data: Data, into unit: AVAudioUnit) {
        if let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            unit.auAudioUnit.fullState = dict
        }
    }
}

/// Opens a plugin's own editor window (e.g. the Waves interface).
@MainActor
final class PluginWindows {
    static let shared = PluginWindows()
    private var windows: [UUID: NSWindow] = [:]

    func show(slotID: UUID, title: String, unit: AVAudioUnit) {
        if let w = windows[slotID] {
            w.makeKeyAndOrderFront(nil)
            return
        }
        unit.auAudioUnit.requestViewController { [weak self] vc in
            DispatchQueue.main.async {
                guard let self else { return }
                let controller: NSViewController
                if let vc {
                    controller = vc
                } else if let view = Self.cocoaView(for: unit) ?? Self.genericView(for: unit) {
                    let c = NSViewController()
                    c.view = view
                    controller = c
                } else {
                    return
                }
                let window = NSWindow(contentViewController: controller)
                window.title = title
                window.styleMask.insert(.closable)
                window.styleMask.remove(.resizable)
                if controller.preferredContentSize != .zero {
                    window.setContentSize(controller.preferredContentSize)
                }
                window.isReleasedWhenClosed = false
                window.level = .floating
                window.center()
                window.makeKeyAndOrderFront(nil)
                self.windows[slotID] = window
            }
        }
    }

    func close(slotID: UUID) {
        windows[slotID]?.close()
        windows[slotID] = nil
    }

    func closeAll() {
        windows.values.forEach { $0.close() }
        windows.removeAll()
    }

    /// Fallback for older v2 plugins that publish a Cocoa view factory.
    private static func cocoaView(for unit: AVAudioUnit) -> NSView? {
        let au = unit.audioUnit
        var size: UInt32 = 0
        var writable: DarwinBoolean = false
        guard AudioUnitGetPropertyInfo(au, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, &writable) == noErr,
              size >= UInt32(MemoryLayout<AudioUnitCocoaViewInfo>.size) else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioUnitCocoaViewInfo>.alignment)
        defer { raw.deallocate() }
        guard AudioUnitGetProperty(au, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, raw, &size) == noErr else { return nil }
        // Layout: CFURLRef bundleLocation; CFStringRef viewClass[1]; (read by offset
        // to avoid depending on how Swift imports the one-element C array).
        let bundleURL = raw.load(fromByteOffset: 0, as: Unmanaged<CFURL>.self).takeUnretainedValue() as URL
        let className = raw.load(fromByteOffset: MemoryLayout<UnsafeRawPointer>.stride, as: Unmanaged<CFString>.self).takeUnretainedValue() as String
        guard let bundle = Bundle(url: bundleURL), bundle.load(),
              let cls = bundle.classNamed(className) as? NSObject.Type else { return nil }
        let factory = cls.init()
        // Call -uiViewForAudioUnit:withSize: (the AUCocoaUIBase protocol) directly,
        // since that protocol isn't visible to Swift in every SDK.
        let sel = NSSelectorFromString("uiViewForAudioUnit:withSize:")
        guard factory.responds(to: sel), let imp = factory.method(for: sel) else { return nil }
        typealias ViewFactoryFn = @convention(c) (AnyObject, Selector, AudioUnit, NSSize) -> Unmanaged<NSView>?
        let fn = unsafeBitCast(imp, to: ViewFactoryFn.self)
        return fn(factory, sel, au, NSSize(width: 600, height: 400))?.takeUnretainedValue()
    }

    private static func genericView(for unit: AVAudioUnit) -> NSView? {
        let v = AUGenericView(audioUnit: unit.audioUnit)
        v.frame = NSRect(x: 0, y: 0, width: 480, height: 320)
        return v
    }
}
