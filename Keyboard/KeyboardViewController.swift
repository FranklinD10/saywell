import DictationCore
import TypingModel
import UIKit

/// The Saywell keyboard: ordinary typing keys, with the tones and a microphone in the bar above.
/// It records and transcribes by itself (`InKeyboardDictation`), tidies the text, puts it in the
/// tone the speaker picked and types it. If recording here ever fails, it asks the app instead,
/// which listens in the background and hands the transcript back through the shared folder.
/// Without a shared folder the keyboard still does all of its own work.
final class KeyboardViewController: UIInputViewController {
    private enum Mode: Equatable {
        case idle
        /// The app is being opened to turn listening on.
        case opening
        /// Start was sent; waiting for the app to say it is recording.
        case waitingToRecord
        case recording
        /// Stop was sent; waiting for the whole transcript.
        case finishing
        case cleaning
        case notice(String)
    }

    private var mode: Mode = .idle { didSet { modeSince = .now; render() } }
    private var modeSince = Date.now
    /// The id of the start command this keyboard last sent. Only states answering it count.
    private var turn: UUID?
    private var link: KeyboardLink? { DictateLink.link }
    /// The shared folder needs Full Access on a phone. The simulator does not enforce that and
    /// offers no way to grant it from outside, so there the check is skipped.
    private var canReachApp: Bool {
        #if targetEnvironment(simulator)
            true
        #else
            hasFullAccess
        #endif
    }
    private var observer: DarwinObserver?
    private var timer: Timer?
    private let memory: UserDefaults? = DictateLink.defaults

    /// The tone every dictation is typed in, until another is picked.
    private var tone: Tone {
        get { UserDefaults.standard.string(forKey: "tone").flatMap(Tone.init) ?? .clean }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "tone") }
    }
    /// The dictation typed last, so that picking a tone can change it where it stands.
    private var last: LastDictation?
    private var lastTypedAt = Date.distantPast
    /// Follows the last dictation in its box, to learn from the words put right by hand.
    private var watch: CorrectionWatch?
    /// How long a dictation can still be changed in a game, which can't say that it was sent.
    private static let changeableInGames: TimeInterval = 120
    /// Until something is typed after the keyboard opens. Only matters in a game: see `isGame`.
    private var isUntouched = true
    /// What a game's box held before this message.
    private var earlierMessages: String?
    /// What the tidying step is doing right now, for the label.
    private var step = Tone.clean
    /// What iOS said when it was last asked. The keyboard asks each time it opens.
    private var ready = Readiness()
    /// Whether there is an AI to change the tone with. Until iOS has answered, what it said before.
    private var canRewrite = UserDefaults.standard.bool(forKey: "canRewrite")
    /// True on an iPad: the bar has room for the tones next to the suggestions, and the keys are
    /// where Apple's iPad keyboard has them.
    private var isWide = false
    /// How much of the screen the keyboard takes right now.
    private var shownSize = KeyboardSize.full
    private let shrink = UIButton(type: .system)
    private let grow = UIButton(type: .system)
    /// Delete and Return, for when only the bar shows.
    private let barDelete = UIButton(type: .system)
    private let barReturn = UIButton(type: .system)
    private var barDeleteTimer: Timer?
    private let barWave = Waveform()
    private let leading = UIStackView()
    private let keysView = UIView()
    private let toneBar = UIStackView()
    private var toneButtons: [Tone: UIButton] = [:]
    private var wholeHeight: NSLayoutConstraint?
    private var keysHeight: NSLayoutConstraint?
    private static let barHeight: CGFloat = 44
    private lazy var typing = TypingAssistant(memory: memory)
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    /// The emoji keyboard: off, browsing the panel, or searching with the keys.
    private enum EmojiMode: Equatable { case off, browsing, searching }
    private var emojiMode: EmojiMode = .off { didSet { if emojiMode != oldValue { render() } } }
    private lazy var emojiRecents = EmojiRecents(defaults: memory)
    private lazy var emojiPanel: EmojiPanel? = typing.emojiIndex.map { EmojiPanel(index: $0, recents: emojiRecents) }
    private lazy var emojiSearch: EmojiSearchBar? = typing.emojiIndex.map { EmojiSearchBar(index: $0, recents: emojiRecents) }
    private var barContents: [UIView] = []
    private var cleaning: Task<Void, Never>?
    /// The recorder that works inside the keyboard. Made on first use.
    private var inKeyboard: InKeyboardDictation?
    /// True from the mic tap until the text is typed, while the keyboard records by itself.
    private var recordingHere = false
    /// Words recorded here that are not typed yet, for the app's history if the keyboard closes.
    private var untyped: (raw: String, id: UUID, startedAt: Date)?
    private var lastSeenNote = Date.distantPast
    /// Set when recording inside the keyboard failed: for the rest of this keyboard session
    /// the mic goes through the app, as it did before.
    private var inKeyboardBroken = false
    /// The user knows that the app stopped listening, and that a tap records here instead.
    private var knowsAppStopped = false
    private static let longestRecording: TimeInterval = 5 * 60
    private var recordingNumber = 0
    /// True right after a suggestion was picked, which adds a space: punctuation typed next
    /// goes before that space.
    private var autoSpace = false
    private var lastKeyWasSpace = false

    private let keyPad = KeyPad()
    private let panel = UIView()
    private let preview = UILabel()
    private let status = UILabel()
    private let source = UILabel()
    private let waveform = Waveform()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var levelTimer: Timer?
    private let message = UILabel()
    private let suggestionRow = UIStackView()
    private let mic = UIButton(type: .custom)
    private let done = UIButton(type: .custom)
    private let globe = UIButton(type: .system)
    /// Puts the keyboard away. An iPad's own keyboard has a key for this, a phone's doesn't.
    private let hide = UIButton(type: .system)
    private let undo = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    /// A rewrite under way, shown in the bar and cancelled if the keyboard goes.
    private var rewriting: Task<Void, Never>?
    /// The last text typed and the transcript it was tidied from, while the two can be swapped.
    private var swappable: (typed: TypedText, raw: String)? { didSet { render() } }

    private static let accent = KeyPad.accent

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
            StallWatch.start()
        #endif
        buildLayout()
        typing.load(from: self, dictionary: link?.readDictionary())
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        observer = DarwinObserver(DictateLink.stateChanged) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MemoryLog.sample()
            Task { @MainActor in self?.refresh() }
        }
        MemoryLog.note("appeared")
        Task { [weak self] in await self?.lookAround() }
        placeGlobe()
        keyPad.returnTitle = ReturnKeyLabel.title(for: textDocumentProxy.returnKeyType)
        barReturn.setTitle(keyPad.returnTitle, for: .normal)
        barReturn.setImage(keyPad.returnTitle == nil ? UIImage(systemName: "return") : nil, for: .normal)
        // Tells the app's setup screens that the keyboard is on screen with Full Access.
        try? link?.keyboardSeen(at: .now)
        if mode == .opening { mode = .idle }
        isUntouched = true
        earlierMessages = nil
        Task { [weak self] in
            // Once the keyboard is up and nobody is dictating.
            try? await Task.sleep(for: .seconds(2))
            if let self, self.timer != nil, !self.isBusy { SecondReading.warmUp() }
        }
        // A recording with no keyboard driving it (this one was restarted mid-dictation):
        // end it. The app keeps what was said.
        if mode == .idle, let state = link?.readState(), state.phase == .recording, state.isListening(now: .now) {
            send(.stop)
        }
        refresh()
        updateTyping()
    }

    /// Asks iOS what the keyboard may use, and shows the tones if that changed.
    private func lookAround() async {
        ready = await Readiness.look()
        guard ready.canRewrite != canRewrite else { return }
        canRewrite = ready.canRewrite
        UserDefaults.standard.set(canRewrite, forKey: "canRewrite")
        render()
        updateTyping()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        fitKeys()
    }

    /// Sizes the keys for the room iOS gives the keyboard: an iPad upright or on its side, or
    /// the small keyboard that floats on one.
    private func fitKeys() {
        let width = view.bounds.width
        guard width > 0 else { return }
        let screen = view.window?.windowScene?.screen ?? UIScreen.main
        let picked = size
        let metrics = KeyMetrics.fitting(width: width, screen: screen.bounds.size, size: picked)
        let new = metrics.isTablet ? picked : .full
        guard metrics != keyPad.metrics || new != shownSize else { return }
        keyPad.metrics = metrics
        isWide = metrics.isTablet
        shownSize = new
        let keysTall = new == .bar ? 0 : metrics.height
        keysView.isHidden = new == .bar
        keysHeight?.constant = keysTall
        wholeHeight?.constant = Self.barHeight + keysTall + 8
        placeGlobe()
        if new == .bar { emojiMode = .off }
        updateTyping()
    }

    /// How much of the screen the user wants an iPad's keyboard to take. Games have a size of their
    /// own, and start out with the lower keys.
    private var size: KeyboardSize {
        get { UserDefaults.standard.string(forKey: sizeKey).flatMap(KeyboardSize.init) ?? (isGame ? .low : .full) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: sizeKey) }
    }
    private var sizeKey: String { isGame ? "size-game" : "size-text" }

    private func resize(to new: KeyboardSize?) {
        guard let new else { return }
        size = new
        UIDevice.current.playInputClick()
        fitKeys()
    }

    /// An iPad has the globe among its keys. When those are away, and on a phone, it is in the bar.
    private func placeGlobe() {
        let isNeeded = needsInputModeSwitchKey
        if isNeeded, isWide, shownSize != .bar {
            if keyPad.globe !== globe {
                leading.removeArrangedSubview(globe)
                globe.removeFromSuperview()
                keyPad.globe = globe
            }
        } else {
            keyPad.globe = nil
            if globe.superview !== leading { leading.insertArrangedSubview(globe, at: 0) }
        }
        globe.isHidden = !isNeeded
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        SecondReading.keyboardCloses()
        learnFromCorrections()
        // The next time it opens may be another box, or the same one after the text was sent.
        last = nil
        swappable = nil
        observer = nil
        timer?.invalidate()
        timer = nil
        keyPad.stopRepeatingDelete()
        stopBarDelete()
        rewriting?.cancel()
        rewriting = nil
        levelTimer?.invalidate()
        levelTimer = nil
        // Nobody is looking at the keyboard any more: do not leave a recording running.
        // The app saves what was said.
        if recordingHere {
            // What was heard is kept in the app, uncleaned, like a recording the app made.
            let startedAt = inKeyboard?.startedAt
            let heard = inKeyboard?.cancel() ?? ""
            cleaning?.cancel()
            cleaning = nil
            if let untyped {
                save(raw: untyped.raw, id: untyped.id, startedAt: untyped.startedAt, result: nil)
            } else if !heard.isEmpty, let startedAt {
                save(raw: heard, id: UUID(), startedAt: startedAt, result: nil)
            }
            untyped = nil
            recordingHere = false
            mode = .idle
        } else if mode == .recording || mode == .waitingToRecord || mode == .finishing {
            send(.stop)
            mode = .idle
        }
    }

    // MARK: Actions

    /// `hasAsked` is true once iOS was asked, for this tap, whether the keyboard may record.
    private func micTapped(hasAsked: Bool = false) {
        guard canReachApp else {
            mode = .notice("Turn on Allow Full Access for Saywell in Settings, General, Keyboard, Keyboards.")
            return
        }
        if recordingHere {
            stopRecordingHere()
            return
        }
        // A tone still being made is about the text before.
        rewriting?.cancel()
        rewriting = nil
        switch mode {
        case .recording:
            send(.stop)
            mode = .finishing
        case .idle, .notice, .opening:
            #if DEBUG
                if let sound = Scripted.sound {
                    Task { finish(raw: await SecondReading.read(fileAt: sound) ?? "not ready", id: UUID(), recordedHereAt: .now) }
                    return
                }
                if Scripted.isOn {
                    finish(raw: Scripted.speech, id: UUID(), recordedHereAt: .now)
                    return
                }
            #endif
            // The app should record but no longer listens: an hour passed, or iOS closed it.
            // Recording here may stop the game's sound, so that takes a second tap.
            if Brain.recordsFromApp, !appIsListening, !knowsAppStopped {
                knowsAppStopped = true
                mode = .notice("Open Saywell once so it listens again, or tap the mic to record here.")
                return
            }
            // While the app holds the microphone, it records. Someone turned that on for a game
            // whose sound stops when the keyboard records, and two recorders can block each other.
            if !appIsListening, !inKeyboardBroken {
                if ready.canRecord {
                    startRecordingHere()
                    return
                }
                // iOS hasn't answered yet, or it did before the user allowed the microphone.
                if !hasAsked {
                    mode = .notice("Getting the microphone ready…")
                    let asked = modeSince
                    Task { [weak self] in
                        await self?.lookAround()
                        guard let self, self.modeSince == asked else { return }
                        self.mode = .idle
                        self.micTapped(hasAsked: true)
                    }
                    return
                }
            }
            // The other way needs the shared folder.
            guard let link else {
                mode = .notice(
                    ready.canRecord
                        ? "The microphone didn't start. Close the keyboard, open it and try again."
                        : "Open the Saywell app once and allow the microphone, then try again.")
                return
            }
            if appIsListening {
                start()
            } else {
                try? link.requestStart(at: .now)
                mode = open(DictateLink.listenURL) ? .opening : .notice(Self.openAppNotice)
            }
        case .waitingToRecord, .finishing, .cleaning:
            break
        }
    }

    private var appIsListening: Bool { link?.readState()?.isListening(now: .now) == true }

    private func cancelTapped() {
        if recordingHere {
            // Nothing is typed or saved.
            inKeyboard?.cancel()
            cleaning?.cancel()
            cleaning = nil
            untyped = nil
            recordingHere = false
            mode = .idle
            return
        }
        switch mode {
        case .waitingToRecord, .recording, .finishing:
            send(.cancel)
            turn = nil
            mode = .idle
        case .cleaning:
            // The words stay saved in the app; nothing is typed here.
            cleaning?.cancel()
            cleaning = nil
            mode = .idle
        default:
            break
        }
    }

    // MARK: Recording inside the keyboard

    private func startRecordingHere() {
        learnFromCorrections()
        swappable = nil
        last = nil
        show(words: "")
        recordingHere = true
        recordingNumber += 1
        mode = .waitingToRecord
        let recorder = inKeyboard ?? InKeyboardDictation(host: view)
        inKeyboard = recorder
        recorder.onEvent = { [weak self] event in self?.handle(event) }
        MemoryLog.note("mic-tapped")
        Rewriter.getReady(for: tone)
        recorder.start(dictionary: link?.readDictionary())
    }

    private func handle(_ event: InKeyboardDictation.Event) {
        guard recordingHere else { return }
        switch event {
        case .started(let microphone):
            source.text = microphone
            if mode == .waitingToRecord { mode = .recording }
            MemoryLog.note("recording")
        case .level(let level):
            show(level: level)
        case .text(let heard):
            if mode == .recording { show(words: heard) }
        case .failed:
            // Recording here did not work (iOS may have closed this route). Carry out the tap
            // through the app instead, and keep doing so until the keyboard is next loaded.
            let startedAt = inKeyboard?.startedAt
            let heard = inKeyboard?.cancel() ?? ""
            inKeyboardBroken = true
            if mode == .waitingToRecord {
                recordingHere = false
                mode = .idle
                micTapped()
            } else if mode == .recording, !heard.isEmpty, let startedAt {
                // It broke off mid-sentence: what was heard is still tidied and typed.
                finish(raw: heard, id: UUID(), recordedHereAt: startedAt)
            } else if mode == .recording {
                recordingHere = false
                mode = .notice("Recording stopped. Tap to try again.")
            }
        }
    }

    private func stopRecordingHere() {
        guard mode == .recording || mode == .waitingToRecord, let recorder = inKeyboard else { return }
        let startedAt = recorder.startedAt ?? .now
        mode = .finishing
        MemoryLog.note("stop-tapped")
        let number = recordingNumber
        Task { @MainActor in
            let heard = await recorder.stop()
            MemoryLog.note("heard words=\(heard.split(separator: " ").count)")
            // By now this one may have been called off, and the next one may be finishing.
            guard recordingHere, mode == .finishing, number == recordingNumber else { return }
            if heard.isEmpty {
                recordingHere = false
                mode = .notice("Didn't catch anything.")
            } else {
                finish(raw: heard, id: UUID(), recordedHereAt: startedAt)
            }
        }
    }

    /// Leaves a dictation the keyboard made by itself for the app's history.
    private func save(raw: String, id: UUID, startedAt: Date, result: LinkResult?) {
        var dictation = Dictation(
            id: id, createdAt: startedAt, durationSeconds: Date.now.timeIntervalSince(startedAt), rawText: raw,
            cleanupStatus: .uncleaned, hasAudio: false)
        if let result { dictation.apply(result) }
        try? link?.writeDictation(dictation)
    }

    private func start() {
        swappable = nil
        last = nil
        knowsAppStopped = false
        link?.clearStartRequest()
        try? link?.keyboardSeen(at: .now)
        turn = send(.start)
        Rewriter.getReady(for: tone)
        show(words: "")
        mode = .waitingToRecord
    }

    @discardableResult
    private func send(_ kind: LinkCommand.Kind) -> UUID {
        let command = LinkCommand(kind: kind, sentAt: .now)
        try? link?.send(command)
        DictateLink.post(DictateLink.commandSent)
        return command.id
    }

    /// Gives up on the current dictation. Always tells the app to stop, so a recording is never
    /// left running with nobody watching it.
    private func abandon(_ message: String) {
        send(.stop)
        mode = .notice(message)
    }

    /// Reads what the app last said and moves on accordingly. Called on every change the app
    /// announces, and twice a second so a silent app is noticed.
    private func refresh() {
        // "Still here", every couple of seconds, for the app's setup screens.
        if Date.now.timeIntervalSince(lastSeenNote) > 2 {
            lastSeenNote = .now
            try? link?.keyboardSeen(at: .now)
        }
        if recordingHere {
            if mode == .recording, let startedAt = inKeyboard?.startedAt,
                Date.now.timeIntervalSince(startedAt) > Self.longestRecording
            {
                stopRecordingHere()
            }
            return
        }
        guard let link else { return }
        let now = Date.now
        let latest = link.readState()
        let listening = latest?.isListening(now: now) == true
        let waited = now.timeIntervalSince(modeSince)
        // What the app says about the dictation this keyboard started. Anything else in the
        // file is left over from an earlier one.
        let state = latest?.turn == turn ? latest : nil
        if mode == .waitingToRecord || mode == .recording { try? link.keyboardSeen(at: now) }

        switch mode {
        case .idle, .notice:
            // Back from opening the app: carry out the tap that sent us there.
            if listening, link.startRequested(now: now) { start() } else { renderStatus(listening: listening) }
        case .opening:
            // The user is on their way to the app. The first moments are the switch itself, so
            // nothing starts then. After that, a listening app means they are back.
            if waited > 1.5, listening, link.startRequested(now: now) {
                start()
            } else if waited > 6, !listening {
                link.clearStartRequest()
                mode = .notice(Self.openAppNotice)
            }
        case .waitingToRecord:
            if state?.phase == .recording {
                mode = .recording
            } else if state?.phase == .failed {
                mode = .notice(state?.message ?? "Couldn't start recording.")
            } else if state?.phase == .finished {
                mode = .finishing
                refresh()
            } else if waited > 45 || (waited > 4 && (state == nil || !listening)) {
                // Once the app has answered, a slow start is given time.
                abandon("Saywell didn't answer. Tap to try again.")
            }
        case .recording:
            guard let state, listening || state.phase == .finished else {
                abandon("Listening stopped. What you said is saved in Saywell.")
                return
            }
            switch state.phase {
            case .recording:
                show(words: state.text)
                if let microphone = state.microphone { source.text = microphone }
            case .finished, .failed: mode = .finishing; refresh()
            case .idle: break
            }
        case .finishing:
            if let state, state.phase == .finished {
                if state.text.isEmpty {
                    mode = .notice("Didn't catch anything.")
                } else if let id = state.dictationID, id.uuidString != memory?.string(forKey: "lastTyped") {
                    finish(raw: state.text, id: id)
                }
            } else if state?.phase == .failed {
                mode = .notice(state?.message ?? "Couldn't hear that. Try again.")
            } else if waited > 8 {
                abandon("Saywell didn't answer. What you said is saved in the app.")
            }
        case .cleaning:
            break
        }
    }

    /// Tidies the transcript, puts it in the tone the speaker picked, and types it. If either
    /// step fails, what the step before it made is typed, so nothing said is ever lost.
    private func finish(raw: String, id: UUID, recordedHereAt: Date? = nil) {
        memory?.set(id.uuidString, forKey: "lastTyped")
        learnFromCorrections()
        // Words this speaker is known to be misheard on are put right first.
        let heard = DictateLink.place.readVoice().correct(raw, sense: typing.sense)
        show(words: heard.text)
        step = .clean
        untyped = recordedHereAt.map { (raw: heard.text, id: id, startedAt: $0) }
        mode = .cleaning
        cleaning = Task { await tidyAndType(heard, id: id, recordedHereAt: recordedHereAt) }
    }

    /// Remembers which words of the last dictation were put right by hand.
    private func learnFromCorrections() {
        guard let done = watch else { return }
        watch = nil
        let place = DictateLink.place
        var mine = place.readVoice(.keyboard)
        let didLearn = done.teach(&mine, known: place.readVoice(.app).mishearings, isWord: typing.sense.isWord)
        if didLearn { try? place.writeVoice(mine, .keyboard) }
    }

    /// Notes how the last dictation looks in its box now.
    private func followCorrections() {
        guard watch != nil else { return }
        let proxy = textDocumentProxy
        let box = String((proxy.documentContextBeforeInput ?? "").suffix(1500)) + (proxy.selectedText ?? "")
            + (proxy.documentContextAfterInput ?? "").prefix(1500)
        watch?.look(at: box)
        if watch?.isOver == true { learnFromCorrections() }
    }

    /// Takes the stutters and filler sounds out by rule, which takes no time.
    private func quicklyTidied(_ raw: String) async -> CleanupResult { await CleanupPipeline(cleaner: nil).run(raw) { _ in } }

    /// Has the AI tidy the words. Without one (Apple Intelligence off), and whenever its answer is
    /// rejected or late, the rules still take out stutters and the like.
    private func tidied(_ raw: String, doubts: [VoiceMemory.Doubt] = []) async -> (result: CleanupResult, by: String?) {
        let note = VoiceMemory.note(for: doubts)
        let apple: (any Cleaner)? = ready.hasApple ? AppleCleaner(note: note) : nil
        var gemini: (any Cleaner)?
        if ready.hasGemini { gemini = await Task.detached { Brain.geminiClient(note: note) }.value }
        let model = gemini ?? apple
        let result = await CleanupPipeline(
            cleaner: model, fallback: gemini == nil ? nil : apple, chunkTimeout: .seconds(8),
            totalTimeout: { .seconds(4 + 4 * $0) }, guardLevel: .strict, doubts: doubts
        ).run(raw) { [weak self] partial in
            Task { @MainActor in
                guard let self, self.mode == .cleaning, self.step == .clean else { return }
                self.show(words: partial)
            }
        }
        return (result, result.cleanedByRules ? RuleCleanup.name : (result.usedFallback ? apple?.name : model?.name))
    }

    /// Asks the AI once at most: a tone tidies the words along the way, and a short, clear message
    /// needs no AI at all.
    private func tidyAndType(_ heard: VoiceMemory.Corrected, id: UUID, recordedHereAt: Date?) async {
        let started = Date.now
        let picked = tone
        // With an AI to ask, the unclear words are left for it to settle.
        let doubts = canRewrite ? heard.doubts : []
        var raw = canRewrite ? heard.text : heard.best
        var result = await quicklyTidied(raw)
        var cleaner: String? = RuleCleanup.name
        var isTidied = true
        var rewritten: String?
        var note: String?
        if let style = picked.style, canRewrite {
            step = picked
            show(words: result.text)
            render()
            switch await Rewriter.rewrite(result.text, style: style, isTone: true, doubts: doubts) {
            case .done(let answer, let remark):
                rewritten = answer
                note = remark
            case .failed(let why):
                note = "\(why) Your own words were typed."
            }
        } else if !doubts.isEmpty || !QuickTidy.isEnough(result.text) {
            (result, cleaner) = await tidied(raw, doubts: doubts)
        }
        // The AI said nothing, so the likely words are taken.
        if !doubts.isEmpty, rewritten == nil, cleaner == RuleCleanup.name || cleaner == nil || result.status == .uncleaned {
            raw = heard.best
            result = await quicklyTidied(raw)
        }
        // The AI was only asked for the tone, so Clean may still have something to do.
        if picked.style != nil, canRewrite { isTidied = QuickTidy.isEnough(result.text) }
        guard !Task.isCancelled, mode == .cleaning else { return }
        let text = rewritten ?? result.text
        // What the AI made of the unclear words counts as what was said.
        let settled = VoiceMemory.chosen(doubts, by: text)
        if !settled.isEmpty {
            raw = VoiceMemory.settled(raw, doubts: doubts, by: text)
            result.text = VoiceMemory.settled(result.text, doubts: doubts, by: text)
        }
        let seconds = Date.now.timeIntervalSince(started)
        MemoryLog.note(String(format: "typed tone=%@ by=%@ after=%.1fs%@", picked.rawValue, rewritten == nil ? cleaner ?? "-" : "ai", seconds, note == nil ? "" : " noted"))
        cleaning = nil
        untyped = nil
        let typed = type(text)
        let swapped = heard.swapped + (canRewrite ? [] : heard.likely)
            + settled.map { Mishearing(heard: $0.heard, meant: $0.meant, isCertain: false) }
        last = LastDictation(raw: raw, clean: result.text, isTidied: isTidied, typed: typed, swapped: swapped)
        setSwap(typed: typed, raw: raw, isSame: text == raw)
        watch = CorrectionWatch(typed: typed, heard: raw, swapped: swapped)
        let outcome = LinkResult(dictationID: id, run: result, cleanerName: cleaner, seconds: seconds)
        if let recordedHereAt {
            save(raw: raw, id: id, startedAt: recordedHereAt, result: outcome)
            recordingHere = false
        } else {
            try? link?.writeResult(outcome)
        }
        if let note { mode = .notice(note) } else { mode = .idle }
        updateTyping()
    }

    /// Lets the arrow put the exact words back, unless they are what was typed.
    private func setSwap(typed: String, raw: String, isSame: Bool) {
        swappable = isSame ? nil : (typed: TypedText(typed), raw: raw)
        lastTypedAt = .now
    }

    /// Lets the last dictation note that the box has shown it, so that an empty box later on is
    /// understood as "sent" and not as "can't be read".
    private func noteWhatTheBoxShows(_ before: String?) {
        guard last != nil || swappable != nil else { return }
        let isEmpty = (before ?? "").allSatisfy(\.isWhitespace)
        if last?.typed.isStillThere(before: before) == false, isEmpty { last = nil }
        if swappable?.typed.isStillThere(before: before) == false, isEmpty { swappable = nil }
    }

    /// Whether text typed earlier can still be swapped where it stands. A box that can be read
    /// shows that itself. A game's box keeps old messages, so there the offer runs out.
    private func canChange(_ typed: inout TypedText) -> Bool {
        let before = textDocumentProxy.documentContextBeforeInput
        if isGame || (before ?? "").allSatisfy(\.isWhitespace),
            Date.now.timeIntervalSince(lastTypedAt) > Self.changeableInGames
        {
            return false
        }
        return typed.isStillThere(before: before)
    }

    /// True in a game's chat. Games made with SDL read what is typed through a hidden box with
    /// every typing help turned off. They fill it with spaces and never empty it, not even
    /// between messages, and take a line break for the Return key, which sends the message.
    private var isGame: Bool {
        let proxy = textDocumentProxy
        if OneLine.looksLikeGame(before: proxy.documentContextBeforeInput) { return true }
        guard proxy.autocorrectionType == .no, case .some(.none) = proxy.autocapitalizationType else { return false }
        return (proxy.keyboardType ?? .default) == .default && (proxy.returnKeyType ?? .default) == .default
    }

    /// True in a game when nothing of this message has been typed yet. What stands before the
    /// cursor is then an earlier message, so no space belongs after it.
    private var isNewGameMessage: Bool {
        isGame && (isUntouched || textDocumentProxy.documentContextBeforeInput == earlierMessages)
    }

    /// True when the box takes a single line, where a line break could send the message early.
    private var needsOneLine: Bool {
        let proxy = textDocumentProxy
        if Brain.alwaysOneLine || isGame { return true }
        switch proxy.returnKeyType {
        case .some(.send), .some(.search), .some(.go), .some(.done), .some(.join), .some(.next): return true
        default: return false
        }
    }

    /// Types the text, with a space first when it would otherwise run into the previous word.
    /// Returns exactly what was inserted.
    @discardableResult
    private func type(_ text: String) -> String {
        let proxy = textDocumentProxy
        var text = needsOneLine ? OneLine.flatten(text) : text
        if !isNewGameMessage, let last = proxy.documentContextBeforeInput?.last, !last.isWhitespace { text = " " + text }
        isUntouched = false
        proxy.insertText(text)
        return text
    }

    /// Swaps the text just typed for the exact words that were said. Only while it is still the
    /// last thing in the box.
    private func useOriginal() {
        guard var swap = swappable else { return }
        swappable = nil
        last = nil
        guard canChange(&swap.typed) else { return }
        replace(swap.typed.text, with: swap.raw)
        updateTyping()
    }

    /// Deletes text that stands just before the cursor and types other text in its place.
    /// Returns exactly what was inserted.
    @discardableResult
    private func replace(_ old: String, with new: String) -> String {
        let proxy = textDocumentProxy
        for _ in old { proxy.deleteBackward() }
        let typed = (old.hasPrefix(" ") ? " " : "") + (needsOneLine ? OneLine.flatten(new) : new)
        proxy.insertText(typed)
        return typed
    }

    // MARK: Tones

    /// Picks the tone for what is said from now on, and puts the last dictation in it too while
    /// it is still in the box. Works without selecting anything, which games don't allow.
    private func toneTapped(_ picked: Tone) {
        guard rewriting == nil, mode != .finishing, mode != .cleaning else { return }
        tone = picked
        if case .notice = mode { mode = .idle }
        defer { render() }
        // While recording, the pick is simply used when the words are typed.
        guard !isBusy else {
            Rewriter.getReady(for: picked)
            return
        }
        if let selected = textDocumentProxy.selectedText,
            !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            rewriteSelection(selected, style: picked.style ?? .fix)
            return
        }
        guard var dictation = last else { return }
        guard canChange(&dictation.typed) else {
            last = nil
            return
        }
        last = dictation
        if let style = picked.style {
            runRewrite(dictation.clean, style: style, isTone: true) { [weak self] result in self?.change(to: result) }
        } else if dictation.isTidied {
            change(to: dictation.clean)
        } else {
            run { [weak self] in
                guard let result = await self?.tidied(dictation.raw).result else { return .failed("") }
                return .done(result.text, note: nil)
            } apply: { [weak self] result in
                // It may have been sent meanwhile, and then there is nothing left to change.
                guard let self, let current = self.last, current.raw == dictation.raw else { return }
                var next = LastDictation(raw: current.raw, clean: result, typed: current.typed.text, swapped: current.swapped)
                next.typed = current.typed
                self.last = next
                self.change(to: result)
            }
        }
    }

    /// Puts another version of the last dictation where it stands.
    private func change(to text: String) {
        guard var dictation = last, canChange(&dictation.typed) else {
            last = nil
            return
        }
        let typed = replace(dictation.typed.text, with: text)
        watch = CorrectionWatch(typed: typed, heard: dictation.raw, swapped: dictation.swapped)
        last = LastDictation(
            raw: dictation.raw, clean: dictation.clean, isTidied: dictation.isTidied, typed: typed, swapped: dictation.swapped)
        setSwap(typed: typed, raw: dictation.raw, isSame: text == dictation.raw)
        updateTyping()
    }

    /// What to say when listening is off and the keyboard won't open the app itself.
    private static let openAppNotice: String = {
        #if KEYBOARD_OPENS_APP_NO
            "Open the Saywell app to start listening, then come back here."
        #else
            "Open the Saywell app once, then come back and tap again."
        #endif
    }()

    /// Opens the app. A keyboard has no supported way to do this, so it reaches the hosting
    /// process's application object through the responder chain, as other dictation keyboards do.
    /// App Review's keyboard rules (4.4.1) forbid launching other apps, so a build with
    /// `DICTATE_KEYBOARD_OPENS_APP=NO` leaves this out and asks the user to open the app instead.
    /// The start request is still written, so the dictation begins when they come back.
    private func open(_ url: URL) -> Bool {
        #if KEYBOARD_OPENS_APP_NO
            return false
        #else
            return openThroughResponderChain(url)
        #endif
    }

    #if !KEYBOARD_OPENS_APP_NO
    private func openThroughResponderChain(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector), NSStringFromClass(Swift.type(of: current)).contains("Application") {
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let implementation = unsafeBitCast(current.method(for: selector), to: Open.self)
                implementation(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }
    #endif

    // MARK: Typing

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateTyping()
    }

    /// A new selection may offer rewrites, and a cleared one takes them away.
    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        updateTyping()
    }

    /// Autocorrect stays out of fields that ask for it off, and of addresses.
    private var autocorrects: Bool {
        let proxy = textDocumentProxy
        if proxy.autocorrectionType == .no { return false }
        switch proxy.keyboardType {
        case .URL, .emailAddress, .twitter: return false
        default: return true
        }
    }

    private var smartQuotes: Bool { textDocumentProxy.smartQuotesType != .no }

    /// The letter keys where they are now, for reading taps as words.
    private var letterKeys: EnglishTyping.Keys? {
        keyPad.letterGeometry.map { .init(centres: $0.centres, pitch: $0.pitch, bottomRowY: $0.bottomRowY, space: $0.space) }
    }

    /// The word before the one being typed, which steers corrections and predictions.
    private var previousWord: String? {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let current = TypingRules.currentWord(before: before)
        let rest = before.dropLast(current.count)
        // A sentence end means a fresh start: nothing before it predicts the next word.
        guard let last = rest.last(where: { !$0.isWhitespace }), last.isLetter || last == "'" || last == "’" else { return nil }
        let word = TypingRules.currentWord(before: String(rest.reversed().drop(while: { $0.isWhitespace }).reversed()))
        return word.isEmpty ? nil : word
    }

    private func handle(_ key: KeyPad.Key) {
        if key == .hide {
            emojiMode = .off
            dismissKeyboard()
            return
        }
        if key == .globe {
            advanceToNextInputMode()
            return
        }
        if emojiMode == .searching, let search = emojiSearch {
            // The keys type into the emoji search, not the document.
            switch key {
            case .character(let character): search.update(search.query + character)
            case .space: search.update(search.query + " ")
            case .delete, .deleteWord: search.update(String(search.query.dropLast()))
            case .ret, .emoji: emojiMode = .browsing
            default: break
            }
            return
        }
        if key == .emoji {
            emojiPanel?.refresh()
            emojiMode = .browsing
            return
        }
        swappable = nil
        // The words are being changed by hand now, so the dictation is no longer the last thing typed.
        last = nil
        if case .notice = mode { mode = .idle }
        isUntouched = false
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput
        if key != .delete { typing.forgetCorrection() }
        // Delete straight after a swipe takes the whole swiped word, as Apple's keyboard does.
        if key == .delete, let swipe = typing.lastSwipe,
            TypingRules.currentWord(before: before) == swipe.word, before?.hasSuffix(swipe.word) == true
        {
            for _ in swipe.word { proxy.deleteBackward() }
            typing.forgetSwipe()
            lastKeyWasSpace = false
            updateTyping()
            return
        }
        typing.forgetSwipe()
        switch key {
        case .character(let character):
            if autoSpace, ".,?!:;".contains(character), before?.last == " " { proxy.deleteBackward() }
            let upper = keyPad.face == .letters && keyPad.shift != .off
            if ".,?!:;".contains(character) { correctWord(ending: character) }
            var typed = upper ? character.uppercased() : character
            if smartQuotes { typed = SmartQuotes.curl(typed, before: proxy.documentContextBeforeInput ?? "") }
            proxy.insertText(typed)
            if keyPad.shift == .once { keyPad.shift = .off }
            if keyPad.face != .letters, character == "'" { keyPad.face = .letters }
        case .space:
            if lastKeyWasSpace, TypingRules.doubleSpaceMakesFullStop(before: before) {
                proxy.deleteBackward()
                proxy.insertText(". ")
            } else if !correctWord(ending: " ") {
                proxy.insertText(" ")
            }
            if keyPad.face != .letters { keyPad.face = .letters }
        case .ret:
            // Where Return sends, the message is finished as it stands.
            followCorrections()
            if needsOneLine { learnFromCorrections() }
            proxy.insertText("\n")
            // In a game that sent the message.
            isUntouched = true
        case .delete:
            if !undoCorrection() { proxy.deleteBackward() }
        case .deleteWord:
            deleteWord()
        case .moveCursor(let offset):
            proxy.adjustTextPosition(byCharacterOffset: offset)
        case .shift, .face, .emoji, .globe, .hide:
            break
        }
        lastKeyWasSpace = key == .space
        autoSpace = false
        updateTyping()
    }

    // MARK: Rewriting

    private func rewriteSelection(_ selected: String, style: Rewrite.Style) {
        last = nil
        runRewrite(selected, style: style, isTone: false) { [weak self] result in
            guard let self, self.textDocumentProxy.selectedText == selected else { return }
            // What the AI changes is no correction by hand.
            self.learnFromCorrections()
            // Typing over a selection replaces it.
            self.textDocumentProxy.insertText(result)
            self.setSwap(typed: result, raw: selected, isSame: false)
        }
    }

    /// Runs a rewrite with the user's AI and hands the result to `apply`, which types it if the
    /// text it was made from is still there.
    private func runRewrite(
        _ text: String, style: Rewrite.Style, isTone: Bool, apply: @escaping @MainActor (String) -> Void
    ) {
        run({ await Rewriter.rewrite(text, style: style, isTone: isTone) }, apply: apply)
    }

    private func run(
        _ work: @escaping @MainActor () async -> Rewriter.Outcome, apply: @escaping @MainActor (String) -> Void
    ) {
        guard rewriting == nil else { return }
        typing.forgetCorrection()
        swappable = nil
        rewriting = Task { @MainActor [weak self] in
            let outcome = await work()
            guard let self, !Task.isCancelled else { return }
            self.rewriting = nil
            switch outcome {
            case .done(let result, let note):
                apply(result)
                if let note { self.mode = .notice(note) }
            case .failed(let why):
                self.mode = .notice("\(why) Nothing was changed.")
            }
            self.updateTyping()
        }
        updateTyping()
    }

    /// Types the word a swipe drew, with a space before it when it follows another word.
    private func swiped(_ points: [CGPoint], times: [TimeInterval]) {
        swappable = nil
        last = nil
        if case .notice = mode { mode = .idle }
        let proxy = textDocumentProxy
        typing.forgetCorrection()
        let isNew = isNewGameMessage
        isUntouched = false
        // A word half typed and then swiped after is ended first.
        if !isNew, !TypingRules.currentWord(before: proxy.documentContextBeforeInput).isEmpty { proxy.insertText(" ") }
        let before = proxy.documentContextBeforeInput ?? ""
        let capital = keyPad.shift != .off
        guard let word = typing.readSwipe(
            points, times: times, previous: previousWord, keys: letterKeys, capital: capital, smartQuotes: smartQuotes)
        else { return }
        if !isNew, let last = before.last, !last.isWhitespace, !"([{“‘\"'/@#".contains(last) { proxy.insertText(" ") }
        proxy.insertText(keyPad.shift == .locked ? word.uppercased() : word)
        if keyPad.shift == .once { keyPad.shift = .off }
        lastKeyWasSpace = false
        autoSpace = false
        UIDevice.current.playInputClick()
        updateTyping()
    }

    /// Corrects the word before the cursor as it ends. With a space as the ending, the space is
    /// typed here too, and true comes back.
    @discardableResult
    private func correctWord(ending terminator: String) -> Bool {
        let proxy = textDocumentProxy
        let word = TypingRules.currentWord(before: proxy.documentContextBeforeInput)
        guard autocorrects,
            let fix = typing.correction(for: word, previous: previousWord, keys: letterKeys, smartQuotes: smartQuotes)
        else { return false }
        for _ in word { proxy.deleteBackward() }
        proxy.insertText(fix)
        typing.didCorrect(.init(original: word, replacement: fix, terminator: terminator))
        if terminator == " " {
            proxy.insertText(" ")
            return true
        }
        return false
    }

    /// Delete straight after an autocorrection puts back what was typed, and remembers it.
    private func undoCorrection() -> Bool {
        guard let last = typing.lastCorrection else { return false }
        let proxy = textDocumentProxy
        let expected = last.replacement + last.terminator
        guard (proxy.documentContextBeforeInput ?? "").hasSuffix(expected) else {
            typing.forgetCorrection()
            return false
        }
        for _ in expected { proxy.deleteBackward() }
        proxy.insertText(last.original)
        typing.keep(last.original)
        return true
    }

    /// Deletes the word before the cursor, with the spaces after it; or one mark of punctuation.
    private func deleteWord() {
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput ?? ""
        guard !before.isEmpty else {
            proxy.deleteBackward()
            return
        }
        var count = 0
        var rest = Substring(before)
        while let last = rest.last, last == " " {
            count += 1
            rest = rest.dropLast()
        }
        if let last = rest.last, !(last.isLetter || last.isNumber || last == "'" || last == "’") {
            count += 1
        } else {
            while let last = rest.last, last.isLetter || last.isNumber || last == "'" || last == "’" {
                count += 1
                rest = rest.dropLast()
            }
        }
        for _ in 0..<max(count, 1) { proxy.deleteBackward() }
    }

    /// Sets shift for the start of a sentence and refreshes the suggestions.
    private func updateTyping() {
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput
        noteWhatTheBoxShows(before)
        followCorrections()
        if isUntouched { earlierMessages = before }
        // Another box can want another size.
        if isWide, size != shownSize { view.setNeedsLayout() }
        if keyPad.shift != .locked {
            let wantsCapital: Bool
            switch proxy.autocapitalizationType {
            case .some(.none): wantsCapital = false
            case .some(.words): wantsCapital = before?.last.map { $0.isWhitespace } ?? true
            case .some(.allCharacters): wantsCapital = true
            default: wantsCapital = TypingRules.startsSentence(before: before)
            }
            keyPad.shift = wantsCapital ? .once : .off
        }
        let word = TypingRules.currentWord(before: before)
        typing.wordChanged(to: word)
        showSuggestions(for: word)
        render()
    }

    private func showSuggestions(for word: String) {
        suggestionRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard mode == .idle else { return }
        if rewriting != nil {
            let working = UILabel()
            working.text = "Rewriting…"
            working.font = .systemFont(ofSize: 15)
            working.textColor = .secondaryLabel
            working.textAlignment = .center
            suggestionRow.addArrangedSubview(working)
            return
        }
        // Text selected: offer to rewrite it.
        if let selected = textDocumentProxy.selectedText, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            canRewrite
        {
            for style in Rewrite.Style.allCases {
                let button = UIButton(type: .system)
                button.setTitle(style == .fix ? "✨ Fix" : style.title, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
                button.tintColor = .label
                button.addAction(UIAction { [weak self] _ in self?.rewriteSelection(selected, style: style) }, for: .touchUpInside)
                suggestionRow.addArrangedSubview(button)
            }
            return
        }
        // A narrow bar has no room for the tones all the time, so they take the suggestions'
        // place while the last dictation can still be changed.
        if !isWide, canRewrite, last != nil {
            // The logo's blue is too light for words on the light keyboard.
            let picked =
                traitCollection.userInterfaceStyle == .dark ? Self.accent : UIColor(red: 0.03, green: 0.36, blue: 0.51, alpha: 1)
            for tone in Tone.allCases {
                let button = UIButton(type: .system)
                button.setTitle(tone.title, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 15, weight: tone == self.tone ? .bold : .regular)
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.titleLabel?.minimumScaleFactor = 0.65
                button.tintColor = tone == self.tone ? picked : .label
                button.addAction(UIAction { [weak self] _ in self?.toneTapped(tone) }, for: .touchUpInside)
                suggestionRow.addArrangedSubview(button)
            }
            return
        }
        let found = typing.suggestions(
            for: word, previous: previousWord, keys: letterKeys, autocorrects: autocorrects, smartQuotes: smartQuotes)
        guard !found.isEmpty else { return }
        func button(_ title: String, bold: Bool = false, action: @escaping () -> Void) -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 17, weight: bold ? .semibold : .regular)
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.tintColor = .label
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
            return button
        }
        if let emoji = found.emoji {
            suggestionRow.addArrangedSubview(button(emoji) { [weak self] in
                self?.textDocumentProxy.insertText(emoji + " ")
                self?.updateTyping()
            })
        }
        if let typed = found.typed {
            // Keeps exactly what was typed, and remembers it.
            suggestionRow.addArrangedSubview(button("“\(typed)”") { [weak self] in
                self?.typing.keep(typed)
                self?.use(typed, replacing: word)
            })
        }
        if let correction = found.correction {
            suggestionRow.addArrangedSubview(button(correction, bold: true) { [weak self] in
                self?.use(correction, replacing: word)
            })
        }
        for other in found.others {
            suggestionRow.addArrangedSubview(button(other) { [weak self] in self?.use(other, replacing: word) })
        }
    }

    private func use(_ suggestion: String, replacing word: String) {
        let proxy = textDocumentProxy
        guard TypingRules.currentWord(before: proxy.documentContextBeforeInput) == word else { return }
        if let swipe = typing.lastSwipe, swipe.word == word {
            // Another reading of a swipe: swap the word, and leave the cursor after it.
            for _ in word { proxy.deleteBackward() }
            proxy.insertText(suggestion)
            typing.forgetSwipe()
            updateTyping()
            return
        }
        for _ in word { proxy.deleteBackward() }
        proxy.insertText(suggestion + " ")
        autoSpace = true
        lastKeyWasSpace = false
        UIDevice.current.playInputClick()
        updateTyping()
    }

    // MARK: Views

    private var isBusy: Bool {
        switch mode {
        case .waitingToRecord, .recording, .finishing, .cleaning: true
        default: false
        }
    }

    private func render() {
        let busy = isBusy
        keyPad.isHidden = busy || emojiMode == .browsing
        emojiPanel?.isHidden = busy || emojiMode != .browsing
        emojiSearch?.isHidden = busy || emojiMode != .searching
        barContents.forEach { $0.isHidden = emojiMode == .searching && !busy }
        if emojiMode == .searching {
            keyPad.face = .letters
            keyPad.shift = .off
        }
        panel.isHidden = !busy
        mic.isHidden = busy
        done.isHidden = !busy
        cancel.isHidden = !busy
        // With the keys away, the bar has to do what matters most.
        let isBar = shownSize == .bar
        hide.isHidden = busy || !isBar
        barDelete.isHidden = busy || !isBar
        barReturn.isHidden = busy || !isBar
        barWave.isHidden = !busy || !isBar
        shrink.isHidden = busy || !isWide || shownSize.smaller == nil
        grow.isHidden = busy || !isWide || shownSize.bigger == nil
        undo.isHidden = busy || swappable == nil
        toneBar.isHidden = !isWide || !canRewrite || (emojiMode == .searching && !busy)
        let toneIsFixed = mode == .finishing || mode == .cleaning || rewriting != nil
        for (tone, button) in toneButtons {
            let isPicked = tone == self.tone
            button.configuration?.baseBackgroundColor = isPicked ? Self.accent : .tertiarySystemFill
            button.configuration?.baseForegroundColor = isPicked ? .black : .label
            button.isEnabled = !toneIsFixed
            button.accessibilityTraits = isPicked ? [.button, .selected] : .button
        }
        done.isEnabled = mode == .recording || (mode == .waitingToRecord && recordingHere)
        let working = mode == .finishing || mode == .cleaning
        done.configuration?.image = working ? nil : UIImage(systemName: "checkmark")
        done.alpha = working ? 0.6 : 1
        working ? spinner.startAnimating() : spinner.stopAnimating()
        waveform.isWaiting = mode != .recording
        barWave.isWaiting = mode != .recording
        source.isHidden = mode != .recording
        if mode == .recording, levelTimer == nil, !recordingHere {
            levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let link = self.link else { return }
                    self.show(level: link.readLevel())
                }
            }
        } else if mode != .recording {
            levelTimer?.invalidate()
            levelTimer = nil
            show(level: 0)
        }

        var note: String?
        switch mode {
        case .idle:
            if !canReachApp {
                note = "Allow Full Access to dictate."
            } else if rewriting != nil || (!isWide && last != nil) {
                note = nil
            } else if swappable != nil {
                note = "↶ puts back your exact words"
            } else if (textDocumentProxy.documentContextBeforeInput ?? "").isEmpty,
                (textDocumentProxy.documentContextAfterInput ?? "").isEmpty
            {
                note = "Tap the mic to speak →"
            }
        case .opening: note = "Opening Saywell. Come back here when it says listening."
        case .notice(let text): note = text
        case .waitingToRecord: status.text = "Starting"
        case .recording: status.text = "Listening"
        case .finishing: status.text = "Finishing"
        case .cleaning: status.text = step.working
        }
        // The end of a long sentence is what was just said.
        message.lineBreakMode = busy ? .byTruncatingHead : .byTruncatingTail
        if busy {
            message.isHidden = !isBar
            suggestionRow.isHidden = true
            show(words: preview.text ?? "")
        } else {
            message.text = note
            message.isHidden = note == nil
            suggestionRow.isHidden = note != nil
        }
    }

    /// The words heard so far: under the waveform, or in the bar when that is all there is.
    private func show(words: String) {
        preview.text = words
        if isBusy, shownSize == .bar { message.text = words.isEmpty || mode == .finishing ? status.text : words }
    }

    private func show(level: Float) {
        waveform.level = level
        barWave.level = level
    }

    /// Holding the mic shows, in one line, whether each part the keyboard relies on is working.
    /// Made for trying it inside a game, where nothing else can be looked at.
    @objc private func showHealth(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, !isBusy else { return }
        Task { [weak self] in
            await self?.lookAround()
            if let self, !self.isBusy { self.mode = .notice(self.health) }
        }
    }

    private var health: String {
        var parts = [
            "Mic \(ready.canRecord ? "ok" : "off")",
            "AI \(ready.hasGemini ? "Gemini" : (ready.hasApple ? "Apple" : "off"))",
            "Speech \(SpeechEngine.current.title)",
            "Learned \(DictateLink.place.readVoice().learned.count)",
            "Folder \(link == nil ? "missing" : "ok")",
            "Box \(isGame ? "game" : (textDocumentProxy.documentContextBeforeInput == nil ? "unreadable" : "ok"))",
            MemoryLog.summary,
        ]
        if appIsListening { parts.append("App records") }
        if inKeyboardBroken { parts.append("Recording here failed") }
        return parts.joined(separator: " · ")
    }

    private func renderStatus(listening: Bool) {
        render()
    }

    /// Held, it goes on deleting, a word at a time after a while, as the delete key does.
    private func startBarDelete() {
        stopBarDelete()
        handle(.delete)
        var count = 0
        barDeleteTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                count += 1
                // Nothing for the first half second, or a tap would delete twice.
                guard count > 4 else { return }
                if count < 16 { self?.handle(.delete) } else if count % 3 == 0 { self?.handle(.deleteWord) }
            }
        }
    }

    private func stopBarDelete() {
        barDeleteTimer?.invalidate()
        barDeleteTimer = nil
    }

    private func barButton(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        button.setImage(
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)),
            for: .normal)
        button.tintColor = .label
        button.accessibilityLabel = label
        return button
    }

    private func roundButton(_ button: UIButton, symbol: String, label: String, action: @escaping () -> Void) {
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = Self.accent
        configuration.baseForegroundColor = .black
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        configuration.contentInsets = .zero
        button.configuration = configuration
        button.accessibilityLabel = label
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    private func buildLayout() {
        // Top bar.
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.tintColor = .label
        globe.accessibilityLabel = "Next keyboard"
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globe.isHidden = true

        hide.setImage(
            UIImage(
                systemName: "keyboard.chevron.compact.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)), for: .normal)
        hide.tintColor = .label
        hide.accessibilityLabel = "Hide keyboard"
        hide.isHidden = true
        hide.addAction(UIAction { [weak self] _ in self?.dismissKeyboard() }, for: .touchUpInside)

        let undoButton = barButton("arrow.uturn.backward", label: "Use my exact words") { [weak self] in self?.useOriginal() }
        undo.setImage(undoButton.image(for: .normal), for: .normal)
        undo.tintColor = .label
        undo.accessibilityLabel = undoButton.accessibilityLabel
        undo.addAction(UIAction { [weak self] _ in self?.useOriginal() }, for: .touchUpInside)

        var cancelLook = UIButton.Configuration.filled()
        cancelLook.cornerStyle = .capsule
        cancelLook.baseBackgroundColor = .systemGray3
        cancelLook.baseForegroundColor = .label
        cancelLook.image = UIImage(systemName: "xmark")
        cancelLook.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        cancelLook.contentInsets = .zero
        cancel.configuration = cancelLook
        cancel.translatesAutoresizingMaskIntoConstraints = false
        cancel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        cancel.heightAnchor.constraint(equalToConstant: 40).isActive = true
        cancel.accessibilityLabel = "Cancel dictation"
        cancel.addAction(UIAction { [weak self] _ in self?.cancelTapped() }, for: .touchUpInside)

        for (button, symbol, label) in [
            (shrink, "rectangle.compress.vertical", "Smaller keyboard"), (grow, "rectangle.expand.vertical", "Bigger keyboard"),
        ] {
            button.setImage(
                UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
            button.tintColor = .label
            button.accessibilityLabel = label
            button.isHidden = true
        }
        shrink.addAction(UIAction { [weak self] _ in self?.resize(to: self?.shownSize.smaller) }, for: .touchUpInside)
        grow.addAction(UIAction { [weak self] _ in self?.resize(to: self?.shownSize.bigger) }, for: .touchUpInside)

        barDelete.setImage(UIImage(systemName: "delete.left"), for: .normal)
        barDelete.accessibilityLabel = "delete"
        barDelete.addAction(UIAction { [weak self] _ in self?.startBarDelete() }, for: .touchDown)
        barDelete.addAction(UIAction { [weak self] _ in self?.stopBarDelete() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        barReturn.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        barReturn.accessibilityLabel = "return"
        barReturn.addAction(UIAction { [weak self] _ in self?.handle(.ret) }, for: .touchUpInside)
        for button in [barDelete, barReturn] {
            button.tintColor = .label
            button.backgroundColor = .tertiarySystemFill
            button.layer.cornerRadius = 10
            button.isHidden = true
            let width = button.widthAnchor.constraint(equalToConstant: 64)
            width.priority = UILayoutPriority(999)
            width.isActive = true
        }
        barWave.isHidden = true
        let waveWidth = barWave.widthAnchor.constraint(equalToConstant: 128)
        waveWidth.priority = UILayoutPriority(999)
        waveWidth.isActive = true

        roundButton(mic, symbol: "mic.fill", label: "Start dictation") { [weak self] in self?.micTapped() }
        mic.accessibilityIdentifier = "dictateMic"
        roundButton(done, symbol: "checkmark", label: "Finish dictation") { [weak self] in self?.micTapped() }

        mic.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(showHealth(_:))))

        toneBar.axis = .horizontal
        toneBar.spacing = 6
        toneBar.alignment = .center
        for tone in Tone.allCases {
            var look = UIButton.Configuration.filled()
            look.cornerStyle = .capsule
            look.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
            look.attributedTitle = AttributedString(
                tone.title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15, weight: .medium)]))
            let button = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.toneTapped(tone) })
            button.accessibilityIdentifier = "tone-\(tone.rawValue)"
            // As wide as its word, so what is left goes to the suggestions.
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
            toneButtons[tone] = button
            toneBar.addArrangedSubview(button)
        }

        suggestionRow.axis = .horizontal
        suggestionRow.distribution = .fillEqually
        suggestionRow.spacing = 4

        message.font = .preferredFont(forTextStyle: .footnote)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 2
        message.adjustsFontSizeToFitWidth = true

        for view in [globe, hide, shrink, grow, undo, cancel] { leading.addArrangedSubview(view) }
        leading.spacing = 4
        for button in [globe, hide, shrink, grow, undo] {
            // Never squeezed by a long message. Just under required, since a hidden one is 0 wide.
            let width = button.widthAnchor.constraint(equalToConstant: 34)
            width.priority = UILayoutPriority(999)
            width.isActive = true
        }
        let middle = UIView()
        for view in [suggestionRow, message] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            middle.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: middle.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: middle.trailingAnchor),
                view.topAnchor.constraint(equalTo: middle.topAnchor),
                view.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            ])
        }
        let trailing = UIView()
        for button in [mic, done] {
            button.translatesAutoresizingMaskIntoConstraints = false
            trailing.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: trailing.centerXAnchor),
                button.centerYAnchor.constraint(equalTo: trailing.centerYAnchor),
                button.widthAnchor.constraint(equalToConstant: 40),
                button.heightAnchor.constraint(equalToConstant: 40),
            ])
        }
        leading.setContentHuggingPriority(.required, for: .horizontal)
        middle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        middle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = UIStackView(arrangedSubviews: [leading, toneBar, barWave, middle, barDelete, barReturn, trailing])
        bar.spacing = 6
        bar.alignment = .fill
        barContents = [leading, middle, trailing]
        bar.setCustomSpacing(10, after: toneBar)
        if let emojiSearch {
            emojiSearch.isHidden = true
            emojiSearch.onEmoji = { [weak self] emoji in self?.textDocumentProxy.insertText(emoji) }
            emojiSearch.onDone = { [weak self] in self?.emojiMode = .browsing }
            emojiSearch.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(emojiSearch)
            NSLayoutConstraint.activate([
                emojiSearch.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
                emojiSearch.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
                emojiSearch.topAnchor.constraint(equalTo: bar.topAnchor),
                emojiSearch.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            ])
        }

        // Recording panel, shown in place of the keys.
        // Like Wispr: the waveform, then "Listening" and the microphone's name, centred.
        // The words heard so far sit below, quiet, so the speaker can glance at them.
        status.font = .systemFont(ofSize: 16, weight: .medium)
        status.textColor = .label
        status.textAlignment = .center
        source.font = .systemFont(ofSize: 14)
        source.textColor = .secondaryLabel
        source.textAlignment = .center
        source.text = "Microphone"
        preview.numberOfLines = 2
        preview.lineBreakMode = .byTruncatingHead
        preview.font = .systemFont(ofSize: 14)
        preview.textColor = .tertiaryLabel
        preview.textAlignment = .center
        waveform.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let labels = UIStackView(arrangedSubviews: [status, source])
        labels.axis = .vertical
        labels.spacing = 2
        let panelStack = UIStackView(arrangedSubviews: [waveform, labels, preview])
        panelStack.axis = .vertical
        panelStack.spacing = 14
        panelStack.setCustomSpacing(28, after: labels)

        spinner.color = .label
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        done.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: done.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: done.centerYAnchor),
        ])
        panelStack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(panelStack)

        keyPad.onKey = { [weak self] key in self?.handle(key) }
        keyPad.onCharacterTap = { [weak self] point in self?.typing.noteTap(point) }
        keyPad.onSwipe = { [weak self] points, times in self?.swiped(points, times: times) }
        // A light tap on every key, as Apple's keyboard gives. iOS only lets a keyboard with
        // Full Access use the haptic engine.
        keyPad.onTouchDown = { [weak self] in
            guard let self, self.hasFullAccess else { return }
            self.haptics.impactOccurred(intensity: 0.6)
        }

        let keys = keysView
        var keyViews: [UIView] = [keyPad, panel]
        if let emojiPanel {
            keyViews.append(emojiPanel)
            emojiPanel.isHidden = true
            emojiPanel.onEmoji = { [weak self] emoji in self?.textDocumentProxy.insertText(emoji) }
            emojiPanel.onDelete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
            emojiPanel.onClose = { [weak self] in self?.emojiMode = .off }
            emojiPanel.onSearch = { [weak self] in
                self?.emojiSearch?.update("")
                self?.emojiMode = .searching
            }
        }
        for view in keyViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            keys.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
                view.topAnchor.constraint(equalTo: keys.topAnchor),
                view.bottomAnchor.constraint(equalTo: keys.bottomAnchor),
            ])
        }

        let stack = UIStackView(arrangedSubviews: [bar, keys])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        let height = view.heightAnchor.constraint(equalToConstant: Self.barHeight + keyPad.metrics.height + 8)
        height.priority = .defaultHigh
        wholeHeight = height
        let keysTall = keys.heightAnchor.constraint(equalToConstant: keyPad.metrics.height)
        keysHeight = keysTall
        NSLayoutConstraint.activate([
            height,
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
            keysTall,
            leading.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            {
                // As narrow as its visible buttons allow, so the suggestions get the room.
                let snug = leading.widthAnchor.constraint(equalToConstant: 32)
                snug.priority = .defaultHigh
                return snug
            }(),
            trailing.widthAnchor.constraint(equalToConstant: 52),
            panelStack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            panelStack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
            panelStack.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
        ])
        bar.isLayoutMarginsRelativeArrangement = true
        bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 4)
    }
}

/// Lets the keys click like the system keyboard when the user has keyboard clicks on.
extension UIInputView: @retroactive UIInputViewAudioFeedback {
    public var enableInputClicksWhenVisible: Bool { true }
}
