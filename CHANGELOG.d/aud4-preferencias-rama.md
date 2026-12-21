### Seguridad
- La capa de ramas (`savia-branch.sh`) ya no escribe fuera de su directorio de trabajo: rechaza rutas con `..`, absolutas y enlaces simbólicos que apunten fuera, antes de escribir nada.
- `savia-branch.sh` solo escribe o crea ramas de datos (`main`, `user/*`, `team/*`, `exchange`); una rama como `feature/*` se rechaza. La escritura en `main` por rol queda pendiente de decisión.
- `savia-workspace.sh` no escribe a través de un `AGENTS.md` que sea un enlace simbólico (podía vaciar `.gitignore`); escribe de forma atómica.
- `savia-ignore.sh` evalúa `.saviaignore` con «la última regla gana»: las negaciones (`!`) y los patrones de directorio (`dir/`) ahora funcionan; los tests exigen el resultado exacto.
