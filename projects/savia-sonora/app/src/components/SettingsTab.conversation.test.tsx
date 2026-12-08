// SE-537 revisión #1682 P1: la conversación se activa desde Ajustes, sin
// editar el JSON a mano. Directorio de Savia, interruptor y atajo, con el aviso
// de que lo dicho se envía a la sesión de Claude.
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
    validateHotkey: vi.fn().mockResolvedValue({ valid: true, error: null }),
    deleteModel: vi.fn().mockResolvedValue({}),
    clearModelCache: vi.fn().mockResolvedValue({}),
    clearCudaLibs: vi.fn().mockResolvedValue({}),
  },
}));
vi.mock("sonner", () => ({
  toast: { success: vi.fn(), error: vi.fn(), info: vi.fn(), warning: vi.fn() },
}));
vi.mock("@/components/meetings/LLMSettingsSection", () => ({
  LLMSettingsSection: () => <div data-testid="llm" />,
}));
vi.mock("@/components/meetings/MeetingsSettingsSection", () => ({
  MeetingsSettingsSection: () => <div data-testid="meetings-settings" />,
}));

import { api } from "@/lib/api";
import { toast } from "sonner";
import { setLocale } from "@/lib/i18n";

const fn = (f: unknown) => f as ReturnType<typeof vi.fn>;

function baseSettings(over: Record<string, unknown> = {}) {
  return {
    theme: "system",
    model: "small",
    language: "es",
    microphone: 1,
    device: "cpu",
    onboardingComplete: true,
    holdHotkey: "ctrl+win",
    holdHotkeyEnabled: true,
    toggleHotkey: "",
    toggleHotkeyEnabled: false,
    conversationHotkey: "alt+win",
    conversationHotkeyEnabled: false,
    conversationWorkspaceDir: "",
    showPopup: true,
    saveAudioToHistory: false,
    prependSpace: true,
    autoStart: false,
    retention: 30,
    ...over,
  };
}

describe("SettingsTab — conversación con Savia", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    fn(api.getOptions).mockResolvedValue({
      microphones: [{ id: 1, name: "Micrófono", channels: 1 }],
      models: ["small"],
      languages: ["es"],
      retentionOptions: { "30 días": 30 },
      themeOptions: ["light", "dark", "system"],
      deviceOptions: ["cpu"],
    });
    fn(api.getGpuInfo).mockResolvedValue({ cudaAvailable: false, gpuName: null });
    fn(api.getModelInfo).mockResolvedValue({ cached: true });
    fn(api.updateSettings).mockResolvedValue({});
  });

  it("muestra el bloque con el aviso de envío a la sesión de Claude", async () => {
    fn(api.getSettings).mockResolvedValue(baseSettings());
    render(<SettingsTab />);
    expect(await screen.findByText("Conversación con Savia")).toBeInTheDocument();
    expect(screen.getByText(/se envía a tu sesión de Claude/)).toBeInTheDocument();
    expect(screen.getByLabelText("Directorio de Savia")).toBeInTheDocument();
  });

  it("sin directorio, el interruptor está desactivado y dice por qué", async () => {
    fn(api.getSettings).mockResolvedValue(baseSettings());
    render(<SettingsTab />);
    const sw = await screen.findByRole("switch", { name: "Conversar con Savia" });
    expect(sw).toBeDisabled();
    expect(screen.getByText(/Primero elige el directorio de Savia/)).toBeInTheDocument();
  });

  it("guarda el directorio escrito, sin espacios alrededor", async () => {
    fn(api.getSettings).mockResolvedValue(baseSettings());
    render(<SettingsTab />);
    const input = await screen.findByLabelText("Directorio de Savia");
    fireEvent.change(input, { target: { value: "  /home/persona/savia  " } });
    fireEvent.click(screen.getByRole("button", { name: "Guardar directorio" }));
    await waitFor(() =>
      expect(api.updateSettings).toHaveBeenCalledWith({
        conversationWorkspaceDir: "/home/persona/savia",
      })
    );
  });

  it("no guarda un directorio vacío", async () => {
    fn(api.getSettings).mockResolvedValue(baseSettings());
    render(<SettingsTab />);
    const input = await screen.findByLabelText("Directorio de Savia");
    fireEvent.change(input, { target: { value: "   " } });
    expect(screen.getByRole("button", { name: "Guardar directorio" })).toBeDisabled();
  });

  it("con directorio, encender el interruptor activa el atajo de conversación", async () => {
    fn(api.getSettings).mockResolvedValue(
      baseSettings({ conversationWorkspaceDir: "/home/persona/savia" })
    );
    render(<SettingsTab />);
    const sw = await screen.findByRole("switch", { name: "Conversar con Savia" });
    expect(sw).not.toBeDisabled();
    fireEvent.click(sw);
    await waitFor(() =>
      expect(api.updateSettings).toHaveBeenCalledWith({ conversationHotkeyEnabled: true })
    );
  });

  it("capturar un atajo nuevo lo valida sin compararlo consigo mismo y lo guarda", async () => {
    fn(api.getSettings).mockResolvedValue(
      baseSettings({
        conversationWorkspaceDir: "/home/persona/savia",
        conversationHotkeyEnabled: true,
      })
    );
    render(<SettingsTab />);
    const group = await screen.findByTestId("conversation-settings");
    const capture = Array.from(group.querySelectorAll("button")).find(
      (b) => !b.getAttribute("role") && b.textContent !== "Guardar directorio"
    );
    expect(capture).toBeTruthy();
    fireEvent.click(capture!);
    fireEvent.keyDown(window, { key: "Control" });
    fireEvent.keyDown(window, { key: "k" });
    fireEvent.keyUp(window, { key: "k" });
    await waitFor(() =>
      expect(api.validateHotkey).toHaveBeenCalledWith("ctrl+k", "conversationHotkey")
    );
    await waitFor(() =>
      expect(api.updateSettings).toHaveBeenCalledWith({ conversationHotkey: "ctrl+k" })
    );
  });

  it("muestra el atajo de conversación vigente dentro del bloque", async () => {
    fn(api.getSettings).mockResolvedValue(
      baseSettings({
        conversationWorkspaceDir: "/home/persona/savia",
        conversationHotkeyEnabled: true,
      })
    );
    render(<SettingsTab />);
    const group = await screen.findByTestId("conversation-settings");
    expect(group.textContent).toMatch(/Alt/);
    expect(group.textContent).toMatch(/Win/);
  });

  // Revisión #1682 P2-2 y P2-3: el backend rechaza lo que no funcionaría y la
  // persona ve el motivo, no un «Failed to save settings» genérico.
  it("si el backend rechaza encender la conversación, el interruptor vuelve y se ve el motivo", async () => {
    fn(api.getSettings).mockResolvedValue(
      baseSettings({ conversationWorkspaceDir: "/home/persona/savia", conversationHotkey: "ctrl+win" })
    );
    fn(api.updateSettings).mockRejectedValue(
      new Error("RPC Error: El atajo de conversación choca con el de Hold Mode (Code: -32000)")
    );
    render(<SettingsTab />);
    const sw = await screen.findByRole("switch", { name: "Conversar con Savia" });
    fireEvent.click(sw);
    await waitFor(() =>
      expect(toast.error).toHaveBeenCalledWith(
        "El atajo de conversación choca con el de Hold Mode"
      )
    );
    expect(sw).toHaveAttribute("aria-checked", "false");
  });

  it("si el backend rechaza el directorio, se ve el motivo", async () => {
    fn(api.getSettings).mockResolvedValue(baseSettings());
    fn(api.updateSettings).mockRejectedValue(
      new Error("RPC Error: Directorio de Savia: no existe /no/existe (Code: -32000)")
    );
    render(<SettingsTab />);
    const input = await screen.findByLabelText("Directorio de Savia");
    fireEvent.change(input, { target: { value: "/no/existe" } });
    fireEvent.click(screen.getByRole("button", { name: "Guardar directorio" }));
    await waitFor(() =>
      expect(toast.error).toHaveBeenCalledWith("Directorio de Savia: no existe /no/existe")
    );
  });

  it("un fallo sin motivo legible sigue diciendo que no se guardó", async () => {
    fn(api.getSettings).mockResolvedValue(
      baseSettings({ conversationWorkspaceDir: "/home/persona/savia" })
    );
    fn(api.updateSettings).mockRejectedValue(new Error("Failed to fetch"));
    render(<SettingsTab />);
    fireEvent.click(await screen.findByRole("switch", { name: "Conversar con Savia" }));
    await waitFor(() => expect(toast.error).toHaveBeenCalledWith("Failed to save settings"));
  });

  // Revisión #1682 P2-4: el bloque pasa por i18n.ts como el resto de la app.
  it("en inglés, el bloque de conversación sale en inglés", async () => {
    setLocale("en");
    try {
      fn(api.getSettings).mockResolvedValue(baseSettings());
      render(<SettingsTab />);
      expect(await screen.findByText("Conversation with Savia")).toBeInTheDocument();
      expect(screen.getByRole("switch", { name: "Talk to Savia" })).toBeDisabled();
      expect(screen.getByLabelText("Savia folder")).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Save folder" })).toBeInTheDocument();
      expect(screen.getByText(/is sent to your Claude session/)).toBeInTheDocument();
      const group = screen.getByTestId("conversation-settings");
      expect(group.textContent).not.toMatch(/Directorio|Conversar|Guardar|Primero/);
    } finally {
      setLocale("es");
    }
  });
});
