# Nombres de usuario y correos en el alta (onboarding)

No todas las empresas usan el mismo formato de correo. ITCore calcula las opciones libres para la persona nueva y el administrador elige una en la lista **Correo** de la pestaña Onboarding.

## Cómo funciona

1. Escribes nombre y apellidos.
2. ITCore calcula cada formato configurado y consulta AD para ver si ya está en uso.
3. La lista muestra todos los formatos. Los que ya existen aparecen desactivados con el motivo ("en uso", "demasiado largo").
4. Eliges uno. El nombre de usuario (`sAMAccountName`) y el UPN se derivan de esa elección según la configuración.
5. Si ningún formato configurado está libre, aparecen los formatos de reserva (`fallbacks`) y, como último recurso, un número al final.

## Formatos incluidos

Ejemplo con "Maria Garcia Lopez" (apellidos: Garcia y Lopez).

| Nombre del formato | Resultado | Uso habitual |
|--------------------|-----------|--------------|
| `first.last` | maria.garcia | El más común en empresas medianas y grandes (estimado 42-52 %). |
| `flast` | mgarcia | Segundo más común (estimado 20-33 %). Típico de entornos Microsoft y de dominios antiguos. |
| `firstl` | mariag | Alternativa corta. |
| `first_last` | maria_garcia | Con guion bajo. |
| `first-last` | maria-garcia | Con guion. |
| `firstlast` | mariagarcia | Sin separador. |
| `f.last` | m.garcia | Inicial con punto. |
| `last.first` | garcia.maria | Apellido primero. |
| `lastf` | garciam | Apellido e inicial. |
| `first` | maria | Solo nombre. Empresas muy pequeñas. |
| `last` | garcia | Solo apellido. |
| `first.m.last` | maria.x.garcia | Con inicial del segundo nombre. Si la persona no tiene segundo nombre, no se ofrece. |
| `fmlast` | mxgarcia | Inicial, segundo nombre y apellido. Igual que el anterior. |
| `first.last2` | maria.lopez | Con el segundo apellido. |

Las cifras vienen de encuestas y guías de administración de correo. Son orientativas y varían según el país y el tamaño de la empresa. Los formatos más comunes son los dos primeros.

## Formato propio

Además de los nombres de la tabla, puedes escribir un patrón con estas piezas:

| Pieza | Significado |
|-------|-------------|
| `{first}` | nombre |
| `{f}` | inicial del nombre |
| `{middle}` / `{m}` | segundo nombre / su inicial |
| `{last}` / `{l}` | apellido / su inicial |
| `{last2}` / `{l2}` | segundo apellido / su inicial |
| `{n}` | número para desempatar |
| `{first:3}` | los 3 primeros caracteres de la pieza |

Ejemplo: `{f}{last:7}` da `mgarcia` y recorta apellidos largos a 7 letras.

## Configuración

En `config\itcore.config.json`, sección `onboarding.naming`:

```json
"naming": {
  "options":   ["first.last", "flast"],
  "fallbacks": ["first.m.last", "first.last2"],
  "sam":       "same",
  "mailDomain": "",
  "upnSuffix":  "",
  "upnFrom":    "mail",
  "threeWordNames": "surname2"
}
```

| Campo | Qué hace |
|-------|----------|
| `options` | Formatos que se ofrecen siempre, en orden. El primero libre queda seleccionado. |
| `fallbacks` | Formatos que se ofrecen solo si ningún formato de `options` está libre. |
| `sam` | `"same"` usa la misma parte local del correo como nombre de usuario. También acepta un formato, por ejemplo `"flast"`. |
| `mailDomain` | Dominio del correo. Si está vacío se usa `domain.emailDomain`. |
| `upnSuffix` | Sufijo del UPN. Si está vacío se usa el dominio del correo. |
| `upnFrom` | `mail` o `sam`: de dónde sale la parte izquierda del UPN. |
| `threeWordNames` | Qué hacer con "Ana Maria Perez" (tres palabras): `surname2` (Maria es el primer apellido) o `middle` (Maria es segundo nombre). |

`Setup-ITCore.ps1` pregunta el formato la primera vez.

## Reglas y límites

- `sAMAccountName`: máximo 20 caracteres (límite de Active Directory). Si el formato lo supera, se recorta y se vuelve a comprobar.
- Parte local del correo: máximo 64 caracteres. No puede empezar ni terminar con punto ni tener puntos seguidos.
- Se quitan acentos y caracteres especiales: "José Muñoz" produce `jose.munoz`.
- Una coma separa nombre y apellidos de forma explícita: "Del Rio Perez, Ana" es nombre Ana y apellidos Del Rio Perez.
- Sin coma, las partículas (de, del, la, van, von, da, di...) se pegan al apellido: "Ana de la Cruz" tiene apellido "de la Cruz".
- Con tres palabras sin coma se aplica `threeWordNames`.

## Qué comprueba en AD

Para cada opción se busca el correo en `mail` y `proxyAddresses`, y el UPN en `userPrincipalName`. El nombre de usuario se busca en `sAMAccountName`. Si cualquiera ya existe, la opción se marca como ocupada.
