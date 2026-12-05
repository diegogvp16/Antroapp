# Pase 2 consolidado: 9 pegadas en vez de 54

> **NO EJECUTADO.** Escrito el 04/12/2026 (noche 8). El pase lo pide Diego de
> forma explícita. Es **otra forma de pegar el mismo SQL** de
> `docs/pase-2.md`: mismo orden, mismos archivos, mismo resultado en el
> catálogo (probado en dev, abajo). Lo que no cambia sigue en
> `docs/pase-2.md`: respaldo, `CRON_SECRET`, merge, banderas, criterios para
> parar y lo que Diego hace a mano. **La versión de 54 pegadas sigue siendo
> válida** como alternativa (ver al final).

## Qué cambia

| | Por pasos (`docs/pase-2.md`) | Consolidado (este documento) |
|---|---|---|
| Pegadas de SQL | 54 (38 archivos + 16 índices sueltos del Q23) | **9** (8 sin la fase 2) |
| Transacción | una por archivo | una por bloque: si algo falla, no queda nada del bloque |
| Se puede pegar dos veces | algunos archivos sí, otros fallan a la mitad | no: la guarda del bloque lo rechaza sin cambiar nada |
| Orden | a mano, por tabla | la guarda exige el bloque anterior |
| Rollback | 39 archivos en orden inverso | 9 bloques en orden inverso, cada uno con su guarda |
| Verificación | consulta por paso | `00-estado.sql` (SQL Editor) o `node scripts/pase-verificar.mjs` |
| Índices del Q23 | `CONCURRENTLY`, uno por pegada | dentro del B8, sin `CONCURRENTLY` (abajo, «Índices») |

Los bloques los **genera** `node scripts/pases/consolidar.mjs` a partir de
los archivos de cada paso (`scripts/pases/definicion.mjs` dice qué paso va en
qué bloque). No se editan a mano: si cambia un archivo de origen, se
regeneran y se vuelve a ensayar. `node scripts/pases/consolidar.mjs
--comprobar` dice si están al día (sale con error si no). Cada bloque lista
en su encabezado los archivos que trae, con el inicio de su sha256.

## Los bloques (`sql/pase-2-consolidado/`)

| Bloque | Pasos de `docs/pase-2.md` | Qué trae | Notas |
|---|---|---|---|
| — | `00-estado.sql` | **Solo lectura**: qué bloques están aplicados | Antes del B1 y después de cada bloque |
| B1 | P1–P5 (`post-junta/01`–`05`) | Alta de antros, baja de personal, actividad, legales | Requiere el pase 1 (`login_intentos`) |
| B2 | P6–P10 (`post-junta/06`, `07`, `08`, `10`, `11`) | Mensualidad, reglas de comisión, seguridad | |
| B3 | P11a, P11b (`fase2/…inventario-propinas`, `post-junta/09`) | Inventario y catálogo | **Opcional (fase 2)**. Si no va, se salta y el B4 sigue igual |
| B4 | P12, Q1–Q5 | Permisos, sesión, un dueño un antro, fotos, `rp_es_del_club` | |
| B5 | Q6–Q10, Q10b (`post-junta-3/02`) | Concurrencia de puerta y cobro, antiabuso de reservas e IP | |
| B6 | Q11–Q13 | Asistente de alta, reglas, clonar y grupo | |
| B7 | Q14–Q18 | Correos, invitaciones, importar mesas | **Antes**: `sql/post-junta-2/22-importar-mesas-diagnostico.sql` (solo lectura). Si devuelve filas, no seguir |
| B8 | Q19–Q24 | Cierre, exportes, salud, índices, caja | Fuera del horario de operación (índices) |
| — | Merge (P13) | Igual que en `docs/pase-2.md` | El código nuevo necesita B1–B8 |
| B9 | R1 (`post-junta-2/41`) | Visibilidad del RP | **Después del merge** |

Cada bloque empieza con una **guarda** que no cambia nada y aborta si:

- falta el bloque anterior (el B4 acepta que falte el B3, que es opcional;
  el B3 no corre si ya está el B5);
- el bloque ya está aplicado.

El rollback de cada bloque tiene su guarda: exige que el bloque esté aplicado
y que **ningún bloque posterior** (de este pase ni de los pases 3 y 4) lo
esté. Todas las condiciones van con `coalesce(…, false)`.

### Índices (Q23 dentro del B8)

`CREATE INDEX CONCURRENTLY` no puede ir dentro de una transacción, y por eso
el Q23 por pasos son 16 pegadas. En el B8 va la versión transaccional
(`70-indices.sql`, mismos índices que `70-indices-prod.sql`: el ensayo lo
confirma con el catálogo). Con las tablas de hoy en producción (la mayor,
`rp_schedule`, tiene unos 444 renglones; conteo de solo lectura del
04/12) cada índice tarda milisegundos y el bloqueo de escritura dura lo
mismo. Aun así: **fuera del horario de operación**. Si el pase se hiciera
con tablas grandes, el Q23 se pega aparte con la versión de producción y el
B8 se pega sin él (es la alternativa por pasos).

## La noche del pase

Lo de antes y lo de después es igual que en `docs/pase-2.md` (respaldo del
día, `CRON_SECRET`, merge, humo). El SQL:

1. `node scripts/pase-verificar.mjs --pase=2` (solo lectura). Esperado: todo
   `FALTA` y «Siguiente pegada: …B1…». Si dice otra cosa, **no empezar**.
2. Pegar **B1** (SQL Editor → New query → todo el archivo → Run). Esperado:
   «Success. No rows returned».
3. `00-estado.sql` o `pase-verificar`: B1 aplicado. Repetir con B2 … B8
   (B3 solo si va la fase 2; antes del B7, el diagnóstico de mesas).
4. Merge (P13) y deploy, como en `docs/pase-2.md`.
5. Pegar **B9**. Verificar: todo `APLICADO`.

Si una pegada falla: no queda nada de ese bloque (es una transacción). Leer el
mensaje y **no seguir**. Para volver al principio:
`node scripts/pase-reversa.mjs --pase=2` (abajo).

### Tiempo estimado (a mano)

| Tramo | Pegadas | Estimado |
|---|---|---|
| P0: respaldo visible, `pase-verificar` y diagnóstico de mesas | — | 15 min |
| `CRON_SECRET` en Vercel (Production) | — | 5 min |
| B1–B8 (con la fase 2), cada uno con su verificación | 8 | 20–25 min |
| Merge y deploy | — | 10 min |
| B9 | 1 | 3 min |
| Humo, `/api/salud` y recorrido de roles | — | 30 min |
| **Total** | **9** | **≈ 1 h 25 min** (por pasos: ≈ 2 h 30 min) |

En dev, por script, los 9 bloques tardan **≈ 2 s** en total y los 39
archivos por pasos ≈ 24 s; en producción manda el tiempo de pegar y revisar.
El bloque más pesado (B6) son 104 KB de texto: el SQL Editor lo acepta.

## Rollback

`node scripts/pase-reversa.mjs --pase=2` lee el catálogo de producción (solo
lectura), detecta qué quedó aplicado y da el **orden exacto** de rollbacks
hasta el principio:

- un bloque completo se revierte con el rollback del bloque;
- un bloque a medias (solo pasa si se pegó por pasos) se revierte con los
  rollbacks de sus pasos aplicados; los del Q23, una sentencia a la vez.

El paso de código (Vercel → Instant Rollback) sale solo si el B8 quedó
completo, porque el merge va después. Para cada rollback, dice qué tablas
borra con sus datos: exportarlas antes si ya se usaron. Con `--escribir`
copia los archivos numerados en `backups/reversa-pase2-<hora>/` (fuera de
Git). Sin leer la base: `--fallo=B6` («falló el B6») o `--fallo=Q12` (pase por
pasos), siempre con `--con-fase2` o `--sin-fase2` según se haya pegado el B3
(sin decirlo, el script no arma el plan: revertiría un B3 que no se pegó).

Orden completo (falla el B9, con el merge hecho):

1. Código: Vercel → Instant Rollback.
2. B8 → B7 (borra correos, invitaciones y lotes) → B6 (borra la config de
   grupo y la propia del antro) → B5 (borra `reserva_intentos`) → B4 → B3
   (borra productos, si se aplicó) → B2 (borra mensualidad, reglas de
   comisión y legales) → B1 (borra altas, movimientos de personal,
   `registro_intentos` y aceptaciones legales).

Los cuidados de `docs/pase-2.md`, «Rollback» siguen valiendo; dentro de los
bloques ya van en el orden correcto (el Q10b antes del 66 y el 72; el 12 → 11
→ 10).

## Verificador

`node scripts/pase-verificar.mjs` (solo lectura, producción por defecto;
`--origen=dev` para dev) compara cada objeto del catálogo con las huellas
esperadas de **cada paso** (`scripts/pases/huellas-esperadas.json`):

- tablas, columnas, restricciones, índices, triggers y políticas;
- funciones, con el md5 de su definición (sin retornos de carro: 56 funciones
  del pase 1 se pegaron con CRLF);
- permisos de `anon` y `authenticated`, buckets, event triggers y
  publicaciones.

Para cada bloque y paso dice `APLICADO`, `FALTA` o `A MEDIAS` (algo de los
dos, o una huella que no es ni la de antes ni la de después: otra versión o
un cambio a mano). Avisa si cambió algo de la base que ningún paso toca, y da
la siguiente pegada. Sale con error si hay algo a medias. Con `--detalle`
lista los objetos de cada paso a medias.

Las huellas esperadas se generan en dev con
`node scripts/pases/generar-huellas.mjs`. Corre en una transacción que se
deshace, con los privilegios por defecto de producción, y se niega si la
base de dev revertida no es idéntica al catálogo de producción. **Hay que
regenerarlas si cambia cualquier archivo de los pases.**

## Pruebas en dev (04/12/2026)

```bash
node scripts/dev/ensayo-consolidado.mjs      # pases 2, 3 y 4: consolidado vs por pasos
node scripts/dev/probar-pase-verificar.mjs   # verificador contra esquemas parciales (24/24)
node scripts/dev/ensayo-reversa.mjs          # reversa con 7 puntos de falla
node scripts/pases/consolidar.mjs --comprobar
```

- **Consolidado vs por pasos** (`ensayo-consolidado`), partiendo de dev
  revertido a la base de producción (huellas idénticas a las del catálogo de
  producción; el texto del esquema difiere solo en GRANT a `service_role`):
  - esquema (`extraer-esquema`) y huellas **idénticos** al final del pase 2,
    del 3 y del 4, con permisos de `service_role` incluidos;
  - cada bloque: rollback exacto, reaplicado igual, pegado dos veces
    rechazado sin cambios y rollback fuera de orden rechazado sin cambios.
- **Verificador** (`probar-pase-verificar`, en una transacción que se
  deshace), 9 estados: base, hasta el Q5, B5 a medias, una política borrada a
  mano, una función cambiada a mano, un permiso de la base cambiado, el pase
  2 sin la fase 2, C1 a medias y todo aplicado. También revisa el plan de la
  reversa de dos de ellos.
- **Reversa** (`ensayo-reversa`), con el pase fallando a propósito:
  - en el B2, el B5, el B7 y el B9 (consolidado);
  - en el Q8 (por pasos: el B5 queda a medias);
  - con el Q23 cortado a la mitad (índices sueltos);
  - en el C3 del pase 3.

  En cada caso: detecta el estado, el plan coincide con el de `--fallo`, y
  pegar el plan deja el esquema y las huellas **idénticos** a los de antes del
  pase.

Resultados de la última corrida: `docs/avance-noche8.md`.

## Alternativa: por pasos

`docs/pase-2.md` (54 pegadas) sigue siendo válida y está ensayada. Conviene si:

- se quiere avanzar de a poco, en varias sesiones, con verificación fina;
- las tablas crecieron y el Q23 debe ir con `CONCURRENTLY`.

Se pueden mezclar, en orden: por ejemplo, B1–B7 consolidados y el B8 por
pasos. La guarda del B9 revisa la marca del B8, no cómo se pegó. Lo que **no**
conviene es pegar un bloque cuando ya se pegaron por pasos algunos de sus
archivos: el verificador lo marca `A MEDIAS`, y ahí se sigue por pasos (el
bloque podría fallar a la mitad; no dejaría nada, pero tampoco avanza).
