---
version_bump: patch
section: Security
---

### Security

- savia-monitor: el Cargo.lock sube tauri 2.10.3→2.12.7, openssl 0.10.76→0.10.80, rustls-webpki 0.103.10→0.103.16, url 2.5.8→2.5.9, quick-xml 0.37/0.38→0.41.0 (vía plist), tokio 1.50.0→1.51.6, h2 0.4.13→0.4.16, rustix 1.1.4→1.1.6, anyhow 1.0.102→1.0.103 y event-listener 5.4.1→5.4.2, las versiones mínimas que corrigen sus avisos. El gate OSV de SE-466 pasa de 27 bloqueos a 6, todos de crates sin versión corregida (chrono, zvariant, zbus_names, zvariant_derive, fxhash, proc-macro-error). Cargo.toml no cambia.
- savia-monitor: tauri se queda en 2.12.7 y no en 2.11.1, la mínima que corrige GHSA-7gmj-67g7-phm9. El motivo es que tauri 2.11.x fija sus crates hermanos con `^`, así que cargo lo emparejaba con tauri-runtime 2.12.4 y tauri-runtime-wry 2.12.5, cuya API ha cambiado, y el crate tauri no compilaba (E0277 `window::Monitor`, E0599 `UnexpectedMenuKind`). Desde 2.12.0 tauri fija esos crates con `~`, y la 2.12.7 casa con los que ya traía el lock. `cargo check --locked --all-targets` pasa para el crate savia-monitor entero, sin enlazar: es el análisis de tipos de la app, tauri, tao y wry, hecho con ficheros .pc de stub porque esta máquina no tiene las cabeceras GTK, WebKit ni dbus. `cargo build --locked` sigue pendiente en una máquina con esas librerías. El test `tests/test-savia-monitor-tauri-coherence.bats` exige que tauri-runtime y tauri-runtime-wry sean de la misma línea que tauri.
- savia-monitor: tauri 2.11+ trae libdbus-sys (feature por defecto `dbus`), que enlaza con la libdbus-1 del sistema. El README pide `libdbus-1-dev` (apt) y `dbus-devel` (dnf), y los paquetes .deb y .rpm dependen de `libdbus-1-3` y `dbus-libs`.
