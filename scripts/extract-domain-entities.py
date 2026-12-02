#!/usr/bin/env python3
"""
extract-domain-entities.py — SE-086 Slice 2: Ubiquitous Language extractor.

Scans memory-store JSONL (and optionally a plain-text path) for domain terms,
cross-references against an existing CONTEXT.md, and emits a report.

Usage:
    python3 scripts/extract-domain-entities.py --project pm-workspace
    python3 scripts/extract-domain-entities.py --project pm-workspace --auto-update
    python3 scripts/extract-domain-entities.py --input path/to/text.md --project X
    python3 scripts/extract-domain-entities.py --project X --context path/to/CONTEXT.md

Outputs:
    output/domain-entity-report-<project>-YYYYMMDD.md

AC-06 statuses: new / existing / inconsistent
AC-07 --auto-update marks new terms with [REVIEW] in CONTEXT.md

Certified state (A1): a glossary row may carry the status cell
    {state: certified, person: <name>, date: YYYY-MM-DD}
the same vocabulary and shape as the SKOS glossary of SaviaDomains
(status: {state: draft|certified, person, date}). Nothing becomes certified by
extraction: only `--certify TERM --person NAME [--date ISO]` writes it. A
certified row is never degraded to [REVIEW]; if a re-extraction yields a
different definition the status becomes [INCONSISTENT] and the certified
definition is kept.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from collections import Counter
from datetime import date
from pathlib import Path

ROOT = Path(os.environ.get("PROJECT_ROOT", Path(__file__).parent.parent))
MEMORY_STORE = ROOT / "output" / ".memory-store.jsonl"
OUTPUT_DIR = ROOT / "output"

# ── Stop-lists ────────────────────────────────────────────────────────────────
# Infrastructure terms that look like domain terms but aren't
STOP_WORDS: set[str] = {
    "python", "bash", "git", "github", "sqlite", "json", "yaml", "markdown",
    "docker", "linux", "ubuntu", "function", "script", "file", "path", "log",
    "error", "warning", "true", "false", "none", "null", "stdout", "stderr",
    "http", "https", "api", "sql", "regex", "string", "integer", "boolean",
    "list", "dict", "tuple", "set", "class", "def", "import", "return",
    "test", "bats", "pytest", "assert", "fixture", "mock",
    "commit", "branch", "merge", "rebase", "push", "pull", "clone",
    "pr", "readme", "changelog", "license", "todo",
}

# Patterns for domain term candidates
# - Capitalized multi-word: "Skill Maturity", "Zero Leak"
# - ALL-CAPS abbreviations 2-6 chars: "SDD", "PBI", "ADO", "AC"
# - CamelCase identifiers used as concepts: "KnowledgeGraph" (limited)
RE_CAPITALIZED = re.compile(r'\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)+)\b')
RE_ABBREV      = re.compile(r'\b([A-Z]{2,6})\b')
RE_SINGLE_CAP  = re.compile(r'\b(Era|Slice|Sprint|PBI|Task|Hook|Skill|Agent|Spec|AC|ADR|PR)\b')
RE_LOWERCASE_JARGON = re.compile(
    r'\b(skill|agent|hook|spec|slice|era|sprint|pbi|sdd|crc|ado|pr|ac|adr|'
    r'milestone|backlog|velocity|throughput|wip|kanban|scrum|retro)\b', re.I
)


def extract_candidates(text: str) -> list[str]:
    """Extract domain term candidates from text."""
    candidates: list[str] = []
    for m in RE_CAPITALIZED.findall(text):
        candidates.append(m)
    for m in RE_ABBREV.findall(text):
        if m.lower() not in STOP_WORDS and len(m) >= 2:
            candidates.append(m)
    for m in RE_SINGLE_CAP.findall(text):
        candidates.append(m)
    for m in RE_LOWERCASE_JARGON.findall(text):
        norm = m.strip()
        if norm.lower() not in STOP_WORDS:
            candidates.append(norm.upper() if len(norm) <= 4 else norm.capitalize())
    return candidates


def load_memory_store(store_path: Path) -> str:
    """Concatenate all content fields from JSONL store."""
    if not store_path.exists():
        return ""
    parts: list[str] = []
    with store_path.open() as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
                parts.append(entry.get("title", ""))
                parts.append(entry.get("content", ""))
            except json.JSONDecodeError:
                continue
    return "\n".join(parts)


class GlossaryError(ValueError):
    """Malformed glossary status (e.g. certified without person or ISO date)."""


RE_STATUS_MAP = re.compile(r'^\{\s*(.*?)\s*\}$')
FORBIDDEN_PERSON_CHARS = set("|{},:\n\r")


def validate_person(person: str) -> str:
    person = (person or "").strip()
    if not person:
        raise GlossaryError("certified requires a non-empty person")
    if FORBIDDEN_PERSON_CHARS & set(person):
        raise GlossaryError("person must not contain any of | { } , : or newlines")
    return person


def validate_iso_date(value: str) -> str:
    value = (value or "").strip()
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", value):
        raise GlossaryError(f"certified date must be ISO YYYY-MM-DD, got {value!r}")
    try:
        date.fromisoformat(value)
    except ValueError as exc:
        raise GlossaryError(f"certified date is not a real date: {value!r}") from exc
    return value


def format_certified(person: str, iso_date: str) -> str:
    """Status cell in the SaviaDomains shape: {state, person, date}."""
    return (f"{{state: certified, person: {validate_person(person)}, "
            f"date: {validate_iso_date(iso_date)}}}")


def parse_status(cell: str) -> dict:
    """Parse a status cell → {state, person, date, raw}.

    state ∈ draft | stable | inconsistent | certified. A certified status that
    lacks person or has a non-ISO date raises GlossaryError.
    """
    raw = cell.strip()
    m = RE_STATUS_MAP.match(raw)
    if m:
        fields: dict[str, str] = {}
        for part in m.group(1).split(","):
            if ":" in part:
                k, v = part.split(":", 1)
                fields[k.strip().lower()] = v.strip()
        state = fields.get("state", "").lower()
        if state == "certified":
            person = validate_person(fields.get("person", ""))
            iso = validate_iso_date(fields.get("date", ""))
            return {"state": "certified", "person": person, "date": iso, "raw": raw}
        if state == "draft":
            return {"state": "draft", "person": "", "date": "", "raw": raw}
        raise GlossaryError(f"unknown status state {state!r} in {raw!r}")
    low = raw.lower()
    if low == "certified":
        raise GlossaryError("certified requires person and ISO date: "
                            "{state: certified, person: <name>, date: YYYY-MM-DD}")
    if low == "[inconsistent]":
        return {"state": "inconsistent", "person": "", "date": "", "raw": raw}
    if low.startswith("[inconsistent]"):
        # [INCONSISTENT] {state: certified, person, date}: keeps who certified and when
        rest = raw[len("[inconsistent]"):].strip()
        prev = parse_status(rest) if rest else {"person": "", "date": ""}
        return {"state": "inconsistent", "person": prev["person"], "date": prev["date"],
                "raw": raw}
    if low in ("stable", "existing"):
        return {"state": "stable", "person": "", "date": "", "raw": raw}
    return {"state": "draft", "person": "", "date": "", "raw": raw}


def split_row(line: str) -> list[str]:
    """Split a markdown table row on unescaped pipes; `\\|` stays in the cell."""
    return [p.strip() for p in re.split(r'(?<!\\)\|', line.strip().strip("|"))]


def load_context_rows(context_path: Path) -> dict[str, dict]:
    """Parse CONTEXT.md glossary table → {term.lower(): row}.

    row = {term, definition, state, person, date, raw}. Raises GlossaryError on
    a malformed certified status.
    """
    if not context_path.exists():
        return {}
    rows: dict[str, dict] = {}
    in_table = False
    for line in context_path.read_text(errors="ignore").splitlines():
        if re.match(r'\|\s*Term\s*\|', line, re.I):
            in_table = True
            continue
        if in_table and line.startswith("|---"):
            continue
        if in_table and line.startswith("|"):
            parts = split_row(line)
            if len(parts) >= 2:
                term = parts[0].strip()
                if term and not term.startswith("---"):
                    try:
                        st = parse_status(parts[2] if len(parts) >= 3 else "")
                    except GlossaryError as exc:
                        raise GlossaryError(f"{context_path}: term {term!r}: {exc}") from exc
                    rows[term.lower()] = {"term": term, "definition": parts[1].replace("\\|", "|"),
                                          **st}
        elif in_table and not line.startswith("|"):
            in_table = False
    return rows


def load_context_md(context_path: Path) -> dict[str, str]:
    """Parse existing CONTEXT.md glossary table → {term: definition}."""
    return {k: r["definition"] for k, r in load_context_rows(context_path).items()}


def norm_def(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip().rstrip(".!?").lower()


def certify_term(context_path: Path, term: str, person: str, iso_date: str) -> None:
    """Write {state: certified, person, date} on an existing row (explicit human order)."""
    cell = format_certified(person, iso_date)  # validates before touching the file
    rows = load_context_rows(context_path)
    if term.lower() not in rows:
        raise GlossaryError(f"term {term!r} not found in {context_path}")
    out: list[str] = []
    in_table = False
    done = False
    for line in context_path.read_text(errors="ignore").splitlines():
        if re.match(r'\|\s*Term\s*\|', line, re.I):
            in_table = True
        elif in_table and line.startswith("|") and not line.startswith("|---") and not done:
            parts = split_row(line)
            if len(parts) >= 2 and parts[0].lower() == term.lower():
                extra = "".join(f" {p} |" for p in parts[3:])
                line = f"| {parts[0]} | {parts[1]} | {cell} |{extra}"
                done = True
        elif in_table and not line.startswith("|"):
            in_table = False
        out.append(line)
    context_path.write_text("\n".join(out) + "\n")


def glossary_state_counts(context_path: Path) -> Counter:
    return Counter(r["state"] for r in load_context_rows(context_path).values())


def infer_definition(term: str, text: str) -> str:
    """First sentence containing the term, or [REVIEW] when none fits."""
    pattern = re.compile(r'[^.!?\n]*\b' + re.escape(term) + r'\b[^.!?\n]*[.!?\n]', re.I)
    m = pattern.search(text)
    if m:
        snippet = m.group(0).strip().rstrip(".!?\n")
        if 10 < len(snippet) < 200:
            return snippet
    return "[REVIEW]"


def source_definitions(text: str) -> dict[str, str]:
    """Explicit definitions in the source: rows of a `| Term | Definition |` table."""
    defs: dict[str, str] = {}
    in_table = False
    def_col: int | None = None  # column of "Definition"; None → table ignored
    for line in text.splitlines():
        if re.match(r'\s*\|\s*Term\s*\|', line, re.I):
            header = [h.lower() for h in split_row(line)]
            def_col = header.index("definition") if "definition" in header else None
            in_table = True
            continue
        if not in_table:
            continue
        if not line.lstrip().startswith("|"):
            in_table = False
            continue
        if def_col is None or re.match(r'\s*\|[\s:|-]+\|?\s*$', line):
            continue
        parts = split_row(line)
        if len(parts) > def_col and parts[0] and parts[def_col]:
            defs[parts[0].lower()] = parts[def_col].replace("\\|", "|")
    return defs


def classify_term(
    term: str,
    count: int,
    existing: dict[str, str],
    text: str,
    certified: dict[str, dict] | None = None,
) -> tuple[str, str]:
    """Return (status, definition).

    A certified row keeps its definition; it becomes "inconsistent" only when
    the source states an explicit, different definition of the term (a
    `| Term | Definition |` row). The first-sentence heuristic never overrides
    a human definition. The certified one is not replaced.
    """
    key = term.lower()
    if certified and key in certified:
        current = certified[key]["definition"]
        explicit = source_definitions(text).get(key)
        if explicit is not None and norm_def(explicit) != norm_def(current):
            return "inconsistent", current
        return "existing", current
    if key in existing:
        return "existing", existing[key]

    return "new", infer_definition(term, text)


def build_report(
    project: str,
    candidates_counted: Counter,
    existing: dict[str, str],
    text: str,
    min_mentions: int = 2,
    certified: dict[str, dict] | None = None,
) -> list[dict]:
    """Build rows: {term, mentions, definition, status}."""
    rows: list[dict] = []
    seen: set[str] = set()
    for term, count in candidates_counted.most_common():
        if count < min_mentions:
            continue
        norm = term.strip()
        if not norm or norm.lower() in STOP_WORDS:
            continue
        if norm.lower() in seen:
            continue
        seen.add(norm.lower())
        status, defn = classify_term(norm, count, existing, text, certified)
        row = {"term": norm, "mentions": count, "definition": defn, "status": status}
        if certified and norm.lower() in certified:
            row["certified_raw"] = certified[norm.lower()]["raw"]
        rows.append(row)
    return rows


def write_report(project: str, rows: list[dict], output_dir: Path,
                 glossary_counts: Counter | None = None) -> Path:
    stamp = date.today().strftime("%Y%m%d")
    out = output_dir / f"domain-entity-report-{project}-{stamp}.md"
    lines = [
        f"# Domain Entity Report — {project} — {stamp}",
        "",
        "> Auto-generated by `scripts/extract-domain-entities.py` (SE-086).",
        "> Review all entries before accepting. `[REVIEW]` = inferred, not authoritative.",
        "",
        f"| Term | Mentions | Inferred Definition | Status |",
        f"|------|----------|--------------------:|--------|",
    ]
    for r in rows:
        defn = r["definition"].replace("|", "\\|")
        shown = "certified" if r.get("certified_raw") and r["status"] == "existing" else r["status"]
        lines.append(f"| {r['term']} | {r['mentions']} | {defn} | {shown} |")
    lines += [
        "",
        f"## Summary",
        "",
        f"- Total candidates: {len(rows)}",
        f"- New (not in CONTEXT.md): {sum(1 for r in rows if r['status'] == 'new')}",
        f"- Existing: {sum(1 for r in rows if r['status'] == 'existing')}",
        f"- Inconsistent: {sum(1 for r in rows if r['status'] == 'inconsistent')}",
    ]
    if glossary_counts is not None:
        lines += [
            "",
            "## Glossary by state",
            "",
            f"- Glossary certified: {glossary_counts.get('certified', 0)}",
            f"- Glossary stable: {glossary_counts.get('stable', 0)}",
            f"- Glossary draft: {glossary_counts.get('draft', 0)}",
            f"- Glossary inconsistent: {glossary_counts.get('inconsistent', 0)}",
        ]
    out.write_text("\n".join(lines) + "\n")
    return out


def mark_inconsistent(rows: list[dict], context_path: Path) -> int:
    """Certified rows whose definition now differs → [INCONSISTENT]; definition kept."""
    if not rows or not context_path.exists():
        return 0
    targets = {r["term"].lower() for r in rows}
    out: list[str] = []
    changed = 0
    in_table = False
    for line in context_path.read_text(errors="ignore").splitlines():
        if re.match(r'\|\s*Term\s*\|', line, re.I):
            in_table = True
        elif in_table and line.startswith("|") and not line.startswith("|---"):
            parts = split_row(line)
            if len(parts) >= 3 and parts[0].lower() in targets and parts[2].startswith("{"):
                extra = "".join(f" {p} |" for p in parts[3:])
                line = f"| {parts[0]} | {parts[1]} | [INCONSISTENT] {parts[2]} |{extra}"
                changed += 1
        elif in_table and not line.startswith("|"):
            in_table = False
        out.append(line)
    if changed:
        context_path.write_text("\n".join(out) + "\n")
    return changed


def auto_update_context(context_path: Path, rows: list[dict], project: str) -> int:
    """Append new terms to CONTEXT.md with [REVIEW] status. Returns count added."""
    new_rows = [r for r in rows if r["status"] == "new"]
    mark_inconsistent([r for r in rows if r["status"] == "inconsistent"
                       and r.get("certified_raw")], context_path)
    if not new_rows:
        return 0

    header_needed = not context_path.exists()
    if header_needed:
        context_path.parent.mkdir(parents=True, exist_ok=True)
        context_path.write_text(
            f"# Domain Glossary — {project}\n\n"
            "> Auto-generated by ubiquitous-language skill (SE-086). "
            "Review all [REVIEW] entries.\n\n"
            "| Term | Definition | Status |\n"
            "|------|------------|--------|\n"
        )

    existing_text = context_path.read_text(errors="ignore")
    additions: list[str] = []
    for r in new_rows:
        if r["term"].lower() in existing_text.lower():
            continue
        defn = r["definition"].replace("|", "\\|")
        additions.append(f"| {r['term']} | {defn} | [REVIEW] |")

    if additions:
        with context_path.open("a") as f:
            f.write("\n".join(additions) + "\n")
    return len(additions)


def export_glossary(project: str, rows: list[dict], context_path: Path,
                    certified_rows: dict[str, dict] | None = None,
                    context_rows: dict[str, dict] | None = None) -> Path:
    """Generate projects/{slug}/CONTEXT.md from extracted rows (Slice 1)."""
    certified_rows = certified_rows or {}
    context_rows = context_rows or {}
    context_path.parent.mkdir(parents=True, exist_ok=True)
    stamp = date.today().isoformat()
    lines = [
        f"# Domain Glossary — {project}",
        "",
        f"> Auto-generated by `scripts/extract-domain-entities.py --export-glossary` (SE-086). {stamp}.",
        "> Review all [REVIEW] entries before promoting to stable.",
        "",
        "| Term | Definition | Status |",
        "|------|------------|--------|",
    ]
    for r in rows:
        defn = r["definition"].replace("|", "\\|")
        prev = context_rows.get(r["term"].lower())
        status = "[REVIEW]"
        if r["status"] == "existing":
            status = (prev["raw"] or "[REVIEW]") if prev and prev["state"] != "certified" else "[REVIEW]"
            if status.lower() == "existing":  # legacy export output reads as stable
                status = "stable"
        if r.get("certified_raw"):
            status = (r["certified_raw"] if r["status"] == "existing"
                      else f"[INCONSISTENT] {r['certified_raw']}")
        lines.append(f"| {r['term']} | {defn} | {status} |")
    exported = {r["term"].lower() for r in rows}
    for key, old in certified_rows.items():
        if key not in exported:  # certified rows are never dropped
            defn = old["definition"].replace("|", "\\|")
            lines.append(f"| {old['term']} | {defn} | {old['raw']} |")
    lines += [""]
    context_path.write_text("\n".join(lines) + "\n")
    return context_path


def sync_graph(project: str, rows: list[dict], db_path: str | None = None) -> int:
    """Register extracted terms as concept entities in the knowledge graph (Slice 2).

    Calls knowledge-graph.py internals directly to avoid subprocess overhead.
    Returns the number of entities upserted.
    """
    import importlib.util
    kg_script = ROOT / "scripts" / "knowledge-graph.py"
    if not kg_script.exists():
        print(f"WARNING: knowledge-graph.py not found at {kg_script}", file=sys.stderr)
        return 0

    spec = importlib.util.spec_from_file_location("knowledge_graph", kg_script)
    if spec is None or spec.loader is None:
        print("WARNING: could not load knowledge-graph module", file=sys.stderr)
        return 0
    kg = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(kg)  # type: ignore[union-attr]

    db_file = Path(db_path) if db_path else ROOT / "output" / "knowledge-graph.db"
    db_file.parent.mkdir(parents=True, exist_ok=True)

    conn = kg.open_db(db_file)

    project_id = kg.upsert_entity(conn, project, "project")
    count = 0
    for r in rows:
        concept_id = kg.upsert_entity(conn, r["term"], "concept")
        kg.upsert_relation(
            conn, project_id, "DOMAIN_TERM", concept_id,
            source=f"extract-domain-entities:{project}", confidence=0.8
        )
        count += 1
    conn.commit()
    conn.close()
    return count


def main() -> None:
    parser = argparse.ArgumentParser(
        description="SE-086: Extract domain entities for ubiquitous language glossary"
    )
    parser.add_argument("--project", required=True, help="Project name (used in output filenames)")
    parser.add_argument("--input", help="Path to text file to analyze (default: memory-store)")
    parser.add_argument("--store", default=str(MEMORY_STORE), help="JSONL store path")
    parser.add_argument("--context", help="Path to existing CONTEXT.md")
    parser.add_argument("--auto-update", action="store_true",
                        help="Append new terms to CONTEXT.md with [REVIEW] status")
    parser.add_argument("--export-glossary", action="store_true",
                        help="(Slice 1) Generate projects/{project}/CONTEXT.md from extracted terms")
    parser.add_argument("--sync-graph", action="store_true",
                        help="(Slice 2) Register extracted terms as concept entities in knowledge graph")
    parser.add_argument("--graph-db", default=None,
                        help="Path to knowledge-graph SQLite DB (default: output/knowledge-graph.db)")
    parser.add_argument("--certify", metavar="TERM",
                        help="Mark TERM as certified in CONTEXT.md (explicit human order; "
                             "requires --person; never done by extraction)")
    parser.add_argument("--person", help="Person who certifies (with --certify)")
    parser.add_argument("--date", help="ISO date YYYY-MM-DD of the certification (default: today)")
    parser.add_argument("--min-mentions", type=int, default=2,
                        help="Minimum mentions to include a term (default: 2)")
    parser.add_argument("--output-dir", default=str(OUTPUT_DIR))
    args = parser.parse_args()

    # Determine CONTEXT.md path
    if args.context:
        context_path = Path(args.context)
    else:
        context_path = ROOT / "projects" / args.project / "CONTEXT.md"

    # Explicit certification order (human); the only way to produce `certified`
    if args.certify:
        if args.auto_update or args.export_glossary:
            print("ERROR: --certify cannot be combined with --auto-update or "
                  "--export-glossary (extraction never certifies)", file=sys.stderr)
            sys.exit(2)
        try:
            certify_term(context_path, args.certify, args.person or "",
                         args.date or date.today().isoformat())
        except GlossaryError as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            sys.exit(2)
        print(f"Certified '{args.certify}' by {args.person} in {context_path}")
        return

    # Load text
    if args.input:
        p = Path(args.input)
        if not p.exists():
            print(f"ERROR: input file not found: {p}", file=sys.stderr)
            sys.exit(1)
        text = p.read_text(errors="ignore")
    else:
        text = load_memory_store(Path(args.store))
        if not text:
            print(f"WARNING: no content from store {args.store}", file=sys.stderr)

    try:
        context_rows = load_context_rows(context_path)
    except GlossaryError as exc:
        print(f"ERROR: invalid certified status: {exc}", file=sys.stderr)
        sys.exit(2)
    existing = {k: r["definition"] for k, r in context_rows.items()}
    certified = {k: r for k, r in context_rows.items() if r["state"] == "certified"}

    # Extract + classify
    raw = extract_candidates(text)
    counted: Counter = Counter(raw)
    rows = build_report(args.project, counted, existing, text, args.min_mentions, certified)

    if not rows:
        print(f"No domain terms found with >= {args.min_mentions} mentions.")
        sys.exit(0)

    # Write report
    output_dir = Path(args.output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    counts = Counter(r["state"] for r in context_rows.values())
    report_path = write_report(args.project, rows, output_dir, counts)
    print(f"Report: {report_path}")
    print(f"  Terms: {len(rows)} "
          f"(new={sum(1 for r in rows if r['status']=='new')}, "
          f"existing={sum(1 for r in rows if r['status']=='existing')}, "
          f"inconsistent={sum(1 for r in rows if r['status']=='inconsistent')})")

    # Auto-update
    if args.auto_update:
        added = auto_update_context(context_path, rows, args.project)
        print(f"  CONTEXT.md: {added} new terms added with [REVIEW] → {context_path}")
    else:
        new_count = sum(1 for r in rows if r["status"] == "new")
        if new_count:
            print(f"  {new_count} new terms found. Run with --auto-update to add to CONTEXT.md.")

    # Slice 1: --export-glossary
    if args.export_glossary:
        glossary_path = export_glossary(args.project, rows, context_path, certified, context_rows)
        print(f"  Glossary exported → {glossary_path}")

    # Slice 2: --sync-graph
    if args.sync_graph:
        n = sync_graph(args.project, rows, args.graph_db)
        print(f"  Knowledge graph: {n} concept entities synced.")


if __name__ == "__main__":
    main()
