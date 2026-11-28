"""SE-538 D1 / S2 — speech-level computed on the PCM sent to the device.

The level is sqrt(Σx² / (C·N)) over the rendered block (after gain and
application mute), so stereo channels in antiphase never cancel out. Empty,
NaN or Inf input yields level 0 — the renderer never receives NaN. The meter
only accumulates inside the audio path; publishing happens in drain(), outside.
"""

import math

import numpy as np
import pytest

from services.conversation.speech_level import LevelMeter, block_rms, render_block


def _sine(n=960, freq=220.0, sr=24000, amp=0.5):
    t = np.arange(n, dtype=np.float32) / sr
    return (amp * np.sin(2 * np.pi * freq * t)).astype(np.float32)


def test_stereo_antiphase_is_not_zero():
    x = _sine()
    stereo = np.stack([x, -x], axis=1)
    # A naive mono downmix cancels to silence: this is the bug the AC guards.
    assert float(np.sqrt(np.mean(stereo.mean(axis=1) ** 2))) == pytest.approx(0.0, abs=1e-7)
    level = block_rms(stereo)
    assert level == pytest.approx(float(np.sqrt(np.mean(x ** 2))), rel=1e-5)
    assert level > 0.3


def test_sum_of_channel_energies_formula():
    left = np.full(100, 0.6, dtype=np.float32)
    right = np.zeros(100, dtype=np.float32)
    level = block_rms(np.stack([left, right], axis=1))
    assert level == pytest.approx(math.sqrt((0.36 * 100) / (2 * 100)), rel=1e-6)


@pytest.mark.parametrize(
    "block",
    [
        np.array([], dtype=np.float32),
        np.zeros((0, 2), dtype=np.float32),
        np.array([0.1, np.nan, 0.2], dtype=np.float32),
        np.array([0.1, np.inf, 0.2], dtype=np.float32),
        np.array([[0.1, -np.inf]], dtype=np.float32),
        np.zeros((2, 2, 2), dtype=np.float32),  # unknown layout
    ],
)
def test_invalid_input_is_neutral(block):
    level = block_rms(block)
    assert level == 0.0
    assert math.isfinite(level)


def test_meter_never_publishes_nan_and_counts_diagnostic():
    meter = LevelMeter()
    meter.accumulate(1, 0, np.array([np.nan, 0.5], dtype=np.float32), t=0.0)
    events = meter.drain(current_epoch=1)
    assert events == [{"epoch": 1, "seq": 0, "rms": 0.0, "t": 0.0}]
    assert meter.invalid_blocks == 1


def test_level_is_measured_after_gain_and_mute():
    x = _sine()
    full = block_rms(render_block(x, gain=1.0, muted=False))
    half = block_rms(render_block(x, gain=0.5, muted=False))
    muted = block_rms(render_block(x, gain=1.0, muted=True))
    assert half == pytest.approx(full / 2, rel=1e-5)
    assert muted == 0.0


def test_render_block_sanitises_non_finite_samples():
    out = render_block(np.array([np.nan, np.inf, -np.inf, 2.0, 0.25], dtype=np.float32), 1.0, False)
    assert np.all(np.isfinite(out))
    assert out.tolist() == [0.0, 0.0, 0.0, 1.0, 0.25]


def test_drain_drops_older_epoch_and_coalesces_backlog():
    meter = LevelMeter()
    meter.accumulate(1, 0, _sine(), t=0.00)
    meter.accumulate(2, 0, _sine(amp=0.1), t=0.04)
    meter.accumulate(2, 1, _sine(amp=0.2), t=0.08)
    events = meter.drain(current_epoch=2)
    # Only the freshest frame is published: no catch-up of stale frames.
    assert [(e["epoch"], e["seq"]) for e in events] == [(2, 1)]
    assert meter.drain(current_epoch=2) == []
    meter.accumulate(1, 5, _sine(), t=0.12)
    assert meter.drain(current_epoch=2) == []


def test_accumulate_does_no_serialisation_or_io(monkeypatch):
    import json
    import builtins

    def boom(*a, **k):
        raise AssertionError("no JSON or I/O inside the audio path")

    monkeypatch.setattr(json, "dumps", boom)
    monkeypatch.setattr(builtins, "open", boom)
    meter = LevelMeter()
    meter.accumulate(1, 0, _sine(), t=0.0)
    meter.accumulate(1, 1, np.array([np.nan], dtype=np.float32), t=0.04)
