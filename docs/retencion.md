# Baja de clientes y purga por plazos

> Noche 7 (28/11/2026), rama `post-junta-6`. **En dev: aplicado. En
> producción: nada.** Todo está detrás de banderas apagadas. Revisión
> técnica, no asesoría legal. Base: `docs/privacidad-datos.md` (§4, §6, §7.8 y
> §9.4 y §9.7).

## 1. Qué hace

### 1.1 Baja de un cliente (cancelación u oposición)

Lo hace **solo el admin** desde `/admin/retencion`. La pantalla llama a
`POST /api/admin/baja-cliente` y la ruta llama a la función de la base
`cliente_baja()` **con la sesión del admin**. La autorización real está en la
base:

- usa `coalesce(current_role_name() = 'admin', false)`;
- no pasan una cuenta sin perfil, una cuenta dada de baja ni un admin con
  contraseña temporal (probado).

**Pasos:**

1. **Revisar qué se borra.** Se escribe el correo de la cuenta, el teléfono o
   los dos. Es solo una vista previa: muestra el nombre de la cuenta y cuántas
   filas hay de cada cosa, sin cambiar nada.
2. Si el perfil tiene un teléfono que no se escribió, la vista previa lo avisa
   (enmascarado). **El teléfono del perfil no se usa solo.** Antes de usar un
   teléfono, el admin tiene que acreditar que es del titular.
3. **Dar de baja.** Se escribe `BAJA` para confirmar. Todo pasa en una sola
   transacción.

| Dónde | Qué le pasa |
|---|---|
| `reservations` de su cuenta y, si se dio el teléfono, las **sin cuenta** con ese número | `cliente_nombre = '[baja]'`. Sin teléfono y sin cuenta (`cliente_id` nulo). Se les pone un `qr_code` nuevo (`baja-<uuid>`), así que el enlace `/r/<código>` viejo ya no encuentra nada. **Se quedan:** fecha, personas, estado, origen, RP, mesa, consumo y datos de puerta |
| `club_bloqueos` ligados a la cuenta o al teléfono | Sin nombre ni cliente, con los motivos tachados y el teléfono cambiado por el marcador `000000000000000`. Si estaba abierto, **se cierra** (`[baja de cliente]`). Ver §3 |
| `lista_negra_eventos` de esos bloqueos o de ese teléfono | Sin teléfono y con el motivo tachado. Los renglones se quedan |
| `fraude_alertas` de «cliente repetido» con ese teléfono (y su `fraude_alertas_cambios`) | Se cambia el sujeto (`baja:<uuid>`, ya no se puede recalcular). Los 4 dígitos del resumen, la nota y la evidencia pasan a `[baja]` |
| `reserva_intentos` de ese teléfono | Se borran. Las huellas se buscan con `hash_huellas()` (`sql/post-junta-6/30`), así que funciona con y sin pimienta (probado) |
| `login_intentos` del correo | Se borran. La ruta calcula las huellas con `hashesTexto` (la actual y, si se está cambiando la pimienta, la anterior) |
| `app_errores` con su `usuario_id` | Se borran |
| `aceptaciones_legales` | Se borran. Ver §5, punto 5 |
| `correos_salida` a su correo y `contactos_clubes` con su correo | Se borran |
| `profiles` | Nombre `[baja]`, sin teléfono y `activo = false`. Después se borra junto con la cuenta |
| `auth.users` | Se borra. Identidades y sesiones se van en cascada. Si la base no deja borrarla, la cuenta queda vacía y desactivada, y el resultado lo dice |
| `cliente_bajas` (nueva) | **Registro de la baja:** quién, cuándo, si fue por cuenta o por teléfono, el folio de la solicitud (opcional) y los conteos. No guarda correo, teléfono, nombre ni id del cliente |

**Idempotente:** una segunda baja no encuentra nada, responde `sin_datos` y no
deja otra fila de registro.

**Quién lo ve:** `cliente_bajas`, `retencion_plazos` y
`retencion_ejecuciones` solo las lee el admin. Ninguna otra cuenta tiene
permiso de escribir en ellas.

### 1.2 Purga por plazos

- **Tabla `retencion_plazos`:** un plazo en días por tipo de dato.
  - **Todos vienen vacíos (`NULL`).** Vacío quiere decir que ese tipo no se
    borra nunca.
  - Se cambian en `/admin/retencion` (`retencion_plazo_fijar()`, solo admin).
  - El plazo va de 7 a 3,650 días. El mínimo de 7 evita que se borren los
    topes antiabuso de las reservas a futuro.
  - Cada cambio de plazo queda en `retencion_ejecuciones`.
- **Función `retencion_purgar(p_simular)`:**
  - Con `p_simular = false` solo la puede correr la service role (la tarea
    diaria).
  - El admin solo puede pedir la vista previa (botón «Vista previa de la
    purga»).
  - Procesa como máximo 20,000 filas por tipo en cada corrida.
  - Con todos los plazos vacíos regresa sin tocar nada y **sin escribir en la
    bitácora** (probado contando las 84 tablas de dev).

| Tipo | Acción cuando vence el plazo |
|---|---|
| `reservas_contacto` | Anonimiza nombre, teléfono y boleto de las reservas cuya fecha ya pasó hace más de N días, **salvo** si la caja de esa noche sigue abierta. Montos, mesa, RP y estado se quedan |
| `login_intentos`, `registro_intentos`, `reserva_intentos`, `invitacion_intentos`, `contacto_intentos` | Borra por `creado_en` |
| `app_errores` | Borra por `creado_en` |
| `invitaciones_cerradas` | Anonimiza nombre, correo y teléfono de las invitaciones aceptadas, revocadas o vencidas hace más de N días |
| `contactos_clubes` | Borra por `creado_en` |

Las limpiezas que ya existían siguen igual: `correos_purgar(30)`,
`invitaciones_limpiar()` y `contacto_intentos_limpiar()`, todas en
`/api/cron/mensualidad`, y `antiabuso_limpiar()`, que se corre a mano.

## 2. Banderas (apagadas = nada cambia)

| Bandera | Dónde | Qué enciende |
|---|---|---|
| `NEXT_PUBLIC_BAJA_CLIENTES=1` | Vercel | La pantalla `/admin/retencion` y `POST /api/admin/baja-cliente`. Apagada, la ruta responde 404 y la pantalla dice «apagada» |
| `RETENCION_ACTIVA=1` | Vercel, solo servidor | La tarea diaria `GET /api/cron/retencion`, que usa el mismo `CRON_SECRET` que la de mensualidad. Apagada, responde `{ omitido }` y no llama a la base |

Aun con `RETENCION_ACTIVA` encendida, **no se borra nada** mientras los
plazos sigan vacíos.

**Pendiente en archivos compartidos** (no los toqué):

- `vercel.json`: agregar
  `{ "path": "/api/cron/retencion", "schedule": "30 16 * * *" }` (10:30 en la
  Ciudad de México, después del corte de las 08:00).
- `.env.example`: agregar `NEXT_PUBLIC_BAJA_CLIENTES=` y
  `RETENCION_ACTIVA=`.
- Enlace en `/admin`: no lo agregué, para no tocar `app/admin/page.tsx`. A la
  pantalla se entra por la URL. Si se quiere el botón:
  `{bajaClientesActiva() && <Button … render={<Link href="/admin/retencion" />}>Baja de clientes y plazos</Button>}`.

**Ojo:** la función de la base no lee banderas. Un admin podría llamar a
`cliente_baja` por la API aunque `NEXT_PUBLIC_BAJA_CLIENTES` esté apagada. Es
un acto explícito del admin, y además la función no existe en producción
hasta que se aplique el SQL.

## 3. Lista negra: decisión tomada (para revisar con el abogado)

El trigger `lista_negra_sin_borrar` sigue sin dejar **borrar** nada. Se le
agregó un modo `antroapp.anonimizar`, que solo enciende `cliente_baja()`
dentro de su transacción (por la API nadie puede llamar `set_config`). En ese
modo solo deja:

- quitar el nombre y el cliente del bloqueo;
- tachar los motivos;
- cambiar el teléfono por el marcador;
- cerrar el bloqueo;
- en la bitácora, quitar el teléfono y tachar el motivo.

Cualquier otro cambio sigue rechazado (probado).

- **Por defecto, la baja cierra y anonimiza los bloqueos.** La consecuencia:
  quien estaba bloqueado y pide la baja deja de estarlo, y si vuelve a
  reservar con el mismo teléfono, el antro no lo sabrá.
- **Con «Conservar sus bloqueos abiertos»** (`p_conservar_bloqueos`), el
  bloqueo abierto se queda con el teléfono (sin nombre ni motivo) y sigue
  funcionando. Eso es conservar un dato por interés del antro.
- **Por qué el marcador y no NULL:** la columna exige 8 a 15 dígitos. El
  marcador de 15 ceros nunca coincide con un teléfono normalizado de México
  (10 dígitos), y como el bloqueo queda cerrado no choca con el índice de
  «un bloqueo abierto por teléfono».
- **No-shows:** se calculan desde las reservas, que quedan sin teléfono. Los
  no-shows de esa persona desaparecen.

## 4. Qué queda de un cliente dado de baja, y por qué

**Se queda, sin nada que lo identifique:**

- las filas de sus reservas, con fecha, personas, estado, RP, mesa y consumo;
- la caja: consumos, cobros, cuadres y eventos;
- las comisiones y la nómina de los RPs.

**Por qué:** son registros contables del antro y del pago de sus RPs. Si se
borraran, la caja, los cuadres, las comisiones y la nómina dejarían de
cuadrar. «Nada se borra en caja» es regla de negocio (`caja_sin_borrar`, que
no se tocó). Se probó al centavo antes y después:

- `nomina_semana_datos` y `nomina_semana` (pantalla del gerente);
- `grupo_resumen`;
- `reporte_cierre_noche` de dos noches;
- `rp_mis_reservas` de dos RPs;
- una huella de todos los montos de caja, cuadres, cuentas, comisiones, pagos
  por día y consumos del antro.

**Lo que NO se puede quitar hoy (pendiente):**

1. **`mesa_cuentas.cliente_nombre`.** El staff copia el nombre a la cuenta de
   mesa al sentar al cliente, y `caja_sin_borrar` no deja cambiar una cuenta
   salvo para marcarla liquidada.
   - La baja lo intenta con `antroapp.anonimizar` encendido. Si el candado lo
     impide, lo **cuenta como pendiente** (`mesa_cuentas_pendientes`), y la
     pantalla lo avisa.
   - Para quitarlo hace falta que el dueño de la caja agregue a
     `caja_sin_borrar` una excepción. En `mesa_cuentas`, con
     `antroapp.anonimizar = 'on'`, se permitiría solo
     `cliente_nombre → '[baja]'` y nada más.
   - No lo hice porque este carril tenía prohibido redefinir funciones de
     caja.
2. `caja_pagos.referencia` (puede traer los últimos 4 dígitos de una tarjeta)
   y `pos_ventas.cuenta_texto` / `mesero`: no están ligados al cliente de
   forma confiable.
3. Fuera de la base:
   - registros de Vercel y de Supabase Auth (`auth.audit_log_entries`);
   - CSV y PDF ya descargados;
   - boletos guardados en el teléfono (`localStorage`);
   - respaldos en `backups/`.

## 5. Lo que Diego debe decidir (con el abogado)

1. **Plazos reales** de cada tipo de `retencion_plazos`. Hoy todos están
   vacíos. Sugerencia técnica de `privacidad-datos.md` §4:
   - intentos: 30 días;
   - `app_errores`: 90;
   - reservas: anonimizar a los N meses;
   - invitaciones: 30–90 días;
   - contactos: 12 meses.
2. **Lista negra en una baja:** cerrar y anonimizar (por defecto) o conservar
   el teléfono del bloqueo abierto.
3. **Cómo se acredita la titularidad** de un teléfono sin cuenta antes de
   usarlo en una baja. Hoy lo revisa el admin a mano.
4. **Nombre en las cuentas de mesa:** ¿se permite anonimizarlo? Requiere el
   cambio a `caja_sin_borrar` que describe §4.
5. **Aceptaciones legales:** hoy se borran con la cuenta. ¿Hace falta
   conservar la constancia de que aceptó el aviso (sin datos)?
6. ¿Quién atiende la baja de una reserva hecha **en un antro**: AntroApp o el
   antro? (`privacidad-datos.md` §9.2).

## 6. Cómo probarlo (solo dev)

```bash
node scripts/db/aplicar-dev.mjs sql/post-junta-6/40-retencion.sql      # ya aplicado
node scripts/dev/probar-retencion.mjs                                   # 87/87
# Pantalla: servidor con las banderas y Playwright
NEXT_DIST_DIR=.next-n7ret NEXT_PUBLIC_BAJA_CLIENTES=1 RETENCION_ACTIVA=1 CRON_SECRET=<x> PUERTO=3061 node scripts/dev/servidor-dev.mjs
CRON_SECRET=<x> PLAYWRIGHT_DESDE=<carpeta> node scripts/dev/probar-retencion-pantalla.mjs http://localhost:3061   # 25/25
```

`probar-retencion.mjs` corre todo en transacciones revertidas, así que no deja
datos (marca `t_n7ret_`). Revisa:

- **Autorización:** anónimo, cliente, RP, staff, gerente, dueño, cuenta sin
  perfil, staff dado de baja, admin con contraseña temporal y service role.
- **Baja por cuenta y teléfono:**
  - no queda correo, teléfono, nombre ni id en ninguna de las 84 tablas;
  - la cuenta de Auth se borra;
  - el boleto viejo ya no abre;
  - nada de otros cambia;
  - el cuadre da igual al centavo;
  - la baja es idempotente.
- **Baja por teléfono conservando bloqueos.**
- **Candado de la lista negra:** sigue cerrado fuera de la baja.
- **Purga con plazos vacíos:** no cambia ninguna fila.
- **Purga con plazos:** solo toca lo vencido y es idempotente.
- **Baja con la pimienta activa:** la activa y la revierte en la misma
  transacción, y al final quedan 0 pimientas y 0 secretos en Vault.

Después de esta prueba se corrieron sin fallas:

- `probar-lista-negra.mjs`: 183/183;
- `probar-boleto-cliente.mjs`: 58/58;
- `verificar-cuadre.mjs`: sin diferencias.

## 7. Pase

**En qué pase va:** en el que lleve los pases 2 y 3 (lista negra, antifraude,
`/para-clubes`) y el `sql/post-junta-6/30-hashes-con-sal.sql`. El 40 va
**después** del 30 y se niega a correr si falta alguna tabla o función.

**Pasos:**

1. Correr `40-retencion.sql` en el SQL Editor.
2. Verificar por introspección:
   - las 3 tablas, con RLS;
   - las 3 funciones;
   - `lista_negra_sin_borrar` con el modo anonimizar.
3. Dejar las banderas apagadas hasta que se decidan los plazos.

**Rollback:** `40-retencion-rollback.sql`.

- Regresa `lista_negra_sin_borrar` exactamente a la versión anterior. En dev
  se comparó con md5: igual.
- Las bajas ya hechas no se deshacen, y su registro se pierde. Si ya hubo
  bajas, primero hay que respaldar `cliente_bajas`.
- Si se deshace el 30 con el 40 puesto, `cliente_baja()` falla al llamar
  `hash_huellas`: primero va el rollback del 40.

En producción, `postgres` sí tiene permiso de borrar en `auth.users`
(verificado en el catálogo de producción, solo lectura).
