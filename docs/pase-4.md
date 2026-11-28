# Pase 4 — SQL y código de la noche 7 (`post-junta-6`)

> **NO EJECUTADO.** Escrito el 28/11/2026 (noche 7). Va **después** del pase 3
> (`docs/pase-3.md`), y el pase lo pide Diego de forma explícita.
> - Todo lo nuevo está detrás de banderas **apagadas**: al terminar el pase,
>   la app se comporta igual que antes.
> - La pimienta de los hashes **no** se activa en el pase: es un paso aparte.

## Antes de empezar

1. **El pase 3 debe estar completo**, incluido el T12b (índices de carga), y
   antes el pase 2 completo con el Q10b. El 30 parte del trigger que deja el
   `02` (Q10b) y el 40 usa la lista negra del pase 3 (`40-lista-negra`).
2. **`CRON_SECRET` en Vercel** (llegó con el pase 2): la ruta nueva
   `/api/cron/retencion` lo usa, igual que la de la mensualidad.
3. **Respaldo del día** visible en Supabase → Database → Backups y, si ya
   está programado, el respaldo propio cifrado (`docs/recuperacion.md` §7).
4. **Fuera del horario de operación**: el N1 agrega una columna a 5 tablas
   de la caja (candado breve).

## Orden

Todo el SQL es compatible con el código del pase 3: **primero el SQL,
después el merge**. Cada archivo va en su propia transacción y tiene su
rollback. Con el código nuevo y sin el SQL, `/dueno/mensualidad` y
`/admin/mensualidad` fallan al encender la bandera de mensualidad (leen
columnas del N2), y la caja incremental vuelve sola al modo de siempre.

| Paso | Archivo (`sql/post-junta-6/`) | Qué hace | Notas |
|---|---|---|---|
| N1 | `10-caja-incremental.sql` | Columna `version_tx` y trigger en `mesa_sesiones`, `mesa_cuentas`, `caja_consumos`, `caja_pagos` y `caja_cuadres`; función `caja_cambios_noche` | Fuera de la noche. Los triggers `*_version_tx` deben correr después de `*_sin_borrar` (orden alfabético): no renombrarlos. `docs/caja-incremental.md` |
| N2 | `20-mensualidad-hallazgos.sql` | Cortesía que no termina de pagar, «Vencida» con pago pendiente, RPs en antro vencido (trigger `reservations_mensualidad_rp`), precio desconocido | Requiere `post-junta/06` y `08`. Sin filas de suscripción, el trigger no hace nada. `docs/stripe-prueba-dev.md` |
| N3 | `30-hashes-con-sal.sql` | Pimienta de la base en Supabase Vault (`hash_pimientas`, `hash_huellas`, `hash_pimienta_activar/rotar/retirar`) y el trigger de reservas sin cuenta que la usa | **No activa nada**: sin pimienta, las huellas son las de hoy. `docs/hashes-con-sal.md` |
| N4 | `40-retencion.sql` | Baja de cliente (`cliente_baja`), plazos (`retencion_plazos`, vacíos) y purga (`retencion_purgar`); modo de anonimizar en `lista_negra_sin_borrar` | **Después del N3** (se niega a correr sin él). Plazos vacíos = no borra nada. `docs/retencion.md` |
| N5 | — | Merge de `post-junta-6` a `master` (publica el código; banderas apagadas) | Vercel → Instant Rollback |
| N6 | — | Humo (`node scripts/humo-produccion.mjs https://antroapp.vercel.app --navegador`), `/api/salud` y recorrido de roles | |

Después de cada SQL: verificar por introspección (catálogo de producción en
solo lectura), con la consulta de abajo.

### Verificación (después del N4)

```sql
select
  (select count(*) from pg_trigger where tgname like '%\_version\_tx' and not tgisinternal) as n1_triggers,        -- 5
  (select count(*) from information_schema.columns where table_schema = 'public' and column_name = 'version_tx') as n1_columnas, -- 5
  (select count(*) from pg_proc where proname = 'caja_cambios_noche') as n1_funcion,                                 -- 1
  (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'suscripciones'
      and column_name in ('primer_pago_en', 'stripe_price_id', 'precio_desconocido')) as n2_columnas,               -- 3
  (select count(*) from pg_trigger where tgname = 'reservations_mensualidad_rp') as n2_trigger,                     -- 1
  (select count(*) from pg_proc where proname in ('hash_huellas', 'hash_pimienta_activar', 'hash_pimienta_rotar', 'hash_pimienta_retirar')) as n3_funciones, -- 4
  (select count(*) from public.hash_pimientas) as n3_pimientas_activas,                                             -- 0
  (select count(*) from pg_proc where proname in ('cliente_baja', 'retencion_purgar', 'retencion_plazo_fijar')) as n4_funciones, -- 3
  (select count(*) from public.retencion_plazos where dias is not null) as n4_plazos_puestos;                        -- 0
```

La consulta se probó en dev con el N1–N4 aplicados (ver «Ensayo en dev»).

### Variables nuevas en Vercel (todas opcionales; sin ellas nada cambia)

| Variable | Tipo | Para qué |
|---|---|---|
| `NEXT_PUBLIC_CAJA_INCREMENTAL` | config | `1` = la caja pide solo lo cambiado. Probar primero en Preview |
| `HASH_PIMIENTA` | **Secret** | Pimienta de Next (login, registro, invitación, errores). Mínimo 32 caracteres |
| `HASH_PIMIENTA_ANTERIOR` | **Secret** | Solo durante una ventana de cambio (`sin-sal` o la pimienta vieja) |
| `NEXT_PUBLIC_BAJA_CLIENTES` | config | `1` = pantalla `/admin/retencion` y la ruta de baja |
| `RETENCION_ACTIVA` | config (servidor) | `1` = la tarea diaria corre la purga (con plazos vacíos no borra nada) |

`vercel.json` trae la tarea diaria nueva `/api/cron/retencion` (16:30 UTC),
que no hace nada sin `RETENCION_ACTIVA=1`.

## Rollback

En orden inverso (N4 → N1), cada uno con su `-rollback.sql`. Cuidados:

- **N4:** borra los plazos, la bitácora de bajas y la de purgas. Lo que una
  baja o una purga ya anonimizó **no** vuelve (no hay de dónde).
- **N3:** si la pimienta de la base ya se activó, el rollback borra
  `reserva_intentos` (se pierden a lo más 7 días de topes de reservas sin
  cuenta) y los secretos de Vault. Va **después** del rollback del N4.
- **N2:** las suscripciones que el N2 pasó de «Cancelada» a «Sin
  suscripción» (cortesía que nunca pagó) no regresan a «Cancelada». Hoy en
  producción no hay filas de mensualidad.
- **N1:** quita la columna y los triggers; la caja vuelve a la descarga
  completa (la app ya lo hace sola si no encuentra la función).
- **El código:** Instant Rollback de Vercel. El SQL es compatible con el
  código anterior.

## Lo que Diego hace a mano

**Para el pase:** Supabase → SQL Editor (Antroapp, `kigltjvakwuuulvzbyri`),
una consulta nueva por archivo, en el orden de la tabla; el merge de
`post-junta-6` a `master` lo autoriza Diego.

**Después, cuando decida encender algo** (cada uno por separado):

- **Caja incremental:** `NEXT_PUBLIC_CAJA_INCREMENTAL=1` primero en Preview,
  después en Production (redeploy).
- **Hashes con pimienta:** pasos, ventana y rotación en
  `docs/hashes-con-sal.md` (Next: variables y redeploy; base:
  `select public.hash_pimienta_activar();`). Antes, corregir el aviso de
  privacidad (deja de decir «irreversible» sin pimienta).
- **Baja de clientes y purga:** con los plazos que decidan Diego y el
  abogado (`docs/retencion.md`); el aviso de privacidad debe decir lo mismo.

## Ensayo en dev

`node scripts/dev/ensayo-post-junta-6.mjs` parte de dev con el pase 3
completo, revierte los cuatro archivos y, para cada uno: aplica, corre su
rollback (esquema idéntico al de antes) y vuelve a aplicar (idéntico al
primer aplicar). `node scripts/dev/simular-privilegios-prod.mjs
--con-post-junta-6` corre la cadena completa (pase 2 + pase 3 + N1–N4) con
los privilegios por defecto de producción.

**Resultado (28/11), sobre el pase 2 (39/39) y el pase 3 (12/12) recién ensayados:**

- **4/4 pasos** con rollback exacto y reaplicación igual, en 1.0 min (1.3–1.4 s por archivo en dev).
- Revertir los cuatro dejó dev **idéntico** a la foto del final del ensayo del pase 3 (0 líneas distintas).
- La consulta de verificación de arriba dio 5, 5, 1, 3, 1, 4, 0, 3 y 0, como se espera.
- Simulación de privilegios de producción con la cadena completa: 55 pasos, 343 objetos y **0** abiertos sin haberse probado en dev.

Pruebas de cada archivo (en su documento): caja incremental 43/43 + 13/13 y
la caja existente sin regresión; mensualidad 113/113 + 60/60; hashes 59/59;
retención 87/87 + 25/25. C4 (punta a punta) 112/112 con las banderas
apagadas y también con `NEXT_PUBLIC_CAJA_INCREMENTAL=1`.
