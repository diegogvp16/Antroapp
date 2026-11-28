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
| 1 | Caja incremental | ✔ | `sql/post-junta-6/10-caja-incremental*.sql`, `lib/caja-incremental.ts`, `docs/caja-incremental.md`, `probar-caja-incremental.mjs` | Build de producción, misma carga: **67.5 → 4.2 MB/h** por teléfono y 72 → 7 consultas/min. Marca = foto de la base (`pg_snapshot`), control por tabla con respaldo a descarga completa, sin revisar con la pantalla oculta. base 43/43, navegador 13/13 (red lenta y cortada), multi 16/16 con y sin bandera, sin-red 41/41, caja 168/168, concurrencia 29/29. Bandera `NEXT_PUBLIC_CAJA_INCREMENTAL` apagada |
| 2 | Stripe: 4 hallazgos en código | ✔ | `sql/post-junta-6/20-mensualidad-hallazgos*.sql`, webhook, checkout, `/dueno/mensualidad`, `/admin/mensualidad`, `/rp/panel` | Recorridos 113/113 (eran 80) + existente 60/60. Bloqueo del RP en la base (trigger), solo con suscripción vencida después de un pago. Eventos firmados localmente: sin Stripe real. SQL aplicado en dev |
| 3 | Hashes con sal (diseño) | ✔ | `sql/post-junta-6/30-hashes-con-sal*.sql`, `lib/domain/huella.ts`, `docs/hashes-con-sal.md`, `probar-hashes-con-sal.mjs` | HMAC-SHA256 sobre el sha256 viejo (las filas viejas se convierten sin el dato original). Next: `HASH_PIMIENTA` (+ `_ANTERIOR` en la ventana). Base: Supabase Vault. 59/59; antiabuso 14/14, ip-cliente 10/10, invitaciones 140/140. Aplicado en dev SIN activar (idéntico a hoy) |
| 4 | Baja de cliente y retención (dev, bandera) | ✔ | `sql/post-junta-6/40-retencion*.sql`, `/admin/retencion`, `/api/admin/baja-cliente`, `/api/cron/retencion`, `docs/retencion.md` | 87/87 (repetido por el coordinador) y pantalla 25/25; lista negra 183/183, boleto 58/58, cuadre sin diferencias. Plazos vacíos = 0 cambios. Pendiente: `mesa_cuentas.cliente_nombre` no se anonimiza (lo impide `caja_sin_borrar`). Va después del 30 |
| 5 | Índices de carga en el pase 3 | ✔ | `docs/pase-3.md` (T12b), `ensayo-pase3-paso-a-paso.mjs`, `probar-indices-carga-equivalencia.mjs` | Ensayo 12/12 con el archivo de producción (CONCURRENTLY). Equivalencia **1848/1848** (22 sesiones × 84 tablas y vistas, fila completa) |
| 6 | Respaldo externo cifrado de la base | ✔ | `scripts/respaldar-base.mjs`, `respaldo-a-sql.mjs`, `respaldo-semanal.ps1`, `scripts/dev/restaurar-respaldo-prueba.mjs`, `docs/recuperacion.md` §7 | Dev: 85 tablas, 16 s, 0.23 MB cifrado; restauración en esquema temporal idéntica; 11/11 alteraciones rechazadas (repetido por el coordinador). Producción solo con `--produccion` (lo corre Diego). Sin probar aún: cargar `auth` en un proyecto nuevo |
| 7 | Aviso de privacidad base (borrador) | ✔ | `docs/legal/aviso-privacidad-borrador.md` | Prod / pase 2 / pase 3 separados; lo de esta noche solo como [pendiente]; 19 decisiones abiertas; anexo de fuentes |
| 8 | Lista de lanzamiento y avance | ✔ | `docs/lanzamiento-checklist.md`, `docs/avance.md`, `docs/pase-4.md` | Piloto: 7 ✔ · 10 ⚠ · 12 ✘ · 6 ❓; cobro: 3 ⚠ · 8 ✘. Producción sigue en 11/66 pasos (17 %) |

## Siguiente paso exacto

**Cola terminada.** Rama `post-junta-6` en GitHub; Vercel solo crea Preview. Siguiente paso: que Diego revise las decisiones del reporte final.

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
- 28/11 — Bloque 7 recibido y revisado (marcado como borrador arriba y abajo, sin correos reales). Contradicciones en `docs/legal/privacidad.md` e `inventario-datos.md` anotadas para el bloque 8. Hallazgo: el índice `reservations_una_por_cliente_dia` **sí existe en producción** (catálogo, solo lectura): CLAUDE.md §5/§7.7 está desactualizado.
- 28/11 — Bloque 6 recibido; el coordinador repitió respaldo y restauración en dev (todo OK; archivos de prueba borrados). Commit `62a61a7`.
- 28/11 — Bloque 2 recibido, revisado (trigger del RP inerte sin filas de suscripción) y en commit.
- 28/11 — C4 después del bloque 2: 112/112, 19/19.
- 28/11 — Bloque 3 recibido y en commit (`7d51aaf`). Se avisó al carril 4: la baja debe buscar los intentos con `hash_huellas()` del 30 (va después del 30).
  - `probar-login` 14/15: la que falla («RP activo ve su reserva») está desactualizada desde el pase 2. `post-junta-2/41-rp-visibilidad.sql` quitó a propósito `reservations_select_rp_own`; el RP lee por `rp_mis_reservas`. No es regresión de esta noche.
- 28/11 — Bloque 4 recibido, `probar-retencion` repetido (87/87) y en commit. El coordinador agregó el cron `/api/cron/retencion` en `vercel.json` (no hace nada sin `RETENCION_ACTIVA`) y el enlace en /admin con la bandera. No hay `.env.example` en el repo: las variables nuevas van en la doc del pase.
- 28/11 — C4 después de los bloques 3 y 4: Resultado: 112/112 pasos OK, 19/19 flujos OK.
- 28/11 — Bloque 1 recibido y en commit (`da50381`). Dev sí tiene `productos` (el carril creía que no). C4 con la caja incremental encendida (servidor 3032) en curso.
- 28/11 — C4 con `NEXT_PUBLIC_CAJA_INCREMENTAL=1` (y fase 2): 112/112, 19/19. La caja con cobros, cuadres, segundo grupo y catálogo funciona igual en modo incremental.
- 28/11 — Fase B, sola en dev:
  - simulación de privilegios de producción con toda la cadena (55 pasos, 343 objetos): 0 abiertos;
  - ensayo del pase 2: 39/39 en 9.0 min, Q10b intacto;
  - ensayo del pase 3 con el T12b: 12/12 en 2.8 min, base idéntica al final del pase 2;
  - ensayo del SQL de la noche 7 (`ensayo-post-junta-6.mjs`): 4/4, y revertirlo deja dev idéntico al final del pase 3;
  - verificación del pase 4 con los valores esperados;
  - equivalencia del T12b: 1848/1848.
  - Para ensayar el pase 3 hubo que reaplicarlo antes: el rollback del 80 no es idempotente si el 80 no está.
- 28/11 — Build de producción, tsc y lint de toda la rama limpios. C4 final (después de los ensayos): 112/112, 19/19.
- 28/11 — Revisión del diff de la noche (62 archivos): sin secretos, sin correos reales, sin backups ni capturas, sin console.log ni TODO. Se quitaron 3 exports sin uso.
