#!/usr/bin/env python3
"""SE-508 S0 — medida en modo observación sobre llamadas reales.

Lee transcripts de Claude Code ya escritos (``*.jsonl``), extrae las llamadas a
WebFetch, WebSearch y tools MCP y calcula qué habría hecho cada política
candidata de la spec. No decide nada en vivo, no registra ningún hook y no
guarda queries, prompts ni argumentos: solo herramienta, destino, longitudes y
la decisión. Las URL de WebFetch se reducen a host y path (sin query ni
fragmento).

Políticas:
  spec                       reglas de la spec con persona delante (enforce)
  sin_persona                spec + todo ``ask`` pasa a ``deny`` (punto 8)
  webfetch_siempre_pregunta  spec, pero todo WebFetch pregunta (premisa de
                             redirecciones falsa, punto 4)
  sin_remoto                 remoto ilegible: read_only pregunta, ningún host
  efectiva                   spec si la sesión es interactiva, sin_persona si
                             es ``claude -p`` (entrypoint distinto de ``cli``)

Salida: ``--format json`` (llamadas + resumen) o ``--format md`` (tablas).
Errores de configuración (catálogo u hosts ilegibles) → exit 2.
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.parse
from collections import Counter
from pathlib import Path

PASA = "pasa"
PREGUNTA = "preguntaría"
RECHAZA = "rechazaría"
REGISTRA = "solo se registra"
POLITICAS = ("spec", "sin_persona", "webfetch_siempre_pregunta", "sin_remoto")
MAX_PATH = 200
MAX_SEGMENTO = 64
CLASES = {"read_only", "write", "merge"}


class ConfigError(Exception):
    pass


def cargar_catalogo(ruta: Path) -> dict[str, str]:
    try:
        datos = json.loads(ruta.read_text(encoding="utf-8"))
        tools = datos["tools"]
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise ConfigError(f"catálogo ilegible: {ruta}: {exc}") from exc
    if not isinstance(tools, dict) or any(v not in CLASES for v in tools.values()):
        raise ConfigError(f"catálogo con clases no válidas: {ruta}")
    return dict(tools)


def cargar_hosts(ruta: Path) -> set[str]:
    try:
        lineas = ruta.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise ConfigError(f"lista de hosts ilegible: {ruta}: {exc}") from exc
    hosts = set()
    for linea in lineas:
        linea = linea.split("#", 1)[0].strip()
        if linea:
            hosts.add(normalizar_host(linea))
    return hosts


def normalizar_host(host: str) -> str:
    host = host.strip().rstrip(".").lower()
    try:
        return host.encode("idna").decode("ascii")
    except UnicodeError:
        return host


def analizar_url(url: object, hosts: set[str]) -> dict:
    """Devuelve host, path, longitudes y motivo de pregunta (None si pasa)."""
    info = {"host": None, "path": None, "sobra": 0, "motivo": None}
    if not isinstance(url, str) or not url:
        info["motivo"] = "sin URL"
        return info
    try:
        p = urllib.parse.urlsplit(url)
        puerto = p.port
    except ValueError:
        info["motivo"] = "URL malformada"
        return info
    host = normalizar_host(p.hostname or "")
    info["host"] = host or None
    info["path"] = p.path
    info["sobra"] = len(p.query) + (1 if p.query else 0) + len(p.fragment) + (1 if p.fragment else 0)
    if p.scheme != "https":
        info["motivo"] = f"esquema {p.scheme or 'vacío'}"
    elif p.username is not None or p.password is not None:
        info["motivo"] = "usuario en la dirección"
    elif puerto not in (None, 443):
        info["motivo"] = f"puerto {puerto}"
    elif host not in hosts:
        info["motivo"] = "sitio no permitido"
    elif p.query or p.fragment:
        info["motivo"] = "datos en la dirección"
    elif len(p.path) > MAX_PATH:
        info["motivo"] = f"path de {len(p.path)} caracteres"
    elif any(len(s) > MAX_SEGMENTO for s in p.path.split("/")):
        info["motivo"] = "segmento de path largo"
    return info


def decidir(tool: str, entrada: dict, catalogo: dict, hosts: set[str]) -> dict:
    """Calcula la fila de una llamada con la decisión de cada política."""
    fila = {"tool": tool}
    if tool == "WebSearch":
        fila.update(tipo="websearch", destino="buscador", clase="búsqueda", motivo="query a un tercero")
        fila["decisiones"] = {p: REGISTRA for p in POLITICAS}
        return fila
    if tool == "WebFetch":
        info = analizar_url(entrada.get("url"), hosts)
        sin_remoto = analizar_url(entrada.get("url"), set())
        fila.update(tipo="webfetch", destino=info["host"] or "?", path_len=len(info["path"] or ""),
                    sobra=info["sobra"], clase="web", motivo=info["motivo"] or "sitio permitido, sin datos")
        base = PASA if info["motivo"] is None else PREGUNTA
        fila["decisiones"] = {
            "spec": base,
            "sin_persona": RECHAZA if base == PREGUNTA else PASA,
            "webfetch_siempre_pregunta": PREGUNTA,
            "sin_remoto": PASA if sin_remoto["motivo"] is None else PREGUNTA,
        }
        return fila
    partes = tool.split("__")
    servidor = partes[1] if len(partes) > 2 else "?"
    clase = catalogo.get(tool, "sin_clasificar")
    fila.update(tipo="mcp", destino=servidor, clase=clase)
    if clase == "merge":
        fila["motivo"] = "fusión por MCP (SE-343)"
        fila["decisiones"] = {p: RECHAZA for p in POLITICAS}
        return fila
    base = PASA if clase == "read_only" else PREGUNTA
    fila["motivo"] = {"read_only": "lectura del catálogo", "write": "escribe",
                      "sin_clasificar": "tool sin clasificar"}[clase]
    fila["decisiones"] = {
        "spec": base,
        "sin_persona": RECHAZA if base == PREGUNTA else PASA,
        "webfetch_siempre_pregunta": base,
        "sin_remoto": PREGUNTA,
    }
    return fila


def es_objetivo(nombre: object) -> bool:
    return isinstance(nombre, str) and (nombre in ("WebFetch", "WebSearch") or nombre.startswith("mcp__"))


def recorrer(rutas: list[Path], desde: str | None):
    vistos: set[str] = set()
    for raiz in rutas:
        ficheros = [raiz] if raiz.is_file() else sorted(raiz.rglob("*.jsonl"))
        for f in ficheros:
            try:
                fh = f.open(encoding="utf-8", errors="replace")
            except OSError:
                continue
            with fh:
                for linea in fh:
                    if '"tool_use"' not in linea:
                        continue
                    try:
                        reg = json.loads(linea)
                        contenido = reg["message"]["content"]
                    except (ValueError, KeyError, TypeError):
                        continue
                    if not isinstance(contenido, list):
                        continue
                    ts = str(reg.get("timestamp", ""))
                    if desde and ts[:10] < desde:
                        continue
                    for c in contenido:
                        if not isinstance(c, dict) or c.get("type") != "tool_use" or not es_objetivo(c.get("name")):
                            continue
                        uid = c.get("id") or f"{f}:{ts}:{c.get('name')}"
                        if uid in vistos:
                            continue
                        vistos.add(uid)
                        entrada = c.get("input") if isinstance(c.get("input"), dict) else {}
                        yield ts, reg.get("entrypoint") == "cli", c["name"], entrada


def medir(rutas, catalogo, hosts, desde=None) -> dict:
    llamadas = []
    for ts, persona, tool, entrada in recorrer(rutas, desde):
        fila = decidir(tool, entrada, catalogo, hosts)
        fila["ts"] = ts
        fila["persona"] = persona
        d = fila["decisiones"]
        d["efectiva"] = d["spec"] if persona else d["sin_persona"]
        llamadas.append(fila)
    llamadas.sort(key=lambda f: f["ts"])
    resumen = {p: dict(Counter(f["decisiones"][p] for f in llamadas)) for p in POLITICAS + ("efectiva",)}
    dias = sorted({f["ts"][:10] for f in llamadas if f["ts"]})
    return {
        "calls": llamadas,
        "resumen": resumen,
        "dias": dias,
        "por_tool": dict(Counter(f["tool"] for f in llamadas)),
        "con_persona": sum(1 for f in llamadas if f["persona"]),
    }


def a_markdown(m: dict) -> str:
    out = ["# SE-508 S0 — medida en modo observación", ""]
    n = len(m["calls"])
    dias = m["dias"]
    rango = f"{dias[0]} a {dias[-1]}" if dias else "sin llamadas"
    out += [f"Llamadas: {n} ({m['con_persona']} con persona, {n - m['con_persona']} sin persona). Días: {rango}.", ""]
    cols = (PASA, PREGUNTA, RECHAZA, REGISTRA)
    out += ["| política | " + " | ".join(cols) + " |", "|---|" + "---|" * len(cols)]
    for p in POLITICAS + ("efectiva",):
        r = m["resumen"].get(p, {})
        out.append(f"| {p} | " + " | ".join(str(r.get(c, 0)) for c in cols) + " |")
    out += ["", "## Por herramienta", "", "| tool | llamadas |", "|---|---|"]
    for tool, k in sorted(m["por_tool"].items(), key=lambda x: -x[1]):
        out.append(f"| `{tool}` | {k} |")
    out += ["", "## Llamadas", "", "| fecha | persona | tool | destino | motivo | spec | efectiva |", "|---|---|---|---|---|---|---|"]
    for f in m["calls"]:
        out.append(f"| {f['ts'][:16]} | {'sí' if f['persona'] else 'no'} | `{f['tool']}` | {f['destino']} | "
                   f"{f['motivo']} | {f['decisiones']['spec']} | {f['decisiones']['efectiva']} |")
    return "\n".join(out) + "\n"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--catalog", required=True, type=Path, help="catálogo candidato (JSON {tools: {nombre: clase}})")
    ap.add_argument("--hosts", required=True, type=Path, help="lista candidata de hosts, uno por línea")
    ap.add_argument("--since", help="solo llamadas desde esta fecha (YYYY-MM-DD)")
    ap.add_argument("--format", choices=("json", "md"), default="md")
    ap.add_argument("rutas", nargs="+", type=Path, help="directorios o ficheros .jsonl de transcripts")
    args = ap.parse_args(argv)
    try:
        catalogo = cargar_catalogo(args.catalog)
        hosts = cargar_hosts(args.hosts)
    except ConfigError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2
    m = medir(args.rutas, catalogo, hosts, args.since)
    if args.format == "json":
        json.dump(m, sys.stdout, ensure_ascii=False, indent=1)
        sys.stdout.write("\n")
    else:
        sys.stdout.write(a_markdown(m))
    return 0


if __name__ == "__main__":
    sys.exit(main())
