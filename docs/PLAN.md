# Plan de modernización de ITCore

> **Estado:** las fases 0 a 5 están implementadas y probadas con un AD simulado. Falta validar en un dominio real (usa `safety.dryRun` al principio). Ver [README](../README.md) y [FIRST-TEST.md](FIRST-TEST.md).

## Objetivo
1. Que cualquier organización pueda usar ITCore apuntando a su propio Active Directory, sin editar código.
2. Renovar la interfaz (UI/UX).
3. Corregir los problemas de seguridad y de código encontrados en el análisis.

## Supuestos (confirmar)
- "Usable por cualquiera" significa portable a cualquier dominio AD mediante configuración, no distribuir a terceros sin control de acceso.
- Se mantiene PowerShell 5.1 + WPF. No se migra a otro lenguaje.
- Slack/Office/onboarding se vuelven módulos opcionales que se activan por configuración.

## Fase 0. Seguridad y limpieza (bloqueante)
| # | Tarea | Resultado |
|---|-------|-----------|
| 0.1 | Rotar la contraseña de la cuenta de servicio expuesta | Credencial expuesta invalidada |
| 0.2 | Añadir `.gitignore` (`infos/`, binarios, logs) y quitar `infos/` del índice | No se versionan credenciales |
| 0.3 | Limpiar historial de git (`git filter-repo`) si el repositorio se comparte | Secretos fuera del historial |
| 0.4 | Sustituir la clave fija `1..16` por DPAPI (sin `-Key`) o pedir credenciales por sesión | Cifrado ligado al usuario de Windows |
| 0.5 | Corregir errores: línea 22 (`ElseIf`), 1406 (`-Force`), 1507-1515 (`-PassThru`), `$Current_Version` | Sin fallos conocidos |

## Fase 1. Arquitectura y configuración
Estructura propuesta:

```
ITCore/
  ITCore.ps1                 # solo arranque
  config/itcore.config.json  # dominio, OUs, grupo admin, módulos activos
  src/
    Core/       (Config, Logging, Credentials, Auth)
    AD/         (Users, Computers, Groups)
    Modules/    (Onboarding, Offboarding, Slack, Office)
    UI/         (Views/*.xaml, ViewModels, Styles, Strings)
  tests/        (Pester)
```

Configuración que sale del código:
- Dominio y base DN (hoy un valor fijo en el código).
- OU de equipos activos y deshabilitados.
- OU y plantilla de usuarios nuevos, formato de usuario y de correo.
- Grupo autorizado (hoy "IT"), validado por SID o DN.
- Módulos activos (Slack, Office) y sus URL.
- Idioma de la interfaz.

Primer arranque: asistente que detecta el dominio (`Get-ADDomain`), propone valores y genera el archivo de configuración.

## Fase 2. Refactor del código
- Dividir las 3670 líneas en funciones por dominio (usuarios, equipos, onboarding) y quitar el código repetido de los bloques `Clear_*` y de visibilidad.
- Una sola función por acción de AD, con `-Credential` opcional (se elimina el respaldo silencioso sin credenciales).
- Manejo de errores uniforme (`try/catch` + `-ErrorAction Stop`) y registro en archivo con rotación.
- Rutas con `$PSScriptRoot`, sin depender del directorio actual.
- Reemplazar `LoadWithPartialName` por `Add-Type -AssemblyName`.
- Pruebas con Pester para la lógica que no depende de la interfaz (formato de usuario, validaciones, lectura de configuración).
- Acciones destructivas (eliminar usuario o equipo, reset de contraseña) con confirmación, registro de auditoría y modo `-WhatIf`.

## Fase 3. UI/UX
Problemas actuales: una ventana grande con bloques que se muestran y ocultan a mano, mensajes con cuadros emergentes, sin búsqueda unificada, textos en inglés fijos.

Propuesta:
- **Navegación lateral:** Inicio, Usuarios, Equipos, Onboarding, Offboarding, Configuración, Registro.
- **Búsqueda global** (usuario o equipo) con resultados en tabla y panel de detalle.
- **Panel de detalle** con estado visible (activo, bloqueado, expirado) mediante chips de color, y acciones agrupadas.
- **Notificaciones no bloqueantes** (snackbar) en lugar de cuadros modales. Modal solo para acciones destructivas.
- **Asistentes** para onboarding y offboarding con pasos y vista previa de los cambios antes de aplicar.
- **Tema claro/oscuro** y escala correcta en pantallas de alta resolución.
- **Accesibilidad:** navegación por teclado, contraste, nombres de controles.
- **Idiomas:** textos en un archivo de recursos (es/en).
- Operaciones largas en segundo plano (runspace) para que la ventana no se congele.

Entregable previo a implementar: maqueta de las pantallas para aprobarla.

## Fase 4. Mejoras funcionales
- Operaciones masivas desde CSV (altas, bajas, grupos) con vista previa.
- Exportar resultados a CSV.
- Informe de cuentas inactivas, contraseñas por expirar y cuentas bloqueadas.
- Revisión de pertenencia a grupos y comparación entre usuarios.
- Roles en la herramienta: solo lectura, soporte, administrador.
- Slack: migrar de Selenium a la API oficial (se eliminan chromedriver y 37 MB de binarios).
- Actualización automática desde un repositorio o recurso compartido.

## Fase 5. Distribución
- Convertir en módulo de PowerShell o instalador (MSI/MSIX) con acceso directo.
- Requisitos verificados al inicio: RSAT, versión de PowerShell, permisos.
- Documentación: README, guía de instalación, guía de configuración.
- Firma de scripts.

## Orden y estimación
| Fase | Esfuerzo aproximado |
|------|---------------------|
| 0 | 0,5 a 1 día |
| 1 | 2 a 3 días |
| 2 | 5 a 8 días |
| 3 | 5 a 8 días |
| 4 | 4 a 7 días |
| 5 | 2 a 3 días |

Las estimaciones son orientativas y dependen de las decisiones abiertas.

## Decisiones abiertas
1. ¿"Cualquiera" es otra organización (configurable) o usuarios internos con distintos permisos?
2. ¿Se mantiene WPF/PowerShell o se acepta migrar a C#/.NET?
3. ¿Qué módulos se conservan (Slack, Office, onboarding)?
4. ¿Idiomas requeridos?
5. ¿Hay entorno de pruebas de AD? Sin uno, no se pueden validar las fases 2 y 4 con seguridad.
6. ¿El repositorio se publicará? Define si hace falta limpiar el historial.



