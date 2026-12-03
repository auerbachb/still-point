"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import type { Intention } from "@/lib/intentions";

const buttonStyle = { minHeight: 44, padding: "10px 18px", borderRadius: 24, border: "1px solid var(--border-2)", background: "var(--surface-1)", color: "var(--fg)", cursor: "pointer", font: "inherit" };

export function IntentionHomeBanner({ ownerId, onSelected }: { ownerId: string; onSelected: (value: Intention | null) => void }) {
  const [selected, setSelected] = useState<Intention | null>(null);
  const callback = useRef(onSelected);
  callback.current = onSelected;
  useEffect(() => {
    const controller = new AbortController();
    void fetch("/api/intentions/active", { signal: controller.signal, cache: "no-store" }).then(async response => {
      if (!response.ok) return;
      const data = await response.json();
      if (controller.signal.aborted) return;
      setSelected(data.selected ?? null);
      callback.current(data.selected ?? null);
    }).catch(() => {});
    return () => controller.abort();
  }, [ownerId]);
  if (!selected) return null;
  return <aside aria-label="Your intention" style={{ border: "1px solid var(--accent-green-border)", background: "var(--surface-1)", borderRadius: 12, padding: "16px 20px", width: "min(420px, 100%)", boxSizing: "border-box", textAlign: "center" }}>
    <div style={{ color: "var(--fg-3)", fontFamily: "var(--font-mono)", fontSize: 11, textTransform: "uppercase", letterSpacing: ".1em" }}>Your intention</div>
    <p style={{ margin: "8px 0", color: "var(--fg)", overflowWrap: "anywhere", fontSize: 20 }}>{selected.title}</p>
    <Link href="/app/intentions" style={{ color: "var(--fg-2)", display: "inline-flex", minHeight: 44, alignItems: "center" }}>Change intention</Link>
  </aside>;
}

/** Native dialog supplies focus containment and makes the Home beneath inert.
 * If loading fails, beginning a sit remains possible; a refused note is never
 * silently represented as saved. */
export function IntentionStart({ ownerId, fallback, onBegin, onCancel }: { ownerId: string; fallback: Intention | null; onBegin: () => void; onCancel: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  const alive = useRef(true);
  const begin = useRef(onBegin);
  begin.current = onBegin;
  const fallbackRef = useRef(fallback);
  fallbackRef.current = fallback;
  const [selected, setSelected] = useState<Intention | null>(null);
  const [loading, setLoading] = useState(true);
  const [includeNote, setIncludeNote] = useState(false);
  const [body, setBody] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => { if (!loading) heading.current?.focus(); }, [loading]);
  useEffect(() => {
    alive.current = true;
    if (!dialog.current?.open) dialog.current?.showModal();
    const controller = new AbortController();
    let cancelled = false;
    const timeout = setTimeout(() => controller.abort(), 5000);
    void fetch("/api/intentions/active", { signal: controller.signal, cache: "no-store" }).then(async response => {
      if (!response.ok) throw new Error();
      const data = await response.json();
      if (cancelled) return;
      if (!data.selected) { begin.current(); return; }
      setSelected(data.selected);
      setIncludeNote(data.useNoteInReminders === true);
      setLoading(false);
    }).catch(() => {
      if (cancelled) return;
      if (!fallbackRef.current) { begin.current(); return; }
      setSelected(fallbackRef.current);
      setLoading(false);
      setError("Could not refresh your intention. You can retry saving a note or begin without one.");
    }).finally(() => clearTimeout(timeout));
    return () => { cancelled = true; alive.current = false; clearTimeout(timeout); controller.abort(); dialog.current?.close(); };
    // The dialog is keyed to its owner/request; callbacks use refs so an
    // unrelated parent render does not restart the request or lose the note.
  }, [ownerId]);

  async function saveAndBegin() {
    if (!selected || !body.trim()) { begin.current(); return; }
    setBusy(true); setError(null);
    try {
      const response = await fetch(`/api/intentions/${selected.id}/notes`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ body }), signal: AbortSignal.timeout(10_000) });
      if (!response.ok) throw new Error();
      if (alive.current) begin.current();
    } catch {
      if (alive.current) setError("This note was not saved. Retry, or begin without saving it.");
    } finally { if (alive.current) setBusy(false); }
  }

  return <dialog ref={dialog} className="intention-start" aria-labelledby="intention-start-title" onCancel={event => { event.preventDefault(); if (!busy) onCancel(); }} style={{ position: "fixed", inset: 0, margin: "auto", height: "fit-content", width: "min(440px, calc(100vw - 32px))", maxHeight: "calc(100dvh - 32px)", boxSizing: "border-box", overflowY: "auto", background: "rgb(var(--bg-rgb))", color: "var(--fg)", border: "1px solid var(--border-2)", borderRadius: 16, padding: 24, fontFamily: "var(--font-serif)" }}>
    <h2 ref={heading} tabIndex={-1} id="intention-start-title" style={{ fontWeight: 400 }}>{loading ? "Preparing your sit…" : selected?.title}</h2>
    {loading ? <><p role="status">A moment for your intention.</p><button type="button" style={buttonStyle} onClick={onCancel}>Back</button></> : <>
      <p style={{ lineHeight: 1.6, whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>{selected?.details || "Take a moment to remember why this practice matters to you."}</p>
      <label style={{ display: "flex", flexDirection: "column", gap: 8 }}>Add an intention note (optional)<textarea maxLength={2000} value={body} disabled={busy} onChange={event => setBody(event.target.value)} rows={4} style={{ width: "100%", boxSizing: "border-box", padding: 12, background: "var(--surface-1)", color: "var(--fg)", border: "1px solid var(--border-2)", borderRadius: 8, font: "inherit" }} /></label>
      {includeNote && <p style={{ color: "var(--fg-3)", fontSize: 12 }}>You opted to include your latest note in reminders. You can change this in Intentions.</p>}
      {error && <p role="alert" style={{ color: "var(--accent-danger)", lineHeight: 1.5 }}>{error}</p>}
      <div style={{ display: "flex", gap: 12, flexWrap: "wrap", marginTop: 20 }}>
        <button type="button" style={buttonStyle} disabled={busy} onClick={() => void saveAndBegin()}>{busy ? "Saving…" : body.trim() ? "Save note and begin" : "Begin sit"}</button>
        {body.trim() && <button type="button" style={buttonStyle} disabled={busy} onClick={() => begin.current()}>Begin without saving note</button>}
        <button type="button" style={buttonStyle} disabled={busy} onClick={onCancel}>Back</button>
      </div>
    </>}
  </dialog>;
}
