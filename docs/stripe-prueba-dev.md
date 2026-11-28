# Stripe en modo prueba en dev: lo que faltaba probar

27/11/2026, rama `post-junta-4`. Sin CLI de Stripe, sin cuenta y sin llaves
reales: los eventos se arman con la forma de la API `2026-10-28.endive` (la de
`stripe@23.1.0`: el periodo va en los items de la suscripción y la suscripción
de la factura va en `parent.subscription_details`) y se firman con un secreto
de webhook inventado, igual que la prueba existente. Todo contra antroapp-dev.

- Prueba nueva: `scripts/dev/probar-mensualidad-recorridos.mjs`.
- Prueba existente: `scripts/dev/probar-mensualidad.mjs`.
- Configuración y pasos en Stripe: `docs/stripe-mensualidad.md`.

## Cómo se corre

Con `STRIPE_WEBHOOK_SECRET`, `STRIPE_SECRET_KEY` (una `sk_test_…` **falsa**) y
`CRON_SECRET` inventados en el entorno del servidor y de la prueba:

```bash
NEXT_DIST_DIR=.next-stripe PUERTO=3043 NEXT_PUBLIC_MENSUALIDAD=1 node scripts/dev/servidor-dev.mjs
node scripts/dev/probar-mensualidad-recorridos.mjs --con=http://localhost:3043
```

La prueba se niega a correr si `.env.dev` apunta a producción o si `--con` no
es un servidor local. Crea sus propios antros, cuentas (dueño, staff, RP,
cliente), planes, eventos, documentos de verificación y reservas, y los borra
al terminar (revisa que no quede nada). No toca `mensualidad_real` ni ninguna
bandera.

La existente necesita además un servidor con la bandera apagada y sin
`CRON_SECRET` (3001, u otro puerto con `--sin=`):
`node scripts/dev/probar-mensualidad.mjs --con=http://localhost:3043 [--sin=http://localhost:3052]`.

Con `--pantalla` y `PLAYWRIGHT_DESDE=<carpeta con node_modules/playwright>`,
la prueba nueva además abre `/dueno/mensualidad`, `/rp/panel` y
`/admin/mensualidad` a 390×844 con las mismas galletas de sesión (sin logins
de más) y deja las capturas en `screenshots-mensualidad-n7/` (ignorada por Git).

## Qué cubría ya y qué se agregó

| Tema | Ya lo cubría `probar-mensualidad.mjs` | Agregado en `probar-mensualidad-recorridos.mjs` |
|---|---|---|
| Firma del webhook | Sin firma, otro secreto, `livemode`, bandera apagada (404) | — |
| Reglas puras | `estadoDesdeStripe`, `finDeGracia` (CDMX y Tijuana), lectura de las dos formas de la API | — |
| Alta y pago | Un club insertado a mano: `checkout.session.completed`, `subscription.created` active, `invoice.paid` | **Alta de punta a punta por la ruta real** (`/api/admin/alta-club`), contraseña temporal (403 en el pago) → cambio por `/api/auth/cambiar-contrasena`, verificación (documentos → revisión → aprobación del admin), planes visibles, portal sin suscripción (400), plan desactivado (400), checkout hasta Stripe, eventos **en el orden real de Checkout** (`incomplete` → `invoice.paid` + `invoice.payment_succeeded` → `active` → `checkout.session.completed` al final), público y reservas sin cuenta, segundo checkout (409), vista de `/admin/mensualidad` |
| Cobro fallido | Un `invoice.payment_failed` y un `past_due`, gracia de 7 días a las 08:00, reintento que no recorre la gracia | **Smart Retries completos**: intentos 1–5 de la misma factura (`attempt_count`, `next_payment_attempt`), una sola fila en el historial; gracia en la **zona del antro calculada en la base** (Tijuana); tres finales: **se recupera**, **se agota → `unpaid`** (dentro y fuera de la gracia), **se agota → `canceled`** y vuelve a suscribirse |
| Arreglos de la noche 7 | — | **Nuevo (recorrido 5 y partes de 1, 3 y 4)**: cortesía que no termina de pagar, vencida con pago pendiente (409 y pantalla), RP bloqueado en la base, precio desconocido; capturas con `--pantalla` |
| Efecto en el acceso | Solo `suscripcion_activa` | En cada estado: **catálogo público** (anónimo, la consulta de `/cliente`), **reserva de cliente con sesión y sin cuenta**, **reserva de RP**, **caja y puerta del staff** (`caja_puede_ver`, `caja_mis_permisos`, reserva por QR), **panel del dueño** (RLS), **boleto** de una reserva previa |
| «Nunca en plena noche» | Cancelada no se despublica antes del corte | Gracia vencida + webhook (`payment_failed`, `unpaid`) **no** despublica; solo la tarea diaria |
| Paso de plan | — | **Nuevo**: `subscription.updated` con otro precio, prorrateo, gracia del plan nuevo, precio que no es de ningún plan, plan desactivado, dos items |
| Cancelación | `subscription.deleted` directo | **Nuevo**: `cancel_at_period_end` → reactivación → `deleted` al fin del periodo, `updated` tardío del mismo segundo, lo que ve el dueño, volver a suscribirse, cancelación solo con `cancel_at` |
| Desorden y duplicados | Evento viejo, mismo segundo, misma entrega dos veces a la vez, otra suscripción del mismo antro | — |
| Tarea diaria | Sin secreto (401), vence, despublica, republica | — |
| RLS y candado | Quién ve suscripciones, pagos y eventos; candado de `suscripcion_activa` | — |

## Resultados (27/11/2026)

| Prueba | Resultado |
|---|---|
| 1. Falla de pago con reintentos y acceso | **35/35** |
| 2. Alta de un antro de punta a punta | **24/24** |
| 3. Paso de plan | **6/6** |
| 4. Cancelación al final del periodo | **15/15** |
| Total, prueba nueva | **80/80**, limpieza sin restos (corrido tres veces) |
| `probar-mensualidad.mjs` (existente) | **60/60** (59/60 antes del ajuste de abajo) |

**Ajuste a la prueba existente**: el caso «con cobro real, un antro nuevo del
dueño nace sin suscripción aunque la mande» fallaba desde
`sql/post-junta-2/68-un-antro-por-dueno-candado.sql`: el dueño de la prueba ya
tenía un antro y la base ahora le impide crear un segundo («Ya tienes un
antro registrado»), así que el INSERT fallaba antes de llegar al candado. No
es un error de la app: la prueba ahora usa un dueño sin antro. El candado
sigue funcionando.

**Resultados del 28/11/2026** (con los arreglos de la noche 7, SQL 20
aplicado en dev, servidor con la bandera en 3051 y sin ella en 3052):

| Prueba | Resultado |
|---|---|
| 1. Falla de pago con reintentos y acceso | **46/46** (+11: RP, puerta, 409, capturas) |
| 2. Alta de un antro de punta a punta | **24/24** |
| 3. Paso de plan | **13/13** (+7: precio desconocido) |
| 4. Cancelación al final del periodo | **17/17** (+2: RP) |
| 5. Arreglos de la noche 7 (nuevo) | **13/13** |
| Total, `probar-mensualidad-recorridos.mjs --pantalla` | **113/113**, limpieza sin restos |
| `probar-mensualidad.mjs` (existente) | **60/60** |

La limpieza de la prueba nueva ahora también borra los `caja_eventos` que
deja la entrada por la puerta (como `postgres` con
`antroapp.borrado_pruebas`, igual que las pruebas de caja) y los avisos de
`app_errores` de su corrida.

Además de N/N, la prueba nueva imprime como `INFO` el comportamiento real
que es riesgo o decisión (no cuenta como falla). Está abajo.

## Arreglos de la noche 7 (28/11/2026, rama `post-junta-6`)

Todo detrás de la bandera `NEXT_PUBLIC_MENSUALIDAD` (con ella apagada nadie
escribe `suscripciones` y nada cambia). SQL:
`sql/post-junta-6/20-mensualidad-hallazgos.sql` (rollback
`20-mensualidad-hallazgos-rollback.sql`), **aplicado en dev**, no en
producción. Va en el pase 2 **después** de `sql/post-junta/12` y es
necesario si se enciende la bandera: `/dueno/mensualidad` y
`/admin/mensualidad` ya leen sus columnas nuevas.

| Hallazgo | Qué se hizo | Cómo se prueba |
|---|---|---|
| 1. Cortesía que intenta pagar | `suscripciones.primer_pago_en`: se marca la primera vez que la suscripción está vigente (`active`, `trialing`, `past_due`, `unpaid`) o llega una factura pagada (`mensualidad_marcar_pago`). Sin pago previo, `incomplete_expired` o `canceled` dejan el antro «Sin suscripción» (no «Cancelada») y la tarea diaria solo despublica antros que ya pagaron alguna vez. Si después paga y deja de pagar, gracia y vencimiento normales. | Recorrido 5: expira el primer pago → sigue publicado tras la tarea, RPs y público reservan; un intento cancelado sin cobrarse, igual; paga (factura pagada aún en `incomplete` ya marca el pago) → activa → deja de pagar → gracia de 7 días → vencida y fuera del público, RP bloqueado; un intento nuevo que expira después de haber pagado sí queda «Cancelada». |
| 2. Vencida viva en Stripe | `/dueno/mensualidad`: con `past_due`/`unpaid` (`pagoPendienteEnStripe`) ya no muestra los planes ni «Suscribirme»; explica que la suscripción sigue abierta en Stripe y muestra «Pagar factura pendiente (monto)» (la `hosted_invoice_url` de la última factura fallida, si la hay) y «Administrar pago». El checkout responde **409 «pago pendiente»** sin ir a Stripe (antes llegaba a Stripe para enterarse). | Recorrido 1: vencida con `past_due` y con `unpaid` → 409; captura del dueño sin «Suscribirme». Cancelada sigue llegando a Stripe (502 con llave falsa). |
| 3. RPs en antro vencido o cancelado | Trigger `reservations_mensualidad_rp` (BEFORE INSERT): una reserva `source = 'rp'` se rechaza con aviso P0001 («Este antro no está recibiendo reservas nuevas por ahora (la mensualidad está vencida). Avísale al gerente o al dueño.») cuando el antro **no está publicado** y la suscripción está vencida o cancelada, fuera de gracia y con un pago previo. Se bloquea junto con el público (después de la tarea diaria), nunca antes. `/rp/panel` lo muestra tal cual y, con la bandera, avisa antes con `rp_reservas_pausadas()` y deshabilita «Crear reserva». Solo INSERT: check-in, caja y reservas ya hechas siguen. | Recorridos 1, 4 y 5: antes de la tarea el RP reserva; después, P0001 con el aviso; la reserva de RP ya hecha entra por la puerta (`puerta_escanear` + `puerta_confirmar_entrada`); al pagar vuelve a reservar; cancelada pasado el corte, bloqueado; cortesía, nunca. Captura del panel del RP. |
| 5a. Precio desconocido | La base guarda el `price_…` (`suscripciones.stripe_price_id`). Si no es de ningún plan: `plan_id` queda **nulo** (ya no se muestra el plan anterior), `precio_desconocido = true`, el evento se aplica igual (estado, periodo; gracia con los días del plan anterior o 7) y se registra **un** aviso en `app_errores` («Errores recientes» de /admin) por precio. Con `ALERTAS_CORREO`, además un correo. `/admin/mensualidad` muestra «Stripe cobra un precio que no es de ningún plan (price_…)»; el dueño ve «Stripe te está cobrando un plan que AntroApp todavía no tiene registrado». Al volver a un precio conocido se liga y se quita la marca. | Recorrido 3: marca, sin plan, evento procesado (`stripe_eventos.procesado_en`), un solo aviso aunque se repita, lo ve el dueño por RLS, captura del admin, vuelta a un plan. |

## Efecto en el acceso, por estado

Medido con sesiones reales de cada rol (RLS de dev), no leyendo políticas.
Actualizado con los arreglos de la noche 7.

| Estado | Catálogo público | Reserva de cliente / sin cuenta | Reserva de RP | Caja y puerta (staff) | Panel del dueño | Boleto de una reserva previa |
|---|---|---|---|---|---|---|
| Activa | Sí | Sí | Sí | Sí | Sí | Completo |
| En gracia (`past_due`, o `unpaid` con gracia vigente) | Sí, hasta las 08:00 del día en que termina la gracia | Sí | Sí | Sí | Sí, con la fecha y hora del corte | Completo |
| Vencida, **antes** de la tarea diaria | Sí (el webhook no despublica) | Sí | Sí | Sí | Sí, «Vencida» | Completo |
| Vencida, después de la tarea diaria | **No** | **No** («Este antro no está recibiendo reservas por ahora») | **No** (aviso P0001) | Sí (también la entrada de reservas de RP ya hechas) | Sí, con «Pagar factura pendiente» y «Administrar pago», sin planes | Abre, sin dirección ni políticas del antro |
| Cancelada, antes del corte de las 08:00 | Sí | Sí | Sí | Sí | Sí, «Cancelada» (con el texto «ya no se muestra», ver hallazgo 4) | Completo |
| Cancelada, después del corte y de la tarea | **No** | **No** | **No** (aviso P0001) | Sí | Sí, con los planes para volver | Abre, sin dirección |
| Sin suscripción (nunca pagó, o su primer pago expiró o se canceló sin cobrarse) | Solo si el admin lo publicó (cortesía), y así se queda | Igual que el catálogo | Sí | Sí | Sí | Según publicación |

Quién mueve cada cosa: el webhook **publica** (activa o en gracia) y la tarea
diaria (`/api/cron/mensualidad`, 16:00 UTC) **vence y despublica**. Un antro
pagado vuelve al catálogo en el momento en que llega el pago, aunque sea de
noche (publicar a media noche no es un bloqueo).

## Recorrido 1: Smart Retries

Secuencia simulada (la que manda Stripe): renovación falla →
`invoice.payment_failed` (intento 1, con `next_payment_attempt`) +
`customer.subscription.updated` a `past_due` (con `previous_attributes`) →
reintentos: más `invoice.payment_failed` de **la misma factura** con
`attempt_count` 2, 3, 4… (Stripe no manda otro `subscription.updated`
mientras siga en `past_due`).

- La gracia se fija **una vez**, con el primer `past_due`, y los reintentos no
  la recorren. Un episodio nuevo (después de volver a «activa») da una gracia
  nueva completa.
- Con los reintentos por omisión de Stripe (hasta ~2 semanas) la gracia de 7
  días termina **antes** que los intentos: el antro sale del público mientras
  Stripe sigue intentando, y vuelve solo si un reintento cobra.
- Intentos agotados con «Mark as unpaid»: `unpaid` dentro de la gracia sigue
  publicado hasta el corte; fuera de ella queda «Vencida» y la tarea diaria lo
  saca. Si el dueño paga la factura después, vuelve a «Activa» y se publica.
- Intentos agotados con «Cancel subscription»: llega `subscription.deleted` →
  «Cancelada», publicada hasta el **siguiente** 08:00. Eso **acorta** la gracia
  que se le había avisado al dueño (en la corrida: del 5/12 al 28/11). Es lo
  que dice la doc; por eso `docs/stripe-mensualidad.md` recomienda «unpaid».
- La gracia se cuenta desde que la app **procesa** el primer `past_due`
  (`now()` de la base), no desde la hora del cobro fallido. Si el webhook se
  atrasa (Stripe reintenta entregas hasta 3 días), la gracia empieza tarde.

## Recorrido 3: paso de plan (comportamiento real)

Hoy la app no tiene una función de «cambiar de plan»: el cambio se hace en
Stripe (portal con «Switch plans» o Dashboard) y la app solo lee lo que llega.

- `customer.subscription.updated` con un precio que **es** de un plan de
  `/admin/mensualidad`: la base liga la suscripción a ese plan (`plan_id`),
  sigue «Activa», con el mismo periodo. El dueño ve el plan nuevo. El
  siguiente cobro fallido usa los **días de gracia del plan nuevo**.
- La factura de prorrateo (`billing_reason: subscription_update`) entra al
  historial con lo cobrado (`amount_paid`), como cualquier factura.
- ~~**Riesgo**: un precio que **no** es de ningún plan no se guarda.~~
  **Arreglado el 28/11/2026** (arriba, 5a): se guarda el `price_…`, el antro
  queda sin plan y marcado, y el admin recibe un aviso.
- **Riesgo menor**: si el plan está desactivado, el webhook lo liga igual,
  pero `/dueno/mensualidad` solo carga planes activos y el dueño deja de ver
  el nombre de su plan.
- **Riesgo menor**: solo se lee el primer item de la suscripción
  (`items.data[0]`). Con un complemento en otro item, el plan puede no
  reconocerse.

**Decisión de Diego** (no se construyó nada): mientras haya un solo plan,
dejar «Switch plans» apagado en el portal (como ya dice la doc). Si se
enciende, cada precio que ofrezca el portal tiene que estar dado de alta como
plan. Desde el 28/11/2026 el `price_…` ya se guarda en `suscripciones` y un
precio desconocido avisa al admin (5a).

## Recorrido 4: cancelación al final del periodo (comportamiento real)

- `cancel_at_period_end: true`: sigue «Activa», publicada y recibiendo
  reservas; la base guarda `cancelar_al_final` y `/dueno/mensualidad` muestra
  «Se cancela el <fin del periodo>» en vez de «Próximo cobro».
- Reactivar antes del fin (`cancel_at_period_end: false`) regresa a «Próximo
  cobro».
- Al fin del periodo, `customer.subscription.deleted` → «Cancelada»,
  publicada hasta el siguiente 08:00; la tarea diaria la saca después. Un
  `updated` del mismo segundo que llega tarde no la revive. Caja y puerta
  siguen. El dueño puede volver a suscribirse (el checkout llega a Stripe) y
  la suscripción nueva reemplaza a la cancelada.
- `/admin/mensualidad` **no** muestra que un antro tiene la cancelación
  programada (no lee `cancelar_al_final`).
- **Por verificar con llaves reales**: si Stripe programa la cancelación solo
  con `cancel_at` (una fecha) y deja `cancel_at_period_end: false`, la app no
  la marca y el dueño ve «Próximo cobro». La API actual tiene los dos campos;
  hay que ver qué manda el portal al cancelar (paso 4 de abajo). Si manda
  `cancel_at`, el arreglo es leer también `cancel_at` en `leerSuscripcion`.

## Lo que falla o falta (hallazgos)

Del 27/11/2026, por gravedad. Los puntos 1, 2, 3 y el precio desconocido
del 5 quedaron **arreglados el 28/11/2026** (sección «Arreglos de la noche 7»).

1. ~~**Antro de cortesía que intenta pagar**~~ **Arreglado**: la cortesía se
   respeta mientras no haya un pago completado.
2. ~~**Vencida con la suscripción `unpaid` o `past_due` en Stripe**~~
   **Arreglado**: la pantalla ya no ofrece «Suscribirme»; muestra la factura
   pendiente y el portal, y el checkout responde 409 sin ir a Stripe. Falta
   confirmar con llaves reales que la factura abierta se pueda pagar desde su
   enlace (paso 2 de abajo).
3. ~~**RPs en un antro vencido o cancelado**~~ **Arreglado**: no crean
   reservas nuevas (en la base) una vez que el antro sale del público.
4. **Texto de «Cancelada» antes del corte** (bajo): el dueño lee «Tu antro ya
   no se muestra a los clientes», pero se muestra hasta las 08:00. Arreglo
   propuesto: si `gracia_hasta` está en el futuro, «deja de mostrarse el
   <fecha y hora>».
5. Paso de plan: plan desactivado y dos items (arriba). El precio
   desconocido quedó arreglado.
6. Cancelación solo con `cancel_at` (arriba).
7. La alerta de cobro fallido dice «Entró en periodo de gracia» en cada
   reintento (una por hora como máximo), aunque la gracia ya haya terminado.

## Lo que solo se prueba con llaves de prueba reales

Necesita: cuenta de Stripe en **modo de prueba**, la CLI (`stripe login`, lo
haces tú; aquí no se instaló nada) y las llaves solo en el entorno del
proceso (nunca en un archivo del repo). Servidor local contra dev con la
bandera:

```bash
# Terminal 1: reenvía los eventos a la app local y te da el whsec_ de esta sesión.
stripe listen --forward-to localhost:3043/api/stripe/webhook \
  --events checkout.session.completed,customer.subscription.created,customer.subscription.updated,customer.subscription.deleted,invoice.paid,invoice.payment_failed,invoice.voided

# Terminal 2: la app, con la sk_test_ (o rk_test_) real y el whsec_ que imprimió stripe listen.
STRIPE_SECRET_KEY=sk_test_… STRIPE_WEBHOOK_SECRET=whsec_… CRON_SECRET=<inventado> \
NEXT_DIST_DIR=.next-stripe PUERTO=3043 NEXT_PUBLIC_MENSUALIDAD=1 node scripts/dev/servidor-dev.mjs
```

Tarjetas de prueba: `4242 4242 4242 4242` (paga), `4000 0000 0000 0341` (se
guarda bien y **falla al cobrar**: para renovaciones), `4000 0000 0000 9995`
(rechazada en el Checkout: fondos insuficientes), `4000 0025 0000 3155`
(pide 3D Secure). Fecha futura y cualquier CVC.

**Relojes de prueba (test clocks)**: un cliente solo se puede poner en un
reloj **al crearlo**, y el checkout de la app crea su propio cliente. Para
usar un reloj, crea el cliente en el reloj y dáselo al antro de prueba en
**dev** antes de pagar (el checkout reutiliza `suscripciones.stripe_customer_id`):

```bash
stripe test_helpers test_clocks create -d frozen_time=$(date +%s) -d name="AntroApp dev"
stripe customers create -d test_clock=clock_… -d name="Antro de prueba"
```

```sql
-- SOLO en antroapp-dev (SQL Editor de dev o scripts/db/aplicar-dev.mjs):
insert into public.suscripciones (club_id, stripe_customer_id) values ('<club_id>', 'cus_…')
on conflict (club_id) do update set stripe_customer_id = excluded.stripe_customer_id;
```

Para avanzar el tiempo:
`stripe test_helpers test_clocks advance clock_… -d frozen_time=<unix>`.

1. **Alta y primer pago**: como dueño en `/dueno/mensualidad` → Suscribirme
   → `4242…`. Esperado: «Activa», plan, próximo cobro y un pago (uno solo
   aunque lleguen `invoice.paid` y `invoice.payment_succeeded`). Anota el
   orden real de los eventos en la terminal de `stripe listen`.
2. **Smart Retries**: en el portal cambia la tarjeta por `…0341`. Para ver
   el final rápido, en **Settings → Billing → Subscriptions and emails →
   Manage failed payments** pon un calendario propio (por ejemplo 3 intentos
   en 1, 3 y 5 días) y «Mark the subscription as unpaid». Avanza el reloj al
   fin del periodo: «En periodo de gracia» con su hora de corte (08:00).
   Avanza a cada intento: el historial sigue con **una** fila «Falló». Avanza
   más allá de la gracia y corre la tarea:
   `curl -H "Authorization: Bearer <CRON_SECRET>" http://localhost:3043/api/cron/mensualidad`
   → «Vencida» y fuera del catálogo. Revisa el hallazgo 2 (arreglado): la
   pantalla no muestra «Suscribirme» sino «Pagar factura pendiente» y
   «Administrar pago»; paga desde la factura o el portal con `4242…` →
   «Activa». Confirma que el enlace de la factura abre una factura que se
   puede pagar (la app guarda la `hosted_invoice_url` del `invoice.payment_failed`).
3. **Paso de plan**: crea un segundo precio, dalo de alta en
   `/admin/mensualidad`, enciende «Switch plans» en el portal (solo para la
   prueba) y cambia de plan. Esperado: el nombre del plan cambia y aparece la
   factura del prorrateo. Prueba también con un precio que **no** esté dado de
   alta: el antro queda «Plan desconocido» en `/admin/mensualidad`, con aviso
   en «Errores recientes» (arreglado el 28/11/2026). Por CLI:
   `stripe subscriptions update sub_… -d "items[0][id]=si_…" -d "items[0][price]=price_…" -d proration_behavior=always_invoice`.
4. **Cancelación al final del periodo**: cancela desde el portal. En la
   terminal de `stripe listen` revisa el `customer.subscription.updated`:
   ¿trae `cancel_at_period_end: true` o solo `cancel_at`? (riesgo de arriba).
   Esperado: «Se cancela el <fecha>». Reactiva («Renovar» / «No cancelar») →
   «Próximo cobro». Cancela otra vez y avanza el reloj al fin del periodo →
   `customer.subscription.deleted` → «Cancelada»; antes de las 08:00 sigue en
   el catálogo, después de la tarea ya no.
5. **Intentos agotados con cancelación**: repite el 2 con «Cancel the
   subscription» en vez de «unpaid» → «Cancelada» al agotarse, publicada
   hasta el siguiente 08:00 (acorta la gracia).
6. **3D Secure**: suscríbete con `…3155` y abandona el reto → la suscripción
   queda `incomplete` y, a las 23 horas (avanza el reloj), `incomplete_expired`.
   Con un antro de cortesía (arreglado el 28/11/2026): queda «Sin
   suscripción» y sigue publicado después de la tarea diaria.
7. `stripe trigger invoice.payment_failed` (y similares) crean su propio
   cliente y suscripción, **sin** `club_id`: la app responde 200 con
   «ignorado». Sirven para revisar firma y forma, no los recorridos.

Lo que esta prueba no puede ver sin Stripe real: que Checkout y el portal
abran de verdad, el orden y la forma exactos de los eventos de esta cuenta,
el calendario real de Smart Retries, el 409 del checkout con una
suscripción viva en Stripe y qué campo usa el portal al cancelar.
