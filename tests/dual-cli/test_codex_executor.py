"""SE-396 H09 / SE-531 D2: primer adaptador real del contrato de ejecutores (Codex).

Todas las pruebas usan un Codex SIMULADO (un script que registra su argv y se
comporta según el prompt). Ninguna llama al proveedor.
"""
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "scripts/dual-cli"
sys.path.insert(0, str(CORE))
sys.path.insert(0, str(ROOT / "scripts"))
from contracts import AdapterRegistry, execution_request, execution_result  # noqa: E402
from protocol import ProtocolError  # noqa: E402
import codex_executor as ce  # noqa: E402
from runtime import _execute_with_deadline  # noqa: E402

FICHA_REAL = ROOT / "contracts/runtime/codex.yaml"

FAKE = textwrap.dedent("""\
    #!/usr/bin/env python3
    import json, os, signal, subprocess, sys, time
    argv = sys.argv[1:]
    prompt = argv[-1]
    log = os.environ.get("FAKE_CODEX_LOG")
    if log:
        with open(log, "a") as f:
            f.write(json.dumps(argv) + "\\n")
    out = argv[argv.index("-o") + 1] if "-o" in argv else None
    cwd = argv[argv.index("-C") + 1] if "-C" in argv else os.getcwd()
    print("fake-codex stdout")
    print("fake-codex stderr", file=sys.stderr)
    if "MODO:ok" in prompt:
        open(os.path.join(cwd, "producto.txt"), "w").write("hecho\\n")
        if out: open(out, "w").write("ESTADO: OK\\n")
        sys.exit(0)
    if "MODO:rc0-sin-efecto" in prompt:
        if out: open(out, "w").write("ESTADO: OK\\n")   # lo DECLARA, no hace nada
        sys.exit(0)
    if "MODO:fallo" in prompt:
        open(os.path.join(cwd, "parcial.txt"), "w").write("a medias\\n")
        sys.exit(3)
    if "MODO:caida" in prompt:
        os.kill(os.getpid(), signal.SIGKILL)
    if "MODO:cuelga" in prompt:
        nieto = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"])
        open(os.environ["FAKE_CODEX_PIDS"], "w").write(f"{os.getpid()} {nieto.pid}")
        time.sleep(60)
    if "MODO:nieto-cierra" in prompt:
        # el líder muere con SIGTERM al instante; el nieto tarda 0,3 s en cerrar bien
        marca = os.environ["FAKE_CODEX_PIDS"] + ".cerrado"
        codigo = ("import signal, sys, time\\n"
                  "def fin(*a):\\n"
                  "    time.sleep(0.3); open(sys.argv[1], 'w').write('ok'); sys.exit(0)\\n"
                  "signal.signal(signal.SIGTERM, fin); print('listo', flush=True); time.sleep(60)\\n")
        nieto = subprocess.Popen([sys.executable, "-c", codigo, marca], stdout=subprocess.PIPE)
        nieto.stdout.readline()
        open(os.environ["FAKE_CODEX_PIDS"], "w").write(f"{os.getpid()} {nieto.pid}")
        time.sleep(60)
    if "MODO:nieto-queda" in prompt or "MODO:nieto-separado" in prompt:
        nieto = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"],
                                 start_new_session="MODO:nieto-separado" in prompt)
        open(os.environ["FAKE_CODEX_PIDS"], "w").write(f"{nieto.pid}")
        sys.exit(0)
    if "MODO:ignora-term" in prompt:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        open(os.environ["FAKE_CODEX_PIDS"], "w").write(f"{os.getpid()}")
        time.sleep(60)
    sys.exit(9)
""")


def vivo(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    try:  # un zombi cuenta como muerto
        return Path(f"/proc/{pid}/stat").read_text().split(")")[-1].split()[0] != "Z"
    except OSError:
        return False


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.codex = self.bin / "codex"
        self.codex.write_text(FAKE)
        self.codex.chmod(0o755)
        self.wt = self.root / "wt"
        self.run_dir = self.root / "run"
        self.run_dir.mkdir()
        subprocess.run(["git", "-C", str(self.root), "init", "-q", str(self.wt)], check=True)
        for k, v in (("user.email", "t@t"), ("user.name", "t")):
            subprocess.run(["git", "-C", str(self.wt), "config", k, v], check=True)
        (self.wt / "base.txt").write_text("base\n")
        subprocess.run(["git", "-C", str(self.wt), "add", "."], check=True)
        subprocess.run(["git", "-C", str(self.wt), "commit", "-q", "-m", "base"], check=True)
        self.argv_log = self.root / "argv.log"
        self.pids = self.root / "pids.txt"
        os.environ["FAKE_CODEX_LOG"] = str(self.argv_log)
        os.environ["FAKE_CODEX_PIDS"] = str(self.pids)
        self.addCleanup(os.environ.pop, "FAKE_CODEX_LOG", None)
        self.addCleanup(os.environ.pop, "FAKE_CODEX_PIDS", None)
        self.addCleanup(self.limpiar_procesos)

    def limpiar_procesos(self):
        if self.pids.exists():
            for pid in map(int, self.pids.read_text().split()):
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass

    def job(self, prompt, **kw):
        kw.setdefault("add_dirs", ())
        return ce.CodexJob(prompt=prompt, workdir=str(self.wt), run_dir=str(self.run_dir),
                           model="modelo-x", effort="low", **kw)

    def adapter(self, job, ficha=FICHA_REAL, **kw):
        return ce.CodexAdapter(ficha, {"in": job}, binary=str(self.codex), **kw)

    def request(self, **kw):
        base = {"request_id": "r1", "capability_id": "exec.run", "context_ref": "ctx",
                "scope_ref": "scope", "input_ref": "in", "required_capabilities": [],
                "deadline_ms": 20000, "external_effect_intent": False}
        base.update(kw)
        return execution_request(base)

    def ficha_medida(self, **campos):
        import yaml
        runtime = {"aislamiento": "ninguno", "rc_en_error": "fiable", "senal_cuota": "ninguna",
                   "informa_uso": "no", "reanudacion": "no_soportada", "limpieza": "ninguna",
                   "flujo_llamadas": "ninguno"}
        runtime.update(campos)
        medidos = [k for k, v in runtime.items() if v != "no_medido"]
        runtime["fuente"] = {k: "prueba-sintetica" for k in medidos}
        runtime["version_cli"] = {k: "0.0.0" for k in medidos}
        path = self.root / "codex.yaml"
        path.write_text(yaml.safe_dump({"ficha": "codex", "runtime": runtime}))
        return path


class Capacidades(Base):
    def test_descriptor_de_la_ficha_real_solo_declara_ejecutar(self):
        a = self.adapter(self.job("MODO:ok"))
        self.assertEqual(a.describe()["capability_ids"], ["exec.run"])
        AdapterRegistry([a])  # cumple los cinco puertos del contrato

    def test_capacidad_no_declarada_se_rechaza_sin_lanzar_codex(self):
        a = self.adapter(self.job("MODO:ok"))
        res = a.execute(self.request(required_capabilities=["exec.resume"]))
        execution_result(res)
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "UNSUPPORTED_CAPABILITY")
        self.assertFalse(self.argv_log.exists(), "no debe lanzarse Codex")
        self.assertFalse(a.preflight({"request_id": "r1", "policy_revision": "p",
                                      "capability_ids": ["exec.resume"]})["ok"])

    def test_capacidad_declarada_en_la_ficha_si_se_acepta(self):
        a = self.adapter(self.job("MODO:ok"), ficha=self.ficha_medida(reanudacion="por_sesion"))
        self.assertIn("exec.resume", a.describe()["capability_ids"])
        pre = a.preflight({"request_id": "r1", "policy_revision": "p",
                           "capability_ids": ["exec.resume"]})
        self.assertTrue(pre["ok"])

    def test_no_medido_nunca_da_capacidad(self):
        a = self.adapter(self.job("MODO:ok"), ficha=self.ficha_medida(reanudacion="no_medido"))
        self.assertNotIn("exec.resume", a.describe()["capability_ids"])

    def test_valor_fuera_del_esquema_no_construye_el_adaptador(self):
        with self.assertRaises(ProtocolError):
            self.adapter(self.job("MODO:ok"), ficha=self.ficha_medida(limpieza="no_soportada"))

    def test_ficha_invalida_no_construye_el_adaptador(self):
        mala = self.root / "codex.yaml"
        mala.write_text("ficha: codex\nruntime:\n  aislamiento: casi\n")
        with self.assertRaises(ProtocolError):
            ce.CodexAdapter(mala, {}, binary=str(self.codex))

    def test_ficha_ausente_no_construye_el_adaptador(self):
        with self.assertRaises(ProtocolError):
            ce.CodexAdapter(self.root / "no-existe.yaml", {}, binary=str(self.codex))


class Recibo(Base):
    def test_rc0_con_efecto_observado_es_succeeded_y_el_recibo_separa_lo_declarado(self):
        a = self.adapter(self.job("MODO:ok", espera_efecto=True))
        res = a.execute(self.request())
        execution_result(res)
        self.assertEqual(res["state"], "succeeded")
        self.assertIs(res["external_effect_observed"], True)
        rec = a.observe("r1")
        self.assertEqual(rec["rc"], 0)
        self.assertIs(rec["efecto_observado_en_worktree"], True)
        self.assertEqual(rec["declarado"]["ultimo_mensaje"], "ESTADO: OK")
        self.assertIn("producto.txt", rec["cambios"])

    def test_rc0_sin_efecto_no_es_succeeded_aunque_lo_declare(self):
        a = self.adapter(self.job("MODO:rc0-sin-efecto", espera_efecto=True))
        res = a.execute(self.request())
        self.assertEqual(res["state"], "unknown")
        self.assertEqual(res["reason"], "RC0_NOT_VERIFIED")
        self.assertIs(res["external_effect_observed"], False)

    def test_rc0_sin_postcondicion_con_ficha_no_medida_es_unknown(self):
        a = self.adapter(self.job("MODO:ok"))  # no declara espera_efecto: nadie verifica
        res = a.execute(self.request())
        self.assertEqual(res["state"], "unknown")
        self.assertEqual(res["reason"], "RC0_NOT_VERIFIED")

    def test_rc0_con_ficha_fiable_se_acepta_sin_postcondicion(self):
        a = self.adapter(self.job("MODO:rc0-sin-efecto"), ficha=self.ficha_medida(rc_en_error="fiable"))
        self.assertEqual(a.execute(self.request())["state"], "succeeded")

    def test_rc_distinto_de_cero_es_failed_y_registra_el_efecto_parcial(self):
        a = self.adapter(self.job("MODO:fallo"))
        res = a.execute(self.request())
        self.assertEqual(res["state"], "failed")
        self.assertIs(res["external_effect_observed"], True)
        self.assertEqual(a.observe("r1")["rc"], 3)

    def test_ejecutor_caido_deja_estado_desconocido_nunca_completado(self):
        a = self.adapter(self.job("MODO:caida", espera_efecto=True))
        res = a.execute(self.request())
        execution_result(res)
        self.assertEqual(res["state"], "unknown")
        self.assertEqual(res["reason"], "EXECUTOR_DIED")
        self.assertNotEqual(res["state"], "succeeded")

    def test_binario_ausente_no_lanza_nada_y_no_dice_succeeded(self):
        a = ce.CodexAdapter(FICHA_REAL, {"in": self.job("MODO:ok")}, binary=str(self.root / "no-hay"))
        self.assertFalse(a.preflight({"request_id": "r1", "policy_revision": "p",
                                      "capability_ids": ["exec.run"]})["ok"])
        res = a.execute(self.request())
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "BINARY_MISSING")

    def test_entrada_sin_trabajo_registrado_se_bloquea(self):
        a = self.adapter(self.job("MODO:ok"))
        res = a.execute(self.request(input_ref="otro"))
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "UNKNOWN_INPUT")
        self.assertFalse(self.argv_log.exists())

    def test_prompt_que_empieza_por_guion_se_bloquea(self):
        a = self.adapter(self.job("--version"))
        res = a.execute(self.request())
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "UNSAFE_PROMPT")
        self.assertFalse(self.argv_log.exists())

    def test_peticion_con_efecto_externo_se_bloquea(self):
        a = self.adapter(self.job("MODO:ok"))
        res = a.execute(self.request(external_effect_intent=True))
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "EXTERNAL_EFFECT")
        self.assertFalse(self.argv_log.exists())

    def test_un_mismo_request_id_no_se_ejecuta_dos_veces(self):
        a = self.adapter(self.job("MODO:ok", espera_efecto=True))
        a.execute(self.request())
        res = a.execute(self.request())
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "ALREADY_EXECUTED")
        self.assertEqual(len(self.argv_log.read_text().splitlines()), 1)


class Entradas(Base):
    def test_run_dir_dentro_del_worktree_se_bloquea(self):
        dentro = self.wt / "logs"
        dentro.mkdir()
        job = ce.CodexJob(prompt="MODO:rc0-sin-efecto", workdir=str(self.wt), run_dir=str(dentro),
                          model="modelo-x", effort="low", espera_efecto=True)
        res = self.adapter(job).execute(self.request())
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "RUN_DIR_IN_WORKTREE")
        self.assertFalse(self.argv_log.exists())

    def test_run_dir_fuera_del_worktree_no_se_bloquea(self):
        res = self.adapter(self.job("MODO:ok", espera_efecto=True)).execute(self.request())
        self.assertEqual(res["state"], "succeeded")

    def test_argumentos_que_alterarian_la_orden_se_bloquean(self):
        casos = ({"effort": "low\nsandbox_mode=\"danger-full-access\""}, {"effort": "extremo"},
                 {"model": "-x"}, {"model": ""}, {"add_dirs": ("--oops",)})
        for kw in casos:
            with self.subTest(kw=kw):
                base = {"prompt": "MODO:ok", "workdir": str(self.wt), "run_dir": str(self.run_dir),
                        "model": "modelo-x", "effort": "low"}
                base.update(kw)
                res = self.adapter(ce.CodexJob(**base)).execute(self.request())
                self.assertEqual(res["state"], "blocked")
                self.assertEqual(res["reason"], "UNSAFE_ARGUMENT")
        self.assertFalse(self.argv_log.exists())

    def test_add_dir_fuera_del_ambito_se_bloquea(self):
        for extra in (str(Path.home() / ".ssh"), "/etc", str(self.root), str(self.wt) + "/../x"):
            with self.subTest(extra=extra):
                res = self.adapter(self.job("MODO:ok", add_dirs=(extra,))).execute(self.request())
                self.assertEqual(res["state"], "blocked")
                self.assertEqual(res["reason"], "UNSAFE_ARGUMENT")
        self.assertFalse(self.argv_log.exists())

    def test_add_dir_git_common_dir_y_subdir_del_worktree_se_permiten(self):
        gd = subprocess.run(["git", "-C", str(self.wt), "rev-parse", "--path-format=absolute",
                             "--git-common-dir"], capture_output=True, text=True, check=True).stdout.strip()
        res = self.adapter(self.job("MODO:ok", add_dirs=(gd,), espera_efecto=True)).execute(self.request())
        self.assertEqual(res["state"], "succeeded")

    def test_add_dir_subdir_del_worktree_se_permite(self):
        sub = self.wt / "scripts"
        sub.mkdir(exist_ok=True)
        self.assertTrue(ce._add_dir_allowed(str(sub), self.job("MODO:ok")))

    def test_add_dir_no_resoluble_se_bloquea_fail_closed(self):
        from unittest import mock
        extra = str(Path.home() / ".ssh")
        with mock.patch.object(Path, "resolve", side_effect=RuntimeError("loop")):
            self.assertFalse(ce._add_dir_allowed(extra, self.job("MODO:ok")))

    def test_preflight_con_contexto_no_dict_no_revienta(self):
        pre = self.adapter(self.job("MODO:ok")).preflight(["no", "dict"])
        self.assertFalse(pre["ok"])


class Huella(Base):
    def test_cambios_no_incluye_lo_que_ya_estaba_sucio(self):
        (self.wt / "sucio.txt").write_text("previo\n")
        a = self.adapter(self.job("MODO:ok", espera_efecto=True))
        a.execute(self.request())
        self.assertEqual(a.observe("r1")["cambios"], ["producto.txt"])

    def test_renombrado_registra_ambas_rutas_sin_recortar(self):
        subprocess.run(["git", "-C", str(self.wt), "mv", "base.txt", "nuevo.txt"], check=True)
        _, _, files = ce._worktree_state(str(self.wt))
        self.assertEqual(sorted(files), ["base.txt", "nuevo.txt"])

    def test_fifo_o_symlink_no_bloquean_la_huella(self):
        fifo = self.root / "tuberia"
        os.mkfifo(fifo)
        (self.wt / "enlace").symlink_to(fifo)
        os.mkfifo(self.wt / "fifo-dentro")
        import threading
        out = {}
        t = threading.Thread(target=lambda: out.update(r=ce._worktree_state(str(self.wt))), daemon=True)
        t.start()
        t.join(10)
        self.assertFalse(t.is_alive(), "la huella se quedó bloqueada leyendo un FIFO")
        self.assertIn("enlace", out["r"][2])

    def test_cambiar_el_destino_de_un_symlink_es_un_efecto(self):
        (self.wt / "enlace").symlink_to("a")
        antes = ce._worktree_state(str(self.wt))
        (self.wt / "enlace").unlink()
        (self.wt / "enlace").symlink_to("b")
        self.assertNotEqual(antes[1], ce._worktree_state(str(self.wt))[1])


class Plazo(Base):
    def test_plazo_vencido_es_ambiguo_y_cancel_retira_el_grupo_de_procesos(self):
        a = self.adapter(self.job("MODO:cuelga", espera_efecto=True), grace_s=0.5)
        t0 = time.monotonic()
        with self.assertRaises(ProtocolError) as cm:
            _execute_with_deadline(a, self.request(deadline_ms=1500))
        self.assertEqual(cm.exception.code, "AMBIGUOUS_EXECUTION")
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline and any(vivo(p) for p in map(int, self.pids.read_text().split())):
            time.sleep(.1)
        hijo, nieto = map(int, self.pids.read_text().split())
        self.assertFalse(vivo(hijo), "el hijo debe estar muerto")
        self.assertFalse(vivo(nieto), "el nieto del mismo grupo debe estar muerto")
        self.assertLess(time.monotonic() - t0, 15)

    def test_quien_ignora_sigterm_muere_por_sigkill_tras_la_gracia(self):
        a = self.adapter(self.job("MODO:ignora-term"), grace_s=0.5)
        with self.assertRaises(ProtocolError):
            _execute_with_deadline(a, self.request(deadline_ms=1500))
        pid = int(self.pids.read_text())
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline and vivo(pid):
            time.sleep(.1)
        self.assertFalse(vivo(pid))

    def test_cancel_de_un_request_desconocido_no_mata_nada(self):
        a = self.adapter(self.job("MODO:ok"))
        self.assertEqual(a.cancel("nadie")["state"], "unknown")

    def test_cancel_antes_de_lanzar_impide_el_lanzamiento(self):
        # carrera: el plazo vence antes de que execute registre el proceso
        a = self.adapter(self.job("MODO:ok", espera_efecto=True))
        a.cancel("r1")
        res = a.execute(self.request())
        self.assertEqual(res["state"], "blocked")
        self.assertEqual(res["reason"], "CANCELLED")
        self.assertFalse(self.argv_log.exists(), "no debe lanzarse Codex tras cancel")

    def test_wait_espera_al_recibo_tras_cancelar(self):
        a = self.adapter(self.job("MODO:cuelga"), grace_s=0.5)
        with self.assertRaises(ProtocolError):
            _execute_with_deadline(a, self.request(deadline_ms=1500))
        a.cancel("r1")
        self.assertTrue(a.wait("r1", 30))
        rec = a.observe("r1")
        self.assertIsNotNone(rec, "el recibo parcial debe existir tras cancelar")
        self.assertLess(rec["rc"], 0)


class ReciboDeSupervision(Base):
    """SE-531 S2 (D3, D4): el recibo dice qué se cortó, qué quedó y qué no se vigiló."""

    def cortar(self, prompt, grace_s, ficha=FICHA_REAL):
        a = self.adapter(self.job(prompt), ficha=ficha, grace_s=grace_s)
        with self.assertRaises(ProtocolError):
            _execute_with_deadline(a, self.request(deadline_ms=1500))
        self.assertTrue(a.wait("r1", 30))
        return a.observe("r1")

    def terminar(self, prompt, ficha=FICHA_REAL):
        a = self.adapter(self.job(prompt), ficha=ficha)
        a.execute(self.request())
        return a.observe("r1")

    def test_sin_corte_no_registra_corte_y_el_bucle_no_se_vigila(self):
        rec = self.terminar("MODO:ok")
        self.assertIsNone(rec["corte"])
        self.assertEqual(rec["bucle"], "no vigilado")

    def test_no_dice_vigilado_aunque_la_ficha_emita_eventos(self):
        rec = self.terminar("MODO:ok", ficha=self.ficha_medida(flujo_llamadas="json"))
        self.assertEqual(rec["bucle"], "no vigilado")

    def test_corte_que_acaba_con_sigterm(self):
        rec = self.cortar("MODO:cuelga", grace_s=5)
        self.assertEqual(rec["corte"], {"motivo": "cancelacion", "senal_final": "SIGTERM"})

    def test_corte_que_necesita_sigkill_tras_la_gracia_configurada(self):
        t0 = time.monotonic()
        rec = self.cortar("MODO:ignora-term", grace_s=1.0)
        self.assertEqual(rec["corte"]["senal_final"], "SIGKILL")
        # plazo 1,5 s + gracia 1 s; tolerancia declarada: hasta 5 s por encima
        self.assertGreaterEqual(time.monotonic() - t0, 2.5)
        self.assertLess(time.monotonic() - t0, 7.5)

    def test_la_gracia_es_del_grupo_no_solo_del_lider(self):
        rec = self.cortar("MODO:nieto-cierra", grace_s=5)
        self.assertTrue(Path(str(self.pids) + ".cerrado").exists(), "el nieto no tuvo su plazo de gracia")
        self.assertEqual(rec["corte"]["senal_final"], "SIGTERM")

    def test_limpieza_no_medida_nunca_declara_limpio(self):
        rec = self.terminar("MODO:ok")
        self.assertEqual(rec["descendientes"], "sin garantia")

    def test_grupo_de_procesos_se_verifica_vacio(self):
        rec = self.terminar("MODO:ok", ficha=self.ficha_medida(limpieza="grupo_de_procesos"))
        self.assertEqual(rec["descendientes"], "grupo sin procesos")

    def test_grupo_de_procesos_con_un_nieto_vivo_no_declara_limpio(self):
        rec = self.terminar("MODO:nieto-queda", ficha=self.ficha_medida(limpieza="grupo_de_procesos"))
        self.assertTrue(vivo(int(self.pids.read_text())))
        self.assertEqual(rec["descendientes"], "quedan procesos en el grupo")

    def test_nieto_separado_del_grupo_escapa_y_el_recibo_no_lo_declara_limpio(self):
        rec = self.terminar("MODO:nieto-separado")
        self.assertTrue(vivo(int(self.pids.read_text())), "D4: escapa al grupo")
        self.assertEqual(rec["descendientes"], "sin garantia")


class Equivalencia(Base):
    """Mismo encargo por el camino antiguo (argv de lanzar-codex) y por el adaptador."""

    def argv_antiguo(self, job, binary):
        # Reproduce, orden a orden, la orden que arma el lanzador privado:
        #   codex exec -m M -c model_reasoning_effort=E --skip-git-repo-check -s workspace-write
        #     -c sandbox_workspace_write.network_access=true --add-dir L --add-dir GD -C W -o L/ultimo.md P
        gd = subprocess.run(["git", "-C", job.workdir, "rev-parse", "--path-format=absolute",
                             "--git-common-dir"], capture_output=True, text=True, check=True).stdout.strip()
        return [binary, "exec", "-m", job.model, "-c", f"model_reasoning_effort={job.effort}",
                "--skip-git-repo-check", "-s", "workspace-write",
                "-c", "sandbox_workspace_write.network_access=true",
                "--add-dir", job.run_dir, "--add-dir", gd, "-C", job.workdir,
                "-o", str(Path(job.run_dir) / "ultimo.md"), job.prompt]

    def test_argv_identico_al_del_lanzador_antiguo(self):
        gd = subprocess.run(["git", "-C", str(self.wt), "rev-parse", "--path-format=absolute",
                             "--git-common-dir"], capture_output=True, text=True, check=True).stdout.strip()
        job = self.job("MODO:ok", add_dirs=(gd,))
        self.assertEqual(ce.build_argv(str(self.codex), job), self.argv_antiguo(job, str(self.codex)))

    def test_mismo_resultado_observable_por_ambos_caminos(self):
        gd = subprocess.run(["git", "-C", str(self.wt), "rev-parse", "--path-format=absolute",
                             "--git-common-dir"], capture_output=True, text=True, check=True).stdout.strip()
        # camino antiguo
        job_a = self.job("MODO:ok", add_dirs=(gd,))
        with open(Path(self.run_dir) / "log.txt", "ab") as log:
            rc_antiguo = subprocess.run(self.argv_antiguo(job_a, str(self.codex)), stdout=log,
                                        stderr=subprocess.STDOUT, timeout=30).returncode
        antiguo = {"rc": rc_antiguo,
                   "ultimo": (Path(self.run_dir) / "ultimo.md").read_text(),
                   "log": (Path(self.run_dir) / "log.txt").read_text(),
                   "efecto": (self.wt / "producto.txt").read_text()}
        # reinicio del escenario
        (self.wt / "producto.txt").unlink()
        (Path(self.run_dir) / "ultimo.md").unlink()
        (Path(self.run_dir) / "log.txt").unlink()
        self.argv_log.unlink()
        # camino nuevo
        job_b = self.job("MODO:ok", add_dirs=(gd,), espera_efecto=True)
        res = self.adapter(job_b).execute(self.request())
        nuevo = {"rc": 0 if res["state"] == "succeeded" else 99,
                 "ultimo": (Path(self.run_dir) / "ultimo.md").read_text(),
                 "log": (Path(self.run_dir) / "log.txt").read_text(),
                 "efecto": (self.wt / "producto.txt").read_text()}
        self.assertEqual(antiguo, nuevo)

    def test_el_log_se_anade_no_se_trunca(self):
        (Path(self.run_dir) / "log.txt").write_text("previo\n")
        self.adapter(self.job("MODO:ok", espera_efecto=True)).execute(self.request())
        texto = (Path(self.run_dir) / "log.txt").read_text()
        self.assertTrue(texto.startswith("previo\n"))
        self.assertIn("fake-codex stdout", texto)


class PuntoDeLlamada(Base):
    """`codex_launch.py`: lo que llamaría lanzar-codex en lugar de `timeout … codex exec`."""

    def lanzar(self, prompt, *extra, horas="0.001"):
        pf = self.root / "prompt.md"
        pf.write_text(prompt)
        env = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}"}
        return subprocess.run(
            [sys.executable, str(CORE / "codex_launch.py"), "--worktree", str(self.wt),
             "--run-dir", str(self.run_dir), "--prompt-file", str(pf), "--model", "modelo-x",
             "--effort", "low", "--hours", horas, "--espera-efecto", *extra],
            capture_output=True, text=True, env=env, timeout=60)

    def test_ok_sale_0_y_deja_recibo_json(self):
        p = self.lanzar("MODO:ok", horas="0.01")
        self.assertEqual(p.returncode, 0, p.stderr)
        rec = json.loads((self.run_dir / "recibo.json").read_text())
        self.assertEqual(rec["resultado"]["state"], "succeeded")
        self.assertIs(rec["observado"]["efecto_observado_en_worktree"], True)
        self.assertTrue((self.run_dir / "ultimo.md").exists())

    def test_rc0_sin_efecto_no_sale_0(self):
        p = self.lanzar("MODO:rc0-sin-efecto", horas="0.01")
        self.assertEqual(p.returncode, 3, p.stderr)  # 3 = desconocido
        rec = json.loads((self.run_dir / "recibo.json").read_text())
        self.assertEqual(rec["resultado"]["state"], "unknown")

    def test_fallo_sale_1(self):
        self.assertEqual(self.lanzar("MODO:fallo", horas="0.01").returncode, 1)

    def test_plazo_vencido_sale_3_y_recibo_ambiguo(self):
        p = self.lanzar("MODO:cuelga", "--grace", "0.5", horas="0.0005")
        self.assertEqual(p.returncode, 3, p.stderr)
        rec = json.loads((self.run_dir / "recibo.json").read_text())
        self.assertEqual(rec["resultado"]["state"], "unknown")
        self.assertEqual(rec["resultado"]["reason"], "AMBIGUOUS_EXECUTION")

    def test_plazo_vencido_cli_retira_hijo_y_nieto_antes_de_salir(self):
        p = self.lanzar("MODO:cuelga", "--grace", "0.5", horas="0.0005")
        self.assertEqual(p.returncode, 3, p.stderr)
        hijo, nieto = map(int, self.pids.read_text().split())
        # sin espera: al salir el lanzador ya no debe quedar nadie
        self.assertFalse(vivo(hijo), "el hijo sigue vivo tras salir el lanzador")
        self.assertFalse(vivo(nieto), "el nieto sigue vivo tras salir el lanzador")
        rec = json.loads((self.run_dir / "recibo.json").read_text())
        self.assertIsNotNone(rec["observado"], "el recibo debe registrar lo observado")
        self.assertEqual(rec["observado"]["cambios"], [])

    def test_plazo_vencido_cli_mata_por_sigkill_a_quien_ignora_sigterm(self):
        p = self.lanzar("MODO:ignora-term", "--grace", "0.5", horas="0.0005")
        self.assertEqual(p.returncode, 3, p.stderr)
        self.assertFalse(vivo(int(self.pids.read_text())), "quien ignora SIGTERM quedó huérfano")

    def test_sin_codex_en_path_sale_4_bloqueado(self):
        pf = self.root / "prompt.md"
        pf.write_text("MODO:ok")
        env = {**os.environ, "PATH": "/nonexistent"}
        p = subprocess.run(
            [sys.executable, str(CORE / "codex_launch.py"), "--worktree", str(self.wt),
             "--run-dir", str(self.run_dir), "--prompt-file", str(pf), "--model", "m",
             "--effort", "low", "--hours", "1"], capture_output=True, text=True, env=env, timeout=30)
        self.assertEqual(p.returncode, 4)
        self.assertEqual(json.loads((self.run_dir / "recibo.json").read_text())["resultado"]["reason"],
                         "BINARY_MISSING")


if __name__ == "__main__":
    unittest.main()
