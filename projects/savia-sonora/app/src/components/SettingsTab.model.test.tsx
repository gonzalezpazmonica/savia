// SE-537, revisión sonora-junta P2-2: el aviso «falta el modelo de voz» manda
// a Ajustes, pero pulsar allí el modelo activo (justo el que falta) no hacía
// nada. Ahora abre su descarga; si está en caché, sigue sin hacer nada.
import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, waitFor, fireEvent } from "@testing-library/react";
import { SettingsTab } from "./SettingsTab";

vi.mock("@/lib/api", () => ({
  api: {
    getSettings: vi.fn(),
    getOptions: vi.fn(),
    getGpuInfo: vi.fn(),
    getModelInfo: vi.fn(),
    updateSettings: vi.fn(),
    openDataFolder: vi.fn(),
    openModelCacheDir: vi.fn(),
    getModelCacheDir: vi.fn().mockResolvedValue({}),
    validateDevice: vi.fn().mockResolvedValue({ ok: true }),
    validateHotkey: vi.fn().mockResolvedValue({ valid: true }),
    deleteModel: vi.fn().mockResolvedValue({}),
    clearModelCache: vi.fn().mockResolvedValue({}),
    clearCudaLibs: vi.fn().mockResolvedValue({}),
  },
}));
vi.mock("@/components/meetings/LLMSettingsSection", () => ({
  LLMSettingsSection: () => <div data-testid="llm" />,
}));
vi.mock("@/components/meetings/MeetingsSettingsSection", () => ({
  MeetingsSettingsSection: () => <div data-testid="meetings-settings" />,
}));
vi.mock("./ModelDownloadModal", () => ({
  ModelDownloadModal: ({ open, modelName }: { open: boolean; modelName: string }) =>
    open ? <div data-testid="download-modal">{modelName}</div> : null,
}));

import { api } from "@/lib/api";

const mocked = (f: unknown) => f as ReturnType<typeof vi.fn>;

function setup(cached: Record<string, boolean>, delayMs = 0) {
  mocked(api.getSettings).mockResolvedValue({
    theme: "system",
    model: "small",
    language: "es",
    microphone: 1,
    device: "cpu",
    onboardingComplete: true,
  });
  mocked(api.getOptions).mockResolvedValue({
    microphones: [{ id: 1, name: "Micrófono", channels: 1 }],
    models: ["small", "base"],
    languages: ["es", "auto"],
    retentionOptions: { "30 días": 30 },
    themeOptions: ["light", "dark", "system"],
    deviceOptions: ["cpu"],
  });
  mocked(api.getGpuInfo).mockResolvedValue({ cudaAvailable: false, gpuName: null });
  mocked(api.getModelInfo).mockImplementation(async (m: string) => {
    if (delayMs) await new Promise((r) => setTimeout(r, delayMs));
    return { cached: cached[m] };
  });
}

// Revisión #1682 P2-1: la cadena getOptions → refreshModelStatus →
// getModelInfo pasa de 1 s con la máquina cargada; se espera con margen.
const SLOW = { timeout: 5000 };

async function clickModel(name: string) {
  const label = await screen.findByText(name, { selector: "span" }, SLOW);
  const button = label.closest("button");
  expect(button).not.toBeNull();
  fireEvent.click(button!);
}

describe("SettingsTab, modelo activo que falta", () => {
  beforeEach(() => vi.clearAllMocks());

  it("pulsar el modelo activo sin caché abre su descarga", async () => {
    setup({ small: false, base: true });
    render(<SettingsTab />);
    await screen.findAllByText("↓ download required", undefined, SLOW);
    await clickModel("small");
    const modal = await screen.findByTestId("download-modal", undefined, SLOW);
    expect(modal).toHaveTextContent("small");
    expect(api.updateSettings).not.toHaveBeenCalled();
  });

  // Revisión #1682 P2-1: con la máquina cargada la cadena getOptions →
  // refreshModelStatus → getModelInfo pasaba de 1 s y el test fallaba.
  it("con la cadena lenta (máquina cargada) también abre la descarga", async () => {
    setup({ small: false, base: true }, 1200);
    render(<SettingsTab />);
    await screen.findAllByText("↓ download required", undefined, SLOW);
    await clickModel("small");
    const modal = await screen.findByTestId("download-modal", undefined, SLOW);
    expect(modal).toHaveTextContent("small");
    expect(api.updateSettings).not.toHaveBeenCalled();
  }, 15000);

  it("pulsar el modelo activo en caché no descarga ni guarda nada", async () => {
    setup({ small: true, base: true });
    render(<SettingsTab />);
    await clickModel("small");
    await waitFor(() => expect(api.getModelInfo).toHaveBeenCalled());
    await new Promise((r) => setTimeout(r, 20));
    expect(screen.queryByTestId("download-modal")).toBeNull();
    expect(api.updateSettings).not.toHaveBeenCalled();
  });
});
