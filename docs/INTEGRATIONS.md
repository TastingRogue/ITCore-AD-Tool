# Integraciones

ITCore trae tres tipos de integración. Todas son opcionales: lo que tu organización no usa se oculta de la interfaz (casillas de Offboarding y, para Office 365, también la pestaña).

| Tipo | Qué es | Se activa con |
|------|--------|---------------|
| Incluidas | Firewall Sophos UTM, Redmine, Slack, Microsoft 365 | `integrations.<nombre>.enabled` |
| Plantillas | Okta, GitHub, Redmine (vía REST genérico) | `.\Setup-ITCore.ps1 -AddIntegration okta` |
| Propias | Cualquier servicio con API REST | `integrations.custom[]` en la configuración |

Nada de esto requiere programar. Las incluidas se encienden con `enabled`; las propias son JSON.

## Ver y agregar integraciones

```powershell
.\Setup-ITCore.ps1 -ListIntegrations          # plantillas disponibles y las ya configuradas
.\Setup-ITCore.ps1 -AddIntegration okta       # pregunta los datos y el secreto, valida y activa
.\Setup-ITCore.ps1 -RemoveIntegration okta
.\Setup-ITCore.ps1 -UpdateSecrets             # cambiar claves o tokens guardados
```

La integración aparece como una casilla nueva en **Offboarding**. Pruébala primero con `"safety": { "dryRun": true }`: se registra cada paso y no se envía nada.

## Microsoft 365

Usa **Microsoft Graph PowerShell**. El módulo anterior (MSOnline) dejó de funcionar entre abril y mayo de 2025, por eso la pestaña Office 365 se reescribió sobre Graph.

1. Instala los módulos una vez, sin permisos de administrador:
   ```powershell
   Install-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Users.Actions, Microsoft.Graph.Identity.DirectoryManagement -Scope CurrentUser
   ```
2. En la configuración: `"office365": { "enabled": true, "usageLocations": [ { "officePrefix": "MX", "usageLocation": "MX" } ] }`.
3. Al primer uso aparece el inicio de sesión de Microsoft (admite MFA). ITCore pide permisos de **lectura y escritura de usuarios** (`User.ReadWrite.All`) y de lectura de la organización. Un rol de solo lectura pide únicamente permisos de lectura. Tu administrador de Microsoft 365 debe dar consentimiento la primera vez.
4. Las licencias se identifican por su nombre de SKU (por ejemplo `ENTERPRISEPACK`).
5. `usageLocations` indica qué país de uso asignar según el prefijo de la oficina del usuario. Microsoft exige un país de uso para poder asignar licencias.

### Conservar el buzón en una baja

Para Exchange Online, instala `ExchangeOnlineManagement` en el equipo y habilita `offboardingMailbox` dentro de `integrations.office365`:

```json
"offboardingMailbox": {
  "enabled": true,
  "tenantId": "11111111-2222-4333-8444-555555555555",
  "operatorUpn": "exchange-operator@example.test",
  "internalReply": "Para soporte, escribe a soporte@example.test."
}
```

Marca **Conservar el buzón de Exchange Online** durante la baja. La opción queda fuera de **Marcar todo** y conserva las licencias incluso si la conversión falla. ITCore verifica el tenant y el operador de la sesión de Exchange antes de convertir el buzón en compartido. Si incluyes una respuesta, se configura para destinatarios internos. El operador necesita permisos de Exchange para ambas acciones. [Conversión de buzones](https://learn.microsoft.com/en-us/exchange/recipients-in-exchange-online/manage-user-mailboxes/convert-a-mailbox) · [Respuestas automáticas](https://learn.microsoft.com/en-us/powershell/module/exchange/set-mailboxautoreplyconfiguration).

Si el usuario ya está deshabilitado en AD, marca la misma opción para aplicar únicamente el paso de buzón. Los buzones sincronizados deben tener sus atributos de Exchange administrados en la nube para usar esta acción. Revisa requisitos de licencias, retención y acceso al buzón antes de retirar licencias por separado. [Administración de atributos híbridos](https://learn.microsoft.com/en-us/exchange/hybrid-deployment/enable-exchange-attributes-cloud-management) · [Licencias de buzones compartidos](https://learn.microsoft.com/en-us/microsoft-365/admin/email/convert-user-mailbox-to-shared-mailbox?view=o365-worldwide).

`tools\Test-Setup.ps1` comprueba la versión del módulo Exchange en el equipo. El primer uso de la opción de buzón comprueba la sesión y los permisos del operador.

## Slack

`"slack": { "enabled": true, "mode": "scim", "secret": "slack-scim-token" }` usa la API SCIM oficial. Necesita un plan de pago y un token de administrador. Busca por correo y desactiva; si hay cero o varias coincidencias no cambia nada. `"mode": "robot"` ejecuta un programa externo que indicas en `robotPath`; ITCore no incluye ninguno.

## Integraciones propias (REST)

Una integración describe un servicio y los pasos HTTP de la baja. Ejemplo completo (Okta):

```json
{
  "id": "okta",
  "label": "Okta",
  "enabled": true,
  "baseUrl": "https://acme.okta.com",
  "headers": {
    "Authorization": { "prefix": "SSWS ", "secret": "okta-api-token" },
    "Accept": "application/json"
  },
  "offboarding": {
    "steps": [
      { "name": "find user", "method": "GET", "path": "/api/v1/users/{email}",
        "saveAs": { "id": "id" }, "onNotFound": "skip",
        "skipWhen": { "path": "status", "values": ["DEPROVISIONED"] } },
      { "name": "deactivate", "method": "POST", "path": "/api/v1/users/{id}/lifecycle/deactivate",
        "query": { "sendEmail": "false" }, "expect": [200] }
    ]
  }
}
```

### Campos

| Campo | Significado |
|-------|-------------|
| `id` | Nombre corto: minúsculas, números y `-`. Único. |
| `label` | Texto de la casilla en Offboarding. |
| `enabled` | `true` para usarla. |
| `baseUrl` | Dirección base del servicio. **Solo `https`.** |
| `headers` | Encabezados. Un valor puede ser texto, o `{ "prefix": "...", "secret": "nombre" }` para tokens (el secreto se guarda cifrado, nunca en el JSON). |
| `offboarding.steps[]` | Hasta 10 pasos, en orden. |

### Pasos

| Campo | Significado |
|-------|-------------|
| `method` | `GET`, `POST`, `PUT`, `PATCH` o `DELETE`. |
| `path` | Ruta que empieza con `/`. Puede usar `{sam}`, `{upn}`, `{email}` y variables guardadas antes. |
| `query` | Parámetros de la URL (opcional). |
| `body` | Objeto JSON que se envía (opcional). |
| `expect` | Códigos de estado aceptados. Por defecto, cualquier 2xx. |
| `saveAs` | `{ "variable": "ruta.en.la.respuesta" }`. Guarda un valor para pasos posteriores. Ejemplo: `"id": "Resources[0].id"`. |
| `select` | `{ "list": "users" }`. La respuesta trae una lista; debe haber **exactamente un** elemento. Con varios no se cambia nada. |
| `onNotFound` | `skip` omite al usuario si el servicio responde 404 o la lista está vacía. Sin esto, es un error. |
| `skipWhen` | `{ "path": "status", "values": ["DEPROVISIONED"] }`. Detiene el proceso sin error si la respuesta tiene ese valor. |

### Reglas de seguridad (no se pueden desactivar)

- Solo `https`, siempre al servidor de `baseUrl`. Una ruta que intente salir de ahí se rechaza.
- Las redirecciones nunca se siguen: así el token no viaja a otro servidor.
- Los valores del usuario (`{sam}`, `{upn}`, `{email}`) solo pueden tener letras, números y `. _ % + - @`. Los valores que devuelve el servicio y se reutilizan tienen un conjunto parecido. Todo se codifica en la URL.
- El cuerpo se arma como objeto y se serializa; un valor nunca puede romper el JSON.
- Los secretos salen del almacén cifrado. El registro guarda el nombre del paso y el código HTTP, nunca encabezados, cuerpos ni tokens.
- Cada integración pasa por la auditoría, respeta el modo de simulación y se bloquea para el rol de solo lectura.
- La configuración se valida al iniciar: HTTP, saltos de línea en encabezados, rutas con `..` o `//`, variables que ningún paso define y valores `CHANGE-ME` sin completar impiden arrancar con un mensaje claro.

### Cómo agregar un servicio nuevo

1. Busca en la documentación del servicio el endpoint para **buscar** al usuario y el que lo **desactiva o bloquea**.
2. Anota cómo se autentica (normalmente un token en un encabezado `Authorization`).
3. Copia una plantilla de `config\integrations\` como punto de partida y ajusta los pasos.
4. Agrega la entrada a `integrations.custom` y guarda el token con `.\Setup-ITCore.ps1 -UpdateSecrets`.
5. Prueba con `dryRun: true`, luego con una cuenta de prueba real.

## Qué se investigó y qué quedó listo

| Servicio | Resultado | Estado |
|----------|-----------|--------|
| Microsoft 365 | MSOnline retirado entre abril y mayo de 2025. Graph es el reemplazo oficial ([fuente](https://techcommunity.microsoft.com/blog/microsoft-entra-blog/action-required-msonline-and-azuread-powershell-retirement---2025-info-and-resou/4364991/replies/4419605)). | Incluido, migrado a Graph |
| Slack | SCIM permite desactivar con `DELETE /Users/<id>` ([doc](https://docs.slack.dev/reference/scim-api/)). Requiere plan de pago. | Incluido (`mode: scim`) |
| Okta | `POST /api/v1/users/{id}/lifecycle/deactivate`. No aplica a usuarios ya `DEPROVISIONED` y no se puede revertir ([doc](https://help.okta.com/wf/en-us/content/topics/workflows/connector-reference/okta/actions/deactivateuser.htm)). | Plantilla |
| GitHub | `DELETE /orgs/{org}/members/{username}` quita al usuario y a sus equipos ([doc](https://docs.github.com/en/rest/orgs/members)). Solo útil si el nombre de usuario de GitHub coincide con el de AD. | Plantilla |
| Redmine | `PUT /users/{id}.json` con `status: 3` bloquea la cuenta ([doc](https://www.redmine.org/projects/redmine/wiki/Rest_Users)). | Plantilla |
| Atlassian Cloud | `POST /users/{account_id}/manage/lifecycle/disable` ([doc](https://developer.atlassian.com/cloud/admin/user-management/rest/api-group-manage/)). Requiere obtener antes el `account_id` de la organización. | No incluida: falta definir la búsqueda por correo en tu organización |
| Google Workspace | La API Directory permite suspender usuarios (`suspended`) ([doc](https://developers.google.com/workspace/admin/directory/v1/guides/manage-users)). Usa OAuth con cuenta de servicio, que el motor genérico (token fijo) no cubre. | No incluida |

Las plantillas se escribieron según la documentación oficial, pero **no se probaron contra cuentas reales**. Pruébalas siempre en simulación primero.
