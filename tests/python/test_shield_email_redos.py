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

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("shield_daemon", ROOT / "scripts" / "savia-shield-daemon.py")
daemon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(daemon)

OLD = re.compile(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+')
NEW = daemon.EMAIL_RE
# Se compara el tiempo con N y con 2N, sin segundos absolutos: lo lineal da ~2 y
# lo cuadrático ~4. Tiempo de CPU para que la carga de la máquina no cuente.
MAX_LINEAR_GROWTH = 3.0
N = 30000
REPS = 5


def _cpu_time(fn, s):
    t = time.process_time()
    fn(s)
    return time.process_time() - t


def _growth(fn, make, n):
    """Coste con 2n dividido por coste con n (mejor de 5, alternando tamaños)."""
    small, big = make(n), make(2 * n)
    samples = [(_cpu_time(fn, small), _cpu_time(fn, big)) for _ in range(REPS)]
    return min(b for _, b in samples) / min(a for a, _ in samples)


class ShieldEmailRedosTest(unittest.TestCase):
    def test_adversarial_input_is_linear_with_new_regex(self):
        for make in (lambda n: "%" * n, lambda n: "a" * n, lambda n: "." * n, lambda n: "%" * n + "@",
                     lambda n: "a@" + "a" * n, lambda n: "a@" + "a-" * n):
            # 200000: con menos, la búsqueda lineal dura muy poco para medirla.
            self.assertLess(_growth(NEW.search, make, 200000), MAX_LINEAR_GROWTH, make(3))

    def test_old_regex_is_quadratic_on_same_input(self):
        self.assertGreater(_growth(OLD.search, lambda n: "%" * n, N // 6), MAX_LINEAR_GROWTH)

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

    def test_mask_adversarial_input_is_linear(self):
        daemon.ner = None
        self.assertLess(_growth(daemon.mask, lambda n: "%" * n, N), MAX_LINEAR_GROWTH)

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
