#!/usr/bin/env python3
"""SE-511: primer turno real de las sesiones de Claude Code, por componentes.

Se invoca con `scripts/context-fixed-measure.sh --first-turn`. Lee las transcripciones locales; no
llama a ningún modelo ni escribe nada. La salida solo lleva cifras y nombres de modelo: ni contenido,
ni rutas, ni identificadores de sesión.

- Total: contadores de uso del primer turno (input + cache_creation + cache_read). MEDIDO.
- Caracteres por componente: longitud de lo que la transcripción registra. MEDIDO.
- Tokens por componente: el total medido repartido en proporción a los caracteres sobre la petición
  registrada entera (prompt de sistema + herramientas + mensajes). ESTIMADO: supone la misma densidad
  de caracteres por token en todas las piezas. Sin petición registrada entera: «sin dato».
- Resto no atribuido: total menos componentes con dato. ESTIMADO.

Margen del reparto: la densidad de caracteres por token no es la misma en todas las piezas y la
transcripción no registra tokens por pieza, así que no hay con qué corregirlo aquí. Al quitar solo una
pieza y volver a medir, la diferencia real puede quedar muy lejos de la atribuida: hasta casi el doble
en la comprobación hecha (una, no es una cota). Para decidir un recorte, medir el total con y sin él.

Memoria externa: tres datos separados. Aprobación del @import (`.claude.json`, estado de HOY), prueba
de carga (la transcripción registra la entrada con texto) y «sin dato» (la transcripción no registra
las instrucciones, o tiene líneas rotas). La aprobación nunca cuenta como carga.
"""
import argparse
import glob
import json
import os
import re
import statistics
import subprocess
import sys

COMPONENTS = [
    ("sistema", "prompt de sistema del frontend"),
    ("instrucciones", "instrucciones (CLAUDE.md, imports, reglas)"),
    ("memorias", "memorias"),
    ("agentes", "catálogo de agentes"),
    ("skills", "catálogo de skills y comandos"),
    ("herramientas", "herramientas del frontend (definiciones)"),
    ("mcp_herramientas", "MCP: definiciones cargadas"),
    ("mcp_instrucciones", "MCP: instrucciones de servidores"),
    ("diferidas", "herramientas diferidas (lista, con MCP)"),
    ("hooks", "contexto que añaden los hooks"),
    ("mensaje", "primer mensaje (persona o encargo)"),
]
NO_DATA = "sin dato"
MODEL_OK = re.compile(r"[A-Za-z0-9._\[\]-]{1,60}")
# Carpeta de la memoria externa: el @import de CLAUDE.md que apunta fuera del proyecto.
EXTERNAL = re.compile(r"[/\\](external-memory|\.savia-memory)[/\\]")
SPLIT_NOTE = ("el reparto por pieza es orientativo: supone la misma densidad de caracteres por token y puede "
              "desviarse casi el doble de lo que se ahorra al quitar la pieza.")


def text_len(value):
    """Longitud de un texto, lista de textos/bloques o dict de textos."""
    if isinstance(value, str):
        return len(value)
    if isinstance(value, list):
        return sum(text_len(v) for v in value)
    if isinstance(value, dict):
        if isinstance(value.get("text"), str):
            return len(value["text"])
        return len(json.dumps(value, ensure_ascii=False))
    return 0


def is_count(value):
    return type(value) is int and value >= 0


def tally(chars, key, n):
    if n > 0:
        chars[key] = chars.get(key, 0) + n


def tool_key(tool):
    return "mcp_herramientas" if str(tool.get("name", "")).startswith("mcp__") else "herramientas"


def internal_import(f, main_root):
    """¿Es un @import de un fichero del checkout principal? Control de que los imports sí cargan."""
    rel = os.path.relpath(os.path.normpath(str(f.get("path", ""))), main_root)
    return not (rel.startswith("..") or os.path.basename(rel) in ("CLAUDE.md", "CLAUDE.local.md")
                or rel.startswith(os.path.join(".claude", "rules", "")))


def read_session(path, main_root):
    """Lee hasta el primer turno. Devuelve dict, o None si la sesión no tiene turno.
    Lanza OSError/ValueError si no se puede leer."""
    chars, shapes, blobs, request = {}, {}, {}, None
    broken, external, has_instructions, internal, cwd = 0, False, False, False, None
    with open(path, "rb") as fh:
        for raw in fh:
            try:
                row = json.loads(raw.decode("utf-8"))
                if not isinstance(row, dict):
                    raise ValueError
            except (ValueError, RecursionError):
                broken += 1
                continue
            if row.get("isSidechain") is True:
                continue
            if cwd is None and isinstance(row.get("cwd"), str):
                cwd = row["cwd"]
            kind = row.get("type")
            if kind == "assistant":
                msg = row.get("message") or {}
                usage = msg.get("usage") or {}
                parts = [usage.get(k) for k in
                         ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")]
                if not all(is_count(p) for p in parts) or sum(parts) == 0:
                    continue
                model = msg.get("model")
                model = model if isinstance(model, str) and MODEL_OK.fullmatch(model) else "otro"
                # Con líneas rotas antes del turno el desglose estaría incompleto: no se da.
                request_chars = None if broken else full_request(request, shapes, blobs, chars)
                return dict(model=model, total=sum(parts), chars={} if broken else chars,
                            request=request_chars, broken=broken > 0,
                            main=cwd is not None and os.path.realpath(cwd) == main_root,
                            internal=internal,
                            # True: hay prueba de carga. False: registro completo sin ella. None: sin dato.
                            external=True if external else False if has_instructions and not broken else None)
            if kind == "attachment":
                att = row.get("attachment") or {}
                akind = att.get("type")
                if akind == "instructions":
                    has_instructions = True
                    for f in att.get("files") or []:
                        auto = f.get("type") == "AutoMem"
                        ext = not auto and bool(EXTERNAL.search(str(f.get("path", ""))))
                        n = text_len(f.get("content"))
                        external = external or (ext and n > 0)
                        internal = internal or (n > 0 and not ext and not auto and internal_import(f, main_root))
                        tally(chars, "memorias" if ext or auto else "instrucciones", n)
                elif akind == "nested_memory":
                    tally(chars, "memorias", text_len((att.get("content") or {}).get("content")))
                elif akind == "agent_listing_delta":
                    tally(chars, "agentes", text_len(att.get("addedLines")))
                elif akind == "skill_listing":
                    tally(chars, "skills", text_len(att.get("content")))
                elif akind == "mcp_instructions_delta":
                    tally(chars, "mcp_instrucciones", text_len(att.get("addedBlocks")))
                elif akind == "deferred_tools_delta":
                    tally(chars, "diferidas", text_len(att.get("addedLines")))
                    for tool in att.get("surfacedDefinitions") or []:
                        tally(chars, tool_key(tool), text_len(tool.get("definition")))
                elif akind == "hook_additional_context":
                    tally(chars, "hooks", text_len(att.get("content")))
                elif akind == "hook_success" and att.get("hookEvent") in ("SessionStart", "UserPromptSubmit"):
                    tally(chars, "hooks", text_len(att.get("content")))
            elif kind == "user" and row.get("isMeta") is not True:
                tally(chars, "mensaje", text_len((row.get("message") or {}).get("content")))
            elif kind == "api-request-shape":
                shapes[row.get("shapeHash")] = row.get("shape")
            elif kind == "api-request-blob":
                blobs[row.get("hash")] = row.get("message")
            elif kind == "api-request":
                request = row
    if broken:
        raise ValueError("líneas ilegibles y sin turno")
    return None


def full_request(request, shapes, blobs, chars):
    """Caracteres de la petición registrada; anota sistema y herramientas en `chars`.
    None si falta alguna parte (versión antigua, historial heredado...)."""
    if not request or request.get("keep") not in (0, None):
        return None
    shape = shapes.get(request.get("shapeHash"))
    tail = request.get("tail")
    if not shape or not tail or any(h not in blobs for h in tail):
        return None
    total = text_len(shape.get("system"))
    tally(chars, "sistema", total)
    for tool in shape.get("tools") or []:
        if tool.get("defer_loading"):
            continue
        n = len(json.dumps(tool, ensure_ascii=False))
        tally(chars, tool_key(tool), n)
        total += n
    return total + sum(text_len((blobs[h] or {}).get("content")) for h in tail)


def repo_roots(root):
    """Checkout principal y worktrees registrados (rutas reales)."""
    r = subprocess.run(["git", "-C", root, "worktree", "list", "--porcelain"], capture_output=True, text=True)
    roots = [line[9:] for line in r.stdout.splitlines() if line.startswith("worktree ")] if not r.returncode else []
    return [os.path.realpath(x) for x in roots or [root]]


def session_files(config, root, all_projects):
    base = glob.escape(os.path.join(config, "projects"))
    dirs = ["*"] if all_projects else sorted({re.sub(r"[^A-Za-z0-9]", "-", r) for r in repo_roots(root)})
    found = []
    for d in dirs:
        # Solo el primer nivel: las transcripciones de subagentes van en subcarpetas y no cuentan.
        for path in glob.glob(os.path.join(base, d, "*.jsonl")):
            try:
                found.append((os.path.getmtime(path), path))
            except OSError:
                found.append((0, path))
    return [p for _, p in sorted(found, reverse=True)]


def external_approval(root):
    """¿Aprobó la persona los @imports externos en el checkout principal? Solo lee ese booleano."""
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.environ.get("HOME", "")
    try:
        with open(os.path.join(base, ".claude.json"), encoding="utf-8") as fh:
            value = json.load(fh)["projects"][repo_roots(root)[0]]["hasClaudeMdExternalIncludesApproved"]
    except (OSError, ValueError, KeyError, TypeError):
        return NO_DATA
    return "sí" if value is True else "no"


def figure(values, origin):
    if not values:
        return dict(median=NO_DATA, min=NO_DATA, max=NO_DATA, n=0, origin=NO_DATA)
    return dict(median=int(statistics.median(values)), min=min(values), max=max(values),
                n=len(values), origin=origin)


def session_tokens(s):
    """Tokens estimados por componente y resto; vacío si no hay petición entera."""
    if not s["request"]:
        return {}, None
    scale = max(s["request"], sum(s["chars"].values()))   # nunca repartir más que el total medido
    tokens = {k: s["total"] * n // scale for k, n in s["chars"].items()}
    return tokens, s["total"] - sum(tokens.values())


def summarize(sessions):
    models = {}
    for name in sorted({s["model"] for s in sessions}):
        group = [s for s in sessions if s["model"] == name]
        split = [session_tokens(s) for s in group]
        rows = []
        for key, label in COMPONENTS:
            rows.append(dict(key=key, label=label,
                             chars=figure([s["chars"][key] for s in group if key in s["chars"]], "medida"),
                             tokens=figure([t[key] for t, _ in split if key in t], "estimada")))
        models[name] = dict(total=figure([s["total"] for s in group], "medida"), components=rows,
                            rest=figure([r for _, r in split if r is not None], "estimada"))
    return models


def external_counts(group):
    """Sesiones con prueba de carga, sin ella y sin dato. Sin base para contar: «sin dato», nunca 0."""
    known = [s["external"] for s in group if s["external"] is not None]
    return dict(sessions=len(group) or NO_DATA,
                loaded=sum(known) if known else NO_DATA,
                not_loaded=len(known) - sum(known) if known else NO_DATA,
                no_data=len(group) - len(known) if group else NO_DATA)


def print_external(e):
    print("\nmemoria externa (@import fuera del proyecto)")
    print("  aprobación del @import (estado actual, no el de cada sesión): %s" % e["approved"])
    for label, key in (("todas", "all"), ("checkout principal", "main_checkout")):
        c = e[key]
        if c["sessions"] == NO_DATA:
            print("  %s: %s" % (label, NO_DATA))
            continue
        line = "  %s: %d sesiones · con prueba de carga: %s · sin prueba de carga: %s · sin dato: %d" % (
            label, c["sessions"], c["loaded"], c["not_loaded"], c["no_data"])
        if key == "main_checkout":
            line += " · control: %d cargan algún @import interno" % c["internal_import"]
        print(line)
    print("  El fichero es local: en un worktree puede no existir. La cifra que vale es la del checkout principal.")


def print_text(res):
    c = res["counts"]
    print("# primer turno real (%s; últimas %d sesiones pedidas)" % (res["scope"], res["last"]))
    print("sesiones con turno: %d · ilegibles: %d · sin turno: %d · con líneas rotas (sin desglose): %d"
          % (c["with_turn"], c["unreadable"], c["without_turn"], c["broken"]))
    if not res["models"]:
        print("primer turno: %s" % NO_DATA)

    def row(label, f, extra=""):
        print("%-46s %9s %9s %9s %4d  %-8s%s" % (label, f["median"], f["min"], f["max"], f["n"], f["origin"], extra))

    for name, m in res["models"].items():
        print("\n## %s" % name)
        print("%-46s %9s %9s %9s %4s  %-8s%s" % ("tokens", "mediana", "mínimo", "máximo", "n", "cifra",
                                               "  caracteres (mediana, medida)"))
        row("TOTAL primer turno", m["total"])
        for r in m["components"]:
            row(r["label"], r["tokens"], "  %s" % r["chars"]["median"])
        row("resto no atribuido", m["rest"])
    print_external(res["external_memory"])
    print("\nLas medianas de los componentes no suman la mediana del total. «estimada»: reparto del total medido"
          " en proporción a los caracteres.")
    print("Atención: %s" % res["split_note"])


def main(argv=None):
    ap = argparse.ArgumentParser(prog="context-fixed-measure.sh --first-turn")
    ap.add_argument("--root", required=True)
    ap.add_argument("--last", type=int, default=40)
    ap.add_argument("--all-projects", action="store_true")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    if a.last < 1:
        ap.error("--last exige un entero mayor que 0")
    config = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.environ.get("HOME", ""), ".claude")
    sessions, unreadable, empty = [], 0, 0
    main_root = repo_roots(a.root)[0]
    for path in session_files(config, a.root, a.all_projects):
        if len(sessions) >= a.last:
            break
        try:
            s = read_session(path, main_root)
        except Exception:   # nunca abortar ni imprimir la ruta: se cuenta
            unreadable += 1
            continue
        if s is None:
            empty += 1
        else:
            sessions.append(s)
    main_group = [s for s in sessions if s["main"]]
    main_counts = external_counts(main_group)
    main_counts["internal_import"] = sum(s["internal"] for s in main_group) if main_group else NO_DATA
    res = dict(
        scope="todos los proyectos" if a.all_projects else "este repositorio y sus worktrees",
        last=a.last,
        counts=dict(with_turn=len(sessions), unreadable=unreadable, without_turn=empty,
                    broken=sum(s["broken"] for s in sessions)),
        models=summarize(sessions),
        split_note=SPLIT_NOTE,
        external_memory=dict(approved=external_approval(a.root), all=external_counts(sessions),
                             main_checkout=main_counts))
    if a.json:
        print(json.dumps(res, ensure_ascii=False, indent=1))
    else:
        print_text(res)
    return 0


if __name__ == "__main__":
    sys.exit(main())
