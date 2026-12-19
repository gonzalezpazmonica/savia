import { describe, it, expect } from "vitest";
import { act, render, screen } from "@testing-library/react";
import { ConversationView } from "./ConversationView";

function backend(name: string, detail: unknown = {}) {
  act(() => {
    document.dispatchEvent(new CustomEvent(name, { detail }));
  });
}

// SE-537 AC «caché fría»: sin Whisper en caché la conversación no descarga
// nada; la vista dice «falta el modelo de voz» y remite a Ajustes.
describe("ConversationView sin modelo de Whisper", () => {
  it("muestra el aviso del backend y lo quita cuando el modelo está listo", () => {
    render(<ConversationView />);
    backend("model-missing", {
      model: "small",
      message: "falta el modelo de voz: descarga «small» en Ajustes",
    });
    const notice = screen.getByTestId("model-missing");
    expect(notice.textContent).toMatch(/falta el modelo de voz/);
    expect(notice.textContent).toMatch(/Ajustes/);
    backend("model-ready", { model: "small" });
    expect(screen.queryByTestId("model-missing")).toBeNull();
  });
});
