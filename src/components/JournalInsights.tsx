"use client";

import { useEffect, useRef, useState } from "react";
import type { Thought } from "@/lib/api";
import { JOURNAL_INSIGHT_MAX_CHARACTERS, JOURNAL_INSIGHT_MAX_NOTES, type JournalAIProvider, type JournalInsight } from "@/lib/journal-insights";

type Status = { configured: true; provider: JournalAIProvider; providerLabel: string; remaining: number; resetAt: string };
type Result = { insight: JournalInsight; notes: Thought[] };
const buttonStyle = { minHeight: 44, padding: "10px 18px", border: "1px solid var(--border-2)", borderRadius: 24, background: "var(--surface-1)", color: "var(--fg)", cursor: "pointer", font: "inherit" };

/** The parent Journal is keyed to its authenticated owner. Nothing is persisted. */
export function JournalInsights({ thoughts }: { thoughts: Thought[] }) {
  const [status, setStatus] = useState<Status | null>(null);
  const [open, setOpen] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [consent, setConsent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [result, setResult] = useState<Result | null>(null);
  const alive = useRef(true);
  const resultElement = useRef<HTMLElement>(null);
  const request = useRef<AbortController | null>(null);
  const statusController = useRef<AbortController | null>(null);
  const notes = thoughts.filter(note => selected.has(note.id));
  const characters = notes.reduce((sum, note) => sum + note.text.length, 0);
  const valid = notes.length > 0 && notes.length <= JOURNAL_INSIGHT_MAX_NOTES && characters <= JOURNAL_INSIGHT_MAX_CHARACTERS && notes.every(note => note.text.trim());

  const canAnalyze = valid && consent && !busy && (status?.remaining ?? 0) > 0;
  useEffect(() => {
    if (!result) return;
    resultElement.current?.focus({ preventScroll: true });
    resultElement.current?.scrollIntoView({ block: "start", behavior: "auto" });
  }, [result]);

  async function refreshStatus() {
    statusController.current?.abort();
    const controller = new AbortController();
    statusController.current = controller;
    try {
      const response = await fetch("/api/journal/insights", { signal: controller.signal, cache: "no-store" });
      if (!response.ok) return;
      const data = await response.json();
      if (!alive.current || controller.signal.aborted) return;
      setStatus(data.configured ? data : null);
    } catch { /* The ordinary journal stays available without AI. */ }
  }
  useEffect(() => {
    alive.current = true;
    void refreshStatus();
    return () => { alive.current = false; request.current?.abort(); statusController.current?.abort(); };
  }, []);

  function close() {
    request.current?.abort();
    setBusy(false); setOpen(false); setConsent(false); setResult(null); setError(null);
  }

  async function analyze() {
    if (!status || !valid || !consent || busy || status.remaining < 1) return;
    const controller = new AbortController();
    request.current = controller;
    const snapshot = notes.map(note => ({ ...note }));
    setBusy(true); setError(null); setResult(null);
    // Consent is for one request, not a persistent opt-in.
    setConsent(false);
    try {
      const response = await fetch("/api/journal/insights", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ consent: true, provider: status.provider, thoughtIds: snapshot.map(note => note.id) }),
        signal: controller.signal,
      });
      const data = await response.json();
      if (!alive.current || controller.signal.aborted || request.current !== controller) return;
      if (typeof data.remaining === "number") setStatus(current => current && ({ ...current, remaining: data.remaining, resetAt: data.resetAt ?? current.resetAt }));
      if (!response.ok) {
        setError(typeof data.error === "string" ? data.error : "Could not create a reflection. Please try again later.");
        if (response.status === 409) await refreshStatus();
        return;
      }
      setResult({ insight: data.insight, notes: snapshot });
    } catch {
      if (alive.current && !controller.signal.aborted) setError("Could not create a reflection. Your request may count toward today's limit. Refresh before retrying.");
    } finally {
      if (alive.current && request.current === controller) setBusy(false);
    }
  }

  if (!status || !thoughts.length) return null;
  const policyURL = status.provider === "gemini" ? "https://ai.google.dev/gemini-api/terms" : "https://platform.openai.com/docs/guides/your-data";
  return <section aria-label="Journal reflections" aria-busy={busy} style={{ width: "100%", padding: 20, border: "1px solid var(--border-2)", borderRadius: 12, background: "var(--surface-1)", boxSizing: "border-box", lineHeight: 1.6 }}>
    {!open ? <button type="button" style={buttonStyle} onClick={() => { setOpen(true); void refreshStatus(); }}>Explore journal themes</button> : <>
      <h3 style={{ fontSize: 22, fontWeight: 400 }}>Reflect on selected notes</h3>
      <p>Choose the notes you want to share with {status.providerLabel}. Selected text, entry types and practice-day numbers go to the provider; account details are excluded. <a href={policyURL} target="_blank" rel="noreferrer" style={{ color: "var(--fg)" }}>Provider data-use terms apply.</a></p>
      <p style={{ color: "var(--fg-2)", fontSize: 13 }}>Select up to 30 notes and 16,000 characters. Reflections appear temporarily here and are not saved by Still Point.</p>
      <fieldset disabled={busy} style={{ border: "1px solid var(--border-2)", padding: 12, borderRadius: 8, maxHeight: 300, overflowY: "auto", margin: "16px 0", minWidth: 0 }}>
        <legend>Notes to include</legend>
        {thoughts.map(note => <label key={note.id} style={{ display: "flex", gap: 12, alignItems: "flex-start", padding: "10px 0", minHeight: 44, overflowWrap: "anywhere" }}>
          <input type="checkbox" checked={selected.has(note.id)} disabled={!selected.has(note.id) && selected.size >= JOURNAL_INSIGHT_MAX_NOTES} onChange={event => {
            const next = new Set(selected);
            if (event.target.checked) next.add(note.id); else next.delete(note.id);
            setSelected(next); setConsent(false); setResult(null);
          }} style={{ marginTop: 6, flexShrink: 0 }} />
          <span><span style={{ color: "var(--fg-3)", fontSize: 12 }}>Day {note.dayNumber} · {note.timeInSession === -1 ? "completion note" : "thought"}</span><br />{note.text}</span>
        </label>)}
      </fieldset>
      <p aria-live="polite">{notes.length} selected · {characters.toLocaleString()} / 16,000 characters</p>
      <label style={{ display: "flex", gap: 12, alignItems: "flex-start", minHeight: 44 }}>
        <input type="checkbox" checked={consent} disabled={busy || !valid} onChange={event => setConsent(event.target.checked)} style={{ marginTop: 6 }} />
        <span>Send {notes.length} selected {notes.length === 1 ? "note" : "notes"} to {status.providerLabel} for this reflection.</span>
      </label>
      <p style={{ fontSize: 13, color: "var(--fg-2)" }}>{status.remaining} of 3 requests left today. Resets {new Date(status.resetAt).toLocaleString()}. Failed provider attempts count too.</p>
      {error && <p role="alert" style={{ color: "var(--accent-danger)", overflowWrap: "anywhere" }}>{error}</p>}
      <div style={{ display: "flex", flexWrap: "wrap", gap: 12, marginTop: 16 }}>
        <button type="button" style={{ ...buttonStyle, opacity: canAnalyze ? 1 : 0.45 }} disabled={!canAnalyze} onClick={() => void analyze()}>{busy ? "Reflecting…" : "Create reflection"}</button>
        <button type="button" style={buttonStyle} onClick={() => { setConsent(false); void refreshStatus(); }} disabled={busy}>Refresh availability</button>
        <button type="button" style={buttonStyle} onClick={close}>Close reflections</button>
      </div>
      {result && <article ref={resultElement} tabIndex={-1} aria-label="Your journal reflection" style={{ marginTop: 24, overflowWrap: "anywhere" }}>
        <p style={{ color: "var(--fg-2)", fontSize: 13 }}>AI reflections may be mistaken. Compare them with your notes.</p>
        <p>{result.insight.summary}</p>
        {result.insight.themes.map((theme, index) => <section key={index} style={{ margin: "20px 0" }}>
          <h4>{theme.title}</h4><p>{theme.observation}</p>
          <details><summary style={{ cursor: "pointer", minHeight: 44 }}>Source {theme.noteRefs.length === 1 ? "note" : "notes"} {theme.noteRefs.join(", ")}</summary>
            {theme.noteRefs.map(ref => <blockquote key={ref} style={{ margin: "8px 0", paddingLeft: 12, borderLeft: "2px solid var(--border-2)", whiteSpace: "pre-wrap" }}>{ref}. {result.notes[ref - 1]?.text}</blockquote>)}
          </details>
        </section>)}
        <p><strong>A question to sit with</strong><br />{result.insight.reflectionQuestion}</p>
      </article>}
    </>}
  </section>;
}
