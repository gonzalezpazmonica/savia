### Seguridad

- Auditoría externa del aislamiento entre proyectos: el guard que impide tocar otro proyecto ahora resuelve la ruta real (`../` y enlaces simbólicos) y se niega si no entiende la entrada; el guard de credenciales también mira el contenido que se escribe (tokens de Azure DevOps y GitHub, claves privadas) y se niega si no hay ruta. Los parches de los dos hooks esperan a que la orquestadora los aplique (los tests ya están en el repositorio).
