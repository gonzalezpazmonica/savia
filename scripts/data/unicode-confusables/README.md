# Tabla de confusables Unicode (UTS #39)

Datos de entrada del clasificador de modo del router (`scripts/router-mode-classifier.py`).

- `confusables.txt`: tabla oficial «confusables» de Unicode Security Mechanisms (UTS #39), copia literal.
- `confusables.meta.json`: versión de Unicode, URL de origen, licencia y SHA-256 fijados.
- Licencia de los datos: Unicode License v3 (https://www.unicode.org/license.txt), compatible con este repo.
  El aviso de copyright de Unicode, Inc. va en la cabecera de `confusables.txt`.

El detector lee estos ficheros en local y comprueba el SHA-256 al cargar: sin red en tiempo de
ejecución y sin descarga en CI. Para regenerar o actualizar (acción manual, con revisión del diff):

    python3 -I scripts/regen-unicode-confusables.py                              # verifica el hash fijado
    python3 -I scripts/regen-unicode-confusables.py --version X.Y.Z --accept-new # fija otra versión

Versión fijada: 16.0.0, la última con directorio versionado e inmutable en unicode.org; coincide con la
base de datos Unicode de Python 3.12+ (`unicodedata.unidata_version`) que usa la normalización NFKC.
