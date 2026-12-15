import AVFoundation
import StillPointShared
import SwiftUI

/// Independent, user-initiated playback. Never change the timer's audio
/// session category, cue mode, saved sound choices or haptic schedule.
@MainActor
@Observable
private final class EncouragementPlayer: NSObject, AVAudioPlayerDelegate {
    @ObservationIgnored private var player: AVAudioPlayer?
    private(set) var playing: UUID?
    private(set) var failed = false

    func stop() {
        player?.stop()
        player = nil
        playing = nil
        failed = false
    }

    func toggle(id: UUID, audio: Data) {
        let wasPlaying = playing == id
        stop()
        guard !wasPlaying else { return }
        do {
            let next = try AVAudioPlayer(data: audio, fileTypeHint: AVFileType.mp3.rawValue)
            next.delegate = self
            guard next.play() else { failed = true; return }
            player = next
            playing = id
        } catch {
            failed = true
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let active = self.player, ObjectIdentifier(active) == id else { return }
            self.stop()
            self.failed = !flag
        }
    }
}

/// Reset draft, consent, clips and player across account switches and sign-ins.
struct EncouragementView: View {
    let appVM: AppViewModel
    let sessionClips: [EncouragementClip]?

    var body: some View {
        if let session = EncouragementAccess.shared.session, session.isActive,
           session.ownerId == appVM.currentUser?.id {
            ClipPanel(appVM: appVM, session: session, generation: appVM.authGeneration, sessionClips: sessionClips)
                .id("\(session.id)-\(appVM.authGeneration)")
        }
    }
}

private struct ClipPanel: View {
    let appVM: AppViewModel
    let session: EncouragementAccess.Session
    private var owner: String { session.ownerId }
    let generation: Int
    let sessionClips: [EncouragementClip]?

    @Environment(\.scenePhase) private var phase
    @State private var player = EncouragementPlayer()
    @State private var clips: [EncouragementClip] = []
    @State private var remaining: Int?
    @State private var retryStatus = false
    @State private var preview: EncouragementPreview?
    @State private var previewID = UUID()
    @State private var message = ""
    @State private var nickname = ""
    @State private var consent = false
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    private var current: Bool {
        appVM.currentUser?.id == owner && appVM.authGeneration == generation && session.isActive
    }

    var body: some View {
        VStack(spacing: SPSpacing.s1) {
            if let sessionClips {
                playbackRow(sessionClips)
            } else if remaining != nil || !clips.isEmpty || problem != nil {
                editor
                    .padding(SPSpacing.s3)
                    .background(SPColor.surface1, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(SPColor.border1))
                    .padding(.top, SPSpacing.s5)
            }
            if player.failed { Text("Couldn’t play this clip.").font(.footnote) }
        }
        .task { await load() }
        .onChange(of: phase) { _, next in
            if next != .active { player.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            player.stop()
        }
        .onDisappear {
            work?.cancel()
            work = nil
            discard()
            remaining = nil
            retryStatus = false
            message = ""
            consent = false
        }
    }

    private func playbackRow(_ sessionClips: [EncouragementClip]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: SPSpacing.s1) {
            ForEach(sessionClips) { clip in
                playButton(clip.nickname, id: clip.id, audio: clip.audio)
            }
        }
        .padding(.horizontal, SPSpacing.s3)
        .padding(.vertical, SPSpacing.s1)
    }

    private func playButton(_ name: String, id: UUID, audio: Data) -> some View {
        let playing = player.playing == id
        return Button {
            guard current, phase == .active else { return }
            player.toggle(id: id, audio: audio)
        } label: {
            Label(name, systemImage: playing ? "stop.fill" : "play.fill")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(SPColor.surface2, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel((playing ? "Stop " : "Play ") + name)
        .accessibilityIdentifier("encouragement.play.\(id.uuidString)")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: SPSpacing.s2) {
            Text("Encouragement clips · \(clips.count)/3").font(.headline)
            Text("Play these during a solo sit. Saved audio stays on this device for this account, even after sign-out.")
                .font(.subheadline).foregroundStyle(SPColor.fg2)
            ForEach(clips) { clip in
                HStack {
                    playButton(clip.nickname, id: clip.id, audio: clip.audio)
                    Button("Delete", role: .destructive) { edit(removing: clip.id) }
                        .frame(minHeight: 44)
                        .accessibilityLabel("Delete " + clip.nickname)
                }
            }
            if let preview {
                playButton("preview", id: previewID, audio: preview.audio)
                TextField("Clip nickname", text: $nickname)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("encouragement.nickname")
                    .submitLabel(.done)
                Text("\(nickname.utf16.count)/24").font(.caption)
                HStack {
                    Button("Save clip") { edit(removing: nil) }
                        .disabled(!valid(nickname, limit: 24) || clips.count >= 3)
                        .accessibilityIdentifier("encouragement.save")
                    Button("Discard") { discard() }
                }
                .buttonStyle(.bordered)
            } else if clips.count < 3 && (remaining != nil || retryStatus) {
                if let remaining {
                    Text("\(remaining) of 3 previews left today, including failures. Resets at midnight UTC.")
                        .font(.footnote)
                }
                TextField("Encouragement message", text: $message)
                    .submitLabel(.done)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("encouragement.message")
                    .onChange(of: message) { _, _ in consent = false }
                Text("\(message.utf16.count)/240").font(.caption)
                Toggle("Send my message to OpenAI for rewriting and the result to ElevenLabs for speech. Both may retain data.", isOn: $consent)
                    .font(.subheadline)
                    .accessibilityIdentifier("encouragement.consent")
                Button("Create preview") { generate() }
                    .buttonStyle(.bordered)
                    .disabled(!consent || (remaining ?? 0) <= 0 || !valid(message, limit: 240))
                    .accessibilityIdentifier("encouragement.create")
            }
            if work != nil { ProgressView() }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(SPColor.dangerMuted)
                if retryStatus {
                    Button("Check availability again") {
                        work = Task { @MainActor in
                            await refreshStatus()
                            guard !Task.isCancelled else { return }
                            retryStatus = remaining == nil
                            self.problem = retryStatus ? "Previews are unavailable. Try again later." : nil
                            work = nil
                        }
                    }
                    .accessibilityIdentifier("encouragement.retryStatus")
                }
            }
        }
        .disabled(work != nil)
    }

    private func valid(_ text: String, limit: Int) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf16.count <= limit
    }

    private func load() async {
        guard sessionClips == nil, current else { return }
        guard let saved = try? await EncouragementStore.shared.clips(ownerId: owner),
              current, !Task.isCancelled else { return }
        clips = saved
        await refreshStatus()
    }

    private func refreshStatus() async {
        let status = try? await APIClient.shared.encouragementStatus(ownerId: owner)
        guard current, !Task.isCancelled else { return }
        remaining = status?.configured == true ? status?.remaining : nil
    }

    private func discard() {
        player.stop()
        preview = nil
        nickname = ""
        problem = nil
    }

    private func generate() {
        guard current, work == nil, consent, (remaining ?? 0) > 0 else { return }
        let input = message
        let permission = consent
        consent = false
        player.stop()
        problem = nil
        work = Task { @MainActor in
            defer { if !Task.isCancelled { work = nil } }
            do {
                let result = try await APIClient.shared.encouragementPreview(
                    ownerId: owner, message: input, consented: permission
                )
                guard current, !Task.isCancelled else { return }
                remaining = result.remaining
                previewID = UUID()
                preview = result
                message = ""
            } catch {
                guard current, !Task.isCancelled else { return }
                problem = "Preview unavailable. This attempt may count toward your daily limit."
                await refreshStatus()
                guard current, !Task.isCancelled else { return }
                retryStatus = remaining == nil
            }
        }
    }

    private func edit(removing id: UUID?) {
        guard current, work == nil else { return }
        player.stop()
        problem = nil
        work = Task { @MainActor in
            defer { if !Task.isCancelled { work = nil } }
            do {
                let saved: [EncouragementClip]
                if let id {
                    saved = try await EncouragementStore.shared.remove(session: session, id: id)
                } else if let preview {
                    saved = try await EncouragementStore.shared.save(session: session, nickname: nickname, audio: preview.audio)
                } else { return }
                guard current, !Task.isCancelled else { return }
                clips = saved
                if id == nil { discard() }
            } catch {
                guard current, !Task.isCancelled else { return }
                problem = "Couldn’t update clips. Check storage or delete a clip if all three slots are full."
                await load()
            }
        }
    }
}
