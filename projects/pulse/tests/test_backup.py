"""Canal de respaldo: regresión de la contra-evaluación de Codex sobre aud3-pulse (H4)."""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

from pulse import backup  # noqa: E402
from pulse.store import PulseError  # noqa: E402
from test_pulse import Base  # noqa: E402


class Carrera(Base):
    def test_deliver_no_dice_cero_avisos_si_las_peticiones_se_rompen_tras_la_primera_comprobacion(self):
        self.publica(self.peticion("aviso-run-a-1"))
        ruta = os.path.join(self.root, "peticiones.json")
        real = backup.estado_peticiones
        llamadas = []

        def una_vez_ok_y_luego_rompe(root):
            est = real(root)
            if not llamadas:
                os.chmod(ruta, 0o666)  # inseguro => FALLIDA a partir de ahora
            llamadas.append(1)
            return est
        notificados = []
        backup.estado_peticiones = una_vez_ok_y_luego_rompe
        try:
            with self.assertRaises(PulseError):
                backup.entregar(self.root, notificador=lambda t, x: notificados.append(x) or True)
        finally:
            backup.estado_peticiones = real
        self.assertEqual(notificados, [])

    def test_deliver_no_dice_cero_avisos_si_se_rompe_entre_la_comprobacion_bajo_cerrojo_y_la_lectura(self):
        self.publica(self.peticion("aviso-run-a-1"))
        ruta = os.path.join(self.root, "peticiones.json")
        real = backup._peticiones_legibles

        def comprueba_y_rompe(root):
            real(root)  # pasa: legible
            os.chmod(ruta, 0o666)  # se rompe justo antes de pendientes()
        notificados = []
        backup._peticiones_legibles = comprueba_y_rompe
        try:
            with self.assertRaises(PulseError):
                backup.entregar(self.root, notificador=lambda t, x: notificados.append(x) or True)
        finally:
            backup._peticiones_legibles = real
        self.assertEqual(notificados, [])


if __name__ == "__main__":
    unittest.main()
