"""Casos de test-savia-shield-corte-ner.bats. Uso: shield_corte_ner_cases.py <caso>.

Credenciales y nombres sintéticos, compuestos en tiempo de ejecución.
"""
import base64
import contextlib
import importlib.util
import io
import json
import sys
import time
import types
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
AWS = "AK" + "IA" + "0" * 16
NAME = "Zyxal " + "Quorvane"
SRV = "Ser" + "ver="
PWD = "Pass" + "word="
JDBC = "jd" + "bc:"


def load(filename):
    spec = importlib.util.spec_from_file_location(filename.replace("-", "_")[:-3],
                                                  SCRIPTS / filename)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class Hit:
    def __init__(self, start, end, entity_type="PERSON", score=0.99):
        self.start, self.end = start, end
        self.entity_type, self.score = entity_type, score


class NameNER:
    """Detecta NAME y recuerda el trozo más largo que se le ha pasado."""

    def __init__(self, fail=(), delay=0.0):
        self.fail, self.delay, self.longest = fail, delay, 0

    def analyze(self, text, language, score_threshold):
        self.longest = max(self.longest, len(text))
        if language in self.fail:
            raise RuntimeError("synthetic failure")
        time.sleep(self.delay)
        out, at = [], text.find(NAME)
        while at >= 0:
            out.append(Hit(at, at + len(NAME)))
            at = text.find(NAME, at + 1)
        return out


def gate(daemon, content):
    return daemon.gate({"tool_input": {"file_path": "docs/nota.md", "content": content}})


def types_of(result):
    return {e["type"] for e in result["entities"]}


# ── gate / scan ──────────────────────────────────────────────────────────────

def gate_tail_credential():
    result = gate(load("savia-shield-daemon.py"), "x" * 20000 + AWS)
    assert result["verdict"] == "BLOCK", result


def gate_tail_entity():
    daemon = load("savia-shield-daemon.py")
    daemon.ner = NameNER()
    result = gate(daemon, "palabra " * 4000 + NAME + " firma.")
    assert result["verdict"] == "BLOCK", result


def gate_boundary_entity():
    daemon = load("savia-shield-daemon.py")
    filler = "palabra " * 6000
    for offset in (20000 - 6, 20000, 20000 - len(NAME), 39000 - 6):
        daemon.ner = NameNER()
        content = filler[:offset - 1] + " " + NAME + " " + filler[:30000]
        assert content.index(NAME) == offset
        result = gate(daemon, content)
        assert result["verdict"] == "BLOCK", (offset, result)
        assert daemon.ner.longest <= 20000, daemon.ner.longest


def _blob(text):
    return base64.b64encode(text.encode()).decode()


def b64_after_twentieth():
    daemon = load("savia-shield-daemon.py")
    harmless = " ".join(_blob(f"texto inocuo numero {i:03d} " * 2) for i in range(25))
    result = daemon.scan(harmless + " " + _blob("relleno relleno relleno " + AWS))
    assert result["verdict"] == "PII_DETECTED", result


def b64_across_slice():
    daemon = load("savia-shield-daemon.py")
    # La credencial ocupa los caracteres base64 188..216 del bloque.
    result = daemon.scan(_blob("." * 141 + AWS + "." * 40))
    assert result["verdict"] == "PII_DETECTED", result


def redos_one_megabyte():
    daemon = load("savia-shield-daemon.py")
    mb = 1024 * 1024
    for unit in (SRV, PWD, "-----BEG" + "IN ", "sk-", "10.", "A" * 41 + " "):
        content = (unit * (mb // len(unit) + 1))[:mb]
        start = time.time()
        gate(daemon, content)
        elapsed = time.time() - start
        print(f"{unit[:12]!r}: {elapsed:.2f}s")
        assert elapsed < 8, (unit, elapsed)


def measure_one_megabyte():
    """Medición manual: gate() con 1 MB de texto corriente u hostil, NER simulado."""
    daemon = load("savia-shield-daemon.py")
    mb = 1024 * 1024
    units = ["El equipo revisa el plan de la semana y anota lo pendiente.\n",
             SRV, PWD, "-----BEG" + "IN ", "sk-", "10.", "A" * 41 + " ", "QUJD" * 20 + " "]
    for ner in (None, NameNER()):
        daemon.ner = ner
        for unit in units:
            content = (unit * (mb // len(unit) + 1))[:mb]
            start = time.time()
            verdict = gate(daemon, content)["verdict"]
            print(f"ner={'simulado' if ner else 'no'} {unit[:14]!r}: "
                  f"{time.time() - start:.2f}s {verdict}")


def connection_and_key_still_block():
    daemon = load("savia-shield-daemon.py")
    server, pwd = SRV + "db;", PWD + "abc"
    pad = "x" * 30000 + "\n"
    for content, kind in (
        (pad + server + pwd, "connection_string"),
        (pad + "-----BEG" + "IN RSA PRIV" + "ATE KEY-----", "private_key"),
        (pad + JDBC + "postgresql://db", "connection_string"),
    ):
        result = gate(daemon, content)
        assert result["verdict"] == "BLOCK" and kind in types_of(result), (kind, result)
    # Orden inverso: solo lo cubre el cruce con un fichero ya existente.
    target = Path(daemon.PROJ) / "docs" / "cfg.md"
    target.write_text(pwd + ";", encoding="utf-8")
    result = daemon.gate({"tool_input": {"file_path": "docs/cfg.md",
                                         "content": server + "x" * 20}})
    assert result["verdict"] == "BLOCK" and "split_write" in types_of(result), result
    # En líneas distintas no casa, igual que antes.
    assert gate(daemon, server + "\n" + pwd)["verdict"] == "ALLOW"


def budget_returns_existing_block():
    daemon = load("savia-shield-daemon.py")
    daemon.NER_BUDGET_S = 0.2
    daemon.ner = NameNER(delay=0.15)
    start = time.time()
    result = gate(daemon, NAME + " firma. " + "palabra " * 100000)
    assert result["verdict"] == "BLOCK" and time.time() - start < 3, result
    # Sin ningún BLOCK no hay atajo: se llega hasta el final.
    daemon.ner = NameNER(delay=0.02)
    result = gate(daemon, "palabra " * 20000 + NAME + " firma.")
    assert result["verdict"] == "BLOCK", result


def edge_empty_and_tiny():
    daemon = load("savia-shield-daemon.py")
    for content in ("", "x" * 9):
        result = gate(daemon, content)
        assert result["reason"] == "trivial_content", result


def edge_chunk_limit():
    daemon = load("savia-shield-daemon.py")
    size = daemon.NER_CHUNK
    assert [off for off, _ in daemon._ner_windows("x" * size)] == [0]
    windows = list(daemon._ner_windows("x" * (size + 1)))
    assert [off for off, _ in windows] == [0, size - daemon.NER_OVERLAP]
    daemon.ner = NameNER()
    result = gate(daemon, "y" * (size + 1 - len(NAME) - 1) + " " + NAME)
    assert result["verdict"] == "BLOCK", result


# ── daemon NER ───────────────────────────────────────────────────────────────

def _ner_scan(fail, text):
    daemon = load("shield-ner-daemon.py")
    daemon.analyzer = NameNER(fail=fail)
    return daemon.scan_text(text)


def ner_both_fail():
    result = _ner_scan(("es", "en"), NAME)
    assert result["verdict"] == "UNKNOWN" and result["errors"] == ["es", "en"], result


def ner_one_fails():
    for lang in ("es", "en"):
        result = _ner_scan((lang,), "texto sin nada que detectar")
        assert result["verdict"] == "UNKNOWN" and result["errors"] == [lang], result


def ner_one_fails_with_pii():
    result = _ner_scan(("en",), NAME)
    assert result["verdict"] == "PII_DETECTED" and result["errors"] == ["en"], result


def ner_clean():
    result = _ner_scan((), "texto sin nada que detectar")
    assert result["verdict"] == "CLEAN" and "errors" not in result, result


def ner_loads_english():
    seen = {}
    pa = types.ModuleType("presidio_analyzer")
    nlp = types.ModuleType("presidio_analyzer.nlp_engine")
    spacy = types.ModuleType("spacy")
    spacy.util = types.SimpleNamespace(is_package=lambda name: True)

    class Engine:
        def __init__(self, models):
            seen["langs"] = [m["lang_code"] for m in models]

    class Analyzer:
        def __init__(self, nlp_engine, supported_languages):
            self.registry = types.SimpleNamespace(recognizers=[])

    nlp.SpacyNlpEngine = Engine
    pa.AnalyzerEngine, pa.PatternRecognizer = Analyzer, object
    sys.modules.update({"presidio_analyzer": pa, "presidio_analyzer.nlp_engine": nlp,
                        "spacy": spacy})
    load("shield-ner-daemon.py").init_presidio()
    assert seen["langs"] == ["es", "en"], seen
    spacy.util.is_package = lambda name: False
    load("shield-ner-daemon.py").init_presidio()
    assert seen["langs"] == ["es"], seen


# ── daemon unificado: NER fallido o incompleto ───────────────────────────────

def _main_daemon(ner):
    daemon = load("savia-shield-daemon.py")
    daemon.ner = ner
    return daemon


def main_scan_ner_fails():
    for fail in (("es", "en"), ("es",), ("en",)):
        result = _main_daemon(NameNER(fail=fail)).scan("texto sin nada que detectar")
        assert result["verdict"] == "UNKNOWN", (fail, result)
        assert result["errors"] == list(fail) and result["ner_complete"] is False, result
    result = _main_daemon(NameNER(fail=("en",))).scan(NAME + " firma el acta")
    assert result["verdict"] == "PII_DETECTED" and result["errors"] == ["en"], result


def main_gate_ner_fails():
    for fail in (("es", "en"), ("es",), ("en",)):
        result = gate(_main_daemon(NameNER(fail=fail)), NAME + " firma el acta")
        assert result["verdict"] == "BLOCK", (fail, result)
        assert "NER_INCOMPLETE" in types_of(result), (fail, result)


def main_ner_error_hides_text():
    class Leaky:
        def analyze(self, text, language, score_threshold):
            raise RuntimeError(text)

    err = io.StringIO()
    with contextlib.redirect_stderr(err):
        _main_daemon(Leaky()).scan(NAME + " firma el acta")
    assert "RuntimeError" in err.getvalue() and NAME not in err.getvalue(), err.getvalue()


def main_mask_ner_incomplete():
    clean = "texto sin nada que detectar"
    for fail in (("es", "en"), ("es",), ("en",)):
        result = _main_daemon(NameNER(fail=fail)).mask(NAME + " firma el acta")
        assert result["safe"] is False and result["verified"] is False, (fail, result)
        result = _main_daemon(NameNER(fail=fail)).mask(clean)
        assert result["safe"] is False and result["verified"] is False, (fail, result)
    with contextlib.redirect_stderr(io.StringIO()):
        result = _missing_model_daemon().mask(clean)
    assert result["safe"] is False and result["verified"] is False, result
    # Control: con el análisis completo, un texto limpio sigue siendo seguro.
    result = _main_daemon(NameNER()).mask(clean)
    assert result["safe"] is True and result["verified"] is True, result


def crosswrite_past_ten_thousand():
    daemon = load("savia-shield-daemon.py")
    target = Path(daemon.PROJ) / "docs" / "cfg.md"
    target.write_text("x" * 30000 + "\n" + PWD + "abc;", encoding="utf-8")
    result = daemon.gate({"tool_input": {"file_path": "docs/cfg.md",
                                         "content": SRV + "db;" + "x" * 20}})
    assert result["verdict"] == "BLOCK" and "split_write" in types_of(result), result


def _missing_model_daemon():
    """Daemon tras un init() real con Presidio presente y sin el modelo inglés."""
    pa = types.ModuleType("presidio_analyzer")
    nlp = types.ModuleType("presidio_analyzer.nlp_engine")
    spacy = types.ModuleType("spacy")

    def absent(name):
        raise OSError("synthetic: model not installed")

    spacy.load = absent

    class Analyzer(NameNER):
        def __init__(self, nlp_engine, supported_languages):
            super().__init__()
            self.languages = supported_languages
            self.registry = types.SimpleNamespace(recognizers=[],
                                                  add_recognizer=lambda r: None)

        def analyze(self, text, language, score_threshold):
            assert language in self.languages, language
            return super().analyze(text, language, score_threshold)

    nlp.SpacyNlpEngine = lambda models: None
    pa.AnalyzerEngine, pa.PatternRecognizer = Analyzer, lambda **kw: None
    sys.modules.update({"presidio_analyzer": pa, "presidio_analyzer.nlp_engine": nlp,
                        "spacy": spacy})
    daemon = load("savia-shield-daemon.py")
    with contextlib.redirect_stderr(io.StringIO()):
        daemon.init()
    return daemon


def main_gate_model_missing():
    daemon = _missing_model_daemon()
    result = gate(daemon, "texto sin nada que detectar")
    assert result["verdict"] == "BLOCK", result
    assert types_of(result) == {"NER_MODEL_MISSING"}, result
    assert result["missing_models"] == ["en_core_web_md"], result
    # Un hallazgo real en español se entrega junto a la marca.
    result = gate(daemon, NAME + " firma el acta")
    assert types_of(result) == {"NER_MODEL_MISSING", "PERSON"}, result
    # Control: con el análisis completo no hay marca ni campo.
    result = gate(_main_daemon(NameNER()), "texto sin nada que detectar")
    assert result["verdict"] == "ALLOW" and "missing_models" not in result, result


# ── modelo inglés sobre texto español ────────────────────────────────────────
# Entidades grabadas de Presidio 2.2.366 + es/en_core_web_md sobre frases sin
# nombres: el modelo inglés las toma por personas u organizaciones.

SPANISH_NOISE = {
    "la tarea queda pendiente para otro momento": [("PERSON", "otro momento")],
    "el equipo revisa el plan de la semana y anota lo pendiente": [
        ("ORGANIZATION", "el equipo"), ("PERSON", "y anota lo pendiente")],
    "se añade una nota con el motivo del retraso": [("PERSON", "se añade una nota")],
    "conviene partir los ficheros grandes en trozos más pequeños": [
        ("ORGANIZATION", "conviene partir los ficheros grandes en trozos más pequeños")],
    "queda por decidir quién escribe la documentación": [
        ("ORGANIZATION", "por"), ("LOCATION", "documentación")],
    "- se añade una nota\n- y anota lo pendiente": [("PERSON", "y anota lo pendiente")],
}
OTHER = "Brelin " + "Vastorne"


class RecordedNER:
    """Devuelve, por idioma, las entidades grabadas que aparezcan en el texto."""

    def __init__(self, es=(), en=()):
        self.found = {"es": list(es), "en": list(en)}

    def analyze(self, text, language, score_threshold):
        return [Hit(text.find(part), text.find(part) + len(part), kind, 0.85)
                for kind, part in self.found[language] if part in text]


def _paths(daemon):
    return ("docs/n.md", "README.md", str(Path(daemon.PROJ) / "docs" / "n.md"))


def _verdict(daemon, content, path="README.md"):
    return daemon.gate({"tool_input": {"file_path": path, "content": content}})


def lang_spanish_noise_passes():
    for sentence, found in SPANISH_NOISE.items():
        daemon = _main_daemon(RecordedNER(en=found))
        for path in _paths(daemon):
            result = _verdict(daemon, sentence, path)
            assert result["verdict"] == "ALLOW", (path, sentence, result)
            # No se oculta: queda como aviso.
            assert {e["action"] for e in result["entities"]} == {"WARN"}, result
        with contextlib.redirect_stderr(io.StringIO()):
            assert daemon.mask(sentence)["safe"] is True, sentence


# Líneas sin artículos ni preposiciones suficientes: heredan el idioma del texto.
SPANISH_DOC = """## Resumen ejecutivo

El equipo revisa el plan de la semana y anota lo pendiente.

## Contexto y objetivo

- Ejecutar pruebas locales
- Pendiente de revisar
"""
HEADINGS = [("ORGANIZATION", "Contexto"), ("ORGANIZATION", "Ejecutar"),
            ("PERSON", "Pendiente de revisar")]


def lang_headings_take_document_language():
    result = _verdict(_main_daemon(RecordedNER(en=HEADINGS)), SPANISH_DOC)
    assert result["verdict"] == "ALLOW", result
    # Control: en un documento inglés la línea sin señal bloquea.
    english = "The plan of the week is ready.\n\n- " + NAME + "\n"
    result = _verdict(_main_daemon(RecordedNER(en=[("PERSON", NAME)])), english)
    assert result["verdict"] == "BLOCK", result
    # Tampoco basta con partículas españolas sueltas en un documento inglés.
    english = "The minutes of the meeting in Puerta de la Sierra were signed.\n\n- " + NAME + "\n"
    result = _verdict(_main_daemon(RecordedNER(en=[("PERSON", NAME)])), english)
    assert result["verdict"] == "BLOCK", result


def lang_english_still_blocks():
    """Control: en texto inglés, o de idioma dudoso, el hallazgo inglés bloquea."""
    for content in (NAME + " signed the minutes of the meeting",
                    "Contact: " + NAME, NAME,
                    # Partículas españolas en una línea inglesa: manda la mayoría.
                    "The minutes of the meeting in Puerta de la Sierra were signed by " + NAME,
                    "La reunión de la semana queda para el lunes.\n"
                    "The report was written by " + NAME + " for the board."):
        daemon = _main_daemon(RecordedNER(en=[("PERSON", NAME)]))
        assert _verdict(daemon, content)["verdict"] == "BLOCK", content


def lang_spanish_model_still_blocks():
    """El modelo español y lo que no es un nombre del modelo bloquean igual."""
    content = "el equipo de " + NAME + " revisa el plan de la semana"
    for ner in (RecordedNER(es=[("PERSON", NAME)],
                            en=[("ORGANIZATION", "el equipo de " + NAME)]),
                RecordedNER(es=[("PERSON", NAME)], en=[("PERSON", NAME)]),
                RecordedNER(en=[("CUSTOM_CLIENTES", NAME)])):
        assert _verdict(_main_daemon(ner), content)["verdict"] == "BLOCK", ner.found
    daemon = _main_daemon(RecordedNER(en=[("PERSON", "la clave")]))
    result = _verdict(daemon, "la clave de la cuenta es " + AWS + " y no se comparte")
    assert result["verdict"] == "BLOCK" and "aws_key" in types_of(result), result


def lang_block_survives_dedupe():
    """El mismo nombre avisado en una línea española bloquea en la inglesa."""
    class PerLine(RecordedNER):
        def analyze(self, text, language, score_threshold):
            out, at = [], text.find(NAME)
            while language == "en" and at >= 0:
                out.append(Hit(at, at + len(NAME), "PERSON", 0.85))
                at = text.find(NAME, at + 1)
            return out

    content = ("el acta de la reunión es para " + NAME + " y no para el equipo\n"
               "The report was signed by " + NAME + " for the board.")
    result = _verdict(_main_daemon(PerLine()), content)
    assert result["verdict"] == "BLOCK", result


def lang_ner_daemon():
    daemon = load("shield-ner-daemon.py")
    for sentence, found in SPANISH_NOISE.items():
        daemon.analyzer = RecordedNER(en=found)
        result = daemon.scan_text(sentence)
        assert result["verdict"] == "CLEAN", (sentence, result)
    daemon.analyzer = RecordedNER(en=[("PERSON", OTHER)])
    assert daemon.scan_text(OTHER + " signed the minutes")["verdict"] == "PII_DETECTED"
    # El tramo inglés que solapa al nombre hallado en español no lo tapa.
    daemon.analyzer = RecordedNER(es=[("PERSON", OTHER)],
                                  en=[("ORGANIZATION", "el equipo de " + OTHER)])
    result = daemon.scan_text("el equipo de " + OTHER + " revisa el plan")
    assert result["verdict"] == "PII_DETECTED", result
    assert OTHER in [e["text"] for e in result["entities"] if e["action"] == "BLOCK"], result


def lang_real_models():
    """Con Presidio y los dos modelos. Sale 3 si no están instalados."""
    try:
        import presidio_analyzer  # noqa: F401
        import spacy
        spacy.load("es_core_news_md")
        spacy.load("en_core_web_md")
    except (ImportError, OSError):
        sys.exit(3)
    daemon = load("savia-shield-daemon.py")
    with contextlib.redirect_stderr(io.StringIO()):
        daemon.init()
    sentences = [s for s in SPANISH_NOISE] + [
        "el equipo revisa el plan de la semana y anota lo pendiente",
        "hay que comprobar que los ficheros se guardan bien antes de seguir",
        "si el proceso falla se vuelve a intentar pasados unos minutos",
        "la siguiente entrega incluye dos mejoras pequeñas en el formulario",
        "la lista se ordena por fecha y después por prioridad",
        "cuando llega un aviso nuevo se muestra en la pantalla", SPANISH_DOC]
    for path in _paths(daemon):
        for sentence in sentences:
            result = _verdict(daemon, sentence, path)
            assert result["verdict"] == "ALLOW", (path, sentence, result)
    for content in ("John Smith signed the minutes of the meeting yesterday",
                    "hablé ayer con John Smith sobre el plan de la semana",
                    "Contact: Mary Johnson"):
        assert _verdict(daemon, content)["verdict"] == "BLOCK", content


def emit(endpoint, mode):
    """JSON real del daemon para alimentar a un hook.

    mode: budget, fail, ok, missing (sin modelo inglés) o missing-name."""
    text = NAME + " firma. " + "palabra " * 5000
    if mode.startswith("missing"):
        content = text if mode == "missing-name" else "palabra " * 50
        with contextlib.redirect_stderr(io.StringIO()):
            result = gate(_missing_model_daemon(), content)
        print(json.dumps(result))
        return
    daemon = _main_daemon(NameNER(fail=("es", "en") if mode == "fail" else ()))
    if mode == "budget":
        daemon.NER_BUDGET_S = -1.0
    with contextlib.redirect_stderr(io.StringIO()):
        if endpoint == "gate":
            result = daemon.gate({"tool_input": {"file_path": "vaults/nota.md",
                                                 "content": text}})
        else:
            result = daemon.scan(text)
    print(json.dumps(result))


if __name__ == "__main__":
    globals()[sys.argv[1]](*sys.argv[2:])
