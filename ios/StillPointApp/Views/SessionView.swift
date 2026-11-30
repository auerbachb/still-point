import SwiftUI
import StillPointShared
import UIKit

struct SessionView: View {
    /// Space reserved when tracking info, secondary controls, and thumb-reach holds are visible.
    private static let bottomOverlayReserveWithControls: CGFloat = 300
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
    @State private var sandAnimation: Bool
    /// #75: which optional components render. Minimal view overrides the saved toggles.
    private var screenVisibility: SessionScreenPrefs {
        vm.sessionScreenPrefs.resolved(minimal: minimalView)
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
        self._sandAnimation = State(initialValue: TimerDisplayPrefs.isSandAnimationEnabled)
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
                let contentHeight = max(0, geo.size.height - bottomOverlayReserve)

                VStack(spacing: 0) {
                    // Main content — fits in viewport above controls
                    VStack(spacing: SPSpacing.s3) {
                        if minimalView {
                            Spacer(minLength: 0)
                        }

                        // Timer display. #1190: in the full view with sand on, the carrier
                        // scene shows the sit and the digits go transparent. The Text stays
                        // in the tree so `session.timerLabel` and its "Time remaining"
                        // label still answer VoiceOver and UI tests.
                        ZStack {
                            if sandShown {
                                SandCarrierView(elapsed: vm.elapsed, totalSeconds: Double(vm.totalSeconds))
                            }
                            Text(vm.timeString)
                                .font(minimalView
                                    ? SPFont.mono(min(geo.size.width * 1.5 / CGFloat(String(vm.totalSeconds / 60).count + 3), contentHeight * 0.45), weight: .bold)
                                    : SPFont.timerDisplay)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .foregroundStyle(
                                    vm.isComplete ? SPColor.green : Color(SPColor.fg)
                                )
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .opacity(sandShown ? 0 : 1)
                                .accessibilityIdentifier("session.timerLabel")
                                .accessibilityLabel("Time remaining \(vm.timeString)")
                                // Visibility state for UI tests: "sand" hides the digits.
                                .accessibilityValue(sandShown ? "sand" : "digits")
                        }

                        // #669: minimal view is the countdown alone — everything below
                        // it is chrome and goes away until the user taps to come back.
                        if minimalView {
                            minimalViewHint
                            Spacer(minLength: 0)
                        } else {
                            sandToggleButton

                            // #75: each optional component is dropped from the tree when hidden,
                            // so the remaining ones reflow without empty gaps.

                            // 60-second progress bar
                            if screenVisibility.showProgressBar {
                                progressBar
                            }

                            // Block grid — dynamic sizing to fill available space
                            if screenVisibility.showBlockGrid {
                                BlockGridView(
                                    blocks: vm.blocks,
                                    elapsed: vm.elapsed,
                                    totalSeconds: vm.totalSeconds,
                                    availableHeight: contentHeight * 0.4,
                                    availableWidth: geo.size.width - SPSpacing.s2 * 2
                                )
                                .padding(.horizontal, SPSpacing.s2)
                            }

                            // Mind state bar
                            if screenVisibility.showMindStateBar {
                                MindStateBarView(
                                    elapsed: vm.elapsed,
                                    totalSeconds: vm.totalSeconds,
                                    mindStateLog: vm.mindStateLog,
                                    currentMindState: vm.mindState
                                )
                            }

                            // Status label
                            if screenVisibility.showStatusLabel {
                                Text(vm.statusLabel.uppercased())
                                    .font(SPFont.mono(14))
                                    .foregroundStyle(Color(SPColor.fg3))
                                    .tracking(2)
                                    .accessibilityIdentifier("session.statusLabel")
                            }
                        }
                    }
                    .frame(height: contentHeight)
                    .padding(.top, SPSpacing.s1)
                }
            }

            // Bottom chrome: secondary controls above; primary hold targets pinned to thumb-reach zone.
            // #669: all of it is hidden in minimal view.
            if !minimalView {
                VStack(spacing: 0) {
                    Spacer()
                    if sessionInProgress {
                        sessionTrackingInfoBar
                    }
                    controlPanel
                        .opacity(secondaryChromeDimmed ? 0.32 : 1)
                        .accessibilityValue(secondaryChromeDimmed ? "dimmed" : "visible")
                    if sessionInProgress {
                        // #526: show hold cluster only when unlocked and not hidden by the user.
                        if appVM.trackingControlPrefsManager.showDistractionHyperfocusCluster {
                            thumbReachHoldControls
                        } else if !appVM.trackingControlPrefsManager.trackingControlsUnlocked {
                            trackingUnlockExplainer
                        }
                        // else: unlocked but hidden by user preference — show nothing.
                    }
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("session.secondaryChromeMarker")
                        .accessibilityValue(secondaryChromeDimmed ? "dimmed" : "visible")
                }
                .allowsHitTesting(!vm.showIntroOverlay)
                .animation(.easeInOut(duration: 0.3), value: vm.controlsVisible)
            }

            // Thought capture after releasing a distraction hold
            if vm.showPostDistractionCapture {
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
                    .padding(.horizontal, SPSpacing.s4)
                    .padding(.bottom, thoughtCaptureBottomPadding)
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
        sandAnimation && !minimalView
    }

    /// Labeled switch between the sand carrier and the digits. Writes the preference, so
    /// the choice carries into the next sit. 44 pt target, outside the hold-gesture area.
    private var sandToggleButton: some View {
        Button {
            sandAnimation.toggle()
            TimerDisplayPrefs.setSandAnimationEnabled(sandAnimation)
        } label: {
            Text(sandAnimation ? "Show digits" : "Show sand timer")
                .font(SPFont.mono(13))
                .foregroundStyle(Color(SPColor.fg2))
                .frame(minHeight: 44)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("session.sandToggle")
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

    private var bottomOverlayReserve: CGFloat {
        // #669: minimal view has no bottom chrome, so the timer gets the whole screen.
        minimalView ? 0 : Self.bottomOverlayReserveWithControls
    }

    private var thoughtCaptureBottomPadding: CGFloat {
        // Keep capture card stable while typing even if controls auto-hide.
        if minimalView {
            return Self.minimalViewCaptureBottomPadding
        }
        if vm.showPostDistractionCapture {
            return Self.bottomOverlayReserveWithControls + SPSpacing.s2
        }
        return bottomOverlayReserve + SPSpacing.s2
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

            if !vm.showPostDistractionCapture, !vm.showGuidedExercise, vm.isActive || vm.isPaused {
                HStack(spacing: SPSpacing.s1) {
                    if vm.isActive {
                        Button {
                            vm.openGuidedExercise()
                        } label: {
                            Text("Guided exercise")
                                .font(SPFont.mono(12, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .spCapsuleButtonStyle(.green, size: .fullWidth, minHeight: 44)
                        }
                        .accessibilityIdentifier("session.guidedExerciseButton")
                    }

                    Button {
                        vm.openThoughtCapture()
                    } label: {
                        Text("Capture intrusive thought")
                            .font(SPFont.mono(12, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .spCapsuleButtonStyle(.amber, size: .fullWidth, minHeight: 44)
                    }
                    .accessibilityIdentifier("session.captureButton")

                    Button {
                        showCaptureHelper = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color(SPColor.fg4))
                            .frame(width: Self.minTapTarget, height: Self.minTapTarget)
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

                    // #669: collapse to the countdown alone. Kept as an icon so it
                    // stays an affordance rather than becoming more chrome.
                    Button {
                        setMinimalView(true)
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color(SPColor.fg3))
                            .frame(width: Self.minTapTarget, height: Self.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Show only the timer")
                    .accessibilityIdentifier("session.minimalViewToggle")
                }
                .opacity(vm.isActive && !vm.controlsVisible ? 0.48 : 0.88)
                .animation(.easeInOut(duration: 0.3), value: vm.controlsVisible)
                .padding(.horizontal, SPSpacing.s3)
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
        HStack(spacing: SPSpacing.s2) {
            Text("\(vm.mindState == "thinking" ? "Release" : "Hold") — light distraction")
                .font(SPFont.serifItalic(15))
                .foregroundStyle(Color(SPColor.fg))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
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
                .lineLimit(1)
                .minimumScaleFactor(0.75)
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
        VStack(spacing: SPSpacing.s3) {
            // Action buttons
            HStack(spacing: SPSpacing.s3) {
                // Pause / Resume
                Button {
                    if vm.isPaused {
                        vm.resume()
                    } else {
                        vm.pause()
                    }
                } label: {
                    Text(vm.isPaused ? "Resume" : "Pause")
                        .font(SPFont.mono(12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .spCapsuleButtonStyle(.neutral, size: .compact)
                }
                .accessibilityIdentifier("session.pauseResumeButton")
                // #848: an ended sit stays on screen while it saves; neither Pause nor Resume applies.
                .disabled(vm.isComplete || vm.isAbandoned)

                // End Early — sets isComplete, onChange handles save + navigation
                Button {
                    _ = vm.endEarly()
                } label: {
                    Text("End Early")
                        .font(SPFont.mono(12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .spCapsuleButtonStyle(.neutral, size: .compact)
                }
                .accessibilityIdentifier("session.endEarlyButton")
                // #987: once the sit has ended, End Early and Abandon stay off while it saves, as on web.
                .disabled(!vm.canEndSession)

                if !(sessionInProgress && !vm.showPostDistractionCapture && !vm.showGuidedExercise && (vm.isActive || vm.isPaused)) {
                    Button {
                        vm.openThoughtCapture()
                    } label: {
                        Text("Capture intrusive thought")
                            .font(SPFont.mono(12, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .spCapsuleButtonStyle(.amber, size: .compact)
                    }
                    .accessibilityIdentifier("session.captureButton")
                    .disabled(!vm.isActive)
                    .opacity(vm.isActive ? 1 : 0.45)
                }

                Button {
                    vm.extendBonus(seconds: 60)
                } label: {
                    Text("+1 min")
                        .font(SPFont.mono(12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .spCapsuleButtonStyle(.neutral, size: .compact)
                        .foregroundStyle(Color(SPColor.fg2))
                }
                .disabled(vm.showPostDistractionCapture || vm.showGuidedExercise || vm.isComplete || vm.isAbandoned || !vm.isActive)
                .opacity(vm.showPostDistractionCapture || vm.showGuidedExercise || vm.isComplete || vm.isAbandoned || !vm.isActive ? 0.45 : 1)
                .accessibilityIdentifier("session.extendOneMinuteButton")

                Button {
                    vm.extendBonus(seconds: 300)
                } label: {
                    Text("+5 min")
                        .font(SPFont.mono(12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .spCapsuleButtonStyle(.neutral, size: .compact)
                        .foregroundStyle(Color(SPColor.fg2))
                }
                .disabled(vm.showPostDistractionCapture || vm.showGuidedExercise || vm.isComplete || vm.isAbandoned || !vm.isActive)
                .opacity(vm.showPostDistractionCapture || vm.showGuidedExercise || vm.isComplete || vm.isAbandoned || !vm.isActive ? 0.45 : 1)
                .accessibilityIdentifier("session.extendFiveMinuteButton")

                // Abandon
                Button {
                    // #987: an Abandon after the sit ended leaves the completion screen to open in place.
                    guard vm.abandon() else { return }
                    Task { await appVM.returnHome() }
                } label: {
                    Text("Abandon")
                        .font(SPFont.mono(12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .spCapsuleButtonStyle(.danger, size: .compact)
                }
                .accessibilityIdentifier("session.abandonButton")
                .disabled(!vm.canEndSession)
            }

            // One cue at a time. Chime and the end bell stay their own switches.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SPSpacing.s2) {
                    cueModePicker
                    chimeToggle
                    endToggle
                }
                VStack(spacing: SPSpacing.s1) {
                    cueModePicker
                    HStack(spacing: SPSpacing.s1) {
                        chimeToggle
                        endToggle
                    }
                }
            }
            if vm.soundPrefs.haptics {
                hapticIntervalPicker
            }
        }
        .padding(.horizontal, SPSpacing.s4)
        .padding(.top, SPSpacing.s3)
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

    private var endToggle: some View {
        soundToggle("end", isOn: vm.soundPrefs.completion) { vm.toggleSound(\.completion) }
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
                    .font(.system(size: 12))
                Text(label)
                    .font(SPFont.mono(11))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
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
}
