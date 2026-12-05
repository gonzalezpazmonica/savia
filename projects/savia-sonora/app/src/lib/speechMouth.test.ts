// SE-538 S2 — pure reducer behind the mouth: epoch-bound, NaN-proof.
import { describe, it, expect } from "vitest";
import { initialMouth, reduceMouth } from "./speechMouth";

const level = (epoch: number, rms: unknown, seq = 0) => ({
  name: "speech-level",
  payload: { epoch, seq, rms, t: 0 },
});

describe("reduceMouth", () => {
  it("opens with the level of the current epoch", () => {
    const s = reduceMouth(initialMouth(), level(1, 0.2));
    expect(s.epoch).toBe(1);
    expect(s.open).toBeGreaterThan(0);
    expect(s.open).toBeLessThanOrEqual(1);
  });

  it("ignores a speech-level from an older epoch", () => {
    let s = reduceMouth(initialMouth(), level(2, 0.1));
    const before = s.open;
    s = reduceMouth(s, level(1, 0.9));
    expect(s.open).toBe(before);
    expect(s.epoch).toBe(2);
  });

  it("closes on speech-interrupted and then rejects the old epoch", () => {
    let s = reduceMouth(initialMouth(), level(1, 0.5));
    s = reduceMouth(s, { name: "speech-interrupted", payload: { epoch: 2, previous_epoch: 1 } });
    expect(s.open).toBe(0);
    s = reduceMouth(s, level(1, 0.5)); // late frame of the silenced voice
    expect(s.open).toBe(0);
  });

  it.each([NaN, Infinity, -Infinity, undefined, "0.4", null])(
    "keeps the mouth neutral and finite for rms=%s",
    (rms) => {
      const s = reduceMouth(reduceMouth(initialMouth(), level(1, 0.5)), level(1, rms));
      expect(s.open).toBe(0);
      expect(Number.isFinite(s.open)).toBe(true);
    },
  );

  it("does not animate with reduced motion", () => {
    const s = reduceMouth(initialMouth(), level(1, 0.6), { reducedMotion: true });
    expect(s.open).toBe(0);
  });

  it("closes when the sentence finishes", () => {
    let s = reduceMouth(initialMouth(), level(3, 0.6));
    s = reduceMouth(s, { name: "speech-finished", payload: { epoch: 3, seq: 0 } });
    expect(s.open).toBe(0);
  });
});
