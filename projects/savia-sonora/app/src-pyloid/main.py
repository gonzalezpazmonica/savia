"""Lanzador de Sonora: sin efectos laterales en el nivel superior.

El worker de voz (`services/conversation/tts_worker.py`) arranca su hijo con
`multiprocessing` en modo `spawn`, y el hijo vuelve a ejecutar este fichero
como `__mp_main__` antes de llegar a su función. Por eso aquí solo hay una
guarda: la app (Pyloid, ventanas, atajos, controlador) vive en `app_main` y se
importa únicamente en el proceso principal. `freeze_support()` va primero para
que un bundle congelado (pyloid-builder / PyInstaller) no relance la app
entera en el hijo.
"""
import multiprocessing

if __name__ == "__main__":
    multiprocessing.freeze_support()
    import app_main  # noqa: F401  (arranca la app al importarse)
