# Reglas tras cada acción

1. Cada alta tiene una fila con su importe, moneda, instante, categoría y parte que cuenta. Cada vencimiento automático tiene una sola fila.
2. Los totales del mes por moneda y las categorías en pesos coinciden con la suma firmada de las partes que cuentan, incluidos reembolsos.
3. Lo que queda es el presupuesto menos lo gastado y lo apartado para vencimientos pendientes.
4. Deshacer devuelve la fila completa y conserva cualquier otro pago recibido.
5. Restaurar recupera el contenido del respaldo, con sus multiplicidades y ajustes.
6. Ningún pago desaparece salvo borrado explícito o sustitución explícita por un respaldo. Cerrar y volver a abrir conserva lo guardado.

Wallet no trae identificador de compra. Según docs/DECISIONS.md se conservan y suman ambas entregas iguales,
con la segunda marcada para revisión en la ventana de cinco minutos. Borrar la repetida deja una sola compra.
«No es repetida» confirma dos. Se comprueban tanto el número de filas como las marcas.

## Ejecución

Desde la raíz del repositorio en macOS 26 con Xcode y el SDK de macOS instalados. Sin paquetes externos, red ni simulador.

```sh
Tools/Azar/correr.sh --antes 20270101 2000
Tools/Azar/correr.sh 20270101 2000
Tools/Azar/correr.sh 20270102 2000
Tools/Azar/correr.sh --antes 20270101 2000 1
```

La primera orden extrae la base local `bc7f6ae` en una carpeta temporal. No cambia el árbol de trabajo.
La última repite sólo el recorrido 1, con índices desde cero. Sin argumentos se usa la segunda orden.
Código de salida 1 si falla algún recorrido, 2 si los argumentos son inválidos.
Cada ejecución abre copias de los almacenes inventados de las versiones 417 y 454 y comprueba dos cortes entre procesos.

`Bank.swift` genera listas distintas de 10 a 40 acciones con SplitMix64. Alterna acciones sueltas y secuencias cortas
para aumentar las ocasiones de revisar un pago, cobrar un fijo o deshacer tras otra llegada.
Ante una acción sin objeto se crea su antecedente, por ejemplo un pendiente cuando todavía no se puede revisar.
Cada recorrido se genera por completo antes de ejecutarse. Un fallo detiene sólo ese recorrido y se cuenta una vez,
por su primer síntoma. Se imprimen los primeros ejemplos de cada tipo y los recuentos de acciones comprobadas.
Los números entre paréntesis son los parámetros generados. La semilla fija acciones, cantidades y fechas.
Los identificadores internos y las fracciones menores a un milisegundo que distinguen altas de planes siguen siendo de la app.

## Qué se compara

`Oracle.swift` lleva filas y series en centavos enteros. Calcula cada vencimiento por avance del calendario gregoriano.
Comprueba el saldo firmado y la cifra disponible, que la app limita a cero al exceder el presupuesto.
Los viajes usan UTC, UTC−6 y UTC+9. Los fijos semanales y mensuales vencen a las 12 UTC para mantener el día en los tres husos.
Los pendientes del teléfono sobreviven a una restauración. Se vuelven a contar los vencimientos ocurridos desde el respaldo.

`Run.swift` usa SwiftData y las fuentes de producción de captura, pendientes, correcciones, borrado, deshacer, cobros,
resumen, presupuesto y respaldo. Repite el toque de revisión con el objeto que quedó abierto. Compara filas como
multiconjuntos para detectar incluso una copia extra idéntica. Compara los campos completos de la fila deshecha
y de las filas ordinarias restauradas. En series compara fechas, importes, moneda, categoría, parte y multiplicidad
porque al restaurar la app puede renovar identificadores y generar los vencimientos posteriores al respaldo.

## Límites del banco

- Se sustituyen Atajos y la pantalla del editor por entradas inventadas y escrituras sobre el modelo real.
  La revisión rápida pasa por `PaymentCorrections`. Para editar se usan los campos de `Expense` y el guardado de SwiftData.
- Se usa el contenido JSON de `DailyBackup.snapshot` y `DailyBackup.restore` sin cifrar ni coordinar carpetas.
  `correr.sh` extrae las funciones de iOS necesarias de sus fuentes, dirige los archivos a una carpeta temporal
  y compila un ejecutable con dominio de preferencias propio. `Mac.swift` sustituye reloj, ubicación, llavero,
  sincronización, avisos, actualización de widgets, guía y dependencias visuales. El historial de presupuesto empieza vacío.
- Los recorridos abandonan el contexto en memoria antes o después de guardar, y abren otro sobre el mismo almacén.
  `Restart.swift` prueba además ambos cortes con SQLite y procesos separados. Persiste el dominio íntegro en un plist
  temporal porque falló la sincronización nativa de preferencias en el entorno de pruebas. No mide la durabilidad de ese servicio.
  El proceso que abre el almacén ejecuta dos veces la recuperación para detectar repeticiones.
- Los resultados no predicen frecuencia en uso real. Las situaciones de riesgo aparecen con frecuencia deliberadamente alta.

## Casos mínimos encontrados

| Pasos desde vacío | Resultado en la base | Prueba de regresión |
| --- | --- | --- |
| Anotar por Wallet $40 en Nube. Recibir «Nube» sin importe con hora anterior en 121 segundos. | Se perdía el aviso. La búsqueda aceptaba cualquier fecha posterior. | `ExpenseRecorderTests.testAnOutOfOrderNoticeDoesNotDisappearBehindALaterPurchase` comprueba también ambos límites de 120 segundos. |
| Recibir `($1,234.56 USD)` por Wallet. | Se sumaban 1,234.56 USD. El fragmento con los dos indicadores de moneda perdía los paréntesis. | `CaptureTextTests.parenthesesKeepTheRefundWithAnExplicitDollarCode` comprueba tres escrituras y vuelve a leer el fragmento guardado. |

La primera falla requiere un pago guardado y otro aviso. La segunda requiere sólo el texto.
Con la semilla 20270101, los recorridos 1 y 2 de la base muestran respectivamente ambos síntomas.
