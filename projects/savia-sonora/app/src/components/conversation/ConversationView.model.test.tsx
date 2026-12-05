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

// Mismo patrón para Kokoro: sin pesos en caché el backend no descarga nada y
// emite speech-unavailable con «falta el modelo de voz». Antes solo lo leía la
// cara; la vista no lo enseñaba (D3: «Sonora muestra en pantalla»). La voz
// falta, pero la conversación sigue: el texto de la respuesta aparece igual.
describe("ConversationView sin modelo de Kokoro", () => {
  it("dice que falta el modelo de voz y deja el texto de la respuesta", () => {
    render(<ConversationView />);
    backend("turn-started", { turn_id: 1 });
    backend("speech-unavailable", { reason: "model-missing", message: "falta el modelo de voz" });
    backend("text-delta", { turn_id: 1, text: "Hoy hay dos PR." });
    const notice = screen.getByTestId("voice-missing");
    expect(notice.textContent).toMatch(/falta el modelo de voz/);
    expect(screen.getByText("Hoy hay dos PR.")).toBeInTheDocument();
    expect(screen.queryByTestId("model-missing")).toBeNull();
  });

  it("con el motor roto dice «no tengo voz» y se quita cuando vuelve a sonar", () => {
    render(<ConversationView />);
    backend("speech-unavailable", { reason: "engine-failed", message: "no tengo voz" });
    expect(screen.getByTestId("voice-missing").textContent).toMatch(/no tengo voz/);
    backend("speech-started", { text: "Hola." });
    expect(screen.queryByTestId("voice-missing")).toBeNull();
  });
});
