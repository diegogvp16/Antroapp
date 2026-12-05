-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C5 (5 de 5): indices-de-carga — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-3.md):
--   T12b  sql/post-junta-4/10-indices-carga-rollback.sql
-- Bloque que revierte: sql/pase-3-consolidado/C5-indices-de-carga.sql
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
  if not coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'El bloque C5 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Primero se revierte el bloque D1 (Pase 4). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== T12b · sql/post-junta-4/10-indices-carga-rollback.sql (sha256 316ea089e825) =====
-- ============================================================================
-- AntroApp — ROLLBACK de sql/post-junta-4/10-indices-carga.sql (versión DEV)
-- Deja las seis políticas exactamente como estaban (texto de pg_policies,
-- idéntico en dev y en producción el 2026-11-28) y borra el índice.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

alter policy reservations_select_admin on public.reservations
  using ((current_role_name() = 'admin'::text));

alter policy reservations_select_club_staff on public.reservations
  using (((current_role_name() = any (array['staff'::text, 'gerente'::text, 'dueno'::text])) and (club_id = current_club_id())));

alter policy reservations_select_cliente_own on public.reservations
  using ((cliente_id = auth.uid()));

alter policy commissions_select_club_staff on public.commissions
  using ((exists ( select 1
     from reservations r
    where ((r.id = commissions.reservation_id) and (((current_role_name() = any (array['staff'::text, 'gerente'::text, 'dueno'::text])) and (r.club_id = current_club_id())) or (current_role_name() = 'admin'::text))))));

alter policy commissions_select_rp_own on public.commissions
  using ((rp_id = auth.uid()));

alter policy consumption_entries_select_club_staff on public.consumption_entries
  using ((exists ( select 1
     from reservations r
    where ((r.id = consumption_entries.reservation_id) and (((current_role_name() = any (array['staff'::text, 'gerente'::text, 'dueno'::text])) and (r.club_id = current_club_id())) or (current_role_name() = 'admin'::text))))));

drop index if exists public.commissions_created_at;

-- (commit propio del archivo: lo pone el bloque)

commit;
