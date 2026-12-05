### Fixed

- La librería SH01 vuelve a bloquear un prefijo con un nombre de persona de dos tramos (`Microsoft.Juan.Garcia`, `Amazon.Pedro.Restrepo`), que el arreglo anterior dejaba pasar como código. Los espacios de nombres .NET de tres o más segmentos se aceptan solo si cada tramo es código o está en una lista cerrada (`Extensions`, `Logging`, `Compression`, `LinkTypes`, `Blobs`, `App`…).
