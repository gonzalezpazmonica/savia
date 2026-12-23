"""Shield daemon: EMAIL_RE no debe ser vulnerable a ReDoS (CodeQL py/polynomial-redos)
y debe detectar exactamente lo mismo que la expresión anterior."""
import importlib.util
import itertools
import pathlib
import random
import re
import time
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("shield_daemon", ROOT / "scripts" / "savia-shield-daemon.py")
daemon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(daemon)

OLD = re.compile(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+')
NEW = daemon.EMAIL_RE
THRESHOLD_S = 0.5
N = 30000
REPS = 5


def _time(rx, s):
    t = time.perf_counter()
    rx.search(s)
    return time.perf_counter() - t


def _cpu_time(rx, s):
    # CPU del proceso: no cuenta la espera del planificador en máquinas cargadas.
    t = time.process_time()
    rx.search(s)
    return time.process_time() - t


class ShieldEmailRedosTest(unittest.TestCase):
    def test_adversarial_input_is_fast_with_new_regex(self):
        for s in ("%" * N, "a" * N, "." * N, "%" * N + "@", "a@" + "a" * N, "a@" + "a-" * N):
            self.assertLess(_time(NEW, s), THRESHOLD_S, s[:5])

    def test_old_regex_is_quadratic_on_same_input(self):
        # Reproduce el defecto midiendo crecimiento, no segundos: con 4 veces más
        # entrada, lo lineal tarda ~4 veces más y lo cuadrático ~16.
        # Se alternan los dos tamaños para que un cambio de carga afecte a ambos.
        small_s, big_s = "%" * (N // 6), "%" * (4 * N // 6)
        small, big = [], []
        for _ in range(REPS):
            small.append(_cpu_time(OLD, small_s))
            big.append(_cpu_time(OLD, big_s))
        small, big = min(small), min(big)
        self.assertGreater(big / small, 8)

    def test_quadratic_detection_does_not_depend_on_machine_speed(self):
        # Reloj 4 veces más lento en avanzar = máquina 4 veces más rápida.
        real = time.process_time
        with mock.patch.object(time, "process_time", lambda: real() / 4):
            self.test_old_regex_is_quadratic_on_same_input()

    def test_quadratic_detection_ignores_wall_clock(self):
        # Con carga, el reloj de pared mide la espera del planificador: aquí cada
        # intervalo vale 1 sea cual sea la entrada. La medida no puede leerlo.
        ticks = itertools.count()
        with mock.patch.object(time, "perf_counter", lambda: next(ticks)):
            self.test_old_regex_is_quadratic_on_same_input()

    def test_quadratic_detection_survives_load_change_between_sizes(self):
        # Carga que afloja a mitad de la medida: las primeras REPS medidas (dos
        # lecturas de reloj cada una) salen 4 veces más lentas.
        def loaded(real, calls):
            return lambda: real() * (4 if next(calls) < 2 * REPS else 1)

        with mock.patch.object(time, "perf_counter", loaded(time.perf_counter, itertools.count())), \
             mock.patch.object(time, "process_time", loaded(time.process_time, itertools.count())):
            self.test_old_regex_is_quadratic_on_same_input()

    def test_mask_adversarial_input_under_threshold(self):
        daemon.ner = None
        t = time.perf_counter()
        daemon.mask("%" * N)
        self.assertLess(time.perf_counter() - t, 2.0)

    def test_positive_detections(self):
        for s in ("a@b.co", "x.y+z%q@d-1.example.org", "texto juan@acme.com fin", "@@a@b.c", "-@a.b", "%@a.b"):
            self.assertTrue(NEW.search(s), s)

    def test_negative_detections(self):
        for s in ("", "@a.b", "a@b", "a@.b", "a@b.", "a @b.c", " @a.b", "a@-", "a@b..c", "sin arroba.com"):
            self.assertIsNone(NEW.search(s), s)
            self.assertIsNone(OLD.search(s), s)

    def test_equivalent_to_old_on_random_inputs(self):
        rnd = random.Random(1818)
        alphabet = "ab9._%+- @@.-é,\n"
        for _ in range(20000):
            s = "".join(rnd.choice(alphabet) for _ in range(rnd.randint(0, 14)))
            self.assertEqual(bool(NEW.search(s)), bool(OLD.search(s)), repr(s))


if __name__ == "__main__":
    unittest.main()
