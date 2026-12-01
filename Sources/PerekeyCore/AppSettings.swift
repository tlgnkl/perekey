// SPDX-License-Identifier: GPL-3.0-or-later

/// How Caps Lock takes part in switching layouts.
public enum CapsLockMode: String, CaseIterable, Hashable, Sendable, Codable {
    /// Perekey does not touch Caps Lock.
    case untouched
    /// The macOS setting "Use Caps Lock to switch to and from ABC". Perekey
    /// only shows where it is: no risk, but macOS adds a short delay.
    case system
    /// Caps Lock is remapped to F18 with `hidutil`, and F18 switches the
    /// layout at once. Perekey removes the remap when it quits.
    case instant
}

/// Which edits the hint at the caret reports.
public enum CaretHintMode: String, CaseIterable, Hashable, Sendable, Codable {
    /// Automatic switches and manual retypes.
    case all
    /// Only what Perekey did by itself.
    case automatic
    case off

    /// Whether the hint shows for an edit that is `automatic` or the user's own retype.
    public func shows(automatic: Bool) -> Bool {
        switch self {
        case .all: true
        case .automatic: automatic
        case .off: false
        }
    }
}

/// A sound for one event: on or off, and the name of a system sound
/// (a file in /System/Library/Sounds, without the extension).
public struct SoundSetting: Hashable, Sendable, Codable {
    public var isOn: Bool
    public var name: String

    public init(isOn: Bool = false, name: String) {
        self.isOn = isOn
        self.name = name
    }

    public static let layoutSwitch = SoundSetting(name: "Tink")
    public static let correction = SoundSetting(name: "Glass")
}

/// The user's settings as stored on disk.
///
/// Decoding tolerates missing keys, so settings written by an older version
/// still load after new ones are added.
public struct AppSettings: Hashable, Sendable {
    public var hotkeys: [HotkeyBinding]
    public var capsLock: CapsLockMode
    public var autoswitch: Bool
    /// Whether the user has been through the onboarding window. It opens once, on first launch.
    public var onboardingDone: Bool
    /// The user's rules per app, keyed by bundle ID. Apps without a rule use `AppModes`.
    public var apps: [String: AppRule]
    /// The user's rules per site in Safari and Chromium browsers, keyed by normalized host.
    /// A site rule wins over the browser's app rule.
    public var sites: [String: SiteRule]
    /// The word lists: never touched (the user's own and the learned ones) and always fixed.
    public var words: WordRules
    /// Played on the main thread when a shortcut selects a layout. Off by default.
    public var layoutSound: SoundSetting
    /// Played after a successful retype. Off by default.
    public var correctionSound: SoundSetting
    /// Sparkle checks for updates on its own schedule. On by default. Off, Perekey
    /// makes no network requests unless the user clicks "Check Now".
    public var checkForUpdates: Bool
    /// The stage 4 corrections, each with its own switch.
    public var corrections: TextCorrections
    /// Typo correction (Settings → General, «Correct typos»). Off by default
    /// until it meets the plan's metric (docs/classifier.md, «Опечатки»).
    public var typoCorrection: Bool
    /// Which edits the hint at the caret reports (Settings → General).
    public var caretHint: CaretHintMode
    /// Opt-in counters of corrections per day (`UsageStats`). Off by default.
    public var statistics = false
    /// What the user chose for «Мои слова»: nil while they never touched the
    /// switch (the default holds), a value once they did. The file keeps a
    /// choice only: a default that changes later reaches those who never chose.
    public var personalWordsChoice: Bool?
    /// «Мои слова»: Perekey keeps keyed fingerprints of the words the user
    /// often types, so it does not switch or fix them (docs/classifier.md,
    /// «Личный словарь»). On by default (decision Р3 of 2026-12-01, after the
    /// measure of stage 2); a choice of the user is kept. The words themselves
    /// are not a setting: the export carries this switch and not the lexicon.
    public var personalWords: Bool {
        get { personalWordsChoice ?? Self.personalWordsDefault }
        set { personalWordsChoice = newValue }
    }

    /// The value while the user has chosen nothing.
    public static let personalWordsDefault = true

    /// The mark that the old `personalWords: false` was read once, as «no choice» or as a choice. It
    /// lives in the file itself: a reset of the defaults or a build with another bundle id on the same
    /// folder (dev, RECORD) neither migrates again nor wipes a «off» the user chose. A file without it
    /// is an old one; every save writes it. (A build before this one drops the key when it saves; see CHANGELOG.)
    public var personalWordsMigrated = true

    /// Set by `SettingsFile` when it loads a file without the mark and no lexicon was ever kept
    /// beside it: that `false` is the old default, no choice. Without it a `false` in the file is a choice.
    public static let personalWordsUntouchedKey = CodingUserInfoKey(rawValue: "perekey.personalWordsUntouched")!
    /// How the menu bar item looks (Settings → General, «Menu bar»).
    public var menuBarIcon: MenuBarIconStyle = .capsule
    /// When the menu bar item is on screen.
    public var menuBarVisibility: MenuBarVisibility = .always
    /// Which blocks of the menu show (Settings → General, «Menu»); only the differences are stored.
    public var menu = MenuLayout()

    public init(hotkeys: [HotkeyBinding] = HotkeyPreset.default.hotkeys, capsLock: CapsLockMode = .untouched,
                autoswitch: Bool = true, onboardingDone: Bool = false, apps: [String: AppRule] = [:],
                words: WordRules = WordRules(), sites: [String: SiteRule] = [:],
                layoutSound: SoundSetting = .layoutSwitch, correctionSound: SoundSetting = .correction,
                checkForUpdates: Bool = true, typoCorrection: Bool = true,
                corrections: TextCorrections = TextCorrections(), caretHint: CaretHintMode = .all)
    {
        self.caretHint = caretHint
        self.checkForUpdates = checkForUpdates
        self.corrections = corrections
        self.typoCorrection = typoCorrection
        self.sites = sites
        self.layoutSound = layoutSound
        self.correctionSound = correctionSound
        self.apps = apps
        self.words = words
        self.hotkeys = hotkeys
        self.capsLock = capsLock
        self.autoswitch = autoswitch
        self.onboardingDone = onboardingDone
    }

    /// The preset these shortcuts are, or `nil` for the user's own set.
    public var preset: HotkeyPreset? { HotkeyPreset(matching: hotkeys) }

    public mutating func apply(_ preset: HotkeyPreset) {
        hotkeys = preset.hotkeys
    }

    /// Sets the shortcut of an action; `nil` removes it.
    public mutating func setTrigger(_ trigger: Trigger?, for action: HotkeyAction) {
        hotkeys.removeAll { $0.action == action }
        if let trigger { hotkeys.append(HotkeyBinding(trigger, action: action)) }
    }

    public func trigger(for action: HotkeyAction) -> Trigger? {
        hotkeys.first { $0.action == action }?.trigger
    }

    /// The mode in force for an app: see `AppModes.effectiveMode`.
    public func effectiveMode(bundleID: String, isGame: Bool) -> AppMode {
        AppModes.effectiveMode(bundleID: bundleID, isGame: isGame, rules: apps)
    }

    /// The snapshot for the event tap, with dictation off.
    public var snapshot: Settings { snapshot(voice: VoiceSettings()) }

    /// The snapshot for the event tap. In `.instant` mode Caps Lock arrives as
    /// F18, which switches the layout. While a tap of the right Option key
    /// starts dictation, the shortcuts on either Option key take only the
    /// left one. Neither is saved: `hotkeys` stay as the user set them, and
    /// the shortcuts UI still sees its preset.
    public func snapshot(voice: VoiceSettings) -> Settings {
        var hotkeys = hotkeys
        if capsLock == .instant {
            hotkeys.append(HotkeyBinding(.key(keyCode: KeyCode.f18, modifiers: []), action: .switchLayout))
        }
        let voiceTrigger = voice.activeTrigger
        if let voiceTrigger { hotkeys = voiceTrigger.narrowing(hotkeys) }
        var exceptions = Set(words.mine)
        for learned in words.learned where learned.app == nil { exceptions.insert(learned.word) }
        // Never-touch wins: an imported file may have a word on both kinds of list.
        let alwaysFix = words.alwaysFixTable.filter { key, spelling in
            !exceptions.contains(key) && !exceptions.contains(spelling)
        }
        return Settings(hotkeys: hotkeys, autoswitch: autoswitch, exceptions: exceptions,
                        appExceptions: words.learnedByApp, alwaysFix: alwaysFix,
                        learnFromUndos: words.learnFromUndos, corrections: corrections,
                        typoCorrection: typoCorrection, voice: voiceTrigger)
    }
}

extension AppSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case hotkeys, capsLock, autoswitch, onboardingDone, apps, words, sites, layoutSound, correctionSound
        case checkForUpdates, typoCorrection, corrections, caretHint, statistics, personalWordsChoice = "personalWords", personalWordsMigrated, menuBarIcon, menuBarVisibility
        case menu
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        hotkeys = try container.decodeIfPresent([HotkeyBinding].self, forKey: .hotkeys) ?? defaults.hotkeys
        capsLock = (try? container.decodeIfPresent(CapsLockMode.self, forKey: .capsLock)) ?? defaults.capsLock
        autoswitch = try container.decodeIfPresent(Bool.self, forKey: .autoswitch) ?? defaults.autoswitch
        onboardingDone = try container.decodeIfPresent(Bool.self, forKey: .onboardingDone) ?? defaults.onboardingDone
        apps = (try? container.decodeIfPresent([String: AppRule].self, forKey: .apps)) ?? defaults.apps
        words = (try? container.decodeIfPresent(WordRules.self, forKey: .words)) ?? defaults.words
        sites = (try? container.decodeIfPresent([String: SiteRule].self, forKey: .sites)) ?? defaults.sites
        layoutSound = (try? container.decodeIfPresent(SoundSetting.self, forKey: .layoutSound)) ?? defaults.layoutSound
        correctionSound = (try? container.decodeIfPresent(SoundSetting.self, forKey: .correctionSound))
            ?? defaults.correctionSound
        checkForUpdates = (try? container.decodeIfPresent(Bool.self, forKey: .checkForUpdates)) ?? defaults.checkForUpdates
        corrections = (try? container.decodeIfPresent(TextCorrections.self, forKey: .corrections))
            ?? defaults.corrections
        typoCorrection = (try? container.decodeIfPresent(Bool.self, forKey: .typoCorrection)) ?? defaults.typoCorrection
        caretHint = (try? container.decodeIfPresent(CaretHintMode.self, forKey: .caretHint)) ?? defaults.caretHint
        statistics = (try? container.decodeIfPresent(Bool.self, forKey: .statistics)) ?? defaults.statistics
        personalWordsChoice = try? container.decodeIfPresent(Bool.self, forKey: .personalWordsChoice)
        let marked = (try? container.decodeIfPresent(Bool.self, forKey: .personalWordsMigrated)) == true
        if !marked, personalWordsChoice == false, decoder.userInfo[Self.personalWordsUntouchedKey] as? Bool == true {
            personalWordsChoice = nil
        }
        personalWordsMigrated = true
        menuBarIcon = (try? container.decodeIfPresent(MenuBarIconStyle.self, forKey: .menuBarIcon)) ?? defaults.menuBarIcon
        menuBarVisibility = (try? container.decodeIfPresent(MenuBarVisibility.self, forKey: .menuBarVisibility))
            ?? defaults.menuBarVisibility
        menu = (try? container.decodeIfPresent(MenuLayout.self, forKey: .menu)) ?? defaults.menu
    }
}
