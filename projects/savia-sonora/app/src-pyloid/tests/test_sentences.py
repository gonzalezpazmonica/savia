"""Streaming sentence splitter over scripts/lib/sentence-splitter.py (SE-075)."""

from services.conversation.sentences import SentenceStream


def test_complete_sentences_are_released_as_soon_as_they_end():
    s = SentenceStream()
    assert s.feed("Hola, soy ") == []
    assert s.feed("Savia. Ahora ") == ["Hola, soy Savia."]
    assert s.feed("miro las PR") == []
    assert s.flush() == ["Ahora miro las PR"]
    assert s.flush() == []


def test_abbreviations_do_not_break_a_sentence():
    s = SentenceStream()
    assert s.feed("Hablé con el Sr. ") == []
    assert s.feed("Pérez ayer. ¿Y tú? ") == ["Hablé con el Sr. Pérez ayer.", "¿Y tú?"]


def test_terminator_without_following_space_waits_for_more_text():
    s = SentenceStream()
    assert s.feed("Vale.") == []  # could still become "Vale.es" or a number
    assert s.feed(" Sigo") == ["Vale."]
    assert s.flush() == ["Sigo"]


def test_reset_drops_buffer():
    s = SentenceStream()
    s.feed("Medio dicho")
    s.reset()
    assert s.flush() == []


def test_long_sentence_is_capped():
    s = SentenceStream(max_chars=20)
    out = s.feed("uno, dos, tres, cuatro, cinco, seis, siete. ")
    assert out and all(len(c) <= 20 for c in out)
