import unittest
import tempfile
from pathlib import Path
from unittest.mock import patch

from zeroclaw.host import nctalk, gdrive_sync, llm_backend


class TransportTests(unittest.TestCase):
    def test_remote_http_never_sends_credentials(self):
        cfg = {"NC_URL": "http://remote.example", "NC_USER": "user", "NC_PASS": "secret", "NC_TALK_TOKEN_MONICA": "room"}
        with patch.object(nctalk, "_load_config", return_value=cfg), patch.object(nctalk.urllib.request, "urlopen") as request:
            self.assertFalse(nctalk.send_message("hello"))
            self.assertEqual(nctalk.read_messages(), [])
            self.assertEqual(nctalk.wait_for_message(last_id=7), ([], 7))
            request.assert_not_called()

    def test_url_policy(self):
        for url in ("http://localhost", "http://localhost:8080", "https://remote.example"):
            with self.subTest(url=url):
                self.assertTrue(nctalk._valid_url(url))
        for url in ("http://localhost.evil", "http://user@localhost", "ftp://localhost", "https://", "http://remote.example"):
            with self.subTest(url=url):
                self.assertFalse(nctalk._valid_url(url))

    def test_drive_timeout_is_forwarded(self):
        with patch.object(llm_backend, "execute", return_value="ok") as execute:
            self.assertEqual(gdrive_sync._llm_cmd("upload", timeout=60), "ok")
            execute.assert_called_once_with("upload", timeout=60)

    def test_drive_ambiguous_response_is_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(gdrive_sync, "SYNC_FILES", ["CLAUDE.md"]), patch.object(gdrive_sync, "_llm_cmd", return_value="No pude subir el archivo"), patch.object(gdrive_sync, "SYNC_LOG", str(Path(tmp) / "sync.log")):
                self.assertEqual(gdrive_sync.sync()["failed"], 1)
