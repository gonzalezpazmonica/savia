"""Auditoría externa 2026-12-14 de Pulse S1n: ocho defectos de corrección funcional.

Cada caso reproduce la entrada exacta del hallazgo (H1..H8). Todo en directorio
temporal; la consulta se simula con un `runner` inyectado. Sin red.
"""
import datetime as dt
import os
import subprocess
import sys
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

from pulse import backup, nocturna, status, store  # noqa: E402
from test_nocturna import ENV, T0, NocturnaBase, corrida, cruda, falla, horas, respuesta  # noqa: E402
from test_pulse import ts  # noqa: E402, F401


class H1VerdeVencidoEntreConsultas(NocturnaBase):
    def test_verde_de_25h59_ya_no_es_bien_dos_minutos_despues(self):
        self.paso(respuesta(corrida(horas(25, 59), "success")))
        d = status.collect(self.root, ahora=T0 + dt.timedelta(minutes=2), env=ENV)
        self.assertNotEqual(d["nocturna"]["estado"], "verde")
        self.assertNotIn("bien", status.render(d).split("Comprobación nocturna:")[1].split("\n")[0])

    def test_a_las_26h_exactas_sigue_siendo_bien(self):
        self.paso(respuesta(corrida(horas(25, 58), "success")))
        d = status.collect(self.root, ahora=T0 + dt.timedelta(minutes=2), env=ENV)
        self.assertEqual(d["nocturna"]["estado"], "verde")


class H2CambioDeRama(NocturnaBase):
    ENV_REL = dict(ENV, PULSE_NOCTURNA_RAMA="release")

    def test_status_no_hereda_el_verde_de_otra_rama(self):
        self.paso(respuesta(corrida(horas(2), "success")))
        d = status.collect(self.root, ahora=T0, env=self.ENV_REL)
        self.assertEqual(d["nocturna"]["estado"], "sin_datos")

    def test_dos_rojos_de_ramas_distintas_no_forman_racha(self):
        self.rojo()
        _, ev = self.paso(respuesta(corrida(horas(5), headBranch="release", dias=1)), dias=1, env=self.ENV_REL)
        self.assertEqual(ev["racha"], 1)

    def test_el_ledger_no_lleva_nombres_de_rama(self):
        self.paso(respuesta(corrida(horas(5), headBranch="release")), env=self.ENV_REL)
        with open(os.path.join(self.root, "eventos.jsonl"), encoding="utf-8") as fh:
            self.assertNotIn("release", fh.read())


class H3EscrituraParcial(NocturnaBase):
    def _media_escritura(self, raise_after):
        real = os.write

        def w(fd, data):
            data = bytes(data)
            if len(data) > 40 and b"nocturna_comprobada" in data and b"rojo" in data:
                n = real(fd, data[: len(data) // 2])
                if raise_after:
                    raise OSError("disco lleno simulado")
                return n
            return real(fd, data)
        return mock.patch("pulse.store.os.write", side_effect=w)

    def test_escritura_corta_se_completa(self):
        self.verde()
        with self._media_escritura(False):
            accion, _ = self.rojo(dias=1)
        self.assertEqual(accion, "rojo")
        self.assertEqual([e["resultado"] for e in self.comprobadas()], ["verde", "rojo"])  # ledger sin líneas rotas

    def test_cola_incompleta_status_no_dice_bien_y_el_reintento_se_lee(self):
        self.verde()
        with self._media_escritura(True):
            with self.assertRaises(OSError):
                self.rojo(dias=1)
        d = status.collect(self.root, ahora=T0 + dt.timedelta(days=1), env=ENV)
        self.assertNotEqual(d["nocturna"]["estado"], "verde")
        self.rojo(dias=1)  # reintento completo: no se concatena al fragmento
        d = status.collect(self.root, ahora=T0 + dt.timedelta(days=1), env=ENV)
        self.assertEqual(d["nocturna"]["estado"], "rojo")

    def test_append_ajeno_tras_cola_rota_no_devuelve_el_verde(self):
        """Revisión 4: el append de otro evento cierra la línea rota con un salto; la línea
        truncada queda rechazada y el verde anterior no puede volver a mostrarse vigente."""
        self.verde()
        with self._media_escritura(True):
            with self.assertRaises(OSError):
                self.rojo(dias=1)
        from pulse import events
        events.job_start(self.root, "ajeno")
        d = status.collect(self.root, ahora=T0 + dt.timedelta(days=1), env=ENV)
        self.assertNotEqual(d["nocturna"]["estado"], "verde")
        self.assertEqual(d["nocturna"]["estado"], "ledger_incompleto")

    def test_rojo_anadido_entre_lecturas_no_deja_ver_el_verde_anterior(self):
        """Revisión 5: una comprobación roja que entra tras leer el ledger no puede hacer que la
        línea rota parezca superada mientras los eventos son el snapshot anterior (verde)."""
        self.verde()
        with self._media_escritura(True):
            with self.assertRaises(OSError):
                self.rojo(dias=1)
        from pulse import events
        events.job_start(self.root, "ajeno")
        real = store._read_bytes_checked
        hecho = []

        def leer_y_luego_rojo(path, limit):
            r = real(path, limit)
            if path.endswith(events.EVENTS) and not hecho:
                hecho.append(1)
                self.rojo(dias=1)  # otro proceso añade un rojo completo justo después de la lectura
            return r
        with mock.patch("pulse.store._read_bytes_checked", side_effect=leer_y_luego_rojo):
            d = status.collect(self.root, ahora=T0 + dt.timedelta(days=1), env=ENV)
        self.assertTrue(hecho)
        self.assertNotEqual(d["nocturna"]["estado"], "verde")


class H4LecturaFallidaDePeticiones(NocturnaBase):
    def _rota(self):
        self.write("peticiones.json", "{roto")

    def test_deliver_no_anuncia_cero_si_no_puede_leer(self):
        self._rota()
        r = self.cli("deliver")
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertNotIn("Avisos por respaldo: 0", r.stdout)

    def test_status_advierte_que_no_puede_leer_pendientes(self):
        self._rota()
        d = status.collect(self.root, ahora=T0, env=ENV)
        self.assertTrue(any("pendientes" in p for p in d["problemas"]), d["problemas"])
        self.assertNotIn("nada que conste", status.render(d))

    def test_sin_fichero_sigue_siendo_cero(self):
        r = self.cli("deliver")
        self.assertEqual(r.returncode, 0, r.stderr)


class H5RespuestaNoDecodificable(NocturnaBase):
    def test_error_de_decodificacion_es_respuesta_ilegible(self):
        self.verde()
        exc = UnicodeDecodeError("utf-8", b"\xff", 0, 1, "invalid start byte")
        accion, ev = self.paso(falla(exc), dias=1)
        self.assertEqual((accion, ev["resultado"], ev["motivo"]), ("no_consultable", "no_consultable", "respuesta_ilegible"))
        d = status.collect(self.root, ahora=T0 + dt.timedelta(days=1), env=ENV)
        self.assertEqual(d["nocturna"]["estado"], "no_consultable")


class H6TransicionesElMismoDia(NocturnaBase):
    def _entregar(self):
        with mock.patch("pulse.store.now", return_value=T0):
            return backup.entregar(self.root, notificador=lambda t, x: True)["avisados"]

    def test_consulta_fallida_y_luego_rojo_confirmado_avisan_dos_veces(self):
        self.paso(falla(OSError("sin gh")))
        n1 = self._entregar()
        self.rojo()
        n2 = self._entregar()
        self.assertEqual((len(n1), len(n2)), (1, 1))
        self.assertNotEqual(n1, n2)

    def test_repeticion_identica_conserva_el_mismo_id(self):
        self.rojo()
        a = self.ids_en_fichero()
        self.rojo()
        self.assertEqual(a, self.ids_en_fichero())


class H7PrimerVerdeSinRacha(NocturnaBase):
    def test_primer_exito_no_anuncia_cierre_inexistente(self):
        accion, ev = self.verde()
        self.assertNotIn("racha en rojo terminó", nocturna.resumen(accion, ev))

    def test_cierre_real_si_se_anuncia(self):
        self.rojo()
        accion, ev = self.verde(dias=1)
        self.assertIn("racha en rojo terminó", nocturna.resumen(accion, ev))


class H8CierreInterrumpido(NocturnaBase):
    def test_reintento_recupera_el_cierre_pendiente(self):
        self.rojo()
        self.rojo(dias=1)
        real = store.append_jsonl

        def falla_cierre(root, name, rec, sch):
            if rec["tipo"] == "nocturna_racha_cerrada":
                raise OSError("E/S simulada")
            return real(root, name, rec, sch)
        with mock.patch("pulse.store.append_jsonl", side_effect=falla_cierre):
            with self.assertRaises(OSError):
                self.verde(dias=2)
        self.assertEqual(self.cerradas(), [])
        self.verde(dias=2)  # reintento
        self.assertEqual([c["longitud"] for c in self.cerradas()], [2])
        self.verde(dias=2)  # idempotente
        self.assertEqual(len(self.cerradas()), 1)


if __name__ == "__main__":
    unittest.main()


class R3PeticionesPorConfiguracion(NocturnaBase):
    """Revisión 3 (Codex, P2 bloqueante): un verde de otra configuración no borra el aviso rojo no resuelto."""
    ENV_REL = dict(ENV, PULSE_NOCTURNA_RAMA="release")

    def setUp(self):
        super().setUp()
        p = mock.patch("pulse.store.now", return_value=T0)  # las fixtures son de marzo: que no caduquen con el reloj real
        p.start()
        self.addCleanup(p.stop)

    def _noct(self):
        return [i for i in self.ids_en_fichero() if i.startswith("nocturna-")]

    def test_verde_de_otra_rama_conserva_el_aviso_rojo_de_la_anterior(self):
        self.rojo()
        (rojo,) = self._noct()
        self.paso(respuesta(corrida(horas(2), "success", headBranch="release")), env=self.ENV_REL)
        self.assertEqual(self._noct(), [rojo])

    def test_rojo_de_otra_rama_no_sustituye_al_de_la_primera(self):
        self.rojo()
        self.paso(respuesta(corrida(horas(5), headBranch="release")), env=self.ENV_REL)
        a, b = self._noct()
        self.assertNotEqual(a, b)

    def test_el_verde_de_la_misma_configuracion_si_retira_su_aviso(self):
        self.rojo()
        self.verde(dias=1)
        self.assertEqual(self._noct(), [])
