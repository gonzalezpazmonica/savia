"""Lectura rápida del ledger: mismas garantías, sin validar dos veces. No se miden segundos.

`python3 -I projects/pulse/tests/test_lectura.py`
"""
import copy
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from pulse import backup, events, schema, status, store  # noqa: E402

AT = "2026-11-14T10:00:00Z"
H = "0123456789abcdef"


def ev(tipo, **campos):
    base = {"schema_version": "1", "id": "ev-" + H, "tipo": tipo, "at": AT,
            "clase": "ninguna", "entrega": "ninguna", "nivel": "N4"}
    base.update(campos)
    return base


PETICION = {"id": "p1", "fuente": "AVISO_RUN", "nivel": "N4", "critica": False, "desde": AT, "que": "q",
            "por_que_ahora": "x", "si_no_contestas": "y", "si_aplazas": "z", "caduca": AT}
VALIDOS = {
    "evento": [
        ev("job_started", job_id="w1", intento=1, heartbeat_ttl=60, propuesta="a/b#1", modelo="m:1"),
        ev("job_beat", job_id="w1", seq=1, fase="x"),
        ev("job_finished", job_id="w1", intento=1, rc=0, resultado="ok", peticion_id="aviso-run-w1-1"),
        ev("pr_created", propuesta="a#1"), ev("pr_" + "merged", propuesta="a#1"),
        ev("aviso_respaldo", entrega="respaldo", ref="p1", texto="t", canal_so="ok"),
        ev("catalogo_deriva", agentes=["a"], huella_repo=H, huella_vista=H, motivo="ambos"),
        ev("catalogo_resuelto", huella=H),
        ev("nocturna_comprobada", resultado="rojo", dia="2026-11-14", racha=1, conclusion="failure",
           ejecucion_at=AT, motivo="sin_sesion", config=H),
        ev("nocturna_racha_cerrada", longitud=1, dia="2026-11-14", config=H),
    ],
    "latido": [{"schema_version": "1", "at": AT, "valid_until": AT, "pasada": 1, "duracion_s": 1.5,
                "fuentes_vencidas": ["f"]}],
    "presencia": [{"schema_version": "1", "at": AT, "valid_until": AT}],
    "acuse": [{"schema_version": "1", "id": "p1", "canal": "movil", "at": AT}],
    "peticiones": [{"schema_version": "1", "at": AT, "peticiones": [PETICION]}],
}
RAROS = [None, True, False, 0, 1, -1, 2, 1000, 1001, 86400, 100001, 10 ** 12, 1.0, 1.5, float("nan"), float("inf"),
         "", "x", "X" * 70, "X" * 400, "1", "N4", "ok", "job_beat", "respaldo", [], ["a"], ["A"], [1], {}, {"a": 1},
         "2026-02-29T00:00:00Z", "2024-02-29T23:59:59Z", "2026-13-01T00:00:00Z", "2026-01-01T24:00:00Z",
         "2026-01-01T00:60:00Z", "2026-01-01T00:00:60Z", "2026-01-01T00:00:61Z", "0000-01-01T00:00:00Z",
         "2026-1-1T0:0:0Z", "2026-11-14T10:00:00Z\n", "\u0662\u0660\u0662\u0666-11-14T10:00:00Z", "w1\n"]


def mutaciones(doc):
    """Cada campo (también anidado) quitado o sustituido por cada valor raro."""
    if isinstance(doc, dict):
        for k in doc:
            yield {x: y for x, y in doc.items() if x != k}
            for raro in RAROS:
                yield dict(doc, **{k: raro})
            for sub in mutaciones(doc[k]):
                yield dict(doc, **{k: sub})
    elif isinstance(doc, list):
        for i, item in enumerate(doc):
            for sub in list(mutaciones(item)) + RAROS:
                yield doc[:i] + [sub] + doc[i + 1:]
        yield doc * 201


class Equivalencia(unittest.TestCase):
    def test_el_predicado_compilado_coincide_con_validate(self):
        n = 0
        for name, docs in VALIDOS.items():
            sch = schema.load_schema(name)
            ok = schema.compile_schema(sch)
            tipos = [d["tipo"] for d in docs] if name == "evento" else []
            for doc in docs:
                self.assertEqual(schema.validate(doc, sch), [], doc)
                casos = [doc, *RAROS, *mutaciones(doc), *[dict(doc, tipo=t) for t in tipos]]
                for caso in casos:
                    n += 1
                    self.assertEqual(ok(copy.copy(caso)), not schema.validate(caso, sch), "%s: %r" % (name, caso))
        self.assertGreater(n, 5000)

    def test_formas_de_esquema_que_los_contratos_no_usan(self):
        casos = [
            {"type": "integer", "const": 1}, {"enum": [1, "a", True]}, {"const": "a"}, {"type": "string", "enum": [1, "a"]},
            {"allOf": [{"if": {"properties": {"t": {"const": "a"}}, "required": ["t"]}, "then": {"required": ["x"]}}]},
            {"allOf": [{"if": {"required": ["t"]}, "then": {"required": ["x"]}}, {"minLength": 2}]},
            {"type": "array", "minItems": 1, "maxItems": 2, "items": {"type": "number", "minimum": 0}},
        ]
        valores = RAROS + [{"t": "a"}, {"t": "a", "x": 1}, {"t": ["a"]}, [0, 1, 2]]
        for sch in casos:
            ok = schema.compile_schema(sch)
            for v in valores:
                self.assertEqual(ok(v), not schema.validate(v, sch), "%r: %r" % (sch, v))

    def test_un_esquema_no_soportado_sigue_fallando_cerrado(self):
        with self.assertRaises(schema.SchemaNoSoportado):
            schema.compile_schema({"properties": {"a": {"additionalProperties": False}}})


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = os.path.join(tmp.name, "datos")
        store.ensure_dir(self.root)
        self.path = os.path.join(self.root, events.EVENTS)
        store._VALIDADO.clear()
        events.job_start(self.root, "w1")
        for _ in range(3):
            events.job_beat(self.root, "w1", "f")
        store._VALIDADO.clear()

    def bytes_(self):
        with open(self.path, "rb") as fh:
            return fh.read()

    def pon(self, raw):
        with open(self.path, "wb") as fh:
            fh.write(raw)

    def peticiones_vacias(self):
        store.write_json_atomic(self.root, events.PETICIONES,
                                {"schema_version": "1", "at": AT, "peticiones": []}, "peticiones")

    def cuenta_validados(self):
        """Lista que recoge cada registro que pasa por un validador compilado."""
        vistos = []
        real = schema.compile_schema

        def compila(sch):
            ok = real(sch)
            return lambda rec: vistos.append(rec) or ok(rec)

        p = mock.patch.object(schema, "compile_schema", compila)
        p.start()
        self.addCleanup(p.stop)
        return vistos

    def cuenta_lecturas(self):
        leidos = []
        real = store._read_bytes_checked
        p = mock.patch.object(store, "_read_bytes_checked", lambda path, limit: leidos.append(path) or real(path, limit))
        p.start()
        self.addCleanup(p.stop)
        return lambda: sum(1 for x in leidos if x.endswith(events.EVENTS))


class UnaVez(Base):
    def test_cada_orden_lee_el_ledger_una_vez(self):
        lecturas = self.cuenta_lecturas()
        events.write_latido(self.root, 1)
        self.peticiones_vacias()
        for orden in (lambda: events.job_start(self.root, "w2"), lambda: events.job_beat(self.root, "w1", "f"),
                      lambda: events.job_finish(self.root, "w1", 0), lambda: status.collect(self.root)):
            antes = lecturas()
            orden()
            self.assertEqual(lecturas() - antes, 1)

    def test_los_pendientes_con_respaldo_no_necesitan_el_ledger(self):
        lecturas = self.cuenta_lecturas()
        self.peticiones_vacias()
        backup.pendientes(self.root, incluir_respaldo=True)
        self.assertEqual(lecturas(), 0)

    def test_en_el_mismo_proceso_solo_se_valida_lo_anadido(self):
        vistos = self.cuenta_validados()
        events.read_ledger(self.root)
        self.assertEqual(len(vistos), 4)
        events.read_ledger(self.root)
        self.assertEqual(len(vistos), 4)
        events.job_beat(self.root, "w1", "f")
        self.assertEqual(len(events.read_ledger(self.root)[1]), 5)
        self.assertEqual(len(vistos), 5)

    def test_las_lineas_validas_no_pasan_por_el_interprete(self):
        with mock.patch.object(schema, "validate", wraps=schema.validate) as v:
            self.assertEqual(len(events.read_ledger(self.root)[1]), 4)
        self.assertEqual(v.call_count, 0)


class FalloCerrado(Base):
    """Lo ya validado en memoria no sirve si el fichero cambia por delante."""

    def relee(self):
        self.assertEqual(events.read_ledger(self.root)[2], [])
        return self.bytes_()

    def igual_que_en_frio(self):
        caliente = events.read_ledger(self.root)
        store._VALIDADO.clear()
        self.assertEqual(caliente, events.read_ledger(self.root))
        return caliente

    def test_linea_reescrita_con_la_misma_longitud(self):
        raw = self.relee()
        malo = raw.replace(b'"N4"', b'"N9"', 1)
        for nuevo in (malo, malo + raw.split(b"\n")[0] + b"\n"):
            self.pon(nuevo)
            rej = events.read_ledger(self.root)[2]
            self.assertEqual([r.split(":")[0] for r in rej], ["línea 1"])
            self.igual_que_en_frio()
            self.pon(raw)
            store._VALIDADO.clear()
            self.relee()

    def test_truncado_a_media_linea_y_en_un_salto(self):
        raw = self.relee()
        self.pon(raw[:-10])
        _, recs, rej = self.igual_que_en_frio()
        self.assertEqual((len(recs), len(rej)), (3, 1))
        self.pon(raw[:raw.index(b"\n") + 1])
        self.assertEqual(len(self.igual_que_en_frio()[1]), 1)

    def test_cola_a_medias_que_luego_se_completa_o_se_pega(self):
        raw = self.relee()
        linea = raw.split(b"\n")[1]
        for resto in (linea[20:] + b"\n", linea + b"\n"):
            self.pon(raw + linea[:20])
            self.assertEqual(len(events.read_ledger(self.root)[2]), 1)
            self.pon(raw + linea[:20] + resto)
            self.igual_que_en_frio()
            store._VALIDADO.clear()

    def test_linea_corrupta_anadida_conserva_su_numero(self):
        raw = self.relee()
        self.pon(raw + b"basura\n" + json.dumps(ev("job_beat", job_id="w1", seq=0, fase="x")).encode() + b"\n")
        rej = events.read_ledger(self.root)[2]
        self.assertEqual([r.split(":")[0] for r in rej], ["línea 5", "línea 6"])
        self.igual_que_en_frio()

    def test_un_fichero_que_pasa_a_inseguro_no_sirve_de_memoria(self):
        self.relee()
        os.chmod(self.path, 0o666)
        estado, recs, _ = events.read_ledger(self.root)
        self.assertEqual((estado, recs), (store.FALLIDA, []))


if __name__ == "__main__":
    unittest.main()
