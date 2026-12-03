<div align="center">
<img src="resources/itcore.png" width="80" height="80" alt="Logo de ITCore">
</div>

# ITCore AD Tool

**Aplicación de escritorio para equipos de soporte que administran Active Directory en Windows.** Busca usuarios y equipos, tramita altas y bajas, revisa operaciones masivas antes de aplicarlas y genera informes desde una sola ventana. Configura el dominio, las unidades organizativas (OU) y las integraciones para tu organización.

[![Versión 2.3.0](https://img.shields.io/badge/versi%C3%B3n-2.3.0-2563eb)](docs/CHANGELOG.md) ![Windows](https://img.shields.io/badge/plataforma-Windows-1d4ed8) ![PowerShell 5.1 y WPF](https://img.shields.io/badge/PowerShell_5.1-WPF-334155)

[Inicio rápido](#inicio-rápido) · [Funciones](#qué-hace) · [Interfaz](#interfaz) · [Documentación](#documentación)

## Inicio rápido

Para explorar ITCore en Windows sin dominio ni RSAT, abre `Demo.cmd` desde el repositorio o el ZIP. La demo usa datos ficticios y simula las operaciones. [Guía del modo demo](docs/USER-GUIDE.md#modo-demo).

1. En un equipo Windows con RSAT y acceso a un dominio de prueba, abre `Install.cmd` para iniciar el asistente.
2. Revisa la configuración del dominio y conserva `safety.dryRun` en `true` durante la validación inicial.
3. Sigue la [primera prueba en un dominio real](docs/FIRST-TEST.md), desde la comprobación de la configuración hasta el recorrido de altas y bajas.

Desde el código fuente también puedes generar el ZIP y su archivo SHA-256 con `.\tools\Build-Package.ps1`. Cada ejecución exitosa de [CI en GitHub](https://github.com/TastingRogue/ITCore-AD-Tool/actions/workflows/ci.yml) conserva el paquete como artefacto `itcore-package` mientras esté disponible.

## Apoya a ITCore

Las donaciones ayudan a mantener ITCore y a seguir mejorando la aplicación, las pruebas y la documentación.

[![Patrocinar en GitHub](https://img.shields.io/badge/Patrocinar_en_GitHub-%E2%99%A5-ea4aaa?style=for-the-badge&logo=githubsponsors&logoColor=white)](https://github.com/sponsors/TastingRogue)
[![Invitar un café](https://img.shields.io/badge/Buy_Me_a_Coffee-FFDD00?style=for-the-badge&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/TastingRogue)
[![Dar una estrella en GitHub](https://img.shields.io/badge/Dar_una_estrella-181717?style=for-the-badge&logo=github&logoColor=white)](https://github.com/TastingRogue/ITCore-AD-Tool)

## Requisitos

| Requisito | Detalle |
|-----------|---------|
| Windows 10/11 o Server 2016+ | Usa la fuente de iconos `Segoe MDL2 Assets`. |
| PowerShell 5.1 | Viene con Windows. |
| Módulo `ActiveDirectory` (RSAT) | Cliente: `Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0` (como administrador). Servidor: `Install-WindowsFeature RSAT-AD-PowerShell`. |
| Acceso a un controlador de dominio | Normalmente, un equipo unido al dominio. |
| Una cuenta de AD con permisos de administración | La herramienta usa esa cuenta para las acciones de escritura. |

ITCore comprueba esto al iniciar y te dice qué falta y cómo arreglarlo.

## Instalación

Descomprime `ITCore-<versión>.zip` y elige una opción. Ninguna necesita ser administrador, salvo instalar RSAT.

**Con preguntas (doble clic):** ejecuta `Install.cmd`. Copia los archivos a `%LOCALAPPDATA%\ITCore`, crea el acceso directo en el menú Inicio y lanza el asistente (dominio, OUs, grupo autorizado, formato de correo). Detecta el dominio si tienes RSAT.

**Automática, sin preguntas:**

```powershell
.\Install-ITCore.ps1 -Silent
```

Detecta el dominio del equipo, crea la configuración con `"safety": {"dryRun": true}` (no cambia nada en AD), instala y abre ITCore. Si el equipo no está unido a un dominio, instala sin configuración y te dice cómo continuar.

Para instalar en muchos equipos con la misma configuración:

```powershell
.\Install-ITCore.ps1 -Silent -ConfigTemplate \\servidor\recurso\itcore.config.json -InstallRsat
```

`-ConfigTemplate` copia una configuración ya preparada y la valida. `-InstallRsat` instala el módulo de AD si falta (solo si ejecutas PowerShell como administrador).

Otras opciones: `-InstallPath`, `-StartWithWindows`, `-SkipSetup`, `-NoShortcuts`, `-NoLaunch`.

**Después de instalar**

1. Abre **ITCore** desde el menú Inicio. Aparece un icono en la bandeja; haz clic para abrir la ventana e inicia sesión con tu cuenta de administrador.
2. Revisa `config\itcore.config.json` (OUs, onboarding, integraciones; ver [docs/CONFIGURATION.md](docs/CONFIGURATION.md)).
3. Con `dryRun` en `true` todo se registra y nada cambia. Ponlo en `false` cuando las pruebas salgan bien.

Para actualizar, ejecuta `Install-ITCore.ps1` de la versión nueva. Reemplaza el programa y conserva `config\`, `infos\` y `logs\`.

Para desinstalar: `.\Install-ITCore.ps1 -Uninstall` (o `-Uninstall -KeepData` para conservar la configuración).

## Qué hace

- **AD Users / AD Computers:** busca, muestra el estado (activo, bloqueado, vencido, deshabilitado, ping), grupos, desbloqueo, contraseña, habilitar, deshabilitar y eliminar. Eliminar pide escribir el nombre de la cuenta.
- **Onboarding:** alta de usuarios. Ofrece varios formatos de correo y nombre de usuario (`first.last`, `flast`, etc.) y marca los que ya existen. Ver [docs/NAMING.md](docs/NAMING.md).
- **Onboarding lists:** agrega, edita o elimina países, empresas, departamentos (con jefes y puestos) y formatos de correo desde la ventana, sin tocar el JSON. Guarda una copia de seguridad en cada cambio.
- **Offboarding:** deshabilita, mueve a la OU de deshabilitados, quita grupos y, de forma opcional, bloquea cuentas en otros servicios (Microsoft 365, Slack, Redmine, Sophos UTM, Okta, GitHub o cualquiera con API REST). Solo aparece lo que tú actives. Ver [docs/INTEGRATIONS.md](docs/INTEGRATIONS.md).
- **Search:** busca usuarios y equipos a la vez; doble clic para abrir.
- **Reports:** informes de solo lectura sobre usuarios, equipos, grupos privilegiados y actividad de cuentas del dominio, con filtro y exportación a CSV. También se pueden ejecutar sin ventana y programar.
- **Bulk (CSV):** altas de usuarios y acciones sobre cuentas existentes con vista previa y confirmación.
- **Activity log:** el registro de auditoría dentro de la ventana, con filtro por tipo, período y texto.
- Tema claro y oscuro, español e inglés (`organization.language`), modo de simulación, rol de solo lectura, teclado y lectores de pantalla, y recuerda el tamaño y la posición de la ventana.

## Interfaz

Las capturas se generaron desde las vistas de la aplicación sin conexión a Active Directory.

| Reportes · tema claro | Usuarios · tema oscuro |
| --- | --- |
| [![Vista de reportes con selector de informe y exportación a CSV](docs/screenshots/reports-light.png)](docs/screenshots/reports-light.png) | [![Vista de usuarios con búsqueda y estado de la cuenta](docs/screenshots/users-dark.png)](docs/screenshots/users-dark.png) |

## Configuración

Todo está en `config\itcore.config.json`. La guía completa está en [docs/CONFIGURATION.md](docs/CONFIGURATION.md). Para conectar otros servicios: `.\Setup-ITCore.ps1 -ListIntegrations` y `-AddIntegration`. Las contraseñas y claves de API **no** van en el archivo: se guardan cifradas (DPAPI, ligadas a tu usuario de Windows) con:

```powershell
.\Setup-ITCore.ps1 -UpdateSecrets
```

## Seguridad en pocas líneas

- Las credenciales y claves nunca se guardan en texto plano ni en el repositorio.
- Cada acción de escritura queda en `logs\` con fecha, administrador, objetivo y resultado.
- Rol de solo lectura bloquea toda escritura. La protección real es el permiso de la cuenta de AD: para operadores de solo lectura, usa una cuenta sin permisos de escritura.
- Los CSV exportados neutralizan fórmulas de hoja de cálculo.
- ITCore no descarga ni ejecuta código por sí solo.

## Documentación

| Documento | Para qué |
|-----------|----------|
| [docs/FIRST-TEST.md](docs/FIRST-TEST.md) | Primera prueba en tu dominio, paso a paso. Empieza aquí. |
| [docs/USER-GUIDE.md](docs/USER-GUIDE.md) | Uso diario de cada pestaña. |
| [docs/CONFIGURATION.md](docs/CONFIGURATION.md) | Todas las opciones de `itcore.config.json` e informes programados. |
| [docs/NAMING.md](docs/NAMING.md) | Formatos de usuario y correo en el alta. |
| [docs/INTEGRATIONS.md](docs/INTEGRATIONS.md) | Microsoft 365, Slack, Redmine, firewall y APIs REST. |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | Problemas frecuentes. |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Estructura, pruebas y herramientas para desarrollo. |
| [Historial de cambios](docs/CHANGELOG.md) | Versión del código y cambios incluidos. |
| [Plan de modernización](docs/PLAN.md) | Contexto y decisiones de la modernización. |
| [Guía de contribución](docs/CONTRIBUTING.md) | Validar cambios y reportar problemas. |
| [Política de seguridad](docs/SECURITY.md) | Canal para reportar vulnerabilidades. |

## Herramientas de administración

Van dentro del paquete, en `tools\`:

```powershell
.\tools\Test-Setup.ps1                                  # comprueba tu configuración contra tu AD (solo lee)
.\tools\Run-Report.ps1 -List                            # informes que se pueden ejecutar sin ventana
.\tools\Run-Report.ps1 -Report inactive-users -OutDir D:\Informes
```

## Para quien mantiene el proyecto

```powershell
.\tools\Run-Tests.ps1                     # pruebas, codificación y traducción (no necesitan AD)
.\tools\Run-Smoke.ps1                     # recorre la ventana real con un AD simulado
.\tools\Build-Package.ps1                 # crea dist\ITCore-<versión>.zip y su SHA-256
.\tools\Test-Encoding.ps1 -Fix            # revisa y repara acentos y codificación
.\tools\Capture-Screens.ps1               # guarda una imagen de cada pantalla en img\
```

El resto de herramientas y la estructura de carpetas están en [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Para otra organización, ejecuta `Setup-ITCore.ps1` o copia `config\itcore.config.example.json`.
