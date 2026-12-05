from typing import Optional, Callable
import threading
import os
import base64

from services.database import DatabaseService
from services.settings import SettingsService, settings_to_rpc, rpc_to_settings_kwargs
from services.audio import AudioService
from services.transcription import TranscriptionService
from services.hotkey import HotkeyService
from services.clipboard import ClipboardService
from services.dictation import DictationPipeline
from services.conversation.claude_session import OFFLINE_TEXT, ClaudeSession
from services.conversation.pipeline import ConversationPipeline
from services.conversation.speech_engine import MODEL_MISSING
from services.conversation.store import ConversationStore
from services.conversation.tts_worker import SpeechCoordinator, TtsWorkerProcess
from services.recording.controller import MeetingsController
from services.logger import info, error, debug, warning, exception
from services.gpu import is_cuda_available, get_gpu_name, get_cuda_compute_types, validate_device_setting, get_cudnn_status, reset_cuda_cache, has_nvidia_gpu
from services.cudnn_downloader import download_cudnn, is_cuda_libs_installed, get_download_size_mb, get_download_progress, clear_cuda_dir
from services.hotkey import are_hotkeys_conflicting


class SettingsRejected(ValueError):
    """A settings update that would leave the conversation broken. Nothing is
    written; the message is shown to the person as is (SE-537 #1682 P2-2/P2-3)."""


_HOTKEY_KEYS = ("hold_hotkey", "hold_hotkey_enabled", "toggle_hotkey", "toggle_hotkey_enabled",
                "conversation_hotkey", "conversation_hotkey_enabled")


def check_settings_update(current, mapped: dict) -> None:
    """Reject, before writing, what would not work.

    * An enabled conversation hotkey equal to an enabled dictation one:
      `HotkeyService.conversation_enabled()` would turn it off silently while
      the window shows it on. Same rule as the service: only enabled hotkeys
      count, and turning the conversation off is always allowed.
    * A Savia directory that is not an absolute path to an existing folder
      with `.claude/`: the session would only fail on the first turn. Empty
      clears it.
    """
    if any(k in mapped for k in _HOTKEY_KEYS):
        def value(key):
            return mapped[key] if mapped.get(key) is not None else getattr(current, key)

        conversation = value("conversation_hotkey")
        if value("conversation_hotkey_enabled") and conversation:
            for mode, prefix in (("Hold Mode", "hold"), ("Toggle Mode", "toggle")):
                if value(f"{prefix}_hotkey_enabled") and are_hotkeys_conflicting(
                    conversation, value(f"{prefix}_hotkey")
                ):
                    raise SettingsRejected(
                        f"El atajo de conversación choca con el de {mode}: "
                        "cambia uno de los dos o apaga uno antes"
                    )

    workspace = mapped.get("conversation_workspace_dir")
    if workspace:
        if not os.path.isabs(workspace):
            raise SettingsRejected(f"Directorio de Savia: tiene que ser una ruta absoluta ({workspace})")
        if not os.path.isdir(workspace):
            raise SettingsRejected(f"Directorio de Savia: no existe la carpeta {workspace}")
        if not os.path.isdir(os.path.join(workspace, ".claude")):
            raise SettingsRejected(
                f"Directorio de Savia: {workspace} no tiene .claude/; elige la carpeta donde abres Claude Code con Savia"
            )


class AppController:
    def __init__(self):
        # Initialize services
        self.db = DatabaseService()
        self.settings_service = SettingsService(self.db)
        self.audio_service = AudioService()
        self.transcription_service = TranscriptionService()
        self.hotkey_service = HotkeyService()
        self.clipboard_service = ClipboardService()
        self.dictation = DictationPipeline(
            settings_service=self.settings_service,
            transcription_service=self.transcription_service,
            clipboard_service=self.clipboard_service,
            db=self.db,
            audio_service=self.audio_service,
            is_model_loaded=lambda: self._model_loaded,
            is_model_loading=lambda: self._model_loading,
        )

        # Meetings feature — its own self-contained controller. Constructed
        # after the shared services it depends on. See services/recording/.
        self._meetings_event_emitter: Optional[Callable[[str, dict], None]] = None
        self.meetings = MeetingsController(
            db=self.db,
            settings_service=self.settings_service,
            transcription_service=self.transcription_service,
            data_root=self.db.db_path.parent,
            event_emitter=lambda name, payload: (
                self._meetings_event_emitter(name, payload)
                if self._meetings_event_emitter is not None
                else None
            ),
        )

        # Model loading state
        self._model_loaded = False
        self._model_loading = False

        # Shutdown is wired from both QApplication.aboutToQuit and the
        # post-app.run() path in main.py; this guard makes a second call a
        # no-op instead of double-stopping the hotkey listener.
        self._shutdown_done = False

        # Popup enabled state (disabled during onboarding)
        self._popup_enabled = True

        # Callbacks for UI
        self._on_recording_start: Optional[Callable[[], None]] = None
        self._on_recording_stop: Optional[Callable[[], None]] = None
        self._on_transcription_complete: Optional[Callable[[str], None]] = None
        self._on_amplitude: Optional[Callable[[float], None]] = None
        self._on_error: Optional[Callable[[str], None]] = None

        # Conversation with the Claude session (SE-537). Created lazily on the
        # first turn from the configured workspace directory.
        self._conversation_session: Optional[ClaudeSession] = None
        self._conversation_session_error: Optional[str] = None
        self._conversation_event_emitter: Optional[Callable[[str, dict], None]] = None
        self._conversation_lock = threading.Lock()
        # Savia's voice (SE-537 S2): sentence queue in its own process, fed by
        # the session's text-delta. Created on first use; None = not yet.
        self._speech: Optional[SpeechCoordinator] = None
        self._speech_worker_factory: Callable = self._default_speech_worker
        self._speech_interrupter: Optional[Callable[[], None]] = None

        # Setup hotkey callbacks
        self.hotkey_service.set_callbacks(
            on_activate=self._handle_hotkey_activate,
            on_deactivate=self._handle_hotkey_deactivate,
        )
        self.hotkey_service.set_conversation_callbacks(
            on_start=self._handle_conversation_start,
            on_end=self._handle_conversation_end,
        )

        # Setup audio amplitude callback
        self.audio_service.set_amplitude_callback(self._handle_amplitude)

    def set_ui_callbacks(
        self,
        on_recording_start: Callable[[], None] = None,
        on_recording_stop: Callable[[], None] = None,
        on_transcription_complete: Callable[[str], None] = None,
        on_amplitude: Callable[[float], None] = None,
        on_error: Callable[[str], None] = None,
    ):
        self._on_recording_start = on_recording_start
        self._on_recording_stop = on_recording_stop
        self._on_transcription_complete = on_transcription_complete
        self._on_amplitude = on_amplitude
        self._on_error = on_error

    def set_meetings_event_emitter(self, emitter: Callable[[str, dict], None]) -> None:
        """Called from main.py once the popup-event signal pathway is ready.
        Routes meeting transcribe/summarize/recording-state events to the frontend."""
        self._meetings_event_emitter = emitter

    def set_conversation_event_emitter(self, emitter: Callable[[str, dict], None]) -> None:
        """Route conversation events (turn-started, text-delta, ...) to the UI."""
        self._conversation_event_emitter = emitter

    def initialize(self):
        """Initialize the app - load model and start hotkey listener."""
        settings = self.settings_service.get_settings()

        # Set initial microphone
        mic_id = settings.microphone if settings.microphone >= 0 else None
        self.audio_service.set_device(mic_id)

        # Meetings: sweep any recordings that were left in 'recording' / 'paused' state
        # from a previous unclean shutdown. Audio files survive; we just relink them
        # and queue transcription so the user doesn't silently lose hours of audio.
        try:
            recovered = self.meetings.recover_unfinished()
            if recovered:
                info(f"Recovered {len(recovered)} unfinished recording(s) from previous session")
        except Exception as exc:
            warning(f"Meetings recovery sweep failed: {exc}")

        self._load_whisper_at_startup(settings)

        # Configure hotkey service with settings
        self.hotkey_service.configure(
            hold_hotkey=settings.hold_hotkey,
            hold_enabled=settings.hold_hotkey_enabled,
            toggle_hotkey=settings.toggle_hotkey,
            toggle_enabled=settings.toggle_hotkey_enabled,
            conversation_hotkey=settings.conversation_hotkey,
            conversation_enabled=settings.conversation_hotkey_enabled,
        )

        # Start hotkey listener
        self.hotkey_service.start()

        # Clean old history based on retention setting
        self.db.clear_old_history(settings.retention)

    # ------------------------------------------------------------------
    # Whisper at startup (SE-537 AC «caché fría»): only a cached model is
    # loaded. faster-whisper would otherwise download it from the network on
    # first load, without the person asking. The download stays an explicit
    # action in Ajustes; on_model_downloaded loads it afterwards.
    # ------------------------------------------------------------------

    def _is_whisper_cached(self, model_name: str) -> bool:
        from services.model_manager import get_model_manager
        return get_model_manager().is_model_cached(model_name)

    def _load_whisper(self, model_name: str, device: str) -> bool:
        self._model_loading = True
        try:
            info(f"Loading model: {model_name} on device: {device}...")
            # Cache only, like Kokoro: whatever is missing is never fetched.
            self.transcription_service.load_model(model_name, device, local_files_only=True)
            self._model_loaded = True
            info("Model loaded successfully!")
            return True
        except Exception as e:
            exception(f"Failed to load model: {e}")
            if self._on_error:
                self._on_error(f"Failed to load model: {e}")
            return False
        finally:
            self._model_loading = False

    def _load_whisper_at_startup(self, settings) -> None:
        if not self._is_whisper_cached(settings.model):
            self._whisper_missing = True
            warning(f"Whisper model '{settings.model}' not cached; not downloading")
            self._emit_model_missing(settings.model)
            return
        self._whisper_missing = False
        self._run_in_background(lambda: self._load_whisper(settings.model, settings.device))

    def _emit_model_missing(self, model_name: str) -> None:
        self._emit_conversation("model-missing", {
            "model": model_name,
            "message": f"{MODEL_MISSING}: descarga «{model_name}» en Ajustes",
        })

    def on_model_downloaded(self, model_name: str, success: bool) -> None:
        """A download finished (started by the person from Ajustes)."""
        settings = self.settings_service.get_settings()
        if not success or model_name != settings.model:
            return

        def load():
            if self._load_whisper(settings.model, settings.device):
                self._whisper_missing = False
                self._emit_conversation("model-ready", {"model": model_name})

        self._run_in_background(load)

    def shutdown(self):
        """Clean shutdown. Idempotent — wired from both QApplication.aboutToQuit
        and main.py's post-app.run() path, so it can fire twice on a normal exit."""
        if self._shutdown_done:
            return
        self._shutdown_done = True
        self.hotkey_service.stop()
        self._drop_conversation_session()
        self._drop_speech()
        # Stop any active meeting recording before tearing down. parec /
        # sounddevice hold PipeWire / PortAudio handles that, if leaked, can
        # corrupt the global audio routing graph (observed: Teams loses
        # inbound audio after a VoiceFlow wedge + window close). Failure is
        # tolerated — recover_unfinished() on the next startup will pick up
        # any partial recording.
        try:
            if self.meetings.recorder.get_state()["state"] != "idle":
                info("Shutdown: stopping active meeting recording")
                self.meetings.stop()
        except Exception as exc:
            warning(f"Shutdown: failed to stop active meeting: {exc}")
        self.transcription_service.unload_model()

    def _handle_hotkey_activate(self):
        """Called when hotkey is pressed."""
        # Don't activate during onboarding
        if not self._popup_enabled:
            debug("Hotkey ignored - popup disabled (onboarding)")
            return

        if self._on_recording_start:
            self._on_recording_start()
        self.audio_service.start_recording()

    def _handle_hotkey_deactivate(self):
        """Called when hotkey is released."""
        if self._on_recording_stop:
            self._on_recording_stop()

        # Get recorded audio
        audio = self.audio_service.stop_recording()

        if len(audio) == 0:
            warning("No audio recorded")
            return

        info(f"Recorded {len(audio)} samples")

        # Transcribe in background. The pipeline does the work; UI callbacks
        # stay here so the pipeline remains testable without them.
        def transcribe():
            try:
                text = self.dictation.run(audio)
                if self._on_transcription_complete:
                    self._on_transcription_complete(text)
            except Exception as e:
                exception(f"Transcription error: {e}")
                if self._on_error:
                    self._on_error(f"Transcription failed: {e}")
                # Still notify completion to reset UI state
                if self._on_transcription_complete:
                    self._on_transcription_complete("")

        self._run_in_background(transcribe)

    # ------------------------------------------------------------------
    # Conversation (SE-537 S1): hold the conversation hotkey, speak, release.
    # Transcribed locally; only the text goes to the Claude session. Never
    # pastes at the cursor and never touches the dictation history.
    # ------------------------------------------------------------------

    def _run_in_background(self, fn):
        threading.Thread(target=fn, daemon=True).start()

    def _conv_lock(self) -> threading.Lock:
        # Controllers built with __new__ in tests skip __init__; create lazily.
        return self.__dict__.setdefault("_conversation_lock", threading.Lock())

    def _emit_conversation(self, name: str, payload: Optional[dict] = None):
        emitter = self._conversation_event_emitter
        if emitter is not None:
            emitter(name, payload or {})

    def _on_session_event(self, name: str, payload: Optional[dict] = None):
        """Session emit: voice first (sentences queue as text arrives), then UI.

        The work indicator lives in the UI and only reads these session
        events; speech-* never reach this path.
        """
        try:
            # The offline phrase may be the first thing Savia ever says.
            wants_voice = name in ("turn-started", "session-offline")
            speech = self._get_speech() if wants_voice else self.__dict__.get("_speech")
            if speech is not None:
                speech.on_session_event(name, payload)
        except Exception as e:  # noqa: BLE001 — a voice bug must never hide the text
            exception(f"Speech feed error: {e}")
        store = self.__dict__.get("_conversation_store")
        if store is not None:
            try:
                store.on_session_event(name, payload)
            except Exception as e:  # noqa: BLE001 — saving must never block the turn
                exception(f"Conversation store error: {e}")
        self._emit_conversation(name, payload)

    def _on_speech_event(self, name: str, payload: Optional[dict] = None):
        """Worker emit: track speaking state, then UI (speech-level → mouth)."""
        speech = self.__dict__.get("_speech")
        if speech is not None:
            speech.on_speech_event(name, payload)
        self._emit_conversation(name, payload)

    def _default_speech_worker(self, emit):
        worker = TtsWorkerProcess(emit=emit, engine="kokoro", sink="sounddevice")
        worker.start()
        return worker

    def _get_speech(self) -> Optional[SpeechCoordinator]:
        with self._conv_lock():
            speech = self.__dict__.get("_speech")
            if speech is not None:
                return speech
            factory = self.__dict__.get("_speech_worker_factory") or self._default_speech_worker
            try:
                worker = factory(self._on_speech_event)
            except Exception as e:  # noqa: BLE001 — no voice, text still flows
                exception(f"Speech worker failed to start: {e}")
                self._emit_conversation("speech-unavailable", {
                    "reason": "engine-failed", "message": "no tengo voz",
                })
                return None
            self._speech = SpeechCoordinator(worker)
            return self._speech

    def _drop_speech(self):
        with self._conv_lock():
            speech = self.__dict__.get("_speech")
            self._speech = None
        stop = getattr(getattr(speech, "worker", None), "stop", None)
        if callable(stop):
            stop()

    def _get_conversation_session(self) -> Optional[ClaudeSession]:
        with self._conv_lock():
            if self._conversation_session is not None:
                return self._conversation_session
            settings_service = getattr(self, "settings_service", None)
            if settings_service is None:
                self._conversation_session_error = "ajustes no disponibles"
                return None
            settings = settings_service.get_settings()
            try:
                self._conversation_session = ClaudeSession(
                    workspace_dir=settings.conversation_workspace_dir,
                    emit=self._on_session_event,
                    claude_bin=settings.conversation_claude_bin or "claude",
                )
                self._conversation_session_error = None
            except ValueError as exc:
                self._conversation_session_error = str(exc)
                return None
            return self._conversation_session

    def _get_conversation_store(self) -> ConversationStore:
        """Local copy of the conversation (SE-537 D7): next to the index DB,
        i.e. ~/.savia/transcriptor/conversaciones/, one folder per app run."""
        with self._conv_lock():
            store = self.__dict__.get("_conversation_store")
            if store is None:
                store = ConversationStore(self.db.db_path.parent / "conversaciones")
                self._conversation_store = store
            return store

    def _record_turn(self, text: str, audio) -> None:
        """Saves the turn locally before it is sent. Text always; audio only
        if the person turned it on. Never part of what goes to the session."""
        try:
            store = self._get_conversation_store()
            store.add_user(text)
            if self.settings_service.get_settings().conversation_save_audio:
                store.save_audio(audio, sample_rate=self.audio_service.SAMPLE_RATE,
                                 channels=self.audio_service.CHANNELS)
        except Exception as e:  # noqa: BLE001 — saving must never block the turn
            exception(f"Conversation store error: {e}")

    def _drop_conversation_session(self):
        with self._conv_lock():
            session = getattr(self, "_conversation_session", None)
            self._conversation_session = None
        if session is not None:
            session.stop()

    def set_speech_interrupter(self, fn: Optional[Callable[[], None]]) -> None:
        """Extra hook run by request_cancel_execution after Savia's own voice
        (S2's interrupt_speech) is silenced and before the turn is cut."""
        self._speech_interrupter = fn

    def _silence_voice(self) -> None:
        speech = self.__dict__.get("_speech")
        if speech is not None:
            try:
                speech.interrupt_speech()
            except Exception as e:  # noqa: BLE001 — stopping work must not depend on voice
                exception(f"Speech interrupt failed: {e}")

    def request_cancel_execution(self, confirmed: bool = False) -> dict:
        """«Parar trabajo» (SE-537 D4). Only after the person confirms in the
        window. Interrupts the session turn over stdin without killing the
        process; the session emits execution-cancel-requested and then
        execution-cancelled. Spoken words never reach this path: a turn that
        says «borra… no, no borres» is just text for the session."""
        if not confirmed:
            return {"cancelled": False, "reason": "sin confirmar"}
        self._silence_voice()
        interrupter = getattr(self, "_speech_interrupter", None)
        if interrupter is not None:
            try:
                interrupter()
            except Exception as e:
                exception(f"Speech interrupter failed: {e}")
        with self._conv_lock():
            session = getattr(self, "_conversation_session", None)
        if session is None or not session.interrupt():
            return {"cancelled": False, "reason": "no hay trabajo en curso"}
        return {"cancelled": True}

    def _handle_conversation_start(self):
        """Conversation hotkey pressed: listen."""
        if not self._popup_enabled:
            debug("Conversation hotkey ignored - popup disabled (onboarding)")
            return
        if self.__dict__.get("_whisper_missing", False):
            # Nothing to transcribe with: say it, record nothing, send nothing.
            self._emit_model_missing(self.settings_service.get_settings().model)
            return
        # Barge-in: pressing while Savia speaks silences her. It only cuts the
        # voice (new epoch, empty queue); the session turn keeps running.
        speech = self.__dict__.get("_speech")
        if speech is not None and speech.is_speaking:
            speech.interrupt_speech()
        # Visible while held: what is said here goes to the Claude session.
        self._emit_conversation("listen-start", {"notice": "esto se envía a tu sesión de Claude"})
        if self._on_recording_start:
            self._on_recording_start()
        self.audio_service.start_recording()

    def _handle_conversation_end(self):
        """Conversation hotkey released: transcribe locally and send the turn."""
        if self.__dict__.get("_whisper_missing", False):
            return  # the press already said «falta el modelo de voz»
        if self._on_recording_stop:
            self._on_recording_stop()
        audio = self.audio_service.stop_recording()
        self._emit_conversation("listen-end", {})
        if len(audio) == 0:
            warning("No audio recorded (conversation)")
            if self._on_transcription_complete:
                self._on_transcription_complete("")
            return

        def converse():
            try:
                session = self._get_conversation_session()
                if session is None:
                    # Through the session path so the fixed phrase is spoken too.
                    self._on_session_event("session-offline", {
                        "text": OFFLINE_TEXT,
                        "reason": self._conversation_session_error or "sin sesión",
                    })
                    return
                ConversationPipeline(dictation=self.dictation, session=session,
                                     on_text=self._record_turn).run(audio)
            except Exception as e:
                exception(f"Conversation error: {e}")
                if self._on_error:
                    self._on_error(f"Conversation failed: {e}")
            finally:
                if self._on_transcription_complete:
                    self._on_transcription_complete("")

        self._run_in_background(converse)

    def _handle_amplitude(self, amplitude: float):
        """Forward amplitude to UI."""
        if self._on_amplitude:
            self._on_amplitude(amplitude)

    # Settings methods for RPC
    def get_settings(self) -> dict:
        return settings_to_rpc(self.settings_service.get_settings())

    def update_settings(self, **kwargs) -> dict:
        debug(f"update_settings called with: {kwargs}")
        mapped = rpc_to_settings_kwargs(kwargs)
        debug(f"Mapped settings: {mapped}")
        check_settings_update(self.settings_service.get_settings(), mapped)
        settings = self.settings_service.update_settings(**mapped)

        # Reload model if model or device changed. The thread re-reads settings
        # at execution time (not the snapshot from this call) so two rapid
        # updates converge on the latest model regardless of thread scheduling;
        # load_model itself serializes and short-circuits redundant loads.
        # Never downloads: an uncached model says «falta el modelo de voz»
        # (SE-537); a good load unblocks the conversation again.
        if "model" in mapped or "device" in mapped:
            def reload():
                latest = self.settings_service.get_settings()
                if not self._is_whisper_cached(latest.model):
                    self._whisper_missing = True
                    warning(f"Whisper model '{latest.model}' not cached; not downloading")
                    self._emit_model_missing(latest.model)
                    return
                if self._load_whisper(latest.model, latest.device):
                    self._whisper_missing = False
                    self._emit_conversation("model-ready", {"model": latest.model})
            threading.Thread(target=reload, daemon=True).start()

        # Update microphone if changed
        if "microphone" in mapped:
            mic_id = mapped["microphone"] if mapped["microphone"] >= 0 else None
            self.audio_service.set_device(mic_id)
            info(f"Microphone updated to: {mic_id}")

        # Reconfigure hotkey service if any hotkey settings changed
        hotkey_keys = ["hold_hotkey", "hold_hotkey_enabled", "toggle_hotkey", "toggle_hotkey_enabled",
                       "conversation_hotkey", "conversation_hotkey_enabled"]
        if any(k in mapped for k in hotkey_keys):
            self.hotkey_service.configure(
                hold_hotkey=settings.hold_hotkey,
                hold_enabled=settings.hold_hotkey_enabled,
                toggle_hotkey=settings.toggle_hotkey,
                toggle_enabled=settings.toggle_hotkey_enabled,
                conversation_hotkey=settings.conversation_hotkey,
                conversation_enabled=settings.conversation_hotkey_enabled,
            )
        # A new workspace means a new session on the next turn. The claude
        # binary is not settable over RPC (not in RPC_SETTINGS_FIELDS), so it
        # cannot change here.
        if "conversation_workspace_dir" in mapped:
            self._drop_conversation_session()

        return self.get_settings()

    # History methods for RPC
    def get_history(self, limit: int = 100, offset: int = 0, search: str = None, include_audio_meta: bool = False) -> list:
        return self.db.get_history(limit, offset, search, include_audio_meta)

    def delete_history(self, history_id: int):
        self.db.delete_history(history_id)

    def get_stats(self) -> dict:
        return self.db.get_stats()

    # Options for UI
    def get_options(self) -> dict:
        return {
            "models": self.settings_service.get_available_models(),
            "languages": self.settings_service.get_available_languages(),
            "retentionOptions": self.settings_service.get_retention_options(),
            "themeOptions": self.settings_service.get_theme_options(),
            "microphones": self.audio_service.get_input_devices(),
            "deviceOptions": self.settings_service.get_device_options(),
        }

    def get_gpu_info(self) -> dict:
        """Get GPU/CUDA information for the frontend."""
        cuda_available = is_cuda_available()
        cudnn_available, cudnn_message = get_cudnn_status()
        # Always try to get GPU name (to show "GPU detected but cuDNN missing")
        gpu_name = get_gpu_name()
        return {
            "cudaAvailable": cuda_available,
            "deviceCount": 1 if cuda_available else 0,
            "gpuName": gpu_name,
            "supportedComputeTypes": get_cuda_compute_types() if cuda_available else [],
            "currentDevice": self.transcription_service.get_current_device(),
            "currentComputeType": self.transcription_service.get_current_compute_type(),
            "cudnnAvailable": cudnn_available,
            "cudnnMessage": cudnn_message,
        }

    def validate_device(self, device: str) -> dict:
        """Validate a device setting before saving."""
        is_valid, error_msg = validate_device_setting(device)
        return {
            "valid": is_valid,
            "error": error_msg
        }

    def get_cudnn_download_info(self) -> dict:
        """Get info about cuDNN download status and requirements."""
        return {
            "hasNvidiaGpu": has_nvidia_gpu(),
            "cudnnInstalled": is_cuda_libs_installed(),
            "downloadSizeMb": get_download_size_mb(),
        }

    def download_cudnn(self, progress_callback=None) -> dict:
        """Download and install cuDNN and cuBLAS libraries."""
        info("Starting CUDA libraries download")
        success, error_msg = download_cudnn(progress_callback=progress_callback)
        if success:
            # Reset cache so next check picks up the new DLLs
            reset_cuda_cache()
            info("CUDA libraries download complete")
        else:
            error("CUDA libraries download failed", error=error_msg)
        return {
            "success": success,
            "error": error_msg,
        }

    def get_cudnn_download_progress(self) -> dict:
        """Get current CUDA libraries download progress."""
        return get_download_progress()

    def clear_cuda_libs(self) -> dict:
        """Clear downloaded CUDA libraries (cuDNN + cuBLAS)."""
        info("Clearing CUDA libraries")
        success = clear_cuda_dir()
        if success:
            reset_cuda_cache()
            info("CUDA libraries cleared")
        return {"success": success}

    def stop_recording(self):
        """Manually stop recording (called from stop button)."""
        debug("Manual stop_recording called")
        self.hotkey_service.force_deactivate()

    def manual_toggle_recording(self) -> dict:
        """Toggle recording from a UI button - mirrors hotkey behaviour.

        Returns {"recording": bool} reflecting the new state.
        """
        if self.hotkey_service.is_recording():
            stopped = self.hotkey_service.manual_stop()
            return {"recording": False, "changed": stopped}
        if not self._popup_enabled:
            warning("Manual recording ignored - popup disabled (onboarding)")
            return {"recording": False, "changed": False, "error": "onboarding_active"}
        started = self.hotkey_service.manual_start()
        return {"recording": started, "changed": started}

    def get_recording_state(self) -> dict:
        """Return the current recording state for the UI."""
        return {
            "recording": self.hotkey_service.is_recording(),
            "mode": self.hotkey_service.get_active_mode(),
        }

    def start_test_recording(self):
        """Start recording for onboarding test (no hotkey needed)."""
        debug("Starting test recording")
        self.audio_service.start_recording()

    def stop_test_recording(self) -> dict:
        """Stop test recording, transcribe, and return result (no paste/history)."""
        debug("Stopping test recording")
        audio = self.audio_service.stop_recording()

        if len(audio) == 0:
            warning("No audio recorded in test")
            return {"success": False, "error": "No audio recorded", "transcript": ""}

        info(f"Test recorded {len(audio)} samples")

        # Wait for model if needed
        readiness = self.dictation.wait_for_model(timeout_s=10, poll_s=0.5)
        if readiness == "absent":
            return {"success": False, "error": "Model not loaded", "transcript": ""}
        if readiness == "timeout":
            return {"success": False, "error": "Model loading timeout", "transcript": ""}

        try:
            settings = self.settings_service.get_settings()
            text = self.transcription_service.transcribe(
                audio,
                language=settings.language,
            )
            info(f"Test transcription: '{text}'")
            return {"success": True, "transcript": text or ""}
        except Exception as e:
            exception(f"Test transcription error: {e}")
            return {"success": False, "error": str(e), "transcript": ""}

    def open_data_folder(self):
        """Open the folder containing application data."""
        try:
            folder_path = str(self.db.db_path.parent)
            info(f"Opening data folder: {folder_path}")
            import subprocess, sys
            from services.process_env import system_env
            if sys.platform == 'win32':
                os.startfile(folder_path)
            elif sys.platform == 'darwin':
                subprocess.Popen(['open', folder_path])
            else:
                subprocess.Popen(['xdg-open', folder_path], env=system_env(),
                                 stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL)
        except Exception as e:
            error(f"Failed to open data folder: {e}")

    def set_popup_enabled(self, enabled: bool):
        """Enable or disable the popup/hotkey functionality."""
        self._popup_enabled = enabled
        debug(f"Popup {'enabled' if enabled else 'disabled'}")

    def reset_all_data(self):
        """Reset all data and return to fresh state."""
        info("Resetting all user data...")
        self.db.reset_all_data()
        # Reset settings service cache
        self.settings_service._cache = None
        info("All data has been reset")

    def get_history_audio(self, history_id: int) -> dict:
        """Fetch audio attachment for a history entry as base64."""
        entry = self.db.get_history_entry(history_id)
        if not entry or not entry.get("audio_relpath"):
            raise FileNotFoundError("No audio stored for this history item")

        data_dir = self.db.db_path.parent
        audio_root = (data_dir / "audio").resolve()
        audio_path = (data_dir / entry["audio_relpath"]).resolve()

        try:
            audio_path.relative_to(audio_root)
        except ValueError:
            raise FileNotFoundError("Audio path is invalid")

        if not audio_path.exists():
            raise FileNotFoundError("Audio file missing on disk")

        data = audio_path.read_bytes()
        return {
            "base64": base64.b64encode(data).decode("utf-8"),
            "mime": entry.get("audio_mime") or "audio/wav",
            "fileName": audio_path.name,
            "sizeBytes": audio_path.stat().st_size,
            "durationMs": entry.get("audio_duration_ms"),
        }


# Singleton instance
_controller: Optional[AppController] = None


def get_controller() -> AppController:
    global _controller
    if _controller is None:
        _controller = AppController()
    return _controller
