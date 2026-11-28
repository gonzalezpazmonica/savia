import { describe, it, expect, vi, beforeEach } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";

vi.mock("@/lib/api", () => ({
  api: { requestCancelExecution: vi.fn(async () => ({ cancelled: true })) },
}));

import { api } from "@/lib/api";
import { ConversationView, SEND_NOTICE } from "./ConversationView";

function backend(name: string, detail: unknown = {}) {
  act(() => {
    document.dispatchEvent(new CustomEvent(name, { detail }));
  });
}

const cancel = vi.mocked(api.requestCancelExecution);

describe("ConversationView (SE-537 S3)", () => {
  beforeEach(() => cancel.mockClear());

  it("«Parar trabajo» solo se ve mientras Savia trabaja", () => {
    render(<ConversationView />);
    expect(screen.queryByRole("button", { name: "Parar trabajo" })).toBeNull();
    backend("turn-started", { turn_id: 1 });
    expect(screen.getByRole("button", { name: "Parar trabajo" })).toBeTruthy();
    backend("turn-finished", { turn_id: 1, text: "hecho", is_error: false });
    expect(screen.queryByRole("button", { name: "Parar trabajo" })).toBeNull();
  });

  it("pide confirmación y no para nada si la persona dice que no", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    fireEvent.click(screen.getByRole("button", { name: "Parar trabajo" }));
    expect(cancel).not.toHaveBeenCalled();
    expect(screen.getByRole("alertdialog").textContent).toMatch(/parar el trabajo/i);
    fireEvent.click(screen.getByRole("button", { name: "No, que siga" }));
    expect(cancel).not.toHaveBeenCalled();
    expect(screen.queryByRole("alertdialog")).toBeNull();
  });

  it("si se confirma, pide la cancelación al backend con la confirmación", async () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    fireEvent.click(screen.getByRole("button", { name: "Parar trabajo" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Sí, parar" }));
    });
    expect(cancel).toHaveBeenCalledTimes(1);
    expect(cancel).toHaveBeenCalledWith(true);
    expect(screen.queryByRole("alertdialog")).toBeNull();
  });

  it("si el turno acaba mientras se confirma, la pregunta no reaparece en el siguiente", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    fireEvent.click(screen.getByRole("button", { name: "Parar trabajo" }));
    backend("turn-finished", { turn_id: 1, text: "hecho", is_error: false });
    backend("turn-started", { turn_id: 2 });
    expect(screen.queryByRole("alertdialog")).toBeNull();
    expect(cancel).not.toHaveBeenCalled();
  });

  it("muestra «parando» y luego «trabajo parado» con los eventos de la sesión", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    backend("text-delta", { turn_id: 1, text: "Contando: uno " });
    backend("execution-cancel-requested", { turn_id: 1 });
    expect(screen.getByTestId("cancel-status").textContent).toMatch(/parando/i);
    backend("turn-finished", { turn_id: 1, text: "Contando: uno ", is_error: true, cancelled: true });
    backend("execution-cancelled", { turn_id: 1 });
    expect(screen.getByTestId("cancel-status").textContent).toMatch(/trabajo parado/i);
    expect(screen.queryByTestId("work-indicator")).toBeNull();
    expect(screen.getByTestId("turn-1").textContent).toBe("Contando: uno ");
    // Un turno nuevo limpia el aviso.
    backend("turn-started", { turn_id: 2 });
    expect(screen.queryByTestId("cancel-status")).toBeNull();
  });

  it("sin red muestra la frase fija que manda la sesión, en texto", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    backend("session-offline", {
      text: "Ahora no puedo pensar: no hay conexión con mi sesión",
      reason: "no hay conexión con la sesión (la CLI está reintentando)",
      retrying: true,
    });
    expect(screen.getByTestId("session-offline").textContent).toContain(
      "Ahora no puedo pensar: no hay conexión con mi sesión",
    );
    expect(screen.queryByRole("button", { name: /reintentar/i })).toBeNull();
  });

  it("el aviso de envío sale con el atajo de conversación y no con el de dictado", () => {
    render(<ConversationView />);
    backend("ptt-recording-start");
    expect(screen.queryByText(SEND_NOTICE)).toBeNull();
    backend("ptt-recording-stop");
    backend("listen-start", { notice: "esto se envía a tu sesión de Claude" });
    expect(screen.getByRole("status").textContent?.toLowerCase()).toBe(
      "esto se envía a tu sesión de claude",
    );
    backend("listen-end");
    expect(screen.queryByText(SEND_NOTICE)).toBeNull();
  });
});
