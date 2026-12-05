"""P2-1 de la revisión de seguridad de la PR #1672 (paridad con OpenCode).

El matcher de globs ya no retrocede, pero cada carácter recorre todas las posiciones del patrón: sin
tope, `"a*"×20000` contra un nombre largo tarda segundos. Un patrón de más de 512 átomos se rechaza
con INVALID_EVENT (la puerta deniega: fallo cerrado), igual que en el puerto TS.
"""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts/dual-cli"))
import shell_targets
from protocol import ProtocolError


class GlobAtomCapTest(unittest.TestCase):
    def test_512_atoms_accepted_513_rejected(self):
        self.assertTrue(shell_targets._rx("a" * 512).fullmatch("a" * 512))
        with self.assertRaises(ProtocolError):
            shell_targets._rx("a" * 513)

    def test_consecutive_stars_are_one_atom(self):
        self.assertTrue(shell_targets._rx("*" * 4000 + ".sh").fullmatch("x.sh"))

    def test_hostile_pairs_rejected(self):
        with self.assertRaises(ProtocolError):
            shell_targets._rx("a*" * 20000)
        with self.assertRaises(ProtocolError):
            shell_targets._rx("a*" * 257)
        self.assertTrue(shell_targets._rx("a*" * 256).fullmatch("a" * 300))


if __name__ == "__main__":
    unittest.main()
