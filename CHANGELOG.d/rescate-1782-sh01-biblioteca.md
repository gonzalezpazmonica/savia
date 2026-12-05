### Fixed

- La librería SH01 de la rama (`scripts/lib/sh01-code-allowlist.sh`) vuelve a permitir los espacios de nombres .NET de tres o más segmentos (`Microsoft.Extensions.Logging`, `System.IO.Compression`, `System.LinkTypes.Hierarchy-Forward`) y los identificadores `Dedupe`, `APIRouter`, `RESTful`, `websocket-client`, como hace main. Las organizaciones con TLD (`Amazon.com`, `Google.org`, `Amazon.COM`) y las mezclas con código siguen bloqueadas.
