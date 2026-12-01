// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PerekeyCore
import PerekeyInput
import SwiftUI

/// Settings → Shortcuts: preset, one recorder per action, Caps Lock.
struct ShortcutsPane: View {
    let store: SettingsStore
    let recording: ShortcutRecording

    /// The languages of the installed layouts. English and Russian rows stay
    /// even without such a layout: the presets bind them.
    var languages: [String] = ["en", "ru"]

    /// A row to select each language: the installed ones, English and Russian,
    /// and any other language a shortcut is already recorded for.
    private var actions: [HotkeyAction] {
        var codes = ["en", "ru"]
        for code in languages + store.settings.hotkeys.compactMap({ binding -> String? in
            if case let .selectLanguage(code) = binding.action { code } else { nil }
        }) where !codes.contains(code) {
            codes.append(code)
        }
        return [.switchLayout, .convertLastWord, .toggleAutoswitch, .undoLastCorrection]
            + codes.map { .selectLanguage($0) } + [.changeCase, .transliterate, .pastePlain]
    }

    /// Languages the two-keys preset has no key for.
    private var unboundLanguages: [String] {
        guard store.settings.preset == .separateKeys else { return [] }
        return languages.filter { $0 != "en" && $0 != "ru" && store.settings.trigger(for: .selectLanguage($0)) == nil }
    }

    var body: some View {
        PKPane(title: Text("Shortcuts")) {
            Text("Pick a set by habit or record your own. A shortcut of modifiers alone fires when you release the keys.")
                .font(PK.Font.body)
                .foregroundStyle(Color.pkInk2)
                .fixedSize(horizontal: false, vertical: true)
            presetSection
            if !unboundLanguages.isEmpty {
                PKNote(Text("These keys select English and Russian. For \(unboundLanguages.map(LanguageNames.name(of:)).joined(separator: ", ")) record a shortcut below."))
                    .pkCard()
            }
            actionsSection
            capsLockSection
        }
    }

    private var presetSection: some View {
        PKGroup(header: Text("Preset"), anchor: "shortcuts.preset") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], alignment: .leading, spacing: 10) {
                let system = SystemShortcuts.current()
                ForEach(HotkeyPreset.offered(system: system, selected: store.settings.preset), id: \.self) { preset in
                    PresetChip(title: preset.title, note: preset.note(system: system),
                               isSelected: store.settings.preset == preset, anchor: anchor(of: preset)) {
                        recording.stop()
                        store.update { $0.apply(preset) }
                    }
                }
            }
            .padding(PK.Space.md)
        }
    }

    /// The entry in the Settings search. "As now in macOS" is not in it: the chip comes and goes with the system shortcut.
    private func anchor(of preset: HotkeyPreset) -> String? {
        switch preset {
        case .standard: "shortcuts.preset-shift" // search: title in TriggerText.swift
        case .windowsAltShift: "shortcuts.preset-option-shift" // search: title in TriggerText.swift
        case .windowsControlShift: "shortcuts.preset-control-shift" // search: title in TriggerText.swift
        case .commandShift: "shortcuts.preset-command-shift" // search: title in TriggerText.swift
        case .doubleShift: "shortcuts.preset-double-shift" // search: title in TriggerText.swift
        case .separateKeys: "shortcuts.preset-two-keys" // search: title in TriggerText.swift
        case .system: nil
        }
    }

    private var actionsSection: some View {
        PKGroup {
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                if index > 0 { PKDivider() }
                PKRow(Text(verbatim: TriggerText.name(of: action)), detail: detail(of: action), anchor: anchor(of: action)) {
                    ShortcutRecorderButton(action: action, store: store, recording: recording)
                }
            }
            ForEach(recording.conflictTexts, id: \.self) { text in
                PKCallout(Text(text))
            }
        }
    }

    /// The entry in the Settings search; the rows that select a language are not in it.
    private func anchor(of action: HotkeyAction) -> String? {
        switch action {
        case .switchLayout: "shortcuts.switch-layout" // search: title in TriggerText.swift
        case .convertLastWord: "shortcuts.retype" // search: title in TriggerText.swift
        case .toggleAutoswitch: "shortcuts.autoswitch" // search: title in TriggerText.swift
        case .undoLastCorrection: "shortcuts.undo" // search: title in TriggerText.swift
        case .changeCase: "shortcuts.change-case" // search: title in TriggerText.swift
        case .transliterate: "shortcuts.transliterate" // search: title in TriggerText.swift
        case .pastePlain: "shortcuts.paste-plain" // search: title in TriggerText.swift
        case .selectLanguage: nil
        }
    }

    private func detail(of action: HotkeyAction) -> Text? {
        switch action {
        case .switchLayout: switchDetail
        case .changeCase: Text("Press again to go lower, Title, UPPER.")
        case .transliterate: Text("Selection only: Cyrillic to Latin and back.")
        case .pastePlain: Text("Off until you record a key with modifiers, such as ⌃⌥V.")
        case .undoLastCorrection: Text("Backspace right after a correction does the same.")
        default: nil
        }
    }

    /// Without a shortcut of Perekey's, the keys macOS switches with.
    private var switchDetail: Text? {
        guard store.settings.trigger(for: .switchLayout) == nil,
              let trigger = SystemShortcuts.current().inputSwitches.first else { return nil }
        return Text("macOS switches with \(TriggerText.keycaps(of: trigger).joined(separator: " ")).")
    }

    private var capsLockSection: some View {
        PKGroup(header: Text("Caps Lock"), anchor: "shortcuts.caps-lock") {
            PKRow(Text("How to use Caps Lock"), anchor: "shortcuts.caps-lock-mode") {
                PKSegmented(items: [
                    .init(value: .untouched, label: Text("Don't touch")),
                    .init(value: .system, label: Text("Like macOS")),
                    .init(value: .instant, label: Text("Instant")),
                ], selection: capsLockBinding)
                .frame(width: 280)
            }

            switch store.settings.capsLock {
            case .untouched:
                EmptyView()
            case .system:
                PKDivider()
                // search: skip (shown only in some states)
                PKRow(Text("Uses the macOS setting “Use Caps Lock to switch to and from ABC”. macOS adds a short delay.")) {
                    Button("Open Keyboard Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.pkSecondary)
                }
            case .instant:
                PKDivider()
                PKNote(Text("Perekey remaps Caps Lock and gives it back when it quits."))
                if CapsLockRemapper.isKarabinerRunning {
                    PKCallout(Text("Karabiner-Elements is running. Its rules may override this."))
                }
            }
            if store.capsLockFailed {
                PKCallout(Text("macOS refused to change Caps Lock."), symbol: "xmark.octagon.fill", tone: .error)
            }
            if CapsLockRemapper.isRemapped {
                PKCalloutButton(Text("Restore Caps Lock"), symbol: "arrow.uturn.backward") { store.setCapsLock(.untouched) }
            }
        }
    }

    private var capsLockBinding: Binding<CapsLockMode> {
        Binding(
            get: { store.settings.capsLock },
            set: { mode in
                if mode == .instant, !confirmReplacingForeignRemap() { return }
                store.setCapsLock(mode)
            }
        )
    }

    /// Instant mode replaces someone else's Caps Lock remap: ask first.
    private func confirmReplacingForeignRemap() -> Bool {
        guard CapsLockRemapper.foreignCapsLockRemap != nil else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Replace the existing Caps Lock remapping?")
        alert.informativeText = String(localized: "Caps Lock is already remapped on this Mac. Instant mode will replace that remapping.")
        alert.addButton(withTitle: String(localized: "Replace"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// One choice in a preset grid. Onboarding reuses it, with an extra Caps Lock choice.
/// Selected: 2.5pt indigo ring with glow, plus a checkmark (a ring alone vanishes
/// for people who cannot tell the tint apart).
struct PresetChip: View {
    let title: String
    let note: String
    let isSelected: Bool
    /// Its entry in the Settings search; `nil` where the chip is not in Settings.
    var anchor: String?
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PK.Radius.segment, style: .continuous)
        Button(action: action) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(PK.Font.bodyStrong).foregroundStyle(Color.pkInk)
                    Text(verbatim: note).font(PK.Font.caption).foregroundStyle(Color.pkInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.pkIndigo : Color.pkInk3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pkPlate, in: shape)
            .overlay(shape.strokeBorder(isSelected ? Color.pkIndigo : Color.pkRule, lineWidth: isSelected ? 2.5 : 0.5))
            .shadow(color: isSelected ? Color.pkGlow : .clear, radius: 7, y: 4)
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .pkAnimation(PK.Motion.spring, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .pkAnchor(anchor)
    }
}

/// Press scales to .95 (picker tiles) with the press curve.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .pkAnimation(PK.Motion.press, value: configuration.isPressed)
    }
}
