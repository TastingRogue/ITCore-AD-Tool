# Configuración de ITCore

ITCore no contiene datos de ninguna organización en el código. Todo sale de `config/itcore.config.json`.

## Puesta en marcha en otro dominio

1. Ejecuta `.\Setup-ITCore.ps1`. Detecta el dominio (si está RSAT) y pregunta dominio, OUs y grupo autorizado.
2. Opcional: abre `config/itcore.config.json` y activa `onboarding` o las integraciones (`"enabled": true`). Usa `config/itcore.config.example.json` como referencia de la estructura.
3. Ejecuta `.\Setup-ITCore.ps1 -UpdateSecrets` para guardar las claves y contraseñas de las integraciones activas.
4. Inicia `ITCore.ps1`.

Si la configuración falta o es inválida, la herramienta muestra qué campo falla y termina.

## Secciones

| Sección | Qué define |
|---------|-----------|
| `organization` | Título de la ventana, texto del icono de bandeja y autor en "About". |
| `domain` | `baseDn`, `dnsName` y `emailDomain` (sufijo del UPN y del correo). |
| `access.adminGroup` | Grupo de AD cuyos miembros pueden usar la herramienta. Se comprueba por SID, incluyendo grupos anidados. |
| `access.protectedGroups` | Grupos cuyos miembros nunca se deshabilitan desde offboarding (por defecto `Domain Admins`). |
| `ou` | DN completos de: `employees`, `disabledEmployees`, `computers`, `disabledComputers`. Deben estar dentro de `domain.baseDn`. |
| `offboarding.groupRemovalPattern` | Patrón `-like` de los grupos de los que se quita al usuario al deshabilitarlo (por defecto `*Employees*`). |
| `onboarding` | Alta de usuarios: países, empresas, departamentos, títulos y jefes. Ver abajo. |
| `reports` | Opcional. `maxRows`: filas máximas de un informe (por defecto 5000). Ver Informes. |
| `integrations` | `firewalls` (Sophos UTM), `redmine`, `office365` (Microsoft Graph), `slack` y `custom[]` (cualquier servicio REST). Todas son opcionales: lo que no uses se oculta. Ver [INTEGRATIONS.md](INTEGRATIONS.md). |

### onboarding

- `companies`: `{ "name", "office" }` o `{ "name", "remote": true }`. Las remotas listan las oficinas existentes en AD con el patrón `<officePrefix>-*-Remote`.
- `countries`: `name` (se muestra), `code` (atributo `c` y código de grupo), `officePrefix`, `groupName` (grupo al que se agrega el usuario, dentro de `groupContainer`), `companies` (nombres de `companies`), `addressFields` (`false` oculta calle/ciudad/código postal/móvil) y `fixedState`.
- `departments`: `code`, `managers` (nombre mostrado en AD; si hay uno solo, el selector queda bloqueado) y `titles`.
- `companyPhone` y `initialPasswordPrefix` se usan al crear la cuenta.
- `naming`: formatos de usuario y correo que se ofrecen al administrador. Ver [NAMING.md](NAMING.md).

Estas listas se pueden editar desde la pestaña **Onboarding lists** de ITCore, sin tocar el archivo (ver [USER-GUIDE.md](USER-GUIDE.md#onboarding-lists)). Cada guardado conserva la versión anterior en `config\backups\` (las últimas 10).

## Secretos

Se guardan en `infos/secrets/<nombre>.secret`, cifrados con DPAPI. Solo los lee el mismo usuario de Windows en el mismo equipo. Cada integración indica el nombre del secreto en su campo `secret`. Ningún secreto va en el JSON ni en el repositorio.

Limitación conocida: el modo `robot` de Slack (programa externo tuyo) recibe la contraseña como argumento de línea de comandos, así que es visible mientras se ejecuta. El modo `scim` no tiene este problema.

## Qué se versiona

`config/itcore.config.json` y `infos/` están en `.gitignore`. Se versiona `config/itcore.config.example.json`.

## Modo simulación (dry-run)

Con `"safety": { "dryRun": true }` toda acción de AD se registra pero no se ejecuta. El título de la ventana muestra `[DRY RUN]`. Úsalo para probar la herramienta en un dominio nuevo sin riesgo. Por defecto es `false`.

## Registro de auditoría

Cada acción de escritura (deshabilitar, habilitar, eliminar, desbloquear, restablecer contraseña, crear usuario) escribe una línea en `logs/itcore-AAAAMMDD.log` con fecha, administrador, acción, objetivo y resultado. Nunca se registran contraseñas ni claves. Los registros de más de 30 días se borran al iniciar.

## Pruebas

```powershell
Invoke-Pester -Path .\tests
```

Las pruebas no necesitan Active Directory: usan funciones de relleno para los cmdlets de AD.

## Interfaz

La interfaz usa solo WPF (sin MahApps, MaterialDesign ni otras DLL). Los colores están en `resources/Colors.Light.xaml` y `resources/Colors.Dark.xaml`; los estilos de controles en `resources/Theme.xaml`. Para cambiar la paleta de tu organización edita los valores `Brush.Primary`, `Brush.Nav` y similares en esos archivos.

Los avisos (`Success`, `Oops`, `Warning`) aparecen como notificaciones en la esquina de la ventana y se cierran solas. Las acciones destructivas piden confirmación en un cuadro modal. Las iconos son glifos de la fuente "Segoe MDL2 Assets" incluida en Windows 10 y 11.

Para ver cómo queda una pantalla sin abrir la herramienta:

```powershell
powershell -STA -File tools\Render-Xaml.ps1 -Xaml resources\MainWindow.xaml -Out captura.png -Theme dark -Tab 1 -ExpandAll
```

## Roles

- `access.adminGroup`: puede usar todo.
- `access.readOnlyGroup` (opcional): puede iniciar sesión, consultar y ejecutar informes, pero ITCore bloquea toda acción de escritura (deshabilitar, habilitar, eliminar, desbloquear, restablecer contraseña, crear usuario, carga masiva, Slack). Si alguien está en ambos grupos, gana `adminGroup`.
- `access.delegated` (opcional): permite iniciar sesión a un grupo de soporte y aplicar únicamente los desbloqueos de usuarios y los restablecimientos de contraseña definidos en sus reglas. El rol de solo lectura tiene prioridad sobre el rol delegado si la cuenta pertenece a ambos grupos.
- Si una credencial guardada no tiene archivo de rol, se trata como solo lectura.
- El título de la ventana muestra `[READ-ONLY]`.

Es una protección de la herramienta. La protección real es el permiso de la cuenta de AD guardada: para operadores de solo lectura usa una cuenta de AD sin permisos de escritura.

Agrega al objeto `access` la configuración de soporte delegado:

```json
"delegated": {
  "group": "IT Helpdesk",
  "rules": [
    { "ou": "OU=Support,DC=example,DC=test", "actions": ["UnlockUser", "ResetPassword"] },
    { "ou": "OU=Contractors,DC=example,DC=test", "actions": ["UnlockUser"] }
  ]
}
```

Cada regla cubre la OU y sus subordinadas. ITCore comprueba pertenencia al grupo, acción y ubicación antes de escribir y protege las cuentas de los grupos administrativos definidos. Delega esos mismos permisos al grupo en Active Directory para que el controlador de dominio también aplique el límite. [Delegación en Active Directory](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/delegation-control-wizard).

## Informes

Pestaña **Reports**. Todos son de solo lectura y no cambian el directorio.

| Informe | Qué muestra | Días |
|---------|-------------|------|
| Inactive users | Empleados habilitados sin inicio de sesión. `LastLogonDate` se replica cada 14 días aproximadamente, así que es una estimación. | 90 |
| Passwords expiring | Contraseñas que vencen pronto o que ya vencieron (días restantes negativos). | 14 |
| Locked accounts | Cuentas bloqueadas ahora. | no usa |
| Inactive computers | Equipos habilitados que no se conectan al dominio. Candidatos a deshabilitar o eliminar. | 90 |
| Password never expires | Empleados con la contraseña configurada para no vencer. Normal en cuentas de servicio, un riesgo en personas. | no usa |
| New accounts | Empleados creados en los últimos días. Sirve para comprobar que cada alta fue solicitada. | 30 |
| Disabled but not moved | Usuarios deshabilitados que siguen en la OU de empleados. La baja normalmente los mueve. | no usa |
| Privileged group members | Miembros, incluso anidados, de los grupos de `access.protectedGroups`. Revisa quién tiene derechos de administrador. | no usa |
| Domain account activity | Eventos de administración de cuentas en los controladores configurados. | 7 |
| Deleted accounts | Usuarios y equipos recuperables. El botón de restauración requiere el rol administrador. | no usa |

Los informes de empleados y equipos usan `ou.employees` y `ou.computers`.

Cómo se usa:

1. Elige el informe. Debajo aparece una descripción y, si hace falta, el campo de días con su nombre y un valor por defecto.
2. Pulsa **Run**. La ventana sigue respondiendo mientras se consulta AD.
3. Escribe en el cuadro de búsqueda de **Results** para filtrar. El filtro busca en todas las columnas y no distingue mayúsculas. El estado muestra "N de M resultado(s)".
4. Haz doble clic en una fila para abrir esa cuenta en la pestaña AD Users o AD Computers.
5. **Export CSV** guarda las filas que se ven (después del filtro). Las celdas que empiezan por `=`, `+`, `-` o `@` se prefijan con `'` para que Excel no las ejecute como fórmulas.

Al cambiar de informe se vacía la lista, para que una exportación nunca mezcle dos informes.

### Límite de filas

Un informe muestra como máximo `reports.maxRows` filas, para que un dominio grande no congele la ventana. Por defecto son 5000 (mínimo 100, máximo 100000). Cuando se llega al límite, el estado lo dice ("Limitado a N filas"). Para cambiarlo:

```json
"reports": { "maxRows": 10000 }
```

Los informes programados exportan todas las filas salvo los de actividad de cuentas del dominio y cuentas eliminadas, que conservan su límite.

### Actividad de cuentas del dominio

Agrega los servidores que quieras consultar, usando los nombres de tus controladores:

```json
"reports": {
  "maxRows": 5000,
  "auditDomainControllers": ["dc01.ad.contoso.com", "dc02.ad.contoso.com"]
}
```

El informe usa la cuenta de Windows que ejecuta ITCore. Esa cuenta necesita acceso de lectura al registro **Security** de cada controlador por RPC. En los controladores debe estar habilitada la política de auditoría de administración de cuentas. Si falla la consulta de un controlador, el informe muestra el error para que puedas resolverlo antes de consultar el historial completo.

El intervalo es de 1 a 31 días. El resultado muestra el controlador, el ID de evento y de registro, la cuenta afectada y la cuenta que inició la acción cuando el evento la informa. Un intento de restablecimiento de contraseña puede representar éxito o fallo. La cobertura depende de los controladores configurados, la auditoría y su retención. `reports.maxRows` limita también la salida por línea de comandos de este informe.

### Papelera de Active Directory

Agrega `"recycleBinEnabled": true` a `access` para mostrar **Cuentas eliminadas** a los administradores de ITCore. La papelera del bosque debe estar habilitada de antemano y la cuenta debe poder leer y restaurar objetos eliminados en AD. [Papelera de Active Directory](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/adac/active-directory-recycle-bin).

Selecciona un usuario o equipo recuperable y confirma su ubicación original. ITCore exige que el contenedor siga existiendo, respeta `safety.dryRun` y audita la restauración por identificador del objeto. Revisa el estado y las membresías de la cuenta después de recuperarla. `reports.maxRows` limita este listado, también por línea de comandos.

Ejecuta `tools\Test-Setup.ps1` con la cuenta de Windows que usará ITCore. La comprobación consulta las OUs y el grupo de soporte configurados, verifica si la papelera está habilitada e intenta leer un evento de seguridad por controlador de auditoría. La restauración y los permisos de escritura delegados se validan por separado en un dominio de prueba.

### Informes programados

`tools\Run-Report.ps1` ejecuta un informe sin abrir la ventana, lo guarda como CSV y puede enviarlo por correo. Usa los derechos del usuario de Windows que lo ejecuta, y no cambia nada en el directorio.

```powershell
.\tools\Run-Report.ps1 -List                                   # informes disponibles
.\tools\Run-Report.ps1 -Report inactive-users -Days 90 -OutDir D:\Informes
.\tools\Run-Report.ps1 -Report locked-accounts -SmtpServer smtp.empresa.com -From itcore@empresa.com -To soporte@empresa.com -SkipEmpty
```

El archivo se llama `itcore-<informe>-AAAAMMDD-HHMM.csv`. Los de más de 30 días del mismo informe se borran (`-KeepDays` lo cambia). Sin `-OutDir` se usa la carpeta `exports\`. Con `-SkipEmpty` solo se envía el correo si hay filas. El archivo se guarda siempre.

Para que se ejecute solo, crea una tarea programada de Windows con la misma herramienta:

```powershell
.\tools\Run-Report.ps1 -Report privileged-members -Register -Frequency Weekly -DayOfWeek Monday -At 07:30 -OutDir D:\Informes
.\tools\Run-Report.ps1 -Report privileged-members -Unregister
```

La tarea se llama `ITCore report <informe>` y se ejecuta con tu usuario **solo mientras ese usuario tiene la sesión iniciada**, así no se guarda ninguna contraseña. Si necesitas que corra sin sesión, cambia la tarea en el Programador de tareas y usa una cuenta de servicio con permiso de lectura en AD. Para el correo, el servidor SMTP debe aceptar mensajes de ese equipo (`Send-MailMessage` no guarda credenciales).

Para añadir otro informe: crea la función en `src\Reports\Reports.ps1`, agrégala a `Get-ITCoreReportCatalog` y añade una entrada `ComboBoxItem` con el mismo `Uid` en la pestaña Reports de `resources\MainWindow.xaml`. Una prueba falla si falta alguna de las dos partes.

## Carga masiva (CSV)

Pestaña **Bulk (CSV)**. El archivo tiene las columnas `Action,Identity`:

```
Action,Identity
UnlockAccount,ana.perez
DisableUser,juan.lopez
DisableComputer,PC-0142
```

Acciones: `DisableUser`, `EnableUser`, `UnlockAccount`, `DisableComputer`, `EnableComputer`. Máximo 500 filas.

1. Al abrir el archivo se valida y se muestra una vista previa. Filas inválidas (acción desconocida, identidad con caracteres no permitidos, duplicadas) no se ejecutan.
2. **Apply** pide confirmación con el resumen. Cada fila es independiente: un error no detiene el resto.
3. `DisableUser` se bloquea para miembros de `access.protectedGroups`.
4. Con `safety.dryRun` activo no se cambia nada y la columna Result lo indica.
5. Cada fila queda en el registro de auditoría.

## Slack por API (recomendado)

`integrations.slack.mode`:

- `scim`: usa la API oficial SCIM de Slack. Busca al usuario por correo y lo desactiva. Necesita un plan de pago con SCIM y un token de administrador (`xoxp-...`) guardado con `Setup-ITCore.ps1 -UpdateSecrets`. Documentación: https://docs.slack.dev/admins/scim-api/
- `robot`: ejecuta un programa externo que aportas tú. Indica su ruta en `integrations.slack.robotPath`. ITCore no incluye ningún robot.

Si el correo coincide con más de un usuario, o con ninguno, no se cambia nada y se muestra el motivo.

## Actualizaciones

`updates.versionUrl` apunta a un JSON con `{"version": "2.3.0", "notes": "..."}` en https, un recurso compartido (UNC) o una ruta local. La ventana About avisa si hay una versión más nueva. ITCore nunca descarga ni ejecuta código por sí solo.

## Idioma

`organization.language`: `auto` (por defecto) sigue el idioma de Windows; también puedes poner `en` o `es`. Si no existe un archivo para ese idioma, se muestra en inglés.

Los textos están en `resources\lang\<código>.json`. Cada clave es el texto en inglés y su valor es la traducción. Las frases con datos usan marcadores `{0}`, `{1}`; la traducción debe conservarlos, pero puede cambiarles el orden:

```json
{ "name": "Español", "strings": { "Account {0} has been successfully deleted": "La cuenta {0} se eliminó correctamente" } }
```

Para agregar un idioma: copia `es.json` como `fr.json`, traduce los valores y pon `"language": "fr"`. Si el texto de una clave no está en el archivo, se muestra en inglés (nunca falla la pantalla).

Cuando cambies textos del programa, ejecuta `.\tools\Extract-Strings.ps1 -Check es`: lista las claves nuevas que faltan y las que ya no se usan. La prueba `Translator.Tests.ps1` falla si falta alguna traducción o si una traducción pierde un marcador.

Limitaciones: los nombres de las integraciones propias (`label`) y los valores que vienen de Active Directory no se traducen. El título de la ventana usa `organization.toolTitle` tal como está.
## Búsqueda global

La primera pestaña, **Search**, busca usuarios y equipos a la vez por nombre, cuenta, correo o nombre de equipo (mínimo 2 caracteres; Enter también busca). Muestra estado (habilitado, deshabilitado, bloqueado) y hasta 50 resultados. Un doble clic abre el resultado en su pestaña (AD Users o AD Computers) y ejecuta esa consulta. Solo lee: no cambia nada. El texto escrito se limpia antes de usarlo en el filtro (sin comodines ni sintaxis de filtro).

## Tareas en segundo plano

La búsqueda, los informes y la aplicación de archivos masivos se ejecutan fuera del hilo de la ventana. La ventana sigue respondiendo mientras Active Directory contesta, el botón se desactiva mientras la tarea corre, y no se puede lanzar dos veces la misma tarea. La tarea usa la misma configuración, rol, modo de simulación y credencial guardada. Un error aparece como aviso y queda en el registro.

Siguen en el hilo de la ventana, a propósito: la baja de usuarios y el inicio de sesión de Microsoft 365, porque la autenticación interactiva de Microsoft necesita la ventana.
