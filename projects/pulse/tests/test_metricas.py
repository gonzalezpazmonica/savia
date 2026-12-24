"""SE-518 S5 (parte): métricas de ejecuciones desde el ledger (AC-26) y lo que exporta (AC-27).

Todo el ledger es inventado y va a un directorio temporal; nunca se toca el real.
"""
import ast
import glob
import json
import os
import re
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.dirname(HERE)
sys.path.insert(0, RAIZ)

from pulse import events, status, store  # noqa: E402

PREFIJO = "Ejecuciones desde que hay registro: "


def ev(n, tipo, minuto, job_id, intento=1, rc=None):
    e = {"schema_version": "1", "id": "ev-%016x" % n, "tipo": tipo, "at": "2026-11-14T%02d:%02d:00Z" % divmod(minuto, 60),
         "clase": "ninguna", "entrega": "ninguna", "nivel": "N4", "job_id": job_id}
    if tipo == "job_started":
        e["intento"] = intento
    elif tipo == "job_finished":
        resultado = "ok" if rc == 0 else ("interrumpido" if rc == 143 else "fallo")
        e.update(intento=intento, rc=rc, resultado=resultado, peticion_id="aviso-run-%s-%d" % (job_id, intento),
                 clase={"ok": "ninguna", "interrumpido": "entorno", "fallo": "logica"}[resultado])
    else:
        e.update(seq=1, fase="x")
    return e


# a: bien en 10 min · b: falla en 20 min y se relanza bien en 30 · c: interrumpido a los 4 · d: sigue en marcha
CONOCIDO = [
    ev(1, "job_started", 0, "a"), ev(2, "job_finished", 10, "a", rc=0),
    ev(3, "job_started", 0, "b"), ev(4, "job_finished", 20, "b", rc=1),
    ev(5, "job_started", 30, "b", intento=2), ev(6, "job_finished", 60, "b", intento=2, rc=0),
    ev(7, "job_started", 0, "c"), ev(8, "job_finished", 4, "c", rc=143),
    ev(9, "job_started", 0, "d"), ev(10, "job_beat", 1, "d"),
]
ESPERADO = {"estado": "ok", "terminadas": 4, "bien": 2, "fallidas": 1, "interrumpidas": 1,
            "relanzamientos": 1, "duracion_mediana_s": 900, "duracion_total_s": 3840}


def puertas_traseras(arbol):
    """Usos que saltan la lista de importaciones: órdenes por `os` e `__import__`."""
    orden = re.compile(r"system|popen|exec\w+|spawn\w+|posix_spawn\w*")
    hallados = []
    for nodo in ast.walk(arbol):
        if isinstance(nodo, ast.Attribute) and isinstance(nodo.value, ast.Name) and nodo.value.id == "os":
            if orden.fullmatch(nodo.attr):
                hallados.append("os." + nodo.attr)
        elif isinstance(nodo, ast.ImportFrom) and nodo.module == "os":
            hallados += ["os." + a.name for a in nodo.names if a.name == "*" or orden.fullmatch(a.name)]
        elif isinstance(nodo, ast.Name) and nodo.id == "__import__":
            hallados.append("__import__")
    return hallados


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = os.path.join(tmp.name, "datos")
        os.mkdir(self.root, 0o700)

    def ledger(self, eventos, cola=""):
        path = os.path.join(self.root, events.EVENTS)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write("".join(json.dumps(e) + "\n" for e in eventos) + cola)
        return path

    def mirar(self):
        d = status.collect(self.root, env={})
        texto = status.render(d)
        lineas = [x for x in texto.split("\n") if x.startswith(("Ejecuciones", "Duración"))]
        return d["metricas"], lineas, texto


class Cifras(Base):
    def test_ledger_conocido_da_las_cifras_esperadas(self):
        self.ledger(CONOCIDO)
        m, lineas, _ = self.mirar()
        self.assertEqual(m, ESPERADO)
        self.assertEqual(lineas, [
            PREFIJO + "4 terminadas (2 bien, 1 con fallo, 1 interrumpida); 1 relanzamiento.",
            "Duración de las terminadas: la del medio, 15 minutos; entre todas, 1 h 4 min."])

    def test_dos_calculos_iguales_desde_cero(self):
        self.ledger(CONOCIDO)
        uno = self.mirar()
        store._VALIDADO.clear()
        dos = self.mirar()
        self.assertEqual((uno[0], uno[1]), (dos[0], dos[1]))

    def test_no_depende_del_momento_en_que_se_mira(self):
        self.ledger(CONOCIDO)
        despues = status.collect(self.root, ahora=store.parse_ts("2030-01-01T00:00:00Z"), env={})
        self.assertEqual(despues["metricas"], ESPERADO)

    def test_empezado_y_sin_terminar_no_cuenta(self):
        self.ledger([ev(1, "job_started", 0, "d"), ev(2, "job_beat", 1, "d")])
        m, lineas, _ = self.mirar()
        self.assertEqual((m["terminadas"], m["fallidas"], m["duracion_mediana_s"], m["duracion_total_s"]),
                         (None, None, None, None))
        self.assertEqual(m["relanzamientos"], 0)  # hay inicios: cero relanzamientos es un dato medido
        self.assertEqual(lineas, [PREFIJO + "terminadas, sin datos; 0 relanzamientos.",
                                  "Duración de las terminadas: sin datos."])

    def test_relanzamiento_sin_terminar_cuenta_como_relanzamiento_no_como_terminada(self):
        self.ledger(CONOCIDO + [ev(11, "job_started", 70, "a", intento=2)])
        m, _, _ = self.mirar()
        self.assertEqual((m["relanzamientos"], m["terminadas"]), (2, 4))

    def test_lineas_repetidas_no_inflan_las_cifras(self):
        self.ledger(CONOCIDO + CONOCIDO[:2])
        m, _, _ = self.mirar()
        self.assertEqual(m, ESPERADO)

    def test_fin_sin_inicio_cuenta_pero_no_inventa_duracion(self):
        self.ledger([ev(1, "job_finished", 10, "a", rc=0)])
        m, lineas, _ = self.mirar()
        self.assertEqual((m["terminadas"], m["relanzamientos"], m["duracion_total_s"]), (1, None, None))
        self.assertIn("relanzamientos, sin datos.", lineas[0])

    def test_con_dos_fines_del_mismo_intento_manda_el_primero(self):
        self.ledger([ev(1, "job_started", 0, "a"), ev(2, "job_finished", 10, "a", rc=0),
                     ev(3, "job_finished", 50, "a", rc=1)])
        m, _, _ = self.mirar()
        self.assertEqual((m["terminadas"], m["bien"], m["fallidas"], m["duracion_total_s"]), (1, 1, 0, 600))

    def test_con_dos_inicios_del_mismo_intento_manda_el_primero(self):
        self.ledger([ev(1, "job_started", 0, "a"), ev(2, "job_started", 5, "a"),
                     ev(3, "job_finished", 10, "a", rc=0)])
        m, _, _ = self.mirar()
        self.assertEqual((m["relanzamientos"], m["duracion_total_s"]), (0, 600))

    def test_fin_anterior_al_inicio_no_da_duracion(self):
        self.ledger([ev(1, "job_started", 30, "a"), ev(2, "job_finished", 10, "a", rc=0)])
        m, _, _ = self.mirar()
        self.assertEqual((m["terminadas"], m["duracion_mediana_s"], m["duracion_total_s"]), (1, None, None))

    def test_con_lo_que_escribe_el_lanzador_de_verdad(self):
        events.job_start(self.root, "w1")
        events.job_finish(self.root, "w1", 3)
        events.job_start(self.root, "w1", intento=2)
        events.job_finish(self.root, "w1", 0)
        m, _, _ = self.mirar()
        self.assertEqual((m["terminadas"], m["bien"], m["fallidas"], m["relanzamientos"]), (2, 1, 1, 1))


class SinDatos(Base):
    def comprobar_sin_datos(self):
        m, lineas, _ = self.mirar()
        self.assertEqual(m, {"estado": "sin_datos"})
        self.assertEqual(lineas, ["Ejecuciones: sin datos (no consta ningún trabajo lanzado ni terminado)."])

    def test_sin_ledger(self):
        self.comprobar_sin_datos()

    def test_ledger_vacio(self):
        self.ledger([])
        self.comprobar_sin_datos()

    def test_ledger_sin_eventos_de_trabajo(self):
        events.pr_event(self.root, "pr_created", "7")
        self.comprobar_sin_datos()


class Ilegible(Base):
    def comprobar_cerrado(self, motivo):
        m, lineas, _ = self.mirar()
        self.assertEqual(m["estado"], "ilegible")
        self.assertLessEqual(set(m), {"estado", "lineas"})  # ninguna cifra de ejecuciones
        self.assertEqual(len(lineas), 1)
        self.assertIn("no las calculo", lineas[0])
        self.assertIn(motivo, lineas[0])
        self.assertNotRegex(lineas[0], r"\b0\b")

    def test_una_linea_ilegible(self):
        self.ledger(CONOCIDO, cola="{roto\n")
        self.comprobar_cerrado("líneas ilegibles")

    def test_ultima_escritura_a_medias(self):
        self.ledger(CONOCIDO, cola='{"schema_version": "1", "id": ')
        self.comprobar_cerrado("líneas ilegibles")

    def test_fichero_inseguro(self):
        os.chmod(self.ledger(CONOCIDO), 0o666)
        self.comprobar_cerrado("no se puede leer")


class SinDatosAjenos(Base):
    """AC-27: ni personas, ni organizaciones, ni rutas de la instalación."""

    def test_las_metricas_solo_llevan_cifras(self):
        eventos = [dict(ev(1, "job_started", 0, "trabajo-de-Persona"), propuesta="acme-org/repo#3",
                        modelo="/home/persona/modelo"),
                   dict(ev(2, "job_finished", 5, "trabajo-de-Persona", rc=1), nivel="N2")]
        self.ledger(eventos)
        m, lineas, _ = self.mirar()
        self.assertEqual(m["terminadas"], 1)
        self.assertTrue(all(k == "estado" or v is None or type(v) is int for k, v in m.items()), m)
        for salida in (json.dumps(m), "\n".join(lineas)):
            for ajeno in ("Persona", "acme-org", "/home/", "modelo"):
                self.assertNotIn(ajeno, salida)

    def test_status_no_exporta_una_ruta_escrita_en_la_fase(self):
        events.job_start(self.root, "w1")
        events.job_beat(self.root, "w1", "leyendo /home/persona/acme/x y file:/srv/y")
        d = status.collect(self.root, env={})
        for salida in (status.render(d), json.dumps(d)):
            for ajeno in ("/home", "persona", "acme", "/srv"):
                self.assertNotIn(ajeno, salida)
        self.assertEqual(d["trabajos"][0]["fase"], "leyendo (ruta oculta)")

    def test_ruta_tras_dos_puntos(self):
        self.assertEqual(self.fase_exportada("y file:/srv/y"), "y file:(ruta oculta)")

    def fase_exportada(self, fase):
        events.job_start(self.root, "w1")
        events.job_beat(self.root, "w1", fase)
        d = status.collect(self.root, env={})
        self.assertIn("(fase: %s)" % d["trabajos"][0]["fase"], status.render(d))
        return d["trabajos"][0]["fase"]

    def test_ruta_pegada_a_una_opcion(self):
        self.assertEqual(self.fase_exportada("cc -I/home/ana/include"), "cc (ruta oculta)")

    def test_ruta_pegada_a_una_opcion_fuera_de_las_cuentas(self):
        self.assertEqual(self.fase_exportada("cc -L/srv/acme/lib"), "cc (ruta oculta)")

    def test_ruta_de_cuentas_pegada_a_un_nombre(self):
        for raiz in ("home", "Users", "root"):
            with self.subTest(raiz):
                self.setUp()
                self.assertEqual(self.fase_exportada("x_/%s/ana" % raiz), "x_(ruta oculta)")

    def test_ruta_con_espacios_no_deja_el_resto(self):
        self.assertEqual(self.fase_exportada("cd /Users/Ana Lopez/acme"), "cd (ruta oculta)")

    def test_una_fase_con_nombres_relativos_se_conserva(self):
        events.job_start(self.root, "w1")
        events.job_beat(self.root, "w1", "pruebas de tests/unit")
        self.assertEqual(status.collect(self.root, env={})["trabajos"][0]["fase"], "pruebas de tests/unit")

    def test_la_prueba_estatica_ve_ordenes_del_sistema_e_importaciones_dinamicas(self):
        for trampa in ("import os\nos.system('x')", "import os\nos.popen('x')", "from os import system",
                       "import os\nos.execvp('x', [])", "import os\nos.posix_spawn('x', [], {})",
                       "__import__('socket')"):
            with self.subTest(trampa):
                self.assertTrue(puertas_traseras(ast.parse(trampa)))
        self.assertFalse(puertas_traseras(ast.parse("import os\nos.path.join('a', 'b')\nos.stat('a')")))

    def test_prueba_estatica_sin_destino_de_red(self):
        red = {"socket", "socketserver", "ssl", "http", "urllib", "ftplib", "smtplib", "xmlrpc", "asyncio",
               "requests", "httpx", "aiohttp", "websockets", "telnetlib", "poplib", "imaplib", "webbrowser"}
        lanzan_procesos = {"cli.py", "backup.py", "catalogo.py", "nocturna.py"}  # nocturna: solo `gh run list`
        ficheros = glob.glob(os.path.join(RAIZ, "pulse", "*.py"))
        self.assertIn("metricas.py", {os.path.basename(f) for f in ficheros})
        with open(os.path.join(RAIZ, "bin", "pulse"), encoding="utf-8") as fh:
            self.assertNotRegex(fh.read(), r"\b(curl|wget|nc|ssh)\b|/dev/(tcp|udp)")
        for path in ficheros:
            with open(path, encoding="utf-8") as fh:
                texto = fh.read()
            modulos = set()
            for nodo in ast.walk(ast.parse(texto)):
                if isinstance(nodo, ast.Import):
                    modulos.update(a.name.split(".")[0] for a in nodo.names)
                elif isinstance(nodo, ast.ImportFrom) and not nodo.level:
                    modulos.add(nodo.module.split(".")[0])
            self.assertFalse(modulos & red, "%s importa red: %s" % (path, modulos & red))
            self.assertFalse(modulos & {"importlib", "ctypes"}, path)
            self.assertEqual(puertas_traseras(ast.parse(texto)), [], path)
            if os.path.basename(path) not in lanzan_procesos:
                self.assertNotIn("subprocess", modulos, path)


if __name__ == "__main__":
    unittest.main()
