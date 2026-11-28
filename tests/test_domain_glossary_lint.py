import importlib.util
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

    def check(self, text):
        lint.validate_entries(lint.load_glossary(self.glossary(text)))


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
        self.check(md(row("SFT:a", state="certified", person="Mónica")))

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


if __name__ == "__main__":
    unittest.main()
