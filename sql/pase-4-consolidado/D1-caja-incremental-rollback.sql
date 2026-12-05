-- ============================================================================
-- AntroApp — Pase 4 consolidado, bloque D1 (1 de 2): caja-incremental — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-4.md):
--   N1    sql/post-junta-6/10-caja-incremental-rollback.sql
-- Bloque que revierte: sql/pase-4-consolidado/D1-caja-incremental.sql
-- Antes de revertir, la guarda revisa que este bloque esté aplicado y que no haya
-- ninguno posterior aplicado (los rollbacks van en orden inverso).
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-4-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=4
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'El bloque D1 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== N1 · sql/post-junta-6/10-caja-incremental-rollback.sql (sha256 723be0820b14) =====
-- ============================================================================
-- Rollback de sql/post-junta-6/10-caja-incremental.sql (caja incremental).
--   node scripts/db/aplicar-dev.mjs sql/post-junta-6/10-caja-incremental-rollback.sql
-- Antes de correrlo en un entorno con la bandera NEXT_PUBLIC_CAJA_INCREMENTAL=1
-- prendida no pasa nada grave: la app detecta que falta la función
-- (PGRST202) y vuelve sola a la revisión de siempre (firma + descarga
-- completa). Deja las cinco tablas como estaban (sin version_tx).
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.caja_cambios_noche(uuid, text);
drop function if exists public.caja_cambios_noche(uuid, bigint);

drop trigger if exists mesa_sesiones_version_tx on public.mesa_sesiones;
drop trigger if exists mesa_cuentas_version_tx on public.mesa_cuentas;
drop trigger if exists caja_consumos_version_tx on public.caja_consumos;
drop trigger if exists caja_pagos_version_tx on public.caja_pagos;
drop trigger if exists caja_cuadres_version_tx on public.caja_cuadres;
drop function if exists public.caja_marcar_version();

alter table public.mesa_sesiones drop column if exists version_tx;
alter table public.mesa_cuentas  drop column if exists version_tx;
alter table public.caja_consumos drop column if exists version_tx;
alter table public.caja_pagos    drop column if exists version_tx;
alter table public.caja_cuadres  drop column if exists version_tx;

-- (commit propio del archivo: lo pone el bloque)

commit;
