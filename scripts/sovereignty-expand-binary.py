#!/usr/bin/env python3
"""sovereignty-expand-binary.py <fichero>: anade al final del fichero el contenido
descomprimido de los contenedores que reconoce (zip/docx/xlsx/pptx/jar, PDF con
FlateDecode, gzip/bz2/xz), para que el escaneo de credenciales del pre-commit
vea lo que un grep sobre los bytes comprimidos no puede ver.

Salida: 0 = inspeccionado (o sin contenedor); 2 = contenedor que no se puede
inspeccionar (corrupto, cifrado, demasiado grande o demasiado anidado): el
llamador debe bloquear, no dejar pasar.
"""
import bz2, gzip, io, lzma, re, sys, zipfile, zlib

MAX_TOTAL = 64 * 1024 * 1024
MAX_DEPTH = 3
total = 0


class Uninspectable(Exception):
    pass


def account(n):
    global total
    total += n
    if total > MAX_TOTAL:
        raise Uninspectable("demasiado grande")


def expand(data, depth, out):
    if depth > MAX_DEPTH:
        raise Uninspectable("demasiado anidado")
    if data[:4] == b"PK\x03\x04" or data[:4] == b"PK\x05\x06":
        try:
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                for info in z.infolist():
                    if info.is_dir():
                        continue
                    if info.flag_bits & 0x1:
                        raise Uninspectable("zip cifrado")
                    account(info.file_size)
                    member = z.read(info)
                    out.append(member)
                    expand(member, depth + 1, out)
        except Uninspectable:
            raise
        except Exception as exc:  # BadZipFile, NotImplementedError, RuntimeError...
            raise Uninspectable(str(exc))
    elif data[:5] == b"%PDF-":
        for m in re.finditer(rb"stream\r?\n(.*?)\r?\nendstream", data, re.S):
            try:
                dec = zlib.decompressobj().decompress(m.group(1), MAX_TOTAL)
            except zlib.error:
                continue  # stream sin Flate (texto o imagen cruda): ya lo ve el grep
            account(len(dec))
            out.append(dec)
    elif data[:2] == b"\x1f\x8b":
        try:
            dec = gzip.decompress(data)
        except Exception as exc:
            raise Uninspectable(str(exc))
        account(len(dec)); out.append(dec); expand(dec, depth + 1, out)
    elif data[:3] == b"BZh":
        try:
            dec = bz2.decompress(data)
        except Exception as exc:
            raise Uninspectable(str(exc))
        account(len(dec)); out.append(dec); expand(dec, depth + 1, out)
    elif data[:6] == b"\xfd7zXZ\x00":
        try:
            dec = lzma.decompress(data)
        except Exception as exc:
            raise Uninspectable(str(exc))
        account(len(dec)); out.append(dec); expand(dec, depth + 1, out)


def main():
    path = sys.argv[1]
    with open(path, "rb") as fh:
        data = fh.read()
    out = []
    try:
        expand(data, 0, out)
    except Uninspectable as exc:
        print("no inspeccionable: %s" % exc, file=sys.stderr)
        return 2
    if out:
        with open(path, "ab") as fh:
            for chunk in out:
                fh.write(b"\n")
                fh.write(chunk)
    return 0


if __name__ == "__main__":
    sys.exit(main())
