// SE-538 S2 — the mouth follows `speech-level` of the voice being played,
// bound to the speech epoch of SE-537. Tests run with fake timers: the mouth
// must close on `speech-interrupted` without waiting for any frame.
import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { renderHook, act } from "@testing-library/react";
import { useSpeechMouth } from "./useSpeechMouth";

function fire(name: string, detail: unknown) {
  act(() => {
    document.dispatchEvent(new CustomEvent(name, { detail }));
  });
}

describe("useSpeechMouth", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("closes within the same frame after speech-interrupted", () => {
    const { result } = renderHook(() => useSpeechMouth());
    fire("speech-level", { epoch: 1, seq: 0, rms: 0.5, t: 0 });
    expect(result.current).toBeGreaterThan(0);
    fire("speech-interrupted", { epoch: 2, previous_epoch: 1 });
    // No timer advanced, no animation frame run: closed already.
    expect(result.current).toBe(0);
    fire("speech-level", { epoch: 1, seq: 1, rms: 0.7, t: 0.04 });
    expect(result.current).toBe(0);
  });

  it("does not move with microphone amplitude when no voice is playing", () => {
    const { result } = renderHook(() => useSpeechMouth());
    fire("amplitude", 0.9);
    fire("amplitude", 0.4);
    vi.advanceTimersByTime(500);
    expect(result.current).toBe(0);
  });

  it("stays still with reduced motion", () => {
    const { result } = renderHook(() => useSpeechMouth({ reducedMotion: true }));
    fire("speech-level", { epoch: 1, seq: 0, rms: 0.5, t: 0 });
    expect(result.current).toBe(0);
  });
});
