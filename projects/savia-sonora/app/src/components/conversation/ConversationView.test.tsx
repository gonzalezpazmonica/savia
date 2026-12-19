import { describe, it, expect } from "vitest";
import { act, render, screen } from "@testing-library/react";
import { ConversationView, SEND_NOTICE } from "./ConversationView";

function backend(name: string, detail: unknown = {}) {
  act(() => {
    document.dispatchEvent(new CustomEvent(name, { detail }));
  });
}

describe("ConversationView (SE-537 S1)", () => {
  it("el texto aparece por partes a medida que llega", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    backend("text-delta", { turn_id: 1, text: "Turno 1: " });
    expect(screen.getByTestId("turn-1").textContent).toBe("Turno 1: ");
    backend("text-delta", { turn_id: 1, text: "hola" });
    expect(screen.getByTestId("turn-1").textContent).toBe("Turno 1: hola");
    expect(screen.getByTestId("work-indicator").textContent).toMatch(/trabajando/i);
    backend("turn-finished", { turn_id: 1, text: "Turno 1: hola", is_error: false });
    expect(screen.queryByTestId("work-indicator")).toBeNull();
  });

  it("una petición de permiso se muestra como texto, sin botón de aprobar", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    backend("permission-needed", { turn_id: 1, tool: "Bash", text: "Necesito tu permiso en la terminal." });
    const alert = screen.getByRole("alert");
    expect(alert.textContent).toContain("Necesito tu permiso en la terminal.");
    expect(alert.textContent).toContain("Bash");
    expect(screen.queryByRole("button", { name: /aprobar|permitir|allow/i })).toBeNull();
  });

  it("sin sesión lo dice claro y no inventa respuesta", () => {
    render(<ConversationView />);
    backend("session-offline", { reason: "workspace_dir sin configurar" });
    expect(screen.getByTestId("session-offline").textContent).toContain(
      "Ahora no puedo pensar: no hay conexión con mi sesión",
    );
    expect(screen.queryByTestId("turn-1")).toBeNull();
  });

  it("el aviso de envío solo se ve mientras se pulsa el atajo de conversación", () => {
    render(<ConversationView />);
    expect(screen.queryByText(SEND_NOTICE)).toBeNull();
    backend("listen-start");
    expect(screen.getByText(SEND_NOTICE)).toBeTruthy();
    backend("listen-end");
    expect(screen.queryByText(SEND_NOTICE)).toBeNull();
    // El dictado usa ptt-recording-start, no listen-start: no muestra el aviso.
    backend("ptt-recording-start");
    expect(screen.queryByText(SEND_NOTICE)).toBeNull();
  });

  it("con o sin cara, el texto y el indicador son los mismos", () => {
    const { container: sin } = render(<ConversationView />);
    const { container: con } = render(
      <ConversationView face={<svg data-testid="cara-falsa" />} />,
    );
    backend("turn-started", { turn_id: 1 });
    backend("text-delta", { turn_id: 1, text: "hola" });
    const texto = (c: HTMLElement) => c.querySelector("[data-conversation]")?.textContent;
    expect(texto(sin)).toBe(texto(con));
    expect(con.querySelector("[data-face-region]")).not.toBeNull();
    expect(sin.querySelector("[data-face-region]")).toBeNull();
  });
});
