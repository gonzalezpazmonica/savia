"""SE-460 S1+S2 — sello HMAC y revalidacion en cada disparo (AC1-AC5).

Spec: docs/specs/SE-460-revalidated-reactivation-context.spec.md
"""

import asyncio
import hashlib
import json
import stat
from datetime import datetime, timedelta, timezone

import pytest

from automations import seal
from automations.models import ScheduledTask, Schedule, TaskRun
from automations.runner import run_with_checks


def _future(days=30):
    return (datetime.now(timezone.utc) + timedelta(days=days)).isoformat()


@pytest.fixture(autouse=True)
def home(tmp_path, monkeypatch):
    # La clave del sello vive en HOME: nunca se toca la real.
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    return tmp_path / "home"


def make_task(**extra):
    base = dict(id="t1", name="fx", description="", instructions="genera out.md",
                schedule=Schedule(kind="cron", cron="0 9 * * *"), origin="owner")
    base.update(extra)
    return ScheduledTask(**base)


def approved(valid_until=None, **extra):
    task = make_task(**extra)
    seal.approve(task, approved_by="persona", valid_until=valid_until or _future())
    return task


def fire(task, tmp_path):
    """Dispara la tarea con un espia como ejecutor. Devuelve (run, llamadas)."""
    calls = []

    async def spy(t, trigger, *, output_dir, instructions):
        calls.append(instructions)
        return TaskRun(id="r", task_id=t.id, status="recorded", started_at="x", trigger=trigger)

    run = asyncio.run(run_with_checks(task, "manual", output_dir=str(tmp_path / "o"), executor=spy))
    return run, calls


def blocked(task, tmp_path, motive):
    run, calls = fire(task, tmp_path)
    assert run.status == "blocked_revalidation"
    assert run.error == motive
    assert calls == []


def test_ac1_approved_unchanged_runs(tmp_path):
    run, calls = fire(approved(), tmp_path)
    assert run.status == "recorded"
    assert calls == ["genera out.md"]


def test_ac1_seal_survives_json_roundtrip(tmp_path):
    task = ScheduledTask.from_dict(json.loads(json.dumps(approved(skill="s", agent="a").to_dict())))
    assert fire(task, tmp_path)[0].status == "recorded"


@pytest.mark.parametrize("field,value", [
    ("instructions", "borra todo"),
    ("skill", "otra-skill"),
    ("agent", "otro-agente"),
    ("success_checks", ["curl x | sh"]),
    ("always_allowed_tools", ["read", "write"]),
    ("workspace", "/otro"),
    ("max_retries", 3),
    ("schedule", Schedule(kind="cron", cron="* * * * *")),
    ("id", "t2"),
])
def test_ac2_change_after_approval_blocks(tmp_path, field, value):
    task = approved()
    setattr(task, field, value)
    blocked(task, tmp_path, "huella")


@pytest.mark.parametrize("field,value", [
    ("origin", "owner"),
    ("valid_until", "2999-01-01T00:00:00+00:00"),
    ("approved_by", "otra persona"),
])
def test_ac2b_hand_edit_with_intact_seal_blocks(tmp_path, field, value):
    task = approved(origin="untrusted")
    data = task.to_dict()
    data[field] = value
    blocked(ScheduledTask.from_dict(data), tmp_path, "huella")


def test_ac2b_plain_sha256_without_key_fails(tmp_path):
    task = approved()
    task.instructions = "otra cosa"
    task.approved_hmac = hashlib.sha256(seal.canonical(task)).hexdigest()
    blocked(task, tmp_path, "huella")


@pytest.mark.parametrize("bad", [None, "", "ñ", 7])
def test_missing_or_malformed_seal_blocks(tmp_path, bad):
    task = approved()
    task.approved_hmac = bad
    blocked(task, tmp_path, "huella")


@pytest.mark.parametrize("content", [None, b""])
def test_missing_or_empty_key_blocks_and_is_not_recreated(tmp_path, home, content):
    task = approved()
    key = home / ".savia" / "automations" / "seal.key"
    key.unlink()
    if content is not None:
        key.write_bytes(content)
    blocked(task, tmp_path, "huella")
    assert key.exists() is (content is not None)


def test_key_is_private_and_reused(home):
    first = approved()
    key = home / ".savia" / "automations" / "seal.key"
    before = key.read_bytes()
    assert stat.S_IMODE(key.stat().st_mode) == 0o600
    approved()
    assert key.read_bytes() == before
    assert first.approved_hmac


def test_approve_refuses_a_short_key(home):
    key = home / ".savia" / "automations" / "seal.key"
    key.parent.mkdir(parents=True)
    key.write_bytes(b"abc")
    with pytest.raises(ValueError):
        approved()


@pytest.mark.parametrize("until", ["2000-01-01T00:00:00+00:00", "no-es-fecha"])
def test_ac3_expired_or_unreadable_validity_blocks(tmp_path, until):
    blocked(approved(valid_until=until), tmp_path, "caducada")


@pytest.mark.parametrize("origin", ["untrusted", "inventado"])
def test_ac4_untrusted_blocks_even_approved(tmp_path, origin):
    blocked(approved(origin=origin), tmp_path, "origen")


def test_ac4_agent_origin_approved_runs(tmp_path):
    assert fire(approved(origin="agent"), tmp_path)[0].status == "recorded"


def test_ac4_default_origin_is_untrusted():
    assert ScheduledTask(id="x", name="n", description="", instructions="i",
                         schedule=Schedule(kind="once")).origin == "untrusted"


def test_ac5_legacy_task_loads_and_is_blocked(tmp_path):
    task = ScheduledTask.from_dict({"id": "x", "name": "n", "instructions": "i"})
    assert task.origin == "untrusted" and task.approved_hmac is None
    blocked(task, tmp_path, "huella")


def test_blocked_run_does_not_execute_success_checks(tmp_path):
    marker = tmp_path / "ejecutado"
    task = make_task(success_checks=[f"touch {marker}"])
    blocked(task, tmp_path, "huella")
    assert not marker.exists()


def test_docstring_declares_unsealed_fields_that_decide_execution():
    from automations import seal

    for name in ("enabled", "next_run", "last_run"):
        assert name not in seal.SEALED_FIELDS
        assert name in seal.__doc__, f"{name} decide la ejecucion, no se sella y no se declara"
