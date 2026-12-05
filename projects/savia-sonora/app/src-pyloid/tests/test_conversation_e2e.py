"""SE-537 S1+S2+S3 / SE-538 S2 — conversación de punta a punta con la sesión falsa.

Mismo montaje que test_conversation_integration (controlador real, sesión
FALSA en un proceso real, voz TtsCore + DeterministicEngine, sumidero falso).
Whisper no se carga: la transcripción devuelve un texto simulado.

Cubre lo que cablea la rama de conversación sobre S3:
* «Parar trabajo» confirmado calla la voz de Savia (interrupt_speech del
  coordinador) y corta el turno sin matar el proceso, sin gancho manual;
* la frase fija sin red se dice con voz si el motor está y siempre llega
  como texto a la vista;
* el recorrido completo: pulsar, hablar, respuesta por partes, primera frase
  sonando, interrumpir, parar trabajo y quedarse sin red.
"""

from services.conversation.claude_session import OFFLINE_TEXT
from services.conversation.speech_engine import DeterministicEngine
from services.settings import Settings

from tests.test_conversation_integration import (  # noqa: F401 — fixtures
    db,
    fake_log,
    make_rig,
    wait_for,
)


def said(rig):
    with rig.lock:
        return [e[1] for e in rig.timeline if e[0] == "say"]


def received_types(fake_log):
    import json
    out = []
    for line in fake_log.read_text().splitlines():
        msg = json.loads(line).get("received")
        if msg is not None:
            out.append((msg.get("type"), (msg.get("request") or {}).get("subtype")))
    return out


class TestStopWorkSilencesVoice:
    def test_confirmed_stop_cuts_sounding_voice_and_turn(self, make_rig, fake_log):
        rig = make_rig(transcript="LARGO FRASES cuenta")
        rig.talk()
        assert wait_for(lambda: rig.core is not None and rig.core.pending == ["Primera frase."])
        assert rig.core.step()  # suena la primera frase
        pid = rig.session.pid

        result = rig.ctrl.request_cancel_execution(confirmed=True)

        assert result == {"cancelled": True}
        assert rig.ui("speech-interrupted"), rig.timeline
        assert rig.core.pending == []
        assert wait_for(lambda: rig.ui("execution-cancelled"))
        cut = rig.index(lambda e: e[0] == "ui" and e[1] == "speech-interrupted")
        requested = rig.index(lambda e: e[0] == "ui" and e[1] == "execution-cancel-requested")
        assert cut < requested  # primero calla, luego para el trabajo
        assert rig.session.is_alive() and rig.session.pid == pid
        # Nada del turno cortado vuelve a sonar.
        assert rig.core.step() is False
        assert ("control_request", "interrupt") in received_types(fake_log)

    def test_unconfirmed_stop_keeps_voice(self, make_rig):
        rig = make_rig(transcript="LARGO FRASES cuenta")
        rig.talk()
        assert wait_for(lambda: rig.core is not None and rig.core.pending == ["Primera frase."])
        assert rig.ctrl.request_cancel_execution(confirmed=False)["cancelled"] is False
        assert rig.ui("speech-interrupted") == []
        assert rig.core.pending == ["Primera frase."]
        assert rig.session.interrupt() is True  # cierra el turno largo

    def test_explicit_hook_still_runs(self, make_rig):
        rig = make_rig(transcript="LARGO FRASES cuenta")
        hook = []
        rig.ctrl.set_speech_interrupter(lambda: hook.append(True))
        rig.talk()
        assert wait_for(lambda: rig.core is not None and rig.core.pending == ["Primera frase."])
        assert rig.ctrl.request_cancel_execution(confirmed=True)["cancelled"] is True
        assert hook == [True]
        assert rig.ui("speech-interrupted")


class TestOfflinePhraseSpoken:
    def test_offline_phrase_is_spoken_and_shown(self, make_rig):
        rig = make_rig(transcript="SINRED hola")
        rig.talk()
        assert wait_for(lambda: rig.finished())
        offline = rig.ui("session-offline")
        assert offline and offline[0]["text"] == OFFLINE_TEXT
        assert said(rig).count(OFFLINE_TEXT) == 1
        while rig.core.step():
            pass
        assert [p["text"] for p in rig.ui("speech-started")] == [OFFLINE_TEXT]

    def test_offline_phrase_shown_when_voice_is_broken(self, make_rig):
        rig = make_rig(transcript="SINRED hola", engine=DeterministicEngine(fail_on="conexión"))
        rig.talk()
        assert wait_for(lambda: rig.finished())
        while rig.core.step():
            pass
        assert rig.ui("session-offline")[0]["text"] == OFFLINE_TEXT
        assert rig.ui("speech-unavailable")
        assert rig.ui("speech-started") == []
        assert rig.sink.blocks == []

    def test_offline_phrase_shown_when_voice_process_cannot_start(self, make_rig):
        rig = make_rig(transcript="SINRED hola")

        def broken(emit):
            raise OSError("spawn failed")

        rig.ctrl._speech_worker_factory = broken
        rig.talk()
        assert wait_for(lambda: rig.finished())
        assert rig.ui("session-offline")[0]["text"] == OFFLINE_TEXT
        assert rig.ui("speech-unavailable")

    def test_offline_without_session_is_spoken_too(self, make_rig):
        rig = make_rig(transcript="hola")
        rig.session.stop()
        rig.ctrl._conversation_session = None
        rig.ctrl.settings_service.get_settings = lambda: Settings(conversation_workspace_dir="")
        rig.talk()
        offline = rig.ui("session-offline")
        assert offline and offline[0]["text"] == OFFLINE_TEXT
        assert said(rig) == [OFFLINE_TEXT]


class TestEndToEnd:
    def test_press_talk_stream_speak_interrupt_stop_offline(
        self, make_rig, tmp_path, monkeypatch, fake_log
    ):
        gate = tmp_path / "gate"
        monkeypatch.setenv("FAKE_CLAUDE_GATE", str(gate))
        rig = make_rig(transcript="FRASES cuéntame algo")

        # 1. Pulsar y hablar: aviso visible de envío y texto de Whisper simulado.
        rig.press(("alt", "win"))
        assert rig.ui("listen-start")[0]["notice"] == "esto se envía a tu sesión de Claude"
        rig.release(("alt", "win"))
        assert rig.transcription.transcribe.called

        # 2. Respuesta por partes; la primera frase suena antes del final.
        assert wait_for(lambda: rig.core is not None and rig.core.pending == ["Primera frase."])
        assert rig.finished() == []
        assert rig.core.step()
        assert rig.ui("speech-started")[0]["text"] == "Primera frase."
        pid = rig.session.pid

        # 3. Interrumpir hablando otra vez: calla la voz, el turno sigue.
        rig.transcription.transcribe.return_value = "LARGO FRASES sigue"
        rig.press(("alt", "win"))
        assert rig.ui("speech-interrupted")
        assert rig.core.pending == []
        gate.write_text("ok")
        assert wait_for(lambda: rig.finished())
        assert rig.finished()[0]["is_error"] is False
        assert rig.ui("execution-cancelled") == []
        assert len(rig.ui("text-delta")) >= 3  # llegó por partes

        # 4. Soltar envía el segundo turno (largo); su primera frase suena.
        rig.release(("alt", "win"))
        assert wait_for(lambda: len(rig.ui("turn-started")) == 2)
        assert wait_for(lambda: rig.core.pending == ["Primera frase."])
        assert rig.core.step()

        # 5. Parar trabajo confirmado: calla la voz y corta el turno; proceso vivo.
        cuts = len(rig.ui("speech-interrupted"))
        assert rig.ctrl.request_cancel_execution(confirmed=True) == {"cancelled": True}
        assert len(rig.ui("speech-interrupted")) == cuts + 1
        assert wait_for(lambda: rig.ui("execution-cancelled"))
        assert rig.session.is_alive() and rig.session.pid == pid
        assert rig.core.step() is False

        # 6. Sin red: frase fija como texto y con voz.
        rig.transcription.transcribe.return_value = "SINRED otra"
        rig.talk()
        assert wait_for(lambda: rig.ui("session-offline"))
        assert rig.ui("session-offline")[0]["text"] == OFFLINE_TEXT
        assert wait_for(lambda: len(rig.finished()) == 3)
        while rig.core.step():
            pass
        assert rig.ui("speech-started")[-1]["text"] == OFFLINE_TEXT

        # Solo turnos y el interrupt de «Parar trabajo» llegaron a la sesión.
        sent = received_types(fake_log)
        assert [t for t in sent if t[0] == "user"] == [("user", None)] * 3
        assert [t for t in sent if t[0] != "user"] == [("control_request", "interrupt")]
