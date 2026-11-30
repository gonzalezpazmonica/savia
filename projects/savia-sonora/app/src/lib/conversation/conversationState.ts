/**
 * Estado de la conversación con la sesión de Claude (SE-537 S1).
 *
 * Solo observa los eventos del backend (services/conversation/events.py);
 * no manda nada. Los nombres coinciden con los que escucha la cara de SE-538
 * (lib/face/faceState.ts), así la cara y el texto van por el mismo bus sin
 * depender uno del otro.
 */
import { useReducer } from "react";
import { useBackendEvent } from "@/hooks/useBackendEvent";

export interface ConversationTurn {
  id: number;
  text: string;
  done: boolean;
  error: boolean;
}

export interface ConversationState {
  turns: ConversationTurn[];
  listening: boolean;
  /** Hay un turno sin terminar: depende solo de eventos de la sesión. */
  working: boolean;
  tool: string | null;
  permission: { tool: string; text: string } | null;
  offline: string | null;
  /** Frase fija de D5 que manda la sesión con session-offline. */
  offlineText: string | null;
  /** «Parar trabajo»: pedido (requested) o hecho (cancelled). */
  cancel: "requested" | "cancelled" | null;
  /** Whisper sin caché: «falta el modelo de voz», se descarga en Ajustes. */
  modelMissing: string | null;
  // Kokoro sin pesos o roto (SE-537 D3): no hay voz, la conversación sigue.
  voiceMissing: string | null;
}

export type ConversationEvent =
  | { type: "listen-start" }
  | { type: "listen-end" }
  | { type: "turn-started"; turn_id: number }
  | { type: "text-delta"; turn_id: number | null; text: string }
  | { type: "tool-running"; turn_id?: number | null; name: string }
  | { type: "turn-finished"; turn_id: number | null; text: string; is_error: boolean }
  | { type: "permission-needed"; turn_id?: number | null; tool: string; text: string }
  | { type: "session-offline"; reason: string; text?: string }
  | { type: "execution-cancel-requested"; turn_id?: number | null }
  | { type: "execution-cancelled"; turn_id?: number | null }
  | { type: "model-missing"; model?: string; message?: string }
  | { type: "model-ready"; model?: string }
  | { type: "speech-unavailable"; reason?: string; message?: string }
  | { type: "speech-started"; text?: string };

export const CONVERSATION_EVENT_NAMES = [
  "listen-start",
  "listen-end",
  "turn-started",
  "text-delta",
  "tool-running",
  "turn-finished",
  "permission-needed",
  "session-offline",
  "execution-cancel-requested",
  "execution-cancelled",
  "model-missing",
  "model-ready",
  "speech-unavailable",
  "speech-started",
] as const;

export const INITIAL_CONVERSATION: ConversationState = {
  turns: [],
  listening: false,
  working: false,
  tool: null,
  permission: null,
  offline: null,
  offlineText: null,
  cancel: null,
  modelMissing: null,
  voiceMissing: null,
};

function lastOpenId(turns: ConversationTurn[]): number | null {
  for (let i = turns.length - 1; i >= 0; i--) if (!turns[i].done) return turns[i].id;
  return null;
}

function upsert(
  turns: ConversationTurn[],
  id: number,
  change: (t: ConversationTurn) => ConversationTurn,
): ConversationTurn[] {
  const idx = turns.findIndex((t) => t.id === id);
  if (idx === -1) return [...turns, change({ id, text: "", done: false, error: false })];
  const copy = turns.slice();
  copy[idx] = change(copy[idx]);
  return copy;
}

function withWorking(s: ConversationState): ConversationState {
  return { ...s, working: s.turns.some((t) => !t.done) };
}

export function nextConversation(s: ConversationState, e: ConversationEvent): ConversationState {
  switch (e.type) {
    case "listen-start":
      return { ...s, listening: true };
    case "listen-end":
      return { ...s, listening: false };
    case "turn-started":
      return withWorking({
        ...s,
        offline: null,
        offlineText: null,
        permission: null,
        cancel: null,
        turns: upsert(s.turns, e.turn_id, (t) => t),
      });
    case "text-delta": {
      const id = e.turn_id ?? lastOpenId(s.turns);
      if (id == null) return s;
      return withWorking({ ...s, turns: upsert(s.turns, id, (t) => ({ ...t, text: t.text + e.text })) });
    }
    case "tool-running":
      return { ...s, tool: e.name };
    case "turn-finished": {
      const id = e.turn_id ?? lastOpenId(s.turns);
      if (id == null) return s;
      return withWorking({
        ...s,
        tool: null,
        turns: upsert(s.turns, id, (t) => ({
          ...t,
          text: e.text ? e.text : t.text,
          done: true,
          error: e.is_error,
        })),
      });
    }
    case "permission-needed":
      return { ...s, permission: { tool: e.tool, text: e.text } };
    case "session-offline":
      return {
        ...s,
        offline: e.reason || "sin sesión",
        offlineText: e.text || null,
        tool: null,
        working: false,
        turns: s.turns.map((t) => (t.done ? t : { ...t, done: true, error: true })),
      };
    case "execution-cancel-requested":
      return { ...s, cancel: "requested" };
    case "execution-cancelled":
      return { ...s, cancel: "cancelled", tool: null };
    case "model-missing":
      return { ...s, listening: false, modelMissing: e.message || "falta el modelo de voz" };
    case "model-ready":
      return { ...s, modelMissing: null };
    case "speech-unavailable":
      return { ...s, voiceMissing: e.message || "no tengo voz" };
    case "speech-started":
      return s.voiceMissing ? { ...s, voiceMissing: null } : s;
  }
}

export function useConversation(): ConversationState {
  const [state, dispatch] = useReducer(nextConversation, INITIAL_CONVERSATION);
  type Detail = Record<string, unknown> | null | undefined;
  const on = (type: ConversationEvent["type"]) => (detail: Detail) =>
    dispatch({ ...(detail ?? {}), type } as ConversationEvent);
  useBackendEvent<Detail>("listen-start", on("listen-start"));
  useBackendEvent<Detail>("listen-end", on("listen-end"));
  useBackendEvent<Detail>("turn-started", on("turn-started"));
  useBackendEvent<Detail>("text-delta", on("text-delta"));
  useBackendEvent<Detail>("tool-running", on("tool-running"));
  useBackendEvent<Detail>("turn-finished", on("turn-finished"));
  useBackendEvent<Detail>("permission-needed", on("permission-needed"));
  useBackendEvent<Detail>("session-offline", on("session-offline"));
  useBackendEvent<Detail>("execution-cancel-requested", on("execution-cancel-requested"));
  useBackendEvent<Detail>("execution-cancelled", on("execution-cancelled"));
  useBackendEvent<Detail>("model-missing", on("model-missing"));
  useBackendEvent<Detail>("model-ready", on("model-ready"));
  useBackendEvent<Detail>("speech-unavailable", on("speech-unavailable"));
  useBackendEvent<Detail>("speech-started", on("speech-started"));
  return state;
}
