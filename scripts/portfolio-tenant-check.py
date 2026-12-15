#!/usr/bin/env python3
"""Reject portfolio scans unless every declaration belongs to one tenant."""
import re
import sys
from pathlib import Path

try:
    root = Path(sys.argv[1])
    paths = sorted(root.glob('*/deps.yaml'))
    if len(sys.argv) > 2:
        paths.append(Path(sys.argv[2]))
    tenants = set()
    for path in paths:
        content = path.read_text(encoding='utf-8')
        fields = re.findall(r'^tenant:[^\n]*', content, re.MULTILINE)
        if len(fields) != 1:
            raise ValueError(f'{path}: expected exactly one tenant')
        match = re.fullmatch(r"tenant:[ \t]*(?:\"([a-z0-9]+(?:-[a-z0-9]+)*)\"|'([a-z0-9]+(?:-[a-z0-9]+)*)'|([a-z0-9]+(?:-[a-z0-9]+)*))[ \t]*(?:#.*)?", fields[0])
        if not match:
            raise ValueError(f'{path}: invalid tenant')
        tenants.add(next(group for group in match.groups() if group is not None))
    if len(tenants) > 1:
        raise ValueError('mixed tenants in portfolio')
except (OSError, UnicodeError, ValueError) as exc:
    print(f'ERROR: {exc}', file=sys.stderr)
    sys.exit(2)
