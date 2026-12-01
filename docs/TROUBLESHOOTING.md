# Problemas frecuentes

| Síntoma | Causa probable | Solución |
|---------|----------------|----------|
| Al iniciar dice que falta el módulo `ActiveDirectory` | RSAT no está instalado | Como administrador: `Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0` (Windows 10/11) o `Install-WindowsFeature RSAT-AD-PowerShell` (Server). |
| No puedo iniciar sesión | La cuenta no está en `access.adminGroup` | Añade la cuenta al grupo o corrige el nombre del grupo en la configuración. |
| No hay archivo de configuración | Primera ejecución | Ejecuta `.\Setup-ITCore.ps1` o copia `config\itcore.config.example.json` a `config\itcore.config.json`. |
| Error al leer la configuración | JSON con una coma de más o un campo obligatorio vacío | El mensaje indica el campo. Compara con el ejemplo. |
| Cada acento aparece como dos o tres símbolos raros | Archivo guardado con otra codificación | Ejecuta `.\tools\Test-Encoding.ps1 -Fix`. |
| Una integración no aparece | Está desactivada | Pon `enabled: true` y guarda su secreto con `Setup-ITCore.ps1 -UpdateSecrets`. `-ListIntegrations` muestra el estado. |
| Error al leer un secreto | Los secretos DPAPI solo los lee el mismo usuario de Windows en el mismo equipo | Vuelve a guardarlos con `Setup-ITCore.ps1 -UpdateSecrets`. |
| Slack no desactiva al usuario | El correo coincide con cero o varios usuarios | ITCore no cambia nada en ese caso. Revisa el correo en Slack. |
| El correo que quiero aparece desactivado en Onboarding | Ya existe en `mail`, `proxyAddresses`, `userPrincipalName` o `sAMAccountName` | Elige otra opción. Ver [NAMING.md](NAMING.md). |
| Las acciones no cambian nada en AD | `safety.dryRun` está en `true` (el título muestra `[DRY RUN]`) | Ponlo en `false`. |
| Las acciones fallan con "permiso denegado" | Rol de solo lectura, o la cuenta de AD no tiene permiso | Revisa `access.readOnlyGroup` y los permisos de la cuenta. |
| Windows bloquea el script | Archivos descargados | `Get-ChildItem -Recurse | Unblock-File` en la carpeta, o firma los scripts con `Sign-Scripts.ps1`. |
| Quiero volver a una configuración anterior | Cambiaste las listas del alta y algo no quedó bien | Cada guardado deja una copia en `config\backups\` (las últimas 10). Copia la que quieras sobre `config\itcore.config.json` y reinicia ITCore. |
| El informe dice "Limitado a N filas" | Se llegó a `reports.maxRows` | Súbelo en la configuración (`"reports": {"maxRows": 10000}`), filtra por días, o usa `tools\Run-Report.ps1`, que guarda todas las filas. |
| `Test-Setup.ps1` marca `[FAIL]` en un grupo del alta | El grupo del país no está en `onboarding.groupContainer` | Crea el grupo o corrige su nombre en la pestaña Onboarding lists. |
| La ventana no se ve al abrir | El tamaño guardado era de otro monitor | ITCore la acerca a la pantalla sola. Si no, borra `infos\ui-state.json`. |
| Guardé una lista y dice que no es válida | Falta algo que exige la configuración (un jefe, un puesto, una oficina) | El mensaje dice qué. El archivo no se toca hasta que sea válido. |


## Dónde mirar


- La pestaña **Activity log** muestra el registro dentro de la ventana, con filtros.
- Archivo del registro: `logs\itcore-AAAAMMDD.log`.
- `.\tools\Test-Setup.ps1` comprueba tu configuración contra tu AD.
- Ejecuta con `"safety": {"dryRun": true}` para ver qué haría sin cambiar nada.
