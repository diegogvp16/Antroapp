# Caja incremental (noche 7, rama `post-junta-6`)

`/staff/caja` revisaba la «firma de la noche» cada 10 s y, si cambió, volvía
a bajar **toda** la noche. Con gente operando, la firma cambia en cada
revisión: en la noche 5 se midieron ~330 MB por hora por teléfono
(`docs/prueba-carga.md`, «Cuellos de botella» §1). Con la bandera
`NEXT_PUBLIC_CAJA_INCREMENTAL=1`, la revisión pide **solo lo que cambió**.

Todo está en el working tree y en antroapp-dev. **Nada en producción.**

## Bandera

| `NEXT_PUBLIC_CAJA_INCREMENTAL` | Comportamiento |
|---|---|
| sin definir o distinto de `1` (por defecto) | Exactamente como hoy: firma cada 10 s (4 s sin red), y si cambió, descarga completa. |
| `1` | Revisión incremental (abajo). Si la base no tiene `caja_cambios_noche` (PGRST202), la caja vuelve sola a la revisión de siempre. |

Es `NEXT_PUBLIC_*`: se fija al compilar (hay que volver a desplegar para
cambiarla). Falta agregarla a `.env.example` (archivo compartido: lo hace el
coordinador).

## Diseño

### Base (`sql/post-junta-6/10-caja-incremental.sql`, rollback `…-rollback.sql`)

1. **Versión por fila** `version_tx bigint` en `mesa_sesiones`,
   `mesa_cuentas`, `caja_consumos`, `caja_pagos` y `caja_cuadres`: el id (64
   bits) de la transacción que insertó o modificó la fila por última vez. La
   pone un trigger `BEFORE INSERT OR UPDATE` (`caja_marcar_version`), así
   que también los cambios que son UPDATE —anular, cerrar, reabrir, cuadrar,
   liquidar cuentas— dejan rastro. **No es una hora**: no depende del reloj
   del teléfono ni del servidor. Las filas que ya existían quedan en NULL
   (las trae la descarga completa; si se modifican, toman versión). La
   columna se agrega sin default (un default volátil reescribiría la tabla).
   - Orden de triggers: Postgres dispara los BEFORE en orden alfabético.
     `<tabla>_version_tx` corre después de `<tabla>_sin_borrar` y de
     `<tabla>_insert_coherente`. Es necesario: `caja_sin_borrar` compara
     `to_jsonb(new)` con `to_jsonb(old)` y vería la versión nueva como un
     cambio prohibido. **No renombrar esos triggers.**
2. **`caja_cambios_noche(p_club_id, p_desde text)`**, `SECURITY DEFINER`,
   `STABLE`. Autoriza una vez con `caja_puede_ver` (las mismas reglas que las
   políticas de SELECT de caja); sin permiso devuelve NULL; anónimo no tiene
   EXECUTE. Todo sale de **la misma foto** (snapshot) de la consulta:
   - `marca`: la foto como texto de `pg_snapshot` (`xmin:xmax:xip,…`).
   - con `p_desde` = la marca anterior: las filas de la noche cuya
     transacción **no era visible** en esa foto
     (`not pg_visible_in_snapshot(version_tx, p_desde)`). Es exactamente lo
     que la lectura anterior no vio, aunque las transacciones terminen en
     otro orden que el que empezaron.
   - `fecha` y `noche` (siempre), `control` (por tabla: filas y suma de
     versiones; consumo y cobrado vigentes) y tres firmas md5: mesas,
     reservas con entrada aún sin sentar y catálogo (fase 2). De esas tres
     solo va la firma; las filas las lee la app por PostgREST, con RLS.

   ¿Por qué la foto completa y no un número? La primera versión usaba solo el
   `xmin` de la foto. Es correcto, pero en dev había una sesión de otro
   proceso *idle in transaction* con un xid abierto: cada revisión volvía a
   traer **todo** lo de la noche desde entonces (252 filas por revisión en
   vez de 5). Con la foto completa, la transacción larga solo hace que se
   traiga *su* fila cuando termine.

### App

- `lib/domain/caja-incremental.ts` (puro, sin React): bandera, aplicar
  cambios por id y volver a ordenar igual que la descarga completa, control
  del teléfono contra el de la base, nombres que faltan, y una serie que
  corre una sincronización a la vez.
- `lib/caja-incremental.ts`: `SincronizadorCaja`. Una revisión = **una**
  llamada a `caja_cambios_noche`. Hace la descarga completa de siempre
  (la misma `cargarCaja` de la página, con `version_tx`) si:
  - es la primera vez, o el staff tocó **Actualizar** / **Reintentar**;
  - cambió la noche operativa (corte de las 08:00) o apareció la noche de
    caja (primera mesa abierta);
  - el **control no cuadra** (una fila de menos, una versión vieja, un
    centavo distinto);
  - pasaron 30 min desde la última completa (con la pantalla a la vista;
    reloj monótono del teléfono, solo para espaciar). Cubre lo que el
    control no ve, como un RP que cambió de nombre. Con la noche de la
    medida cuesta ~0.5 MB cada media hora.
- Si la red falla a media revisión, **no se aplica nada**: la siguiente
  pide desde la misma marca. Pedir dos veces lo mismo no duplica (se
  reemplaza por id).
- Lo que pide la cola sin señal y las acciones del staff (`onCambio`, que
  hoy hacían una descarga completa después de cada consumo) ahora pide solo
  lo nuevo, y **espera** a que esté aplicado: «volver a leer después de
  guardar» sigue viendo lo guardado. Varias peticiones juntas se funden en
  una.
- Pantalla oculta (`document.visibilityState`): sin revisiones y sin
  temporizador. Al volver a verse (o al volver la red), una revisión en ese
  momento. Hoy tampoco revisaba oculta, pero el temporizador seguía
  despertando cada 10 s.
- `app/staff/caja/page.tsx`: con la bandera apagada el código que corre es
  el de siempre (la carga clásica no cambia; solo se le agregó el modo
  «con versiones» que usa la incremental). En `localhost` deja el motor en
  `window.__cajaIncremental` para las pruebas.

### Lo que no cambia

- Idempotencia y saldo esperado: las escrituras siguen igual
  (`clave_cliente`, `p_saldo_esperado`). La cola descarta lo ya guardado con
  las mismas filas (`clave_cliente` viene en cada consumo y pago).
- RLS: las filas de caja que da la función son las mismas que el usuario ya
  podía leer (mismas reglas). Reservas, mesas, catálogo y nombres se siguen
  leyendo con RLS.
- La «firma de la noche» (`caja_firma_noche`) se queda: la usa la caja con
  la bandera apagada.

## Medidas (antes / después)

**Cómo**: `node scripts/dev/probar-caja-incremental.mjs medir
--bases=<sin bandera>,<con bandera> --segundos=120`. Arma un antro de prueba
con 60 mesas, 500 reservas (300 con entrada), 120 grupos y ~1,180 consumos;
abre `/staff/caja` en un teléfono (Chromium, 390×844) y, durante 120 s,
7 actores operan (4 de staff y 3 de gerente, 0.3–1 s entre operaciones:
consumo, cobro, puerta y sentar, anular, rotar mesas; ~11 operaciones por
segundo). Cuenta las peticiones del teléfono y sus bytes
(`responseBodySize + responseHeadersSize`, el mismo método de
`probar-carga-noche.mjs`). Las dos apps son el **build de producción**
contra antroapp-dev (`NEXT_DIST_DIR=.next-caja-off` en el puerto 3041 sin
bandera y `.next-caja` en el 3042 con bandera), con la misma noche, una
después de la otra.

| | Como hoy (bandera apagada) | Incremental | |
|---|---|---|---|
| Datos en 120 s | 2,305 KB | 144 KB | −94 % |
| **MB por hora por teléfono** | **67.5** | **4.2** | ÷16 |
| Consultas por minuto | 72 | 7 | ÷10 |
| Descargas completas en la ventana | ~12 (cada revisión) | 0 (solo la primera carga, antes de la ventana) | |
| Filas por revisión | toda la noche | ~108 (las ~110 operaciones de esos 10 s) | |
| Desajustes del control | — | 0 | |

Segunda corrida, en el orden inverso (primero la incremental, después la
de hoy), para descartar que el orden influya. La noche crece mientras corre
la primera app, así que la segunda siempre mide una noche más grande:

| Corrida | Primera app | Segunda app |
|---|---|---|
| 1 | Como hoy: 67.5 MB/h, 72 consultas/min | Incremental: 4.2 MB/h, 7 consultas/min |
| 2 | Incremental: 4.5 MB/h, 8.5 consultas/min | Como hoy: 100.3 MB/h, 72.5 consultas/min |

Carga inicial con la noche recién armada (la primera app de cada corrida):
500 KB como hoy, 508 KB incremental (+1.6 %: la llamada de la marca y la
columna `version_tx`), 44 consultas en los dos casos.

Lectura:

- **Antes** el costo crece con el tamaño de la noche (cada revisión baja
  todo): con esta noche de ~1,200 consumos, 67.5 MB/h; con la noche de la
  noche 5 (más grande), 330 MB/h. **Después** el costo crece con el número
  de **cambios** (cada revisión baja solo lo que pasó en esos 10 s) y ya no
  con el tamaño: una noche del doble de grande cuesta lo mismo por hora.
- Con la caja abierta y nada pasando, una revisión es una sola petición
  con marca, firmas y control (no se midió por separado; antes era la
  firma, ~1 KB).
- La carga inicial es la misma descarga completa de siempre más una
  llamada (y la columna `version_tx`): +1.6 % con la misma noche.

Límites de la medida: una sola máquina y Supabase de dev (con otros carriles
probando a la vez); 120 s por app; el ritmo de operaciones (~11/s) es el de
7 personas sin pausa, más alto que una noche normal; mide bytes y
peticiones del teléfono, no el egress que factura Supabase (que además
comprime). No se midió CPU del teléfono.

## Pruebas

| Prueba | Contra | Resultado |
|---|---|---|
| `node scripts/dev/probar-caja-incremental.mjs base` (motor real de la app desde Node, sesiones reales): permisos; cada tipo de cambio (puerta, abrir —crea la noche—, sentar reserva y walk-in, consumo, cobro, anular consumo y cobro, cerrar, reabrir, cuadrar con cuentas liquidadas, segundo grupo, mesa nueva, cerrar la noche) con el teléfono = descarga completa campo por campo **sin** descarga completa; transacción lenta que empieza antes y termina después (su versión es menor: una marca «la mayor que vi» la perdería; aquí llega en la siguiente revisión); control que detecta fila faltante, versión vieja y un centavo; respuesta perdida después de que la base respondió, corte al leer reservas, corte a media descarga completa; 6 sincronizaciones juntas = 2 llamadas; 40 s con 3 sesiones operando al azar (~700 operaciones, ~30 mesas rotadas, reaperturas) y 2 teléfonos revisando cada 250/400 ms: iguales a la descarga completa, 0 desajustes; cuadre (`verificar-cuadre.mjs --club`) | dev | **43/43** |
| `… navegador --base=http://localhost:3042` (build de producción con bandera): 3 teléfonos 50 s, uno con red lenta por CDP (600 ms, 400 kbit/s), uno con la mitad de las peticiones cortadas (antes de llegar o con la respuesta perdida) y uno normal, mientras 3 sesiones operan (~190 operaciones); al final cada teléfono = descarga completa campo por campo, sin descargas completas de más; pantalla oculta 25 s = 0 revisiones, al volver a verse revisa en < 2.5 s; noche cerrada igual en los 3; cuadre exacto; sin errores de página | dev | **13/13** (dos corridas) |
| `probar-caja-multi.mjs http://localhost:3042` (con bandera) | dev | 16/16 |
| `probar-caja-multi.mjs http://localhost:3041` (sin bandera) | dev | 16/16 |
| `probar-caja-sin-red.mjs http://localhost:3042` (cola sin señal, con bandera) | dev | 41/41 |
| `probar-caja.mjs` (con el SQL aplicado) | dev | 168/168 |
| `probar-caja-concurrencia.mjs` (con el SQL aplicado) | dev | 29/29 |
| SQL: aplicar → rollback → reaplicar | dev | El rollback no deja nada del bloque (diff del esquema sin `version_tx`, `caja_marcar_version` ni `caja_cambios_noche`); queda **aplicado** en dev. |

Nota de la red cortada en el navegador: en 50 s cada teléfono hace ~10
peticiones, así que hubo pocos cortes reales (4 por corrida). Los cortes en
cada punto delicado se prueban de forma determinista en el modo `base`.
Además, `postgrest-js` reintenta solo los GET (hasta 3 veces); el RPC es
POST y no se reintenta: si se pierde, la siguiente revisión lo repite.

## Para producción (pendiente, decide Diego)

1. Aplicar `sql/post-junta-6/10-caja-incremental.sql` por el SQL Editor (con
   su rollback listo). Es aditivo: la app sin bandera no lo usa y la caja de
   hoy sigue igual. `ALTER TABLE … ADD COLUMN` sin default toma un candado
   breve de las 5 tablas: aplicarlo fuera de la noche. Verificar después por
   introspección (columna, 5 triggers `*_version_tx`, función con
   `p_desde text`).
2. Desplegar con `NEXT_PUBLIC_CAJA_INCREMENTAL=1` (primero en Preview contra
   dev). Si algo sale mal: quitar la bandera y volver a desplegar; o
   correr el rollback (la app detecta que falta la función y vuelve sola a
   la revisión de siempre).
3. Agregar la bandera a `.env.example` y al runbook del pase.

## Pendiente / límites conocidos

- Nombres de personal que cambian a media noche: se ven hasta la siguiente
  descarga completa (≤ 30 min) o al tocar Actualizar.
- Una transacción de escritura muy larga en la base (no de la app) no rompe
  nada: su fila llega cuando termine.
- Fase 2: el catálogo se vuelve a leer cuando cambia su firma (precio o
  existencias); no se probó con `NEXT_PUBLIC_FASE2=1` (en dev no está la
  tabla `productos`). Las propinas sueltas siguen con su propia lectura.
- Supabase Realtime (avisos empujados en vez de revisar cada 10 s) sigue sin
  hacerse; con esto la revisión ya cuesta poco.
- El script `probar-carga-noche.mjs` sigue midiendo la caja sin bandera;
  para comparar con su noche grande habría que construir la app con la
  bandera y repetir su `medir`.
