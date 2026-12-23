#!/usr/bin/env python3
"""Parser estricto de config/sensitive-paths.yaml, compartido por el hook y el pre-commit.

Uso: sensitive-registry.py REGISTRO
Salida: una línea «NIVEL<TAB>patrón» (NIVEL = N4, N3, N2 o ALLOW).
Sale 1 sin salida útil si falta PyYAML, el fichero no se puede leer, el YAML es inválido,
hay claves duplicadas o el esquema no es el esperado.
"""
import sys


def load(path):
    import yaml

    class UniqueLoader(yaml.SafeLoader):
        pass

    def mapping(loader, node, deep=False):
        result = {}
        for key_node, value_node in node.value:
            key = loader.construct_object(key_node, deep=deep)
            if key in result:
                raise ValueError("clave duplicada")
            result[key] = loader.construct_object(value_node, deep=deep)
        return result

    UniqueLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)
    with open(path, encoding="utf-8") as source:
        return yaml.load(source, Loader=UniqueLoader)


def records(config):
    found = []
    for level in ("N4", "N3", "N2"):
        paths = config["levels"][level]["paths"]
        if not isinstance(paths, list) or (level != "N2" and not paths):
            raise ValueError("lista de rutas inválida: " + level)
        found.extend((level, path) for path in paths)
    allow = config["allowlist"]["paths"]
    if not isinstance(allow, list):
        raise ValueError("allowlist inválida")
    found.extend(("ALLOW", path) for path in allow)
    for _, path in found:
        if not isinstance(path, str) or not path.strip() or "\0" in path or "\n" in path:
            raise ValueError("patrón inválido")
    return found


if __name__ == "__main__":
    try:
        out = "".join(level + "\t" + path + "\n" for level, path in records(load(sys.argv[1])))
        sys.stdout.buffer.write(out.encode())
    except Exception as exc:
        print("RUTAS SENSIBLES: registro inválido o ilegible: " + str(exc), file=sys.stderr)
        sys.exit(1)
