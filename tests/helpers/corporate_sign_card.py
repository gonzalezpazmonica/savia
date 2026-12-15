"""Firma una tarjeta corporativa en sitio: HMAC-SHA256 del JSON canónico sin 'signature'.

Uso: corporate_sign_card.py <tarjeta.json> <fichero-clave>
Misma fórmula que scripts/corporate-body-validate.sh.
"""
import hashlib, hmac, json, sys

path, key_path = sys.argv[1], sys.argv[2]
card = json.load(open(path))
card.pop("signature", None)
canon = json.dumps(card, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
card["signature"] = hmac.new(open(key_path, "rb").read().strip(), canon, hashlib.sha256).hexdigest()
json.dump(card, open(path, "w"))
