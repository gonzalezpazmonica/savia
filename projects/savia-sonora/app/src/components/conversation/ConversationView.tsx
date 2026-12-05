import { useEffect, useState, type ReactNode } from "react";
import { api } from "@/lib/api";
import { useConversation } from "@/lib/conversation/conversationState";

export const SEND_NOTICE = "Esto se envía a tu sesión de Claude";
export const OFFLINE_TEXT = "Ahora no puedo pensar: no hay conexión con mi sesión";

export interface ConversationViewProps {
  /**
   * Hueco para la cara de SE-538. Cuando `components/face` esté en main se le
   * pasa `<SaviaFace …/>` (o se envuelve con `ConversationStage`). La
   * conversación se pinta igual con cara o sin ella.
   */
  face?: ReactNode;
}

/** Vista mínima de conversación (SE-537 S1): texto por partes, sin voz. */
export function ConversationView({ face }: ConversationViewProps) {
  const s = useConversation();
  const [confirming, setConfirming] = useState(false);
  // Si el turno termina mientras se confirma, la pregunta ya no aplica.
  useEffect(() => {
    if (!s.working) setConfirming(false);
  }, [s.working]);
  const confirmStop = async () => {
    setConfirming(false);
    // La sesión responde con execution-cancel-requested / execution-cancelled.
    await api.requestCancelExecution(true);
  };
  return (
    <div className="flex flex-col items-center gap-3 p-6 max-w-2xl mx-auto">
      {face != null && (
        <div data-face-region className="w-40 max-w-[60vw]">
          {face}
        </div>
      )}
      <div data-conversation className="w-full flex flex-col gap-3">
        {s.listening && (
          <p role="status" className="text-sm font-medium rounded-md border px-3 py-2">
            {SEND_NOTICE}
          </p>
        )}
        {s.working && (
          <div className="flex items-center gap-3">
            <p data-testid="work-indicator" className="text-sm text-muted-foreground">
              Savia está trabajando{s.tool ? ` (${s.tool})` : ""}…
            </p>
            {!confirming && s.cancel !== "requested" && (
              <button
                type="button"
                className="text-sm rounded-md border px-3 py-1"
                onClick={() => setConfirming(true)}
              >
                Parar trabajo
              </button>
            )}
          </div>
        )}
        {s.working && confirming && (
          <div role="alertdialog" aria-label="Confirmar parar trabajo" className="text-sm rounded-md border px-3 py-2 flex flex-col gap-2">
            <p>¿Parar el trabajo que está haciendo Savia? La sesión sigue abierta.</p>
            <div className="flex gap-2">
              <button type="button" className="rounded-md border px-3 py-1" onClick={confirmStop}>
                Sí, parar
              </button>
              <button type="button" className="rounded-md border px-3 py-1" onClick={() => setConfirming(false)}>
                No, que siga
              </button>
            </div>
          </div>
        )}
        {s.cancel && (
          <p data-testid="cancel-status" className="text-sm text-muted-foreground">
            {s.cancel === "requested" ? "Parando el trabajo…" : "Trabajo parado. La sesión sigue abierta."}
          </p>
        )}
        {s.permission && (
          <p role="alert" className="text-sm rounded-md border px-3 py-2">
            {s.permission.text} ({s.permission.tool})
          </p>
        )}
        {s.modelMissing && (
          <p role="alert" data-testid="model-missing" className="text-sm rounded-md border px-3 py-2">
            {s.modelMissing}
          </p>
        )}
        {s.voiceMissing && (
          <p role="status" data-testid="voice-missing" className="text-sm rounded-md border px-3 py-2">
            {s.voiceMissing}
          </p>
        )}
        {s.offline && (
          <p data-testid="session-offline" className="text-sm rounded-md border px-3 py-2">
            {s.offlineText ?? OFFLINE_TEXT} <span className="text-muted-foreground">{s.offline}</span>
          </p>
        )}
        {s.turns.length === 0 && !s.offline && (
          <p className="text-sm text-muted-foreground">
            Mantén pulsado el atajo de conversación para hablar con Savia.
          </p>
        )}
        <div aria-live="polite" className="flex flex-col gap-2">
          {s.turns.map((t) => (
            <p
              key={t.id}
              data-testid={`turn-${t.id}`}
              className={t.error ? "whitespace-pre-wrap text-muted-foreground" : "whitespace-pre-wrap"}
            >
              {t.text}
            </p>
          ))}
        </div>
      </div>
    </div>
  );
}
