# Spendiem y Wallet en iOS 27

Agrega el atajo y activa la automatización incluida. Si ya tenías la de Transacción para esta app, quítala. Con ambas, una compra puede anotarse dos veces.

El archivo público de código fuente excluye el atajo firmado. Si falta «Agregar a Atajos», usa «Prefiero hacerlo paso a paso». La acción anterior todavía muestra Al día.

## Exportar y probar en un iPhone

1. Instala la app firmada por tu equipo en un iPhone con iOS 27. Comprueba que la acción aparezca como Spendiem antes de exportar.
2. En Atajos, usa «Al recibir una notificación de Wallet». Conecta «Notificación» y «Subtítulo» a «Registrar aviso de Wallet».
3. Elige Compartir › Opciones › Archivo › Cualquiera. Guarda el archivo firmado como `Centavo/Resources/Registrar aviso de Wallet.shortcut`. Repite la exportación si cambia tu equipo.
4. Inspecciona una copia local con los comandos siguientes. Verifica el disparador, la acción, tu equipo y la ausencia de datos personales. Conserva la firma original. En macOS 26, volver a firmar elimina el disparador.
5. Prueba la importación desde «Agregar a Atajos». Reemplaza el atajo anterior, activa la automatización y comprueba que un pago se registre una sola vez.

```bash
salida="$(mktemp -d)"
python3 Tools/atajo/abrir.py "Centavo/Resources/Registrar aviso de Wallet.shortcut" "$salida"
plutil -p "$salida/x/Shortcut.wflow"
```

Para distribuir la automatización basta el archivo firmado. Mantén la copia desglosada fuera del repositorio.
