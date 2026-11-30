import Cocoa
import Carbon

/// 全局快捷键的持久化描述。keyCode / carbonModifiers 直接对应 Carbon 注册参数，
/// 避免在多个模块之间来回转换 NSEvent 与 Carbon 两套表示。
struct ShortcutSpec: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let regionDefault = ShortcutSpec(keyCode: UInt32(kVK_ANSI_2),
                                            carbonModifiers: UInt32(cmdKey | shiftKey))
    static let repeatDefault = ShortcutSpec(keyCode: UInt32(kVK_ANSI_R),
                                            carbonModifiers: UInt32(cmdKey | shiftKey))

    /// 用于菜单标题、主窗口说明与设置页，三处必须共用，避免改键后文案漂移。
    var displayString: String {
        var text = ""
        if carbonModifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyLabel(for: keyCode)
    }

    private static func keyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_Space: return "Space"
        default: return "Key\(keyCode)"
        }
    }
}

/// 上次区域截图的范围。只存“屏幕局部坐标”，不存跨屏全局坐标，
/// 显示器排列变化时只需 clamp，不会整体错位一个屏高。
struct SavedRegion: Codable, Equatable {
    var displayID: UInt32
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct RetentionPolicy: Equatable {
    var days: Int
    var maxItems: Int
    var maxBytes: Int

    /// days == 0 表示不按时间淘汰，只受张数与容量约束。
    static let `default` = RetentionPolicy(days: 30, maxItems: 120, maxBytes: 512 * 1024 * 1024)
}

extension Notification.Name {
    /// 偏好变更通知，object 为发生变化的键名（Preferences.Key.rawValue）。
    static let pinSnapPreferencesDidChange = Notification.Name("PinSnap.preferencesDidChange")
}

/// 统一偏好存储。所有新增设置都必须走这里，不允许各模块自己读写 UserDefaults。
final class Preferences {
    static let shared = Preferences()

    enum Key: String, CaseIterable {
        case delaySeconds = "capture.delaySeconds"
        case lastRegion = "capture.lastRegion"
        case regionShortcut = "shortcut.region"
        case repeatShortcut = "shortcut.repeatRegion"
        case autoCopy = "output.autoCopy"
        case autoSave = "output.autoSave"
        case autoSaveDirectory = "output.autoSaveDirectory"
        case autoSaveTemplate = "output.autoSaveTemplate"
        case recentCount = "menu.recentCount"
        case pickerFormat = "picker.format"
        case retentionDays = "history.retentionDays"
        case maxItems = "history.maxItems"
        case maxBytesMB = "history.maxBytesMB"
    }

    /// 自测用独立 suite，避免把测试值写进真实用户配置。
    private static var suiteName: String {
        ProcessInfo.processInfo.environment["PINSNAP_PREFS_SUITE"] ?? "com.pinsnap.app"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.suiteName) ?? .standard
    }

    /// ⚠️ 必须在 `NSApplication.shared` 之前调用：
    /// AppDelegate 的 historyStore 是属性初始化，早于 applicationDidFinishLaunching，
    /// 而它在 init 里就会按保留策略 prune。默认值晚注册会导致首次启动按错误的策略删历史。
    static func registerDefaults() {
        let regionData = try? JSONEncoder().encode(ShortcutSpec.regionDefault)
        let repeatData = try? JSONEncoder().encode(ShortcutSpec.repeatDefault)
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.register(defaults: [
            Key.delaySeconds.rawValue: 0,
            Key.regionShortcut.rawValue: regionData ?? Data(),
            Key.repeatShortcut.rawValue: repeatData ?? Data(),
            Key.autoCopy.rawValue: false,
            Key.autoSave.rawValue: false,
            Key.autoSaveDirectory.rawValue: defaultAutoSaveDirectory,
            Key.autoSaveTemplate.rawValue: "PinSnap-{yyyyMMdd-HHmmss}",
            Key.recentCount.rawValue: 5,
            Key.pickerFormat.rawValue: "hex",
            Key.retentionDays.rawValue: 30,
            Key.maxItems.rawValue: 120,
            Key.maxBytesMB.rawValue: 512
        ])
    }

    static var defaultAutoSaveDirectory: String {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PinSnap", isDirectory: true).path
            ?? NSHomeDirectory() + "/Pictures/PinSnap"
    }

    // MARK: - 截图

    var delaySeconds: Int {
        get {
            let value = defaults.integer(forKey: Key.delaySeconds.rawValue)
            return [0, 3, 5, 10].contains(value) ? value : 0
        }
        set { set([0, 3, 5, 10].contains(newValue) ? newValue : 0, for: .delaySeconds) }
    }

    var lastRegion: SavedRegion? {
        get { decode(SavedRegion.self, forKey: .lastRegion) }
        set { setEncodable(newValue, for: .lastRegion) }
    }

    var regionShortcut: ShortcutSpec {
        get { decode(ShortcutSpec.self, forKey: .regionShortcut) ?? .regionDefault }
        set { setEncodable(newValue, for: .regionShortcut) }
    }

    var repeatShortcut: ShortcutSpec {
        get { decode(ShortcutSpec.self, forKey: .repeatShortcut) ?? .repeatDefault }
        set { setEncodable(newValue, for: .repeatShortcut) }
    }

    // MARK: - 输出

    var autoCopy: Bool {
        get { defaults.bool(forKey: Key.autoCopy.rawValue) }
        set { set(newValue, for: .autoCopy) }
    }

    var autoSave: Bool {
        get { defaults.bool(forKey: Key.autoSave.rawValue) }
        set { set(newValue, for: .autoSave) }
    }

    var autoSaveDirectory: String {
        get { defaults.string(forKey: Key.autoSaveDirectory.rawValue) ?? Self.defaultAutoSaveDirectory }
        set { set(newValue, for: .autoSaveDirectory) }
    }

    var autoSaveTemplate: String {
        get {
            let value = defaults.string(forKey: Key.autoSaveTemplate.rawValue) ?? ""
            return value.isEmpty ? "PinSnap-{yyyyMMdd-HHmmss}" : value
        }
        set { set(newValue, for: .autoSaveTemplate) }
    }

    // MARK: - 菜单与取色

    var recentCount: Int {
        get { max(0, min(8, defaults.integer(forKey: Key.recentCount.rawValue))) }
        set { set(max(0, min(8, newValue)), for: .recentCount) }
    }

    var pickerFormat: String {
        get { defaults.string(forKey: Key.pickerFormat.rawValue) ?? "hex" }
        set { set(newValue, for: .pickerFormat) }
    }

    // MARK: - 历史

    var retentionPolicy: RetentionPolicy {
        get {
            RetentionPolicy(
                days: max(0, defaults.integer(forKey: Key.retentionDays.rawValue)),
                maxItems: max(1, defaults.integer(forKey: Key.maxItems.rawValue)),
                maxBytes: max(16, defaults.integer(forKey: Key.maxBytesMB.rawValue)) * 1024 * 1024
            )
        }
        set {
            set(newValue.days, for: .retentionDays)
            set(newValue.maxItems, for: .maxItems)
            set(max(16, newValue.maxBytes / (1024 * 1024)), for: .maxBytesMB)
        }
    }

    // MARK: - 重置

    /// 清空全部偏好，回到注册默认值。只用于设置页“恢复默认”。
    func resetToDefaults() {
        for key in Key.allCases {
            defaults.removeObject(forKey: key.rawValue)
        }
        NotificationCenter.default.post(name: .pinSnapPreferencesDidChange, object: nil)
    }

    // MARK: - 内部

    private func set(_ value: Any, for key: Key) {
        defaults.set(value, forKey: key.rawValue)
        postChange(key)
    }

    private func setEncodable<T: Encodable>(_ value: T?, for key: Key) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key.rawValue)
        } else {
            defaults.removeObject(forKey: key.rawValue)
        }
        postChange(key)
    }

    private func decode<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        guard let data = defaults.data(forKey: key.rawValue), !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func postChange(_ key: Key) {
        let name = Notification.Name.pinSnapPreferencesDidChange
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: key.rawValue)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: key.rawValue)
            }
        }
    }
}
