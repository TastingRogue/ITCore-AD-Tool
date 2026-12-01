# Arquitectura y desarrollo

Para quien mantiene o amplía ITCore.

## Idea general

`ITCore.ps1` arranca la ventana WPF y conecta los botones con funciones. La lógica que no depende de la ventana está en módulos de `src\` para poder probarla sin Active Directory. Las pestañas no consultan AD por su cuenta: llaman a esos módulos.

## Carpetas

| Carpeta | Contenido |
|---------|-----------|
| `ITCore.ps1` | Arranque, ventana y eventos de cada pestaña. |
| `src\Core` | `Config` (lee y valida la configuración), `ListsEditor` (edita las listas del alta y guarda con copia de seguridad), `Logging`, `LogViewer` (lee el registro), `Auth` (roles), `UiState` (tamaño y posición de la ventana), `Preflight` (comprueba la configuración contra AD), `Version`, `Requirements`, `I18n` (idioma), `Background` (tareas en segundo plano). |
| `src\AD` | `Actions` (acciones de AD con registro y simulación), `Lookup` (búsquedas de usuarios y equipos, estado de la cuenta, vencimiento de contraseña, ping), `Bulk` (CSV), `Onboarding`, `Naming` (formatos de usuario y correo), `Offboarding`, `Search`. |
| `src\Reports` | `Reports` (catálogo de informes, filtro y exportación), `Scheduled` (informes sin ventana, correo y tareas programadas). |
| `src\Integrations` | `Slack`, `M365` (Microsoft Graph), `Custom` (cualquier API REST). |
| `src\UI` | `Dialogs.cs` (avisos, diálogos y confirmación escribiendo el nombre), `Translator.cs` (traducción) y `Accessibility.ps1` (nombres para lectores de pantalla). |
| `resources` | XAML de ventanas, `Theme.xaml`, colores claro y oscuro, logo, iconos, `lang\es.json`. |
| `config` | `itcore.config.example.json` y plantillas en `config\integrations`. |
| `tests` | Pruebas Pester y escenarios de humo (`tests\smoke`). |
| `tools` | Herramientas de desarrollo y de administración. |
| `docs` | Documentación. |
| `.github\workflows` | Integración continua. |

## Reglas de diseño

- Toda escritura en AD pasa por `src\AD\Actions.ps1`: comprueba el rol, respeta `dryRun` y deja una línea en el registro.
- Nada específico de una organización va en el código. Va en `config\itcore.config.json`.
- Los secretos se guardan con DPAPI en `infos\secrets`. Nunca en el JSON.
- Las integraciones son opcionales. Si una está desactivada, su opción no aparece en pantalla.
- Un fallo en una integración no detiene a las demás.
- Una consulta lenta (informes, búsqueda, ping) corre en segundo plano con `Start-ITCoreBackground`, para que la ventana siga respondiendo.
- Cambiar la configuración desde el programa se hace sobre una copia, se valida con las mismas reglas que al arrancar y recién entonces se escribe, con copia de la versión anterior.
- Borrar una cuenta pide escribir su nombre (`ShowTypedConfirmation`).

## Codificación de archivos

- Los `.ps1`, `.psm1` y `.cs` con caracteres no ASCII se guardan en UTF-8 **con BOM**. Windows PowerShell 5.1 lee un archivo sin BOM como ANSI y rompe los acentos.
- Los `.md`, `.json` y `.xaml` van en UTF-8 sin BOM.
- Toda lectura de JSON o texto indica `-Encoding UTF8`.
- `tools\Test-Encoding.ps1` revisa todo el proyecto. Con `-Fix` repara acentos corruptos y añade el BOM que falte. La prueba `tests\Encoding.Tests.ps1` falla si queda algún problema.

## Trampas conocidas de PowerShell 5.1

- `@($listaGenerica)` puede dar "Argument types do not match". Usa `.ToArray()`.
- `return , $array` devuelve un arreglo dentro de otro si el llamador lo envuelve con `@()`. Devuelve el arreglo sin la coma.
- Una función que devuelve una lista vacía no devuelve nada: el llamador debe envolverla con `@()`.
- `ConvertTo-Json` escribe un arreglo de un solo elemento como arreglo solo si el valor ya es un arreglo. Al armar objetos para guardar, usa `@(...)`.
- En un argumento de comando, `{ ... }.GetNewClosure()` no se evalúa. Pasa las variables como parámetro (ver `Save-ListsChange -Vars`).
- Un filtro `-like` o una cadena que pasa el usuario nunca se concatena en una consulta: va en una variable, como en `Find-ITCoreUser`.

## Pruebas

```powershell
.\tools\Run-Tests.ps1
```

Ejecuta las pruebas Pester, la revisión de codificación y la comprobación de la traducción al español. Falla (código 1) si algo no pasa. No necesita AD: usa funciones simuladas. Se inicia solo en modo STA, porque algunas pruebas crean ventanas WPF. Para una sola prueba: `.\tools\Run-Tests.ps1 -Path .\tests\Reports.Tests.ps1`.

Prueba de la ventana completa con un AD simulado:

```powershell
.\tools\Run-Smoke.ps1                    # todos los escenarios
.\tools\Run-Smoke.ps1 -Only lookup       # uno
```

Cada escenario de `tests\smoke` abre la ventana real, hace clic y escribe lo que ocurrió en `%TEMP%\smoke.txt`. Hay que leer las líneas: no juzga solo. `lists` guarda la configuración, así que `Run-Smoke.ps1` lo ejecuta sobre una copia.

Captura de una pantalla sin iniciar sesión:

```powershell
powershell -STA -File tools\Render-Xaml.ps1 -Xaml resources\MainWindow.xaml -Out captura.png -Theme dark -Tab 1 -ExpandAll
```

Nada de esto sustituye una prueba en un dominio real. Ver [FIRST-TEST.md](FIRST-TEST.md).

## Integración continua

`.github\workflows\ci.yml` ejecuta `tools\Run-Tests.ps1` y `tools\Build-Package.ps1` en cada cambio y guarda el paquete como artefacto. Solo funciona si el repositorio está en GitHub. No se pudo probar desde aquí.

## Herramientas

| Herramienta | Para qué |
|-------------|----------|
| `tools\Run-Tests.ps1` | Pruebas, codificación y traducción. Es lo que ejecuta la integración continua. |
| `tools\Run-Smoke.ps1` | Escenarios de humo con la ventana real y un AD simulado. |
| `tools\Test-Setup.ps1` | Comprueba la configuración contra tu AD (OUs, grupos, jefes, claves). Solo lee. Va en el paquete. |
| `tools\Run-Report.ps1` | Ejecuta un informe sin ventana, lo guarda en CSV, lo envía por correo o lo programa. Va en el paquete. |
| `tools\Build-Package.ps1` | Crea `dist\ITCore-<versión>.zip` y su SHA-256. |
| `tools\Sign-Scripts.ps1` | Firma los scripts de un paquete con tu certificado. |
| `tools\New-ITCoreIcon.ps1` | Regenera el icono desde `resources\Logo.xaml`. |
| `tools\Extract-Strings.ps1` | Busca textos sin traducir. `-Check es` falla si falta o sobra alguno. |
| `tools\Test-Encoding.ps1` | Revisa y repara la codificación. |
| `tools\Smoke-Test.ps1` | Ejecuta un escenario con un AD simulado. |
| `tools\Render-Xaml.ps1` | Genera una imagen de una pantalla. |
| `tools\Capture-Screens.ps1` | Guarda en `img\` una imagen de cada vista (claro y oscuro, tamaño completo y mínimo). No necesita AD. |

## Añadir cosas

- **Un idioma:** copia `resources\lang\es.json`, tradúcelo y pon `organization.language`.
- **Un texto nuevo en pantalla:** añade la clave a `es.json` y ejecuta `Extract-Strings.ps1 -Check es`. Los textos que se arman en módulos se listan en `$moduleTexts` de esa herramienta.
- **Una integración REST:** copia una plantilla de `config\integrations` a `integrations.custom[]`. Ver [INTEGRATIONS.md](INTEGRATIONS.md).
- **Un formato de correo:** añade una entrada a `$Global:ITCoreNameAliases` en `src\AD\Naming.ps1` y una prueba en `tests\Naming.Tests.ps1`.
- **Un informe:** crea la función en `src\Reports\Reports.ps1`, agrégala a `Get-ITCoreReportCatalog` y añade el `ComboBoxItem` con el mismo `Uid` en la pestaña Reports. Una prueba falla si falta una de las dos partes. Sirve también para `Run-Report.ps1`.
- **Una lista editable del alta:** la clave de cada lista está en `$Global:ITCoreListKeys` (`src\Core\ListsEditor.ps1`). Las reglas de cada elemento van en `New-ITCoreListItem`.
