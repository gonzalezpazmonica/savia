// SE-538 D1 / S2 — how much the mouth is open, from `speech-level` only.
//
// The level comes from the PCM that the TTS worker (SE-537) hands to the
// device, so the mouth moves only when Savia's voice sounds, never with the
// microphone. Frames of an older speech epoch are ignored; `speech-interrupted`
// closes the mouth in the same dispatch. Anything that is not a finite number
// leaves the mouth neutral (0), so the renderer never sees NaN.

export interface MouthState {
  epoch: number;
  open: number; // 0 (closed) .. 1 (fully open)
}

export interface MouthEvent {
  name: string;
  payload: unknown;
}

export interface MouthOptions {
  reducedMotion?: boolean;
}

// Speech RMS rarely goes above ~0.3; scale so normal speech uses the range.
const GAIN = 3;

export const initialMouth = (): MouthState => ({ epoch: 0, open: 0 });

function epochOf(payload: unknown): number | null {
  const epoch = (payload as { epoch?: unknown } | null)?.epoch;
  return typeof epoch === "number" && Number.isFinite(epoch) ? epoch : null;
}

function openFrom(rms: unknown): number {
  if (typeof rms !== "number" || !Number.isFinite(rms) || rms <= 0) return 0;
  return Math.min(1, rms * GAIN);
}

export function reduceMouth(
  state: MouthState,
  event: MouthEvent,
  options: MouthOptions = {},
): MouthState {
  const epoch = epochOf(event.payload);
  switch (event.name) {
    case "speech-level": {
      if (epoch === null || epoch < state.epoch) return state;
      const open = options.reducedMotion
        ? 0
        : openFrom((event.payload as { rms?: unknown }).rms);
      return { epoch, open };
    }
    case "speech-interrupted":
      return { epoch: Math.max(state.epoch, epoch ?? state.epoch + 1), open: 0 };
    case "speech-finished":
    case "speech-unavailable":
      if (epoch !== null && epoch < state.epoch) return state;
      return { epoch: Math.max(state.epoch, epoch ?? state.epoch), open: 0 };
    default:
      return state; // e.g. microphone `amplitude`: not Savia's voice
  }
}
