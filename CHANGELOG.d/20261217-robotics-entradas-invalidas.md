---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/robotics/pinout.py`: `generate_pinout` lanza `ValueError` ante un pin que no existe en la placa, vacío/ausente o conectado dos veces (salvo alimentación/masa: GND, 3V3, 5V, VIN… admiten varios dispositivos; `3V3_EN` de la Pico es entrada de habilitación, no rail, y no se comparte) o una conexión que no es diccionario; antes descartaba la conexión sin avisar (`GPIO99` en esp32). Los alias de Uno (`D13` en `D13/SCK`) ahora se pintan.
- `scripts/robotics/assembly_guide.py`: `generate_bom` y `generate_full_guide` lanzan `ValueError` ante un componente fuera del catálogo; antes salía como fila normal con voltaje `?` y sin datos de seguridad. Tests: `tests/python/test_robotics_inputs.py` (`python3 -m unittest tests/python/test_robotics_inputs.py`; rojos antes, verdes después).
