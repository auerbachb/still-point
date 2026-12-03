"use client";

import { useEffect, useRef, useState } from "react";
import { HABIT_COLORS, habitDays, type Habit, type HabitCompletion } from "@/lib/habits";
import { todayLocalIsoDate } from "@/lib/sessionCalendar";

const fieldStyle = { background: "var(--surface-1)", color: "var(--fg)", border: "1px solid var(--border-2)", borderRadius: 8, padding: "12px", font: "inherit" };
const buttonStyle = { ...fieldStyle, cursor: "pointer", minHeight: 44 };

async function request(path: string, method: string, body: unknown) {
  const response = await fetch(path, { method, headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || "Could not save your habit. Please retry.");
  return data;
}

export function HabitsView() {
  const [end, setEnd] = useState(todayLocalIsoDate);
  const [habits, setHabits] = useState<Habit[]>([]);
  const [completions, setCompletions] = useState<HabitCompletion[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [reload, setReload] = useState(0);
  const [busy, setBusy] = useState(false);
  const [name, setName] = useState("");
  const [color, setColor] = useState<string>(HABIT_COLORS[0]);
  const [editing, setEditing] = useState<string | null>(null);
  const scroller = useRef<HTMLDivElement>(null);
  const days = habitDays(end);
  const checked = new Set(completions.map(c => `${c.habitId}:${c.completionDate}`));

  useEffect(() => {
    let timeout: ReturnType<typeof setTimeout>;
    const refreshDay = () => {
      clearTimeout(timeout);
      setEnd(todayLocalIsoDate());
      const next = new Date();
      next.setHours(24, 0, 0, 0);
      timeout = setTimeout(refreshDay, Math.max(1000, next.getTime() - Date.now()));
    };
    refreshDay();
    document.addEventListener("visibilitychange", refreshDay);
    return () => { clearTimeout(timeout); document.removeEventListener("visibilitychange", refreshDay); };
  }, []);

  useEffect(() => {
    const controller = new AbortController();
    setLoading(true);
    setError(null);
    void fetch(`/api/habits?end=${end}`, { signal: controller.signal })
      .then(async response => {
        const data = await response.json();
        if (!response.ok) throw new Error(data.error || "Could not load your habits.");
        if (!Array.isArray(data.habits) || !Array.isArray(data.completions)) throw new Error("Could not load your habits.");
        if (controller.signal.aborted) return;
        setHabits(data.habits);
        setCompletions(data.completions);
        setLoading(false);
      }).catch(error => {
        if (controller.signal.aborted) return;
        setError(error instanceof Error ? error.message : "Could not load your habits.");
        setLoading(false);
      });
    return () => controller.abort();
  }, [end, reload]);

  useEffect(() => {
    if (!loading && scroller.current) scroller.current.scrollLeft = scroller.current.scrollWidth;
  }, [loading, end]);

  async function save() {
    setBusy(true); setError(null);
    try {
      const { habit } = await request(editing ? `/api/habits/${editing}` : "/api/habits", editing ? "PATCH" : "POST", { name, color });
      setHabits(old => editing ? old.map(h => h.id === editing ? habit : h) : [...old, habit]);
      setName(""); setEditing(null); setColor(HABIT_COLORS[0]);
    } catch (error) { setError(error instanceof Error ? error.message : "Could not save your habit."); }
    finally { setBusy(false); }
  }

  async function mark(habit: Habit, date: string) {
    const completed = !checked.has(`${habit.id}:${date}`);
    setBusy(true); setError(null);
    try {
      await request(`/api/habits/${habit.id}/completions`, "PUT", { date, completed });
      setCompletions(old => completed ? [...old, { habitId: habit.id, completionDate: date }] : old.filter(c => c.habitId !== habit.id || c.completionDate !== date));
    } catch (error) { setError(error instanceof Error ? error.message : "Could not save this day."); }
    finally { setBusy(false); }
  }

  async function archive(habit: Habit) {
    if (!window.confirm(`Archive “${habit.name}”? Its saved days will be kept.`)) return;
    setBusy(true); setError(null);
    try {
      await request(`/api/habits/${habit.id}`, "PATCH", { archived: true });
      setHabits(old => old.filter(h => h.id !== habit.id));
      if (editing === habit.id) { setEditing(null); setName(""); }
    } catch (error) { setError(error instanceof Error ? error.message : "Could not archive this habit."); }
    finally { setBusy(false); }
  }

  return <section aria-labelledby="habits-title" style={{ width: "100%", minWidth: 0, color: "var(--fg)", padding: "var(--s4)", boxSizing: "border-box" }}>
    <h1 id="habits-title" style={{ fontFamily: "var(--font-serif)", fontWeight: 400 }}>Daily habits</h1>
    <p style={{ color: "var(--fg-3)", lineHeight: 1.5 }}>Five weeks, one day at a time. Habit marks are separate from your meditation streak.</p>
    {error && <div role="alert" style={{ color: "var(--accent-danger)", marginBottom: 16 }}>{error} <button style={buttonStyle} disabled={busy} onClick={() => setReload(n => n + 1)}>Reload habits</button></div>}
    {loading ? <p role="status">Loading habits…</p> : <>
      {!habits.length ? <p>No habits yet. Add one below to begin.</p> :
        <div ref={scroller} role="region" aria-label="Habit calendar, scroll to see earlier days" tabIndex={0} style={{ overflowX: "auto", maxWidth: "100%", marginBottom: 24 }}>
          <table style={{ borderCollapse: "separate", borderSpacing: "2px 6px", fontFamily: "var(--font-mono)", fontSize: 11 }}>
            <caption style={{ textAlign: "left", padding: "8px 0", color: "var(--fg-3)" }}>Last 35 calendar days · through {end}</caption>
            <thead><tr><th scope="col" style={{ position: "sticky", left: 0, background: "rgb(var(--bg-rgb))", zIndex: 2 }}>Habit</th>{days.map(day => <th scope="col" key={day} style={{ fontWeight: 400, color: "var(--fg-3)", minWidth: 44 }}><span>{new Date(`${day}T00:00:00Z`).toLocaleDateString(undefined, { timeZone: "UTC", month: "short", day: "numeric" })}</span></th>)}</tr></thead>
            <tbody>{habits.map(habit => <tr key={habit.id}>
              <th scope="row" style={{ position: "sticky", left: 0, background: "rgb(var(--bg-rgb))", zIndex: 1, minWidth: 130, maxWidth: 180, textAlign: "left", paddingRight: 12 }}>
                <div style={{ overflowWrap: "anywhere" }}>{habit.name}</div>
                <button style={{ ...buttonStyle, padding: "4px 8px", fontSize: 11 }} disabled={busy} aria-label={`Edit ${habit.name}`} onClick={() => { setEditing(habit.id); setName(habit.name); setColor(habit.color); }}>Edit</button>{" "}
                <button style={{ ...buttonStyle, padding: "4px 8px", fontSize: 11 }} disabled={busy} aria-label={`Archive ${habit.name}`} onClick={() => void archive(habit)}>Archive</button>
              </th>
              {days.map(day => {
                const done = checked.has(`${habit.id}:${day}`);
                return <td key={day}><button type="button" aria-label={`${habit.name}, ${day}`} aria-pressed={done} disabled={busy} onClick={() => void mark(habit, day)} style={{ width: 44, height: 44, borderRadius: 6, border: `1px solid ${done ? habit.color : "var(--border-2)"}`, background: done ? habit.color : "var(--surface-1)", color: "#111", cursor: busy ? "wait" : "pointer", fontSize: 20 }}>{done ? "✓" : ""}</button></td>;
              })}
            </tr>)}</tbody>
          </table>
        </div>}
      <form onSubmit={e => { e.preventDefault(); void save(); }} style={{ display: "flex", flexWrap: "wrap", alignItems: "end", gap: 12, marginTop: 16 }}>
        <label style={{ display: "flex", flexDirection: "column", gap: 8 }}>Habit name<input required maxLength={100} value={name} onChange={e => setName(e.target.value)} style={{ ...fieldStyle, maxWidth: "100%", width: 220, boxSizing: "border-box" }} /></label>
        <label style={{ display: "flex", flexDirection: "column", gap: 8 }}>Color<input type="color" value={color} onChange={e => setColor(e.target.value)} style={{ ...fieldStyle, width: 56, height: 46, padding: 4 }} /></label>
        <button style={buttonStyle} disabled={busy || !name.trim()}>{busy ? "Saving…" : editing ? "Save habit" : "Add habit"}</button>
        {editing && <button type="button" style={buttonStyle} disabled={busy} onClick={() => { setEditing(null); setName(""); setColor(HABIT_COLORS[0]); }}>Cancel edit</button>}
      </form>
      <p style={{ fontSize: 12, color: "var(--fg-3)", lineHeight: 1.5, marginTop: 24 }}>To see this calendar when you open a new tab, set this page’s address in a new-tab extension. Keep your account signed in.</p>
    </>}
  </section>;
}
