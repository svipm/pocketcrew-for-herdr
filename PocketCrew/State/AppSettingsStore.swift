import Combine
import Foundation
import LocalAuthentication
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"

    var id: String { rawValue }

    var title: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }
}

@MainActor
final class AppSettingsStore: ObservableObject {
    static let terminalFontSizeRange: ClosedRange<Double> = 10.0...18.0
    static let defaultTerminalFontSize: Double = 12.5
    static let defaultQuickPrompts: [String] = [
        "继续执行",
        "运行测试并修复错误",
        "总结当前改动",
        "解释刚才的报错"
    ]

    private enum Keys {
        static let appearance = "pocketcrew.settings.appearance"
        static let terminalFontSize = "pocketcrew.settings.terminalFontSize"
        static let hapticsEnabled = "pocketcrew.settings.hapticsEnabled"
        static let appLockEnabled = "pocketcrew.settings.appLockEnabled"
        static let quickPrompts = "pocketcrew.settings.quickPrompts"
    }

    private let userDefaults: UserDefaults

    @Published var appearance: AppAppearance {
        didSet {
            userDefaults.set(appearance.rawValue, forKey: Keys.appearance)
        }
    }

    @Published var terminalFontSize: Double {
        didSet {
            let clamped = Self.clampFontSize(terminalFontSize)
            if clamped != terminalFontSize {
                terminalFontSize = clamped
                return
            }
            userDefaults.set(terminalFontSize, forKey: Keys.terminalFontSize)
        }
    }

    @Published var hapticsEnabled: Bool {
        didSet {
            userDefaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
            PocketHaptics.isEnabled = hapticsEnabled
        }
    }

    @Published var appLockEnabled: Bool {
        didSet {
            userDefaults.set(appLockEnabled, forKey: Keys.appLockEnabled)
            if !appLockEnabled {
                isLocked = false
            }
        }
    }

    @Published var isLocked: Bool

    @Published var quickPrompts: [String] {
        didSet {
            userDefaults.set(quickPrompts, forKey: Keys.quickPrompts)
        }
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if let storedAppearance = userDefaults.string(forKey: Keys.appearance),
           let parsed = AppAppearance(rawValue: storedAppearance) {
            self.appearance = parsed
        } else {
            self.appearance = .system
        }

        if userDefaults.object(forKey: Keys.terminalFontSize) != nil {
            self.terminalFontSize = Self.clampFontSize(userDefaults.double(forKey: Keys.terminalFontSize))
        } else {
            self.terminalFontSize = Self.defaultTerminalFontSize
        }

        if userDefaults.object(forKey: Keys.hapticsEnabled) != nil {
            self.hapticsEnabled = userDefaults.bool(forKey: Keys.hapticsEnabled)
        } else {
            self.hapticsEnabled = true
        }

        let lockEnabled = userDefaults.bool(forKey: Keys.appLockEnabled)
        self.appLockEnabled = lockEnabled
        self.isLocked = lockEnabled

        if let savedPrompts = userDefaults.stringArray(forKey: Keys.quickPrompts) {
            self.quickPrompts = savedPrompts
        } else {
            self.quickPrompts = Self.defaultQuickPrompts
        }

        PocketHaptics.isEnabled = self.hapticsEnabled
    }

    var canUseDeviceAuthentication: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    var biometryDisplayName: String {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch context.biometryType {
        case .faceID:
            return "面容 ID"
        case .touchID:
            return "触控 ID"
        case .opticID:
            return "光学 ID"
        default:
            return "设备密码"
        }
    }

    func lockIfEnabled() {
        guard appLockEnabled else { return }
        isLocked = true
    }

    @discardableResult
    func authenticate(reason: String = "验证身份以解锁 PocketCrew", forcePrompt: Bool = false) async -> Bool {
        guard appLockEnabled || forcePrompt else {
            isLocked = false
            return true
        }

        let context = LAContext()
        context.localizedCancelTitle = "取消"

        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            // Simulator or device without passcode/biometrics: fail open cleanly so the user is not trapped.
            isLocked = false
            return true
        }

        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if appLockEnabled {
                isLocked = !success
            }
            return success
        } catch {
            if appLockEnabled {
                isLocked = true
            }
            return false
        }
    }

    func addQuickPrompt(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !quickPrompts.contains(trimmed) else { return }
        quickPrompts.append(trimmed)
    }

    func removeQuickPrompt(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) {
            guard quickPrompts.indices.contains(index) else { continue }
            quickPrompts.remove(at: index)
        }
    }

    func removeQuickPrompt(_ prompt: String) {
        quickPrompts.removeAll { $0 == prompt }
    }

    func resetQuickPrompts() {
        quickPrompts = Self.defaultQuickPrompts
    }

    private static func clampFontSize(_ value: Double) -> Double {
        min(max(value, terminalFontSizeRange.lowerBound), terminalFontSizeRange.upperBound)
    }
}
