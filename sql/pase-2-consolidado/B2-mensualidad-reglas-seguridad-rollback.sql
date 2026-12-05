-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B2 (2 de 9): mensualidad-reglas-seguridad — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-2.md):
--   P10   sql/post-junta/11-alertas-rollback.sql
--   P9    sql/post-junta/10-autorizacion-sin-nulos-rollback.sql
--   P8    sql/post-junta/08-revision-seguridad-rollback.sql
--   P7    sql/post-junta/07-config-rp-rollback.sql
--   P6    sql/post-junta/06-mensualidad-rollback.sql
-- Bloque que revierte: sql/pase-2-consolidado/B2-mensualidad-reglas-seguridad.sql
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
  if not coalesce((to_regclass('public.alertas_enviadas') is not null), false) then raise exception 'El bloque B2 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'producto_importar')), false) then raise exception 'Primero se revierte el bloque B3 (Pase 2). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'rp_es_del_club')), false) then raise exception 'Primero se revierte el bloque B4 (Pase 2). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'ip_cliente')), false) then raise exception 'Primero se revierte el bloque B5 (Pase 2). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = '_config_normalizar')), false) then raise exception 'Primero se revierte el bloque B6 (Pase 2). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'invitacion_revisar_cupo')), false) then raise exception 'Primero se revierte el bloque B7 (Pase 2). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_clubs_visibles')), false) then raise exception 'Primero se revierte el bloque B8 (Pase 2). No cambió nada.'; end if;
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

-- ===== P10 · sql/post-junta/11-alertas-rollback.sql (sha256 b8f1bdbb2d00) =====
-- Rollback de sql/post-junta/11-alertas.sql.
drop table if exists public.alertas_enviadas;

-- ===== P9 · sql/post-junta/10-autorizacion-sin-nulos-rollback.sql (sha256 44aba46c1eea) =====
-- Rollback de sql/post-junta/10-autorizacion-sin-nulos.sql.
--
-- Corregido el 25/11/2026 (noche 3): la versión anterior regresaba los
-- cuerpos de ANTES del 10a, con el hueco ALTO de autorización en NULL. Pero
-- el 10a ya está en producción desde el pase 1, así que en producción ese
-- rollback habría reabierto el hueco. Ahora las 6 funciones que comparte con
-- el 10a vuelven EXACTAMENTE a como están hoy en producción (copiadas de su
-- catálogo con pg_get_functiondef, solo lectura), y personal_historial
-- (post-junta 02, no existe en producción) vuelve a la versión del 02.
-- create or replace conserva los permisos de cada función.
-- (begin propio del archivo: lo pone el bloque)

CREATE OR REPLACE FUNCTION public.caja_tiene_permiso(p_club_id uuid, p_permiso text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
  v_permitido boolean;
begin
  if auth.uid() is null then
    return false;
  end if;
  if v_rol = 'admin' then
    return true;
  end if;
  if public.club_es_dueno(p_club_id) then
    return true;
  end if;
  -- El dueño de grupo LEE todos sus antros (caja_puede_ver) pero no opera la
  -- caja (decisión 13). Si se decide que sí, basta con:
  --   if public.club_es_dueno_grupo(p_club_id) then return true; end if;
  if v_rol is null or v_rol not in ('staff', 'gerente') or public.current_club_id() is distinct from p_club_id then
    return false;
  end if;
  if exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false) then
    return false;
  end if;

  -- 1) Casilla de la persona.
  select cp.permitido into v_permitido
  from public.caja_permisos cp
  where cp.club_id = p_club_id and cp.permiso = p_permiso and cp.profile_id = auth.uid();
  if found then
    return v_permitido;
  end if;

  -- 2) Casilla del rol.
  select cp.permitido into v_permitido
  from public.caja_permisos cp
  where cp.club_id = p_club_id and cp.permiso = p_permiso and cp.rol = v_rol;
  if found then
    return v_permitido;
  end if;

  -- 3) Valores por defecto.
  if v_rol = 'gerente' then
    return true;
  end if;
  return p_permiso in ('puerta', 'abrir_mesa', 'registrar_consumo', 'cobrar', 'cerrar_mesa');
end;
$function$
;

CREATE OR REPLACE FUNCTION public.caja_configurar_permiso(p_club_id uuid, p_permiso text, p_rol text, p_profile_id uuid, p_permitido boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not coalesce(public.current_role_name() = 'admin' or public.club_es_dueno(p_club_id), false) then
    raise exception 'Solo el dueño o el admin configuran permisos de caja';
  end if;
  if (p_rol is null) = (p_profile_id is null) then
    raise exception 'Indica un rol o una persona, no los dos';
  end if;
  if p_profile_id is not null and not exists (
       select 1 from public.profiles
       where id = p_profile_id and club_id = p_club_id and role in ('staff', 'gerente')) then
    raise exception 'La persona no es staff ni gerente de este antro';
  end if;

  if p_rol is not null then
    insert into public.caja_permisos (club_id, permiso, rol, permitido, actualizado_por)
    values (p_club_id, p_permiso, p_rol, p_permitido, auth.uid())
    on conflict (club_id, permiso, rol) where rol is not null
    do update set permitido = excluded.permitido, actualizado_por = auth.uid(), actualizado_en = now();
  else
    insert into public.caja_permisos (club_id, permiso, profile_id, permitido, actualizado_por)
    values (p_club_id, p_permiso, p_profile_id, p_permitido, auth.uid())
    on conflict (club_id, permiso, profile_id) where profile_id is not null
    do update set permitido = excluded.permitido, actualizado_por = auth.uid(), actualizado_en = now();
  end if;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.grupo_rendimiento_rp(p_club_id uuid, p_desde date, p_hasta date)
 RETURNS TABLE(rp_id uuid, rp_nombre text, rp_activo boolean, reservas integer, por_venir integer, entraron integer, consumieron integer, consumo_centavos bigint, ticket_centavos bigint, comisiones_centavos bigint, noches_cerradas_reservas integer, noches_cerradas_consumieron integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
  v_hoy date;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión';
  end if;
  if not coalesce(v_rol = 'admin'
          or public.club_es_dueno(p_club_id)
          or public.club_es_dueno_grupo(p_club_id)
          or (v_rol = 'gerente' and p_club_id = public.current_club_id()
              and exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo)), false) then
    raise exception 'No tienes acceso a este antro';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 93 then
    raise exception 'Rango de fechas inválido (máximo 93 días)';
  end if;
  v_hoy := public.club_fecha_operacion(p_club_id);

  return query
  with res as (
    select r.rp_id, count(*)::int as n,
           count(*) filter (where r.fecha > v_hoy)::int as por_venir,
           count(*) filter (where coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end)
                                  is not distinct from 'entro')::int as entraron,
           count(*) filter (where exists (
             select 1 from public.mesa_cuentas mc join public.caja_consumos k on k.cuenta_id = mc.id
             where mc.reservation_id = r.id and not k.anulado))::int as consumieron,
           count(*) filter (where (r.fecha < v_hoy or exists (select 1 from public.caja_noches nc where nc.club_id = r.club_id and nc.fecha_operacion = r.fecha and nc.estado = 'cerrada')))::int as cerradas,
           count(*) filter (where (r.fecha < v_hoy or exists (select 1 from public.caja_noches nc where nc.club_id = r.club_id and nc.fecha_operacion = r.fecha and nc.estado = 'cerrada')) and exists (
             select 1 from public.mesa_cuentas mc join public.caja_consumos k on k.cuenta_id = mc.id
             where mc.reservation_id = r.id and not k.anulado))::int as consumieron_cerradas
    from public.reservations r
    where r.club_id = p_club_id and r.source = 'rp' and r.rp_id is not null
      and r.fecha between p_desde and p_hasta
    group by r.rp_id
  ),
  con as (
    -- Consumo de las cuentas que vienen de reservas del RP en el rango.
    select r.rp_id, sum(k.monto_centavos)::bigint as cent
    from public.reservations r
    join public.mesa_cuentas mc on mc.reservation_id = r.id
    join public.caja_consumos k on k.cuenta_id = mc.id and not k.anulado
    where r.club_id = p_club_id and r.source = 'rp' and r.rp_id is not null
      and r.fecha between p_desde and p_hasta
    group by r.rp_id
  ),
  com as (
    select x.rp_id, sum(x.cent)::bigint as cent from (
      select c.rp_id, round(c.monto * 100)::bigint as cent
      from public.commissions c join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.status <> 'anulada' and r.club_id = p_club_id
        and r.fecha between p_desde and p_hasta
      union all
      select d.rp_id, round(d.monto * 100)::bigint
      from public.rp_pagos_dia d
      where d.status <> 'anulada' and d.club_id = p_club_id and d.fecha between p_desde and p_hasta
    ) x group by x.rp_id
  ),
  rps as (
    select p.id from public.profiles p where p.role = 'rp' and p.club_id = p_club_id
    union select res.rp_id from res
    union select com.rp_id from com
  )
  select rps.id, p.nombre, coalesce(p.activo, true),
         coalesce(res.n, 0), coalesce(res.por_venir, 0), coalesce(res.entraron, 0), coalesce(res.consumieron, 0),
         coalesce(con.cent, 0),
         case when coalesce(res.consumieron, 0) > 0 then round(coalesce(con.cent, 0)::numeric / res.consumieron)::bigint else 0 end,
         coalesce(com.cent, 0),
         coalesce(res.cerradas, 0), coalesce(res.consumieron_cerradas, 0)
  from rps
  left join public.profiles p on p.id = rps.id
  left join res on res.rp_id = rps.id
  left join con on con.rp_id = rps.id
  left join com on com.rp_id = rps.id
  where rps.id is not null
  order by coalesce(con.cent, 0) desc, p.nombre;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.es_gerente_o_dueno(p_club_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
begin
  if auth.uid() is null then
    return false;
  end if;
  if v_rol = 'admin' or public.club_es_dueno(p_club_id) then
    return true;
  end if;
  return coalesce(v_rol = 'gerente'
     and public.current_club_id() = p_club_id
     and not exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false), false);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.caja_puede_ver(p_club_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
begin
  if v_rol = 'admin' then
    return true;
  end if;
  if public.club_es_dueno(p_club_id) or public.club_es_dueno_grupo(p_club_id) then
    return true;
  end if;
  return coalesce(v_rol in ('staff', 'gerente') and public.current_club_id() = p_club_id
    and not exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false), false);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.puede_ver_club(p_club_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
begin
  if exists (select 1 from public.clubs c
             where c.id = p_club_id and c.estado_verificacion = 'verificado' and c.suscripcion_activa) then
    return true;
  end if;
  if v_rol = 'admin' then
    return true;
  end if;
  if public.club_es_dueno(p_club_id) or public.club_es_dueno_grupo(p_club_id) then
    return true;
  end if;
  return coalesce(v_rol in ('staff', 'gerente', 'rp') and public.current_club_id() = p_club_id, false);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.personal_historial(p_club_id uuid, p_limite integer DEFAULT 50)
 RETURNS TABLE(id uuid, hecho_en timestamp with time zone, accion text, motivo text, persona text, persona_rol text, hecho_por text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (
    public.current_role_name() = 'admin'
    or public.club_es_dueno(p_club_id)
    or (public.current_role_name() = 'gerente' and public.current_club_id() = p_club_id)
  ) then
    raise exception 'No tienes permiso para ver este historial.' using errcode = 'P0001';
  end if;
  return query
    select m.id, m.hecho_en, m.accion, m.motivo, p.nombre, p.role, h.nombre
    from public.personal_movimientos m
    join public.profiles p on p.id = m.profile_id
    join public.profiles h on h.id = m.hecho_por
    where m.club_id = p_club_id
    order by m.hecho_en desc
    limit greatest(1, least(coalesce(p_limite, 50), 200));
end;
$function$
;

-- (commit propio del archivo: lo pone el bloque)

-- ===== P8 · sql/post-junta/08-revision-seguridad-rollback.sql (sha256 8929dc56eeab) =====
-- Rollback de sql/post-junta/08-revision-seguridad.sql (regresa a como quedó
-- con 02, 05 y 06). Las aceptaciones y suscripciones guardadas se conservan.
drop function if exists public.mensualidad_vencimientos();
drop function if exists public.mensualidad_aplicar_suscripcion(uuid, text, text, text, timestamptz, timestamptz, boolean, text);
drop function if exists public.mensualidad_rango_status(text);
drop function if exists public.siguiente_corte(timestamptz, text);
alter table public.stripe_eventos drop column if exists procesando_desde;

drop policy if exists aceptaciones_insert_propia on public.aceptaciones_legales;
create policy aceptaciones_insert_propia on public.aceptaciones_legales for insert to authenticated
  with check (profile_id = (select auth.uid()));
drop table if exists public.versiones_legales;

create or replace function public.current_role_name()
returns text
language sql
stable
security definer
set search_path = 'public'
as $$
  select role from profiles where id = auth.uid() and activo is not false;
$$;

create or replace function public.club_es_dueno(p_club_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
     and exists (select 1 from public.clubs c where c.id = p_club_id and c.dueno_id = auth.uid());
$$;

create or replace function public.club_es_dueno_grupo(p_club_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
     and exists (
       select 1
       from public.grupo_miembros m
       join public.grupo_clubs gc on gc.grupo_id = m.grupo_id
       where m.profile_id = auth.uid()
         and m.rol_grupo = 'dueno_grupo'
         and gc.club_id = p_club_id);
$$;

-- ===== P7 · sql/post-junta/07-config-rp-rollback.sql (sha256 aa67b790ee44) =====
-- Rollback de sql/post-junta/07-config-rp.sql.
-- 1. Regresa caja_liquidar_cuenta, rp_progreso_cuota y rp_nivel_visibilidad a
--    su versión del pase 1 (copiadas del catálogo de dev antes de aplicar 07).
-- 2. Quita la columna commissions.regla_id y las tablas nuevas. Las
--    comisiones ya calculadas con una regla nueva conservan su monto.
-- ANTES, si ya se usó: exportar reglas_comision y config_rp_cambios.
CREATE OR REPLACE FUNCTION public.caja_liquidar_cuenta(p_cuenta_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cuenta public.mesa_cuentas%rowtype;
  v_res public.reservations%rowtype;
  v_club public.clubs%rowtype;
  v_fecha date;
  v_lunes date;
  v_base bigint;
  v_tipo text;
  v_monto numeric;
  v_desbloqueo int;
  v_conteo int;
  v_centavos bigint;
begin
  select * into v_cuenta from public.mesa_cuentas where id = p_cuenta_id for update;
  if not found or v_cuenta.liquidada_en is not null then
    return;
  end if;

  select coalesce(sum(monto_centavos), 0) into v_base
  from public.caja_consumos where cuenta_id = v_cuenta.id and not anulado;

  if v_base > 0 and v_cuenta.reservation_id is not null then
    select * into v_res from public.reservations where id = v_cuenta.reservation_id;
    select * into v_club from public.clubs where id = v_cuenta.club_id;
    -- La semana sale de la fecha operativa de la noche, que ya se calculó en
    -- la zona del antro: no hace falta volver a convertir zonas aquí.
    select n.fecha_operacion into v_fecha
    from public.mesa_sesiones s join public.caja_noches n on n.id = s.noche_id
    where s.id = v_cuenta.sesion_id;
    v_lunes := v_fecha - (extract(isodow from v_fecha)::int - 1);

    if v_res.source = 'rp' and v_cuenta.rp_id is not null and v_club.pago_rp_modo = 'reserva' then
      select o.comision_tipo, o.comision_monto, o.comision_desbloqueo_reservas
        into v_tipo, v_monto, v_desbloqueo
      from public.rp_comision_overrides o
      where o.club_id = v_club.id and o.rp_id = v_cuenta.rp_id;
      if not found then
        v_tipo := v_club.comision_tipo;
        v_monto := v_club.comision_monto;
        v_desbloqueo := v_club.comision_desbloqueo_reservas;
      end if;

      -- Un candado por RP y semana: dos cuadres simultáneos del mismo RP no
      -- leen el mismo conteo. Las comisiones anuladas no cuentan.
      perform pg_advisory_xact_lock(hashtextextended(v_cuenta.rp_id::text || '|' || v_lunes::text, 0));
      select count(*) into v_conteo
      from public.commissions c
      join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.rp_id = v_cuenta.rp_id and r.club_id = v_club.id
        and c.status <> 'anulada'
        and r.fecha between v_lunes and v_lunes + 6;

      -- Misma fórmula de desbloqueo que la función actual (ver decisión 6).
      v_centavos := case
        when (v_conteo + 1) < coalesce(v_desbloqueo, 0) then 0
        when v_tipo = 'fijo' then round(coalesce(v_monto, 0) * 100)
        else round(v_base * coalesce(v_monto, 0) / 100)
      end;

      insert into public.commissions (reservation_id, rp_id, tipo, monto, status)
      values (v_res.id, v_cuenta.rp_id, 'rp', round(v_centavos / 100.0, 2), 'pendiente')
      on conflict (reservation_id) do nothing;
    end if;
    -- No hay bono de plataforma por reserva orgánica: las columnas
    -- clubs.bono_organica_* se conservan pero no se usan.

    -- Compatibilidad: el consumo total queda también en la reserva.
    update public.reservations set consumo_monto = round(v_base / 100.0, 2) where id = v_res.id;
  end if;

  update public.mesa_cuentas set liquidada_en = now() where id = v_cuenta.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.rp_progreso_cuota()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rp     uuid := auth.uid();
  v_club   uuid := public.current_club_id();
  v_modo   text;
  v_tipo   text;
  v_monto  numeric;
  v_n      int;
  v_lunes  date;
  v_llevas int;
  v_hoy    date;
begin
  if v_rp is null or public.current_role_name() is distinct from 'rp' or v_club is null then
    raise exception 'Solo para RPs';
  end if;
  if exists (select 1 from public.profiles p where p.id = v_rp and p.activo is false) then
    raise exception 'Tu cuenta está desactivada';
  end if;
  select c.pago_rp_modo into v_modo from public.clubs c where c.id = v_club;
  -- Regla del RP si tiene una propia; si no, la del antro (igual que la caja).
  select o.comision_tipo, o.comision_monto, o.comision_desbloqueo_reservas
    into v_tipo, v_monto, v_n
  from public.rp_comision_overrides o
  where o.club_id = v_club and o.rp_id = v_rp;
  if not found then
    select c.comision_tipo, c.comision_monto, c.comision_desbloqueo_reservas
      into v_tipo, v_monto, v_n
    from public.clubs c where c.id = v_club;
  end if;

  if v_modo is distinct from 'reserva' or coalesce(v_n, 0) <= 1 then  -- con 1, la primera ya paga: no hay cuota
    return jsonb_build_object('tiene_cuota', false);
  end if;

  v_hoy := public.club_fecha_operacion(v_club, now());
  v_lunes := v_hoy - (extract(isodow from v_hoy)::int - 1);
  select count(*) into v_llevas
  from public.commissions c join public.reservations r on r.id = c.reservation_id
  where c.tipo = 'rp' and c.rp_id = v_rp and r.club_id = v_club and c.status <> 'anulada'
    and r.fecha between v_lunes and v_lunes + 6;

  return jsonb_build_object(
    'tiene_cuota', true,
    'cuota', v_n,
    'llevas', v_llevas,
    'semana_desde', v_lunes,
    'semana_hasta', v_lunes + 6,
    'tipo', v_tipo,
    'monto', v_monto,
    -- La siguiente reserva que consuma es la número llevas + 1: paga si ya
    -- llega a la cuota.
    'siguiente_paga', (v_llevas + 1) >= v_n);
end;
$function$;

CREATE OR REPLACE FUNCTION public.rp_nivel_visibilidad(p_club_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select 'estado_monto'::text;
$function$;

drop function if exists public.config_rp_historial(uuid);
drop function if exists public.config_rp_cambiar_regla(uuid, text, int, int, bigint);
drop function if exists public.config_rp_cambiar_visibilidad(uuid, text);
drop function if exists public.config_rp_actual(uuid);
drop function if exists public.regla_comision_descripcion(uuid, date);
drop function if exists public.regla_comision_vigente(uuid, date);
drop function if exists public.lunes_de(date);
alter table public.commissions drop column if exists regla_id;
drop table if exists public.config_rp_cambios;
drop table if exists public.reglas_comision;
drop table if exists public.club_config_rp;

-- ===== P6 · sql/post-junta/06-mensualidad-rollback.sql (sha256 16d2f18dbb36) =====
-- Rollback de sql/post-junta/06-mensualidad.sql.
-- Quita el candado y las tablas de la mensualidad. clubs.suscripcion_activa
-- se queda con el último valor que puso el webhook (no se toca).
-- ANTES de correrlo con cobro real: exportar suscripciones y pagos_mensualidad.
drop trigger if exists clubs_candado_suscripcion on public.clubs;
drop function if exists public.clubs_candado_suscripcion();
drop table if exists public.stripe_eventos;
drop table if exists public.pagos_mensualidad;
drop table if exists public.suscripciones;
drop table if exists public.planes;
drop table if exists public.config_plataforma;

commit;
