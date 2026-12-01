# Guía de uso

Para el personal de soporte que usa ITCore a diario.

## Primer inicio

1. Abre ITCore desde el menú Inicio.
2. Haz clic en el icono de la bandeja para abrir la ventana.
3. Inicia sesión con tu cuenta de administrador de dominio. Solo entran las cuentas del grupo `access.adminGroup` de la configuración.
4. El menú lateral lista las secciones. El tema se elige con `organization.theme` (`light` o `dark`).

Si algo falta (módulo de AD, permisos), ITCore lo indica al iniciar y dice cómo arreglarlo. La ventana recuerda su tamaño, su posición y la última pestaña que usaste.

Antes de usarlo en serio en un dominio nuevo, sigue [FIRST-TEST.md](FIRST-TEST.md).

## Modo demo

Abre `Demo.cmd` desde el repositorio, el ZIP o la carpeta de instalación en Windows. La ventana se abre directamente con el indicador **DEMO**. Puedes explorarla sin dominio, RSAT ni credenciales.

- Busca `maria.santos`, `sam.rivera` o `DEMO-PC01` para revisar usuarios y equipos de ejemplo. `sam.rivera` está bloqueado y tiene un equipo asignado para practicar una baja.
- Prueba la pestaña **Onboarding** con un nombre como `Alex Taylor`. Las opciones de ejemplo son país `US`, empresa `Demo Support`, departamento `IT` y puesto `IT Support Specialist`.
- Explora los informes y el historial de actividad. Los intentos de escritura se simulan: las cuentas de ejemplo conservan sus valores y el historial de la sesión se descarta al cerrar. Los CSV que decidas exportar se guardan en la ruta que elijas.

Ejemplo de CSV para **Bulk (CSV)**:

```csv
FullName,Country,Company,Department,Title
Alex Taylor,US,Demo Support,IT,IT Support Specialist
```

Para iniciar la demo desde PowerShell:

```powershell
powershell.exe -NoProfile -STA -File .\ITCore.ps1 -Demo
```

## Atajos

- **Enter** en un cuadro de búsqueda hace lo mismo que su botón **Search** (AD Users, AD Computers, Offboarding, Microsoft 365, Search).
- **Doble clic** en una fila de Search o de Reports abre esa cuenta en su pestaña.
- Las pantallas funcionan con teclado y con lectores de pantalla: cada campo tiene un nombre.

## Secciones

### AD Users
Escribe parte del nombre o del usuario y pulsa **Search**. Si hay una sola coincidencia se muestra su estado: activo, bloqueado, vencido o deshabilitado. Si hay varias, aparece una lista para elegir. Una cuenta cuya contraseña nunca vence muestra "Never".

Acciones: **Export CSV**, **Unlock**, **Change password** y **Groups**. Eliminar una cuenta pide escribir su nombre para confirmar, porque no se puede deshacer.

### AD Computers
Lo mismo para equipos: estado, **Enable**, **Unlock**, **Groups**, **Delete** y exportación. Muestra si el equipo responde a ping. La comprobación se hace en segundo plano, así que un equipo apagado no congela la ventana.

### Onboarding (alta)
1. Escribe el nombre completo. Debajo aparecen las direcciones de correo posibles; elige una. Las ocupadas aparecen desactivadas con el motivo. Ver [NAMING.md](NAMING.md).
2. Rellena país, empresa, oficina, departamento, jefe y puesto. Las listas salen de la pestaña **Onboarding lists**.
3. Pulsa **Create account**. ITCore muestra un resumen y pide una sola confirmación.
4. La contraseña inicial se genera con caracteres aleatorios y se muestra una vez. Entrégala al usuario por un canal seguro.

### Offboarding (baja)
Deshabilita la cuenta, la mueve a la OU de deshabilitados y le quita los grupos que coincidan con `offboarding.groupRemovalPattern`. Si activaste integraciones (Microsoft 365, Slack, Redmine, firewall u otras), aparecen opciones para bloquear también esas cuentas. Una integración que falla no detiene las demás: el resultado se muestra por servicio.

### Microsoft 365
Busca un usuario en Microsoft 365, muestra sus licencias y permite agregar o quitar una. Solo aparece si la integración está activada.

### Search
Busca usuarios y equipos a la vez. Doble clic en un resultado lo abre en su pestaña.

### Reports
Ocho informes de solo lectura: usuarios inactivos, contraseñas por vencer, cuentas bloqueadas, equipos inactivos, contraseñas que nunca vencen, cuentas nuevas, deshabilitados sin mover y miembros de grupos privilegiados.

1. Elige el informe. Debajo aparece qué hace y, si corresponde, cuántos días usar.
2. Pulsa **Run**.
3. Filtra los resultados escribiendo en el cuadro de búsqueda.
4. Doble clic en una fila abre esa cuenta en AD Users o AD Computers.
5. **Export CSV** guarda lo que ves. Las celdas que empiezan con `=`, `+`, `-` o `@` se neutralizan para que Excel no las ejecute como fórmulas.

Un informe muestra como máximo `reports.maxRows` filas (5000 por defecto) y lo avisa en el estado. Para recibir un informe sin abrir la ventana, ver [Informes programados](CONFIGURATION.md#informes-programados).

Detalle de cada informe en [CONFIGURATION.md](CONFIGURATION.md#informes).

### Bulk (CSV)
Acciones sobre muchas cuentas a la vez.
1. Carga un CSV con las columnas `Action` e `Identity` (usuario o nombre de equipo).
2. Acciones válidas: `DisableUser`, `EnableUser`, `UnlockAccount`, `DisableComputer`, `EnableComputer`.
3. Las cuentas de `access.protectedGroups` (por ejemplo Domain Admins) no se pueden deshabilitar en bloque.
4. Revisa la vista previa. Nada cambia hasta que confirmes.
5. Cada fila queda en el registro de auditoría.

#### Altas masivas

Activa `onboarding.enabled` y guarda un CSV UTF-8 separado por comas. Usa `FullName`, `Country`, `Company`, `Department` y `Title`. La columna `Manager` es opcional. `Country` y `Department` son los códigos configurados. `Company`, `Title` y `Manager` usan los nombres de las listas de altas.

```csv
FullName,Country,Company,Department,Title,Manager
Ana García,US,Contoso Main Office,IT,IT Support Specialist,
```

Abre el archivo en **Bulk (CSV)**. La vista previa muestra el usuario, el correo, el nombre de inicio de sesión, la OU y el grupo elegidos por las reglas de altas. Corrige las filas inválidas y vuelve a abrir el CSV. Al confirmar se procesan las filas listas, con un máximo de 500 por archivo.

Las cuentas se crean deshabilitadas. Revisa el resultado de cada fila y restablece su contraseña por el canal habitual antes de habilitarla. Si ves una advertencia, la cuenta ya existe y debes revisar los atributos o el grupo indicados antes de habilitarla. Con la simulación activa, el resultado indica qué filas se aplicarían.

### Activity log
Muestra el registro de auditoría sin abrir archivos. Elige qué ver (todo, acciones sobre cuentas, o advertencias y errores) y el período (hoy, 7 o 30 días). El cuadro de búsqueda filtra por cualquier texto, por ejemplo el nombre de una cuenta. Los errores salen en rojo y las advertencias en naranja. **Open folder** abre la carpeta `logs\`.

### Onboarding lists
Aquí se cambian las opciones de la pestaña Onboarding sin editar el JSON.

| Sección | Qué puedes hacer |
|---------|------------------|
| General | Activar el alta, y cambiar el contenedor de grupos, el teléfono de la empresa y el prefijo de la contraseña inicial. |
| Countries | Agregar, editar o eliminar países: código, prefijo de oficina, grupo, estado fijo, si se pide dirección y qué empresas tiene. |
| Companies | Agregar, editar o eliminar empresas, con oficina fija o remotas. |
| Departments | Agregar, editar o eliminar departamentos, con su lista de jefes y de puestos. |
| E-mail formats | Elegir qué formatos de correo se ofrecen, en qué orden, cuáles son de reserva y cómo se leen los nombres de tres palabras. |

Cómo se usa:
1. Elige un elemento de la lista para ver sus datos, o pulsa **New** para crear uno.
2. Cambia lo que necesites y pulsa **Save**. Se aplica de inmediato en la pestaña Onboarding, sin reiniciar.
3. **Delete** pide confirmación. Si eliminas una empresa, también se quita de los países que la usan y el aviso te dice cuáles.

Antes de guardar se aplican las mismas reglas que al arrancar el programa. Si algo no es válido, aparece el motivo y el archivo no se toca. Cada guardado conserva la versión anterior en `config\backups\` (las últimas 10). Para volver atrás, copia una de esas copias sobre `config\itcore.config.json`.

Un formato de correo puede ser un alias (`first.last`, `flast`...) o un patrón propio como `{f}.{last}`. Debajo del cuadro se ve un ejemplo con "Jane Doe".

## Modos que debes conocer

| Modo | Dónde | Efecto |
|------|-------|--------|
| Simulación | `"safety": {"dryRun": true}` | No cambia nada en AD. Registra qué habría hecho. Úsalo en la primera prueba. |
| Solo lectura | rol del operador | Bloquea toda escritura desde ITCore, incluidas las listas del alta. |
| Idioma | `organization.language` (`es` o `en`) | Cambia los textos de la interfaz. |

## Dónde quedan los registros

En `logs\`: fecha, administrador, objetivo, acción y resultado de cada escritura. Las contraseñas nunca se registran. Se ven en la pestaña **Activity log**.

Más ayuda: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
