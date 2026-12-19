import { useState } from "react";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { ModelDownloadProgress } from "./ModelDownloadProgress";
import { AlertTriangle } from "lucide-react";

interface ModelRecoveryModalProps {
  open: boolean;
  modelName: string;
  onComplete: () => void;
}

/**
 * SE-537 AC «caché fría»: sin el modelo en caché, abrir la app no descarga
 * nada. El modal lo dice y la descarga empieza solo si la persona la pide.
 */
export function ModelRecoveryModal({
  open,
  modelName,
  onComplete,
}: ModelRecoveryModalProps) {
  const [requested, setRequested] = useState(false);
  const handleComplete = (success: boolean) => {
    if (success) {
      onComplete();
    }
    // If not successful, the ModelDownloadProgress will show retry UI
  };

  return (
    <Dialog open={open}>
      <DialogContent
        className="sm:max-w-md glass-strong rounded-2xl border-border/50"
        onPointerDownOutside={(e) => e.preventDefault()}
        onEscapeKeyDown={(e) => e.preventDefault()}
        showCloseButton={false}
      >
        <DialogHeader className="space-y-3">
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-xl bg-amber-500/10 border border-amber-500/20 flex items-center justify-center">
              <AlertTriangle className="w-5 h-5 text-amber-500" />
            </div>
            <div>
              <DialogTitle className="text-lg">Falta el modelo de voz</DialogTitle>
              <DialogDescription className="text-sm">
                Sin el modelo «{modelName}» Sonora no puede transcribir. No se descarga nada
                hasta que lo pidas.
              </DialogDescription>
            </div>
          </div>
        </DialogHeader>
        <div className="flex items-center justify-center py-4">
          {requested ? (
            <ModelDownloadProgress
              modelName={modelName}
              onComplete={handleComplete}
              autoStart={true}
            />
          ) : (
            <div className="flex flex-col gap-2">
              <Button className="rounded-xl" onClick={() => setRequested(true)}>
                Descargar «{modelName}»
              </Button>
              <Button variant="ghost" className="rounded-xl text-xs" onClick={onComplete}>
                Ahora no: lo descargaré en Ajustes
              </Button>
            </div>
          )}
        </div>
      </DialogContent>
    </Dialog>
  );
}
