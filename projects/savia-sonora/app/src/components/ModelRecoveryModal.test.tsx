import { describe, it, expect, vi, beforeEach } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";

vi.mock("@/lib/api", () => ({
  api: {
    getDownloadStatus: vi.fn().mockResolvedValue({ active: false }),
    getModelInfo: vi.fn().mockResolvedValue({ cached: false, repoId: "x/y" }),
    startModelDownload: vi.fn().mockResolvedValue({ success: true, started: true }),
    cancelModelDownload: vi.fn(),
  },
}));

import { api } from "@/lib/api";
import { ModelRecoveryModal } from "./ModelRecoveryModal";

const start = vi.mocked(api.startModelDownload);

// SE-537 AC «caché fría»: sin el modelo en caché, abrir la app no descarga
// nada. Lo dice con claridad y la descarga la pide la persona.
describe("ModelRecoveryModal (caché fría)", () => {
  beforeEach(() => start.mockClear());

  it("dice que falta el modelo y no descarga nada al abrirse", async () => {
    await act(async () => {
      render(<ModelRecoveryModal open modelName="small" onComplete={() => {}} />);
    });
    expect(screen.getByText(/falta el modelo de voz/i)).toBeTruthy();
    expect(start).not.toHaveBeenCalled();
  });

  it("descarga solo cuando la persona pulsa Descargar", async () => {
    await act(async () => {
      render(<ModelRecoveryModal open modelName="small" onComplete={() => {}} />);
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Descargar «small»" }));
    });
    expect(start).toHaveBeenCalledWith("small");
  });

  it("«Ahora no» cierra sin descargar", async () => {
    const done = vi.fn();
    await act(async () => {
      render(<ModelRecoveryModal open modelName="small" onComplete={done} />);
    });
    fireEvent.click(screen.getByRole("button", { name: /ahora no/i }));
    expect(done).toHaveBeenCalled();
    expect(start).not.toHaveBeenCalled();
  });
});
