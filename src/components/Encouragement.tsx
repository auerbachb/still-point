"use client";

import { useEffect, useRef, useState } from "react";
import { CONSENT_VERSION, MAX_AUDIO_BYTES, MAX_CLIPS, MAX_MESSAGE } from "@/lib/encouragement";
import { loadCachedUser } from "@/lib/cachedUser";
import { localClips, type Clip } from "@/lib/encouragement-store";

const field = {
  minHeight: 44, borderRadius: 8, border: "1px solid var(--border-2)",
  background: "var(--surface-1)", color: "var(--fg)", padding: "8px 12px",
  font: "inherit", minWidth: 0, maxWidth: "100%", overflowWrap: "anywhere",
} as const;
const button = { ...field, cursor: "pointer" };
const row = { display: "flex", flexWrap: "wrap", gap: 8, justifyContent: "center" } as const;
const endpoint = "/api/encouragement";

// A tab can still display the previous user after another tab signs out
// or adopts a different account. Tear down the whole clip subtree, including
// any playback, draft, consent and in-flight preview. Never fetch on sit entry.
function useClipOwner(ownerId: string) {
  const [active, setActive] = useState(false);
  useEffect(() => {
    let mounted = true;
    const verify = () => {
      if (mounted) setActive(loadCachedUser()?.id === ownerId);
    };
    // The parent writes its adopted identity in a passive effect.
    queueMicrotask(verify);
    window.addEventListener("storage", verify);
    window.addEventListener("pageshow", verify);
    document.addEventListener("visibilitychange", verify);
    return () => {
      mounted = false;
      window.removeEventListener("storage", verify);
      window.removeEventListener("pageshow", verify);
      document.removeEventListener("visibilitychange", verify);
    };
  }, [ownerId]);
  return active;
}

export function EncouragementButtons({ ownerId }: { ownerId: string }) {
  return useClipOwner(ownerId) ? <ClipButtons key={ownerId} ownerId={ownerId} /> : null;
}

export function EncouragementSettings({ ownerId }: { ownerId: string }) {
  const [stale, setStale] = useState(false);
  return useClipOwner(ownerId) && !stale
    ? <ClipSettings key={ownerId} ownerId={ownerId} setStale={setStale} /> : null;
}

// Separate from session cues. At most one active object URL, even if a
// play() promise settles after the user switches clips or ends the sit.
function usePlayer(ownerId: string) {
  const current = useRef<HTMLAudioElement | null>(null);
  const [playing, setPlaying] = useState<string>();
  const [failed, setFailed] = useState(false);
  function stop() {
    const audio = current.current;
    if (audio) {
      current.current = null;
      audio.pause();
      URL.revokeObjectURL(audio.src);
    }
    setPlaying(undefined);
    setFailed(false);
  }
  useEffect(() => stop, []);
  function play(clip: Clip) {
    stop();
    if (playing === clip.id || loadCachedUser()?.id !== ownerId) return;
    const audio = new Audio(URL.createObjectURL(new Blob([clip.audio], { type: "audio/mpeg" })));
    current.current = audio;
    setPlaying(clip.id);
    const fail = () => {
      if (current.current === audio) { stop(); setFailed(true); }
    };
    audio.onerror = fail;
    audio.onended = () => { if (current.current === audio) stop(); };
    void audio.play().catch(fail);
  }
  return {
    stop,
    control: (clip: Clip) => (
      <button key={clip.id} type="button" style={button} onClick={() => play(clip)}>
        {playing === clip.id ? "Stop" : "Play"} {clip.name}
      </button>
    ),
    error: failed && <span role="alert">Couldn’t play this clip. Please try again.</span>,
  };
}

function ClipButtons({ ownerId }: { ownerId: string }) {
  const [clips, setClips] = useState<Clip[]>([]);
  const player = usePlayer(ownerId);
  useEffect(() => {
    void localClips(ownerId).then(setClips).catch(() => {});
  }, [ownerId]);
  if (!clips.length) return null;
  return <div role="group" data-no-space-distraction aria-label="Encouragement" style={{ ...row, marginTop: 12 }}>
    {clips.map(player.control)}
    {player.error}
  </div>;
}

function ClipSettings({ ownerId, setStale }: { ownerId: string; setStale: (value: boolean) => void }) {
  const [clips, setClips] = useState<Clip[]>();
  const [remaining, setRemaining] = useState<number>();
  const [message, setMessage] = useState("");
  const [name, setName] = useState("");
  const [consent, setConsent] = useState(false);
  const [preview, setPreview] = useState<Clip>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const pending = useRef<AbortController | null>(null);
  const player = usePlayer(ownerId);

  useEffect(() => {
    void localClips(ownerId).then(setClips).catch(() => {});
    const controller = new AbortController();
    void fetch(endpoint, { cache: "no-store", signal: controller.signal })
      .then(response => {
        if (response.status === 401) setStale(true);
        return response.ok ? response.json() : null;
      })
      .then(data => {
        if (data && data.ownerId !== ownerId) setStale(true);
        else if (data?.configured) setRemaining(data.remaining);
      }).catch(() => {});
    return () => {
      controller.abort();
      pending.current?.abort();
    };
  }, [ownerId, setStale]);

  async function generate() {
    if (!consent || !remaining || pending.current || loadCachedUser()?.id !== ownerId) return;
    const controller = new AbortController();
    pending.current = controller;
    setError("");
    setBusy(true);
    setConsent(false);
    try {
      const response = await fetch(endpoint, {
        signal: controller.signal, method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ ownerId, message: message.trim(), consent: CONSENT_VERSION }),
      });
      if (response.status === 401 || response.status === 409 || loadCachedUser()?.id !== ownerId) {
        player.stop();
        setStale(true);
        return;
      }
      if (!response.ok) {
        const data = await response.json();
        if (typeof data.remaining === "number") setRemaining(data.remaining);
        setError(data.error || "Couldn’t create a preview.");
        return;
      }
      setRemaining(Number(response.headers.get("X-Previews-Remaining")));
      const audio = await response.arrayBuffer();
      if (response.headers.get("content-type") !== "audio/mpeg" ||
          !audio.byteLength || audio.byteLength > MAX_AUDIO_BYTES) throw new Error();
      setPreview({ id: crypto.randomUUID(), name: "preview", audio });
      setMessage("");
    } catch {
      setError("Preview unavailable. This attempt may count toward your daily limit.");
    } finally {
      pending.current = null;
      setBusy(false);
    }
  }

  function discard() {
    player.stop();
    setPreview(undefined);
    setName("");
    setError("");
  }

  async function edit(change: { add: Clip } | { remove: string }) {
    player.stop();
    setBusy(true);
    setError("");
    try {
      const saved = await localClips(ownerId, change);
      setClips(saved);
      if ("add" in change) {
        if (saved.some(clip => clip.id === change.add.id)) discard();
        else setError("All slots are full. Delete a clip to save this preview.");
      }
    } catch {
      setError("Couldn’t update clips in this browser. Check available storage.");
    } finally {
      setBusy(false);
    }
  }

  if (!clips || (remaining === undefined && !clips.length)) return null;
  return (
    <section aria-label="Encouragement clips" style={{ display: "grid", gap: 12, padding: 16, borderRadius: 10, background: "var(--surface-1)" }}>
      <strong>Encouragement clips · {clips.length}/{MAX_CLIPS}</strong>
      <span>Play a short voice message during a solo sit. Saved clips stay in this browser for this account, even after sign-out. Avoid shared devices.</span>
      {clips.map(clip => <div key={clip.id} style={{ ...row, justifyContent: "space-between" }}>
        {player.control(clip)}
        <button type="button" style={button} disabled={busy} aria-label={`Delete ${clip.name}`} onClick={() => void edit({ remove: clip.id })}>Delete</button>
      </div>)}
      {preview ? <>
        {player.control(preview)}
        <input style={field} aria-label="Clip nickname" placeholder="Nickname" maxLength={24} value={name} onChange={event => setName(event.target.value)} />
        <div style={row}>
          <button type="button" style={button} disabled={busy || !name.trim() || clips.length >= MAX_CLIPS}
            onClick={() => void edit({ add: { ...preview, name: name.trim() } })}>Save clip</button>
          <button type="button" style={button} disabled={busy} onClick={discard}>Discard</button>
        </div>
      </> : remaining !== undefined && clips.length < MAX_CLIPS && <>
        <span>{remaining} preview attempts left today, including failures. Resets at midnight UTC.</span>
        <textarea style={field} rows={3} disabled={busy} aria-label="Encouragement message"
          placeholder="What would you like to hear?" value={message} maxLength={MAX_MESSAGE}
          onChange={event => { setMessage(event.target.value); setConsent(false); }} />
        <label>
          <input type="checkbox" disabled={busy} checked={consent} onChange={event => setConsent(event.target.checked)} />{" "}
          Send this message to OpenAI for rewriting and the result to ElevenLabs for speech. Both services may retain data.
        </label>
        <button type="button" style={button} disabled={busy || !message.trim() || !consent || !remaining}
          onClick={() => void generate()}>{busy ? "Working…" : "Create preview"}</button>
      </>}
      {error && <span role="alert">{error}</span>}
      {player.error}
    </section>
  );
}
