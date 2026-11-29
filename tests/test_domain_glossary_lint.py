import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

_SPEC = importlib.util.spec_from_file_location(
    "domain_glossary_lint",
    Path(__file__).resolve().parents[1] / "scripts" / "domain-glossary-lint.py",
)
lint = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(lint)
LintError = lint.LintError

HEAD = "subject_id\tpredicate_id\tobject_id\tjustification\n"


def row(tid, broader="null", state="draft", person="persona", extra=""):
    b = "null" if broader == "null" else f'"{broader}"'
    return (
        f'  - {{"id":"{tid}","prefLabel":"c","altLabel":[],"definition":"d",'
        f'"broader":{b},"scopeNote":"s","status":{{"state":"{state}",'
        f'"person":"{person}","date":"2026-11-28"}}{extra}}}\n'
    )


def md(rows, lang="yaml", head="terms:\n"):
    return f"# t\n\n```{lang}\n{head}{rows}```\n"


class Base(unittest.TestCase):
    def glossary(self, text):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        p = Path(d.name) / "glosario.md"
        p.write_text(text, encoding="utf-8")
        return p

    def check(self, text, certifiers=frozenset({"Ana Pérez"})):
        lint.validate_entries(lint.load_glossary(self.glossary(text)), certifiers)


class GlossaryTests(Base):
    def test_valid_with_broader(self):
        self.check(md(row("SFT:a") + row("SFT:b", "SFT:a")))

    def test_missing_required_key(self):
        text = md(row("SFT:a").replace('"definition":"d",', ""))
        with self.assertRaisesRegex(LintError, "faltan claves obligatorias"):
            self.check(text)

    def test_extra_key(self):
        with self.assertRaisesRegex(LintError, "claves no admitidas"):
            self.check(md(row("SFT:a").replace('"scopeNote"', '"x":1,"scopeNote"')))

    def test_broader_missing(self):
        with self.assertRaisesRegex(LintError, "entrada inexistente"):
            self.check(md(row("SFT:a", "SFT:zz")))

    def test_cycle(self):
        with self.assertRaisesRegex(LintError, "ciclo en broader"):
            self.check(md(row("SFT:a", "SFT:b") + row("SFT:b", "SFT:a")))

    def test_self_loop(self):
        with self.assertRaisesRegex(LintError, "ciclo en broader"):
            self.check(md(row("SFT:a", "SFT:a")))

    def test_duplicate_id(self):
        with self.assertRaisesRegex(LintError, "id duplicado"):
            self.check(md(row("SFT:a") + row("SFT:a")))

    def test_bad_state_and_date(self):
        with self.assertRaisesRegex(LintError, "draft o certified"):
            self.check(md(row("SFT:a", state="generated")))
        with self.assertRaisesRegex(LintError, "date debe ser"):
            self.check(md(row("SFT:a").replace("2026-11-28", "2026-02-30")))

    def test_generated_cannot_be_certified(self):
        for person in ("Codex (borrador automático)", "Claude", "generado"):
            with self.assertRaisesRegex(LintError, "no puede figurar como certified"):
                self.check(md(row("SFT:a", state="certified", person=person)))

    def test_human_can_be_certified(self):
        self.check(md(row("SFT:a", state="certified", person="Ana Pérez")))

    # P1-1: claves repetidas; json.loads se quedaba con la última.
    def test_duplicate_keys_rejected(self):
        dup_person = row("SFT:a", state="certified", person="Claude").replace(
            '"person":"Claude"', '"person":"Claude","person":"Ana Pérez"'
        )
        with self.assertRaisesRegex(LintError, "clave duplicada: person"):
            self.check(md(dup_person))
        dup_id = row("SFT:a").replace('"id":"SFT:a"', '"id":"SFT:a","id":"SFT:b"')
        with self.assertRaisesRegex(LintError, "clave duplicada: id"):
            self.check(md(dup_id))

    # P1-2: certified exige persona de la lista positiva, no una lista negra de subcadenas.
    def test_certified_requires_listed_certifier(self):
        for person in ("GPT-5", "Gemini", "Ollama llama3", "IA", "agente", "Copilot"):
            with self.assertRaisesRegex(LintError, "no puede figurar como certified"):
                self.check(md(row("SFT:a", state="certified", person=person)))

    def test_certified_without_certifiers_fails_closed(self):
        with self.assertRaisesRegex(LintError, "no puede figurar como certified"):
            self.check(md(row("SFT:a", state="certified", person="Ana Pérez")), frozenset())

    def test_listed_name_with_marker_substring_ok(self):
        self.check(
            md(row("SFT:a", state="certified", person="Saviana Pérez")),
            frozenset({"Saviana Pérez"}),
        )

    def test_draft_needs_no_certifier(self):
        self.check(md(row("SFT:a", person="Codex")), frozenset())

    # P2-3: un ```yaml de ejemplo dentro de otra valla no es el glosario.
    def test_nested_fence_ignored(self):
        nested = "````md\n```yaml\nterms:\n" + row("SFT:x") + "```\n````\n"
        with self.assertRaisesRegex(LintError, "exactamente un bloque.*hay 0"):
            self.check("# t\n\n" + nested)
        self.check("# t\n\n" + nested + md(row("SFT:a")))
        tilde = "~~~\n```yaml\nterms:\n" + row("SFT:x") + "```\n~~~\n"
        self.check("# t\n\n" + tilde + md(row("SFT:a")))

    def test_requires_terms_header(self):
        with self.assertRaisesRegex(LintError, "terms:"):
            self.check(md(row("SFT:a"), head=""))

    def test_non_profile_yaml_rejected(self):
        with self.assertRaisesRegex(LintError, "no admitido|inválido"):
            self.check(md("  - id: SFT:a\n"))

    def test_block_count_fail_closed(self):
        with self.assertRaisesRegex(LintError, "exactamente un bloque"):
            self.check("# sin bloques\n")
        two = md(row("SFT:a")) + md(row("SFT:b"))
        with self.assertRaisesRegex(LintError, "exactamente un bloque"):
            self.check(two)
        with self.assertRaisesRegex(LintError, "sin cerrar"):
            self.check("```yaml\nterms:\n")

    # r1 P2-a: una cadena broader profunda no agota la pila de Python.
    def test_deep_broader_chain_no_recursion_error(self):
        depth = 5000
        rows = "".join(
            row(f"SFT:t{i}", f"SFT:t{i + 1}" if i + 1 < depth else "null") for i in range(depth)
        )
        self.check(md(rows))
        cyclic = rows.replace('"broader":null', '"broader":"SFT:t0"')
        with self.assertRaisesRegex(LintError, "ciclo en broader"):
            self.check(md(cyclic))

    def test_missing_file(self):
        with self.assertRaisesRegex(LintError, "no se pudo leer"):
            lint.load_glossary(Path("/nonexistent/g.md"))


class SssomTests(Base):
    def sssom(self, body, head=HEAD):
        return self.glossary(md(body, "tsv", head))

    def test_header_only_ok(self):
        lint.validate_sssom(self.sssom(""))

    def test_closed_predicate_ok(self):
        lint.validate_sssom(self.sssom("SFT:a\tskos:exactMatch\tLOG:a\tigual\n"))

    def test_unknown_predicate(self):
        with self.assertRaisesRegex(LintError, "predicate_id no permitido"):
            lint.validate_sssom(self.sssom("SFT:a\trdfs:seeAlso\tLOG:a\tx\n"))

    def test_bad_header_and_columns(self):
        with self.assertRaisesRegex(LintError, "cabecera SSSOM"):
            lint.validate_sssom(self.sssom("", head="a\tb\n"))
        with self.assertRaisesRegex(LintError, "cuatro columnas"):
            lint.validate_sssom(self.sssom("SFT:a\tskos:exactMatch\tLOG:a\n"))

    def test_missing_block(self):
        with self.assertRaisesRegex(LintError, "exactamente un bloque"):
            lint.validate_sssom(self.glossary("nada\n"))

    # P2-2: el número de línea es el del fichero aunque haya comillas.
    def test_line_number_with_quotes(self):
        body = 'SFT:a\tskos:exactMatch\tLOG:a\t"x\ny"\nSFT:b\trdfs:seeAlso\tLOG:b\tz\n'
        # Cabecera en la línea 4; las comillas no unen registros: la 6 queda partida.
        with self.assertRaisesRegex(LintError, "SSSOM línea 6: se esperaban cuatro columnas"):
            lint.validate_sssom(self.sssom(body))
        quoted_ok = 'SFT:a\tskos:exactMatch\tLOG:a\t"cita"\nSFT:b\trdfs:seeAlso\tLOG:b\tz\n'
        with self.assertRaisesRegex(LintError, "SSSOM línea 6: predicate_id"):
            lint.validate_sssom(self.sssom(quoted_ok))

    # P2-4: sin mapeos repetidos.
    def test_duplicate_mapping_rejected(self):
        line = "SFT:a\tskos:exactMatch\tLOG:a\tigual\n"
        with self.assertRaisesRegex(LintError, "SSSOM línea 6: mapeo duplicado"):
            lint.validate_sssom(self.sssom(line + line))

    # r1 P2-b: un solo predicado por par (subject_id, object_id); SKOS S46
    # declara exactMatch disjunto de broadMatch.
    def test_two_predicates_same_pair_rejected(self):
        body = "SFT:a\tskos:exactMatch\tLOG:a\tigual\nSFT:a\tskos:broadMatch\tLOG:a\tmás amplio\n"
        with self.assertRaisesRegex(LintError, "SSSOM línea 6: ya hay un mapeo para SFT:a LOG:a"):
            lint.validate_sssom(self.sssom(body))
        other = "SFT:a\tskos:exactMatch\tLOG:a\tigual\nSFT:a\tskos:broadMatch\tLOG:b\tmás amplio\n"
        lint.validate_sssom(self.sssom(other))


class CliTests(Base):
    SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "domain-glossary-lint.py"

    def run_cli(self, glossary, mappings, *extra):
        g = self.glossary(glossary)
        m = g.with_name("map.md")
        m.write_text(md(mappings, "tsv", HEAD), encoding="utf-8")
        return subprocess.run(
            [sys.executable, "-I", str(self.SCRIPT), str(g), str(m), *extra],
            capture_output=True, text=True,
        )

    def test_cli_certifier_flag(self):
        text = md(row("SFT:a", state="certified", person="Ana Pérez"))
        ok = self.run_cli(text, "", "--certifier", "Ana Pérez")
        self.assertEqual(ok.returncode, 0, ok.stderr)
        bad = self.run_cli(text, "")
        self.assertEqual(bad.returncode, 1)
        self.assertIn("no puede figurar como certified", bad.stderr)

    # P2-4: subject_id debe existir en el glosario que recibe el CLI.
    def test_cli_subject_must_exist(self):
        res = self.run_cli(md(row("SFT:a")), "SFT:zz\tskos:exactMatch\tLOG:a\tx\n")
        self.assertEqual(res.returncode, 1)
        self.assertIn("subject_id no existe en el glosario: SFT:zz", res.stderr)
        ok = self.run_cli(md(row("SFT:a")), "SFT:a\tskos:exactMatch\tLOG:a\tx\n")
        self.assertEqual(ok.returncode, 0, ok.stderr)


if __name__ == "__main__":
    unittest.main()
