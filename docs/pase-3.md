# Pase 3 — `post-junta-3` a producción

> **NO EJECUTADO.** Escrito el 27/11/2026 (noche 4). Va **después** del pase 2
> (`docs/pase-2.md`), y el pase lo pide Diego de forma explícita.
> Todo lo nuevo está detrás de banderas **apagadas**: al terminar el pase,
> la app se comporta igual que antes hasta que el admin encienda una función
> en `/admin/funciones` para un antro o un grupo.

## Antes de empezar

1. **El pase 2 debe estar completo.**
   - El 80 y el 81 (inventario y propinas) además requieren la fase 2 base (P11 del pase 2, opcional). Si el pase 2 se hizo sin la fase 2, **se saltan** el 80 y el 81 (y su bandera no se enciende).
2. **El `02` (IP real en los topes) va con el pase 2**, como paso **Q10b** de `docs/pase-2.md`: justo después del 66, con su verificación y su rollback.
   - Sin él, el tope de reservas sin cuenta por IP se esquiva con un encabezado inventado. Se confirmó en dev: 21 de 21 pasaron.
   - En este pase, el T3 se salta si ya se aplicó como Q10b; para saberlo, correr la consulta de verificación del Q10b.
3. **Diagnóstico obligatorio del `01`** (solo conteos): `node scripts/db/conteos-prod.mjs`, consulta `largos_texto`.
   - Las cuatro cifras deben ser 0. El 27/11 dieron 0, 0, 0 y 0.
   - Si alguna no es 0, el `01` falla entero sin dejar nada: hay que acortar esas filas antes.
4. **Respaldo del día visible** en Supabase → Database → Backups.
5. **Llevar a mano** el esquema de producción y la lista de pasos.

## Orden

Todo el SQL es compatible con el código de hoy (el del pase 2): **primero el
SQL, después el merge**. Cada archivo va en su propia transacción y tiene su
rollback.

| Paso | Archivo (`sql/post-junta-3/`) | Qué hace | Notas |
|---|---|---|---|
| T1 | `00-funciones-club.sql` | Banderas por antro y por grupo (`club_funciones`, `grupo_funciones`, bitácora), todas apagadas | Base de todo lo demás |
| T2 | `01-largos-texto.sql` | Nombre ≤ 120 y teléfono ≤ 30 en `profiles` y `reservations` (validados) | Diagnóstico antes (arriba) |
| T3 | `02-ip-cliente.sql` | `ip_cliente()` y la IP real en los topes de reservas sin cuenta | **Normalmente ya fue con el pase 2 (Q10b)**: entonces se salta |
| T4 | `10-pos-ventas.sql` | Ventas del POS: mapeos, importaciones, ventas, conciliación | |
| T5 | `20-escaner-respaldo.sql` | Código corto del boleto y entradas sin señal | Índice parcial en `caja_eventos` |
| T6 | `30-antifraude-rps.sql` | Reglas, alertas y revisión de RPs | |
| T7 | `40-lista-negra.sql` | Lista negra y no-show por antro | **Toca `reservations`**: dos triggers AFTER y un índice. Fuera de horario de operación |
| T8 | `50-para-clubes.sql` | `/para-clubes`: bandera de plataforma, contactos y bitácora | Después del T3 (usa `ip_cliente`) |
| T9 | `60-whatsapp-plantillas.sql` | Plantillas de WhatsApp por antro | Después del T7 |
| T10 | `70-reportes-pdf.sql` | Reportes PDF de noche y semana | Solo funciones |
| T11 | `80-inventario.sql` | Inventario completo | **Solo con la fase 2 base** |
| T12 | `81-propinas.sql` | Propinas y reparto | **Solo con la fase 2 base** |
| T12b | `../post-junta-4/10-indices-carga-prod.sql` | Las 6 políticas SELECT de `reservations`, `commissions` y `consumption_entries` evalúan el rol, el club y el usuario una vez por consulta, no por fila. Además, un índice en `commissions (created_at)` | **Dos pegadas** (ver «T12b» abajo). No depende de la fase 2: va aunque se salten el T11 y el T12. Fuera de horario de operación |
| T13 | — | Merge de `post-junta-3` a `master` (publica el código; banderas apagadas) | Vercel → Instant Rollback |
| T14 | — | Humo (`node scripts/humo-produccion.mjs https://antroapp.vercel.app --navegador`), `/api/salud` y recorrido de roles | |

Después de cada SQL: verificar por introspección (catálogo de producción en
solo lectura) que quedó, como en los pases 1 y 2.

### Dependencias con lo que aún no está en producción

Revisado el 27/11 de dos formas:

- **Contra el catálogo de producción de hoy**, en solo lectura: qué objetos usa cada archivo que no existen en producción ni los crea un archivo anterior del pase 3.
- **En dev**, en una transacción que se deshizo: dev llevado al esquema de producción, sin el pase 2, y cada archivo aplicado en orden. Después, lo mismo con el pase 2 completo, pero sin la fase 2.

Ningún archivo depende de algo que **no** esté en el pase 2. Pero varios
necesitan pasos del pase 2, que hoy no está en producción:

| Archivo | Necesita del pase 2 | Sin ese paso |
|---|---|---|
| `00`, `01` | Nada: solo el pase 1, que ya está en producción | Se aplican |
| `02` | Q9 (`72`) y Q10 (`66`): la tabla `reserva_intentos` y el trigger | **Se aplica, pero no sirve**: la función queda sin trigger y su rollback dejaría la versión del 66. Por eso va como **Q10b** |
| `10`, `20`, `30` | Nada: solo el pase 1 y el `00` | Se aplican |
| `40` | **Q2** (`61-sesion-sin-acceso`: `sesion_sin_acceso()`) | **Falla** (no existe la función) y no deja nada |
| `50` | El `02` (`ip_cliente()`); nada más del pase 2 | Se aplica |
| `60` | El `40`, y por él el **Q2** | **Falla** y no deja nada |
| `70` | **Q19** (`30-cierre-noche`: `reporte_cierre_noche()`) | **Se aplica, pero no sirve**: el reporte falla al pedirlo, porque esa llamada se revisa al usarse, no al crearse |
| `80`, `81` | **P11** (fase 2 base: `productos`, `producto_movimientos`, `caja_pagos.propina_centavos`) | **Fallan** y no dejan nada. Con el pase 2 sin la fase 2, se saltan |
| T12b (`post-junta-4/10`) | Nada: las 6 políticas son del pase 1, y ni el pase 2 ni el 3 las cambian. Dev con todo aplicado tiene el mismo texto que su rollback | Se aplica. Su rollback deja el texto de producción del 28/11 |
| T13 (código) | El merge del pase 2 (`post-junta-3` sale de `post-junta-2`) y su SQL completo | No se hace: el código llama funciones del pase 2 |

Con el pase 2 completo sin la fase 2, se aplican del `00` al `70`; solo
fallan el `80` y el `81`, como se espera. Con el pase 2 completo (el `02`
ya dentro, como Q10b), se aplican los 11 restantes (ensayo de abajo).

**Regla:** el pase 3 empieza solo con el pase 2 **completo** y verificado,
incluido el Q10b.

### T12b: índices de carga (dos pegadas)

Motivo y medidas: `docs/prueba-carga.md`, «Políticas de RLS que se evalúan
por fila» y «Propuesta». Con un club grande, el panel del admin baja de
204 ms a 3.5 ms, y la puerta de 20 ms a 1.5 ms.

1. **Antes:** la consulta de la cabecera del archivo. Las 6 políticas deben
   tener el texto de su rollback. Si alguien las cambió, **no** se corre:
   avisar.
2. **Pegada 1:** el bloque de políticas completo (`begin … commit`). Es
   instantáneo y toma un candado breve sobre las tres tablas.
3. **Pegada 2:** **sola**, la línea `create index concurrently …`.
   `CONCURRENTLY` no corre dentro de una transacción. Si falla a la mitad,
   deja un índice INVALID: se borra con la línea del rollback y se repite.
4. **Verificación:** las dos consultas del final del archivo.
   - Las 6 políticas dicen `( SELECT current_role_name() AS current_role_name)`
     o `( SELECT auth.uid() AS uid)`.
   - `commissions_created_at` sale con `indisvalid = true`.

**Rollback** (`10-indices-carga-prod-rollback.sql`), también en dos
pegadas: el bloque de políticas y, aparte, `drop index concurrently`.

**Equivalencia por sesión (28/11, en dev):**
`node scripts/dev/probar-indices-carga-equivalencia.mjs`. En una
transacción REPEATABLE READ que se deshace, compara lo que ve cada sesión,
antes y después del cambio, en **todas** las tablas y vistas de public.
Cuenta las filas y saca una huella de cada fila completa. Sesiones:

- todos los perfiles de dev, de cada rol y cada antro;
- una cuenta sin perfil;
- una con contraseña temporal;
- anon.

Resultado (28/11): **1848/1848** combinaciones de sesión × tabla ven exactamente las mismas filas antes y después, en 11.9 min. Son 22 sesiones (19 perfiles de dev) × 84 tablas y vistas.

- Con filas visibles: 224 combinaciones.
- Sin permiso de lectura, igual antes y después: 826.
- `reservations` la ven 8 sesiones (hasta 162 filas), `commissions` 11 (hasta 90) y `consumption_entries` 4 (hasta 30, agregados solo para la prueba).
- En la noche 5 ya se había probado con el antro de carga: 63/63 (sesión × 3 tablas).

### Merge (T13)

```bash
git fetch origin
git checkout master && git pull --ff-only
git merge --no-ff origin/post-junta-3 -m "Pase 3: post-junta-3 (banderas apagadas)"
git push origin master          # publica en producción (Vercel)
```

Si GitHub protege `master` con PR obligatorio, el merge va por PR.

## Rollback

En orden inverso (T12b → T1), cada uno con su `-rollback.sql`. Cuidados:

- **T12b:** dos pegadas, igual que al aplicar. Es independiente de los demás: se puede revertir solo.

- **81 (propinas):** su rollback **borra registros de dinero** (propinas y repartos). El archivo empieza con una consulta de respaldo; exportar antes.
- **80 (inventario): su rollback solo funciona si el 80 está aplicado.** Lee las columnas que agrega el 80 (`referencia`, `contado`…) para pasar los movimientos al formato anterior. Sin el 80 falla (`column "referencia" does not exist`) y no deja nada. Nunca correrlo «por si acaso».
- **40 (lista negra):** borra bloqueos y su historial. Respaldar antes si ya se usó (`docs/respaldos.md`).
- **50:** su rollback no toca `ip_cliente`. Si el `02` fue con el pase 2 (Q10b), **no** se revierte con el pase 3: es parte del pase 2. Si fue aquí (T3), su rollback va después del 50 y regresa la función del 66 exacta.
- **00:** va al final, porque todos los demás usan `funcion_activa`.
- **El código:** Instant Rollback de Vercel. El SQL es compatible con el código anterior, así que se puede revertir el código sin revertir el SQL.

## Lo que Diego hace a mano

**Para el pase:**

1. **Supabase → Database → Backups:** confirmar el respaldo del día.
2. **Supabase → SQL Editor** (Antroapp, `kigltjvakwuuulvzbyri`): una consulta nueva por archivo, en el orden de la tabla. El T7 va fuera del horario del antro.
3. **GitHub:** `post-junta-3` ya está en GitHub. El merge a `master` lo autoriza Diego.

**Al encender funciones, después del pase** (en `/admin/funciones`, primero en un solo antro):

- **Ventas del POS, escáner de respaldo, revisión de RPs, reportes PDF:** nada externo.
- **Lista negra y no-show:** antes, el **aviso de privacidad** tiene que mencionar la lista negra (decisión con abogado). El bloqueo automático viene apagado.
- **WhatsApp:** nada externo. Solo arma enlaces `wa.me`; no se manda nada por API.
- **Inventario y propinas:** además `NEXT_PUBLIC_FASE2=1` en Vercel (y redeploy).
- **`/para-clubes`:**
  - **no encenderla mientras Club Demo tenga las fotos de SIX GDL**;
  - precio «[por definir]»;
  - el aviso de privacidad debe mencionar el formulario;
  - si se exige CAPTCHA (`contacto_requiere_captcha`), Turnstile tiene que estar encendido; para apagar Turnstile, primero dejar de exigirlo;
  - opcional: `NEXT_PUBLIC_CLUB_DEMO_ID` en Vercel para fijar el antro de ejemplo.
- **Correos reales y alertas:** lo de `docs/pase-2.md` (Resend y `CORREO_MODO`).

## Ensayo en dev

`node scripts/dev/ensayo-pase3-paso-a-paso.mjs` parte de dev con todo el
pase 2 (fase 2 incluida) **y el pase 3 aplicado**. Primero revierte la
cadena del pase 3 y compara con la foto del final del ensayo del pase 2.
Después, para cada paso:

- aplica;
- corre el rollback y revisa que el esquema quede idéntico al de antes;
- vuelve a aplicar y revisa que quede idéntico al primer aplicar.

El `02` ya **no** está en este ensayo: es el Q10b del pase 2 y se ensaya con
`scripts/dev/ensayo-pase2-paso-a-paso.mjs` (39/39, con su verificación por
catálogo).

**Ojo al repetirlo justo después del ensayo del pase 2:** ese ensayo deja
dev con el pase 2 y **sin** el pase 3. Como este ensayo empieza revirtiendo
y el rollback del 80 falla sin el 80, primero hay que aplicar la cadena del
pase 3 en orden (00 → 81, con `aplicar-dev.mjs`) y después correr el
ensayo. Así se hizo el 28/11.

**Resultado del ensayo (28/11, con el T12b, otra vez después del ensayo del pase 2 de la noche 7):**

- **12/12 pasos** con rollback exacto y reaplicación igual, en 2.8 min. El T12b se ensaya con el archivo **de producción**, sentencia por sentencia y con `CONCURRENTLY`.
- Revertir toda la cadena dejó dev **idéntico** al final del ensayo del pase 2, que ya incluye el Q10b.
- En dev, por script, cada archivo tarda de 1.1 a 1.5 s.
- Corridas anteriores: 11/11 el 27/11 (sin el T12b) y 12/12 con el 02 dentro del pase 3.

**Privilegios de producción:** `node scripts/dev/simular-privilegios-prod.mjs`
copia en dev los privilegios por defecto de producción y corre la cadena del
pase 2 (con el Q10b) + pase 3 con el T12b (51 pasos; 28/11, con `--con-post-junta-6` se suman los 4 de la noche 7: 55 pasos, 343 objetos). Resultado: **0** funciones o tablas
quedarían abiertas en producción sin haberse probado en dev. Un control
confirma que la simulación sí reproduce producción.

### Tiempo estimado en producción (a mano)

| Bloque | Pegadas | Estimado |
|---|---|---|
| Diagnóstico (conteos) y respaldo visible | — | 10 min |
| T1–T12b (sin el 02, que va con el pase 2; el T12b son dos pegadas) | 13 | 30 min |
| T13: merge y deploy | — | 10 min |
| T14: humo, `/api/salud` y recorrido | — | 30 min |
| **Total** | | **≈ 1 h 20 min** |

## Pruebas en dev (27/11, con todo integrado)

```bash
node scripts/dev/ensayo-pase2-paso-a-paso.mjs      # 39/39 con el Q10b (02) y su verificación
node scripts/dev/ensayo-pase3-paso-a-paso.mjs      # 12/12 con el T12b, base = final del pase 2 (con el Q10b)
node scripts/dev/probar-indices-carga-equivalencia.mjs   # T12b: cada sesión ve lo mismo en cada tabla
node scripts/dev/simular-privilegios-prod.mjs      # 0 abiertos sin probar (pase 2 + 3)
PLAYWRIGHT_DESDE=<carpeta> node scripts/dev/e2e/correr.mjs --base=http://localhost:3031   # 112/112, 19/19, dos veces seguidas (servidor con NEXT_PUBLIC_FASE2=1)
node scripts/dev/auditoria-rls.mjs --estricto      # C1: 14,116/14,116 (dos corridas)
node scripts/dev/probar-concurrencia-noche3.mjs    # C5: 129/129 (dos corridas)
node scripts/dev/probar-funciones-club.mjs         # 31/31
node scripts/dev/probar-largos-texto.mjs           # 10/10
node scripts/dev/probar-ip-cliente.mjs             # 10/10 (gateway real)
```

Cada carril tiene sus pruebas y sus resultados en `docs/post-junta-3/<carril>.md`.
