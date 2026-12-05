"""`speech-level` — amplitude of the voice that is actually being played.

SE-538 D1 (with the Codex review of 2026-11-26):

* The level is computed on the PCM handed to the device, after gain and the
  application mute — never on what is only generated or queued.
* Channel energies are summed, `sqrt(Σx² / (C·N))`, so two channels in
  antiphase do not cancel each other out.
* Empty, NaN, Inf or an unknown layout give level 0; the renderer never
  receives NaN. A diagnostic counter is kept and logged outside the audio path.
* `accumulate()` runs in the audio path: numpy only, no JSON, no I/O.
  `drain()` runs elsewhere and returns at most the freshest frame of the
  current epoch, so a hidden window that comes back gets no stale backlog.
"""

from __future__ import annotations

from collections import deque

import numpy as np


def render_block(block: np.ndarray, gain: float, muted: bool) -> np.ndarray:
    """PCM exactly as it goes to the device: finite, gained, clipped, muted."""
    out = np.asarray(block, dtype=np.float32)
    if muted or out.size == 0:
        return np.zeros_like(out)
    out = np.nan_to_num(out, nan=0.0, posinf=0.0, neginf=0.0) * np.float32(gain)
    return np.clip(out, -1.0, 1.0)


def block_rms(block) -> float:
    """sqrt(Σx²/(C·N)) over a (N,) or (N, C) block; 0.0 when invalid."""
    level = _rms_or_none(block)
    return 0.0 if level is None else level


def _rms_or_none(block):
    arr = np.asarray(block)
    if arr.ndim not in (1, 2) or arr.size == 0 or arr.dtype.kind not in "fiu":
        return None
    arr = arr.astype(np.float64, copy=False)
    if not np.all(np.isfinite(arr)):
        return None
    level = float(np.sqrt(np.sum(arr * arr) / arr.size))  # size = C·N
    return level if np.isfinite(level) else None


class LevelMeter:
    """Accumulated in the audio path, drained by a publisher outside it."""

    def __init__(self):
        # deque.append / popleft are atomic: no lock in the audio path.
        self._frames: deque = deque(maxlen=8)
        self.invalid_blocks = 0
        self._reported_invalid = 0

    def accumulate(self, epoch: int, seq: int, block, t: float) -> None:
        level = _rms_or_none(block)
        if level is None:
            self.invalid_blocks += 1
            level = 0.0
        self._frames.append((epoch, seq, level, t))

    def drain(self, current_epoch: int) -> list[dict]:
        latest = None
        while True:
            try:
                frame = self._frames.popleft()
            except IndexError:
                break
            if frame[0] == current_epoch:
                latest = frame
        if self.invalid_blocks != self._reported_invalid:
            self._reported_invalid = self.invalid_blocks
            _log_invalid(self.invalid_blocks)
        if latest is None:
            return []
        epoch, seq, rms, t = latest
        return [{"epoch": epoch, "seq": seq, "rms": rms, "t": t}]


def _log_invalid(count: int) -> None:
    try:
        from services.logger import get_logger

        get_logger("audio").warning("speech-level: invalid PCM block, level forced to 0", invalid_blocks=count)
    except Exception:  # noqa: BLE001, S110 — diagnostics must never break playback
        pass
