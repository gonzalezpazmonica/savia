"""Las suites WiFi de ZeroClaw conviven en un mismo proceso (revisión r1, P2-2)."""
import pathlib
import subprocess
import sys
import unittest


HERE = pathlib.Path(__file__).resolve().parent
SUITES = ("test_wifi_server", "test_zeroclaw_wifi_server_bind",
          "test_zeroclaw_wifi_server_poll", "test_zeroclaw_wifi_codex")


class UnSoloProcesoTests(unittest.TestCase):
    def test_suites_wifi_en_un_solo_proceso(self):
        done = subprocess.run([sys.executable, "-m", "unittest", *SUITES],
                              cwd=HERE, capture_output=True, text=True, timeout=120)
        self.assertEqual(done.returncode, 0, done.stderr[-3000:])


if __name__ == "__main__":
    unittest.main()
