import SwiftUI
import StillPointShared
import UIKit

struct NotificationsSettingsView: View {
    @Bindable var notificationPrefs: NotificationPreferencesViewModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SPSpacing.s2) {
                sectionHeader("Push on this device")
                pushToggle

                Group {
                    sectionHeader("Daily practice reminder")
                    dailyReminderSection

                    sectionHeader("Quiet hours")
                    quietHoursSection
                }
                .disabled(!notificationPrefs.pushEnabled || notificationPrefs.isSaving)

                sectionHeader("Missed-sit phone call")
                missedSitCallSection
                    .disabled(notificationPrefs.isSaving)

                Group {
                    sectionHeader("Miss a day")
                    missADayToggle

                    sectionHeader("Reflect on a missed day")
                    failureReasonReminderToggle

                    sectionHeader("Friend activity")
                    friendRequestToggle

                    sectionHeader("During sessions")
                    suppressDuringSessionToggle
                }
                .disabled(!notificationPrefs.pushEnabled || notificationPrefs.isSaving)

                // Focus guidance is useful even with app notifications disabled.
                SessionFocusGuide()

                if let error = notificationPrefs.errorMessage {
                    Text(error)
                        .font(SPFont.mono(11))
                        .foregroundStyle(SPColor.dangerMuted)
                }
            }
            .padding(SPSpacing.s3)
        }
        .stillPointBackground()
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await notificationPrefs.load()
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(SPFont.mono(11, weight: .medium))
            .foregroundStyle(Color(SPColor.fg4))
            .tracking(2)
            .padding(.top, SPSpacing.s2)
    }

    private var pushToggle: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.pushEnabled },
            set: { newValue in
                let was = notificationPrefs.pushEnabled
                Task {
                    await notificationPrefs.persistPushEnabledChange(wasEnabled: was, isEnabled: newValue)
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Push notifications")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("Receive reminders and updates on this device")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.pushToggle")
        .alert(
            "Notifications are off in iOS Settings",
            isPresented: $notificationPrefs.showPushPermissionDeniedAlert
        ) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Push is enabled for your account, but iOS notification permission for Still Point is turned off. Allow notifications in Settings to receive them on this device.")
        }
    }

    @ViewBuilder
    private var dailyReminderSection: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.dailyReminderEnabled },
            set: { newValue in
                Task { await notificationPrefs.persistDailyReminderEnabled(newValue) }
            }
        )) {
            Text("Daily practice reminder")
                .font(SPFont.mono(13))
                .foregroundStyle(Color(SPColor.fg))
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.dailyReminderToggle")

        if notificationPrefs.dailyReminderEnabled {
            DatePicker(
                "Reminder time",
                selection: Binding(
                    get: { notificationPrefs.reminderTime },
                    set: { notificationPrefs.reminderTime = $0 }
                ),
                displayedComponents: .hourAndMinute
            )
            .font(SPFont.mono(13))
            .disabled(notificationPrefs.isSaving)
            .onChange(of: notificationPrefs.reminderTime) { _, _ in
                Task { await notificationPrefs.persistReminderTime() }
            }
            .accessibilityIdentifier("notifications.dailyReminderTimePicker")

            Picker("Frequency", selection: Binding(
                get: { notificationPrefs.dailyReminderFrequency },
                set: { newValue in
                    notificationPrefs.dailyReminderFrequency = newValue
                    Task { await notificationPrefs.persistFrequency() }
                }
            )) {
                ForEach(DailyReminderFrequency.allCases, id: \.self) { freq in
                    Text(freq.label).tag(freq)
                }
            }
            .font(SPFont.mono(13))
            .disabled(notificationPrefs.isSaving)
            .accessibilityIdentifier("notifications.dailyReminderFrequencyPicker")

            ReflowRow {
                Text("Timezone")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg3))
            } trailing: {
                Text(notificationPrefs.timezoneDisplay)
                    .font(SPFont.mono(12))
                    .foregroundStyle(Color(SPColor.fg))
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityIdentifier("notifications.timezoneDisplay")

            Button("Use device timezone") {
                Task { await notificationPrefs.persistTimezone(TimeZone.current.identifier) }
            }
            .font(SPFont.mono(11, weight: .medium))
            .disabled(notificationPrefs.isSaving)
            .accessibilityIdentifier("notifications.useDeviceTimezoneButton")
        }
    }

    @ViewBuilder
    private var quietHoursSection: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.quietHoursEnabled },
            set: { newValue in
                Task { await notificationPrefs.persistQuietHoursToggle(enabled: newValue) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Quiet hours")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("Pause scheduled reminders during these hours")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.quietHoursToggle")

        if notificationPrefs.quietHoursEnabled {
            DatePicker(
                "Quiet from",
                selection: Binding(
                    get: { notificationPrefs.quietStartTime },
                    set: { notificationPrefs.quietStartTime = $0 }
                ),
                displayedComponents: .hourAndMinute
            )
            .font(SPFont.mono(13))
            .disabled(notificationPrefs.isSaving)
            .onChange(of: notificationPrefs.quietStartTime) { _, _ in
                Task { await notificationPrefs.persistQuietHoursTimes() }
            }
            .accessibilityIdentifier("notifications.quietHoursStartPicker")

            DatePicker(
                "Quiet until",
                selection: Binding(
                    get: { notificationPrefs.quietEndTime },
                    set: { notificationPrefs.quietEndTime = $0 }
                ),
                displayedComponents: .hourAndMinute
            )
            .font(SPFont.mono(13))
            .disabled(notificationPrefs.isSaving)
            .onChange(of: notificationPrefs.quietEndTime) { _, _ in
                Task { await notificationPrefs.persistQuietHoursTimes() }
            }
            .accessibilityIdentifier("notifications.quietHoursEndPicker")
        }
    }

    @ViewBuilder
    private var missedSitCallSection: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.callOptInEnabled },
            set: { newValue in
                Task { await notificationPrefs.persistCallOptInToggle(enabled: newValue) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Phone call when you miss a sit")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("A voice check-in if you haven't meditated by your chosen time")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.callOptInToggle")

        if notificationPrefs.callOptInEnabled {
            TextField("Phone number (+1…)", text: $notificationPrefs.callPhoneNumber)
                .font(SPFont.mono(13))
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(notificationPrefs.isSaving)
                .onSubmit {
                    Task { await notificationPrefs.persistCallSettingsIfReady() }
                }
                .onChange(of: notificationPrefs.callPhoneNumber) { _, _ in
                    Task { await notificationPrefs.persistCallSettingsIfReady() }
                }
                .accessibilityIdentifier("notifications.callPhoneNumberField")

            DatePicker(
                "Call from",
                selection: Binding(
                    get: { notificationPrefs.callWindowStartTime },
                    set: { notificationPrefs.callWindowStartTime = $0 }
                ),
                displayedComponents: .hourAndMinute
            )
            .font(SPFont.mono(13))
            .disabled(notificationPrefs.isSaving)
            .onChange(of: notificationPrefs.callWindowStartTime) { _, _ in
                Task { await notificationPrefs.persistCallSettingsIfReady() }
            }
            .accessibilityIdentifier("notifications.callWindowStartPicker")

            DatePicker(
                "Call until",
                selection: Binding(
                    get: { notificationPrefs.callWindowStopTime },
                    set: { notificationPrefs.callWindowStopTime = $0 }
                ),
                displayedComponents: .hourAndMinute
            )
            .font(SPFont.mono(13))
            .disabled(notificationPrefs.isSaving)
            .onChange(of: notificationPrefs.callWindowStopTime) { _, _ in
                Task { await notificationPrefs.persistCallSettingsIfReady() }
            }
            .accessibilityIdentifier("notifications.callWindowStopPicker")

            Text("By enabling, you consent to receive automated motivational check-in calls at the phone number above during your chosen window.")
                .font(SPFont.serif(12, weight: .light))
                .foregroundStyle(Color(SPColor.fg4))
                .accessibilityIdentifier("notifications.callConsentCopy")
        }
    }

    private var missADayToggle: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.missADayEnabled },
            set: { newValue in
                Task { await notificationPrefs.persistMissADayEnabled(newValue) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Miss a day")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("Sent when you did not practice yesterday and have not sat yet today")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.missADayToggle")
    }

    private var failureReasonReminderToggle: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.failureReasonReminderEnabled },
            set: { newValue in
                Task { await notificationPrefs.persistFailureReasonReminderEnabled(newValue) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Log why you missed")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("At 8 PM, if you haven't sat, a nudge to jot down what got in the way")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.failureReasonReminderToggle")
    }

    private var friendRequestToggle: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.friendRequestNotificationsEnabled },
            set: { newValue in
                Task { await notificationPrefs.persistFriendRequestNotificationsEnabled(newValue) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Friend requests")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("When someone sends you a friend request")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.friendRequestToggle")
    }

    private var suppressDuringSessionToggle: some View {
        Toggle(isOn: Binding(
            get: { notificationPrefs.suppressDuringSession },
            set: { newValue in
                Task { await notificationPrefs.persistSuppressDuringSessionEnabled(newValue) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Silence Still Point reminders during sessions")
                    .font(SPFont.mono(13))
                    .foregroundStyle(Color(SPColor.fg))
                Text("This leaves timer cues unchanged. Reminders can get through if you’re offline or iOS suspends the app. Calls, messages and other apps follow your iPhone settings.")
                    .font(SPFont.serif(13, weight: .light))
                    .foregroundStyle(Color(SPColor.fg4))
            }
        }
        .tint(SPColor.green)
        .disabled(notificationPrefs.isSaving)
        .accessibilityIdentifier("notifications.suppressDuringSessionToggle")
    }
}

/// #1298: guidance only. No Focus access or changes to system settings.
struct SessionFocusGuide: View {
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: SPSpacing.s2) {
                Text("Still Point can hold its own reminders while you sit. It cannot silence calls, messages or other apps.")
                Text("For fewer interruptions, create a separate Focus in iPhone Settings → Focus. Under People and Apps, choose Allow Notifications From and leave both lists empty.")
                Text("Allow calls only from the empty list. Check that Favorites aren’t allowed. Turn off repeated calls, Time Sensitive Notifications and Intelligent Breakthrough & Silencing where available.")
                Text("Allowed contacts and Emergency Bypass can still interrupt. Leave emergency settings in place. Turn the Focus on in Control Center before your sit, then restore your previous Focus when you finish or stop early.")
                Link("Apple’s Focus guide", destination: URL(string: "https://support.apple.com/guide/iphone/allow-or-silence-notifications-for-a-focus-iph21d43af5b/ios")!)
            }
            .font(.subheadline)
            .foregroundStyle(SPColor.fg2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, SPSpacing.s1)

        } label: {
            Text("Reduce interruptions with Focus")
                .frame(minHeight: 44)
        }
        .tint(SPColor.fg2)
        .accessibilityIdentifier("session.focusGuide")
    }
}
