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

    private var mode: Mode = .idle {
        didSet {
            modeSince = .now
            render()
        }
    }
    private var modeSince = Date.now
    /// The id of the start command this keyboard last sent. Only states answering it count.
    private var turn: UUID?
    private var link: KeyboardLink? { DictateLink.link }
    /// The shared folder and the clipboard need Full Access on a phone. The simulator does not enforce that and
    /// offers no way to grant it from outside, so there the check is skipped.
    private var canReachApp: Bool {
        #if targetEnvironment(simulator)
            true
        #else
            fullAccess
        #endif
    }
    /// iOS answers this from another process, now and then slowly. So it is asked once each time the
    /// keyboard opens, and not for every key.
    private lazy var fullAccess = hasFullAccess
    private var observer: DarwinObserver?
    private var timer: Timer?
    private let memory: UserDefaults? = DictateLink.defaults

    /// The tones the user made in the app.
    private var ownTones: [OwnTone] = []
    private var tones: [Tone] { Tone.allCases + ownTones.map(Tone.own) }
    /// The tone every dictation is typed in, until another is picked.
    private var tone: Tone {
        get { UserDefaults.standard.string(forKey: "tone").flatMap { Tone(key: $0, own: ownTones) } ?? .clean }
        set { UserDefaults.standard.set(newValue.key, forKey: "tone") }
    }
    /// Picked while more is being said to a dictation that waits.
    private var nextTone: Tone?

    /// The message while it is written in the keyboard's own box.
    private var box = BoxText()
    private let boxView = WritingBoxView()
    private lazy var boxProxy = BoxProxy(read: { [unowned self] in box }, change: { [unowned self] in changeBox($0) })
    /// Whether the keys write in that box and not in the app.
    private var writesHere = false
    /// The box is only open for a macro with blanks. It goes away with that message.
    private var isBorrowed = false
    /// The message that was sent or cleared last, which the arrow brings back.
    private var gone: BoxText?
    /// When the last letter in the box was deleted. A finger that is still on delete is not to go
    /// on in the app.
    private var emptiedAt = Date.distantPast
    /// The unsent message as it was last saved, for when the keyboard opens again.
    private static var unsent: KeyboardLink.Unsent?
    private static let unsentLasts: TimeInterval = 3600

    /// `sure` shows a command once more before it goes out.
    private enum OpenPanel { case clips, macros, recents, sure }
    /// The page that is open in place of the keys.
    private var openPanel: OpenPanel? {
        didSet {
            guard openPanel != oldValue else { return }
            if oldValue == .sure {
                asked = nil
                if case .notice = mode { mode = .idle }
            }
            showPanel()
        }
    }
    private var hasCards = false
    private lazy var cards: CardPanel = {
        hasCards = true
        return makeCards()
    }()
    /// Read when they are first asked for. Most of the time the keyboard only opens to type.
    private lazy var clips = DictateLink.place.readClips()
    private var macros = MacroList()
    /// The headings above the macros. The ones used last come first, once there are many to look through.
    private enum MacroHeading: Equatable { case recent, often, all, group(String) }
    private var macroHeading: MacroHeading?
    private var recentMacros: [Macro] {
        let ids = UserDefaults.standard.stringArray(forKey: "recentMacros") ?? []
        return macros.macros.count < 9 ? [] : ids.compactMap { id in macros.macros.first { $0.id.uuidString == id } }
    }
    private var macroHeadings: [MacroHeading] {
        (recentMacros.isEmpty ? [] : [.recent]) + (oftenSent.isEmpty ? [] : [.often]) + [.all] + macros.groups.map(MacroHeading.group)
    }
    /// What this person sends again and again, which nobody has to make a macro of.
    private var oftenSent: [Macro] {
        learned.messages.often.map { Macro(id: $0.id, name: "Sent \($0.times) times", text: $0.sent) }
    }
    /// The count of the iPad's clipboard when it was last read or written here.
    private var clipboardCount: Int? {
        get { UserDefaults.standard.object(forKey: "clipboardCount") as? Int }
        set { UserDefaults.standard.set(newValue, forKey: "clipboardCount") }
    }
    /// The message is on its way into the app, and its Return comes a moment later.
    private var isSending = false { didSet { if isSending != oldValue { render() } } }
    /// When the user was asked whether the command in the box should really go out. Changing the message
    /// takes the question back.
    private var asked: Date? {
        didSet {
            guard (asked == nil) != (oldValue == nil) else { return }
            if asked == nil, openPanel == .sure { openPanel = nil }
            showBox()
        }
    }
    /// What stood below a command the user agreed to. It was shown together with it, so it goes out
    /// without another question, as long as nothing in it changes.
    private var approved: String?
    /// The macro the message in the box was made from.
    private var used: Macro?
    /// Whether iOS lets the keyboard read what other apps copied without asking the user each time.
    private var readsFreely = UserDefaults.standard.bool(forKey: "readsFreely")
    private var readingClipboard: Task<String?, Never>?
    /// The first tap on Clear asks, the second one does it.
    private var asksToClear = false

    private let tools = UIStackView()
    private let macroTool = UIButton(type: .custom)
    private let recentTool = UIButton(type: .custom)
    private let clipTool = UIButton(type: .custom)
    private let copyTool = UIButton(type: .custom)
    private let pasteTool = UIButton(type: .custom)
    private let boxTool = UIButton(type: .custom)
    private var boxHeight: NSLayoutConstraint?
    private var toneWidth: NSLayoutConstraint?
    /// The answers to the blank that is selected, in place of the suggestions.
    private let answerStrip = ChipStrip()
    /// The words heard so far.
    private var live = ""
    /// The AI at work on the words heard so far, in case that was all.
    private var ahead: (words: String, work: Task<Void, Never>)?
    private var pause: Task<Void, Never>?
    private var pauses = 0
    /// Until then Return does nothing. A tap meant for a button that just went away, or for a key
    /// that just moved, would send the message.
    private var returnRests = Date.distantPast
    /// The dictation typed last, so that picking a tone can change it where it stands.
    private var last: (words: Draft, typed: TypedText)?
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
    private let toneBar = ToneStrip()
    /// The tones where the suggestions are, on a phone.
    private let narrowTones = ToneStrip()
    private var wholeHeight: NSLayoutConstraint?
    private var keysHeight: NSLayoutConstraint?
    private static let barHeight: CGFloat = 44
    private lazy var typing = TypingAssistant(memory: memory)
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    /// The emoji keyboard: off, browsing the panel, or searching with the keys.
    private enum EmojiMode: Equatable { case off, browsing, searching }
    private var emojiMode: EmojiMode = .off {
        didSet {
            guard emojiMode != oldValue else { return }
            if emojiMode != .off { makeEmoji() }
            render()
        }
    }
    private lazy var emojiRecents = EmojiRecents(defaults: memory)
    /// Both are made when they are first asked for.
    private var emojiPanel: EmojiPanel?
    private var emojiSearch: EmojiSearchBar?
    private let bar = UIStackView()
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
    /// The last text typed and the words the arrow puts in its place, one after the other.
    private var swappable: (typed: TypedText, others: [String])? {
        didSet { if swappable != nil || oldValue != nil { render() } }
    }
    /// The suggestions for the last key, a moment later: the next key goes first.
    private var suggesting: Task<Void, Never>?
    private static let warmedUp = Task.detached(priority: .utility) { await WarmUp.run() }

    private static let accent = KeyPad.accent

    /// Where the keys, the corrections and the dictation write: in the app, or in the box above the keys.
    override var textDocumentProxy: any UITextDocumentProxy { writesHere ? boxProxy : super.textDocumentProxy }
    /// The app's own box, also while a message is still being written here.
    private var app: any UITextDocumentProxy { super.textDocumentProxy }

    // MARK: Lifecycle

    /// Only the first keyboard of a process waits for the process as well.
    private static var isFirst = true
    private let madeAt: Date = {
        defer { KeyboardViewController.isFirst = false }
        return KeyboardViewController.isFirst && Date.now.timeIntervalSince(Speed.processStart) < 10 ? Speed.processStart : .now
    }()
    private var hasOpened = false
    /// The keys pressed since the keyboard opened, and how long the slowest and all of them took.
    private var keyWork = (count: 0, total: 0.0, longest: 0.0)
    private var lastKeyAt = Date.distantPast
    private var micTappedAt: Date?
    private var stoppedAt: Date?
    private var toneTappedAt: Date?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !hasOpened, view.bounds.width > 0 else { return }
        hasOpened = true
        // After what this pass has yet to draw.
        lap("drawn")
        DispatchQueue.main.async { [madeAt, laps] in
            Speed.note(.open, since: madeAt)
            MemoryLog.note(String(
                format: "opened took=%.3fs%@%@", Date.now.timeIntervalSince(madeAt), madeAt == Speed.processStart ? " fresh" : "", laps))
        }
    }

    /// How far along it was after each step, in thousandths of a second, for the log.
    private var laps = ""
    private func lap(_ step: String) { laps += String(format: " %@=%.0f", step, Date.now.timeIntervalSince(madeAt) * 1000) }

    override func viewDidLoad() {
        lap("start")
        super.viewDidLoad()
        #if DEBUG
            StallWatch.start()
        #endif
        buildLayout()
        lap("built")
        typing.load(from: self, dictionary: WordShelf.forTheKeyboard())
        lap("words")
        ownTones = ToneShelf.read()
        render()
        lap("shown")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        fullAccess = hasFullAccess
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
        nameReturn()
        ownTones = ToneShelf.read()
        Task { [weak self] in
            let known = await MessageShelf.shared.read()
            self?.learned = known
        }
        // Tells the app's setup screens that the keyboard is on screen with Full Access.
        try? link?.keyboardSeen(at: .now)
        if mode == .opening { mode = .idle }
        if let unsent = DictateLink.place.readUnsent() {
            Self.unsent = unsent
            (box, gone) = Date.now.timeIntervalSince(unsent.at) < Self.unsentLasts ? (unsent.box, unsent.gone) : (BoxText(), nil)
            isBorrowed = unsent.isBorrowed && !box.isEmpty
        }
        lookAtTheApp()
        isUntouched = true
        earlierMessages = nil
        Task { [weak self] in
            // Once the keyboard is up and nobody is dictating.
            try? await Task.sleep(for: .seconds(2))
            if let self, self.timer != nil, !self.isBusy { SecondReading.warmUp() }
        }
        Task { [weak self] in await self?.prepareMicrophone() }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.sayWhenItEnds()
        }
        _ = Self.warmedUp
        SystemSpellChecker.cameLate = { [weak self] word in
            guard let self, word == TypingRules.currentWord(before: self.textDocumentProxy.documentContextBeforeInput) else { return }
            self.showSuggestions(for: word)
        }
        SystemSpellChecker.prepare()
        // A recording with no keyboard driving it (this one was restarted mid-dictation):
        // end it. The app keeps what was said.
        if mode == .idle, let state = link?.readState(), state.phase == .recording, state.isListening(now: .now) {
            send(.stop)
        }
        refresh()
        updateTyping()
        Task { [weak self] in await self?.lookAtTheClipboard(.opening) }
    }

    /// Loads the hidden page that records, so that the first tap on the mic doesn't have to wait for
    /// it. Not while somebody types.
    private func prepareMicrophone() async {
        repeat { try? await Task.sleep(for: .milliseconds(800)) } while Date.now.timeIntervalSince(lastKeyAt) < 0.8 && timer != nil
        guard timer != nil, inKeyboard == nil, ready.canRecord, !Brain.recordsFromApp, !isBusy else { return }
        inKeyboard = InKeyboardDictation(host: view)
        MemoryLog.note("mic-page-loading")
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
        toneWidth?.constant = width * (new == .bar ? 0.26 : 0.36)
        titleTools()
        makeRoom()
        placeGlobe()
        if new == .bar { emojiMode = .off }
        showPanel()
        updateTyping()
    }

    /// The room under the bar is for the keys. When those are away, a page that opens still gets some.
    /// Above the bar is the box, when there is one.
    private func makeRoom() {
        let keys = shownSize != .bar ? keyPad.metrics.height : (openPanel == nil ? 0 : 190)
        let writing = writesHere ? boxView.height : 0
        keysView.isHidden = keys == 0
        boxView.isHidden = !writesHere
        guard let keysHeight, let boxHeight, keysHeight.constant != keys || boxHeight.constant != writing else { return }
        keysHeight.constant = keys
        boxHeight.constant = writing
        wholeHeight?.constant = writing + (writesHere ? 2 : 0) + Self.barHeight + keys + 8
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
        if keyWork.count > 0 {
            MemoryLog.note(String(
                format: "keys n=%d average=%.1fms longest=%.1fms", keyWork.count, keyWork.total / Double(keyWork.count) * 1000,
                keyWork.longest * 1000))
            keyWork = (0, 0, 0)
        }
        SecondReading.keyboardCloses()
        learnFromCorrections()
        keepUnsent()
        boxView.stopStepping()
        openPanel = nil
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
        forgetLive()
        Task.detached { AppleAI.forget() }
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
        openPanel = nil
        // A tone still being made is about the text before.
        rewriting?.cancel()
        rewriting = nil
        switch mode {
        case .recording:
            send(.stop)
            stoppedAt = .now
            mode = .finishing
            workAhead(on: live)
        case .idle, .notice, .opening:
            if !hasAsked { micTappedAt = .now }
            #if DEBUG
                stoppedAt = .now
                if let sound = Scripted.sound {
                    Task { finish(raw: await SecondReading.read(fileAt: sound) ?? "not ready", id: UUID(), recordedHereAt: .now) }
                    return
                }
                if Scripted.isOn, !Scripted.listens {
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
        forgetLive()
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
        nextTone = nil
        forgetLive()
        show(words: "")
        recordingHere = true
        recordingNumber += 1
        mode = .waitingToRecord
        let recorder = inKeyboard ?? InKeyboardDictation(host: view)
        inKeyboard = recorder
        recorder.onEvent = { [weak self] event in self?.handle(event) }
        MemoryLog.note("mic-tapped")
        Rewriter.getReady(for: waiting?.tone ?? tone)
        recorder.start(dictionary: WordShelf.forTheKeyboard())
    }

    private func handle(_ event: InKeyboardDictation.Event) {
        guard recordingHere else { return }
        switch event {
        case .started(let microphone):
            source.text = microphone
            if mode == .waitingToRecord { mode = .recording }
            Speed.note(.mic, since: micTappedAt)
            micTappedAt = nil
            MemoryLog.note("recording")
        case .level(let level):
            show(level: level)
        case .text(let heard):
            if mode == .recording {
                show(words: heard)
                follow(heard)
            }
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
        stoppedAt = .now
        mode = .finishing
        MemoryLog.note("stop-tapped")
        // The last words are still being settled. Most of the time these are all of them.
        workAhead(on: live)
        let number = recordingNumber
        Task { @MainActor in
            let heard = await recorder.stop()
            Speed.note(.hearing, since: stoppedAt)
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
        nextTone = nil
        forgetLive()
        knowsAppStopped = false
        link?.clearStartRequest()
        try? link?.keyboardSeen(at: .now)
        turn = send(.start)
        if (waiting?.tone ?? tone) != .exact { Rewriter.getReady(for: waiting?.tone ?? tone) }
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
            if box != Self.unsent?.box ?? BoxText() { keepUnsent() }
            if readsFreely { Task { [weak self] in await self?.lookAtTheClipboard(.opening) } }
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
                follow(state.text)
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

    /// Tidies the transcript, puts it in the tone the speaker picked, and types or shows it. If
    /// either step fails, what the step before it made is used, so nothing said is ever lost.
    private func finish(raw: String, id: UUID, recordedHereAt: Date? = nil) {
        memory?.set(id.uuidString, forKey: "lastTyped")
        learnFromCorrections()
        let understood = understand(raw)
        // The AI may be at work on the same words already, as they stood before their last full stop.
        let before = ahead.flatMap { LiveWords.isSame($0.words, raw) ? understand($0.words) : nil }
        let early = before.flatMap { $0.isSame(as: understood) ? $0.heard : nil }
        if early == nil { forgetLive() }
        let all = understood.all
        let command = understood.command
        // "Macro mute, player 12": it goes into the box, filled in as far as that was said.
        if box.selectedBlank == nil || !writesHere, let asked = SpokenMacro.find(in: all.text, macros: MacroShelf.read().macros) {
            if let recordedHereAt { save(raw: all.text, id: id, startedAt: recordedHereAt, result: nil) }
            recordingHere = false
            forgetLive()
            mode = .idle
            use(asked.macro, answers: asked.answers)
            return
        }
        if let command, command.rest.isEmpty || command.order == .scratch {
            // Kept in the app's history all the same.
            if !command.rest.isEmpty, let recordedHereAt { save(raw: all.text, id: id, startedAt: recordedHereAt, result: nil) }
            recordingHere = false
            forgetLive()
            obey(command)
            return
        }
        let heard = understood.heard
        show(words: heard.text)
        step = .clean
        untyped = recordedHereAt.map { (raw: heard.text, id: id, startedAt: $0) }
        mode = .cleaning
        cleaning = Task {
            await tidyAndType(
                heard, original: understood.original, early: early, said: command == nil ? nil : all.text, order: command?.order, id: id, recordedHereAt: recordedHereAt)
        }
    }

    private func understand(_ raw: String) -> Understood {
        Understood(raw, voice: DictateLink.place.readVoice(), sense: typing.sense, own: ownTones, language: learned.language)
    }

    // MARK: Working ahead

    /// Follows the words as they come in. When none come for a moment, that may have been all.
    private func follow(_ words: String) {
        let isNew = !LiveWords.isSame(words, live)
        live = words
        guard isNew else { return }
        ahead?.work.cancel()
        ahead = nil
        waitForPause()
    }

    private func waitForPause() {
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, self.mode == .recording, self.pauses < 3 else { return }
            self.pauses += 1
            self.workAhead(on: self.live)
        }
    }

    /// Has the AI start on the words heard so far, by going through the same steps as at the end. Its
    /// answer is kept, so when that was all, it is there at once.
    private func workAhead(on words: String) {
        // Gemini only gets what was said in the end, and the open engine may yet hear other words.
        guard canRewrite, !ready.hasGemini, !SpeechEngine.current.readsAfterwards, AppleAI.canWorkAhead,
            (3...CleanupPipeline.singleChunkWordLimit).contains(TextStats.words(words).count)
        else { return }
        if let ahead, LiveWords.isSame(ahead.words, words) { return }
        ahead?.work.cancel()
        ahead = nil
        let understood = understand(words)
        let heard = understood.heard
        let order = understood.command?.order
        let picked = tone(askedFor: order)
        // Another tone is for the dictation that waits as well, which is put together at the end.
        guard !heard.text.isEmpty, order != .scratch, order != .exactWords, picked != .exact, !isField, waiting == nil || waiting?.tone == picked else { return }
        let work = Task { [weak self] in
            guard let self else { return }
            let quick = await self.quicklyTidied(heard.text).text
            guard !Task.isCancelled else { return }
            // It will come out the way it was sent before.
            guard self.learned.messages.known(for: understood.original, tone: picked.key) == nil else { return }
            if let style = picked.style {
                _ = await Rewriter.rewrite(quick, style: style, isTone: true, notes: self.notes(heard.doubts, for: picked))
            } else if !heard.doubts.isEmpty || !QuickTidy.isEnough(quick.last.map { ".?!".contains($0) } == true ? quick : quick + ".") {
                _ = await self.tidied(heard.text, doubts: heard.doubts, isAhead: true)
            }
        }
        ahead = (words, work)
    }

    private func forgetLive() {
        live = ""
        pauses = 0
        pause?.cancel()
        pause = nil
        ahead?.work.cancel()
        ahead = nil
    }

    /// A spoken tone is for this message. A tapped one stays on.
    private func tone(askedFor order: SpokenCommand.Order?) -> Tone {
        if case .tone(let asked) = order { return asked }
        return nextTone ?? waiting?.tone ?? tone
    }

    /// Does what was asked of Saywell itself, when nothing was said to type.
    private func obey(_ command: SpokenCommand) {
        mode = .idle
        switch command.order {
        case .scratch where !command.rest.isEmpty:
            mode = .notice(link == nil ? "Thrown away." : "Thrown away. The app's history still has it.")
        case .scratch:
            if var dictation = last, canChange(&dictation.typed) {
                watch = nil
                last = nil
                swappable = nil
                deleteLast(dictation.typed.text.count)
                mode = .notice("Taken out.")
            } else if writesHere, !box.isEmpty {
                clearBox()
            } else {
                mode = .notice("There is nothing to take out.")
            }
        case .exactWords:
            if swappable != nil {
                useOriginal()
            } else {
                mode = .notice("There is nothing to put back.")
            }
        case .tone(let picked):
            if !changeInBox(to: picked) {
                tone = picked
                mode = .notice("\(picked.title) is on from now.")
            }
        }
        updateTyping()
    }

    // MARK: Learning

    /// What was learned from the messages that were sent.
    private var learned = MessageShelf.Known() {
        didSet { typing.own = learned.language }
    }

    /// Where the message being written came from.
    private struct Origin {
        var heard: String?
        var wrote: String?
        var tone = Tone.clean.key
        /// Pasted, or a macro: somebody else's words, or saved ones.
        var isForeign = false
    }

    private var origin = Origin()

    private func notes(_ doubts: [VoiceMemory.Doubt], for picked: Tone) -> AskNotes {
        AskNotes(doubts: doubts, known: learned, tone: picked.key)
    }

    /// Notes what a dictation looked like before anybody changed it, to compare it with what is sent.
    private func startLearning(from words: Draft, typed: String) {
        origin.heard = words.heard
        origin.wrote = typed
        origin.tone = words.tone.key
    }

    /// Learns how this person writes from a message they sent.
    private func learn(sent text: String) {
        guard !origin.isForeign, MessageShelf.isOn else { return }
        let message = SentMessage(heard: origin.heard, wrote: origin.wrote, sent: text, tone: origin.tone)
        Task { [weak self] in
            if let known = await MessageShelf.shared.learn(message) { self?.learned = known }
        }
    }

    /// Remembers which words of the last dictation were put right by hand, and says which one was new.
    @discardableResult
    private func learnFromCorrections() -> Mishearing? {
        guard let done = watch else { return nil }
        watch = nil
        guard MessageShelf.isOn else { return nil }
        let place = DictateLink.place
        var mine = place.readVoice(.keyboard)
        let before = mine
        let didLearn = done.teach(&mine, known: place.readVoice(.app).mishearings, isWord: typing.sense.isWord)
        if didLearn { try? place.writeVoice(mine, .keyboard) }
        return mine.learned.first { one in !before.learned.contains { $0.id == one.id && $0.times >= one.times } }
    }

    /// Notes how the last dictation looks in its box now.
    private func followCorrections() {
        guard watch != nil else { return }
        let proxy = textDocumentProxy
        let box = String((proxy.documentContextBeforeInput ?? "").suffix(1500)) + (proxy.selectedText ?? "")
            + (proxy.documentContextAfterInput ?? "").prefix(1500)
        watch?.look(at: box)
        if let done = watch, done.isOver {
            if done.wasSent, let sent = done.latest {
                learn(sent: sent)
                changeRecents { $0.add(sent, wasSent: true, at: .now) }
            }
            learnFromCorrections()
        }
    }

    /// Takes the stutters and filler sounds out by rule, which takes no time.
    private func quicklyTidied(_ raw: String) async -> CleanupResult { await CleanupPipeline(cleaner: nil).run(raw) { _ in } }

    /// Has the AI tidy the words. Without one (Apple Intelligence off), and whenever its answer is
    /// rejected or late, the rules still take out stutters and the like.
    private func tidied(
        _ raw: String, doubts: [VoiceMemory.Doubt] = [], isAhead: Bool = false
    ) async -> (result: CleanupResult, by: String?) {
        let notes = notes(doubts, for: .clean)
        let apple: (any Cleaner)? = ready.hasApple ? AppleCleaner(notes: notes) : nil
        var gemini: (any Cleaner)?
        if ready.hasGemini { gemini = await Task.detached { Brain.geminiClient(notes: notes) }.value }
        let model = gemini ?? apple
        // A small model can take something over from the messages it is shown. That is refused, and it
        // gets a second try without them.
        let plain = notes.known.messages.messages.isEmpty ? nil : AppleCleaner(notes: AskNotes(doubts: doubts))
        let result = await CleanupPipeline(
            cleaner: model, fallback: gemini == nil ? (apple == nil ? nil : plain) : apple, chunkTimeout: .seconds(8),
            totalTimeout: { .seconds(4 + 4 * $0) }, guardLevel: .strict, doubts: doubts
        ).run(raw) { [weak self] partial in
            if isAhead { return }
            Task { @MainActor in
                guard let self, self.mode == .cleaning, self.step == .clean else { return }
                self.show(words: partial)
            }
        }
        return (result, result.cleanedByRules ? RuleCleanup.name : (result.usedFallback ? apple?.name : model?.name))
    }

    /// Asks the AI once at most: a tone tidies the words along the way, and a short, clear message
    /// needs no AI at all. `early` is what it was asked ahead of time: the same words, but for the
    /// full stops.
    private func tidyAndType(
        _ heard: VoiceMemory.Corrected, original: String, early: VoiceMemory.Corrected?, said: String?, order: SpokenCommand.Order?, id: UUID,
        recordedHereAt: Date?
    ) async {
        let started = Date.now
        let isField = isField
        let waiting = isField ? nil : waiting
        let picked = isField ? Tone.clean : tone(askedFor: order)
        // With more said to a text that waits, another tone is for all of it.
        let changesAll = waiting.map { $0.tone != picked } ?? false
        let isExact = order == .exactWords || picked == .exact
        let asksAI = canRewrite && !isExact && !isField
        // With an AI to ask, the unclear words are left for it to settle.
        let doubts = asksAI ? heard.doubts : []
        var raw = asksAI ? heard.text : heard.best
        var result = await quicklyTidied(raw)
        let early = asksAI ? early : nil
        var cleaner: String? = RuleCleanup.name
        var isTidied = true
        var rewritten: String?
        var note: String?
        if case .tone = order, picked.style != nil, !canRewrite {
            note = "\(picked.title) needs Apple Intelligence or a Gemini key."
        }
        // Said and sent before, word for word: it comes out the way it was sent then.
        let known = isExact || isField || changesAll || (picked.style != nil && !canRewrite)
            ? nil : learned.messages.known(for: original, tone: picked.key)
        if let known {
            if picked.style == nil { (result.text, cleaner) = (known, "before") } else { rewritten = known }
        } else if let style = picked.style, asksAI, !changesAll {
            step = picked
            show(words: result.text)
            render()
            var asked = result.text
            if let early { asked = await quicklyTidied(early.text).text }
            switch await Rewriter.rewrite(asked, style: style, isTone: true, notes: notes(early?.doubts ?? doubts, for: picked)) {
            case .done(let answer, let remark):
                rewritten = answer
                note = remark
            case .failed(let why):
                note = "\(why) These are your own words."
            }
        } else if !isExact, !isField, !(changesAll && picked.style != nil),
            !doubts.isEmpty || !QuickTidy.isEnough(result.text) || (ready.hasGemini && TextStats.words(raw).count > 3)
        {
            // Gemini also finds the misheard words that no rule sees, so it reads the short messages too.
            (result, cleaner) = await tidied(early?.text ?? raw, doubts: early?.doubts ?? doubts)
        }
        // The AI said nothing, so the likely words are taken, as they were heard in the end.
        if !doubts.isEmpty || early != nil, rewritten == nil, cleaner == RuleCleanup.name || cleaner == nil || result.status == .uncleaned {
            raw = heard.best
            result = await quicklyTidied(raw)
        }
        // The AI was only asked for the tone, so Clean may still have something to do.
        if isExact || (picked.style != nil && canRewrite) { isTidied = QuickTidy.isEnough(result.text) }
        guard !Task.isCancelled, mode == .cleaning else { return }
        let text = isExact ? raw : rewritten ?? result.text
        // What the AI made of the unclear words counts as what was said.
        let settled = VoiceMemory.chosen(doubts, by: text)
        if !settled.isEmpty {
            raw = VoiceMemory.settled(raw, doubts: doubts, by: text)
            result.text = VoiceMemory.settled(result.text, doubts: doubts, by: text)
        }
        let seconds = Date.now.timeIntervalSince(started)
        MemoryLog.note(String(format: "ready tone=%@ by=%@ after=%.1fs%@", String(picked.key.prefix(7)), rewritten == nil ? cleaner ?? "-" : "ai", seconds, note == nil ? "" : " noted"))
        cleaning = nil
        untyped = nil
        forgetLive()
        Speed.note(.text, since: stoppedAt)
        stoppedAt = nil
        let swapped = heard.swapped + (asksAI ? [] : heard.likely)
            + settled.map { Mishearing(heard: $0.heard, meant: $0.meant, isCertain: false) }
        var ready = Draft(raw: raw, said: said, clean: result.text, isTidied: isTidied, swapped: swapped, tone: picked, text: text, heard: original)
        if rewritten != nil { ready.made[picked.key] = text }
        let outcome = LinkResult(dictationID: id, run: result, cleanerName: cleaner, seconds: seconds)
        if let recordedHereAt {
            save(raw: raw, id: id, startedAt: recordedHereAt, result: outcome)
            recordingHere = false
        } else {
            try? link?.writeResult(outcome)
        }
        if let waiting, self.waiting == waiting {
            var whole = waiting.adding(ready)
            if isExact { whole.text = whole.raw }
            if picked == .exact { whole.tone = .exact }
            fillBox(with: whole)
        } else {
            putIn(ready)
        }
        if let note { mode = .notice(note) } else { mode = .idle }
        if changesAll, !isExact { _ = changeInBox(to: picked) } else { getReadyForNextTone() }
        updateTyping()
    }

    /// Wakes the AI for the tone that is most likely tapped now: the one used before this one.
    private func getReadyForNextTone() {
        let current = last?.words.tone ?? tone
        let before = UserDefaults.standard.string(forKey: "toneBefore").flatMap { Tone(key: $0, own: ownTones) }
        guard canRewrite, let next = [before, .formal, .casual].compactMap(\.self).first(where: { $0 != current && $0.style != nil }) else { return }
        Rewriter.getReady(for: next)
    }

    /// Lets the arrow put the exact words back, unless they are what was typed.
    private func setSwap(typed: String, for words: Draft) {
        var others: [String] = []
        for other in [words.raw, words.said] where other != words.text && !others.contains(other) { others.append(other) }
        swappable = others.isEmpty ? nil : (typed: TypedText(typed), others: others)
        lastTypedAt = .now
    }

    // MARK: Writing in the keyboard first

    /// What the app's box is like.
    private struct AppBox: Equatable {
        /// True in a game's chat. Games made with SDL read what is typed through a hidden box with
        /// every typing help turned off. They fill it with spaces and never empty it, not even
        /// between messages, and take a line break for the Return key, which sends the message.
        var isGame = false
        /// Return sends the message there, or starts the search. A line break would do that too early.
        var returnFinishes = false
        /// What its Return key says. nil for the arrow.
        var returnTitle: String?
    }

    private var seen = AppBox()
    /// Asking the app takes time. While a message is written here, what it said last still counts.
    private var appBox: AppBox { writesHere ? seen : ask() }
    private var isGame: Bool { appBox.isGame }
    private var returnFinishes: Bool { appBox.returnFinishes }

    private func ask() -> AppBox {
        let proxy = app
        var answer = AppBox()
        let hasNoHelps: Bool = {
            guard proxy.autocorrectionType == .no, case .some(.none) = proxy.autocapitalizationType else { return false }
            return (proxy.keyboardType ?? .default) == .default && (proxy.returnKeyType ?? .default) == .default
        }()
        answer.isGame = hasNoHelps || OneLine.looksLikeGame(before: proxy.documentContextBeforeInput)
        switch proxy.returnKeyType {
        case .some(.send), .some(.search), .some(.go), .some(.done), .some(.join), .some(.next): answer.returnFinishes = true
        default: answer.returnFinishes = answer.isGame
        }
        // A game doesn't tell, but there it sends too.
        answer.returnTitle = answer.isGame ? "send" : ReturnKeyLabel.title(for: proxy.returnKeyType)
        return answer
    }

    /// Decides where the keys write. Nothing can be corrected in a game's chat, so there a message
    /// is written in the keyboard's own box first.
    private func lookAtTheApp() {
        seen = ask()
        let wants = isBorrowed || Brain.writesFirst(inGame: seen.isGame)
        guard wants != writesHere else { return }
        learnFromCorrections()
        writesHere = wants
        forgetTyped()
        showBox()
        makeRoom()
    }

    /// Nothing that was typed before can be changed or put back any more.
    private func forgetTyped() {
        last = nil
        swappable = nil
        typing.forgetCorrection()
        typing.forgetSwipe()
        lastKeyWasSpace = false
        autoSpace = false
    }

    /// Opens or closes the box for this kind of app, from now on.
    private func boxToolTapped() {
        guard rewriting == nil else { return }
        isBorrowed = false
        Brain.setWritesFirst(!writesHere, inGame: isGame)
        lookAtTheApp()
        flash(writesHere ? "You write here first now." : "The keys type into the app now.")
        updateTyping()
    }

    /// Every change of the box goes through here, so that it always shows what is in it.
    private func changeBox(_ change: (inout BoxText) -> Void) {
        let (hadText, before) = (!box.isEmpty, box.text)
        change(&box)
        if box.text != before { (asked, approved) = (nil, nil) }
        if box.isEmpty { used = nil }
        if hadText, box.isEmpty { emptiedAt = .now }
        for answer in box.takeAnswers() { remember(answer) }
        // A new message.
        if !hadText, !box.isEmpty { origin = Origin() }
        showBox()
    }

    private func showBox() {
        guard writesHere else { return }
        let main: WritingBoxView.Main = !box.blanks.isEmpty ? .next : (asked != nil ? .sure : (seen.returnFinishes ? .send : .put))
        boxView.content = .init(box: box, main: main, isWorking: rewriting != nil)
    }

    /// The cursor was moved, or something was selected, with a finger on the box.
    private func touched(_ change: (inout BoxText) -> Void) {
        asked = nil
        typing.forgetCorrection()
        typing.forgetSwipe()
        lastKeyWasSpace = false
        autoSpace = false
        if case .notice = mode { mode = .idle }
        let before = box.selectedBlank
        changeBox(change)
        if box.selectedBlank != nil, box.selectedBlank != before { showKeysForBlank() }
        updateTyping()
    }

    /// True for a command, and while a blank is open. An AI could change what has to stay.
    private var staysAsItIs: Bool { writesHere && (box.isCommand || !box.blanks.isEmpty) }

    /// True while a blank is filled in or a command is written. A word or a number for those is
    /// typed as it was heard.
    private var isField: Bool { writesHere && (box.selectedBlank != nil || box.isCommand) }

    /// The dictation in the box, as long as nothing else is in there: more said goes with it, and
    /// another tone is for all of it.
    private var waiting: Draft? {
        guard writesHere, let last, box.selected.isEmpty, box.after.isEmpty, box.before == last.typed.text else { return nil }
        return last.words
    }

    /// Puts a finished dictation in, where it can still be changed for a while.
    private func putIn(_ words: Draft) {
        var words = words
        // A full stop doesn't belong in a command, or behind a number.
        if isField, words.text.hasSuffix("."), !words.text.hasSuffix("..") { words.text.removeLast() }
        if writesHere, let blank = box.selectedBlank, blank.wantsNumber, let digits = SpokenNumber.digits(in: words.text, for: blank.name) {
            words.text = digits
        }
        let isAlone = !writesHere || box.isEmpty
        let typed = type(words.text)
        if !writesHere { origin = Origin() }
        if isAlone { startLearning(from: words, typed: typed) } else { (origin.heard, origin.wrote) = (nil, nil) }
        last = (words, TypedText(typed))
        setSwap(typed: typed, for: words)
        watch = CorrectionWatch(typed: typed, heard: words.raw, swapped: words.swapped)
    }

    /// Puts another version of the dictation in the box, which holds nothing else.
    private func fillBox(with words: Draft) {
        let text = needsOneLine ? OneLine.flatten(words.text) : words.text
        changeBox { $0.replaceAll(with: text) }
        returnRests = .now + 0.6
        startLearning(from: words, typed: text)
        last = (words, TypedText(text))
        setSwap(typed: text, for: words)
        watch = CorrectionWatch(typed: text, heard: words.raw, swapped: words.swapped)
    }

    /// The big button of the box: the next blank, or the message goes out.
    private func useBox() {
        guard rewriting == nil else { return }
        if !box.blanks.isEmpty {
            goToNextBlank()
        } else if !box.isEmpty {
            putBoxIn(sends: returnFinishes)
        } else if returnFinishes {
            // What the app's own box holds may still have to be sent.
            pressReturn()
        }
    }

    private func putBoxIn(sends: Bool) {
        guard rewriting == nil else { return }
        guard let blank = box.blanks.first else {
            changeBox { $0.settle() }
            return deliver(sends: sends)
        }
        goToNextBlank()
        mode = .notice("Fill in \(blank.name) first, or delete it.")
    }

    /// Whether the message may go out now. Some commands want a second tap, and not one that belongs to
    /// the first.
    private func isSure() -> Bool {
        var rest = box
        let command = MacroShelf.read().asksFirst(before: rest.takeMessage(byLine: needsOneLine))
        if let command, box.text != approved {
            guard let since = asked, Date.now.timeIntervalSince(since) > 0.6 else {
                if asked == nil {
                    asked = .now
                    openPanel = .sure
                }
                mode = .notice("Tap again to send \(command).")
                return false
            }
            asked = nil
        }
        approved = command == nil || rest.isEmpty ? nil : rest.text
        return true
    }

    /// Types the message into the app, and presses Return there if it is to be sent.
    private func deliver(sends: Bool) {
        guard box.text.contains(where: { !$0.isWhitespace }), !sends || isSure() else { return }
        followCorrections()
        let correction = learnFromCorrections()
        let whole = box
        let text = box.takeMessage(byLine: needsOneLine)
        learn(sent: text)
        changeRecents { $0.add(text, wasSent: true, at: .now) }
        gone = box.isEmpty ? whole : BoxText(text)
        forgetTyped()
        mode = .idle
        typeInApp(text)
        if emojiMode == .off { keyPad.face = .letters }
        if box.isEmpty { (isBorrowed, used) = (false, nil) }
        lookAtTheApp()
        updateTyping()
        if !box.isEmpty { flash(box.waiting > 1 ? "The next command is ready. \(box.waiting) to go." : "The last command is ready.") }
        if box.isEmpty, let correction { flash("Learned “\(correction.meant)” for “\(correction.heard)”.", for: 2.5) }
        // A second tap must not land on what is there now.
        isSending = true
        Task { [weak self] in
            if sends {
                // A game gets the words first, and Return in its next picture.
                try? await Task.sleep(for: .milliseconds(200))
                // Not when the keyboard closed meanwhile.
                if let self, self.timer != nil { self.pressReturn() }
            }
            try? await Task.sleep(for: .milliseconds(300))
            self?.isSending = false
        }
    }

    /// Empties the box. The arrow brings the message back.
    private func clearBox() {
        guard !box.isEmpty else { return }
        rewriting?.cancel()
        rewriting = nil
        watch = nil
        gone = box
        if box.blanks.isEmpty { changeRecents { [text = box.text] in $0.add(text, wasSent: false, at: .now) } }
        changeBox { $0 = BoxText() }
        forgetTyped()
        if emojiMode == .off { keyPad.face = .letters }
        isBorrowed = false
        lookAtTheApp()
        mode = writesHere ? .notice("Cleared. ↶ brings it back.") : .idle
        updateTyping()
    }

    private var canBringBack: Bool { writesHere && box.isEmpty && gone != nil }

    /// The arrow: the exact words of the last dictation, or else the message that was sent or cleared.
    private func arrowTapped() {
        if swappable != nil {
            useOriginal()
        } else if canBringBack, let text = gone {
            gone = nil
            let before = origin
            changeBox { $0 = text }
            origin = before
            mode = .idle
            updateTyping()
        }
    }

    private func keepUnsent() {
        guard box != Self.unsent?.box ?? BoxText() || gone != Self.unsent?.gone else { return }
        let unsent = KeyboardLink.Unsent(box: box, gone: gone, at: .now, isBorrowed: isBorrowed)
        Self.unsent = unsent
        try? DictateLink.place.writeUnsent(unsent)
    }

    // MARK: Blanks

    private func goToNextBlank() {
        changeBox { $0.goToNextBlank() }
        if case .notice = mode { mode = .idle }
        showKeysForBlank()
        updateTyping()
    }

    /// The number keys for an ID or a number of minutes, and the letters for anything else.
    private func showKeysForBlank() {
        guard emojiMode == .off else { return }
        keyPad.face = box.selectedBlank?.wantsNumber == true ? .numbers : .letters
    }

    /// What was filled in lately, by the name of the blank: the same player often comes up again.
    private var answered: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "answers") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "answers") }
    }

    private func remember(_ answer: BoxText.Answer) {
        let earlier = (answered[answer.name] ?? []).filter { $0 != answer.text }
        answered[answer.name] = Array(([answer.text] + earlier).prefix(4))
    }

    /// The answers for the blank that is selected: its own, and after those what was typed there lately.
    private var offered: [String] {
        guard writesHere, let blank = box.selectedBlank else { return [] }
        return blank.answers + (answered[blank.name] ?? []).filter { !blank.answers.contains($0) }
    }

    private func pickAnswer(_ index: Int) {
        let answers = offered
        guard answers.indices.contains(index) else { return }
        changeBox { $0.answer(answers[index]) }
        showKeysForBlank()
        UIDevice.current.playInputClick()
        updateTyping()
    }

    // MARK: Copying, pasting and macros

    private static let needsAccess = "Turn on Allow Full Access for Saywell in Settings, General, Keyboard, Keyboards."

    /// In the last two days this copy of Saywell works, a few times a day. Most people never open the app.
    private func sayWhenItEnds() {
        guard timer != nil, mode == .idle, let end = SigningEnd.date, Renewal.isSoon(end, now: .now) else { return }
        let last = UserDefaults.standard.object(forKey: "saidItEnds") as? Date ?? .distantPast
        guard Date.now.timeIntervalSince(last) > 4 * 3600 else { return }
        UserDefaults.standard.set(Date.now, forKey: "saidItEnds")
        flash("Works until \(SigningEnd.short(end)). Renew it soon.", for: 8)
    }

    /// Shows a note that goes away by itself.
    private func flash(_ text: String, for seconds: Double = 1.8) {
        // A note would end a dictation.
        guard !isBusy else { return }
        mode = .notice(text)
        let since = modeSince
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.modeSince == since else { return }
            self.mode = .idle
            self.updateTyping()
        }
    }

    /// Copies what is selected, or else the whole message. Nothing has to be selected first.
    private func copyText() {
        let text: String? = if writesHere, !box.isEmpty {
            box.selected.isEmpty || box.selectedBlank != nil ? box.text : box.selected
        } else if let selected = app.selectedText {
            selected
        } else if let last {
            last.typed.text
        } else if isGame {
            // A game's box can't be read. The message that was sent last can still be copied.
            gone?.text
        } else {
            (app.documentContextBeforeInput ?? "") + (app.documentContextAfterInput ?? "")
        }
        guard let words = text?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else {
            flash("There is nothing to copy yet.")
            return
        }
        copy(words)
    }

    /// Puts a text on the iPad's clipboard and at the top of the list of copied ones.
    private func copy(_ words: String, note: String = "Copied.") {
        changeClips { $0.add(words, at: .now) }
        guard canReachApp else {
            flash("Copied for this keyboard. For other apps, turn on Allow Full Access.")
            return
        }
        Task { [weak self] in
            let count = await SystemClipboard.write(words)
            self?.clipboardCount = count
        }
        flash(note)
    }

    private func pasteText() {
        Task { [weak self] in
            guard let self else { return }
            let text = self.canReachApp ? await self.lookAtTheClipboard(.pasting) : DictateLink.place.readClips().newest?.text
            // iOS may have asked first, and somebody may be speaking by now.
            guard !self.isBusy else { return }
            if let text {
                self.paste(text)
            } else if self.canReachApp {
                self.flash("No text to paste. Older ones are under Clipboard.")
            } else {
                self.mode = .notice(Self.needsAccess)
            }
        }
    }

    private func paste(_ text: String) {
        openPanel = nil
        if case .notice = mode { mode = .idle }
        var text = text
        if needsOneLine {
            // On one line, several commands would be one long, wrong command.
            let commands = CommandLines.find(in: text)
            if commands.count > 1 { return lineUp(commands) }
            if let command = CommandLines.only(in: text) {
                if writesHere, box.isCommand, box.selectedBlank == nil { return lineUp([command]) }
                text = command
            }
            text = OneLine.flatten(text)
        }
        forgetTyped()
        if !writesHere { isUntouched = false }
        textDocumentProxy.insertText(text)
        origin.isForeign = true
        updateTyping()
    }

    /// Commands go into the keyboard's own box, and each Send does the first of them.
    private func lineUp(_ commands: [String]) {
        if !writesHere {
            // What was left in the box belongs to another app.
            if !box.isEmpty { (gone, box) = (box, BoxText()) }
            isBorrowed = true
            lookAtTheApp()
        }
        forgetTyped()
        if !box.isEmpty, !box.isCommand { gone = box }
        changeBox { $0.lineUp(commands) }
        origin.isForeign = true
        updateTyping()
        if box.waiting > 1 { flash("\(box.waiting) commands. Send does one at a time.") }
    }

    private enum Look { case opening, listing, pasting }

    /// The text on the iPad's clipboard, which goes into the list when it is new. iOS may ask the user
    /// first, so the keyboard only looks by itself once iOS has shown that it doesn't.
    @discardableResult
    private func lookAtTheClipboard(_ look: Look) async -> String? {
        guard canReachApp, look != .opening || readsFreely else { return nil }
        // Asking twice at the same time would ask the user twice.
        if let readingClipboard {
            let text = await readingClipboard.value
            if text != nil || look != .pasting { return text }
        }
        let reading = Task { await readTheClipboard(look) }
        readingClipboard = reading
        defer { readingClipboard = nil }
        return await reading.value
    }

    private func readTheClipboard(_ look: Look) async -> String? {
        let count = await SystemClipboard.count()
        let isNew = count != clipboardCount
        if !isNew {
            guard look == .pasting else { return nil }
            // Not there when it can't be kept, or was deleted. Then it is only read again to be pasted.
            if let known = DictateLink.place.readClips().current { return known.text }
        }
        let (text, wasFree) = await SystemClipboard.read()
        clipboardCount = count
        if text != nil || !wasFree, wasFree != readsFreely {
            readsFreely = wasFree
            UserDefaults.standard.set(wasFree, forKey: "readsFreely")
        }
        if isNew { changeClips { if let text { $0.add(text, at: .now) } else { $0.loseCurrent() } } }
        return text
    }

    /// Changes the list as it is now: the keyboard in another app may have added something.
    private func changeClips(_ change: (inout Clips) -> Void) {
        clips = DictateLink.place.readClips()
        change(&clips)
        try? DictateLink.place.writeClips(clips)
        if openPanel == .clips { showPanel() }
    }

    /// The last messages, sent or not.
    private var recents = RecentMessages()

    private func changeRecents(_ change: (inout RecentMessages) -> Void) {
        recents = DictateLink.place.readRecents()
        change(&recents)
        try? DictateLink.place.writeRecents(recents)
        if openPanel == .recents { showPanel() }
    }

    /// `answers` are for its blanks, when it was asked for by voice.
    private func use(_ macro: Macro, answers: [String: String] = [:]) {
        openPanel = nil
        let recent = (UserDefaults.standard.stringArray(forKey: "recentMacros") ?? []).filter { $0 != macro.id.uuidString }
        UserDefaults.standard.set(Array(([macro.id.uuidString] + recent).prefix(15)), forKey: "recentMacros")
        if case .notice = mode { mode = .idle }
        let filled = answers.isEmpty ? macro : macro.filled(with: answers)
        let (text, blanks) = filled.parts
        if !writesHere, !blanks.isEmpty || !answers.isEmpty {
            // What was left in the box belongs to another app.
            if !box.isEmpty { (gone, box) = (box, BoxText()) }
            isBorrowed = true
            lookAtTheApp()
        }
        forgetTyped()
        if writesHere {
            if BoxText(text).isCommand, !box.isEmpty { gone = box }
            changeBox { $0.put(filled) }
            origin.isForeign = true
            used = macro
            showKeysForBlank()
        } else {
            type(text)
        }
        updateTyping()
    }

    /// Opens a page in place of the keys, or closes it again.
    private func toggle(_ panel: OpenPanel) {
        guard !isBusy else { return }
        // The app may have changed them since.
        switch panel {
        case .macros: macros = MacroShelf.read()
        case .recents: recents = DictateLink.place.readRecents()
        case .clips, .sure: clips = DictateLink.place.readClips()
        }
        asksToClear = false
        openPanel = openPanel == panel ? nil : panel
        guard openPanel == .clips else { return }
        Task { [weak self] in await self?.lookAtTheClipboard(.listing) }
    }

    private func makeCards() -> CardPanel {
        let cards = CardPanel()
        cards.onClose = { [weak self] in self?.openPanel = nil }
        cards.onGroup = { [weak self] index in
            guard let self, self.macroHeadings.indices.contains(index) else { return }
            self.macroHeading = self.macroHeadings[index]
            self.showPanel()
        }
        cards.onPick = { [weak self] id in
            guard let self else { return }
            UIDevice.current.playInputClick()
            if self.openPanel == .macros {
                if let macro = (self.macros.macros + self.oftenSent).first(where: { $0.id == id }) { self.use(macro) }
            } else if self.openPanel == .recents {
                if let message = self.recents.messages.first(where: { $0.id == id }) { self.paste(message.text) }
            } else if let clip = self.clips.shown.first(where: { $0.id == id }) {
                self.changeClips { $0.markPasted(id, at: .now) }
                self.paste(clip.text)
            }
        }
        cards.onPin = { [weak self] id in
            guard let self else { return }
            if self.openPanel == .recents {
                if let message = self.recents.messages.first(where: { $0.id == id }) { self.copy(message.text, note: "Copied. It's under Clipboard now.") }
            } else {
                self.changeClips { $0.pin(id) }
            }
        }
        cards.onDelete = { [weak self] id in
            if self?.openPanel == .recents { self?.changeRecents { $0.remove(id) } } else { self?.changeClips { $0.remove(id) } }
        }
        cards.onAction = { [weak self] in self?.panelAction() }
        fill(keysView, with: cards)
        return cards
    }

    /// Clear for the copied texts, and saving the message for the macros.
    private func panelAction() {
        if openPanel == .sure {
            putBoxIn(sends: true)
        } else if openPanel == .macros {
            // The message becomes a macro. The app is the place to name it.
            guard let macro = Macro(text: box.text).ready else { return }
            macros = MacroShelf.read()
            macros.macros.append(macro)
            try? DictateLink.place.writeMacros(macros)
            openPanel = nil
            flash("Saved. Name it in Saywell, Settings, Macros.")
        } else if asksToClear {
            asksToClear = false
            if openPanel == .recents { changeRecents { $0.clear() } } else { changeClips { $0.clear() } }
        } else {
            asksToClear = true
            showPanel()
        }
    }

    private func showPanel() {
        defer { render() }
        guard let openPanel else {
            asksToClear = false
            return
        }
        emojiMode = .off
        switch openPanel {
        case .sure:
            let lines = box.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            let macro = used.flatMap { used in used.commands.contains { lines.first?.lowercased().hasPrefix($0 + " ") == true } ? used : nil }
            cards.content = .init(
                title: "Check before you send" + (macro.map { ": \($0.name)" } ?? ""),
                page: .init(lines: lines, note: macro?.note ?? ""), close: "Go back", action: "Yes, send")
        case .clips:
            let shown = clips.shown
            cards.content = .init(
                title: "Clipboard", cards: shown.map { .init(id: $0.id, text: $0.text, note: Self.note(on: $0), isPinned: $0.isPinned) },
                empty: canReachApp ? "What you copy is kept here, on this iPad only." : Self.needsAccess,
                action: shown.allSatisfy(\.isPinned) ? nil : (asksToClear ? "Delete all?" : "Clear"), canChange: true)
        case .recents:
            cards.content = .init(
                title: "Recent",
                cards: recents.messages.map { .init(id: $0.id, text: $0.text, note: Self.note(on: $0)) },
                empty: "What you send or clear is kept here for a while, on this iPad only.",
                action: recents.messages.isEmpty ? nil : (asksToClear ? "Delete all?" : "Clear"), canChange: true, copies: true)
        case .macros:
            let headings = macroHeadings
            let index = macroHeading.flatMap(headings.firstIndex) ?? 0
            let shown = switch headings[index] {
            case .recent: recentMacros
            case .often: oftenSent
            case .all: macros.macros
            case .group(let group): macros.macros.filter { $0.group == group }
            }
            cards.content = .init(
                title: "Macros",
                cards: shown.map { .init(id: $0.id, title: $0.name, text: $0.parts.text, note: $0.note ?? "") },
                empty: "No macros yet. Make them in the Saywell app, under Settings, Macros.",
                groups: headings.count < 3 ? [] : headings.map { heading in
                    switch heading {
                    case .recent: "Last used"
                    case .often: "Often sent"
                    case .all: "All"
                    case .group(let group): group.isEmpty ? "Other" : group
                    }
                }, group: index,
                action: writesHere && !box.isEmpty ? "Save this text" : nil)
        }
    }

    private static func note(on message: RecentMessages.Message) -> String {
        let isToday = Calendar.current.isDateInToday(message.at)
        let time = message.at.formatted(isToday ? .dateTime.hour().minute() : .dateTime.weekday().hour().minute())
        return message.wasSent ? "Sent \(time)" : "Not sent, \(time)"
    }

    private static func note(on clip: Clip) -> String {
        let count = clip.commands.count
        return [clip.pasted == nil ? nil : "✓ Pasted", count > 1 ? "\(count) commands, one after the other" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The tools say what they are where there is room for it.
    private func titleTools() {
        let isRoomy = view.bounds.width >= 1000
        for (button, title) in [(macroTool, "Macros"), (recentTool, "Recent"), (clipTool, "Clipboard")] {
            guard (button.configuration?.title != nil) != isRoomy else { continue }
            button.configuration?.attributedTitle = isRoomy
                ? AttributedString(title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15, weight: .medium)])) : nil
        }
    }

    private func setUp(tool button: UIButton, _ symbol: String, _ label: String, _ id: String, action: @escaping () -> Void) {
        var look = UIButton.Configuration.filled()
        look.background.cornerRadius = 10
        look.cornerStyle = .fixed
        look.image = UIImage(systemName: symbol)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        look.imagePadding = 5
        look.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 9, bottom: 8, trailing: 9)
        look.baseBackgroundColor = .tertiarySystemFill
        look.baseForegroundColor = .label
        button.configuration = look
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        tools.addArrangedSubview(button)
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
        if !writesHere, isGame || (before ?? "").allSatisfy(\.isWhitespace),
            Date.now.timeIntervalSince(lastTypedAt) > Self.changeableInGames
        {
            return false
        }
        return typed.isStillThere(before: before)
    }

    /// True in a game when nothing of this message has been typed yet. What stands before the
    /// cursor is then an earlier message, so no space belongs after it.
    private var isNewGameMessage: Bool {
        !writesHere && startsNewInApp
    }
    private var startsNewInApp: Bool {
        isGame && (isUntouched || app.documentContextBeforeInput == earlierMessages)
    }

    /// True when the box takes a single line, where a line break could send the message early.
    private var needsOneLine: Bool { Brain.alwaysOneLine || returnFinishes }

    /// Types the text, with a space first when it would otherwise run into the previous word.
    /// Returns exactly what was inserted.
    @discardableResult
    private func type(_ text: String) -> String {
        guard writesHere else { return typeInApp(text) }
        var typed = needsOneLine ? OneLine.flatten(text) : text
        changeBox { typed = $0.insertWords(typed) }
        returnRests = .now + 0.6
        return typed
    }

    @discardableResult
    private func typeInApp(_ text: String) -> String {
        let proxy = app
        var text = needsOneLine ? OneLine.flatten(text) : text
        // A command only works at the very start, so nothing goes in front of it.
        if !startsNewInApp, !BoxText(text).isCommand, let last = proxy.documentContextBeforeInput?.last, !last.isWhitespace {
            text = " " + text
        }
        isUntouched = false
        proxy.insertText(text)
        if needsOneLine { returnRests = .now + 0.6 }
        return text
    }

    /// Swaps the text just typed for the exact words that were said. Only while it is still the
    /// last thing in the box.
    private func useOriginal() {
        guard var swap = swappable, let exact = swap.others.first else { return }
        swappable = nil
        last = nil
        guard canChange(&swap.typed) else { return }
        let typed = replace(swap.typed.text, with: exact)
        // A part that was wrongly taken for a command is one more tap away.
        if swap.others.count > 1 { swappable = (typed: TypedText(typed), others: Array(swap.others.dropFirst())) }
        updateTyping()
    }

    /// Deletes text that stands just before the cursor and types other text in its place.
    /// Returns exactly what was inserted.
    @discardableResult
    private func replace(_ old: String, with new: String) -> String {
        let typed = (old.hasPrefix(" ") ? " " : "") + (needsOneLine ? OneLine.flatten(new) : new)
        deleteLast(old.count)
        textDocumentProxy.insertText(typed)
        if needsOneLine { returnRests = .now + 0.6 }
        return typed
    }

    private func deleteLast(_ count: Int) {
        guard writesHere else {
            for _ in 0..<count { textDocumentProxy.deleteBackward() }
            return
        }
        // In one go, as the box is drawn after every change.
        changeBox { box in for _ in 0..<count { box.deleteBackward() } }
    }

    // MARK: Tones

    /// Picks the tone for what is said from now on. What is selected changes too, or else the last
    /// dictation while it is still there, or else the whole message in the keyboard's box.
    private func toneTapped(_ picked: Tone) {
        guard rewriting == nil, mode != .finishing, mode != .cleaning else { return }
        toneTappedAt = .now
        if picked != tone { UserDefaults.standard.set(tone.key, forKey: "toneBefore") }
        tone = picked
        if case .notice = mode { mode = .idle }
        defer { render() }
        // While recording, the pick is simply used when the words are typed.
        guard !isBusy else {
            toneTappedAt = nil
            nextTone = picked
            ahead?.work.cancel()
            ahead = nil
            Rewriter.getReady(for: picked)
            waitForPause()
            return
        }
        _ = changeInBox(to: picked)
        // Only what the AI makes is worth timing.
        if rewriting == nil { toneTappedAt = nil }
    }

    /// Changes the text that is selected, or else the last dictation where it stands. That works
    /// without selecting anything, which games don't allow. False when there is nothing to change.
    private func changeInBox(to picked: Tone) -> Bool {
        if staysAsItIs {
            flash(box.isCommand ? "A command stays as it is." : "Fill in the blanks first.")
            return true
        }
        if let selected = textDocumentProxy.selectedText,
            !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            // Selected words are already exact.
            if picked != .exact { rewriteSelection(selected, style: picked.style ?? .fix) }
            return true
        }
        if writesHere, !box.isEmpty, last.map({ !box.before.hasSuffix($0.typed.text) }) ?? true {
            // It was typed or corrected by hand, and that is worth learning before the tone changes it all.
            followCorrections()
            learnFromCorrections()
            changeBox { $0.select(.max, .max) }
            last = (Draft(raw: box.text, clean: box.text, isTidied: false, text: box.text), TypedText(box.text))
        }
        guard var dictation = last else { return false }
        guard canChange(&dictation.typed) else {
            last = nil
            return false
        }
        last = dictation
        let words = dictation.words
        if picked == .exact {
            change(to: words.raw, in: picked)
        } else if let known = words.made[picked.key] {
            change(to: known, in: picked)
        } else if let style = picked.style {
            runRewrite(words.clean, style: style, isTone: true, notes: notes([], for: picked)) { [weak self] result in self?.change(to: result, in: picked) }
        } else if words.isTidied {
            change(to: words.clean, in: picked)
        } else {
            run { [weak self] in
                guard let result = await self?.tidied(words.raw).result else { return .failed("") }
                return .done(result.text, note: nil)
            } apply: { [weak self] result in
                // It may have been sent meanwhile, and then there is nothing left to change.
                guard let self, self.last?.words.raw == words.raw else { return }
                self.last?.words.clean = result
                self.last?.words.isTidied = true
                self.change(to: result, in: picked)
            }
        }
        return true
    }

    /// Puts another version of the last dictation where it stands.
    private func change(to text: String, in picked: Tone) {
        guard var dictation = last, canChange(&dictation.typed) else {
            last = nil
            return
        }
        let typed = replace(dictation.typed.text, with: text)
        var words = dictation.words
        words.text = text
        words.tone = picked
        if picked.style != nil { words.made[picked.key] = text }
        // Alone in the box, it is still that dictation, in another tone.
        if !writesHere || box.text == typed { startLearning(from: words, typed: typed) }
        watch = CorrectionWatch(typed: typed, heard: words.raw, swapped: words.swapped)
        last = (words, TypedText(typed))
        setSwap(typed: typed, for: words)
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
        lookAtTheApp()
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
        // In the middle of a word it isn't finished.
        if writesHere, box.after.first?.isLetter == true { return false }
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
        let began = Date.now
        lastKeyAt = began
        defer {
            let took = Date.now.timeIntervalSince(began)
            keyWork = (keyWork.count + 1, keyWork.total + took, max(keyWork.longest, took))
        }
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
        if key == .ret, Date.now < returnRests { return }
        // Not into a message that is on its way or still being rewritten.
        if isSending, [.ret, .delete, .deleteWord].contains(key) { return }
        if key == .ret, writesHere, rewriting != nil { return }
        swappable = nil
        // The words are being changed by hand now, so the dictation is no longer the last thing typed.
        last = nil
        if case .notice = mode { mode = .idle }
        if !writesHere { isUntouched = false }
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
            updateTyping(isKey: true)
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
            if lastKeyWasSpace, !(writesHere && box.isCommand), TypingRules.doubleSpaceMakesFullStop(before: before) {
                proxy.deleteBackward()
                proxy.insertText(". ")
            } else if !correctWord(ending: " ") {
                proxy.insertText(" ")
            }
            if keyPad.face != .letters { keyPad.face = .letters }
        case .ret:
            if !writesHere || box.isEmpty {
                pressReturn()
            } else if returnFinishes || !box.blanks.isEmpty {
                useBox()
            } else {
                proxy.insertText("\n")
            }
        case .delete, .deleteWord:
            if writesHere, box.isEmpty {
                // The app's own box may still hold something. Not while the finger that emptied this
                // one is still down.
                if Date.now.timeIntervalSince(emptiedAt) > 0.8 { app.deleteBackward() } else { emptiedAt = .now }
            } else {
                if key == .deleteWord { deleteWord() } else if !undoCorrection() { proxy.deleteBackward() }
            }
        case .moveCursor(let offset):
            proxy.adjustTextPosition(byCharacterOffset: offset)
        case .shift, .face, .emoji, .globe, .hide:
            break
        }
        lastKeyWasSpace = key == .space
        autoSpace = false
        updateTyping(isKey: true)
    }

    private func pressReturn() {
        // Where Return sends, the message is finished as it stands.
        followCorrections()
        if needsOneLine { learnFromCorrections() }
        app.insertText("\n")
        // In a game that sent the message.
        isUntouched = true
    }

    /// Writes on the Return key what it does here.
    private func nameReturn() {
        let title: String? = if !writesHere || box.isEmpty || (box.blanks.isEmpty && returnFinishes) {
            appBox.returnTitle
        } else {
            box.blanks.isEmpty ? nil : "next"
        }
        keyPad.returnTitle = title
        guard title != barReturn.title(for: .normal) || (title == nil && barReturn.image(for: .normal) == nil) else { return }
        barReturn.setTitle(title, for: .normal)
        barReturn.setImage(title == nil ? UIImage(systemName: "return") : nil, for: .normal)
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
            self.setSwap(typed: result, for: Draft(raw: selected, clean: selected, text: result))
        }
    }

    /// Runs a rewrite with the user's AI and hands the result to `apply`, which types it if the
    /// text it was made from is still there.
    private func runRewrite(
        _ text: String, style: Rewrite.Style, isTone: Bool, notes: AskNotes = AskNotes(), apply: @escaping @MainActor (String) -> Void
    ) {
        run({ await Rewriter.rewrite(text, style: style, isTone: isTone, notes: notes) }, apply: apply)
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
                if let from = self.toneTappedAt { MemoryLog.note(String(format: "tone took=%.3fs", Date.now.timeIntervalSince(from))) }
                Speed.note(.tone, since: self.toneTappedAt)
                self.toneTappedAt = nil
                if let note { self.mode = .notice(note) }
                self.getReadyForNextTone()
            case .failed(let why):
                self.toneTappedAt = nil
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
        if !writesHere { isUntouched = false }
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
    private func updateTyping(isKey: Bool = false) {
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput
        noteWhatTheBoxShows(before)
        followCorrections()
        nameReturn()
        if isUntouched, !writesHere { earlierMessages = before }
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
        suggesting?.cancel()
        suggesting = nil
        if isKey {
            suggesting = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(40))
                if !Task.isCancelled { self?.showSuggestions(for: word) }
            }
        } else {
            showSuggestions(for: word)
        }
        render()
    }

    private func showSuggestions(for word: String) {
        suggestionRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard mode == .idle else { return }
        let answers = offered
        if !answers.isEmpty {
            suggestionRow.addArrangedSubview(answerStrip)
            answerStrip.show(answers, about: box.selectedBlank.map { "\($0.name):" })
            return
        }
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
            canRewrite, !staysAsItIs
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
            suggestionRow.addArrangedSubview(narrowTones)
            narrowTones.show(tones, picked: waiting?.tone ?? tone, isEnabled: true)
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
        let isSearching = emojiMode == .searching && !busy
        makeRoom()
        showBox()
        // What is said now still has to go into the box as it is.
        boxView.isUserInteractionEnabled = !busy && !isSending
        keyPad.isHidden = busy || emojiMode == .browsing || openPanel != nil
        emojiPanel?.isHidden = busy || emojiMode != .browsing || openPanel != nil
        emojiSearch?.isHidden = !isSearching
        if openPanel != nil { cards.isHidden = busy } else if hasCards { cards.isHidden = true }
        barContents.forEach { $0.isHidden = isSearching }
        tools.isHidden = busy || isSearching
        // A small keyboard needs the room for what there is to pick or to read.
        let isNotice = if case .notice = mode { true } else { false }
        let isCramped = view.bounds.width < 500 && (last != nil || !offered.isEmpty || isNotice)
        macroTool.isHidden = isCramped
        recentTool.isHidden = isCramped
        clipTool.isHidden = isCramped
        // Next to the box these two have a place of their own.
        copyTool.isHidden = writesHere && isWide
        pasteTool.isHidden = isCramped || (writesHere && isWide)
        boxTool.isHidden = !isWide
        for (tool, isOn) in [(macroTool, openPanel == .macros), (recentTool, openPanel == .recents), (clipTool, openPanel == .clips), (boxTool, writesHere)] {
            tool.configuration?.baseBackgroundColor = isOn ? KeyPad.accent : .tertiarySystemFill
            tool.configuration?.baseForegroundColor = isOn ? .black : .label
        }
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
        undo.isHidden = busy || (swappable == nil && !canBringBack)
        undo.accessibilityLabel = swappable == nil ? "Bring back the last message" : "Use my exact words"
        // The answers to a blank need the room, and no tone changes a blank.
        let isFilling = writesHere && !busy && box.selectedBlank != nil
        toneBar.isHidden = !isWide || !canRewrite || isSearching || isFilling
        let toneIsFixed = mode == .finishing || mode == .cleaning || rewriting != nil
        toneBar.show(tones, picked: (busy ? nextTone : nil) ?? waiting?.tone ?? tone, isEnabled: !toneIsFixed)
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
            } else if writesHere, let blank = box.selectedBlank {
                note = offered.isEmpty ? "Fill in: \(blank.name)" : nil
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
            "Learned \(DictateLink.place.readVoice().learned.count) words, \(learned.messages.count) messages",
            "Folder \(link == nil ? "missing" : "ok")",
            "Box \(isGame ? "game" : (app.documentContextBeforeInput == nil ? "unreadable" : "ok"))",
            MemoryLog.summary,
        ]
        let speeds = Speed.allCases.compactMap { what in what.shown.map { "\(what.rawValue) \($0)" } }
        if !speeds.isEmpty { parts.append(speeds.joined(separator: ", ")) }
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

    /// The emoji are not part of what the keyboard builds when it opens: most of the time nobody
    /// asks for them.
    private func makeEmoji() {
        guard emojiPanel == nil, let index = typing.emojiIndex else { return }
        let panel = EmojiPanel(index: index, recents: emojiRecents)
        panel.onEmoji = { [weak self] emoji in self?.textDocumentProxy.insertText(emoji) }
        panel.onDelete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        panel.onClose = { [weak self] in self?.emojiMode = .off }
        panel.onSearch = { [weak self] in
            self?.emojiSearch?.update("")
            self?.emojiMode = .searching
        }
        fill(keysView, with: panel)
        let search = EmojiSearchBar(index: index, recents: emojiRecents)
        search.onEmoji = { [weak self] emoji in self?.textDocumentProxy.insertText(emoji) }
        search.onDone = { [weak self] in self?.emojiMode = .browsing }
        fill(bar, with: search)
        emojiPanel = panel
        emojiSearch = search
    }

    private func fill(_ parent: UIView, with view: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            view.topAnchor.constraint(equalTo: parent.topAnchor),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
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

        let undoButton = barButton("arrow.uturn.backward", label: "Use my exact words") {}
        undo.setImage(undoButton.image(for: .normal), for: .normal)
        undo.tintColor = .label
        undo.accessibilityLabel = undoButton.accessibilityLabel
        undo.addAction(UIAction { [weak self] _ in self?.arrowTapped() }, for: .touchUpInside)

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

        for strip in [toneBar, narrowTones] { strip.onPick = { [weak self] tone in self?.toneTapped(tone) } }
        answerStrip.onPick = { [weak self] index in self?.pickAnswer(index) }
        setUp(tool: macroTool, "text.badge.star", "Macros", "toolMacros") { [weak self] in self?.toggle(.macros) }
        setUp(tool: recentTool, "clock.arrow.circlepath", "Recent", "toolRecent") { [weak self] in self?.toggle(.recents) }
        setUp(tool: clipTool, "list.clipboard", "Clipboard", "toolClips") { [weak self] in self?.toggle(.clips) }
        setUp(tool: copyTool, "doc.on.doc", "Copy", "toolCopy") { [weak self] in self?.copyText() }
        setUp(tool: pasteTool, "doc.on.clipboard", "Paste", "toolPaste") { [weak self] in self?.pasteText() }
        setUp(tool: boxTool, "character.cursor.ibeam", "Write here first", "toolBox") { [weak self] in self?.boxToolTapped() }
        tools.spacing = 5
        tools.alignment = .center
        boxView.onSelect = { [weak self] first, second in self?.touched { $0.select(first, second) } }
        boxView.onSelectWord = { [weak self] place in self?.touched { $0.selectWord(at: place) } }
        boxView.onSelectAll = { [weak self] in self?.touched { $0.selectAll() } }
        boxView.onStep = { [weak self] offset in self?.touched { $0.move(by: offset) } }
        boxView.onClear = { [weak self] in self?.clearBox() }
        boxView.onCopy = { [weak self] in self?.copyText() }
        boxView.onPaste = { [weak self] in self?.pasteText() }
        boxView.onPut = { [weak self] in self?.putBoxIn(sends: false) }
        boxView.onMain = { [weak self] in self?.useBox() }
        boxView.onHeight = { [weak self] in self?.makeRoom() }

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
        for view in [leading, tools, toneBar, barWave, middle, barDelete, barReturn, trailing] as [UIView] { bar.addArrangedSubview(view) }
        bar.spacing = 6
        bar.alignment = .fill
        barContents = [leading, middle, trailing]
        bar.setCustomSpacing(10, after: toneBar)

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
            guard let self, self.fullAccess else { return }
            self.haptics.impactOccurred(intensity: 0.6)
        }

        let keys = keysView
        for view in [keyPad, panel] as [UIView] { fill(keys, with: view) }

        let stack = UIStackView(arrangedSubviews: [boxView, bar, keys])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        let height = view.heightAnchor.constraint(equalToConstant: Self.barHeight + keyPad.metrics.height + 8)
        height.priority = .defaultHigh
        wholeHeight = height
        let keysTall = keys.heightAnchor.constraint(equalToConstant: keyPad.metrics.height)
        keysHeight = keysTall
        boxView.isHidden = true
        let boxTall = boxView.heightAnchor.constraint(equalToConstant: 0)
        boxTall.priority = UILayoutPriority(999)
        boxHeight = boxTall
        // However many tones there are, some room is left for the tools and the suggestions.
        let tonesWide = toneBar.widthAnchor.constraint(lessThanOrEqualToConstant: 300)
        toneWidth = tonesWide
        NSLayoutConstraint.activate([
            height,
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
            keysTall, boxTall, tonesWide,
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
