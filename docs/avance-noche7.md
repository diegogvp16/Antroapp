# Avance — noche 7 (rama `post-junta-6`)

> Bitácora para reanudar si la sesión se corta. Rama `post-junta-6` creada
> desde `post-junta-4` (`994e850`, la última de trabajo) el 28/11/2026.
> - Nada en producción (solo lectura).
> - Sin merge ni push a `master`.
> - Todo SQL nuevo, en `sql/post-junta-6/`, con su rollback, probado en dev y
>   sin aplicar en producción.

Leyenda: ✔ hecho y verificado · ⚠ hecho con límites (ver nota) · ✘ no se pudo · ⏳ en curso · ☐ sin empezar

| # | Bloque | Estado | Entregable | Nota |
|---|---|---|---|---|
| 1 | Caja incremental | ⏳ | | |
| 2 | Stripe: 4 hallazgos en código | ⏳ | | |
| 3 | Hashes con sal (diseño) | ⏳ | | |
| 4 | Baja de cliente y retención (dev, bandera) | ⏳ | | |
| 5 | Índices de carga en el pase 3 | ⏳ | | |
| 6 | Respaldo externo cifrado de la base | ⏳ | | |
| 7 | Aviso de privacidad base (borrador) | ⏳ | | |
| 8 | Lista de lanzamiento y avance | ☐ | | |

## Siguiente paso exacto

Bloques 1, 2, 3, 4, 6 y 7 en paralelo, cada carril sin commit. El
coordinador revisa e integra con commits por ruta. El 5 y los ensayos van
al final y solos, porque revierten y reaplican el pase 3 en dev.

## Verificación por bloque

Typecheck, lint, build y la suite C4 (`scripts/dev/e2e/correr.mjs`) contra
dev, sin regresiones.

## Bitácora

- 28/11 — Rama creada. Línea base de C4 en curso (servidor en 3031 con `NEXT_PUBLIC_FASE2=1`).
- 28/11 — C4 línea base: **112/112 pasos, 19/19 flujos** (sin restos).
- 28/11 — Carriles 1, 2, 3, 4, 6 y 7 lanzados en paralelo.
- 28/11 — Bloque 5, preparación:
  - paso T12b en `ensayo-pase3-paso-a-paso.mjs`, que ensaya el archivo de producción con CONCURRENTLY;
  - `simular-privilegios-prod.mjs` incluye el T12b;
  - prueba nueva de equivalencia `probar-indices-carga-equivalencia.mjs`: todos los perfiles de dev × todas las tablas y vistas.
  - Se corren al final, solos.
