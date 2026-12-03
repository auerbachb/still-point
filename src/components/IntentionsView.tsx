"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { DEFAULT_INTENTION_PREFERENCES, type Intention, type IntentionPreferences, type IntentionState } from "@/lib/intentions";

const inputStyle = { background: "var(--surface-1)", color: "var(--fg)", border: "1px solid var(--border-2)", borderRadius: 8, padding: 12, font: "inherit", boxSizing: "border-box" as const, maxWidth: "100%" };
const buttonStyle = { ...inputStyle, minHeight: 44, cursor: "pointer" };
const labelStyle = { display: "flex", flexDirection: "column" as const, gap: 8 };

async function write(path: string, method: string, body?: unknown) {
  const response = await fetch(path, { method, headers: { "Content-Type": "application/json" }, ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || "Could not save. Please retry.");
  return data;
}

export function IntentionsView({ ownerId }: { ownerId: string }) {
  const [state, setState] = useState<IntentionState | null>(null);
  const [preferences, setPreferences] = useState<IntentionPreferences>(DEFAULT_INTENTION_PREFERENCES);
  const [title, setTitle] = useState("");
  const [details, setDetails] = useState("");
  const [editing, setEditing] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [telegramUrl, setTelegramUrl] = useState<string | null>(null);

  const refresh = useCallback(async (signal?: AbortSignal) => {
    try {
      const response = await fetch("/api/intentions", { signal: signal ?? AbortSignal.timeout(10_000), cache: "no-store" });
      const data: IntentionState = await response.json();
      if (!response.ok || !Array.isArray(data.intentions)) throw new Error("Could not load your intentions. Please retry.");
      if (signal?.aborted) return;
      if (!data.hasPreferences) data.preferences = { ...data.preferences, tz: Intl.DateTimeFormat().resolvedOptions().timeZone };
      setState(data);
      setPreferences(data.preferences);
    } catch (error) {
      if (!signal?.aborted) setError(error instanceof Error ? error.message : "Could not load your intentions.");
    }
  }, [ownerId]);

  useEffect(() => {
    const controller = new AbortController();
    void refresh(controller.signal);
    return () => controller.abort();
  }, [refresh]);

  async function change(action: () => Promise<unknown>, success: string) {
    setBusy(true); setError(null); setNotice(null);
    try { await action(); await refresh(); setNotice(success); }
    catch (error) { setError(error instanceof Error ? error.message : "Could not save. Please retry."); }
    finally { setBusy(false); }
  }

  async function saveIntention() {
    await change(async () => {
      await write(editing ? `/api/intentions/${editing}` : "/api/intentions", editing ? "PATCH" : "POST", { title, details });
      setEditing(null); setTitle(""); setDetails("");
    }, "Intention saved.");
  }

  function select(intention: Intention | null) {
    if (!state) return;
    const next = { ...state.preferences, activeIntentionId: intention?.id ?? null, remindersEnabled: intention ? state.preferences.remindersEnabled : false };
    void change(() => write("/api/intentions/preferences", "PUT", next), intention ? "Home intention updated." : "Home intention cleared.");
  }

  return <section aria-labelledby="intentions-title" style={{ width: "min(680px, 100%)", minWidth: 0, color: "var(--fg)", lineHeight: 1.5 }}>
    <h1 id="intentions-title" style={{ fontWeight: 400 }}>Intentions</h1>
    <p style={{ color: "var(--fg-3)" }}>Remember what you are practicing for. Choose one intention for Home and the start of your solo sits.</p>
    {error && <p role="alert" style={{ color: "var(--accent-danger)" }}>{error} <button type="button" style={buttonStyle} disabled={busy} onClick={() => { setError(null); void refresh(); }}>Reload intentions</button></p>}
    {notice && <p role="status" style={{ color: "var(--accent-green-text)" }}>{notice}</p>}
    {!state ? <p role="status">{error ? "Intentions are unavailable right now." : "Loading intentions…"}</p> : <>
      <div style={{ display: "flex", flexDirection: "column", gap: 12 }}>
        {state.intentions.length === 0 && <p>No intentions yet. Add one below.</p>}
        {state.intentions.map(intention => <article key={intention.id} style={{ background: "var(--surface-1)", padding: 20, border: "1px solid var(--border-1)", borderRadius: 12 }}>
          <h2 style={{ fontWeight: 400, marginTop: 0, overflowWrap: "anywhere" }}>{intention.title}</h2>
          <p style={{ color: "var(--fg-2)", whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>{intention.details}</p>
          {intention.archived ? <p>Archived</p> : state.selected?.id === intention.id && <p style={{ color: "var(--accent-green-text)" }}>Selected for Home</p>}
          <div style={{ display: "flex", flexWrap: "wrap", gap: 8 }}>
            {!intention.archived && <button type="button" style={buttonStyle} disabled={busy || state.selected?.id === intention.id} onClick={() => select(intention)} aria-label={`Use ${intention.title} on Home`}>Use on Home</button>}
            <button type="button" style={buttonStyle} disabled={busy} aria-label={`Edit ${intention.title}`} onClick={() => { setEditing(intention.id); setTitle(intention.title); setDetails(intention.details); }}>Edit</button>
            <button type="button" style={buttonStyle} disabled={busy} aria-label={`${intention.archived ? "Restore" : "Archive"} ${intention.title}`} onClick={() => void change(() => write(`/api/intentions/${intention.id}`, "PATCH", { archived: !intention.archived }), intention.archived ? "Intention restored." : "Intention archived; its notes are kept.")}>{intention.archived ? "Restore" : "Archive"}</button>
          </div>
        </article>)}
      </div>
      {state.selected && <button type="button" style={{ ...buttonStyle, marginTop: 12 }} disabled={busy} onClick={() => select(null)}>Clear Home intention</button>}

      <form onSubmit={event => { event.preventDefault(); void saveIntention(); }} style={{ marginTop: 28 }}>
        <h2 style={{ fontWeight: 400 }}>{editing ? "Edit intention" : "Add an intention"}</h2>
        <fieldset disabled={busy} style={{ border: 0, padding: 0, display: "flex", flexDirection: "column", gap: 16 }}>
          <label style={labelStyle}>Intention title<input required maxLength={80} value={title} onChange={event => setTitle(event.target.value)} style={inputStyle} placeholder="Build self-control" /></label>
          <label style={labelStyle}>Why this matters<textarea maxLength={2000} value={details} onChange={event => setDetails(event.target.value)} style={inputStyle} rows={4} /></label>
          <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}><button style={buttonStyle} disabled={!title.trim()}>{editing ? "Save intention" : "Add intention"}</button>{editing && <button type="button" style={buttonStyle} onClick={() => { setEditing(null); setTitle(""); setDetails(""); }}>Cancel edit</button>}</div>
        </fieldset>
      </form>

      <form onSubmit={event => { event.preventDefault(); void change(() => write("/api/intentions/preferences", "PUT", preferences), "Reminder settings saved."); }} style={{ marginTop: 32 }}>
        <h2 style={{ fontWeight: 400 }}>Intention reminders</h2>
        <p style={{ color: "var(--fg-3)" }}>Reminders name your selected intention when a required morning or evening sit is unfinished. They repeat hourly until your stop hour, respect quiet hours and your during-session setting, and are additional to your existing daily reminders.</p>
        <p>Push follows your <Link href="/app/settings/notifications" style={{ color: "var(--fg-2)" }}>notification settings</Link>. {state.pushEnabled ? "Push is enabled." : "Push is currently off."} {state.telegramConnected ? "Telegram is connected." : "Telegram is not connected."}</p>
        <fieldset disabled={busy} style={{ border: 0, padding: 0, display: "flex", flexDirection: "column", gap: 16 }}>
          <label style={{ display: "flex", alignItems: "center", gap: 12, minHeight: 44 }}><input type="checkbox" checked={preferences.remindersEnabled} onChange={event => setPreferences(p => ({ ...p, remindersEnabled: event.target.checked }))} />Send intention reminders</label>
          {!state.selected && <p style={{ color: "var(--fg-3)" }}>Choose an intention for Home before turning reminders on.</p>}
          <div style={{ display: "flex", flexWrap: "wrap", gap: 16 }}>{([ ["Morning from", "morningHour"], ["Evening from", "eveningHour"], ["Stop at", "stopHour"] ] as const).map(([label, key]) => <label key={key} style={labelStyle}>{label}<select value={preferences[key]} onChange={event => setPreferences(p => ({ ...p, [key]: Number(event.target.value) }))} style={inputStyle}>{Array.from({ length: key === "morningHour" ? 18 : 17 }, (_, i) => i + (key === "morningHour" ? 6 : key === "eveningHour" ? 7 : 8)).map(hour => <option key={hour} value={hour}>{hour === 24 ? "Midnight" : `${String(hour).padStart(2, "0")}:00`}</option>)}</select></label>)}</div>
          <label style={labelStyle}>Time zone<input maxLength={64} value={preferences.tz} onChange={event => setPreferences(p => ({ ...p, tz: event.target.value }))} style={inputStyle} /></label>
          <label style={{ display: "flex", alignItems: "start", gap: 12, minHeight: 44 }}><input type="checkbox" checked={preferences.useNoteInReminders} onChange={event => setPreferences(p => ({ ...p, useNoteInReminders: event.target.checked }))} /><span>Include my latest intention note in reminders. Its text may appear on lock screens or in Telegram. Off means reminders use only the intention title.</span></label>
          <button style={{ ...buttonStyle, alignSelf: "start" }}>Save reminder settings</button>
        </fieldset>
      </form>

      <section aria-labelledby="telegram-title" style={{ marginTop: 28 }}>
        <h2 id="telegram-title" style={{ fontWeight: 400 }}>Telegram</h2>
        {state.telegramConnected ? <button type="button" style={buttonStyle} disabled={busy} onClick={() => void change(async () => { await write("/api/intentions/telegram", "DELETE"); setTelegramUrl(null); }, "Telegram disconnected.")}>Disconnect Telegram</button>
          : state.telegramConfigured ? <><button type="button" style={buttonStyle} disabled={busy} onClick={() => void change(async () => { const data = await write("/api/intentions/telegram", "POST"); setTelegramUrl(data.url); }, "Open the link in Telegram, then check the connection.")}>Connect Telegram</button>{telegramUrl && <p><a href={telegramUrl} target="_blank" rel="noopener noreferrer" style={{ color: "var(--accent-green-text)" }}>Open Telegram to connect</a> · Link expires in 10 minutes. <button type="button" style={buttonStyle} disabled={busy} onClick={() => void refresh()}>Check connection</button></p>}</>
          : <p style={{ color: "var(--fg-3)" }}>Telegram is not available yet. You can use push reminders.</p>}
      </section>

      {state.notes.length > 0 && <section aria-labelledby="intention-notes-title" style={{ marginTop: 32 }}><h2 id="intention-notes-title" style={{ fontWeight: 400 }}>Recent intention notes</h2>{state.notes.map(note => <article key={note.id} style={{ borderTop: "1px solid var(--border-1)", padding: "16px 0" }}><div style={{ color: "var(--fg-3)", fontSize: 12 }}>{state.intentions.find(i => i.id === note.intentionId)?.title ?? "Intention"} · {new Date(note.createdAt).toLocaleString()}</div><p style={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>{note.body}</p></article>)}</section>}
    </>}
  </section>;
}
