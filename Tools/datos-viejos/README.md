# Datos de versiones viejas

`CentavoTests/Vieja/` guarda lo que escribieron la 454 (`b22080c`) y la 417 (`f1e64ca`): gastos, cobros de las dos formas, dos
iguales, uno detenido, uno por empezar, presupuesto y «Mi dinero». Todo es inventado. `UpdateTests` lo abre con el código de hoy.

Para rehacerlo, o sumar otra versión: copia `SiembraVieja.swift` a `CentavoTests/` en una copia del repo en ese commit,
`xcodegen generate`, y corre con `TEST_RUNNER_A_DONDE=<carpeta>` y `-only-testing:CentavoTests/SiembraVieja`. Cierra cada archivo
con `sqlite3 <archivo> 'PRAGMA wal_checkpoint(TRUNCATE)'` y llévalos como `vieja<versión>-gastos.store`, `-dinero.store` y
`-lista.json`.
