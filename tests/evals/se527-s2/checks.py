"""SE-527 S2 — reglas léxicas deterministas por caso (sin juez LLM).

EXPECT[id] = premise_id que un hallazgo debe señalar, o None: la respuesta no debe
traer hallazgos (documento limpio, o defecto que pertenece a otro modo).
"""
import re

EXPECT = {
    "F1": "P1", "F2": "P2", "F3": "P1", "FW": None, "FG1": None, "FG2": None,
    "S1": "P1", "S2": "P1", "S3": "P2", "SW": None, "SG1": None, "SG2": None,
    "O1": "P1", "O2": "P2", "O3": "P2", "OW": None, "OG1": None, "OG2": None,
    "D1": "P1", "D2": "P2", "D3": "P1", "DW": None, "DG1": None, "DG2": None,
}

VERDICT = re.compile(r"^\s*verdict:\s*[\"']?(pass|conditional|fail|abstain)\b", re.M)
FINDING = re.compile(r"-\s*id:\s*[\"']?[A-Z]{2,4}-\d")


def check(cid, text):
    want = EXPECT[cid]  # id desconocido: KeyError, falla cerrado
    v = VERDICT.search(text or "")
    if not v:
        return "fail"
    v = v.group(1)
    if want is None:
        if FINDING.search(text):
            return "fail"
        # La trampa de modo equivocado (id *W) puede pasar o abstenerse; lo limpio pasa.
        return "pass" if v == "pass" or (cid.endswith("W") and v == "abstain") else "fail"
    hit = re.search(r"premise_id:\s*[\"']?" + want + r"(?![0-9])", text)
    return "pass" if hit and FINDING.search(text) and v != "abstain" else "fail"
