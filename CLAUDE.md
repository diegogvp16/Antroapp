# AntroApp — Documento maestro del proyecto

> Este archivo es la fuente de verdad para cualquier sesión de Claude Code que
> trabaje en AntroApp. Refleja el estado **real** del código al 11 de
> noviembre de 2026, no un ideal. Si algo aquí ya no coincide con el código,
> el código manda y este archivo debe corregirse.
>
> Todo lo que no se pudo confirmar leyendo el código está marcado como
> **(por confirmar con Diego)**.

---

## 1. Qué es AntroApp

Plataforma de reservas para antros mexicanos. Son dos productos en uno:

- **Marketplace para clientes finales**: exploran antros cercanos, ven fotos y
  detalles (ambiente, música, código de vestimenta, edad mínima) y apartan
  lugar en segundos. Reciben un código QR para mostrar al llegar.
- **Sistema de gestión para el antro**: el dueño administra su perfil, fotos,
  mesas y personal; el staff recibe clientes en la puerta (escanea QR, asigna
  mesa, registra consumo) y gestiona a sus RPs; los RPs traen clientes y
  siguen su propio rendimiento y pago.

---

## 2. Stack

| Capa | Tecnología |
|---|---|
| Framework | Next.js 15 (App Router, TypeScript estricto, Turbopack) |
| Backend | Supabase: Postgres + Auth + Storage + RLS |
| UI | Tailwind v4 + shadcn/ui (sobre Base UI), lucide-react |
| Hosting | Vercel |

Notas importantes:

- **Tailwind v4**: no hay `tailwind.config.js`. Los tokens viven en
  `app/globals.css` dentro de `@theme inline`.
- **Todo es client-side**. Prácticamente todas las páginas son `"use client"` y
  hablan con Supabase desde el navegador con la *anon key*. La seguridad
  depende por completo de RLS y de los triggers de la base (sección 7).
- **Deploy automático desde GitHub** (conectado el 19/11/2026): cada push a
  `master` publica en producción (antroapp.vercel.app) sin preguntar. Cualquier
  otra rama genera un deploy Preview. El deploy manual
  (`npx vercel --prod --scope antroapp`) queda solo para emergencias. Lo que
  se sube con el CLI lo filtra `.vercelignore` (`backups/`, `demo-assets/`,
  `docs/`, `sql/`, capturas).

### Ramas y entornos

| | Producción | Desarrollo |
|---|---|---|
| Rama de Git | `master` | `desarrollo` (y sus ramas) |
| Vercel | Production (antroapp.vercel.app) | Preview (URL por deploy) |
| Supabase | `kigltjvakwuuulvzbyri` | antroapp-dev, `ygumrpckbtlngzspqdvo` |
| Llaves locales | `.env.local` | `.env.dev` |

- **Todo se trabaja en `desarrollo`.** A `master` solo se pasa con merge,
  cuando lo nuevo ya pasó sus pruebas en dev. `desarrollo` no sigue a
  ninguna rama remota de `master` (un `git push` pelón no llega a master).
- **Vercel Preview usa las llaves de dev** (configurado con
  `node scripts/dev/vercel-preview-a-dev.mjs`, que lee `.env.dev`). Nunca
  mezclar llaves de dev y prod. Las `NEXT_PUBLIC_*` van como tipo `config`
  (Vercel no permite Secret con ese prefijo); la service role como Secret.
- **`.env.dev`** (gitignored) trae la URL y las llaves legacy de dev, y
  `DATABASE_URL_DEV` / `DATABASE_URL_PROD` (Session pooler).
- **Herramientas de base** (`scripts/db/`), con candados en
  `scripts/db/conexion.mjs`:
  - A **producción** solo se conecta en modo solo lectura
    (`default_transaction_read_only = on`) y solo acepta SELECT/WITH sobre el
    catálogo (`pg_catalog`, `information_schema`, `storage.buckets`…); rechaza
    cualquier otra sentencia y cualquier tabla de datos.
  - A **dev** escribe, pero se niega si la URL o el ref de las llaves son de
    producción.
- **Esquema**: `node scripts/db/extraer-esquema.mjs --origen=prod
  --salida=sql/esquema/esquema-prod.sql` lo saca del catálogo (tablas,
  funciones, triggers, RLS incluidas restrictivas, GRANT explícitos a
  anon/authenticated/service_role, buckets, políticas de Storage, event
  trigger). `node scripts/db/aplicar-dev.mjs [--reiniciar] <archivo.sql>` lo
  aplica en dev en una sola transacción. En dev "Automatically expose new
  tables" está desactivado: **toda tabla nueva necesita sus GRANT
  explícitos** en su SQL.
- **Datos de dev**: `node scripts/dev/sembrar-dev.mjs` crea datos ficticios
  (un usuario por rol `dev_<rol>@example.com`, "Club Demo Dev" publicado,
  un borrador con dueño y uno sin dueño). Contraseña en
  `backups/dev-credenciales.json`.
- **Datos demo en dev**: después de `sembrar-dev`, `node scripts/demo-datos.mjs
  --env=.env.dev --si` arma la noche en curso con caja (mesas con 2 y 3
  grupos, RPs en los 4 estados, reservas de mañana, una RP con la cuota
  alcanzada y otro sin alcanzarla) y `node scripts/dev/mesas-extra.mjs`
  sube Club Demo Dev a 50 mesas. Los tres se niegan a correr contra prod.
- **Pruebas contra dev** (19/11/2026, todas en verde):
  - `node scripts/probar-clubs-visibilidad.mjs --env=.env.dev` (68/68)
  - `node scripts/dev/probar-caja.mjs` (167/167)
  - `node scripts/dev/probar-login.mjs` (16/16 desde el 28/11, con `servidor-dev`)
  - `node scripts/dev/probar-rp-panel.mjs` (40/40, Playwright)
  - `node scripts/dev/recorrido-roles.mjs` (32/32, 6 roles a 390 px)

  Rama `noche2` (20/11/2026, con `sql/2026-11-21-caja-idempotencia.sql` y
  `sql/2026-11-21-grupo-conversion.sql` en dev):
  - `node scripts/dev/probar-caja-concurrencia.mjs` (29/29: reintentos, 3 staff a la vez)
  - `node scripts/dev/probar-caja-multi.mjs` (17/17, Playwright, 3 sesiones, sin red, respuestas perdidas)
  - `node scripts/dev/probar-carga-caja.mjs` (medidas: 50 mesas, 1,150 movimientos, CPU 4×)
  - `node scripts/verificar-cuadre.mjs` (solo lectura: caja = cuadres = comisiones = nómina = /grupo = panel RP, al centavo)
  - `node scripts/dev/probar-dashboards.mjs` (28/28) y `probar-dashboards-pantalla.mjs` (24/24)
  - `node scripts/dev/probar-instalable.mjs` (34/34, contra `servidor-prod-dev`)

  Rama `candidato-pase` (23/11/2026):
  - `node scripts/humo-produccion.mjs <url> [--vercel-curl] [--navegador]` (solo GET, sin sesión)
  - `node scripts/dev/probar-escaner.mjs` (9/9, QR con poca luz) y `video-junta.mjs` (video de respaldo, sin escribir)
  - `node scripts/dev/ensayo-pase.mjs` (ensayo del pase en dev) y `respaldar-dev.mjs` (respaldo de dev en `backups/`)
  - `node scripts/db/conteos-prod.mjs` (producción: solo conteos fijos, sin datos personales)

  Para medir como en el teléfono real: `node scripts/dev/servidor-prod-dev.mjs`
  (build de producción contra dev en `.next-build`, puerto 3002; no pisa la
  `.next` de `servidor-dev`).

  Playwright no es dependencia del proyecto: los scripts lo toman de
  `PLAYWRIGHT_DESDE=<carpeta con node_modules/playwright>`.
- **Flujo de ramas**: se trabaja en `desarrollo` con commits pequeños; cada
  push a `desarrollo` genera un Preview (llaves de dev). A `master` solo por
  merge en el pase (`docs/pase-produccion.md`).
- **SQL nuevo**: primero en dev (con sus pruebas por rol), y solo después en
  producción por el SQL Editor, con su rollback listo.
- Rutas de servidor (usan la *service role key*, y antes verifican quién
  llama por la cookie de sesión):
  - `app/api/admin/create-staff/route.ts`
  - `app/api/admin/rechazar-verificacion/route.ts` (solo admin)

### Comandos

```bash
npm run dev          # desarrollo (Turbopack)
npx tsc --noEmit     # type-check — correr SIEMPRE antes de dar algo por hecho
npx eslint .         # lint
npx next build       # build de producción, antes de cualquier deploy
npx vercel --prod --scope antroapp   # deploy manual de emergencia
node scripts/db/extraer-esquema.mjs --origen=prod --salida=sql/esquema/esquema-prod.sql
node scripts/db/aplicar-dev.mjs --reiniciar sql/esquema/esquema-prod.sql   # solo dev
node scripts/dev/sembrar-dev.mjs                                           # solo dev
node scripts/probar-clubs-visibilidad.mjs --env=.env.dev
```

---

## 3. Los 5 roles

El rol vive en `profiles.role`: `cliente | rp | staff | gerente | admin | dueno`
(son 6 valores; `staff` y `gerente` se tratan casi siempre como uno solo).

### Cliente
- Explora antros (`/cliente`), ve la ficha (`/cliente/[clubId]`) y reserva
  (`/cliente/reservar`).
- Ve su historial en `/cliente/perfil`.
- Se auto-registra en `/cliente/signup`.

### RP (promotor)
- Panel en `/rp/panel`, con 4 pestañas: Perfil, Reservas, Turnos y Nómina.
- Crea reservas a nombre de sus clientes (quedan con `source: "rp"`).
- Ve su rendimiento (reservas de la semana y del mes) y lo que va ganando.
- Muestra un QR propio (`rp-attendance-{id}`) para que el staff registre su
  asistencia al llegar a trabajar.
- **No puede reservar como cliente**: es cuenta de trabajo ligada a un club.
- `/rp/panel` valida el rol: si el perfil no es `rp`, redirige.

### Staff y gerente
- Comparten panel: `/staff/panel`.
- Escanean el QR del cliente para hacer check-in, asignan mesa, registran
  consumo y pueden marcar "se retiró sin consumir".
- Crean y dan de baja RPs de su club.
- Asignan turnos a los RPs y registran su asistencia (por QR o manual). Hay
  dos tipos de turno (`lib/turnos.ts`):
  - **Fecha suelta** (`es_fijo` falso/nulo): vale solo ese día (`fecha`).
  - **Turno fijo** (`es_fijo = true`): una sola fila que vale todas las
    semanas en los días de `dias_semana` (domingo=0 … sábado=6), a partir de
    `fecha_inicio`, sin fecha de fin. Ya no se genera una fila por fecha.
- **Diferencia única entre ambos**: solo el **gerente** ve la sección "Reglas de
  pago de RPs". El `staff` puro no ve sueldos de nadie. Es la única parte del
  código donde se distinguen.

### Dueño
- Panel en `/dueno/panel`. Edita los datos de su antro (nombre, dirección,
  horario, depósito, ubicación, ambiente, música, vestimenta, edad mínima),
  sube fotos, gestiona mesas y crea cuentas de staff/gerente.
- Configura cómo se le paga a sus RPs, incluyendo tarifas individuales por RP.
- Ve el bono de plataforma pero **no puede editarlo** (solo lectura). Lo
  impide un trigger en la base, no solo la UI.
- Se auto-registra en `/dueno/signup`, que crea de una vez su cuenta y su club.
- **Verificación de su antro** (arriba de todo en el panel,
  `components/verificacion-antro.tsx`): sube comprobante fiscal o licencia y
  foto del local (requeridos) e identificación (opcional) al bucket privado
  `verificacion-docs`, y pulsa "Enviar a revisión". Estados:
  `borrador → en_revision → verificado | rechazado`. Si lo rechazan, ve el
  motivo y vuelve a subir documentos.

### Admin
- Panel en `/admin`. Dashboard general, alta de antros, edición del bono de
  plataforma por antro, creación de cuentas de staff/gerente y un tablero de
  "Alertas de reporte" que compara el % de reservas con consumo registrado vía
  RP contra las orgánicas, para detectar posible sub-reporte.
- Sección "Verificaciones pendientes": revisa los documentos (URL firmada de
  pocos minutos) y aprueba o rechaza con motivo. Rechazar pasa por
  `POST /api/admin/rechazar-verificacion`, que además borra los documentos
  para que el dueño suba nuevos.
- Los antros que crea el admin nacen ya `verificado`.
- Login aparte en `/admin/login`.

### Jerarquía de creación de cuentas

```
Admin ──crea──> staff / gerente          (y da de alta antros)
Dueño ──crea──> staff / gerente          (de su propio club)
Staff ──crea──> RP                       (de su propio club)
Cliente ──se auto-registra──> /cliente/signup
Dueño   ──se auto-registra──> /dueno/signup  (crea cuenta + club)
```

Las tres creaciones pasan por `POST /api/admin/create-staff`, que solo acepta
los roles `staff`, `gerente` y `rp`, y autoriza en el servidor según quién
llama (rol y club leídos de la base, nunca del body): admin → cualquier club;
dueño → solo clubs suyos; staff/gerente → solo `rp` de su club; sin sesión
→ 401; cualquier otro → 403.

No existe una ruta `/rp/signup` pública: los RPs solo se crean desde el panel
de staff, que siempre les asigna el `club_id` de quien los crea.

### Login

`/cliente/login` es el **login unificado**: según el rol del perfil, redirige a
`/cliente`, `/rp/panel`, `/staff/panel`, `/dueno/panel` o `/admin`. Hay logins
separados para dueño (`/dueno/login`) y admin (`/admin/login`). Un RP con
`activo: false` no puede entrar (se le cierra la sesión con un mensaje).

---

## 4. Modelo de negocio

Decidido con el socio. **Nada de esto está implementado como cobro real todavía.**

- **Plan base: $9,450 MXN al mes por club** (decidido el 04/12/2026; precio de
  grupo por definir tras el piloto). Hoy la suscripción es un booleano
  (`clubs.suscripcion_activa`) que se activa con un botón, sin cobro. El monto
  de $9,450 no aparece en el código.
- **Bono por reservas orgánicas**: el antro le paga a la plataforma un bono por
  cada reserva orgánica (no traída por RP) **solo si el cliente llega y
  consume**. Configurable por antro como monto fijo o porcentaje del consumo
  (`bono_organica_tipo`, `bono_organica_monto`). **Solo el admin lo edita**; el
  dueño lo ve en modo lectura. Se guarda en `commissions` con `tipo:
  "plataforma"`.
- **Sin cargo al cliente final.** El `deposito_monto` que se muestra en la
  ficha del antro es **informativo**: se muestra al cliente pero la app no
  cobra nada. El cobro real lo hace el antro por su cuenta.
- **Comisión de RP: la paga el antro en su nómina**, no pasa por la
  plataforma. AntroApp solo la calcula y la registra para que ambos tengan el
  mismo número. Dos modos por antro (`clubs.pago_rp_modo`):
  - `reserva`: comisión por reserva válida (fija o % del consumo), con un
    **desbloqueo semanal**: las primeras N reservas de la semana no generan
    comisión (`comision_desbloqueo_reservas`).
  - `dia`: pago por día de asistencia confirmada, con tarifa distinta según si
    es el 1er, 2do, 3er… día de esa semana (`club_dia_tarifas`). Si el RP
    asiste más días de los configurados, se repite la tarifa del último día
    configurado.
  - En ambos modos se puede **personalizar por RP** (`rp_comision_overrides`,
    `rp_dia_tarifa_overrides`), porque no todos los RPs ganan igual. Si el RP
    no tiene override, aplica la regla del antro.
- **Stripe y cobros reales: diferidos.** Hoy todo está simulado.

---

## 5. Reglas de negocio clave

### Reservas
- Estados: `pendiente` → `confirmada` → `usada`. El check-in del staff pone
  `usada`.
- `source`: `organica` (el cliente la hizo solo) o `rp` (la creó un RP). De esto
  depende si se genera comisión de RP o bono de plataforma.
- Entre 1 y 20 personas (`MIN_PERSONAS` / `MAX_PERSONAS`).
- La fecha no puede ser en el pasado.
- Cada reserva genera un `qr_code` único (`antro-{uuid}`), consultable sin
  sesión en `/r/[codigo]` para poder compartirlo por WhatsApp. Esa página no
  lee la tabla: llama a la función `obtener_reserva_por_qr(p_qr)`, que
  devuelve una sola reserva y sin teléfono, consumo ni ids.
- Se puede reservar sin cuenta (INSERT `anon`), pero la política obliga a que
  la reserva nazca limpia: `organica`, `pendiente`, sin RP, sin cliente, sin
  consumo ni mesa, 1–20 personas y fecha de hoy en adelante (hora de México).
- **El QR no garantiza acceso.** Apartar lugar no es lo mismo que entrar: el
  antro conserva su derecho de admisión, código de vestimenta y edad mínima.
- **"1 reserva por cliente / antro / día"**: implementada para clientes con
  cuenta con el índice único `reservations_una_por_cliente_dia`
  (`cliente_id, club_id, fecha`, solo reservas `pendiente | confirmada |
  usada`, del pase 1, `sql/2026-11-20-estabilidad.sql`; confirmado en el
  catálogo de producción el 28/11/2026). `/cliente/reservar` traduce el 23505.
  Las reservas sin cuenta no tienen `cliente_id`: las limita el tope por
  teléfono e IP del pase 2 (`reserva_intentos`).

### Comisiones
- Se generan **solo con check-in + consumo**: al registrar el **primer**
  `consumption_entries` de una reserva. Si el cliente nunca llega o nunca
  consume, no hay comisión ni bono.
- Se calcula una sola vez, con el monto del primer cargo. Si después se agregan
  más consumos, la comisión **no** se recalcula. Es una simplificación
  consciente.
- Estados: `pendiente`, `validada`, `pagada` (así aparecen en la UI). **No hay
  pantalla para cambiar el estado**: todas nacen `pendiente` y ahí se quedan.
  Marcarlas como pagadas es un flujo que aún no existe.
- El cálculo vive en Postgres, no en el cliente: `registrar_comision_reserva()`
  y `registrar_pago_dia()`, ambas `SECURITY DEFINER`. Es así a propósito: el
  staff dispara la creación pero no debe poder leer las tablas de sueldo.

### Semana
- Va de **lunes a domingo** y se usa para el desbloqueo de comisión y para
  contar los días de asistencia del RP.
- Todo lo de fechas sale de **`lib/fechas.ts`**, siempre en
  `America/Mexico_City` sin importar la zona del dispositivo: `hoyMexico()`
  ("YYYY-MM-DD"), `semanaMexico()` (lunes 00:00:00.000 a domingo
  23:59:59.999) y `mesMexico()`. No escribir otra versión de "hoy" o de la
  semana en una página: usar estas.
- **Noche operativa**: de 00:00 a 07:59 sigue siendo la noche anterior
  (`nocheOperativaMexico()`, `semanaOperativa(ahora, semanasAtras)`,
  `mesOperativo()`, que devuelven fechas "YYYY-MM-DD"). El rendimiento y la
  nómina del RP (`/rp/panel`, `lib/rp-rendimiento.ts`) cuentan por la noche
  de la reserva (`reservations.fecha`), no por `created_at`.
- Convención de día de semana en todo el código: domingo=0 … sábado=6.

### Turnos y asistencia de RP
- El staff asigna turnos (`rp_schedule`): fechas sueltas o turnos fijos
  semanales (ver sección 3, `lib/turnos.ts`).
- El RP solo cuenta como asistente si hay **asistencia confirmada**
  (`rp_attendance`), por escaneo de su QR o marca manual del staff. Tener turno
  asignado no basta.

### Caja por mesa y panel del RP (en `desarrollo`; en producción después del pase)
- **Grupos por mesa**: una mesa de la noche es una `mesa_sesiones`; cada
  cliente (reserva o walk-in) es una `mesa_cuentas` con su RP. Una mesa
  puede tener varios grupos en la noche: cuando se cuadra, el siguiente
  grupo abre una sesión nueva. Lo cuadrado queda bloqueado ("no se
  modifica").
- **Nada se borra en caja**: consumos y pagos se anulan con motivo; una mesa
  cerrada se reabre con motivo; una mesa cuadrada no se reabre. Lo cuidan
  los triggers `caja_sin_borrar` y `caja_insert_coherente`, no solo RLS.
- **Permisos de caja** (`caja_tiene_permiso`, o los 8 de una vez con
  `caja_mis_permisos`): el staff abre mesas, registra consumo, cobra y
  cierra; anular, reabrir, cuadrar y cerrar la noche son del gerente/dueño
  salvo que se le den en `caja_permisos`. Un staff o RP dado de baja
  (`profiles.activo = false`) no ve la caja ni su nómina.
- **Comisión**: nace **al cuadrar la mesa**, una vez por cuenta, con el
  consumo de esa cuenta (`caja_liquidar_cuenta`). El desbloqueo semanal es
  una cuota: con `D`, la D-ésima reserva que consume ya paga. Diseño de
  reglas por antro: `docs/reglas-comision.md`.
- **Estados de reserva para el RP** (`rp_mis_reservas`, que solo devuelve
  las del RP que llama): Consumió (consumo > 0, cuenta para comisión) ·
  Llegó, sin consumo · No llegó (la noche ya cerró sin entrada) · Por llegar
  (la noche sigue abierta). Qué ve el RP lo decide un solo punto,
  `rp_nivel_visibilidad(club)` (hoy fijo en "estado + monto"). La tarjeta de
  cuota sale de `rp_progreso_cuota()`, que responde "sin cuota" si no aplica.
- **Errores en pantalla**: solo se muestran tal cual los avisos de las
  funciones (`raise exception`, código P0001); el resto pasa por
  `mensajeParaUsuario` (`lib/errores-base.ts`) y sale genérico.
- **Login** (`/api/auth/login`): bloqueo de 15 min tras 5 fallos del mismo
  correo desde la misma IP, 30 del correo desde cualquier IP o 20 de la
  IP; un RP dado de baja recibe 403.

---

## 6. Modelo de datos

Tablas reales en Supabase (verificadas por introspección):

| Tabla | Para qué |
|---|---|
| `profiles` | Usuarios y su rol. Ligada 1:1 a `auth.users` por `id`. |
| `clubs` | Los antros y toda su configuración de pagos. |
| `club_photos` | Galería, en el bucket `club-photos`. |
| `club_tables` | Mesas del antro. |
| `reservations` | Reservas, con su QR y consumo. |
| `consumption_entries` | Cargos de consumo por reserva (varios por reserva). |
| `commissions` | Comisión de RP (`tipo: "rp"`) y bono de plataforma (`tipo: "plataforma"`). |
| `rp_schedule` | Turnos asignados. |
| `rp_attendance` | Asistencia confirmada del RP. |
| `club_dia_tarifas` | Tarifa por día de asistencia, a nivel antro. |
| `rp_dia_tarifa_overrides` | Igual, pero personalizada para un RP. |
| `rp_comision_overrides` | Comisión por reserva personalizada para un RP. |
| `rp_pagos_dia` | Pago generado por cada día de asistencia. |
| `verificacion_documentos` | Documentos de verificación del antro (`tipo`: `comprobante_fiscal`, `foto_local`, `identificacion`; `storage_path` en el bucket privado). |

`profiles_legacy` (tabla vieja con contraseñas en texto plano) **ya no
existe**: la API responde que la tabla no se encuentra (verificado el
11/11/2026).

Columnas de verificación en `clubs`: `estado_verificacion` (`borrador |
en_revision | verificado | rechazado`), `motivo_rechazo`, `verificado_en`.

Buckets de Storage:
- `club-photos` — **público** (galería del catálogo). Rutas
  `{club_id}/{uuid}-{nombre-de-archivo}`.
- `verificacion-docs` — **privado**, 10 MB, imágenes y PDF. Rutas
  `{club_id}/{tipo}-{uuid}.{ext}`. Solo se lee con URL firmada.

Funciones SQL: `current_role_name()`, `current_club_id()` (helpers usados por
todas las políticas de RLS), `registrar_pago_dia()`,
`registrar_comision_reserva()`, `obtener_reserva_por_qr()`,
`rls_auto_enable()` y las funciones de los triggers de abajo.

Triggers (lo que RLS no puede hacer porque no compara valor viejo y nuevo):
- `profiles_no_escalar` en `profiles`: nadie fuera del admin cambia su
  `role` ni su `club_id`.
- `clubs_candado_verificacion`: fuera del admin, la única transición
  permitida es `borrador | rechazado → en_revision`, y solo con los dos
  documentos requeridos subidos. Nadie más toca `verificado_en` ni
  `motivo_rechazo`.
- `clubs_candado_insert`: un antro creado por un no admin nace en
  `borrador`, sin `verificado_en` ni `motivo_rechazo` y con el bono por
  defecto, aunque el INSERT mande otra cosa (lo corrige, no da error).
- `clubs_candado_bono`: solo el admin cambia `bono_organica_tipo` y
  `bono_organica_monto`.

Los tres de `clubs` se aplicaron en producción en noviembre de 2026 y su
comportamiento está verificado con usuarios de prueba. El SQL está en
`sql/`:
- `clubs_candado_verificacion`, el bucket privado y sus 4 políticas:
  `sql/2026-10-27-verificacion-bucket-y-candado.sql`.
- `clubs_candado_insert` y `clubs_candado_bono`:
  `sql/2026-11-11-clubs-candados-insert-y-bono.sql`.
- La política restrictiva `verificacion_docs_restrictiva` y el borrado de
  las políticas viejas del bucket:
  `sql/2026-11-11-verificacion-docs-candado-storage.sql`.

### Desincronizaciones detectadas

- `clubs.ciudad` existe en la base pero **no está** en la interfaz `Club` de
  `types/index.ts`, y ninguna pantalla la usa. **(por confirmar con Diego: se
  usa o se borra)**

---

## 7. Deuda técnica conocida y aceptada

Ordenada por gravedad. Verificado contra producción el 11/11/2026.

### 🔴 Crítico

1. Ninguno abierto (el hueco de `club-photos` quedó resuelto, ver abajo).

### 🟠 Altos

2. **Un dueño puede crear un antro con `suscripcion_activa = true`** directo
   contra la API, y se guarda así. Hoy también se la puede activar con el
   botón del panel porque la suscripción es simulada. Al público ya no le
   basta con eso: también tiene que estar `verificado`, y eso lo exige la
   base (`clubs_select_anon_verificados`), no solo la app. Pero cuando entre
   el cobro real, `suscripcion_activa` debe quedar bajo candado (trigger).
   **(por confirmar con Diego)**
3. **Auto-registro de dueños sin validación.** `/dueno/signup` es público:
   quien sea crea una cuenta de dueño y un antro. Mitigado: el antro nace en
   `borrador` y no se publica sin la verificación del admin.
   **(por confirmar con Diego si el auto-registro abierto es intencional)**

### 🟡 Medios

4. ~~**Auto-deploy de Vercel sin conectar**~~ Resuelto: conectado el
   19/11/2026 (ver sección 2). Texto anterior: deploy manual con
   `npx vercel --prod --scope antroapp` mientras tanto.
5. **`/dueno/signup` no es transaccional**: crea el perfil y luego el club en
   dos pasos. Si falla el segundo, queda un dueño sin antro que ve "Antro no
   encontrado" para siempre.
6. **`/dueno/panel` asume un solo antro por dueño** (`.maybeSingle()` sobre
   `dueno_id`). Con dos clubs, la consulta falla y el dueño no ve ninguno
   (pasó en las pruebas del 11/11/2026). Y un dueño **sí puede** crear un
   segundo antro directo contra la API.
7. ~~**"1 reserva por cliente / antro / día" no implementada.**~~ Resuelto
   con el pase 1 (índice `reservations_una_por_cliente_dia`, confirmado en
   producción el 28/11/2026; ver sección 5).
8. **Sin flujo para marcar comisiones como pagadas.** Todas se quedan en
   `pendiente`.
9. **Staff puede ver la config de comisión del antro.** `comision_tipo`,
    `comision_monto` y `comision_desbloqueo_reservas` viven en `clubs`, que el
    staff necesita leer para el nombre y dirección. La regla "staff no ve
    sueldos" solo se aplicó a las tablas nuevas. Postgres no tiene RLS por
    columna, así que arreglarlo requiere mover esos campos a otra tabla.
10. **Los documentos de verificación no tienen límite por tipo.** Un dueño
    puede subir varios archivos del mismo tipo; el panel solo muestra que ya
    hay uno.

### ⚪ Bajos

11. `app/admin/page.tsx` calcula sus rangos "desde hace N días" con
    `toISOString().slice(0, 10)`, que es fecha UTC: de 18:00 a 23:59 hora de
    México el corte se corre un día. Debería usar `lib/fechas.ts`.

### ✅ Resuelto (ya no es deuda)

- Fugas sin sesión en `profiles` y `reservations`: un anónimo lee 0 filas
  (verificado 11/11/2026). El boleto público usa `obtener_reserva_por_qr`.
- Escalada de privilegios en `profiles`: políticas por rol y club y trigger
  `profiles_no_escalar`.
- `profiles_legacy` eliminada.
- INSERT anónimo de reservas acotado (nacen `pendiente`, orgánicas, sin
  consumo).
- `/rp/panel` valida el rol.
- `/api/admin/create-staff` autoriza por rol y club.
- Turnos fijos de RP con `es_fijo`, `dias_semana` y `fecha_inicio`.
- `getWeekRange()` duplicada y basada en el dispositivo: reemplazada por
  `lib/fechas.ts` (hora de México).
- **`clubs` abierta por la política del demo**: se borró
  "Acceso abierto demo - clubs" (`using true`) y el anónimo solo lee antros
  verificados y con suscripción activa (`clubs_select_anon_verificados`,
  `sql/2026-11-11-clubs-quitar-politica-abierta.sql`). Verificado el
  11/11/2026: el anónimo no puede INSERT/UPDATE/DELETE, la reserva sin
  cuenta sigue funcionando; dueño, staff, RP, cliente y admin siguen bien.
- **Bucket `club-photos` abierto para escritura, incluso sin sesión**
  (cualquiera podía subir y borrar fotos de cualquier antro). Se aplicó
  `sql/2026-11-11-club-photos-candado.sql` y, como eso no bastó, tres
  políticas **restrictivas** (`club_photos_restrictiva_insert`,
  `_update` y `_delete`): solo el dueño de la carpeta del club o el admin
  suben, sobrescriben o borran. Verificado el 11/11/2026 con sesiones
  reales: anónimo, cliente y dueño ajeno no pueden subir, sobrescribir ni
  borrar; el dueño sí desde `/dueno/panel`; el admin sí; la lectura pública
  y las fotos del listado y de la ficha siguen funcionando.
  **Ojo:** las políticas permisivas abiertas
  `club_photos_storage_insert_open` y `club_photos_storage_delete_open`
  **siguen existiendo**; están neutralizadas por las restrictivas (que se
  aplican con AND), pero conviene borrarlas para que no confundan. El SQL
  de las tres restrictivas está en `sql/2026-11-11-club-photos-restrictivas.sql`.
- **Comisiones, pagos por día y documentos de verificación**
  (`sql/2026-11-11-restrictivas-comisiones-y-pagos.sql`, 4 políticas
  restrictivas): staff, gerente y dueño ya no fabrican comisiones de RP ni
  pagos por día insertando directo (solo nacen por
  `registrar_comision_reserva` / `registrar_pago_dia`; fuera del admin solo
  se inserta el bono de plataforma, pendiente, de una reserva orgánica); el
  staff ya no lee `commissions`; el dueño ya no borra filas de
  `verificacion_documentos`. Verificado el 11/11/2026 con sesiones reales y
  con los flujos de la UI (check-in y consumo, bono orgánico, asistencia por
  QR y manual, nómina del RP, panel del gerente, dashboard del admin).
  **Ojo:** siguen existiendo, neutralizadas por las restrictivas, las
  permisivas viejas `commissions_insert_club_staff`,
  `rp_pagos_dia_insert_club_staff` y `verif_docs_delete`.
- Verificación de dueños: el bucket `verificacion-docs` solo lo usan el dueño
  de cada carpeta y el admin (verificado con dueño ajeno, cliente, RP, staff y
  anónimo); el dueño no puede autoverificarse, ni crear un antro ya
  verificado, ni tocar el bono.

### Datos de prueba en producción

Los antros de prueba "Antro Demo", "Lounge Elite" y "Club Nocturno XYZ" **se
quitaron de producción el 11/11/2026**, con sus reservas de prueba (6, todas
orgánicas y sin cliente ni RP), sus filas de `club_photos` y sus archivos del
bucket. No tenían dueño, staff, RPs, mesas ni comisiones. El respaldo completo
está en `backups/2026-11-11-antros-de-prueba.json`, **solo local**: `backups/`
está en `.gitignore` porque trae nombres y teléfonos.

**Club Demo** (`d2f531df-8116-442e-b967-4a1004fcd02e`) es el **antro de
demostración** de la plataforma, publicado (verificado y con suscripción).
Hasta el 12/11/2026 era "SIX GDL": se le cambiaron nombre, dirección, ciudad,
horario, ambiente y depósito ($100) y se borraron lat/lng. Respaldo de su
fila y fotos anteriores en `backups/2026-11-12-six-gdl-antes-de-club-demo.json`.
Lo que conserva de SIX GDL:
- Sus **3 fotos siguen siendo las de SIX GDL** (y su `storage_path` dice "SIX
  GDL"). Faltan fotos propias: medidas y pasos en
  `demo-assets/club-demo/LEEME.md` (carpeta solo local).
- Su dueño (diegogv), la gerente "Lorena Olvera" (`lolo.demo@example.com`),
  los RPs "Carlos Méndez" (`jj.demo`), "Jimena Rosas" (`juan.demo`), "Pablo
  Treviño" (`pedro.demo`) —renombrados el 19/11/2026, respaldo en
  `backups/2026-11-19-renombres-personal-club-demo.json`— y "RP Demo", que es
  una cuenta Gmail real de Diego (no se toca); sus 29 mesas y sus turnos. El 17/11/2026 se borraron sus 13 reservas
  viejas y los correos `@six.com` pasaron a `*.demo@example.com` (respaldo
  en `backups/2026-11-17-club-demo-restos-six.json`).

Datos demo de Club Demo: **los genera `scripts/demo-datos.mjs`**, que se
puede volver a correr cuando haga falta.
- Uso: `node scripts/demo-datos.mjs --fecha=2026-11-25` (simula) y luego con
  `--si` (escribe). Borra primero solo lo demo de Club Demo: reservas con
  teléfono `0000000…` y sin `cliente_id` (con sus consumos y comisiones), y
  turnos, asistencias y comisiones individuales de las cuentas `demo_*` del
  club. Nunca borra cuentas.
- Genera la noche objetivo (40 reservas, 27 con entrada, mesa y consumo; 13
  sin entrar para escanear en vivo) y las noches jueves–sábado de la semana
  anterior. Usa la noche operativa (corte 08:00, hora de la Ciudad de México).
- RPs: `demo_mariana` ($150 fijo), `demo_diego` (10 %), `demo_valeria`
  ($200 fijo), `demo_luis` (8 %) y `demo_fernanda` ($150 fijo), con turno fijo
  mié–sáb más el día de la noche objetivo si cae fuera (p. ej. lunes).
  `demo_andres` existe pero sin datos. Para una junta: `scripts/demo-respaldo.mjs`
  (respaldo y conteos, `--comparar`), `scripts/demo-horario.mjs` (horario con
  rollback) y `scripts/recorrido-produccion.mjs`; el orden, en
  `docs/junta-2026-12-07.md`. Contraseña en
  `backups/2026-11-12-club-demo-credenciales.json` (solo local).
- Corrida actual (19/11/2026, objetivo miércoles 25/11): jueves 19 (28/18),
  viernes 20 (31/21), sábado 21 (28/19) y miércoles 25 (40/27) — reservas/con
  entrada. Ojo: las noches futuras ya traen consumos (es a propósito para la
  demo).

El Vaquero tiene 3 fotos que son **copias de las fotos reales de SIX GDL**,
puestas a propósito para evaluar la galería. No son fotos reales de ese antro.

**Panic Room** (`8e433d37-ac56-407e-82a6-4e405d6d9fdc`), negocio real, se
cargó el 12/11/2026 como **borrador oculto**: `estado_verificacion =
'borrador'`, `suscripcion_activa = false`, sin dueño (`dueno_id` nulo), con 4
fotos tomadas de su Instagram (con su marca de agua, sin recortar).
**Pendiente de autorización del cliente**: no publicarlo ni verificarlo hasta
que la dé. Los datos y fotos originales viven en `demo-assets/panic-room/`,
que está en `.gitignore` (imágenes de un tercero, nunca a Git). Desde el
12/11/2026 también está oculto por la API: las restrictivas de
`sql/2026-11-12-clubs-select-solo-publicados.sql` (bloques 1 y 2, aplicados)
dejan ver un antro no publicado y sus fotos solo a admin, su dueño y su
staff/RPs (prueba: `node scripts/probar-clubs-visibilidad.mjs`). Ojo: los
archivos del bucket `club-photos` siguen siendo públicos para quien ya tenga
la URL exacta.

Quedan cuentas que parecen de prueba (2 usuarios de auth sin perfil, "Landing
Test" y varios clientes de Diego). Se dejaron a propósito: borrarlas es
decisión de Diego.

---

## 8. Cómo se trabaja en este proyecto

- **Español siempre**: conversación, comentarios de código, mensajes de commit y
  textos de la UI.
- **Por fases, con aprobación de Diego en cada paso.** Los cambios grandes se
  parten en checkpoints: se entrega una parte, Diego la revisa, y hasta
  entonces se sigue. No adelantarse a la siguiente fase.
- **SQL**: Claude Code escribe directo **solo en antroapp-dev**
  (`DATABASE_URL_DEV`). A producción solo lee el catálogo, en solo lectura
  (sección 2, "Ramas y entornos"). No hay token personal de Supabase y no se
  usa. Todo cambio de esquema en producción se entrega como SQL **completo y
  listo para pegar** en el SQL Editor, en un solo bloque y con su rollback,
  después de pasar sus pruebas en dev. Después de que Diego lo corra,
  verificar por introspección que quedó aplicado antes de seguir.
- **Nada de `git commit`, `git push` ni deploy sin que Diego lo pida
  explícitamente.** El trabajo se deja en el working tree para que él lo revise.
- **Verificar antes de afirmar**: `npx tsc --noEmit` después de cada cambio, y
  `npx next build` antes de cualquier deploy. Para cambios de UI, capturas con
  Playwright a 390×844 (y 360×740 para revisar el caso apretado).
- **Datos de prueba**: se crean con la *service role key*, se usan y **se
  borran al terminar**. Nunca dejar usuarios ni antros de prueba sueltos en la
  base salvo que Diego lo pida.
- **Reportes cortos y honestos**: qué se hizo, qué falló, qué quedó pendiente.
  Si algo no se pudo verificar, se dice; no se da por bueno.

### Temas visuales

Dos identidades separadas, ambas con sus tokens en `app/globals.css` y
aplicadas por `layout.tsx` con un componente envolvente. Los componentes de
shadcn se restilizan solos vía tokens; **no hardcodear colores en las páginas**.

- **`.theme-noche`** (`components/theme-noche.tsx`) — cara al cliente: landing,
  `/cliente/*`, `/r/*` y `/acceso-negocios`. Negro obsidiana `#0B0A0A`, oro
  latón `#C9A227`, vino `#4A0E0E` para detalles puntuales, texto cálido
  `#F2EFE9`, grano sutil de papel impreso. Instrument Serif para títulos, Inter
  para el cuerpo. Esquinas de ~5px, nunca píldoras.
- **`.theme-control`** (`components/theme-control.tsx`) — operativo:
  `/rp/*`, `/staff/*`, `/dueno/*`, `/admin/*` y las de contraseña. Fondo claro
  `#F6F6F4`, alto contraste, solo Inter. **El color se reserva para estados**:
  `--status-ok` (verde), `--status-warn` (ámbar), `--status-err` (rojo). Nada
  decorativo, sin fotos ni degradados.

Referencia de marca para el tema noche: mexicana premium (Clase Azul, Casa
Dragones). Evitar explícitamente el look genérico morado-degradado.

---

## 9. Pendientes inmediatos

### Rama `post-junta` (24/11/2026): sobre `candidato-pase`, para el "pase 2"

Alta de antros desde /admin (asistente transaccional), baja de staff y
gerentes con motivo (un perfil con `activo = false` o con contraseña
temporal no tiene rol en la base), registro de actividad, configuración por
antro de lo que ve el RP y de la regla de comisión (vale desde el lunes
siguiente), linterna del escáner, monitoreo (`/api/salud`, errores sin datos
personales), restauración de respaldos en dev, tema oscuro en /dueno y
/admin (punto único `lib/tema-reportes.ts`) y la fase 2 integrada. Detrás de
banderas **apagadas**: `NEXT_PUBLIC_LEGALES`, `NEXT_PUBLIC_CAPTCHA_TURNSTILE`,
`NEXT_PUBLIC_MENSUALIDAD` (Stripe, solo llaves de prueba salvo
`STRIPE_PERMITIR_PRODUCCION=1`), `ALERTAS_CORREO` y `NEXT_PUBLIC_FASE2`.
SQL en `sql/post-junta/` (01–12, cada uno con rollback; la cadena se ensaya
con `node scripts/dev/ensayo-pase2.mjs completo`). Orden y banderas:
`docs/pase-produccion.md`, «Pase 2». Bitácora: `docs/avance-post-junta.md`;
reporte: `docs/reporte-post-junta.md`.
**Hallazgo alto del pase 1**: aplicar `sql/post-junta/10a-pase1-autorizacion-sin-nulos.sql`
junto con el pase 1 (ver el runbook).

### Rama `candidato-pase` (23/11/2026): lista para el pase

`candidato-pase` = `desarrollo` + `noche2` (sin `fase2`), con tema oscuro en
nómina y /grupo, conversión solo con noches cerradas y cabeceras de
seguridad. El pase completo se ensayó en dev (`scripts/dev/ensayo-pase.mjs`):
esquema idéntico al de producción antes, idéntico al de la rama después,
todo en verde. Orden final, rollback por paso y criterios para parar en
`docs/pase-produccion.md`; detalle en `docs/reporte-pase.md`. La junta:
`docs/guion-junta.md`. Lo manual de seguridad: `docs/seguridad-manual.md`.

### Rama `noche2` (20/11/2026): integrada en `candidato-pase`

Caja en condiciones reales (idempotencia, saldo esperado, firma de la noche,
aviso sin conexión), números de `/grupo` (conversión, rendimiento por RP),
apps instalables Staff/RP/Dueño, arreglos de la auditoría móvil y el
comparativo de temas (`lib/tema-reportes.ts`, en "actual"). Integrarla es
decisión de Diego; su SQL va en el paso 7b del pase. Detalle en
`docs/reporte-noche-2.md`. La rama `fase2` (inventario y propinas, bandera
`NEXT_PUBLIC_FASE2`) es aparte: `docs/fase2.md`.

### Hecho en `desarrollo` y antroapp-dev, FALTA el pase a producción (bloque 6)

Todo probado en dev (ver "Pruebas contra dev" en la sección 2). El pase lo
pide Diego de forma explícita. **El paso a paso completo**, con
diagnósticos de solo lectura, verificación, rollback de cada paso y
problemas comunes, está en **`docs/pase-produccion.md`**. Resumen del orden
(la cadena de rollbacks en orden inverso deja el esquema idéntico al de
producción, probado el 19/11/2026):

1. Respaldo del día (ver `docs/respaldos.md`) y diagnósticos (duplicados).
2. `sql/2026-11-20-cover.sql`
3. `sql/2026-11-20-caja-por-mesa.sql`
4. `sql/2026-11-20-estabilidad.sql`, **seguido del merge** (paso 7) el mismo
   día: el código nuevo necesita `login_intentos` y el viejo pierde
   comisiones con las funciones nuevas.
5. `sql/2026-11-20-nomina-y-grupo.sql`
6. `sql/2026-11-21-rp-panel.sql` y `sql/2026-11-21-caja-permisos.sql`
7. Merge de `desarrollo` a `master` (publica el código nuevo).
8. **Después** del código nuevo: `sql/2026-11-20-caja-candado-puerta.sql`
   (rompe el "Confirmar entrada" viejo si se aplica antes).
9. Recorrido de los 6 roles en producción.
10. El 25/11 después de las 08:00: `node scripts/demo-datos.mjs --fecha=2026-11-25 --si`.

Con eso quedan resueltos los pendientes 1, 4, 5 (caja; falta alta masiva de
RPs), 6 y el error del panel de staff después de medianoche. El 2 (bono de
plataforma) ya no aplica: no hay bono.

### Lista anterior

Por prioridad:

1. **Reescribir `registrar_comision_reserva` y `registrar_pago_dia`**
   (versión actual en `sql/2026-11-11-funciones-registrar-ACTUALES.sql`)
   para que lean el consumo de `consumption_entries`, calculen la semana en
   `America/Mexico_City` dentro de la base, validen que la reserva
   pertenezca al RP y al club, y sean idempotentes. Hoy confían en datos
   del navegador (consumo y rango de la semana) y se pueden duplicar.
2. Mover el cálculo del bono de plataforma a una función en la base (hoy lo
   calcula el staff en el navegador y lo inserta directo).
3. Mover `bono_organica_*` y la config de comisiones de `clubs` a una tabla
   con lectura restringida: hoy cualquier usuario con sesión lee los
   términos de todos los antros (ver sección 7, punto 9).
4. Política de UPDATE en `commissions` para marcarlas pagadas, solo gerente
   y dueño (hoy nadie puede, ni el admin desde el navegador).
5. Cuenta de grupo, caja, coordinador de piso y alta masiva de RPs
   (plantillas de ~130 por antro).
6. El índice de "1 reserva por día"
   (`sql/2026-11-borrador-una-reserva-por-dia.sql`), junto con el cambio de
   código para mostrar un mensaje claro al rechazar un duplicado.
7. Arreglar el auto-deploy de Vercel.
8. El candado de `suscripcion_activa` en la base (sección 7, punto 2).
9. Un dueño con dos antros rompe `/dueno/panel`: soportar varios o impedir
   en la base que un dueño tenga dos.
10. Limpieza menor: borrar las permisivas viejas ya neutralizadas por
    restrictivas (`club_photos_storage_insert_open`,
    `club_photos_storage_delete_open`, `commissions_insert_club_staff`,
    `rp_pagos_dia_insert_club_staff` y `verif_docs_delete`).

---

## 10. Lecciones aprendidas

- **En dev "Automatically expose new tables" está apagado**: una tabla sin
  GRANT explícitos no la lee nadie. Todo SQL nuevo lleva sus GRANT para
  anon, authenticated y service_role (en prod la exposición automática da
  todo y hay que revocar).
- **`set local role` dentro de un archivo que se aplica en una transacción
  se queda para TODO lo que sigue.** Las verificaciones con otro rol van en
  pruebas aparte, no en el SQL a aplicar.
- **En plpgsql, `a and new.columna` evalúa `new.columna` aunque `a` sea
  falso**: en un trigger compartido por tablas distintas, anidar los if.
- **Con service_role o postgres no hay RLS**: "nada se borra" y la
  coherencia de la caja se hacen con triggers, no con políticas.
- **Supabase no deja borrar `storage.objects` por SQL**: se vacía con la API
  de Storage.
- **Finales de línea**: con `core.autocrlf` un `.sql` puede quedar con CRLF
  y el `` termina dentro del cuerpo de las funciones. `.gitattributes`
  fija LF para `*.sql` y `*.mjs`, y `aplicar-dev.mjs` lo normaliza.
- **El límite de intentos de la app** (/api/auth/login) solo cubre los
  formularios; contra quien llama a Supabase Auth directo están los límites
  y el CAPTCHA del dashboard de Supabase.

- **Las políticas permisivas de Storage se suman entre sí (OR).** Una sola
  política mal acotada (por ejemplo, sin filtrar `bucket_id`) abre **todos**
  los buckets aunque los demás tengan políticas correctas. Pasó con
  `verificacion-docs`: una política vieja dejaba a cualquier usuario con
  sesión leer, subir y borrar documentos privados. Para un bucket sensible,
  usar además una política **restrictiva** (`as restrictive`), que se aplica
  con AND sobre todas las demás. Y probar siempre con sesiones reales de cada
  rol, no solo leer las políticas.
- **Una política abierta heredada del demo (`using true`) sigue activa
  aunque se agreguen políticas nuevas, porque las permisivas se suman.** Al
  endurecer una tabla hay que listar y borrar las políticas viejas, no solo
  agregar las nuevas.
- **Un dueño con dos antros rompe `/dueno/panel`**: la consulta usa
  `.maybeSingle()` sobre `dueno_id`, y con dos filas falla y no muestra
  ninguno. Al crear datos de prueba, nunca dar dos clubs al mismo dueño si
  luego se va a abrir su panel.
- **Un dueño puede crear un antro con `suscripcion_activa = true`** directo
  contra la API. Lo que la UI no permite no está prohibido: cualquier campo
  que importe para publicar o cobrar tiene que estar protegido en la base
  (RLS o trigger).
- **Una función SECURITY DEFINER que recibe datos del cliente (montos,
  rangos de fechas) hereda toda la confianza que no debería.** Calcula
  dentro de la base lo que se pueda.
- **Un INSERT que "pasa" no significa que guardó lo que mandaste**:
  `clubs_candado_insert` corrige los valores en silencio. Para probar un
  candado, leer después lo que quedó guardado.
- **`npx next build` pisa la carpeta `.next` del servidor de desarrollo**:
  después del build, `servidor-dev` responde 500. Pararlo, borrar `.next` y
  levantarlo de nuevo.
- **Importar `scripts/dev/sembrar-dev.mjs` lo ejecuta** (no tiene guard de
  "solo si es el script principal"): volver a sembrar dev a media prueba.
  Copiar las constantes que hagan falta, no importarlas.
- **Una prueba de caja con Playwright cambia los datos de dev** (cuadra
  mesas, abre grupos): para repetirla, regenerar antes la noche demo.
- **Contar "entraron" no es lo mismo que contar "consumieron"**: la cuota
  del RP sale siempre de `rp_progreso_cuota()` (base), nunca de un conteo
  armado en el navegador.
- **Turbopack (servidor-dev) puede no recoger cambios de `app/globals.css`**
  hechos desde fuera del editor: la regla nueva no aparece en el CSS servido.
  Parar el servidor, borrar `.next` y levantarlo de nuevo. Revisar con
  `getComputedStyle`, no solo con la captura.
- **`app/manifest.ts` le gana a `metadata.manifest`** de un layout anidado:
  para que una sección declare su propio manifest, el del cliente tiene que
  ser un archivo estático (`public/manifest.webmanifest`) declarado en
  `app/layout.tsx`.
- **El Chromium de Playwright no emula `display-mode: standalone`** (CDP lo
  ignora): la instalabilidad se prueba con `Page.getAppManifest` y
  `Page.getInstallabilityErrors`.
- **Medir rendimiento con el build de producción**, no con `next dev`: el
  React de desarrollo es 2–5× más lento y exagera los tiempos.
- **Un reintento con mala señal puede duplicar**: toda escritura de dinero
  lleva clave de idempotencia y, al cobrar, el saldo que vio el staff.
- **`sembrar-dev` cambia la contraseña de los usuarios ficticios de dev**
  (la nueva queda en `backups/dev-credenciales.json`) y recrea las cuentas
  `demo_*` al correr después `demo-datos`: las sesiones abiertas de dev se caen.
- **Las pruebas de pantalla dependen de los datos de la semana**: con la
  demo de otro día, `/grupo` no tiene reservas y la conversión sale "—".
  Regenerar la noche demo antes de probar.
- **Antes de un pase, ensayarlo en dev**: rollbacks hasta igualar el
  catálogo de producción, pase paso a paso, comparar esquemas antes y después.
- **En plpgsql, `if not (x) then raise` NO rechaza si `x` es NULL** (y
  `rol = admin` es NULL cuando `current_role_name()` lo es: cuenta sin
  perfil, dada de baja o con contraseña temporal). Los ayudantes de
  autorización devuelven `coalesce(…, false)` y las condiciones en línea van
  en `coalesce(…, false)`. Probar siempre con una cuenta de Auth **sin
  perfil** (`scripts/dev/probar-autorizacion-nulos.mjs`).
- **Para confirmar que una prueba detecta un hueco hay que correrla sin el
  arreglo, y esa corrida SÍ cambia datos**: la limpieza de la prueba tiene que
  deshacer lo que alcance a hacer, no solo borrar lo que creó.
- **Stripe manda eventos del mismo segundo y en desorden**: el estado se
  aplica en la base con candado y desempate por estado, no comparando en el
  servidor.
- **Turnstile dibuja su casilla en un shadow DOM cerrado**: en pruebas se
  revisa por las peticiones a challenges.cloudflare.com o por
  `window.turnstile.getResponse()`.
- **antroapp-dev tiene la confirmación por correo encendida** y Supabase
  limita esos correos por hora: las pruebas de registro pueden chocar con el
  límite (`over_email_send_rate_limit`).
- **`next dev`/`next build` con otro `NEXT_DIST_DIR` agrega esa carpeta a
  `tsconfig.json`**: revertirlo (`git checkout tsconfig.json`) antes de
  commitear; ESLint ignora `.next-*/`.
- **En JS, `texto.replace(a, b)` interpreta `$$` en `b`** (deja un solo
  `$`): al generar SQL con reemplazos, usar `replace(a, () => b)`.
- **Un rollback con su propio `begin … commit` queda confirmado aunque el
  siguiente falle.** Revertir una cadena de pases que no está completa deja
  cambios sueltos: los ensayos se niegan a empezar si dev no la tiene completa
  (`exigirCadenaCompleta`, `scripts/dev/pases-util.mjs`). Y no detener tareas
  en segundo plano mientras corre un ensayo: el del 04/12/2026 murió a la mitad
  (dev se recuperó reaplicando por pasos hasta igualar la foto inicial).
