#!/usr/bin/env python3
"""Append regeneration output without following links below the workspace."""
import codecs
import os
import stat
import sys

# C0 y C1 salvo tabulador y salto de línea. U+DC80-U+DC9F son los bytes 0x80-0x9F
# sueltos (C1 de 8 bits) tal como los entrega surrogateescape.
CONTROLES = dict.fromkeys(
    c for c in (*range(0x20), *range(0x80, 0xA0), *range(0xDC80, 0xDCA0)) if c not in (0x09, 0x0A)
)


def copy_without_controls(source, target):
    """Copia la salida sin caracteres de control; el resto queda byte a byte."""
    decoder = codecs.getincrementaldecoder("utf-8")("surrogateescape")
    while True:
        chunk = source.read(65536)
        text = decoder.decode(chunk, final=not chunk)
        target.write(text.translate(CONTROLES).encode("utf-8", "surrogateescape"))
        if not chunk:
            return


def main():
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    descriptors = []
    try:
        # La raíz la elige quien abre el proyecto y puede ser un enlace; lo que cuelga de ella, no.
        root = os.open(os.path.realpath(sys.argv[1]), flags)
        descriptors.append(root)
        parent = root
        for component in ("output", "agent-runs"):
            try:
                os.mkdir(component, dir_fd=parent)
            except FileExistsError:
                pass
            parent = os.open(component, flags, dir_fd=parent)
            descriptors.append(parent)
        fd = os.open("agents-md-regen.log", os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=parent)
        with os.fdopen(fd, "wb") as log:
            info = os.fstat(log.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                raise OSError("log is not a regular file")
            copy_without_controls(sys.stdin.buffer, log)
    except (OSError, IndexError) as error:
        print(f"agents-md: cannot write log: {error}", file=sys.stderr)
        # Vaciar la entrada: si se cierra la tubería, el generador muere a medias y trunca AGENTS.md.
        while sys.stdin.buffer.read(65536):
            pass
        return 1
    finally:
        for fd in reversed(descriptors):
            os.close(fd)
    return 0


if __name__ == "__main__":
    sys.exit(main())
