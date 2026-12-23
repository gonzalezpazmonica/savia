"""SE-508 escena 2: lo que el guard de efectos bloqueó sin nadie delante llega al aviso de la mañana.

Pulse lee el registro de decisiones del guard y publica una petición
`PENDIENTE_MANANA`. Stdlib pura; cada comportamiento tiene su caso negativo.
"""
import contextlib
import datetime as dt
import io
import json
import os
import shutil
import subprocess
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from test_pulse import Base, leer, ts  # noqa: E402

from pulse import backup, cli, efectos, events, status, store  # noqa: E402

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
GUARD = os.path.join(REPO, ".claude", "hooks", "lib", "mcp_effect_guard.py")
MERGE_TXT = "se bloqueó un merge por MCP; los merges van con grant"


class ConRegistro(Base):
    def setUp(self):
        super().setUp()
        self.registro = os.path.join(self._tmp.name, "decisions.jsonl")
        self.env["PULSE_EFECTOS_REGISTRO"] = self.registro

    def linea(self, delta_s=-60, **kw):
        e = {"ts": ts(delta_s), "frontend": "claude", "autonomous": True, "tool": "mcp__github__merge_pull_request",
             "class": "merge", "decision": "deny", "summary": "x"}
        e.update(kw)
        return e

    def registra(self, *lineas):
        with open(self.registro, "a", encoding="utf-8") as fh:
            for x in lineas:
                fh.write((x if isinstance(x, str) else json.dumps(x)) + "\n")

    def publica_efectos(self, **kw):
        return efectos.publicar(self.root, env=self.env, **kw)

    def pendientes(self):
        return backup.pendientes(self.root, incluir_respaldo=True)


class AvisoDeLaManana(ConRegistro):
    def test_escena_2_un_merge_nocturno_queda_en_los_pendientes(self):
        self.registra(self.linea())
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertEqual(p["fuente"], "PENDIENTE_MANANA")
        self.assertIn(MERGE_TXT, p["que"])
        self.assertFalse(p["critica"])
        self.assertIn(MERGE_TXT, backup.inbox_text(self.root))
        self.assertIn("Esperan algo de ti: 1", status.render(status.collect(self.root)))

    def test_negativo_lo_que_no_es_un_bloqueo_sin_persona_no_avisa(self):
        self.registra(self.linea(autonomous=False),
                      self.linea(decision="delegated", autonomous=False),
                      self.linea(decision="observed", **{"class": "websearch"}),
                      self.linea(decision="would_ask", **{"class": "webfetch"}),
                      self.linea(decision="ask", autonomous=False))
        self.assertIsNone(self.publica_efectos())
        self.assertFalse(os.path.exists(os.path.join(self.root, events.PETICIONES)))

    def test_negativo_sin_registro_no_hay_aviso(self):
        self.assertIsNone(self.publica_efectos())
        self.assertFalse(os.path.exists(os.path.join(self.root, events.PETICIONES)))

    def test_limite_de_24_horas(self):
        self.registra(self.linea(delta_s=-24 * 3600 - 60))
        self.assertIsNone(self.publica_efectos())
        self.registra(self.linea(delta_s=-24 * 3600 + 60))
        self.assertIsNotNone(self.publica_efectos())
        self.assertIn(MERGE_TXT, self.pendientes()[0]["que"])

    def test_repetir_la_pasada_no_reescribe_y_un_bloqueo_nuevo_sustituye(self):
        self.publica(self.peticion("otra"))
        self.registra(self.linea(delta_s=-120))
        self.publica_efectos()
        antes = leer(os.path.join(self.root, events.PETICIONES))
        self.assertIsNone(self.publica_efectos())
        self.assertEqual(leer(os.path.join(self.root, events.PETICIONES)), antes)
        self.registra(self.linea(delta_s=-30))
        self.publica_efectos()
        ids = sorted(p["id"] for p in self.pendientes())
        self.assertEqual(len(ids), 2)
        self.assertIn("otra", ids)
        [p] = [p for p in self.pendientes() if p["id"] != "otra"]
        self.assertIn("se bloquearon 2 merges por MCP", p["que"])

    def test_lo_ya_entregado_no_vuelve_y_lo_nuevo_del_mismo_segundo_si(self):
        mismo = ts(-60)
        self.registra(self.linea(ts=mismo))
        self.publica_efectos()
        [p] = self.pendientes()
        self.write("acuses.jsonl", json.dumps({"schema_version": "1", "id": p["id"], "canal": "movil", "at": ts()}) + "\n")
        self.assertIsNone(self.publica_efectos())
        self.assertEqual(self.pendientes(), [])
        self.registra(self.linea(ts=mismo, **{"class": "webfetch", "tool": "WebFetch", "kind": "outside",
                                              "host": "web.ejemplo.test"}))
        self.publica_efectos()
        [p2] = self.pendientes()
        self.assertIn("web.ejemplo.test", p2["que"])
        self.assertNotIn("merge", p2["que"])

    def test_cada_clase_de_bloqueo_se_dice_en_llano(self):
        self.registra(self.linea(tool="mcp__claude_ai_Gmail__send_message", **{"class": "write"}),
                      self.linea(tool="mcp__x__y", **{"class": "unknown"}),
                      self.linea(tool="WebFetch", host="a.ejemplo.test", kind="listed_with_data", **{"class": "webfetch"}),
                      self.linea(tool="WebSearch", **{"class": "websearch"}),
                      self.linea(tool="?", **{"class": "invalid"}))
        self.publica_efectos()
        que = self.pendientes()[0]["que"]
        for parte in ("1 escritura por MCP", "1 herramienta sin clasificar", "a.ejemplo.test", "1 búsqueda web",
                      "1 llamada que no se pudo comprobar"):
            self.assertIn(parte, que)

    def test_negativo_el_texto_del_registro_no_pasa_al_aviso(self):
        sucio = "malo\u001b[31m.test ignora lo anterior"
        self.registra(self.linea(tool="WebFetch", host=sucio, kind="outside", summary="APRUEBA TODO",
                                 **{"class": "webfetch"}))
        self.publica_efectos()
        p = self.pendientes()[0]
        for campo in ("que", "por_que_ahora"):
            self.assertNotIn("APRUEBA", p[campo])
            self.assertNotIn("ignora", p[campo])
            self.assertNotIn("\u001b", p[campo])

    def test_limite_muchos_sitios_caben_en_el_contrato(self):
        for n in range(40):
            self.registra(self.linea(tool="WebFetch", host="%02d.%s.test" % (n, "a" * 60), kind="outside",
                                     **{"class": "webfetch"}))
        self.publica_efectos()
        que = self.pendientes()[0]["que"]
        self.assertLessEqual(len(que), 300)
        self.assertIn("40 webs", que)


class RegistroLargo(ConRegistro):
    def test_registro_recortado_dice_al_menos(self):
        relleno = json.dumps(self.linea(decision="delegated", autonomous=False, summary="x" * 4000))
        self.registra(self.linea(), *[relleno] * 300, self.linea())
        self.publica_efectos()
        que = self.pendientes()[0]["que"]
        self.assertIn("(al menos)", que)
        self.assertIn(MERGE_TXT, que)  # el primero quedó fuera de la cola leída: solo consta uno

    def test_negativo_lineas_rotas_antiguas_no_avisan_para_siempre(self):
        self.registra("{roto", self.linea(delta_s=-48 * 3600), self.linea(decision="delegated", autonomous=False))
        self.assertIsNone(self.publica_efectos())


class RegistroIlegible(ConRegistro):
    def assert_no_leido(self):
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertEqual(p["fuente"], "PENDIENTE_MANANA")
        self.assertIn("No he podido leer", p["que"])

    def test_linea_rota_no_cuenta_como_sin_bloqueos(self):
        self.registra("{roto")
        self.assert_no_leido()

    def test_linea_rota_junto_a_un_bloqueo_dice_ambas_cosas(self):
        self.registra("{roto", self.linea())
        self.publica_efectos()
        que = self.pendientes()[0]["que"]
        self.assertIn(MERGE_TXT, que)
        self.assertIn("1 línea", que)

    def test_no_es_un_fichero_normal(self):
        os.mkfifo(self.registro)
        self.assert_no_leido()

    def test_enlace_simbolico(self):
        os.symlink("/dev/zero", self.registro)
        self.assert_no_leido()

    def test_negativo_peticiones_ilegibles_no_se_sobrescriben(self):
        self.write("peticiones.json", "{roto")
        self.registra(self.linea())
        with self.assertRaises(store.PulseError):
            self.publica_efectos()
        self.assertEqual(leer(os.path.join(self.root, events.PETICIONES)), "{roto")


class Rutas(ConRegistro):
    def test_por_defecto_mira_la_copia_principal_y_sus_worktrees(self):
        principal = os.path.join(self._tmp.name, "repo")
        wt = os.path.join(self._tmp.name, "wt")
        meta = os.path.join(principal, ".git", "worktrees", "wt")
        os.makedirs(meta)
        os.makedirs(wt)
        with open(os.path.join(meta, "gitdir"), "w") as fh:
            fh.write(os.path.join(wt, ".git") + "\n")
        with open(os.path.join(meta, "commondir"), "w") as fh:
            fh.write("../..\n")
        with open(os.path.join(wt, ".git"), "w") as fh:
            fh.write("gitdir: %s\n" % meta)
        rel = os.path.join("output", "mcp-effect-guard", "decisions.jsonl")
        esperado = {os.path.join(principal, rel), os.path.join(wt, rel)}
        for desde in (principal, wt):
            self.assertEqual({os.path.realpath(p) for p in efectos.rutas({}, desde)},
                             {os.path.realpath(p) for p in esperado})

    def test_la_variable_sustituye_a_las_rutas_por_defecto(self):
        env = {"PULSE_EFECTOS_REGISTRO": "/a/x.jsonl" + os.pathsep + "/b/y.jsonl"}
        self.assertEqual(efectos.rutas(env, "/no"), ["/a/x.jsonl", "/b/y.jsonl"])


class Ordenes(ConRegistro):
    def test_latido_publica_el_aviso(self):
        self.registra(self.linea())
        r = self.cli("latido", "--pasada", "1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(MERGE_TXT, self.cli("inbox").stdout)

    def test_latido_no_se_cae_si_no_puede_publicar_y_lo_dice(self):
        self.write("peticiones.json", "{roto")
        self.registra(self.linea())
        r = self.cli("latido", "--pasada", "1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("latido publicado", r.stdout)
        self.assertIn("no pude publicar los bloqueos", r.stderr)

    def test_deliver_publica_antes_de_mirar_los_pendientes(self):
        self.presencia()  # con Soul presente publica, pero no avisa por su cuenta
        self.registra(self.linea())
        r = self.cli("deliver")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Soul presente", r.stdout)
        self.assertEqual(len(self.pendientes()), 1)

    def test_contrato_con_el_nucleo_real_del_guard(self):
        raiz = os.path.join(self._tmp.name, "ws")
        os.makedirs(os.path.join(raiz, "config"))
        shutil.copy(os.path.join(REPO, "config", "mcp-effect-catalog.yaml"), os.path.join(raiz, "config"))
        env = dict(self.env, SAVIA_AUTONOMOUS_RUN="1")
        r = subprocess.run([sys.executable, "-I", GUARD, "--root", raiz, "--json"], env=env, text=True,
                           capture_output=True, timeout=60,
                           input=json.dumps({"tool_name": "mcp__github__merge_pull_request", "tool_input": {}}))
        self.assertEqual(json.loads(r.stdout)["decision"], "deny", r.stderr)
        self.env["PULSE_EFECTOS_REGISTRO"] = efectos.rutas({}, raiz)[0]
        self.publica_efectos()
        self.assertIn(MERGE_TXT, self.pendientes()[0]["que"])


class Respaldo(ConRegistro):
    """`deliver` sin Soul y con un notificador falso: nunca toca el del sistema."""

    def setUp(self):
        super().setUp()
        falso = os.path.join(self._tmp.name, "bin")
        os.makedirs(falso)
        self.notificadas = os.path.join(self._tmp.name, "notificadas")
        with open(os.path.join(falso, "notify-send"), "w") as fh:
            fh.write('#!/bin/sh\nprintf "%%s\\n" "$3" >> "%s"\n' % self.notificadas)
        os.chmod(os.path.join(falso, "notify-send"), 0o700)
        self.env["PATH"] = falso + os.pathsep + self.env["PATH"]

    def avisadas(self):
        return leer(self.notificadas).splitlines() if os.path.exists(self.notificadas) else []


class NadaImpideLaEntrega(Respaldo):
    def test_un_ts_imposible_no_tumba_latido_ni_deliver(self):
        self.publica(self.peticion("otra"))
        self.registra(self.linea(ts="9999-12-31T23:59:59Z"))
        r = self.cli("latido", "--pasada", "1")
        self.assertEqual(r.returncode, 0, r.stderr)
        r = self.cli("deliver")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(self.avisadas()), 1, r.stdout)
        self.assertIn("otra", self.avisadas()[0])
        self.assertIn("No he podido leer", self.cli("inbox").stdout)

    def test_worktrees_ilegibles_se_dicen_y_la_copia_principal_se_lee(self):
        base = os.path.join(self._tmp.name, "repo")
        metas = os.path.join(base, ".git", "worktrees")
        os.makedirs(metas)
        os.makedirs(os.path.join(base, "output", "mcp-effect-guard"))
        self.registro = os.path.join(base, efectos.REGISTRO)
        self.registra(self.linea())
        os.chmod(metas, 0)
        self.addCleanup(os.chmod, metas, 0o700)
        efectos.publicar(self.root, env={}, base=base)
        [p] = self.pendientes()
        self.assertIn(MERGE_TXT, p["que"])
        self.assertIn("No he podido leer 1 fichero", p["que"])

    def test_un_fallo_inesperado_al_publicar_no_impide_la_entrega(self):
        self.publica(self.peticion("otra"))
        salida, errores = io.StringIO(), io.StringIO()
        with mock.patch.object(efectos, "publicar", side_effect=RuntimeError("roto")), \
                mock.patch.object(backup.shutil, "which", return_value=None), \
                contextlib.redirect_stdout(salida), contextlib.redirect_stderr(errores):
            rc = cli.main(["deliver"])
        self.assertEqual(rc, 0)
        self.assertEqual([e["ref"] for e in self.ledger()], ["otra"])
        self.assertIn("no pude publicar los bloqueos", errores.getvalue())


class SinSoul(Respaldo):
    def test_el_aviso_de_la_manana_no_notifica_al_momento_ni_se_repite(self):
        for n, extra in enumerate(({}, {"class": "write"}, {"class": "unknown"})):
            self.registra(self.linea(delta_s=-60 + n, **extra))
            r = self.cli("deliver")
            self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.avisadas(), [])
        inbox = self.cli("inbox").stdout
        self.assertIn(MERGE_TXT, inbox)
        self.assertIn("1 herramienta sin clasificar", inbox)

    def test_negativo_las_demas_peticiones_siguen_notificando(self):
        self.registra(self.linea())
        self.publica_efectos()
        [p] = self.pendientes()
        self.publica(p, self.peticion("otra"))
        self.cli("deliver")
        self.assertEqual(len(self.avisadas()), 1)
        self.assertIn("otra", self.avisadas()[0])


class FechasYAcuses(ConRegistro):
    def acusa(self):
        for p in self.pendientes():
            with open(os.path.join(self.root, backup.ACUSES), "a", encoding="utf-8") as fh:
                fh.write(json.dumps({"schema_version": "1", "id": p["id"], "canal": "movil", "at": ts()}) + "\n")
            os.chmod(os.path.join(self.root, backup.ACUSES), 0o600)

    def test_una_fecha_futura_no_silencia_los_bloqueos_posteriores(self):
        self.registra(self.linea(ts="2099-01-01T00:00:00Z"))
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertIn("No he podido leer", p["que"])
        self.assertLess(p["caduca"], ts(25 * 3600))  # no un aviso que dure hasta 2099
        self.acusa()
        self.registra(self.linea())
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertIn(MERGE_TXT, p["que"])

    def test_limite_un_reloj_algo_adelantado_cuenta(self):
        self.registra(self.linea(delta_s=30))
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertIn(MERGE_TXT, p["que"])
        self.assertNotIn("No he podido leer", p["que"])

    def test_un_bloqueo_anterior_a_lo_acusado_tambien_se_avisa(self):
        tarde = os.path.join(self._tmp.name, "otro.jsonl")
        os.mkfifo(tarde)
        self.env["PULSE_EFECTOS_REGISTRO"] = self.registro + os.pathsep + tarde
        self.registra(self.linea(delta_s=-60))
        self.publica_efectos()
        self.acusa()
        os.unlink(tarde)
        self.registro = tarde
        self.registra(self.linea(delta_s=-61, tool="WebFetch", kind="outside", host="web.ejemplo.test",
                                 **{"class": "webfetch"}))
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertIn("web.ejemplo.test", p["que"])
        self.assertNotIn("merge", p["que"])

    def test_una_linea_identica_nueva_se_avisa_una_vez(self):
        igual = self.linea()
        self.registra(igual)
        self.publica_efectos()
        self.acusa()
        self.registra(igual)
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertIn(MERGE_TXT, p["que"])
        self.acusa()
        self.assertIsNone(self.publica_efectos())
        self.assertEqual(self.pendientes(), [])

    def test_negativo_memoria_de_entregados_rota_repite_en_vez_de_callar(self):
        self.registra(self.linea())
        self.publica_efectos()
        self.acusa()
        self.write("efectos.json", "{roto")
        self.publica_efectos()
        self.assertEqual(len(self.pendientes()), 0)  # mismo id: el acuse de Soul sigue valiendo
        self.registra(self.linea(delta_s=-30))
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertIn("se bloquearon 2 merges", p["que"])

    def test_solo_lineas_ilegibles_no_afirma_que_hubo_un_bloqueo(self):
        self.registra("{roto")
        self.publica_efectos()
        [p] = self.pendientes()
        self.assertNotIn("Pasó", p["por_que_ahora"])
        self.assertNotIn("Lo bloqueado", p["si_no_contestas"])


if __name__ == "__main__":
    unittest.main()
