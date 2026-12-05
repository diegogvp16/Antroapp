-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C1 (1 de 5): banderas-largos-texto — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-3.md):
--   T2    sql/post-junta-3/01-largos-texto-rollback.sql
--   T1    sql/post-junta-3/00-funciones-club-rollback.sql
-- Bloque que revierte: sql/pase-3-consolidado/C1-banderas-largos-texto.sql
-- Antes de revertir, la guarda revisa que este bloque esté aplicado y que no haya
-- ninguno posterior aplicado (los rollbacks van en orden inverso).
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-3-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=3
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((to_regclass('public.club_funciones') is not null), false) then raise exception 'El bloque C1 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((to_regclass('public.fraude_reglas') is not null), false) then raise exception 'Primero se revierte el bloque C2 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'reporte_pdf_noche')), false) then raise exception 'Primero se revierte el bloque C3 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.caja_propinas') is not null), false) then raise exception 'Primero se revierte el bloque C4 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'Primero se revierte el bloque C5 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Primero se revierte el bloque D1 (Pase 4). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== T2 · sql/post-junta-3/01-largos-texto-rollback.sql (sha256 5b3adf7f273f) =====
-- Rollback de sql/post-junta-3/01-largos-texto.sql: quita los límites de largo.
-- (begin propio del archivo: lo pone el bloque)
alter table public.reservations drop constraint if exists reservations_cliente_telefono_largo;
alter table public.reservations drop constraint if exists reservations_cliente_nombre_largo;
alter table public.profiles drop constraint if exists profiles_telefono_largo;
alter table public.profiles drop constraint if exists profiles_nombre_largo;
-- (commit propio del archivo: lo pone el bloque)

-- ===== T1 · sql/post-junta-3/00-funciones-club-rollback.sql (sha256 dad9809b8951) =====
-- Rollback de sql/post-junta-3/00-funciones-club.sql. Va AL FINAL de los
-- rollbacks de post-junta-3 (los demás SQL de esa carpeta usan funcion_activa).
-- Borra las banderas y su bitácora.
-- (begin propio del archivo: lo pone el bloque)
drop function if exists public.grupo_funcion_cambiar(uuid, text, boolean);
drop function if exists public.funcion_cambiar(uuid, text, boolean);
drop function if exists public.funciones_estado();
drop function if exists public.mis_funciones(uuid);
drop function if exists public.funcion_activa(uuid, text);
drop table if exists public.funciones_cambios;
drop table if exists public.grupo_funciones;
drop table if exists public.club_funciones;
-- (commit propio del archivo: lo pone el bloque)

commit;
