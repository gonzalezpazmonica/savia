import { describe, it, expect } from "vitest";
import {
  INITIAL_CONVERSATION,
  nextConversation,
  type ConversationEvent,
} from "./conversationState";

function run(events: ConversationEvent[]) {
  return events.reduce(nextConversation, INITIAL_CONVERSATION);
}

describe("conversationState (SE-537 S1)", () => {
  it("acumula el texto por partes y el turno termina", () => {
    const a = run([
      { type: "turn-started", turn_id: 1 },
      { type: "text-delta", turn_id: 1, text: "Hoy " },
    ]);
    expect(a.turns[0].text).toBe("Hoy ");
    expect(a.working).toBe(true);
    const b = nextConversation(a, { type: "text-delta", turn_id: 1, text: "hay dos PR." });
    expect(b.turns[0].text).toBe("Hoy hay dos PR.");
    const c = nextConversation(b, {
      type: "turn-finished", turn_id: 1, text: "Hoy hay dos PR.", is_error: false,
    });
    expect(c.turns[0].done).toBe(true);
    expect(c.working).toBe(false);
  });

  it("dos turnos se guardan por separado", () => {
    const s = run([
      { type: "turn-started", turn_id: 1 },
      { type: "text-delta", turn_id: 1, text: "uno" },
      { type: "turn-finished", turn_id: 1, text: "uno", is_error: false },
      { type: "turn-started", turn_id: 2 },
      { type: "text-delta", turn_id: 2, text: "dos" },
    ]);
    expect(s.turns.map((t) => t.text)).toEqual(["uno", "dos"]);
  });

  it("el permiso se muestra como texto y no cambia el trabajo", () => {
    const s = run([
      { type: "turn-started", turn_id: 1 },
      { type: "permission-needed", turn_id: 1, tool: "Bash", text: "Necesito tu permiso en la terminal." },
    ]);
    expect(s.permission).toEqual({ tool: "Bash", text: "Necesito tu permiso en la terminal." });
    expect(s.working).toBe(true);
  });

  it("un turno nuevo limpia el aviso de permiso y el de sin sesión", () => {
    const s = run([
      { type: "session-offline", reason: "no puedo arrancar" },
      { type: "permission-needed", tool: "Bash", text: "Necesito tu permiso en la terminal." },
      { type: "turn-started", turn_id: 2 },
    ]);
    expect(s.offline).toBeNull();
    expect(s.permission).toBeNull();
  });

  it("sin sesión corta el trabajo y guarda el motivo", () => {
    const s = run([
      { type: "turn-started", turn_id: 1 },
      { type: "session-offline", reason: "la sesión terminó" },
    ]);
    expect(s.offline).toBe("la sesión terminó");
    expect(s.working).toBe(false);
  });

  it("escuchar activa el aviso de envío y soltar lo quita", () => {
    const a = nextConversation(INITIAL_CONVERSATION, { type: "listen-start" });
    expect(a.listening).toBe(true);
    const b = nextConversation(a, { type: "listen-end" });
    expect(b.listening).toBe(false);
  });

  it("la herramienta en curso es la del último evento real", () => {
    const s = run([
      { type: "turn-started", turn_id: 1 },
      { type: "tool-running", turn_id: 1, name: "Bash" },
    ]);
    expect(s.tool).toBe("Bash");
    const f = nextConversation(s, { type: "turn-finished", turn_id: 1, text: "", is_error: false });
    expect(f.tool).toBeNull();
  });
});
