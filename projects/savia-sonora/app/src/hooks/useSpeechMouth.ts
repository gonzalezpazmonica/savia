import { useReducer } from "react";
import { useBackendEvent } from "./useBackendEvent";
import {
  initialMouth,
  reduceMouth,
  type MouthEvent,
  type MouthOptions,
  type MouthState,
} from "@/lib/speechMouth";

/**
 * SE-538 S2 — mouth openness (0..1) driven by the TTS worker's speech events.
 * Listens only to speech-* events; the microphone `amplitude` event is never
 * consumed here, so the mouth cannot move while the person talks.
 */
export function useSpeechMouth(options: MouthOptions = {}): number {
  const [state, dispatch] = useReducer(
    (s: MouthState, e: MouthEvent) => reduceMouth(s, e, options),
    undefined,
    initialMouth,
  );
  useBackendEvent<unknown>("speech-level", (payload) => dispatch({ name: "speech-level", payload }));
  useBackendEvent<unknown>("speech-interrupted", (payload) =>
    dispatch({ name: "speech-interrupted", payload }),
  );
  useBackendEvent<unknown>("speech-finished", (payload) =>
    dispatch({ name: "speech-finished", payload }),
  );
  useBackendEvent<unknown>("speech-unavailable", (payload) =>
    dispatch({ name: "speech-unavailable", payload }),
  );
  return state.open;
}
