// SPDX-License-Identifier: GPL-3.0-or-later

import PerekeyCore
import AppKit
import os
import PerekeyInput
import SwiftUI

/// Settings → Words: the user's word rules. "Don't touch: mine" are typed in
/// by the user, "Don't touch: learned" come from undone corrections, and
/// "Always fix" switch at the word end whatever the score.
struct WordsPane: View {
    let store: SettingsStore
    /// The installed layouts: a word conflicts with a list in any of its readings.
    var layouts: [LayoutMap] = []
    /// Says whether a word is among the 1000 most frequent. The classifier model will provide it.
    var isFrequent: (String) -> Bool = { _ in false }
    /// The link to «My words» in Privacy: shown when the window has the lexicon's store.
    var showsMyWords = false
    var openPrivacy: () -> Void = {}

    /// Where the answers given here are written, as `InputController.answer` writes them.
    var learningJournal = LearningJournalFile()

    private let draft: State<String>
    private let alwaysDraft: State<String>
    private let found = State(initialValue: FoundTracker())

    init(store: SettingsStore, layouts: [LayoutMap] = [], isFrequent: @escaping (String) -> Bool = { _ in false },
         showsMyWords: Bool = false, openPrivacy: @escaping () -> Void = {},
         initialDraft: String = "", initialAlwaysDraft: String = "")
    {
        self.store = store
        self.showsMyWords = showsMyWords
        self.openPrivacy = openPrivacy
        self.layouts = layouts
        self.isFrequent = isFrequent
        draft = State(initialValue: initialDraft)
        alwaysDraft = State(initialValue: initialAlwaysDraft)
    }

    private var words: WordRules { store.settings.words }
    private var validation: WordRules.Validation {
        words.validate(draft.wrappedValue, readings: readings(of: draft.wrappedValue), isFrequent: isFrequent)
    }

    private var alwaysValidation: WordRules.Validation {
        words.validate(alwaysDraft.wrappedValue, for: .always, readings: readings(of: alwaysDraft.wrappedValue))
    }

    private func readings(of word: String) -> [String] { WordRules.readings(of: word, in: layouts) }

    var body: some View {
        PKPane(title: Text("Words")) {
            Text("Perekey never touches the “Don't touch” words and always fixes the “Always fix” ones, in any layout. Words waiting for your answer are still fixed.")
                .font(PK.Font.body)
                .foregroundStyle(Color.pkInk2)
                .fixedSize(horizontal: false, vertical: true)
            mineSection
            if !words.pendingCandidates.isEmpty { candidatesSection }
            learnedSection
            alwaysSection
            if showsMyWords { myWordsSection }
        }
    }

    /// Words the user types again and again are not a list one can show: the
    /// lexicon keeps fingerprints, not text. The group points to where it is set.
    private var myWordsSection: some View {
        PKGroup(header: Text("Words you often type"), anchor: "words.often") {
            PKRow(Text("Learn my words"),
                  detail: Text("Perekey can remember them as fingerprints, not as text, and stop switching and fixing them. The switch is in Privacy."),
                  anchor: "words.my-words") {
                Button("Open Privacy", action: openPrivacy)
                    .buttonStyle(.pkSecondary)
            }
        }
    }

    private var mineSection: some View {
        PKGroup(header: Text("Don't touch: mine") + Text(count(words.mine.count)).foregroundStyle(Color.pkInk3),
                anchor: "words.mine") {
            HStack(spacing: 8) {
                TextField("Word", text: draft.projectedValue, prompt: Text("Add a word"))
                    .labelsHidden()
                    .pkField()
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.pkPrimary)
                    .disabled(![.ok, .frequent].contains(validation))
            }
            .padding(PK.Space.md)
            if let message = message {
                PKCallout(Text(message.text), symbol: message.symbol, tone: .warn, quiet: !message.warning)
            }
            if words.mine.isEmpty {
                PKDivider()
                PKNote(Text("No words yet."))
            }
            VStack(spacing: 0) {
                ForEach(words.mine, id: \.self) { word in
                    VStack(spacing: 0) {
                        PKDivider()
                        PKRow(Text(word)) {
                            Button("Remove") { store.update { $0.words.remove(word) } }
                                .buttonStyle(.pkLink)
                        }
                        .pkFound("mine:" + word, tracker: found.wrappedValue)
                    }
                    .pkRowTransition()
                }
            }
            .pkListChanges(words.mine)
            .onChange(of: words.mine) { old, new in
                for word in new where !old.contains(word) { found.wrappedValue.mark("mine:" + word) }
            }
        }
    }

    /// Words that reached their threshold but were not answered: the hint is
    /// off, or the question went away.
    private var candidatesSection: some View {
        let pending = words.pendingCandidates
        return PKGroup(header: Text("Waiting for your answer") + Text(count(pending.count)).foregroundStyle(Color.pkInk3),
                       anchor: "words.candidates") {
            VStack(spacing: 0) {
                ForEach(pending, id: \.id) { item in
                    let choices = words.question(for: item).choices
                    VStack(spacing: 0) {
                        PKDivider()
                        PKRow(Text(item.word)) {
                            HStack(spacing: 12) {
                                if let app = item.app {
                                    Text(Self.appName(app))
                                        .font(PK.Font.caption)
                                        .foregroundStyle(Color.pkInk2)
                                }
                                if choices.contains(.here) {
                                    Button("Don't touch here") { decide(item, .here) }.buttonStyle(.pkLink)
                                }
                                Button("Everywhere") { decide(item, .everywhere) }.buttonStyle(.pkLink)
                                Button("Remove") { decide(item, .no) }.buttonStyle(.pkLink)
                            }
                        }
                    }
                    .pkRowTransition()
                }
            }
            .pkListChanges(pending.map(\.id))
        }
    }

    private func decide(_ item: LearningCandidate, _ answer: LearningAnswer) {
        let readings = readings(of: item.word)
        let now = Date().timeIntervalSince1970
        let question = words.question(for: item)
        var learned: LearnedWord?
        store.update { learned = $0.words.decide(item, answer, at: now, readings: readings) }
        journal(LearningJournal.Entry(answer: answer, to: question, learned: learned, at: now))
    }

    private func learnEverywhere(_ item: LearnedWord) {
        let now = Date().timeIntervalSince1970
        var learned: LearnedWord?
        store.update { learned = $0.words.learnEverywhere(item.word, at: now) }
        guard let learned else { return }
        journal(LearningJournal.Entry(answer: .everywhere, to: LearningQuestion(word: item.word, app: item.app),
                                      learned: learned, at: now))
    }

    private func forget(_ item: LearnedWord) {
        store.update { $0.words.forget(item.word, app: item.app) }
        journal(LearningJournal.Entry(forgot: item, at: Date().timeIntervalSince1970))
    }

    private func journal(_ entry: LearningJournal.Entry) {
        do {
            try learningJournal.append(entry)
        } catch {
            Logger(subsystem: "app.perekey", category: "settings")
                .error("Learning journal not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var learnedSection: some View {
        PKGroup(header: Text("Don't touch: learned") + Text(count(words.learned.count)).foregroundStyle(Color.pkInk3),
                anchor: "words.learned") {
            PKRow(Text("Learn from undone corrections"), anchor: "words.learn") {
                Toggle("Learn from undone corrections", isOn: learnBinding)
                    .labelsHidden()
                    .toggleStyle(.pkSwitch)
            }
            if words.learned.isEmpty {
                PKDivider()
                PKNote(Text("Words you undo after a correction appear here."))
            }
            VStack(spacing: 0) {
                ForEach(words.learned, id: \.id) { item in
                    VStack(spacing: 0) {
                        PKDivider()
                        PKRow(Text(item.word)) {
                            HStack(spacing: 12) {
                                if let app = item.app {
                                    Text(Self.appName(app))
                                        .font(PK.Font.caption)
                                        .foregroundStyle(Color.pkInk2)
                                }
                                if item.undoCount > 1 {
                                    Text("undone \(item.undoCount) times")
                                        .font(PK.Font.caption)
                                        .foregroundStyle(Color.pkInk2)
                                }
                                Text(Date(timeIntervalSince1970: item.lastUndoneAt).formatted(date: .abbreviated, time: .omitted))
                                    .font(PK.Font.caption)
                                    .foregroundStyle(Color.pkInk2)
                                if item.app != nil {
                                    Button("Everywhere") { learnEverywhere(item) }
                                        .buttonStyle(.pkLink)
                                }
                                Button("Forget") { forget(item) }
                                    .buttonStyle(.pkLink)
                            }
                        }
                        .pkFound("learned:" + item.id, tracker: found.wrappedValue)
                    }
                    .pkRowTransition()
                }
            }
            .pkListChanges(words.learned.map(\.id))
            .onChange(of: words.learned.map(\.id)) { old, new in
                for word in new where !old.contains(word) { found.wrappedValue.mark("learned:" + word) }
            }
            if !words.learned.isEmpty {
                PKDivider()
                PKRow(Text(verbatim: "")) {
                    Button("Forget all") { store.update { $0.words.forgetAllLearned() } }
                        .buttonStyle(.pkSecondary)
                }
            }
        }
    }

    private var alwaysSection: some View {
        PKGroup(header: Text("Always fix") + Text(count(words.always.count)).foregroundStyle(Color.pkInk3),
                anchor: "words.always") {
            HStack(spacing: 8) {
                TextField("Word", text: alwaysDraft.projectedValue, prompt: Text("The word as it should come out"))
                    .labelsHidden()
                    .pkField()
                    .onSubmit(addAlways)
                Button("Add", action: addAlways)
                    .buttonStyle(.pkPrimary)
                    .disabled(alwaysValidation != .ok)
            }
            .padding(PK.Space.md)
            if let message = alwaysMessage {
                PKCallout(message.text, symbol: message.symbol, tone: .warn, quiet: true)
            }
            if words.always.isEmpty {
                PKDivider()
                PKNote(Text("Typed in the other layout, these words switch after a space even when Perekey is unsure. Passwords, code and digits stay as typed."))
            }
            VStack(spacing: 0) {
                ForEach(words.always, id: \.self) { word in
                    VStack(spacing: 0) {
                        PKDivider()
                        PKRow(Text(word)) {
                            Button("Remove") { store.update { $0.words.stopFixing(word) } }
                                .buttonStyle(.pkLink)
                        }
                        .pkFound("always:" + word, tracker: found.wrappedValue)
                    }
                    .pkRowTransition()
                }
            }
            .pkListChanges(words.always)
            .onChange(of: words.always) { old, new in
                for word in new where !old.contains(word) { found.wrappedValue.mark("always:" + word) }
            }
        }
    }

    /// The app's name, or its bundle ID when it is not installed.
    private static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func count(_ number: Int) -> String { number == 0 ? "" : "  \(number)" }

    private var learnBinding: Binding<Bool> {
        Binding(
            get: { store.settings.words.learnFromUndos },
            set: { value in store.update { $0.words.learnFromUndos = value } }
        )
    }

    private func add() {
        guard [.ok, .frequent].contains(validation) else { return }
        let word = draft.wrappedValue
        let readings = readings(of: word)
        store.update { $0.words.add(word, readings: readings) }
        draft.wrappedValue = ""
    }

    private func addAlways() {
        guard alwaysValidation == .ok else { return }
        let word = alwaysDraft.wrappedValue
        let readings = readings(of: word)
        store.update { $0.words.alwaysFix(word, readings: readings) }
        alwaysDraft.wrappedValue = ""
    }

    private var message: (text: LocalizedStringKey, symbol: String, warning: Bool)? {
        switch validation {
        case .ok, .empty: nil
        case .invalid: ("Use one word: letters, apostrophe and hyphen.", "xmark.circle", false)
        case .duplicate, .neverTouch, .tooShort: ("This word is already on a list.", "info.circle", false)
        case .frequent: ("This word will stop being corrected everywhere.", "exclamationmark.triangle.fill", true)
        }
    }

    private var alwaysMessage: (text: Text, symbol: String)? {
        switch alwaysValidation {
        case .ok, .empty, .frequent: nil
        case .invalid: (Text("Use one word: letters, apostrophe and hyphen."), "xmark.circle")
        case .tooShort: (Text("Use a word of 3 letters or more: shorter ones are too often meant as typed."), "info.circle")
        case .duplicate, .neverTouch: (Text("This word is already on a list."), "info.circle")
        }
    }
}
