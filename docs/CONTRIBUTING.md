# Contribuir a ITCore

Usa una rama de trabajo y envía un pull request con el problema que resuelve el cambio, el flujo que probaste y cualquier impacto en la configuración. Consulta la [arquitectura](ARCHITECTURE.md) para ubicar el código y las pruebas.

## Validar en Windows

Ejecuta desde la raíz del repositorio con Windows PowerShell 5.1 y Pester 5. Las pruebas automatizadas usan datos simulados.

```powershell
.\tools\Run-Tests.ps1
.\tools\Run-Smoke.ps1
```

Si el cambio requiere probar un dominio real, usa una cuenta de prueba y empieza con `safety.dryRun` activado. Sigue la [guía de validación](FIRST-TEST.md).

## Reportar un problema

Incluye la versión, el entorno, los pasos para reproducir el problema y qué esperabas que ocurriera. Sustituye los nombres internos por ejemplos y retira las credenciales y los datos de usuarios de las capturas y registros. [Abrir un issue](https://github.com/TastingRogue/ITCore-AD-Tool/issues/new).

Para vulnerabilidades, sigue la [política de seguridad](SECURITY.md).
