# Pases 3 y 4 consolidados

> **NO EJECUTADOS.** Escrito el 04/12/2026 (noche 8). Igual que
> `docs/pase-2-consolidado.md` (bloques, guardas, verificador, reversa y
> pruebas): aquí solo lo propio de cada pase. Lo que no cambia sigue en
> `docs/pase-3.md` y `docs/pase-4.md`: diagnósticos, merge, banderas y lo
> que Diego hace a mano. Las versiones por pasos siguen siendo válidas.

En los dos pases todo el SQL va **antes** del merge, así que el código se
revierte primero (`pase-reversa` lo pone solo si el último bloque quedó
completo).

## Pase 3: 5 pegadas en vez de 13 (`sql/pase-3-consolidado/`)

| Bloque | Pasos de `docs/pase-3.md` | Qué trae | Notas |
|---|---|---|---|
| C1 | T1, T2 (`post-junta-3/00`, `01`) | Funciones por antro, largos de texto | **Antes**: `node scripts/db/conteos-prod.mjs` (consulta `largos_texto`), las cuatro cifras en 0 |
| C2 | T4–T6 (`10`, `20`, `30`) | POS, escáner, antifraude | El más grande de los tres pases (127 KB) |
| C3 | T7–T10 (`40`, `50`, `60`, `70`) | Lista negra, contacto, WhatsApp, PDF de la noche | |
| C4 | T11, T12 (`80`, `81`) | Inventario y propinas | **Opcional (fase 2)**: requiere el B3 del pase 2 |
| C5 | T12b (`post-junta-4/10-indices-carga`) | Políticas de una evaluación por consulta e índice de `commissions` | Sin `CONCURRENTLY` (tablas chicas). Fuera de horario |
| — | Merge (T13) | Igual que en `docs/pase-3.md` | |

El 02 de `post-junta-3` va con el pase 2 (Q10b, dentro del B5). La guarda del
C1 exige el B9 del pase 2.

| Tramo | Pegadas | Estimado |
|---|---|---|
| Diagnóstico (conteos), respaldo visible y `pase-verificar --pase=3` | — | 10 min |
| C1–C5, cada uno con su verificación | 5 (4 sin la fase 2) | 12–15 min |
| T13: merge y deploy | — | 10 min |
| T14: humo, `/api/salud` y recorrido | — | 30 min |
| **Total** | | **≈ 1 h 05 min** (por pasos: ≈ 1 h 20 min) |

Rollback completo: código, C5, C4 (borra propinas), C3 (borra lista negra,
contactos, plantillas de WhatsApp), C2 (borra POS y antifraude), C1 (borra
funciones por antro). `node scripts/pase-reversa.mjs --pase=3` da el orden
según lo que haya quedado.

## Pase 4: 2 pegadas en vez de 4 (`sql/pase-4-consolidado/`)

| Bloque | Pasos de `docs/pase-4.md` | Qué trae | Notas |
|---|---|---|---|
| D1 | N1 (`post-junta-6/10`) | Caja incremental | Fuera de la noche (triggers en las tablas de caja) |
| D2 | N2–N4 (`20`, `30`, `40`) | Mensualidad, hashes con sal, retención | El N4 exige el N3: van juntos y en orden |
| — | Merge (N5) | Igual que en `docs/pase-4.md` | |

La guarda del D1 exige el C5 del pase 3.

| Tramo | Pegadas | Estimado |
|---|---|---|
| Respaldo visible y `pase-verificar --pase=4` | — | 5 min |
| D1, D2 | 2 | 6 min |
| N5: merge y deploy | — | 10 min |
| N6: humo, `/api/salud` y recorrido | — | 30 min |
| **Total** | | **≈ 50 min** |

Rollback: código, D2, D1. El D2 borra `hash_pimientas`, `cliente_bajas`,
`retencion_ejecuciones` y `retencion_plazos`. Con las banderas apagadas y
sin pimienta activada nacen y siguen vacías. Si ya se activó la pimienta o
hubo bajas de clientes, **no revertir sin decidirlo antes**: las huellas con
sal dependen de esa pimienta.

## Pruebas en dev (04/12/2026)

`node scripts/dev/ensayo-consolidado.mjs` ensaya los tres pases seguidos,
partiendo de la base de producción. En cada pase, el esquema y las huellas
consolidados salen **idénticos** a los de la versión por pasos. Cada bloque
pasa por rollback exacto, reaplicado igual y guardas. Con `--sin-fase2`
ensaya sin el B3 ni el C4. Resultados: `docs/avance-noche8.md`.
