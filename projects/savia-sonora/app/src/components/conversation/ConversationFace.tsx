import { SaviaFace, type FaceStyleId } from "@/components/face/SaviaFace";
import { useFaceState } from "@/lib/face/faceState";
import { useSpeechMouth } from "@/hooks/useSpeechMouth";

export interface ConversationFaceProps {
  styleId?: FaceStyleId;
  /** Fija el movimiento reducido; sin valor sigue `prefers-reduced-motion`. */
  reducedMotion?: boolean;
}

/**
 * Cara de Savia para la vista de conversación (SE-537 + SE-538).
 *
 * El modo sale de los eventos de la sesión y de la voz (useFaceState); la
 * boca, de `speech-level` vía useSpeechMouth, que descarta las épocas
 * anteriores a la última interrupción. Solo observa: no manda nada.
 */
export function ConversationFace({ styleId = "buhita", reducedMotion }: ConversationFaceProps) {
  const face = useFaceState();
  const open = useSpeechMouth({ reducedMotion });
  return (
    <SaviaFace styleId={styleId} mode={face.mode} level={open} reducedMotion={reducedMotion} />
  );
}
