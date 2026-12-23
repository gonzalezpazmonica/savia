#!/usr/bin/env python3
"""Hallazgos P2 de la auditoría aud13 (robotics): entradas inválidas no pasan en silencio."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "scripts"))
from robotics.assembly_guide import generate_bom, generate_full_guide  # noqa: E402
from robotics.pinout import generate_pinout  # noqa: E402


class PinoutInvalid(unittest.TestCase):
    def test_pin_inexistente_se_rechaza(self):
        with self.assertRaises(ValueError) as cm:
            generate_pinout("esp32", [{"pin": "GPIO99", "device": "servo"}])
        self.assertIn("GPIO99", str(cm.exception))

    def test_pin_duplicado_se_rechaza(self):
        with self.assertRaises(ValueError):
            generate_pinout("esp32", [{"pin": "GPIO4", "device": "a"},
                                      {"pin": "G4", "device": "b"}])

    def test_pin_vacio_o_ausente_se_rechaza(self):
        for bad in ({"device": "x"}, {"pin": "", "device": "x"}, {"pin": None}):
            with self.assertRaises(ValueError):
                generate_pinout("esp32", [bad])

    def test_alimentacion_compartida_se_acepta(self):
        for rail in ("GND", "3V3", "5V"):
            out = generate_pinout("esp32", [{"pin": rail, "device": "servo"},
                                            {"pin": rail, "device": "led"}])
            self.assertIn("servo", out)
            self.assertIn("led", out)

    def test_3v3_en_no_es_alimentacion_compartible(self):
        # En la Pico 3V3_EN es la entrada de habilitación del regulador, no un rail.
        with self.assertRaises(ValueError):
            generate_pinout("rpi-pico", [{"pin": "3V3_EN", "device": "a"},
                                         {"pin": "3V3_EN", "device": "b"}])

    def test_senal_duplicada_sigue_rechazada(self):
        with self.assertRaises(ValueError):
            generate_pinout("esp32", [{"pin": "G4", "device": "a"},
                                      {"pin": "G4", "device": "b"}])

    def test_conexion_no_dict_se_rechaza_con_valueerror(self):
        for bad in (5, "G4", None, ["G4"]):
            with self.assertRaises(ValueError):
                generate_pinout("esp32", [bad])

    def test_pin_valido_se_pinta(self):
        out = generate_pinout("esp32", [{"pin": "GPIO4", "device": "servo"}])
        self.assertIn("── servo", out)

    def test_alias_de_uno_se_pinta(self):
        out = generate_pinout("arduino-uno", [{"pin": "D13", "device": "led"}])
        self.assertIn("── led", out)


class BomUnknown(unittest.TestCase):
    def test_bom_clave_desconocida_se_rechaza(self):
        with self.assertRaises(ValueError) as cm:
            generate_bom(["componente-inventado"])
        self.assertIn("componente-inventado", str(cm.exception))

    def test_guia_completa_clave_desconocida_se_rechaza(self):
        with self.assertRaises(ValueError):
            generate_full_guide("t", ["esp32", "componente-inventado"], [])

    def test_bom_conocido_funciona(self):
        self.assertIn("ESP32 DevKit V1", generate_bom(["esp32"]))


if __name__ == "__main__":
    unittest.main()
