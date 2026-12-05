-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B8 (8 de 9): cierre-exportes-salud-indices-caja — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-2.md):
--   Q24   sql/post-junta-2/71-caja-politicas-rapidas-rollback.sql
--   Q23   sql/post-junta-2/70-indices-rollback.sql
--   Q22   sql/post-junta-2/40-boleto-estado-rollback.sql
--   Q21   sql/post-junta-2/32-salud-rollback.sql
--   Q20   sql/post-junta-2/31-exportes-rollback.sql
--   Q19   sql/post-junta-2/30-cierre-noche-rollback.sql
-- Bloque que revierte: sql/pase-2-consolidado/B8-cierre-exportes-salud-indices-caja.sql
-- Antes de revertir, la guarda revisa que este bloque esté aplicado y que no haya
-- ninguno posterior aplicado (los rollbacks van en orden inverso).
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-2-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=2
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_clubs_visibles')), false) then raise exception 'El bloque B8 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((not exists (select 1 from pg_catalog.pg_policies where schemaname = 'public' and tablename = 'reservations' and policyname = 'reservations_select_rp_own')), false) then raise exception 'Primero se revierte el bloque B9 (Pase 2). No cambió nada.'; end if;
  if coalesce((to_regclass('public.club_funciones') is not null), false) then raise exception 'Primero se revierte el bloque C1 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.fraude_reglas') is not null), false) then raise exception 'Primero se revierte el bloque C2 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'reporte_pdf_noche')), false) then raise exception 'Primero se revierte el bloque C3 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.caja_propinas') is not null), false) then raise exception 'Primero se revierte el bloque C4 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'Primero se revierte el bloque C5 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Primero se revierte el bloque D1 (Pase 4). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== Q24 · sql/post-junta-2/71-caja-politicas-rapidas-rollback.sql (sha256 82c63a044dc0) =====
-- Rollback de sql/post-junta-2/71-caja-politicas-rapidas.sql: políticas de caja
-- con caja_puede_ver(club_id) por fila y caja_firma_noche con los permisos de
-- quien llama (las versiones de sql/2026-11-20-caja-por-mesa.sql,
-- sql/2026-11-21-caja-idempotencia.sql y de la fase 2).
-- (begin propio del archivo: lo pone el bloque)

do $$
declare
  t text;
begin
  foreach t in array array['caja_consumos', 'caja_cuadres', 'caja_eventos', 'caja_noches', 'caja_pagos', 'caja_permisos', 'mesa_cuentas', 'mesa_sesiones'] loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select public.caja_puede_ver(club_id)))', t || '_select', t);
    execute format('drop policy if exists %I on public.%I', t || '_restrictiva_select', t);
    execute format('create policy %I on public.%I as restrictive for select to public using ((select public.caja_puede_ver(club_id)))', t || '_restrictiva_select', t);
  end loop;
  if to_regclass('public.productos') is not null then
    execute 'drop policy if exists productos_select on public.productos';
    execute 'create policy productos_select on public.productos for select to authenticated using ((select public.caja_puede_ver(club_id)))';
  end if;
end $$;

create or replace function public.caja_firma_noche(p_club_id uuid)
returns text
language sql
stable
security invoker
set search_path = ''
as $$
  with f as (
    select public.club_fecha_operacion(p_club_id) as fecha
  ), n as (
    select id, estado from public.caja_noches
    where club_id = p_club_id and fecha_operacion = (select fecha from f)
  )
  select md5(concat_ws('|',
    (select fecha::text from f),
    (select id::text || estado from n),
    (select count(*) || ':' || count(*) filter (where anulado) || ':' || coalesce(max(registrado_en)::text, '') || ':' || coalesce(max(anulado_en)::text, '')
       from public.caja_consumos where noche_id = (select id from n)),
    (select count(*) || ':' || count(*) filter (where anulado) || ':' || coalesce(max(registrado_en)::text, '') || ':' || coalesce(max(anulado_en)::text, '')
       from public.caja_pagos where noche_id = (select id from n)),
    (select coalesce(string_agg(id::text || estado, ',' order by id), '')
       from public.mesa_sesiones where noche_id = (select id from n)),
    (select count(*) || ':' || coalesce(max(c.creada_en)::text, '')
       from public.mesa_cuentas c join public.mesa_sesiones s on s.id = c.sesion_id where s.noche_id = (select id from n)),
    (select count(*)::text from public.caja_cuadres where noche_id = (select id from n)),
    (select count(*) || ':' || coalesce(max(entrada_en)::text, '')
       from public.reservations
       where club_id = p_club_id and fecha = (select fecha from f) and (status = 'usada' or puerta_estado = 'entro')),
    (select count(*)::text from public.club_tables where club_id = p_club_id)
  ));
$$;

drop function if exists public.caja_clubs_visibles();

-- (commit propio del archivo: lo pone el bloque)

-- ===== Q23 · sql/post-junta-2/70-indices-rollback.sql (sha256 3c18a2ab665f) =====
-- Rollback de sql/post-junta-2/70-indices.sql (dev).
drop index if exists public.reservations_club_fecha;
drop index if exists public.reservations_rp_fecha;
drop index if exists public.reservations_cliente_creada;
drop index if exists public.commissions_rp_tipo;
drop index if exists public.caja_cuadres_noche;
drop index if exists public.caja_eventos_club_hecho;
drop index if exists public.profiles_club_role;
drop index if exists public.rp_attendance_club_fecha;
drop index if exists public.rp_schedule_club_fecha;
drop index if exists public.rp_pagos_dia_club_fecha;
drop index if exists public.rp_pagos_dia_rp_fecha;
drop index if exists public.club_tables_club;
drop index if exists public.club_photos_club_orden;
drop index if exists public.clubs_dueno;
drop index if exists public.grupo_miembros_profile;
drop index if exists public.consumption_entries_reservation;

-- ===== Q22 · sql/post-junta-2/40-boleto-estado-rollback.sql (sha256 c270b4a875b0) =====
-- ============================================================================
-- AntroApp — ROLLBACK de sql/post-junta-2/40-boleto-estado.sql
-- Restaura obtener_reserva_por_qr EXACTAMENTE como está hoy en producción y
-- en dev (sql/esquema/esquema-prod.sql, extraído del catálogo): mismas seis
-- columnas, mismo cuerpo, search_path 'public', 'pg_temp' y los mismos
-- GRANT (anon, authenticated y service_role; nada a PUBLIC).
-- El código nuevo de /r/<codigo> sigue funcionando con esta versión: sin
-- estado_boleto cae al cálculo de respaldo (status y fecha).
-- ============================================================================

drop function if exists public.obtener_reserva_por_qr(text);

CREATE OR REPLACE FUNCTION public.obtener_reserva_por_qr(p_qr text)
 RETURNS TABLE(cliente_nombre text, fecha date, personas integer, status text, qr_code text, club_nombre text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select r.cliente_nombre,
         r.fecha,
         r.personas,
         r.status,
         r.qr_code,
         c.nombre as club_nombre
  from public.reservations r
  left join public.clubs c on c.id = r.club_id
  where r.qr_code = p_qr
  limit 1;
$function$;

revoke all on function public.obtener_reserva_por_qr(p_qr text) from public, anon, authenticated, service_role;
grant execute on function public.obtener_reserva_por_qr(p_qr text) to anon;
grant execute on function public.obtener_reserva_por_qr(p_qr text) to authenticated;
grant execute on function public.obtener_reserva_por_qr(p_qr text) to service_role;

-- ===== Q21 · sql/post-junta-2/32-salud-rollback.sql (sha256 a045f36e83b1) =====
-- Rollback de sql/post-junta-2/32-salud.sql (B8, panel de salud del admin).
-- Solo quita lo que agregó el 32: no toca datos.
drop function if exists public.admin_salud_reglas();
drop function if exists public.admin_salud();
drop index if exists public.registro_intentos_creado;
drop index if exists public.login_intentos_creado;

-- ===== Q20 · sql/post-junta-2/31-exportes-rollback.sql (sha256 bd0ece131589) =====
-- Rollback de sql/post-junta-2/31-exportes.sql (exportables CSV, B4).
-- Solo quita las funciones de lectura; no hay datos que perder.
-- La pantalla de exportación dice "todavía no está disponible" sin ellas.
drop function if exists public.reporte_comisiones(uuid, date, date, text, integer);
drop function if exists public.reporte_consumos(uuid, date, date, text, integer);
drop function if exists public.reporte_reservas(uuid, date, date, text, integer);
drop function if exists public.reporte_exportes_info(uuid);
drop function if exists public.reporte_telefono(text, text);
drop function if exists public.reporte_exportes_autorizar(uuid, date, date, text);
drop function if exists public.reporte_nivel_exportes(uuid);

-- ===== Q19 · sql/post-junta-2/30-cierre-noche-rollback.sql (sha256 643e511ef14a) =====
-- Rollback de sql/post-junta-2/30-cierre-noche.sql.
-- La función solo lee: quitarla no borra ni cambia datos. La pantalla
-- /grupo/noche responde "El cierre de la noche todavía no está disponible".
drop function if exists public.reporte_cierre_noche(uuid, date);

commit;
