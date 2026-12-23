"""Idioma del tramo que rodea un hallazgo, para los dos daemons del Shield.

El modelo inglés de spaCy, aplicado a español, toma frases corrientes por
personas u organizaciones («otro momento», «se añade una nota»). Sus hallazgos
de nombre sobre texto reconociblemente español quedan en aviso; ese texto lo
sigue revisando el modelo español. Ante la duda, bloquean.
"""
import re
from functools import lru_cache

# Tipos que salen del modelo de nombres; glosario y patrones quedan fuera.
MODEL_TYPES = {"PERSON", "ORGANIZATION", "LOCATION", "NRP", "DATE_TIME"}

# Palabras gramaticales que no son corrientes en el otro idioma.
_ES = frozenset("""el la los las un una unos unas de del al que y se en por para
con sin no lo le les su sus es son está están ha han hay más muy pero como
cuando cada este esta estos estas antes después sobre entre ya si ni""".split())
_EN = frozenset("""the an of to and is are was were be been has have had will
would with for from by on at in this that these those it its we you they not or
but if when which who""".split())

# Caracteres de la línea que se miran a cada lado del hallazgo.
_REACH = 200


def _count(text):
    words = re.findall(r"[^\W\d_]+", text.lower())
    return sum(w in _ES for w in words), sum(w in _EN for w in words)


@lru_cache(maxsize=4)
def _spanish(text):
    es, en = _count(text)
    return es >= 2 and es > en


def spanish_context(text, start, end):
    """Manda la línea del hallazgo: española con dos palabras gramaticales y más
    que inglesas; no española si lleva alguna inglesa y no más españolas. Una
    línea sin señal (título, elemento de lista) hereda el idioma del texto."""
    lo = max(text.rfind("\n", 0, start) + 1, start - _REACH)
    hi = text.find("\n", end)
    hi = min(len(text) if hi < 0 else hi, end + _REACH)
    es, en = _count(text[lo:hi])
    if es >= 2 and es > en:
        return True
    if en and en >= es:
        return False
    return _spanish(text)


def foreign_model_noise(text, result, language):
    """True si el hallazgo es de nombre, del modelo inglés y sobre español."""
    return (language == "en" and result.entity_type in MODEL_TYPES
            and spanish_context(text, result.start, result.end))
