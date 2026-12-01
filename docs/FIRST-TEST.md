# Primera prueba en un dominio real

Todo ITCore se probó con un Active Directory simulado. Esta guía sirve para comprobarlo en el tuyo con riesgo mínimo. Tarda unos 30 minutos.

## Antes de empezar

- Un equipo unido al dominio, con red hacia un controlador de dominio.
- RSAT instalado. Si falta, como administrador: `Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0` (Windows 10/11) o `Install-WindowsFeature RSAT-AD-PowerShell` (Server).
- Una cuenta de prueba que puedas crear y borrar sin problema.
- Entra con el usuario que usará ITCore: las claves guardadas (DPAPI) solo las lee ese usuario en ese equipo.

## 1. Instalar y configurar

```powershell
.\Install-ITCore.ps1 -Silent
```

Detecta el dominio y crea la configuración con `"safety": {"dryRun": true}`. Con la simulación activa, ITCore registra lo que haría y no cambia nada. Si prefieres responder el asistente, ejecuta `.\Install-ITCore.ps1`.

Revisa `config\itcore.config.json`: `domain`, `ou` y `access`. Para el alta y las listas, usa la pestaña **Onboarding lists** o el archivo (ver [CONFIGURATION.md](CONFIGURATION.md)).

## 2. Comprobar la configuración contra tu AD

```powershell
.\tools\Test-Setup.ps1
```

Revisa que existan las OUs, los grupos, el contenedor de grupos del alta, los jefes y las claves de las integraciones. Solo lee. Cada línea sale como `[ OK ]`, `[WARN]` o `[FAIL]`, con lo que hay que hacer. Corrige los `[FAIL]` y repite hasta que no quede ninguno.

Las claves de integraciones se guardan con `.\Setup-ITCore.ps1 -UpdateSecrets`.

## 3. Recorrido con la simulación activa

Abre ITCore e inicia sesión. El título de la ventana muestra `[DRY RUN]`.

| Qué probar | Qué debe pasar |
|------------|----------------|
| **Search**: busca un usuario y un equipo conocidos | Aparecen en la lista. Doble clic abre la cuenta. |
| **AD Users**: busca tu usuario de prueba | Se ven estado, grupos y fecha de vencimiento. Una cuenta con contraseña que nunca vence muestra "Never". |
| **AD Computers**: busca un equipo encendido y uno apagado | Estado, grupos y ping (True o False). |
| **Reports**: ejecuta los ocho informes | Cada uno responde y se puede filtrar y exportar. |
| **Onboarding**: escribe el nombre de una persona ficticia | Aparecen las direcciones de correo y las ocupadas salen desactivadas. Crea la cuenta: en simulación solo queda registrado. |
| **Offboarding**: elige la cuenta de prueba y aplica | El resumen lista los pasos. En simulación no cambia nada. |
| **Activity log** | Ves lo que quedó registrado, con la marca de simulación. |

Si algo no coincide, ver [TROUBLESHOOTING.md](TROUBLESHOOTING.md) y la pestaña Activity log.

## 4. Un cambio real y controlado

1. Cierra ITCore y pon `"dryRun": false` en `config\itcore.config.json`.
2. Abre ITCore y crea la cuenta de prueba con **Onboarding**. Verifica en AD: usuario, correo, OU, grupo y jefe.
3. Con **AD Users**, bloquea la cuenta (intentando entrar con mala contraseña) y desbloquéala desde ITCore.
4. Con **Offboarding**, dala de baja. Verifica que quedó deshabilitada, en la OU de deshabilitados y sin los grupos configurados.
5. Elimina la cuenta de prueba con **AD Users**: ITCore pide escribir su nombre.

## 5. Antes de dárselo al equipo

- Rota las claves que estuvieron expuestas antes (firewall, Redmine, Slack) y vuelve a guardarlas.
- Decide quién tiene el rol de solo lectura (`access.readOnlyGroup`). La protección real es el permiso de la cuenta de AD: para un operador que no debe escribir, usa una cuenta sin permisos de escritura.
- Si quieres informes por correo, programa uno: ver [Informes programados](CONFIGURATION.md#informes-programados).
- Guarda una copia de `config\itcore.config.json`. ITCore también conserva las últimas 10 en `config\backups\` cuando cambias las listas.
