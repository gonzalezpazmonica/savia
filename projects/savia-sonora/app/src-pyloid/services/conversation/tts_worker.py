"""Savia's voice in Sonora: sentence queue with an epoch (SE-537 D3, D4).

Pieces, from the inside out:

* `TtsCore` — synchronous state machine. One engine, loaded once; a queue of
  `(epoch, seq, text)`; playback in short blocks (40 ms) so a cut lands
  within one block. `step()` does one unit of work, which lets tests drive
  it with a fake clock and a fake sink.
* Epoch — every turn opens one (`begin_epoch`). `interrupt_speech` raises it,
  empties the queue and cuts the block that is sounding. Anything stamped
  with an older epoch is discarded, whenever it arrives.
* `speech-level` (SE-538 D1) — measured by the sink on the PCM it hands to
  the device (after gain and mute) and published by `publish_levels()`,
  outside the write path.
* `TtsWorkerProcess` — the same core in a child process, with the epoch in
  shared memory so the child sees an interrupt before reading its commands.
* `SpeechCoordinator` — turns session events (`turn-started`, `text-delta`,
  `turn-finished`) into sentences for the worker. Silencing the voice never
  touches the session: `interrupt_speech` is not `request_cancel_execution`.
* `WorkIndicator` — "Savia is working" depends only on session events.

No cloud fallback: when the engine fails the worker emits
`speech-unavailable` with «no tengo voz» (or «falta el modelo de voz» on a
cold cache) and the text of the answer is left as it is. No network call is
made by any code path here.

Events: speech-ready {engine} · speech-unavailable {reason, message} ·
speech-started {epoch, seq, text} · speech-level {epoch, seq, rms, t} ·
speech-finished {epoch, seq} · speech-interrupted {epoch, previous_epoch}.
"""

from __future__ import annotations

import multiprocessing as mp
import queue
import threading
import time
from collections import deque

import numpy as np

from services.conversation.sentences import SentenceStream
from services.conversation.speech_engine import (
    EngineFailed,
    SpeechUnavailable,
    make_engine,
)
from services.conversation.speech_level import LevelMeter, render_block

BLOCK_MS = 40
LEVEL_PERIOD_S = 0.04


# ------------------------------------------------------------------ clocks


class FakeClock:
    def __init__(self, start: float = 0.0):
        self._t = start

    def __call__(self) -> float:
        return self._t

    def now(self) -> float:
        return self._t

    def advance(self, dt: float) -> None:
        self._t += dt


# ------------------------------------------------------------------ epochs


class EpochCounter:
    def __init__(self, start: int = 0):
        self._value = start

    def get(self) -> int:
        return self._value

    def bump(self) -> int:
        self._value += 1
        return self._value


class SharedEpoch(EpochCounter):
    """Epoch living in shared memory; only the parent bumps it."""

    def __init__(self, value):
        self._shared = value

    def get(self) -> int:
        return self._shared.value

    def bump(self) -> int:
        with self._shared.get_lock():
            self._shared.value += 1
            return self._shared.value


# ------------------------------------------------------------------ sinks


class BaseSink:
    """Renders (gain, mute, sanitise), outputs, then meters what was output."""

    def __init__(self, gain: float = 1.0, muted: bool = False):
        self.gain = gain
        self.muted = muted
        self.aborts = 0

    def play(self, block, sample_rate, epoch, seq, meter: LevelMeter, clock) -> None:
        out = render_block(block, self.gain, self.muted)
        self._output(out, sample_rate)
        # The device gets sanitised PCM, but a block that arrived with NaN/Inf
        # is invalid input: the meter sees it raw, so the mouth stays neutral
        # and the diagnostic counter moves (SE-538 D1).
        valid = np.all(np.isfinite(block))
        meter.accumulate(epoch, seq, out if valid else block, clock())

    def abort(self) -> None:
        self.aborts += 1

    def close(self) -> None:
        pass

    def _output(self, out, sample_rate) -> None:
        raise NotImplementedError


class FakeSink(BaseSink):
    """Records rendered blocks and advances a fake clock by their duration."""

    def __init__(self, clock: FakeClock, gain: float = 1.0, muted: bool = False):
        super().__init__(gain, muted)
        self.clock = clock
        self.blocks: list[np.ndarray] = []

    def _output(self, out, sample_rate) -> None:
        self.blocks.append(out)
        self.clock.advance(len(out) / sample_rate)


class NullSink(BaseSink):
    """Discards audio; with `realtime` it takes as long as the audio lasts."""

    def __init__(self, realtime: bool = False, gain: float = 1.0, muted: bool = False):
        super().__init__(gain, muted)
        self.realtime = realtime

    def _output(self, out, sample_rate) -> None:
        if self.realtime:
            time.sleep(len(out) / sample_rate)


class SoundDeviceSink(BaseSink):
    """Local output device via sounddevice, blocking writes of one block."""

    def __init__(self, gain: float = 1.0, muted: bool = False, device=None):
        super().__init__(gain, muted)
        self.device = device
        self._stream = None
        self._format = None

    def _output(self, out, sample_rate) -> None:
        import sounddevice as sd

        channels = 1 if out.ndim == 1 else out.shape[1]
        if self._stream is None or self._format != (sample_rate, channels):
            self.close()
            self._stream = sd.OutputStream(samplerate=sample_rate, channels=channels,
                                           dtype="float32", device=self.device)
            self._stream.start()
            self._format = (sample_rate, channels)
        self._stream.write(np.ascontiguousarray(out.reshape(len(out), channels)))

    def abort(self) -> None:
        super().abort()
        if self._stream is not None:
            try:
                self._stream.abort()
            finally:
                self._stream.close()
                self._stream = None

    def close(self) -> None:
        if self._stream is not None:
            self._stream.close()
            self._stream = None


SINKS = {"null": NullSink, "sounddevice": SoundDeviceSink}


def make_sink(name: str, **kwargs) -> BaseSink:
    try:
        return SINKS[name](**kwargs)
    except KeyError:
        raise ValueError(f"unknown sink {name!r}") from None


# ------------------------------------------------------------------ core


class TtsCore:
    def __init__(self, engine, sink: BaseSink, emit, clock=time.monotonic, epoch=None,
                 meter=None, block_ms: int = BLOCK_MS):
        self.engine = engine
        self.sink = sink
        self.emit = emit
        self.clock = clock
        self._epoch = epoch or EpochCounter()
        self.meter = meter or LevelMeter()
        self.block_ms = block_ms
        self.available = False
        self._queue: deque = deque()
        self._current = None  # [epoch, seq, blocks, index]
        self._seq_epoch = None
        self._seq = 0
        self._failed_epoch = None

    # -- lifecycle

    def load(self) -> bool:
        try:
            self.engine.load()
        except SpeechUnavailable as exc:
            self.emit("speech-unavailable", exc.payload())
            return False
        except Exception as exc:  # noqa: BLE001 — any engine bug degrades to text only
            self.emit("speech-unavailable", EngineFailed(str(exc)).payload())
            return False
        self.available = True
        self.emit("speech-ready", {"engine": self.engine.name})
        return True

    # -- epoch and queue (parent-facing API, same as TtsWorkerProcess)

    @property
    def epoch(self) -> int:
        return self._epoch.get()

    @property
    def pending(self) -> list[str]:
        return [text for _, _, text in self._queue]

    def begin_epoch(self) -> int:
        new = self._epoch.bump()
        self.flush_stale()
        return new

    def say(self, epoch: int, text: str) -> bool:
        if epoch != self.epoch:
            return False
        self.enqueue(epoch, self._next_seq(epoch), text)
        return True

    def interrupt_speech(self) -> int:
        previous = self.epoch
        new = self._epoch.bump()
        self.flush_stale()
        self.emit("speech-interrupted", {"epoch": new, "previous_epoch": previous})
        return new

    def enqueue(self, epoch: int, seq: int, text: str) -> None:
        if epoch == self.epoch:
            self._queue.append((epoch, seq, text))

    def flush_stale(self) -> None:
        current = self.epoch
        self._queue = deque(item for item in self._queue if item[0] == current)
        if self._current is not None and self._current[0] != current:
            self._current = None
            self.sink.abort()

    def _next_seq(self, epoch: int) -> int:
        if self._seq_epoch != epoch:
            self._seq_epoch, self._seq = epoch, 0
        seq = self._seq
        self._seq += 1
        return seq

    # -- work

    def step(self) -> bool:
        """Do one unit of work; False when there is nothing to do."""
        if self._current is not None:
            return self._play_next_block()
        while self._queue:
            epoch, seq, text = self._queue.popleft()
            if epoch != self.epoch or not self.available:
                continue
            pcm = self._synthesize(epoch, text)
            if pcm is None or epoch != self.epoch:  # failed, or cut while synthesising
                continue
            self._current = [epoch, seq, self._blocks(pcm), 0]
            self.emit("speech-started", {"epoch": epoch, "seq": seq, "text": text})
            return True
        return False

    def publish_levels(self) -> None:
        for payload in self.meter.drain(self.epoch):
            self.emit("speech-level", payload)

    def _play_next_block(self) -> bool:
        epoch, seq, blocks, index = self._current
        if epoch != self.epoch:
            self._current = None
            self.sink.abort()
            return True
        if index < len(blocks):
            self.sink.play(blocks[index], self.engine.sample_rate, epoch, seq, self.meter, self.clock)
            self._current[3] = index + 1
        if self._current is not None and self._current[3] >= len(blocks):
            self._current = None
            self.emit("speech-finished", {"epoch": epoch, "seq": seq})
        return True

    def _synthesize(self, epoch: int, text: str):
        try:
            return self.engine.synthesize(text)
        except Exception as exc:  # noqa: BLE001 — a synthesis bug must not kill the worker
            if self._failed_epoch != epoch:
                self._failed_epoch = epoch
                err = exc if isinstance(exc, SpeechUnavailable) else EngineFailed(str(exc))
                self.emit("speech-unavailable", err.payload())
            return None

    def _blocks(self, pcm: np.ndarray) -> list[np.ndarray]:
        n = max(1, int(self.engine.sample_rate * self.block_ms / 1000))
        return [pcm[i:i + n] for i in range(0, len(pcm), n)]


# ------------------------------------------------------------------ child process


def _child_main(engine_name, engine_kwargs, sink_name, sink_kwargs, epoch_value, cmd_q, evt_q):
    def emit(name, payload=None):
        evt_q.put((name, payload))

    core = TtsCore(make_engine(engine_name, **engine_kwargs), make_sink(sink_name, **sink_kwargs),
                   emit, epoch=SharedEpoch(epoch_value))
    core.load()
    stop = threading.Event()

    def publisher():
        while not stop.wait(LEVEL_PERIOD_S):
            core.publish_levels()

    pub = threading.Thread(target=publisher, name="speech-level", daemon=True)
    pub.start()
    busy = False
    try:
        while True:
            try:
                cmd = cmd_q.get_nowait() if busy else cmd_q.get(timeout=0.05)
            except queue.Empty:
                cmd = None
            if cmd is not None:
                if cmd[0] == "stop":
                    break
                if cmd[0] == "say":
                    core.enqueue(*cmd[1:])
                elif cmd[0] == "flush":
                    core.flush_stale()
                continue  # drain every pending command before playing
            busy = core.step()
    finally:
        stop.set()
        pub.join(timeout=1.0)
        core.sink.close()


class TtsWorkerProcess:
    """Parent-side handle; the engine lives (loaded once) in the child."""

    def __init__(self, emit, engine: str = "kokoro", engine_kwargs=None,
                 sink: str = "sounddevice", sink_kwargs=None):
        self.emit = emit
        self._args = (engine, dict(engine_kwargs or {}), sink, dict(sink_kwargs or {}))
        self._lock = threading.Lock()
        self._proc = None
        self._reader = None
        self._seq_epoch = None
        self._seq = 0

    def start(self) -> None:
        ctx = mp.get_context("spawn")  # same behaviour on Linux, macOS and Windows
        self._epoch_value = ctx.Value("q", 0)
        self._epoch = SharedEpoch(self._epoch_value)
        self._cmd_q = ctx.Queue()
        self._evt_q = ctx.Queue()
        self._proc = ctx.Process(target=_child_main, name="savia-tts",
                                 args=(*self._args, self._epoch_value, self._cmd_q, self._evt_q),
                                 daemon=True)
        self._proc.start()
        self._reader = threading.Thread(target=self._read_events, name="tts-events", daemon=True)
        self._reader.start()

    @property
    def alive(self) -> bool:
        return self._proc is not None and self._proc.is_alive()

    @property
    def epoch(self) -> int:
        return self._epoch.get()

    def begin_epoch(self) -> int:
        with self._lock:
            new = self._epoch.bump()
        self._cmd_q.put(("flush",))
        return new

    def say(self, epoch: int, text: str) -> bool:
        with self._lock:
            if epoch != self._epoch.get():
                return False
            if self._seq_epoch != epoch:
                self._seq_epoch, self._seq = epoch, 0
            seq, self._seq = self._seq, self._seq + 1
        self._cmd_q.put(("say", epoch, seq, text))
        return True

    def interrupt_speech(self) -> int:
        with self._lock:
            previous = self._epoch.get()
            new = self._epoch.bump()
        # The child stops at its next block: it compares against shared memory.
        self._cmd_q.put(("flush",))
        self.emit("speech-interrupted", {"epoch": new, "previous_epoch": previous})
        return new

    def stop(self, timeout: float = 5.0) -> None:
        if self._proc is None:
            return
        self._cmd_q.put(("stop",))
        self._proc.join(timeout)
        if self._proc.is_alive():
            self._proc.terminate()
            self._proc.join(timeout)
        self._evt_q.put(None)
        self._reader.join(timeout)

    def _read_events(self) -> None:
        while True:
            item = self._evt_q.get()
            if item is None:
                return
            name, payload = item
            if name == "speech-level" and payload["epoch"] != self._epoch.get():
                continue  # interrupted between measuring and delivering
            self.emit(name, payload)


# ------------------------------------------------------------------ session glue


class SpeechCoordinator:
    """Session text → sentences → worker. Never cancels the session."""

    def __init__(self, worker, max_chars: int = 600):
        self.worker = worker
        self._stream = SentenceStream(max_chars=max_chars)
        self._epoch = None
        self._outstanding = 0  # sentences accepted in this epoch, not yet finished
        self._voice_down = False
        self._lock = threading.Lock()
        self.turn_text = ""

    @property
    def is_speaking(self) -> bool:
        """Sentences of the current epoch are queued or sounding."""
        with self._lock:
            return self._outstanding > 0

    def on_session_event(self, name: str, payload=None) -> None:
        payload = payload or {}
        if name == "turn-started":
            self.turn_text = ""
            self._stream.reset()
            epoch = self.worker.begin_epoch()
            with self._lock:
                self._epoch, self._outstanding = epoch, 0
        elif name == "text-delta":
            text = payload.get("text", "")
            self.turn_text += text
            self._say(self._stream.feed(text))
        elif name in ("turn-finished", "turn-failed"):
            self._say(self._stream.flush())
        elif name == "session-offline" and payload.get("text"):
            # D5: the fixed phrase gets its own epoch, so whatever was still
            # queued is dropped and the phrase is never cut by a stale epoch.
            self._stream.reset()
            epoch = self.worker.begin_epoch()
            with self._lock:
                self._epoch, self._outstanding = epoch, 0
            self._say([payload["text"]])

    def on_speech_event(self, name: str, payload=None) -> None:
        """Worker events: track whether the current epoch still has voice."""
        payload = payload or {}
        with self._lock:
            if name == "speech-finished" and payload.get("epoch") == self._epoch:
                self._outstanding = max(0, self._outstanding - 1)
            elif name == "speech-started" and payload.get("epoch") == self._epoch:
                self._voice_down = False
                self._outstanding = max(self._outstanding, 1)
            elif name == "speech-ready":
                self._voice_down = False
            elif name == "speech-unavailable":
                # The worker drops sentences silently from now on: stop counting.
                self._voice_down = True
                self._outstanding = 0
            elif name == "speech-interrupted":
                self._outstanding = 0

    def interrupt_speech(self) -> int:
        epoch = self.worker.interrupt_speech()
        with self._lock:
            self._outstanding = 0
        return epoch

    def _say(self, sentences) -> None:
        if self._epoch is None:
            return
        for sentence in sentences:
            # Count before handing over: an in-process worker may finish at once.
            with self._lock:
                counted = not self._voice_down
                if counted:
                    self._outstanding += 1
            if not self.worker.say(self._epoch, sentence) and counted:
                with self._lock:
                    self._outstanding = max(0, self._outstanding - 1)


class WorkIndicator:
    """Whether Savia's session is working; speech events never change it."""

    def __init__(self):
        self.working = False
        self.tool = None

    def on_event(self, name: str, payload=None) -> None:
        payload = payload or {}
        if name == "turn-started":
            self.working, self.tool = True, None
        elif name == "tool-running":
            # ClaudeSession emits `name`; `tool` is kept for older callers.
            self.tool = payload.get("name") or payload.get("tool")
        elif name in ("turn-finished", "turn-failed", "execution-cancelled"):
            self.working, self.tool = False, None
