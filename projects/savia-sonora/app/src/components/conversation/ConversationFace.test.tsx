import { describe, it, expect } from "vitest";
import { act, render, screen } from "@testing-library/react";
import { ConversationView } from "./ConversationView";
import { ConversationFace } from "./ConversationFace";

// SE-537 + SE-538 integradas: speech-level llega por el puente (CustomEvent
// de document), pasa por useSpeechMouth y mueve la boca de SaviaFace, que se
// pinta dentro de ConversationView.

function backend(name: string, detail: unknown = {}) {
  act(() => {
    document.dispatchEvent(new CustomEvent(name, { detail }));
  });
}

function renderStage() {
  const utils = render(<ConversationView face={<ConversationFace reducedMotion={false} />} />);
  const face = () => utils.container.querySelector("[data-face-region] svg") as SVGElement;
  const mouth = () => face().querySelector('[data-face-part="mouth"]')?.getAttribute("transform");
  return { ...utils, face, mouth };
}

describe("ConversationFace dentro de ConversationView", () => {
  it("la cara se pinta en el hueco de la vista", () => {
    const { face } = renderStage();
    expect(face()).not.toBeNull();
    expect(face().getAttribute("data-face-mode")).toBe("idle");
  });

  it("speech-level de la época actual abre la boca", () => {
    const { face, mouth } = renderStage();
    backend("speech-started", { epoch: 1, seq: 0, text: "Hola." });
    expect(face().getAttribute("data-face-mode")).toBe("speaking");
    const closed = mouth();
    backend("speech-level", { epoch: 1, seq: 0, rms: 0.2, t: 0.04 });
    expect(mouth()).not.toBe(closed);
  });

  it("tras interrumpir, un speech-level de la época anterior no mueve la boca", () => {
    const { mouth } = renderStage();
    backend("speech-started", { epoch: 1, seq: 0, text: "Hola." });
    const closed = mouth();
    backend("speech-level", { epoch: 1, seq: 0, rms: 0.3, t: 0.04 });
    backend("speech-interrupted", { epoch: 2, previous_epoch: 1 });
    backend("speech-started", { epoch: 2, seq: 0, text: "Otra." });
    backend("speech-level", { epoch: 1, seq: 0, rms: 0.3, t: 0.08 });
    expect(mouth()).toBe(closed);
    backend("speech-level", { epoch: 2, seq: 0, rms: 0.3, t: 0.12 });
    expect(mouth()).not.toBe(closed);
  });

  it("el micrófono (amplitude) no mueve la boca", () => {
    const { mouth } = renderStage();
    backend("speech-started", { epoch: 1, seq: 0, text: "Hola." });
    const closed = mouth();
    backend("amplitude", 0.9);
    backend("ptt-amplitude", 0.9);
    expect(mouth()).toBe(closed);
  });

  it("speech-finished deja de hablar", () => {
    const { face } = renderStage();
    backend("speech-started", { epoch: 1, seq: 0, text: "Hola." });
    backend("speech-finished", { epoch: 1, seq: 0 });
    expect(face().getAttribute("data-face-mode")).toBe("idle");
  });

  it("el indicador de trabajo depende solo de los eventos de la sesión", () => {
    renderStage();
    backend("speech-started", { epoch: 1, seq: 0, text: "Hola." });
    expect(screen.queryByTestId("work-indicator")).toBeNull();
    backend("turn-started", { turn_id: 1 });
    expect(screen.getByTestId("work-indicator")).toBeTruthy();
    backend("speech-interrupted", { epoch: 2, previous_epoch: 1 });
    backend("speech-finished", { epoch: 2, seq: 0 });
    backend("speech-unavailable", { reason: "engine-failed", message: "no tengo voz" });
    expect(screen.getByTestId("work-indicator")).toBeTruthy();
    backend("turn-finished", { turn_id: 1, text: "Hola.", is_error: false });
    expect(screen.queryByTestId("work-indicator")).toBeNull();
  });
});
