"use client";

import { TIMER_DISPLAY_MODES, loadTimerDisplayMode, saveTimerDisplayMode, type TimerDisplayMode } from "@/lib/timerDisplayMode";

import { EncouragementSettings } from "./Encouragement";
import { loadCachedUser } from "@/lib/cachedUser";
import Link from "next/link";
import { useEffect, useState } from "react";
import { DeleteAccountSection } from "@/components/DeleteAccountSection";
import { api } from "@/lib/api";
import {
  MAX_USERNAME_LENGTH,
  USERNAME_ERROR,
  isValidUsername,
} from "@/lib/username";
import {
  DEFAULT_KEEP_SCREEN_AWAKE,
  isWakeLockSupported,
  loadWakeLockPrefs,
  saveWakeLockPrefs,
} from "@/lib/wakeLockPrefs";
import {
  BREATH_KEY_BINDINGS,
  breathKeyBindingLabel,
  loadBreathKeyBinding,
  saveBreathKeyBinding,
  type BreathKeyBinding,
} from "@/lib/breathKeyBinding";
import {
  loadTrackingControlPrefs,
  saveHideDistractionHyperfocusControls,
} from "@/lib/trackingControlPrefs";
import {
  THEME_LABELS,
  THEME_PREFERENCES,
  type ThemePreference,
} from "@/lib/theme";
import { useThemePreference } from "@/lib/useThemePreference";
import {
  DEFAULT_DISPLAY_PREFS,
  loadDisplayPrefs,
  saveDisplayPrefs,
  type DisplayPrefs,
} from "@/lib/displayPrefs";

/** #75: session-screen components that can be hidden from the Session screen group. */
const SESSION_SCREEN_TOGGLES: ReadonlyArray<{
  key: "showBlockGrid" | "showProgressBar" | "showMindStateBar";
  label: string;
  description: string;
}> = [
  {
    key: "showBlockGrid",
    label: "Block grid",
    description: "The row of boxes that fills as the sit runs.",
  },
  {
    key: "showProgressBar",
    label: "Progress bar",
    description: "The thin bar that fills across each minute.",
  },
  {
    key: "showMindStateBar",
    label: "Mind state bar",
    description: "The timeline of your mind state across the sit.",
  },
];

type User = {
  id: string;
  email: string;
  username: string;
  isPublic: boolean;
  currentDay: number;
  /** #88: opt-in pre-session aphorism shown on Home. */
  aphorismsEnabled: boolean;
};

type SettingsViewProps = {
  user: User;
  onTogglePublic: (isPublic: boolean) => void;
  onToggleAphorisms: (aphorismsEnabled: boolean) => void;
  onUsernameChange: (username: string) => void;
  onLogout: () => void;
};

export function SettingsView({
  user,
  onTogglePublic,
  onToggleAphorisms,
  onUsernameChange,
  onLogout,
}: SettingsViewProps) {
  const [toggling, setToggling] = useState(false);
  const [togglingAphorisms, setTogglingAphorisms] = useState(false);
  const theme = useThemePreference();
  // `wakeLockSupported` stays false during SSR/hydration, so the Session card
  // only appears after mount — by which point the same effect has already read
  // the stored pref (#317). The seed mirrors the #730 opt-out default so the
  // toggle never renders in a state the pref module would not resolve to.
  const [wakeLockSupported, setWakeLockSupported] = useState(false);
  const [keepScreenAwake, setKeepScreenAwake] = useState(DEFAULT_KEEP_SCREEN_AWAKE);
  const [breathKeyBinding, setBreathKeyBinding] = useState<BreathKeyBinding>("Space");
  const [hideDistractionHyperfocusControls, setHideDistractionHyperfocusControls] = useState(false);
  // #75: Session screen group. Seeded with defaults so SSR matches; loaded in the effect below.
  const [timerDisplayMode, setTimerDisplayMode] = useState<TimerDisplayMode>("number-blocks");
  const [sessionScreenPrefs, setSessionScreenPrefs] = useState<DisplayPrefs>(DEFAULT_DISPLAY_PREFS);
  const [editingUsername, setEditingUsername] = useState(false);
  const [usernameInput, setUsernameInput] = useState(user.username);
  const [savingUsername, setSavingUsername] = useState(false);
  const [usernameError, setUsernameError] = useState<string | null>(null);
  const [usernameSuccess, setUsernameSuccess] = useState<string | null>(null);

  const beginEditUsername = () => {
    setUsernameInput(user.username);
    setUsernameError(null);
    setUsernameSuccess(null);
    setEditingUsername(true);
  };

  const cancelEditUsername = () => {
    setEditingUsername(false);
    setUsernameError(null);
    setUsernameInput(user.username);
  };

  // A successful response can arrive after a different tab signed out or
  // switched accounts. Do not write the old user back to the shared cache.
  const patchSettings = async (patch: Partial<Pick<User, "username" | "isPublic" | "aphorismsEnabled">>) => {
    const before = loadCachedUser()?.id;
    const response = await fetch("/api/settings", {
      method: "PATCH",
      headers: { "Content-Type": "application/json", "X-Expected-User-Id": user.id },
      body: JSON.stringify(patch),
    });
    const data = await response.json().catch(() => ({}));
    const after = loadCachedUser()?.id;
    if (after !== before || (after && after !== user.id)) return null;
    if (response.ok && data?.user?.id !== user.id) return null;
    return { ok: response.ok, data };
  };

  const handleSaveUsername = async () => {
    const trimmed = usernameInput.trim();
    setUsernameError(null);
    setUsernameSuccess(null);

    if (trimmed === user.username) {
      setEditingUsername(false);
      return;
    }
    if (!isValidUsername(trimmed)) {
      setUsernameError(USERNAME_ERROR);
      return;
    }

    setSavingUsername(true);
    try {
      const res = await patchSettings({ username: trimmed });
      if (!res) return;
      const { data } = res;
      if (!res.ok) {
        setUsernameError(data?.error ?? "Could not update username");
        return;
      }
      const updated = data?.user?.username ?? trimmed;
      onUsernameChange(updated);
      setUsernameInput(updated);
      setEditingUsername(false);
      setUsernameSuccess("Username updated");
    } catch {
      setUsernameError("Could not update username");
    } finally {
      setSavingUsername(false);
    }
  };

  const handleToggle = async () => {
    setToggling(true);
    try {
      const res = await patchSettings({ isPublic: !user.isPublic });
      if (res?.ok) {
        onTogglePublic(!user.isPublic);
      }
    } catch {
      // silent fail
    } finally {
      setToggling(false);
    }
  };

  const handleAphorismsToggle = async () => {
    setTogglingAphorisms(true);
    try {
      const res = await patchSettings({ aphorismsEnabled: !user.aphorismsEnabled });
      if (res?.ok) {
        onToggleAphorisms(!user.aphorismsEnabled);
      }
    } catch {
      // silent fail
    } finally {
      setTogglingAphorisms(false);
    }
  };

  useEffect(() => {
    setWakeLockSupported(isWakeLockSupported());
    setKeepScreenAwake(loadWakeLockPrefs().keepScreenAwakeDuringSession);
    setBreathKeyBinding(loadBreathKeyBinding());
    setHideDistractionHyperfocusControls(
      loadTrackingControlPrefs().hideDistractionHyperfocusControls,
    );
    setSessionScreenPrefs(loadDisplayPrefs());
    setTimerDisplayMode(loadTimerDisplayMode());
  }, []);

  const handleSessionScreenToggle = (key: (typeof SESSION_SCREEN_TOGGLES)[number]["key"]) => {
    // Fresh read-modify-write so the session's own display toggles are not clobbered.
    const current = loadDisplayPrefs();
    const shown = key === "showBlockGrid" && timerDisplayMode !== "carrier" && timerDisplayMode !== "ambient-fill" ? timerDisplayMode !== "number" : current[key];
    const next = { ...current, [key]: !shown };
    saveDisplayPrefs(next);
    if (key === "showBlockGrid" && timerDisplayMode !== "carrier" && timerDisplayMode !== "ambient-fill") {
      const mode = next.showBlockGrid ? (timerDisplayMode === "blocks" ? "blocks" : "number-blocks") : "number";
      saveTimerDisplayMode(mode); setTimerDisplayMode(mode);
    }
    setSessionScreenPrefs(loadDisplayPrefs());
  };

  const handleKeepScreenAwakeToggle = () => {
    const next = !keepScreenAwake;
    setKeepScreenAwake(next);
    saveWakeLockPrefs({ keepScreenAwakeDuringSession: next });
  };

  const handleBreathKeyBindingChange = (binding: BreathKeyBinding) => {
    setBreathKeyBinding(binding);
    saveBreathKeyBinding(binding);
  };

  const handleHideDistractionHyperfocusControlsToggle = () => {
    const next = !hideDistractionHyperfocusControls;
    setHideDistractionHyperfocusControls(next);
    saveHideDistractionHyperfocusControls(next);
  };

  // #1247: sign out locally first. `onLogout` (`useAuthBootstrap.signOut`)
  // clears the identity and sends the server logout best-effort, so this works
  // with no network and a double tap only repeats the same sign-out.
  const handleLogout = () => {
    onLogout();
  };

  return (
    <div style={{
      display: "flex", flexDirection: "column", alignItems: "center",
      gap: "32px", animation: "fadeIn 0.6s ease",
      width: "100%", maxWidth: "min(400px, calc(100vw - 40px))",
    }}>
      <h2 style={{
        fontSize: "28px", fontWeight: 300, fontStyle: "italic", margin: 0,
        fontFamily: "var(--font-serif)",
        color: "var(--fg)",
      }}>
        Settings
      </h2>

      <div style={{ width: "100%", display: "flex", flexDirection: "column", gap: "16px" }}>
        {/* User info */}
        <div style={{
          padding: "16px 20px",
          background: "var(--surface-1)",
          borderRadius: "10px",
          display: "flex", flexDirection: "column", gap: "8px",
        }}>
          <div style={{
            fontFamily: "var(--font-mono)",
            fontSize: "11px", color: "var(--fg-4)",
            letterSpacing: "0.12em", textTransform: "uppercase",
          }}>
            ACCOUNT
          </div>
          {editingUsername ? (
            <div style={{ display: "flex", flexDirection: "column", gap: "8px" }}>
              <input
                type="text"
                value={usernameInput}
                onChange={(e) => setUsernameInput(e.target.value)}
                disabled={savingUsername}
                autoFocus
                aria-label="Username"
                aria-invalid={usernameError !== null}
                maxLength={MAX_USERNAME_LENGTH}
                style={{
                  fontFamily: "var(--font-serif)",
                  fontSize: "16px", color: "var(--fg)",
                  background: "var(--surface-2)",
                  border: "1px solid var(--border-3)",
                  borderRadius: "6px",
                  padding: "6px 10px",
                  outline: "none",
                }}
              />
              <div style={{ display: "flex", gap: "8px" }}>
                <button
                  type="button"
                  onClick={handleSaveUsername}
                  disabled={savingUsername}
                  style={{
                    background: "none",
                    border: "1px solid var(--border-3)",
                    color: "var(--fg)",
                    fontFamily: "var(--font-mono)",
                    fontSize: "11px", letterSpacing: "0.12em",
                    textTransform: "uppercase", padding: "6px 12px",
                    borderRadius: "6px",
                    cursor: savingUsername ? "not-allowed" : "pointer",
                  }}
                >
                  {savingUsername ? "saving…" : "save"}
                </button>
                <button
                  type="button"
                  onClick={cancelEditUsername}
                  disabled={savingUsername}
                  style={{
                    background: "none",
                    border: "1px solid var(--border-3)",
                    color: "var(--fg-3)",
                    fontFamily: "var(--font-mono)",
                    fontSize: "11px", letterSpacing: "0.12em",
                    textTransform: "uppercase", padding: "6px 12px",
                    borderRadius: "6px",
                    cursor: savingUsername ? "not-allowed" : "pointer",
                  }}
                >
                  cancel
                </button>
              </div>
              {usernameError && (
                <div
                  role="alert"
                  style={{
                    fontFamily: "var(--font-mono)",
                    fontSize: "11px",
                    color: "var(--accent-danger-muted)",
                  }}
                >
                  {usernameError}
                </div>
              )}
            </div>
          ) : (
            <div style={{
              display: "flex", alignItems: "center", justifyContent: "space-between",
              gap: "12px",
            }}>
              <div style={{
                fontFamily: "var(--font-serif)",
                fontSize: "16px", color: "var(--fg)",
              }}>
                {user.username}
              </div>
              <button
                type="button"
                onClick={beginEditUsername}
                aria-label="Edit username"
                style={{
                  background: "none",
                  border: "1px solid var(--border-3)",
                  color: "var(--fg-3)",
                  fontFamily: "var(--font-mono)",
                  fontSize: "10px", letterSpacing: "0.12em",
                  textTransform: "uppercase", padding: "4px 10px",
                  borderRadius: "6px", cursor: "pointer",
                }}
              >
                edit
              </button>
            </div>
          )}
          {usernameSuccess && !editingUsername && (
            <div
              role="status"
              style={{
                fontFamily: "var(--font-mono)",
                fontSize: "11px",
                color: "var(--accent-green)",
              }}
            >
              {usernameSuccess}
            </div>
          )}
          <div style={{
            fontFamily: "var(--font-mono)",
            fontSize: "12px", color: "var(--fg-3)",
          }}>
            {user.email}
          </div>
        </div>

        <Link
          href="/app/settings/notifications"
          style={{
            padding: "16px 20px",
            background: "var(--surface-1)",
            borderRadius: "10px",
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            textDecoration: "none",
            color: "inherit",
          }}
        >
          <div>
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "12px",
              color: "var(--fg)",
              marginBottom: "4px",
            }}
            >
              Notifications
            </div>
            <div style={{
              fontFamily: "var(--font-serif)",
              fontSize: "13px",
              fontStyle: "italic",
              color: "var(--fg-3)",
            }}
            >
              Push, reminders, quiet hours, and social alerts
            </div>
          </div>
          <span style={{
            fontFamily: "var(--font-mono)",
            fontSize: "14px",
            color: "var(--fg-4)",
          }}
          >
            →
          </span>
        </Link>

        {/* Session: keep screen awake (hidden when the Wake Lock API is unsupported) */}
        {wakeLockSupported && (
          <div style={{
            padding: "16px 20px",
            background: "var(--surface-1)",
            borderRadius: "10px",
            display: "flex", alignItems: "center", justifyContent: "space-between",
          }}>
            <div>
              <div style={{
                fontFamily: "var(--font-mono)",
                fontSize: "12px", color: "var(--fg)", marginBottom: "4px",
              }}>
                Keep screen on during session
              </div>
              <div style={{
                fontFamily: "var(--font-serif)",
                fontSize: "13px", fontStyle: "italic",
                color: "var(--fg-3)",
              }}>
                On by default: the screen stays awake while a sit timer is
                running. Turn it off to let the screen sleep as usual.
              </div>
            </div>
            <button
              type="button"
              aria-label={
                keepScreenAwake
                  ? "Disable keeping screen on during session"
                  : "Enable keeping screen on during session"
              }
              aria-pressed={keepScreenAwake}
              onClick={handleKeepScreenAwakeToggle}
              style={{
                width: "48px", height: "26px",
                borderRadius: "13px", border: "none",
                background: keepScreenAwake
                  ? "var(--accent-green-bg)"
                  : "var(--surface-3)",
                position: "relative", cursor: "pointer",
                transition: "background 0.3s",
                flexShrink: 0, marginLeft: "16px",
              }}
            >
              <div style={{
                width: "20px", height: "20px",
                borderRadius: "10px",
                background: keepScreenAwake ? "var(--accent-green)" : "var(--border-3)",
                position: "absolute", top: "3px",
                left: keepScreenAwake ? "25px" : "3px",
                transition: "all 0.3s",
              }} />
            </button>
          </div>
        )}

        {/* #29: light / dark / system theme. System (the default) follows the OS. */}
        <div style={{
          padding: "16px 20px",
          background: "var(--surface-1)",
          borderRadius: "10px",
          display: "flex", flexDirection: "column", gap: "12px",
        }}>
          <div style={{
            fontFamily: "var(--font-mono)",
            fontSize: "11px", color: "var(--fg-4)",
            letterSpacing: "0.12em", textTransform: "uppercase",
          }}>
            THEME
          </div>
          <div
            role="radiogroup"
            aria-label="Theme"
            style={{ display: "flex", gap: "8px" }}
          >
            {THEME_PREFERENCES.map((option: ThemePreference, index) => {
              const selected = theme.preference === option;
              return (
                <button
                  key={option}
                  type="button"
                  role="radio"
                  aria-checked={selected}
                  // Roving tabIndex: Tab reaches only the selected option; arrows move within the group.
                  tabIndex={selected ? 0 : -1}
                  onClick={() => theme.setPreference(option)}
                  onKeyDown={(event) => {
                    const step =
                      event.key === "ArrowRight" || event.key === "ArrowDown" ? 1
                      : event.key === "ArrowLeft" || event.key === "ArrowUp" ? -1
                      : 0;
                    if (step === 0) return;
                    event.preventDefault();
                    const count = THEME_PREFERENCES.length;
                    const nextIndex = (index + step + count) % count;
                    theme.setPreference(THEME_PREFERENCES[nextIndex]);
                    event.currentTarget.parentElement
                      ?.querySelectorAll<HTMLButtonElement>('[role="radio"]')[nextIndex]
                      ?.focus();
                  }}
                  style={{
                    flex: 1,
                    background: selected ? "var(--surface-3)" : "none",
                    border: `1px solid ${selected ? "var(--border-3)" : "var(--border-2)"}`,
                    color: selected ? "var(--fg)" : "var(--fg-3)",
                    fontFamily: "var(--font-mono)",
                    fontSize: "11px", letterSpacing: "0.12em",
                    textTransform: "uppercase", padding: "8px 10px",
                    borderRadius: "6px", cursor: "pointer",
                    transition: "background-color 0.2s ease, border-color 0.2s ease",
                  }}
                >
                  {THEME_LABELS[option]}
                </button>
              );
            })}
          </div>
          {theme.preference === "system" && (
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "11px", color: "var(--fg-4)",
            }}>
              Following your device: {theme.resolved}
            </div>
          )}
        </div>

        {/* #186: hide distraction/hyperfocus hold cluster during sessions */}
        <div style={{
          padding: "16px 20px",
          background: "var(--surface-1)",
          borderRadius: "10px",
          display: "flex", alignItems: "center", justifyContent: "space-between",
        }}>
          <div>
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "12px", color: "var(--fg)", marginBottom: "4px",
            }}>
              Hide distraction &amp; hyperfocus controls
            </div>
            <div style={{
              fontFamily: "var(--font-serif)",
              fontSize: "13px", fontStyle: "italic",
              color: "var(--fg-3)",
            }}>
              Remove hold buttons and keyboard shortcuts during sessions. The timer is unchanged.
            </div>
          </div>
          <button
            type="button"
            aria-label={
              hideDistractionHyperfocusControls
                ? "Show distraction and hyperfocus controls during sessions"
                : "Hide distraction and hyperfocus controls during sessions"
            }
            aria-pressed={hideDistractionHyperfocusControls}
            onClick={handleHideDistractionHyperfocusControlsToggle}
            style={{
              width: "48px", height: "26px",
              borderRadius: "13px", border: "none",
              background: hideDistractionHyperfocusControls
                ? "var(--accent-green-bg)"
                : "var(--surface-3)",
              position: "relative", cursor: "pointer",
              transition: "background 0.3s",
              flexShrink: 0, marginLeft: "16px",
            }}
          >
            <div style={{
              width: "20px", height: "20px",
              borderRadius: "10px",
              background: hideDistractionHyperfocusControls ? "var(--accent-green)" : "var(--border-3)",
              position: "absolute", top: "3px",
              left: hideDistractionHyperfocusControls ? "25px" : "3px",
              transition: "all 0.3s",
            }} />
          </button>
        </div>

        <EncouragementSettings key={user.id} ownerId={user.id} />

        {/* #75: Session screen group. Minimal view (#669) overrides these on the session screen. */}
        <div role="group" aria-labelledby="session-screen-heading" style={{ display: "flex", flexDirection: "column", gap: "8px" }}>
          <div
            id="session-screen-heading"
            style={{
              fontFamily: "var(--font-mono)",
              fontSize: "11px", color: "var(--fg-4)",
              letterSpacing: "0.1em", textTransform: "uppercase",
              padding: "0 4px",
            }}
          >
            Session screen
          </div>
          <label style={{ padding: 16, background: "var(--surface-1)", borderRadius: 10, display: "flex", flexDirection: "column", gap: 8 }}>
            Timer display
            <select aria-label="Timer display" value={timerDisplayMode} onChange={event => {
              const mode = event.target.value as TimerDisplayMode;
              saveTimerDisplayMode(mode); setTimerDisplayMode(mode); setSessionScreenPrefs(loadDisplayPrefs());
            }} style={{ minHeight: 44, padding: 8, background: "var(--surface-1)", color: "var(--fg)", border: "1px solid var(--border-2)", borderRadius: 8 }}>
              {TIMER_DISPLAY_MODES.map(mode => <option key={mode.id} value={mode.id}>{mode.label}</option>)}
            </select>
            <span style={{ color: "var(--fg-3)", fontSize: 13 }}>{TIMER_DISPLAY_MODES.find(mode => mode.id === timerDisplayMode)?.description}</span>
            <span style={{ color: "var(--fg-3)", fontSize: 13 }}>Saved in this browser for your next sit. Minimal view always shows a number.</span>
          </label>
          {SESSION_SCREEN_TOGGLES.map(({ key, label, description }) => {
            const shown = key === "showBlockGrid" && timerDisplayMode !== "carrier" && timerDisplayMode !== "ambient-fill" ? timerDisplayMode !== "number" : sessionScreenPrefs[key];
            return (
              <div key={key} style={{
                padding: "16px 20px",
                background: "var(--surface-1)",
                borderRadius: "10px",
                display: "flex", alignItems: "center", justifyContent: "space-between",
              }}>
                <div>
                  <div style={{
                    fontFamily: "var(--font-mono)",
                    fontSize: "12px", color: "var(--fg)", marginBottom: "4px",
                  }}>
                    {label}
                  </div>
                  <div style={{
                    fontFamily: "var(--font-serif)",
                    fontSize: "13px", fontStyle: "italic",
                    color: "var(--fg-3)",
                  }}>
                    {description}
                  </div>
                </div>
                <button
                  type="button"
                  aria-label={shown ? `Hide ${label.toLowerCase()} on session screen` : `Show ${label.toLowerCase()} on session screen`}
                  aria-pressed={shown}
                  onClick={() => handleSessionScreenToggle(key)}
                  style={{
                    width: "48px", height: "26px",
                    borderRadius: "13px", border: "none",
                    background: shown ? "var(--accent-green-bg)" : "var(--surface-3)",
                    position: "relative", cursor: "pointer",
                    transition: "background 0.3s",
                    flexShrink: 0, marginLeft: "16px",
                  }}
                >
                  <div style={{
                    width: "20px", height: "20px",
                    borderRadius: "10px",
                    background: shown ? "var(--accent-green)" : "var(--border-3)",
                    position: "absolute", top: "3px",
                    left: shown ? "25px" : "3px",
                    transition: "all 0.3s",
                  }} />
                </button>
              </div>
            );
          })}
        </div>

        {/* Breath counting: key binding (#376) */}
        <div style={{
          padding: "16px 20px",
          background: "var(--surface-1)",
          borderRadius: "10px",
          display: "flex", alignItems: "center", justifyContent: "space-between",
          gap: "16px",
        }}>
          <div>
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "12px", color: "var(--fg)", marginBottom: "4px",
            }}>
              Breath counting key
            </div>
            <div style={{
              fontFamily: "var(--font-serif)",
              fontSize: "13px", fontStyle: "italic",
              color: "var(--fg-3)",
            }}>
              Key that registers a breath during a breath-counting session
            </div>
          </div>
          <div
            role="radiogroup"
            aria-label="Breath counting key binding"
            style={{ display: "flex", gap: "8px", flexShrink: 0 }}
          >
            {BREATH_KEY_BINDINGS.map((binding) => {
              const selected = breathKeyBinding === binding;
              return (
                <button
                  key={binding}
                  type="button"
                  role="radio"
                  aria-checked={selected}
                  onClick={() => handleBreathKeyBindingChange(binding)}
                  style={{
                    fontFamily: "var(--font-mono)",
                    fontSize: "11px",
                    letterSpacing: "0.08em",
                    padding: "8px 14px",
                    borderRadius: "999px",
                    cursor: "pointer",
                    whiteSpace: "nowrap",
                    border: selected
                      ? "1px solid var(--accent-green-border)"
                      : "1px solid var(--border-2)",
                    background: selected ? "var(--accent-green-bg-subtle)" : "transparent",
                    color: selected ? "var(--accent-green-text)" : "var(--fg-2)",
                    transition: "all 0.2s",
                  }}
                >
                  {breathKeyBindingLabel(binding)}
                </button>
              );
            })}
          </div>
        </div>

        {/* Public board toggle */}
        <div style={{
          padding: "16px 20px",
          background: "var(--surface-1)",
          borderRadius: "10px",
          display: "flex", alignItems: "center", justifyContent: "space-between",
        }}>
          <div>
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "12px", color: "var(--fg)", marginBottom: "4px",
            }}>
              Public Board
            </div>
            <div style={{
              fontFamily: "var(--font-serif)",
              fontSize: "13px", fontStyle: "italic",
              color: "var(--fg-3)",
            }}>
              Show your stats alongside other practitioners
            </div>
          </div>
          <button
            type="button"
            aria-label={user.isPublic ? "Disable public board" : "Enable public board"}
            aria-pressed={user.isPublic}
            onClick={handleToggle}
            disabled={toggling}
            style={{
              width: "48px", height: "26px",
              borderRadius: "13px", border: "none",
              background: user.isPublic
                ? "var(--accent-green-bg)"
                : "var(--surface-3)",
              position: "relative", cursor: "pointer",
              transition: "background 0.3s",
              flexShrink: 0, marginLeft: "16px",
            }}
          >
            <div style={{
              width: "20px", height: "20px",
              borderRadius: "10px",
              background: user.isPublic ? "var(--accent-green)" : "var(--border-3)",
              position: "absolute", top: "3px",
              left: user.isPublic ? "25px" : "3px",
              transition: "all 0.3s",
            }} />
          </button>
        </div>

        {/* Aphorisms toggle (#88) */}
        <div style={{
          padding: "16px 20px",
          background: "var(--surface-1)",
          borderRadius: "10px",
          display: "flex", alignItems: "center", justifyContent: "space-between",
        }}>
          <div>
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "12px", color: "var(--fg)", marginBottom: "4px",
            }}>
              Aphorisms
            </div>
            <div style={{
              fontFamily: "var(--font-serif)",
              fontSize: "13px", fontStyle: "italic",
              color: "var(--fg-3)",
            }}>
              Show a short meditation quote before each session
            </div>
          </div>
          <button
            type="button"
            aria-label={user.aphorismsEnabled ? "Disable aphorisms" : "Enable aphorisms"}
            aria-pressed={user.aphorismsEnabled}
            onClick={handleAphorismsToggle}
            disabled={togglingAphorisms}
            style={{
              width: "48px", height: "26px",
              borderRadius: "13px", border: "none",
              background: user.aphorismsEnabled
                ? "var(--accent-green-bg)"
                : "var(--surface-3)",
              position: "relative", cursor: "pointer",
              transition: "background 0.3s",
              flexShrink: 0, marginLeft: "16px",
            }}
          >
            <div style={{
              width: "20px", height: "20px",
              borderRadius: "10px",
              background: user.aphorismsEnabled ? "var(--accent-green)" : "var(--border-3)",
              position: "absolute", top: "3px",
              left: user.aphorismsEnabled ? "25px" : "3px",
              transition: "all 0.3s",
            }} />
          </button>
        </div>

        {/* Logout */}
        <button
          type="button"
          onClick={handleLogout}
          style={{
            background: "none",
            border: "1px solid var(--accent-danger-border-subtle)",
            color: "var(--accent-danger-muted)",
            fontFamily: "var(--font-mono)",
            fontSize: "11px", letterSpacing: "0.12em",
            textTransform: "uppercase", padding: "12px",
            borderRadius: "8px", cursor: "pointer",
            transition: "all 0.3s", marginTop: "8px",
          }}
        >
          log out
        </button>

        <DeleteAccountSection
          key={user.id}
          ownerId={user.id}
          onDeleted={async () => {
            try {
              await api.logout();
            } catch {
              // Best effort; account deletion already invalidates auth server-side.
            }
            onLogout();
          }}
        />

        <AppVersionFooter />
      </div>
    </div>
  );
}

function AppVersionFooter() {
  const version = process.env.NEXT_PUBLIC_APP_VERSION?.trim() ?? "";
  const buildSha = process.env.NEXT_PUBLIC_BUILD_SHA?.trim() ?? "";
  if (!version && !buildSha) return null;

  const label =
    version && buildSha
      ? `v${version} (${buildSha})`
      : version
        ? `v${version}`
        : buildSha;

  return (
    <p
      style={{
        margin: "24px 0 0",
        padding: 0,
        textAlign: "center",
        fontFamily: "var(--font-mono)",
        fontSize: "10px",
        letterSpacing: "0.04em",
        color: "var(--fg-4)",
        userSelect: "none",
      }}
    >
      {label}
    </p>
  );
}
