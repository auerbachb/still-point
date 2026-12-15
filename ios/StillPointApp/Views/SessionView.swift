import SwiftUI
import StillPointShared
import UIKit

struct SessionView: View {
    /// Minimum vertical hit target for hold-to-track controls (Apple HIG ~44pt+).
    private static let thumbReachHoldMinHeight: CGFloat = 56
    /// Minimum tap target for sound toggles and the bottom-bar icon buttons
    /// (Apple HIG 44pt). Shared with web through `SoundToggleAppearance` (#668).
    private static let minTapTarget = CGFloat(SoundToggleAppearance.minimumTapTarget)

    /// #669: long-press duration that opens thought capture from the minimal view.
    private static let minimalViewCapturePressDuration: Double = 0.5
    /// #669: no bottom chrome to clear in minimal view, so the capture card sits low.
    private static let minimalViewCaptureBottomPadding: CGFloat = 80

    let appVM: AppViewModel
    @State private var vm: SessionViewModel
    /// #669 "just the timer": seeded from the persisted preference so the choice
    /// carries into the next sit, and written back whenever it is toggled.
    @State private var minimalView: Bool
    /// #1190: opt-in sand-carrier display for the full solo view, seeded from the
    /// persisted preference at init and written back when the toggle is tapped.
    @State private var sandScene = TimerDisplayPrefs.scene
    @State private var displayMode = TimerDisplayModePrefs.load()
    @State private var choosingDisplayMode = false
    @State private var showingSoundSettings = false
    @State private var choosingSandScene = false
    private var sandAnimation: Bool { displayMode == .carrier }
    /// #1203: measured height of the tracking bar and control panel. The estimate
    /// holds the first frame so the timer does not draw under the pills.
    @State private var secondaryChromeHeight = CGFloat(SessionControlLayout.estimatedSecondaryHeight)
    /// #1203: measured height of the hold row or the unlock explainer.
    /// #1255: measured height of the portrait timer area's content.
    @State private var timerContentHeight: CGFloat = 0
    @State private var pinnedChromeHeight = CGFloat(SessionControlLayout.estimatedPinnedHeight)
    /// Measured thought-capture card, so a short window can keep it on screen.
    @State private var thoughtCaptureCardHeight: CGFloat = 0
    /// #75: which optional components render. Minimal view overrides the saved toggles.
    private var screenVisibility: SessionScreenPrefs {
        var prefs = vm.sessionScreenPrefs.resolved(minimal: minimalView)
        if !minimalView && displayMode != .carrier && displayMode != .ambientFill { prefs.showBlockGrid = displayMode != .number }
        return prefs
    }
    /// Drives the fade-out "tap to come back" hint each time minimal view is entered.
    @State private var minimalHintVisible = false
    @State private var minimalHintToken = 0
    @State private var showCaptureHelper = false
    @State private var showAttentionUnsupportedAlert = false
    @State private var showAttentionPermissionAlert = false
    @State private var showAttentionFailedAlert = false
    @State private var attentionManager = AttentionTrackingManager()
    @State private var attentionStartGeneration = 0
    @State private var gazeTrackingRanThisSession = false
    /// #563: ambient sound level sampler for solo sits.
    @State private var ambientSoundManager = AmbientSoundManager()
    @State private var guidedExerciseVM = GuidedExerciseViewModel()
    // Read once outside secondaryChrome. Switching between its measured and
    // scrolling layouts must not repeatedly drop and reload the clip row.
    @State private var encouragement: (session: UUID, generation: Int, clips: [EncouragementClip])?
    /// #1254: at accessibility sizes the hold row stacks and the unlock
    /// explainer scrolls with the other controls instead of pinning.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(appVM: AppViewModel, sessionType: SessionType = .standard, track: Track = .primary, combined: Bool = false) {
        self.appVM = appVM
        // #240: the second track uses its own day counter; the primary track uses currentDay.
        let day = track == .second ? appVM.secondTrackDay : appVM.currentDay
        let recovery = track == .second ? DurationRecovery.RecoveryFields.none : appVM.recoveryFields
        self._vm = State(initialValue: SessionViewModel(
            dayNumber: day,
            sessionType: sessionType,
            track: track,
            recovery: recovery,
            // #898: a combined sit (#769) plans Track One's and Track Two's lengths
            // together, read from the same counters the Home cards show.
            combinedSecondTrackDay: combined ? appVM.secondTrackDay : nil
        ))
        // #669: restore the last-used view mode before the first frame so a sit
        // that should start minimal never flashes the full screen first.
        self._minimalView = State(initialValue: MinimalSessionViewPrefs.isMinimalSessionViewEnabled)
        // #1190: same pre-first-frame seeding for the sand display preference.
    }

    var body: some View {
        ZStack {
            SPColor.bg.ignoresSafeArea()

            // #1215: which optional components render, read from the same resolved
            // visibility that gates them below, so UI tests can assert on it. Present
            // only in UI test mode, so production's accessibility tree is unchanged.
            if ProcessInfo.processInfo.environment["SP_UI_TEST_MODE"] == "1" {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("session.screenComponentsMarker")
                    .accessibilityValue(screenComponentsSummary)
            }

            GeometryReader { geo in
                sessionScreen(in: geo)
            }
            .sheet(isPresented: $showingSoundSettings, onDismiss: { if sessionInProgress { vm.userInteracted() } }) {
                soundSettings
            }

            // Thought capture after releasing a distraction hold.
            // #1224: in landscape the card stays in the timer column so it does
            // not cover the control column.
            if vm.showPostDistractionCapture {
                GeometryReader { geo in
                    let sideBySide = SessionControlLayout.chromeLayout(
                        width: Double(geo.size.width),
                        height: Double(geo.size.height)
                    ) == .sideBySide
                    let column = CGFloat(SessionControlLayout.sideColumnWidth(windowWidth: Double(geo.size.width)))
                    HStack(spacing: 0) {
                        VStack {
                            Spacer()
                            ThoughtCaptureView(
                                onCapture: { text in
                                    vm.captureThought(text)
                                },
                                onDismiss: {
                                    vm.dismissPostDistractionCapture()
                                }
                            )
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: ThoughtCaptureCardHeightKey.self,
                                        value: proxy.size.height
                                    )
                                }
                            }
                            .padding(.horizontal, SPSpacing.s4)
                            // Side-by-side keeps a fixed gap: the controls are
                            // beside the card, not under it. Portrait clears
                            // only the controls that are actually on screen.
                            .padding(
                                .bottom,
                                sideBySide
                                    ? SPSpacing.s4
                                    : portraitThoughtCapturePadding(windowHeight: geo.size.height)
                            )
                        }
                        .frame(maxWidth: .infinity)
                        if sideBySide {
                            Color.clear
                                .frame(width: column)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .onPreferenceChange(ThoughtCaptureCardHeightKey.self) { newValue in
                    guard newValue > 1, abs(newValue - thoughtCaptureCardHeight) > 0.5 else { return }
                    thoughtCaptureCardHeight = newValue
                }
                .transition(.opacity)
            }

            // Guided exercise overlay — sit timer keeps running underneath (#519)
            if vm.showGuidedExercise {
                GuidedExerciseOverlayView(
                    vm: guidedExerciseVM,
                    onClose: {
                        guidedExerciseVM.reset()
                        vm.closeGuidedExercise()
                    }
                )
                .transition(.opacity)
            }

            // Pre-session intro gates the countdown (#560) — topmost layer blocks chrome interaction.
            if vm.showIntroOverlay {
                SessionIntroOverlayView(
                    onBegin: { vm.dismissIntroOverlay(dontShowAgain: false) },
                    onDontShowAgain: { vm.dismissIntroOverlay(dontShowAgain: true) }
                )
                .transition(.opacity)
            }
        }
        // #669: while minimal the whole screen is the affordance — a tap brings the
        // session screen back, a long press opens thought capture *without* leaving
        // minimal view. Tap-anywhere is not a capture gesture in the full view
        // either, so the two never compete for the same tap.
        .onTapGesture {
            if minimalView, minimalGesturesEnabled {
                setMinimalView(false)
            } else {
                vm.userInteracted()
            }
        }
        // `including: .subviews` makes this recognizer inert outside minimal view, so it
        // can never compete with the hold-to-track drag gestures in the full screen.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: Self.minimalViewCapturePressDuration)
                .onEnded { _ in
                    guard minimalView, minimalGesturesEnabled else { return }
                    vm.openThoughtCapture()
                },
            including: minimalView ? .all : .subviews
        )
        .task(id: EncouragementAccess.shared.session?.id) {
            encouragement = nil
            let generation = appVM.authGeneration
            guard let session = EncouragementAccess.shared.session, session.isActive,
                  session.ownerId == appVM.currentUser?.id,
                  let clips = try? await EncouragementStore.shared.clips(ownerId: session.ownerId),
                  session.isActive, !clips.isEmpty, !Task.isCancelled else { return }
            encouragement = (session.id, generation, clips)
        }
        .task(id: MinimalHintTrigger(token: minimalHintToken, introVisible: vm.showIntroOverlay)) {
            guard minimalView, !vm.showIntroOverlay else { return }
            minimalHintVisible = true
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.7)) {
                minimalHintVisible = false
            }
        }
        .onAppear {
            let skipIntro = ProcessInfo.processInfo.environment["SP_UI_TEST_MODE"] == "1"
            vm.prepareSession(
                introHiddenPermanently: SessionIntroPrefs.isIntroOverlayHidden,
                skipIntroForUITest: skipIntro
            )
            syncAttentionTracking()
            syncAmbientSound()
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
            SessionNotificationSuppressionController.syncLocalSession(
                appVM: appVM,
                inProgress: sessionInProgress
            )
        }
        .onDisappear {
            attentionStartGeneration += 1
            attentionManager.stop()
            ambientSoundManager.stop()
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: false
            )
            SessionNotificationSuppressionController.syncLocalSession(
                appVM: appVM,
                inProgress: false
            )
        }
        .onChange(of: vm.showIntroOverlay) { _, showIntro in
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
            if showIntro {
                attentionStartGeneration += 1
                attentionManager.stop()
                ambientSoundManager.stop()
            } else {
                syncAttentionTracking()
                syncAmbientSound()
            }
        }
        .onChange(of: attentionManager.status) { _, status in
            if status == .running {
                gazeTrackingRanThisSession = true
            }
            guard appVM.currentUser?.attentionTrackingEnabled == true else { return }
            // Surface permission/failure/unsupported alerts regardless of whether the
            // session is still in progress; a status change at a session boundary would
            // otherwise be silently swallowed by the sessionInProgress guard (#628).
            guard !vm.showIntroOverlay else { return }
            switch status {
            case .unsupported, .permissionDenied, .failed:
                presentAttentionStatusAlert(for: status)
            case .idle, .running, .paused:
                break
            }
        }
        // #1176: keep-awake re-asserted wherever it could lapse — the setting
        // itself, a cue-mode change, and an overlay over the sit (guided
        // exercise, post-distraction capture) opening or closing. One onChange
        // over a combined key keeps this body within the type checker's budget.
        .onChange(of: keepAwakeTrigger) { _, _ in
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
        }
        .onChange(of: vm.isActive) { _, _ in
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
            SessionNotificationSuppressionController.syncLocalSession(
                appVM: appVM,
                inProgress: sessionInProgress
            )
        }
        .onChange(of: vm.isPaused) { _, isPaused in
            if appVM.currentUser?.attentionTrackingEnabled == true {
                if isPaused {
                    attentionManager.pause()
                } else {
                    attentionManager.resume()
                }
            }
            if appVM.currentUser?.ambientSoundEnabled == true {
                if isPaused {
                    ambientSoundManager.pause()
                } else {
                    ambientSoundManager.resume()
                }
            }
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
            SessionNotificationSuppressionController.syncLocalSession(
                appVM: appVM,
                inProgress: sessionInProgress
            )
        }
        .onChange(of: vm.isAbandoned) { _, isAbandoned in
            if isAbandoned {
                guidedExerciseVM.reset()
                vm.closeGuidedExercise()
            }
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
            SessionNotificationSuppressionController.syncLocalSession(
                appVM: appVM,
                inProgress: sessionInProgress
            )
        }
        .onChange(of: vm.isComplete) { _, isComplete in
            if isComplete {
                showingSoundSettings = false
                guidedExerciseVM.reset()
                vm.closeGuidedExercise()
                let shouldIncludeGazeSummary = appVM.currentUser?.attentionTrackingEnabled == true
                    && gazeTrackingRanThisSession
                let gazeLog = shouldIncludeGazeSummary ? attentionManager.attentionLog : nil
                attentionManager.stop()
                if shouldIncludeGazeSummary {
                    vm.attentionLog = gazeLog
                }
                gazeTrackingRanThisSession = false
                // #563: stop mic tap and persist the level summary into the view model.
                ambientSoundManager.stop()
                vm.ambientSoundSummary = ambientSoundManager.summary
            } else {
                attentionManager.stop()
                ambientSoundManager.stop()
            }
            SessionIdleTimerController.syncLocalSession(
                appVM: appVM,
                isRunning: sessionTimerRunning
            )
            SessionNotificationSuppressionController.syncLocalSession(
                appVM: appVM,
                inProgress: sessionInProgress
            )
            if isComplete && !vm.isAbandoned {
                // #854: read here, with the sit's end. The task starts a turn later,
                // when another account may already be signed in.
                let generation = appVM.authGeneration
                Task { await vm.completeSit(appVM: appVM, startedAtGeneration: generation) }
            }
        }
        .alert("Session could not be saved", isPresented: $vm.showSaveError) {
            Button("Retry") {
                let generation = appVM.authGeneration
                Task { await vm.completeSit(appVM: appVM, startedAtGeneration: generation) }
            }
            Button("Continue without saving", role: .destructive) {
                vm.continueWithoutSaving(appVM: appVM)
            }
        } message: {
            Text("Your session couldn't be saved on this device. You can retry or continue without saving.")
        }
        .alert("Gaze tracking unavailable", isPresented: $showAttentionUnsupportedAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This device does not support TrueDepth face tracking. Gaze attention tracking requires an iPhone or iPad with a front-facing TrueDepth camera.")
        }
        .alert("Camera access required", isPresented: $showAttentionPermissionAlert) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Continue without gaze tracking", role: .cancel) {}
        } message: {
            Text("Gaze attention tracking needs front camera access. Allow camera access in Settings to use this feature during sessions.")
        }
        .alert("Gaze tracking failed", isPresented: $showAttentionFailedAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(attentionManager.lastFailureMessage ?? "The ARKit session stopped unexpectedly. Your sit continues without gaze tracking.")
        }
    }

    // MARK: - Sand Timer Display (#1190)

    /// Sand replaces the digits only in the full view. Minimal view always shows digits
    /// and leaves the saved preference alone.
    private var sandShown: Bool {
        (sandAnimation || displayMode == .ambientFill) && !minimalView
    }

    // #1294 / #1295: these two controls stay outside both scrolling surfaces.
    // Reserve a little more room for the two lines at accessibility sizes.
    private var optionsHeight: CGFloat { dynamicTypeSize.isAccessibilitySize ? 80 : 52 }

    private var timerOptions: some View {
        let cue = CueModeLogic.mode(of: vm.soundPrefs).rawValue.capitalized
        return HStack(spacing: SPSpacing.s1) {
            Button {
                vm.userInteracted()
                choosingDisplayMode = true
            } label: {
                optionLabel("Display", value: displayMode.label)
            }
            .accessibilityLabel("Timer display")
            .accessibilityValue(displayMode.label)
            .accessibilityIdentifier("session.timerDisplayMode")
            .confirmationDialog("Timer display", isPresented: $choosingDisplayMode, titleVisibility: .visible) {
                ForEach(TimerDisplayMode.allCases, id: \.self) { mode in
                    Button(mode.label) {
                        displayMode = mode
                        TimerDisplayModePrefs.save(mode)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }

            Button {
                vm.userInteracted()
                showingSoundSettings = true
            } label: {
                optionLabel("Sound & vibration", value: cue)
            }
            .accessibilityLabel("Sound & vibration")
            .accessibilityValue(cue)
            .accessibilityIdentifier("session.soundSettings")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, SPSpacing.s3)
        .frame(height: optionsHeight)
    }

    private func optionLabel(_ title: String, value: String) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(SPColor.fg2)
                Text(value).font(.subheadline.weight(.medium)).foregroundStyle(SPColor.fg)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SPColor.fg3)
        }
        .padding(.horizontal, SPSpacing.s2)
        .frame(maxWidth: .infinity)
        .frame(height: optionsHeight - SPSpacing.s1)
        .background(SPColor.surface2, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    private var soundSettings: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SPSpacing.s3) {
                    cueModePicker
                    if vm.soundPrefs.haptics {
                        Text("Vibration interval").font(.headline)
                        hapticIntervalPicker
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: SPSpacing.s2) {
                            chimeToggle
                            endToggle
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: SPSpacing.s1) {
                            chimeToggle
                            endToggle
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(SPSpacing.s3)
            }
            .background(SPColor.bg)
            .navigationTitle("Sound & vibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingSoundSettings = false }
                        .accessibilityIdentifier("session.soundDone")
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Progress Bar

    private var progressBar: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress: Double = {
                if vm.elapsed >= Double(vm.totalSeconds) { return 1.0 }
                return vm.elapsed.truncatingRemainder(dividingBy: 60) / 60.0
            }()

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(SPColor.surface2)

                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        vm.elapsed >= Double(vm.totalSeconds)
                            ? LinearGradient.greenHorizontal
                            : LinearGradient.amberHorizontal
                    )
                    .frame(width: width * progress)
                    .opacity(0.7)
            }
        }
        .frame(height: 8)
        .padding(.horizontal, SPSpacing.s5)
    }

    private var sessionInProgress: Bool {
        !vm.isComplete && !vm.isAbandoned && (vm.isActive || vm.isPaused)
    }

    /// Active sit timer only (not paused); idle timer may lock while paused.
    private var sessionTimerRunning: Bool {
        vm.isActive && !vm.isPaused && !vm.isComplete && !vm.isAbandoned
    }

    private func syncAttentionTracking() {
        guard appVM.currentUser?.attentionTrackingEnabled == true else { return }
        guard !vm.showIntroOverlay, sessionTimerRunning else { return }
        attentionStartGeneration += 1
        let generation = attentionStartGeneration
        Task {
            await attentionManager.start { vm.elapsed }
            guard generation == attentionStartGeneration else { return }
            guard !vm.showIntroOverlay, sessionTimerRunning else {
                attentionManager.stop()
                return
            }
            presentAttentionStatusAlert(for: attentionManager.status)
        }
    }

    /// #563: start ambient sound capture when the user has opted in and the sit is running.
    /// No-ops gracefully when the feature is disabled, mic was denied, or on simulator.
    private func syncAmbientSound() {
        guard appVM.currentUser?.ambientSoundEnabled == true else { return }
        guard !vm.showIntroOverlay, sessionTimerRunning else { return }
        Task {
            await ambientSoundManager.start { vm.elapsed }
        }
    }

    private func presentAttentionStatusAlert(for status: AttentionTrackingStatus) {
        switch status {
        case .unsupported:
            showAttentionUnsupportedAlert = true
        case .permissionDenied:
            showAttentionPermissionAlert = true
        case .failed:
            showAttentionFailedAlert = true
        case .idle, .running, .paused:
            break
        }
    }

    private var showsLiveGazeIndicator: Bool {
        appVM.currentUser?.attentionTrackingEnabled == true
            && attentionManager.status == .running
            && !vm.isPaused
            && attentionManager.didReceiveSample
    }

    /// Portrait inset. Minimal view has no chrome. Otherwise the card sits
    /// above the visible bottom stack, and a card taller than the leftover
    /// band stays inside the window instead of scrolling off the top.
    private func portraitThoughtCapturePadding(windowHeight: CGFloat) -> CGFloat {
        if minimalView {
            return Self.minimalViewCaptureBottomPadding
        }
        return CGFloat(SessionControlLayout.thoughtCaptureBottomPadding(
            windowHeight: Double(windowHeight),
            secondaryHeight: Double(secondaryChromeHeight),
            pinnedHeight: Double(pinnedChromeHeight),
            cardHeight: Double(thoughtCaptureCardHeight),
            gap: Double(SPSpacing.s2),
            band: Double(timerBand(windowHeight: windowHeight))
        ))
    }

    // MARK: - Session layout (#1203 / #1224)

    /// Portrait keeps the timer above a bottom stack. A short, wide window
    /// (a rotated phone) puts the timer on the left and the controls on the right.
    @ViewBuilder
    private func sessionScreen(in geo: GeometryProxy) -> some View {
        let placement = SessionControlLayout.chromeLayout(
            width: Double(geo.size.width),
            height: Double(geo.size.height)
        )
        if !minimalView && placement == .sideBySide {
            landscapeScreen(in: geo)
        } else {
            portraitScreen(in: geo)
        }
    }

    @ViewBuilder
    private func portraitScreen(in geo: GeometryProxy) -> some View {
        if minimalView {
            timerColumn(width: geo.size.width, height: geo.size.height, sideBySide: false)
        } else {
            // The timer takes whatever the controls do not. The controls stay
            // their own height, so a wrapped grid cannot cover the countdown.
            VStack(spacing: 0) {
                timerOptions
                ScrollView {
                    timerColumn(width: geo.size.width, height: geo.size.height, sideBySide: false)
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(key: TimerContentHeightKey.self, value: proxy.size.height)
                            }
                        )
                }
                .onPreferenceChange(TimerContentHeightKey.self) { newValue in
                    guard newValue > 1, abs(newValue - timerContentHeight) > 0.5 else { return }
                    timerContentHeight = newValue
                }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .layoutPriority(1)
                .frame(minHeight: max(0, timerBand(windowHeight: geo.size.height) - optionsHeight))
                .accessibilityIdentifier("session.timerScrollArea")
                portraitChrome(in: geo)
            }
        }
    }

    private func landscapeScreen(in geo: GeometryProxy) -> some View {
        let column = CGFloat(SessionControlLayout.sideColumnWidth(windowWidth: Double(geo.size.width)))
        let timerWidth = max(0, geo.size.width - column)
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                timerOptions
                landscapeTimer(width: timerWidth, height: max(0, geo.size.height - optionsHeight))
            }
            .frame(width: timerWidth)
            sideChrome(height: geo.size.height)
                .frame(width: column)
        }
    }

    /// Centers the countdown in the left column and scrolls only if the
    /// optional components are taller than the window.
    private func landscapeTimer(width: CGFloat, height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                timerColumn(width: width, height: height, sideBySide: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: height)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
        .frame(width: width, height: height)
    }

    private func timerColumn(width: CGFloat, height: CGFloat, sideBySide: Bool) -> some View {
        let gridHeight = sideBySide ? min(height * 0.22, 88) : min(height * 0.2, 140)
        let compact = !minimalView && (height < 720 || sideBySide)
        return VStack(spacing: minimalView ? SPSpacing.s3 : SPSpacing.s1) {
            if minimalView {
                Spacer(minLength: 0)
            }

            // Timer display. #1190: in the full view with sand on, the carrier
            // scene shows the sit and the digits go transparent. The Text stays
            // in the tree so `session.timerLabel` and its "Time remaining"
            // label still answer VoiceOver and UI tests.
            ZStack {
                if sandShown {
                    if displayMode == .ambientFill {
                        AmbientFillView(elapsed: vm.elapsed, totalSeconds: Double(vm.totalSeconds))
                    } else {
                        SandCarrierView(elapsed: vm.elapsed, totalSeconds: Double(vm.totalSeconds), scene: sandScene)
                    }
                }
                if !minimalView && displayMode == .blocks {
                    Text("Session progress").font(SPFont.mono(14)).foregroundStyle(SPColor.fg2)
                }
                Text(vm.timeString)
                    .font(minimalView
                        ? SPFont.mono(min(width * 1.5 / CGFloat(String(vm.totalSeconds / 60).count + 3), height * 0.45), weight: .bold)
                        : (compact ? SPFont.mono(64, weight: .ultraLight) : SPFont.timerDisplay))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(
                        vm.isComplete ? SPColor.green : Color(SPColor.fg)
                    )
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .opacity(sandShown || (!minimalView && displayMode == .blocks) ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .frame(height: !minimalView && displayMode == .blocks ? 44 : nil)
            .accessibilityRepresentation {
                Text(vm.timeString)
                    .accessibilityIdentifier("session.timerLabel")
                    .accessibilityLabel("Time remaining \(vm.timeString)")
                    .accessibilityValue(sandShown ? (displayMode == .ambientFill ? "ambient" : "sand") : (!minimalView && displayMode == .blocks ? "blocks" : "digits"))
            }

            // #669: minimal view is the countdown alone — everything below
            // it is chrome and goes away until the user taps to come back.
            if minimalView {
                minimalViewHint
                Spacer(minLength: 0)
            } else {
                if displayMode == .carrier {
                    Button { choosingSandScene = true } label: {
                        HStack {
                            Text("Timer scene")
                            Spacer()
                            Text(sandScene == .toad ? "Toad and rocks" : "Sand carrier")
                        }
                        .font(SPFont.mono(13))
                        .foregroundStyle(SPColor.fg2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, SPSpacing.s3)
                    .accessibilityLabel("Timer scene")
                    .accessibilityValue(sandScene == .toad ? "Toad and rocks" : "Sand carrier")
                    .accessibilityIdentifier("session.sandScene")
                    .confirmationDialog("Timer scene", isPresented: $choosingSandScene, titleVisibility: .visible) {
                        Button("Sand carrier") { sandScene = .sand; TimerDisplayPrefs.setScene(.sand) }
                        Button("Toad and rocks") { sandScene = .toad; TimerDisplayPrefs.setScene(.toad) }
                        Button("Cancel", role: .cancel) {}
                    }
                }

                // #75: each optional component is dropped from the tree when hidden,
                // so the remaining ones reflow without empty gaps.

                if screenVisibility.showProgressBar {
                    progressBar
                }

                if screenVisibility.showBlockGrid {
                    BlockGridView(
                        blocks: vm.blocks,
                        elapsed: vm.elapsed,
                        totalSeconds: vm.totalSeconds,
                        availableHeight: gridHeight,
                        availableWidth: width - SPSpacing.s2 * 2,
                        compactSpacing: true
                    )
                    .padding(.horizontal, SPSpacing.s2)
                }

                if screenVisibility.showMindStateBar {
                    MindStateBarView(
                        elapsed: vm.elapsed,
                        totalSeconds: vm.totalSeconds,
                        mindStateLog: vm.mindStateLog,
                        currentMindState: vm.mindState
                    )
                }

                if screenVisibility.showStatusLabel {
                    Text(vm.statusLabel.uppercased())
                        .font(SPFont.mono(14))
                        .foregroundStyle(Color(SPColor.fg3))
                        .tracking(2)
                        .accessibilityIdentifier("session.statusLabel")
                }
            }
        }
        .padding(.top, SPSpacing.s1)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: minimalView ? height : nil, alignment: .top)
    }

    /// The portrait timer area keeps room for its whole content (#1255). At
    /// accessibility text sizes the content is taller than the window can spare,
    /// so the area keeps the fixed floor and scrolls (#1254) and the controls
    /// keep the rest of the window.
    private func timerBand(windowHeight: CGFloat) -> CGFloat {
        CGFloat(SessionControlLayout.reservedTimerBand(
            windowHeight: Double(windowHeight),
            contentHeight: dynamicTypeSize.isAccessibilitySize ? 0 : Double(timerContentHeight + optionsHeight)
        ))
    }

    private func portraitChrome(in geo: GeometryProxy) -> some View {
        let scrolls = SessionControlLayout.secondaryChromeScrolls(
            windowHeight: Double(geo.size.height),
            secondaryHeight: Double(secondaryChromeHeight),
            pinnedHeight: Double(pinnedChromeHeight),
            band: Double(timerBand(windowHeight: geo.size.height))
        )
        let secondaryViewport = max(
            0,
            geo.size.height - pinnedChromeHeight - timerBand(windowHeight: geo.size.height)
        )
        return VStack(spacing: 0) {
            if scrolls {
                ScrollView {
                    secondaryChrome
                }
                .frame(height: secondaryViewport)
                .accessibilityIdentifier("session.controlsScrollArea")
            } else {
                secondaryChrome
            }
            pinnedChrome
        }
        .frame(
            maxHeight: geo.size.height - timerBand(windowHeight: geo.size.height),
            alignment: .bottom
        )
        .overlay(alignment: .bottomLeading) {
            chromeMarker
        }
        .allowsHitTesting(!vm.showIntroOverlay)
        .animation(.easeInOut(duration: 0.3), value: vm.controlsVisible)
    }

    private func sideChrome(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                secondaryChrome
            }
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            pinnedChrome
            chromeMarker
        }
        .frame(maxWidth: .infinity, maxHeight: height, alignment: .top)
        .background(
            SPColor.bg.opacity(0.92)
                .background(.ultraThinMaterial)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(SPColor.border1)
                .frame(width: 1)
        }
        .allowsHitTesting(!vm.showIntroOverlay)
        .animation(.easeInOut(duration: 0.3), value: vm.controlsVisible)
    }

    /// Tracking bar and the control panel. Measured so the portrait timer
    /// leaves exactly this much room, and scrolled when that would swallow it.
    private var secondaryChrome: some View {
        VStack(spacing: 0) {
            if sessionInProgress {
                sessionTrackingInfoBar
            }
            controlPanel
                .opacity(secondaryChromeDimmed ? 0.32 : 1)
                .accessibilityValue(secondaryChromeDimmed ? "dimmed" : "visible")
            // #1290: clips never displace the timer, primary controls or holds.
            if let encouragement, encouragement.session == EncouragementAccess.shared.session?.id,
               encouragement.generation == appVM.authGeneration, sessionTimerRunning,
               !vm.showGuidedExercise, !vm.showPostDistractionCapture, !vm.showIntroOverlay {
                EncouragementView(appVM: appVM, sessionClips: encouragement.clips)
            }
            if pinnedChromeScrolls {
                pinnedChromeContent
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: SecondaryChromeHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(SecondaryChromeHeightKey.self) { newValue in
            guard newValue > 1, abs(newValue - secondaryChromeHeight) > 0.5 else { return }
            secondaryChromeHeight = newValue
        }
    }

    @ViewBuilder
    private var pinnedChrome: some View {
        // A VStack, not a Group: with nothing to show (the cluster hidden by
        // preference, or no sit in progress) a Group resolves to no views, the
        // measuring background below never attaches, and `pinnedChromeHeight`
        // keeps its estimate or its last value. An empty VStack measures 0.
        VStack(spacing: 0) {
            if !pinnedChromeScrolls {
                pinnedChromeContent
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: PinnedChromeHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(PinnedChromeHeightKey.self) { newValue in
            guard newValue >= 0, abs(newValue - pinnedChromeHeight) > 0.5 else { return }
            pinnedChromeHeight = newValue
        }
    }

    /// #1254: the hold row and the unlock explainer are stacked, large text at
    /// accessibility sizes. Pinned they would take half the screen and leave the
    /// session controls no room to scroll, so they join the scrolling controls.
    private var pinnedChromeScrolls: Bool {
        dynamicTypeSize.isAccessibilitySize && sessionInProgress
    }

    @ViewBuilder
    private var pinnedChromeContent: some View {
        if sessionInProgress {
            // #526: show hold cluster only when unlocked and not hidden by the user.
            if appVM.trackingControlPrefsManager.showDistractionHyperfocusCluster {
                thumbReachHoldControls
            } else if !appVM.trackingControlPrefsManager.trackingControlsUnlocked {
                trackingUnlockExplainer
            }
        }
    }

    private var chromeMarker: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("session.secondaryChromeMarker")
            .accessibilityValue(secondaryChromeDimmed ? "dimmed" : "visible")
    }

    // MARK: - Minimal View (#669)

    /// Identity for the minimal-view hint task. Re-runs on every entry *and* once the
    /// intro overlay clears, so a sit restored straight into minimal view from the
    /// persisted preference still gets its "how to come back" hint — the overlay is
    /// up when the view first appears, and the hint would otherwise never flash.
    /// #1176: every input whose change should re-assert keep-awake, observed
    /// through a single `onChange` in `body`.
    private struct KeepAwakeTrigger: Equatable {
        let settingEnabled: Bool
        let cueMode: CueMode
        let guidedExercise: Bool
        let postDistractionCapture: Bool
    }

    private var keepAwakeTrigger: KeepAwakeTrigger {
        KeepAwakeTrigger(
            settingEnabled: appVM.keepScreenAwakeDuringSession,
            cueMode: CueModeLogic.mode(of: vm.soundPrefs),
            guidedExercise: vm.showGuidedExercise,
            postDistractionCapture: vm.showPostDistractionCapture
        )
    }

    private struct MinimalHintTrigger: Equatable {
        let token: Int
        let introVisible: Bool
    }

    /// Screen-wide tap/long-press only apply while a sit is running with no overlay on top.
    private var minimalGesturesEnabled: Bool {
        sessionInProgress
            && !vm.showPostDistractionCapture
            && !vm.showGuidedExercise
            && !vm.showIntroOverlay
    }

    /// Enters or leaves minimal view and persists the choice for the next sit.
    private func setMinimalView(_ enabled: Bool) {
        guard minimalView != enabled else { return }
        if enabled {
            // The hold targets are about to be removed from the hierarchy, so their
            // `DragGesture.onEnded` would never fire for a hold that is active right
            // now (two-finger: hold with one thumb, tap the toggle with the other) —
            // the sit would stay stuck in `thinking`/`hyperfocus` and skew
            // `clearPercent`. Both calls are guarded no-ops when nothing is held.
            // Mirrors web's `enterMinimalView`, which finalizes the same way.
            vm.endDistraction()
            vm.endHyperfocus()
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            minimalView = enabled
        }
        MinimalSessionViewPrefs.setMinimalSessionViewEnabled(enabled)
        if enabled {
            // Re-flash the "how to get back" hint on every entry.
            minimalHintVisible = false
            minimalHintToken += 1
        } else {
            minimalHintVisible = false
            vm.userInteracted()
        }
    }

    /// Fades out after a few seconds so the minimal screen really is just the timer.
    private var minimalViewHint: some View {
        Text("Tap anywhere to bring the session back · press and hold to capture a note")
            .font(SPFont.mono(11))
            .foregroundStyle(Color(SPColor.fg4))
            .multilineTextAlignment(.center)
            .padding(.horizontal, SPSpacing.s4)
            .opacity(minimalHintVisible ? 1 : 0)
            .accessibilityIdentifier("session.minimalViewHint")
            .accessibilityHidden(!minimalHintVisible)
    }

    /// Comma-separated names of the optional components currently shown (#1215), or
    /// "none". Accessibility value of `session.screenComponentsMarker`.
    private var screenComponentsSummary: String {
        let visibility = screenVisibility
        let shown = [
            visibility.showBlockGrid ? "blockGrid" : nil,
            visibility.showProgressBar ? "progressBar" : nil,
            visibility.showMindStateBar ? "mindStateBar" : nil,
            visibility.showStatusLabel ? "statusLabel" : nil
        ].compactMap { $0 }
        return shown.isEmpty ? "none" : shown.joined(separator: ",")
    }

    private var secondaryChromeDimmed: Bool {
        vm.isActive && !vm.controlsVisible
    }

    /// Status + capture action above the thumb zone; hold controls live in `thumbReachHoldControls`.
    private var sessionTrackingInfoBar: some View {
        VStack(spacing: SPSpacing.s2) {
            HStack(spacing: SPSpacing.s2) {
                Circle()
                    .fill(
                        vm.mindState == "clear"
                            ? SPColor.green
                            : vm.mindState == "hyperfocus"
                                ? Color(red: 0.38, green: 0.65, blue: 0.98)
                                : SPColor.amber
                    )
                    .frame(width: 10, height: 10)
                    .shadow(
                        color: vm.mindState == "clear"
                            ? .clear
                            : vm.mindState == "hyperfocus"
                                ? Color.blue.opacity(0.45)
                                : SPColor.amber.opacity(0.45),
                        radius: vm.mindState == "clear" ? 0 : 6
                    )

                Text(vm.mindState == "thinking" ? "Distracted" : vm.mindState == "hyperfocus" ? "Hyperfocus" : "Aware")
                    .font(SPFont.mono(11, weight: .medium))
                    .foregroundStyle(Color(SPColor.fg3))
                    .tracking(1)

                Spacer(minLength: 0)

                if vm.distractionSegmentCount > 0 {
                    Text("\(vm.distractionSegmentCount) light")
                        .font(SPFont.mono(10, weight: .medium))
                        .foregroundStyle(SPColor.amberText)
                }

                if !vm.capturedThoughts.isEmpty {
                    Text("\(vm.capturedThoughts.count) captured")
                        .font(SPFont.mono(10, weight: .medium))
                        .foregroundStyle(SPColor.amberText)
                }
            }
            .padding(.horizontal, SPSpacing.s3)

            if showsLiveGazeIndicator {
                HStack(spacing: SPSpacing.s2) {
                    Circle()
                        .fill(
                            attentionManager.currentAttentionState == "attentive"
                                ? SPColor.green
                                : SPColor.amber
                        )
                        .frame(width: 8, height: 8)

                    Text(
                        attentionManager.currentAttentionState == "attentive"
                            ? "Gaze on screen"
                            : "Gaze away"
                    )
                    .font(SPFont.mono(10, weight: .medium))
                    .foregroundStyle(Color(SPColor.fg3))
                    .tracking(1)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SPSpacing.s3)
                .accessibilityIdentifier("session.gazeIndicator")
                .accessibilityValue(attentionManager.currentAttentionState)
            }

            if captureLivesInInfoBar {
                captureCluster
                    .opacity(vm.isActive && !vm.controlsVisible ? 0.48 : 0.88)
                    .animation(.easeInOut(duration: 0.3), value: vm.controlsVisible)
                    .padding(.horizontal, CGFloat(SessionControlLayout.infoBarPadding))
            }
        }
        .padding(.top, SPSpacing.s2)
        .padding(.bottom, SPSpacing.s1)
        .background(
            SPColor.bg.opacity(0.92)
                .background(.ultraThinMaterial)
        )
    }

    /// Primary hold targets pinned to the lower third + home-indicator safe area.
    private var thumbReachHoldControls: some View {
        // #1254: side by side the two labels would split mid-word at
        // accessibility sizes, so they stack. AnyLayout keeps both views' identity.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: SPSpacing.s2))
            : AnyLayout(HStackLayout(spacing: SPSpacing.s2))
        return layout {
            Text("\(vm.mindState == "thinking" ? "Release" : "Hold") — light distraction")
                .font(SPFont.serifItalic(15))
                .foregroundStyle(Color(SPColor.fg))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .spCapsuleButtonStyle(
                    vm.mindState == "thinking" ? .amber : .green,
                    size: .fullWidth,
                    tall: true,
                    minHeight: Self.thumbReachHoldMinHeight,
                    horizontalPadding: SPSpacing.s3
                )
                .foregroundStyle(Color(SPColor.fg))
                .opacity(vm.isActive ? 1 : 0.45)
                .accessibilityValue(vm.mindState == "thinking" ? "active" : "inactive")
                .accessibilityLabel("Hold for light distraction. Release when aware again.")
                .accessibilityIdentifier("session.lightDistractionHoldButton")
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if vm.isActive { vm.beginDistraction() }
                        }
                        .onEnded { _ in
                            vm.endDistraction()
                        }
                )

            Text("\(vm.mindState == "hyperfocus" ? "Release" : "Hold") — hyperfocus")
                .font(SPFont.serifItalic(15))
                .foregroundStyle(Color(SPColor.fg))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SPSpacing.s3)
                .frame(maxWidth: .infinity, minHeight: Self.thumbReachHoldMinHeight)
                .background(
                    vm.mindState == "hyperfocus"
                        ? Color(red: 0.15, green: 0.22, blue: 0.38).opacity(0.55)
                        : SPColor.surface2
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(
                        vm.mindState == "hyperfocus"
                            ? Color.blue.opacity(0.45)
                            : SPColor.border2
                    )
                )
                .opacity(vm.isActive ? 1 : 0.45)
                .accessibilityValue(vm.mindState == "hyperfocus" ? "active" : "inactive")
                .accessibilityLabel("Hold for hyperfocus. Release to return to aware.")
                .accessibilityIdentifier("session.hyperfocusHoldButton")
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if vm.isActive { vm.beginHyperfocus() }
                        }
                        .onEnded { _ in
                            vm.endHyperfocus()
                        }
                )
        }
        .padding(.horizontal, SPSpacing.s2)
        .padding(.top, SPSpacing.s2)
        .padding(.bottom, SPSpacing.s2)
        .safeAreaPadding(.bottom, SPSpacing.s1)
        .background(
            SPColor.bg.opacity(0.95)
                .background(.ultraThinMaterial)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Pre-unlock Explainer (#526)

    /// Shown in place of `thumbReachHoldControls` until the user completes a qualifying
    /// 5+ minute sit. Mirrors web's copy and placement in `SessionView.tsx`.
    private var trackingUnlockExplainer: some View {
        Text("Distraction and hyperfocus tracking unlock after you complete one sit of five minutes or longer.")
            .font(SPFont.mono(11))
            .foregroundStyle(Color(SPColor.fg4))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SPSpacing.s4)
            .padding(.vertical, SPSpacing.s3)
            .frame(maxWidth: .infinity)
            .background(
                SPColor.bg.opacity(0.95)
                    .background(.ultraThinMaterial)
                    .ignoresSafeArea(edges: .bottom)
            )
            .accessibilityIdentifier("session.trackingUnlockExplainer")
    }

    // MARK: - Control Panel

    private var controlPanel: some View {
        sessionActions
            .padding(.horizontal, CGFloat(SessionControlLayout.panelPadding))
            .padding(.top, SPSpacing.s1)
            .padding(.bottom, SPSpacing.s2)
            .background(
                SPColor.bg.opacity(0.9)
                    .background(.ultraThinMaterial)
            )
    }

    private var cueModePicker: some View {
        Picker("Cue", selection: Binding(
            get: { CueModeLogic.mode(of: vm.soundPrefs) },
            set: { vm.setCueMode($0) }
        )) {
            Text("Tick").tag(CueMode.tick)
            Text("Haptic").tag(CueMode.haptic)
            Text("Voice").tag(CueMode.voice)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
        .accessibilityIdentifier("session.cueMode")
    }

    private var hapticIntervalPicker: some View {
        Picker("Haptic interval", selection: Binding(
            get: { vm.soundPrefs.hapticInterval },
            set: { vm.setHapticInterval($0) }
        )) {
            Text("Every minute").tag(HapticCueLogic.Interval.minute)
            Text("Every 10 sec").tag(HapticCueLogic.Interval.tenSeconds)
            Text("Every second").tag(HapticCueLogic.Interval.everySecond)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 360)
        .accessibilityIdentifier("session.hapticInterval")
    }

    /// #1176 (owner decision): haptic mode rings no minute bell, so the bell
    /// switch reads as not applicable there. The stored switch is untouched,
    /// and the pill comes back as it was in tick or voice mode.
    private var chimeToggle: some View {
        let applies = CueModeLogic.minuteChimeApplies(to: vm.soundPrefs)
        return soundToggle(
            "chime",
            isOn: applies && vm.soundPrefs.chime,
            isApplicable: applies
        ) { vm.toggleSound(\.chime) }
    }

    @ViewBuilder
    private var endToggle: some View {
        if CueModeLogic.sessionSoundsApply(to: vm.soundPrefs) {
            soundToggle("end", isOn: vm.soundPrefs.completion) { vm.toggleSound(\.completion) }
        } else {
            Text("Ends with vibration only")
                .font(SPFont.mono(11))
                .foregroundStyle(Color(SPColor.fg2))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("session.endVibration")
        }
    }

    /// #668: a real pill button rather than a bare word.
    ///
    /// On/off is carried by three redundant channels — fill, border, and the
    /// icon — so the state reads at a glance instead of resting on a shift
    /// between two muted greys. `SoundToggleAppearance` owns those rules and web
    /// reads the same ones, so the two clients stay in step. The pill itself is
    /// 44pt tall, so the visible control *is* the tap target.
    ///
    /// `cue` picks the glyph family and the accessible wording: the haptics pill
    /// must not draw a speaker or be announced as a sound (#712).
    private func soundToggle(
        _ label: String,
        isOn: Bool,
        cue: SoundToggleAppearance.Cue = .audio,
        isApplicable: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        let appearance = SoundToggleAppearance.appearance(isOn: isOn, cue: cue)

        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: appearance.systemImageName)
                    .font(.system(size: DynamicTypeScaleStore.shared.scaledPointSize(12)))
                Text(label)
                    .font(SPFont.mono(11))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isOn ? Color(SPColor.fg2) : Color(SPColor.fg4))
            .padding(.horizontal, SPSpacing.s2)
            .frame(minHeight: Self.minTapTarget)
            .background(appearance.isFilled ? SPColor.surface3 : Color.clear)
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(
                    appearance.hasProminentBorder ? SPColor.border2 : SPColor.border1
                )
            )
            .contentShape(Capsule())
        }
        .animation(.easeInOut(duration: 0.2), value: isOn)
        .disabled(!isApplicable)
        .opacity(isApplicable ? 1 : 0.45)
        .accessibilityIdentifier(SoundToggleAppearance.accessibilityIdentifier(label: label))
        // VoiceOver reads "tick sound, on, button" — the state is announced, not
        // left to the colour of the pill. The haptics pill reads "haptics
        // feedback, on, button" instead, since it makes no sound.
        .accessibilityLabel(Text(SoundToggleAppearance.accessibilityLabel(label: label, cue: cue)))
        .accessibilityValue(Text(
            isApplicable
                ? SoundToggleAppearance.accessibilityValue(isOn: isOn)
                : "not used in haptic mode"
        ))
    }

    // MARK: - Session controls (#1203)

    /// The capture pill lives in the tracking bar during a sit, and in the
    /// control panel otherwise. Never both — the identifier must stay unique.
    private var captureLivesInInfoBar: Bool {
        sessionInProgress
            && !vm.showPostDistractionCapture
            && !vm.showGuidedExercise
            && (vm.isActive || vm.isPaused)
    }

    /// One line when the labels fit at their ideal width. Otherwise the guided
    /// pill wraps above the capture pill, which keeps the two icon buttons.
    private var captureCluster: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CGFloat(SessionControlLayout.infoBarGap)) {
                if vm.isActive {
                    guidedExerciseButton(fillsWidth: false)
                }
                captureThoughtButton(fillsWidth: false)
                captureHelperButton
                minimalViewButton
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: CGFloat(SessionControlLayout.infoBarGap)) {
                if vm.isActive {
                    guidedExerciseButton(fillsWidth: true)
                }
                HStack(spacing: CGFloat(SessionControlLayout.infoBarGap)) {
                    captureThoughtButton(fillsWidth: true)
                    captureHelperButton
                    minimalViewButton
                }
            }

            // #1254: at accessibility sizes the capture label cannot share a
            // line with the icon buttons without splitting a word, so each
            // pill gets the full width and the icons sit below.
            VStack(spacing: CGFloat(SessionControlLayout.infoBarGap)) {
                if vm.isActive {
                    guidedExerciseButton(fillsWidth: true)
                }
                captureThoughtButton(fillsWidth: true)
                HStack(spacing: CGFloat(SessionControlLayout.infoBarGap)) {
                    captureHelperButton
                    minimalViewButton
                }
            }
        }
    }

    private var sessionActions: some View {
        VStack(spacing: SPSpacing.s1) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CGFloat(SessionControlLayout.buttonGap)) {
                    pauseResumeButton(fillsWidth: false)
                    endEarlyButton(fillsWidth: false)
                    extendButton(seconds: 60, title: SessionControlLayout.extendOneLabel, fillsWidth: false)
                    extendButton(seconds: 300, title: SessionControlLayout.extendFiveLabel, fillsWidth: false)
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(spacing: SPSpacing.s1) {
                    HStack(spacing: CGFloat(SessionControlLayout.buttonGap)) {
                        pauseResumeButton(fillsWidth: true)
                        endEarlyButton(fillsWidth: true)
                    }
                    HStack(spacing: CGFloat(SessionControlLayout.buttonGap)) {
                        extendButton(seconds: 60, title: SessionControlLayout.extendOneLabel, fillsWidth: true)
                        extendButton(seconds: 300, title: SessionControlLayout.extendFiveLabel, fillsWidth: true)
                    }
                }

                // #1254: one column once a 2x2 cell is too narrow for its label.
                VStack(spacing: SPSpacing.s1) {
                    pauseResumeButton(fillsWidth: true)
                    endEarlyButton(fillsWidth: true)
                    extendButton(seconds: 60, title: SessionControlLayout.extendOneLabel, fillsWidth: true)
                    extendButton(seconds: 300, title: SessionControlLayout.extendFiveLabel, fillsWidth: true)
                }
            }

            if !captureLivesInInfoBar {
                captureThoughtButton(fillsWidth: true)
                    .disabled(!vm.isActive)
                    .opacity(vm.isActive ? 1 : 0.45)
            }

            abandonButton
        }
    }

    private func pauseResumeButton(fillsWidth: Bool) -> some View {
        Button {
            if vm.isPaused {
                vm.resume()
            } else {
                vm.pause()
            }
        } label: {
            controlLabel(
                vm.isPaused ? SessionControlLayout.resumeLabel : SessionControlLayout.pauseLabel,
                color: .neutral,
                fillsWidth: fillsWidth
            )
        }
        .accessibilityIdentifier("session.pauseResumeButton")
        // #848: an ended sit stays on screen while it saves; neither Pause nor Resume applies.
        .disabled(vm.isComplete || vm.isAbandoned)
    }

    private func endEarlyButton(fillsWidth: Bool) -> some View {
        Button {
            _ = vm.endEarly()
        } label: {
            controlLabel(SessionControlLayout.endEarlyLabel, color: .neutral, fillsWidth: fillsWidth)
        }
        .accessibilityIdentifier("session.endEarlyButton")
        // #987: once the sit has ended, End Early and Abandon stay off while it saves, as on web.
        .disabled(!vm.canEndSession)
    }

    private func extendButton(seconds: Int, title: String, fillsWidth: Bool) -> some View {
        Button {
            vm.extendBonus(seconds: seconds)
        } label: {
            controlLabel(title, color: .neutral, fillsWidth: fillsWidth)
                .foregroundStyle(Color(SPColor.fg2))
        }
        .disabled(vm.showPostDistractionCapture || vm.showGuidedExercise || vm.isComplete || vm.isAbandoned || !vm.isActive)
        .opacity(vm.showPostDistractionCapture || vm.showGuidedExercise || vm.isComplete || vm.isAbandoned || !vm.isActive ? 0.45 : 1)
        .accessibilityIdentifier(seconds == 60 ? "session.extendOneMinuteButton" : "session.extendFiveMinuteButton")
    }

    private var abandonButton: some View {
        Button {
            // #987: an Abandon after the sit ended leaves the completion screen to open in place.
            guard vm.abandon() else { return }
            Task { await appVM.returnHome() }
        } label: {
            controlLabel(SessionControlLayout.abandonLabel, color: .danger, fillsWidth: true)
        }
        .accessibilityIdentifier("session.abandonButton")
        .disabled(!vm.canEndSession)
    }

    private func guidedExerciseButton(fillsWidth: Bool) -> some View {
        Button {
            vm.openGuidedExercise()
        } label: {
            controlLabel(SessionControlLayout.guidedLabel, color: .green, fillsWidth: fillsWidth)
        }
        .accessibilityIdentifier("session.guidedExerciseButton")
    }

    private func captureThoughtButton(fillsWidth: Bool) -> some View {
        Button {
            vm.openThoughtCapture()
        } label: {
            controlLabel(SessionControlLayout.captureLabel, color: .amber, fillsWidth: fillsWidth)
        }
        .accessibilityIdentifier("session.captureButton")
    }

    private var captureHelperButton: some View {
        Button {
            showCaptureHelper = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: DynamicTypeScaleStore.shared.scaledPointSize(16), weight: .medium))
                .foregroundStyle(Color(SPColor.fg4))
                .frame(
                    minWidth: CGFloat(SessionControlLayout.minimumTapTarget),
                    minHeight: CGFloat(SessionControlLayout.minimumTapTarget)
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Capture intrusive thought help")
        .accessibilityIdentifier("session.captureHelperButton")
        .popover(isPresented: $showCaptureHelper, arrowEdge: .bottom) {
            Text("Tap to save a note about what you were thinking. Hold buttons only log awareness segments — they do not save notes.")
                .font(SPFont.serif(14, weight: .light))
                .foregroundStyle(Color(SPColor.fg2))
                .padding(SPSpacing.s3)
                .frame(maxWidth: 280)
                .presentationCompactAdaptation(.popover)
        }
    }

    /// #669: collapse to the countdown alone. Kept as an icon so it stays an
    /// affordance rather than becoming more chrome.
    private var minimalViewButton: some View {
        Button {
            setMinimalView(true)
        } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: DynamicTypeScaleStore.shared.scaledPointSize(16), weight: .medium))
                .foregroundStyle(Color(SPColor.fg3))
                .frame(
                    minWidth: CGFloat(SessionControlLayout.minimumTapTarget),
                    minHeight: CGFloat(SessionControlLayout.minimumTapTarget)
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Show only the timer")
        .accessibilityIdentifier("session.minimalViewToggle")
    }

    private func controlLabel(
        _ title: String,
        color: SPCapsuleButtonColor,
        fillsWidth: Bool
    ) -> some View {
        Text(title)
            .font(SPFont.mono(12, weight: .medium))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .spCapsuleButtonStyle(
                color,
                size: fillsWidth ? .fullWidth : .compact,
                minHeight: CGFloat(SessionControlLayout.minimumTapTarget),
                horizontalPadding: CGFloat(SessionControlLayout.labelPadding)
            )
    }
}

private struct SecondaryChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct TimerContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct PinnedChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ThoughtCaptureCardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
