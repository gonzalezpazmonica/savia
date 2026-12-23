#!/usr/bin/env python3
"""Append regeneration output without following links below the workspace."""
import os
import shutil
import stat
import sys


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
            shutil.copyfileobj(sys.stdin.buffer, log)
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
