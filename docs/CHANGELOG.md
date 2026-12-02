# Historial de cambios

## En desarrollo

- Soporte delegado para desbloquear usuarios y restablecer contraseñas según la unidad organizativa y la acción permitida.
- Recuperación de usuarios y equipos desde la papelera de Active Directory, con confirmación y auditoría.
- Conservación de buzones en bajas mediante conversión a buzón compartido y respuesta automática interna opcional en Exchange Online.
- Comprobaciones de configuración para soporte delegado, papelera, auditoría de dominio y el módulo Exchange Online.
- Modo demo con usuarios, equipos, informes y operaciones simuladas, accesible desde `Demo.cmd` sin dominio ni RSAT.
- Altas masivas desde CSV con vista previa de identidad, validación por fila, simulación y auditoría. Las cuentas se crean deshabilitadas para que soporte prepare su activación.
- Informe de actividad de cuentas a partir de los registros de seguridad de los controladores de dominio configurados.

## 2.3.0 · 30 de noviembre de 2026

Versión declarada en [el código fuente](../src/Core/Version.ps1). La [guía de primera prueba](FIRST-TEST.md) describe cómo validarla en tu dominio.

- Búsqueda y administración de usuarios y equipos, con consultas de AD cubiertas por pruebas y ping en segundo plano.
- Altas con sugerencias de nombre y correo, y edición de listas de onboarding desde la aplicación.
- Bajas configurables para AD y servicios externos. La eliminación de cuentas requiere escribir su nombre para confirmar.
- Ocho informes con exportación a CSV, límite de resultados y ejecución programada.
- Operaciones masivas con vista previa y visor del registro de actividad.
- Instalación interactiva o silenciosa, verificación de la configuración y compilación del paquete en CI.
