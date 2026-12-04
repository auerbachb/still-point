"use client";

import { useState, useEffect } from "react";
import { MindStateBar } from "./MindStateBar";
import type { SoundPrefs } from "@/lib/audio";
import { buildBlocks, countdownSeconds, usesMinuteBlocks, type BlockDef } from "@/lib/blockTimerGrid";
import { loadDisplayPrefs, saveDisplayPrefs } from "@/lib/displayPrefs";
import { resolveSessionComponentVisibility } from "@/lib/sessionComponentVisibility";
import { useElapsedClock, type SyncClock } from "@/lib/useElapsedClock";
import { useIsMobile } from "@/lib/useIsMobile";
import { useSessionCues } from "@/lib/useSessionCues";
import { loadTimerDisplayMode, saveTimerDisplayMode, resolvedTimerDisplayMode, TIMER_DISPLAY_MODES, type TimerDisplayMode } from "@/lib/timerDisplayMode";
import { AmbientFill, SandCarrier } from "./SandCarrier";

type BlockTimerProps = {
  totalSeconds: number;
  onComplete: () => void;
  isActive: boolean;
  mindState: string;
  mindStateLog: Array<{ time: number; state: string }>;
  onElapsedChange?: (elapsed: number) => void;
  onSoundPlaybackBlocked?: () => void;
  /** Fires when a failed sound plays after the automatic resume retry succeeds. */
  onSoundPlaybackResumed?: () => void;
  soundPrefs?: SoundPrefs;
  /**
   * When set, elapsed time is driven by the parent (e.g. server-synced buddy session).
   * Sounds and block fill still run from this value; local wall-clock interval is disabled.
   */
  controlledElapsed?: number;
  /**
   * Buddy / server-synced: same 50ms smooth updates as solo, using server timestamps from polls.
   * When set, takes precedence over `controlledElapsed`.
   */
  syncClock?: SyncClock;
  /**
   * #669 "just the timer": render the numeric countdown alone — no mind-state bar,
   * progress bar, block grid, or show/hide toggle. The clock, sounds, and
   * completion callback are unaffected, so the sit runs exactly as it does in the
   * full view.
   */
  minimal?: boolean;
};

/**
 * The countdown a sit is watched on: the digits, the mind-state and minute
 * progress bars, and the block grid.
 *
 * #732: rendering only. The clocks live in `useElapsedClock`, what the sit
 * plays and when in `useSessionCues` / `sessionCues.ts`, and the grid layout in
 * `blockTimerGrid.ts`.
 */
export function BlockTimer({
  totalSeconds,
  onComplete,
  isActive,
  mindState,
  mindStateLog,
  onElapsedChange,
  onSoundPlaybackBlocked,
  onSoundPlaybackResumed,
  soundPrefs,
  controlledElapsed,
  syncClock,
  minimal = false,
}: BlockTimerProps) {
  const isMobile = useIsMobile();
  const [displayMode, setDisplayMode] = useState(loadTimerDisplayMode);
  const chooseMode = (mode: TimerDisplayMode) => { setDisplayMode(mode); saveTimerDisplayMode(mode); };
  const mode = resolvedTimerDisplayMode(displayMode, minimal, syncClock !== undefined || controlledElapsed !== undefined);
  const showTimer = mode !== "blocks";
  const [sandScene, setSandScene] = useState(() => loadDisplayPrefs().sandScene);
  const sandMode = displayMode === "carrier";
  // #75: optional components follow the saved toggles; minimal view hides them all.
  const [sessionPrefs] = useState(loadDisplayPrefs);
  const visible = resolveSessionComponentVisibility(sessionPrefs, minimal);
  if (!minimal && mode !== "carrier" && mode !== "ambient-fill") visible.blockGrid = mode !== "number";
  // #662: the sand animation is a solo-sit option; buddy sits (server-synced clocks) keep digits.
  const sandAvailable = !minimal && syncClock === undefined && controlledElapsed === undefined;
  const sandVisible = sandAvailable && sandMode;
  const visualVisible = sandAvailable && (mode === "carrier" || mode === "ambient-fill");
  const blockSize = isMobile ? 56 : 75;
  const blockLabelSize = isMobile ? 13 : 17;
  const blockGap = 11;

  const cues = useSessionCues({
    isActive,
    soundPrefs,
    onSoundPlaybackBlocked,
    onSoundPlaybackResumed,
  });
  const elapsed = useElapsedClock({
    totalSeconds,
    isActive,
    controlledElapsed,
    syncClock,
    onComplete,
    onElapsedChange,
    cues,
  });

  useEffect(() => {
    // Read-modify-write so the #75 component toggles saved from Settings survive.
    saveDisplayPrefs({ ...loadDisplayPrefs(), showTimer, sandAnimation: sandMode, sandScene });
  }, [showTimer, sandMode, sandScene]);

  const useMinuteBlocks = usesMinuteBlocks(totalSeconds);
  const blocks = buildBlocks(totalSeconds);
  const minuteBlocks = blocks.filter(b => b.type === "minute");
  const secondBlocks = blocks.filter(b => b.type === "second");

  const shownSeconds = countdownSeconds(elapsed, totalSeconds);
  const minutes = Math.floor(shownSeconds / 60);
  const seconds = shownSeconds % 60;
  const remainingLabel = `${minutes} ${minutes === 1 ? "minute" : "minutes"} ${seconds} ${seconds === 1 ? "second" : "seconds"} remaining`;

  const renderBlock = (block: BlockDef) => {
    const blockEnd = block.startTime + block.duration;
    const isFilled = elapsed >= blockEnd;
    const isCurrent = elapsed >= block.startTime && elapsed < blockEnd && elapsed < totalSeconds;
    const progress = isCurrent ? (elapsed - block.startTime) / block.duration : isFilled ? 1 : 0;

    return (
      <div
        key={`${block.type}-${block.startTime}`}
        data-testid="timer-block"
        data-state={isFilled ? "filled" : isCurrent ? "current" : "empty"}
        style={{
        width: `${blockSize}px`, height: `${blockSize}px`, borderRadius: "10px",
        position: "relative", overflow: "hidden",
        border: `1px solid ${isFilled ? "var(--accent-green-border)" : isCurrent ? "var(--accent-amber-border)" : "var(--border-1)"}`,
        background: "var(--surface-1)",
        transition: "border-color 0.5s",
      }}>
        <div
          data-testid="timer-block-fill"
          style={{
          position: "absolute", bottom: 0, left: 0, right: 0,
          height: `${progress * 100}%`,
          background: isFilled
            ? "linear-gradient(to top, var(--accent-green), var(--accent-green-end))"
            : "linear-gradient(to top, var(--accent-amber), var(--accent-amber-end))",
          transition: isFilled ? "height 0.3s" : "none",
          opacity: isFilled ? 0.85 : 0.7,
        }} />
        <div
          data-testid="timer-block-label"
          style={{
          position: "absolute", inset: 0,
          display: "flex", alignItems: "center", justifyContent: "center",
          fontSize: `${blockLabelSize}px`,
          fontFamily: "var(--font-mono)",
          color: isFilled
            ? "var(--overlay-text)"
            : isCurrent
              ? "var(--block-label-current, var(--fg-4))"
              : "var(--fg-4)",
          fontWeight: 500, zIndex: 1,
        }}>
          {block.label}
        </div>
        {isCurrent && (
          <div style={{
            position: "absolute", inset: "-1px", borderRadius: "10px",
            border: "1px solid var(--accent-amber-dim)",
            animation: "pulse 2s ease-in-out infinite",
          }} />
        )}
      </div>
    );
  };

  const boxesAreaMaxPx = 6 * blockSize + blockGap * 5;
  const boxesAreaViewportInset = boxesAreaMaxPx > 500 ? 24 : 40;
  const boxesAreaWidth = `min(${boxesAreaMaxPx}px, calc(100vw - ${boxesAreaViewportInset}px))`;

  // #669: minimal view *is* the countdown, so the "hide numerical timer" display
  // preference is bypassed while minimal — honouring it there would leave a blank
  // screen with no way to read the sit. The stored preference is left untouched.
  const digitsVisible = minimal || showTimer;

  return (
    <div style={{ display: "flex", flexDirection: "column", alignItems: "center", gap: isMobile ? "18px" : "32px" }}>
      <div
        style={{
          width: minimal ? "calc(100vw - 32px)" : "min(560px, calc(100vw - 24px))",
          containerType: minimal ? "inline-size" : undefined,
          position: "relative",
          display: "flex",
          justifyContent: "center",
          alignItems: "center",
        }}
      >
        {visualVisible ? (
          // #662: the inset keeps the carrier and piles clear of the side "sand" toggle.
          <div data-session-timer-sand={sandVisible ? true : undefined} data-session-timer-visual style={{ width: "100%", position: "relative", paddingInline: "72px" }}>
            {mode === "ambient-fill" ? <AmbientFill elapsed={elapsed} totalSeconds={totalSeconds} />
              : <SandCarrier elapsed={elapsed} totalSeconds={totalSeconds} scene={sandScene} />}
            <span
              style={{
                position: "absolute",
                width: "1px",
                height: "1px",
                padding: 0,
                margin: "-1px",
                overflow: "hidden",
                clip: "rect(0, 0, 0, 0)",
                whiteSpace: "nowrap",
                border: 0,
              }}
            >
              {remainingLabel}
            </span>
          </div>
        ) : (
        <>
        {mode === "blocks" && <div style={{ minHeight: 44, display: "flex", alignItems: "center", color: "var(--fg-2)", fontSize: 14 }}>
          <span aria-hidden="true">Session progress</span>
          <span data-session-timer-accessible style={{ position: "absolute", width: 1, height: 1, overflow: "hidden", clipPath: "inset(50%)", whiteSpace: "nowrap" }}>
            {remainingLabel}
          </span>
        </div>}
        <div
          data-session-timer-digits
          aria-hidden={!digitsVisible}
          style={{
            fontFamily: "var(--font-mono)",
            // Reserve the starting minute count's width so digits stay the same size as time elapses.
            fontSize: mode === "blocks" ? "1px" : minimal
              ? `min(${150 / (String(Math.floor(totalSeconds / 60)).length + 3)}cqw, 45svh)`
              : isMobile ? "min(72px, 19vw)" : "min(120px, 18vw)",
            fontWeight: minimal ? 700 : 200,
            letterSpacing: minimal ? "normal" : "0.05em",
            color: elapsed >= totalSeconds ? "var(--accent-green)" : "var(--fg)",
            textShadow: elapsed >= totalSeconds ? "0 0 40px var(--accent-green-glow)" : "none",
            transition: "color 0.8s, text-shadow 0.8s, opacity 0.25s ease",
            opacity: digitsVisible ? 1 : 0,
            minHeight: mode === "blocks" ? 0 : "1em",
            userSelect: "none",
          }}
        >
          {minutes}:{seconds.toString().padStart(2, "0")}
        </div>
        </>
        )}
        {!minimal && !visualVisible && (
        <button
          type="button"
          aria-pressed={showTimer}
          aria-label={showTimer ? "Hide numerical timer" : "Show numerical timer"}
          onClick={() => chooseMode(showTimer ? "blocks" : (visible.blockGrid ? "number-blocks" : "number"))}
          style={{
            position: "absolute",
            right: 0,
            top: "50%",
            transform: "translateY(-50%)",
            border: "1px solid var(--border-2)",
            background: "var(--surface-1)",
            color: "var(--fg-3)",
            borderRadius: "999px",
            cursor: "pointer",
            fontFamily: "var(--font-mono)",
            fontSize: "11px",
            letterSpacing: "0.08em",
            textTransform: "uppercase",
            padding: "12px 16px",
            minHeight: "44px",
            minWidth: "44px",
            transition: "opacity 0.2s, border-color 0.2s, color 0.2s",
            opacity: showTimer ? 0.9 : 1,
          }}
        >
          {showTimer ? "hide" : "show"}
        </button>
        )}
        {sandAvailable && (
        <button
          type="button"
          aria-pressed={visualVisible}
          aria-label={visualVisible ? "Show numerical timer" : "Show sand animation"}
          onClick={() => {
            if (visualVisible) {
              // Returning to digits always shows them, even if they were hidden before the sand view.
              chooseMode(sessionPrefs.showBlockGrid ? "number-blocks" : "number");
            } else {
              chooseMode("carrier");
            }
          }}
          style={{
            position: "absolute",
            left: 0,
            top: "50%",
            transform: "translateY(-50%)",
            border: "1px solid var(--border-2)",
            background: "var(--surface-1)",
            color: "var(--fg-3)",
            borderRadius: "999px",
            cursor: "pointer",
            fontFamily: "var(--font-mono)",
            fontSize: "11px",
            letterSpacing: isMobile ? "0.04em" : "0.08em",
            textTransform: "uppercase",
            padding: isMobile ? "12px 6px" : "12px 16px",
            minHeight: "44px",
            minWidth: "44px",
            transition: "opacity 0.2s, border-color 0.2s, color 0.2s",
            opacity: visualVisible ? 0.9 : 1,
          }}
        >
          {visualVisible ? "digits" : "sand"}
        </button>
        )}
      </div>

      {sandAvailable && (
        <label style={{ display: "flex", alignItems: "center", gap: 8, color: "var(--fg-2)", fontSize: 14 }}>
          Timer display
          <select aria-label="Timer display" value={displayMode} onChange={event => chooseMode(event.target.value as TimerDisplayMode)}
            style={{ minHeight: 44, padding: "8px 12px", borderRadius: 8, border: "1px solid var(--border-2)", background: "var(--surface-1)", color: "var(--fg)" }}>
            {TIMER_DISPLAY_MODES.map(option => <option key={option.id} value={option.id}>{option.label}</option>)}
          </select>
        </label>
      )}
      {!minimal && mode !== displayMode && (
        <p style={{ color: "var(--fg-3)", fontSize: 13 }}>Buddy sits use Number + blocks; your solo display choice is saved.</p>
      )}
      {sandVisible && (
        <label style={{ display: "flex", alignItems: "center", gap: 8, color: "var(--fg-2)", fontSize: 14 }}>
          Timer scene
          <select aria-label="Timer scene" value={sandScene}
            onChange={event => setSandScene(event.target.value === "toad" ? "toad" : "sand")}
            style={{ minHeight: 44, padding: "8px 12px", borderRadius: 8, border: "1px solid var(--border-2)", background: "var(--surface-1)", color: "var(--fg)" }}>
            <option value="sand">Sand carrier</option>
            <option value="toad">Toad and rocks</option>
          </select>
        </label>
      )}

      {(visible.mindStateBar || visible.progressBar) && (
      <div style={{ width: boxesAreaWidth, margin: "0 auto", display: "flex", flexDirection: "column", gap: "14px" }}>
        {visible.mindStateBar && (
        <div data-session-component="mind-state-bar" style={{ display: "contents" }}>
        <MindStateBar
          elapsed={elapsed}
          totalSeconds={totalSeconds}
          mindStateLog={mindStateLog}
          currentState={mindState}
          barWidth={boxesAreaWidth}
        />
        </div>
        )}
        {visible.progressBar && (
        <div data-session-component="progress-bar" style={{ borderTop: "1px solid var(--border-1)", paddingTop: "14px" }}>
          <div style={{
            height: "8px", borderRadius: "4px", overflow: "hidden",
            background: "var(--surface-2)",
          }}>
            <div style={{
              width: `${elapsed >= totalSeconds ? 100 : ((elapsed % 60) / 60) * 100}%`,
              height: "100%",
              background: elapsed >= totalSeconds
                ? "linear-gradient(to right, var(--accent-green), var(--accent-green-end))"
                : "linear-gradient(to right, var(--accent-amber), var(--accent-amber-end))",
              opacity: 0.7,
              transition: elapsed >= totalSeconds ? "width 0.3s" : "none",
              borderRadius: "4px",
            }} />
          </div>
        </div>
        )}
      </div>
      )}

      {!visible.blockGrid ? null : useMinuteBlocks ? (
        <div data-session-component="block-grid" style={{ display: "flex", flexDirection: "column", alignItems: "center", gap: "16px" }}>
          <div style={{
            display: "flex", flexWrap: "wrap", gap: blockGap,
            justifyContent: "center", maxWidth: boxesAreaWidth,
          }}>
            {minuteBlocks.map(b => renderBlock(b))}
          </div>
          <div style={{
            width: "100%", borderTop: "1px solid var(--border-1)",
            paddingTop: "4px",
          }}>
            <div style={{
              fontFamily: "var(--font-mono)",
              fontSize: "11px", color: "var(--fg-4)",
              textAlign: "center", marginBottom: "8px",
              letterSpacing: "0.1em", textTransform: "uppercase",
            }}>
              final minute
            </div>
            <div style={{
              display: "flex", flexWrap: "wrap", gap: blockGap,
              justifyContent: "center", maxWidth: boxesAreaWidth,
            }}>
              {secondBlocks.map(b => renderBlock(b))}
            </div>
          </div>
        </div>
      ) : (
        <div data-session-component="block-grid" style={{
          display: "flex", flexWrap: "wrap", gap: blockGap,
          justifyContent: "center", maxWidth: boxesAreaWidth,
        }}>
          {blocks.map(b => renderBlock(b))}
        </div>
      )}
    </div>
  );
}
