-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B4 (4 de 9): permisos-sesion-dueno-fotos-rp — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-2.md):
--   Q5    sql/post-junta-2/64-rp-del-club-rollback.sql
--   Q4    sql/post-junta-2/63-bucket-fotos-limites-rollback.sql
--   Q3    sql/post-junta-2/62-clubs-dueno-valido-rollback.sql
--   Q2    sql/post-junta-2/61-sesion-sin-acceso-rollback.sql
--   Q1    sql/post-junta-2/60-autorizacion-nulos-c-rollback.sql
--   P12   sql/post-junta/12-higiene-permisos-rollback.sql
-- Bloque que revierte: sql/pase-2-consolidado/B4-permisos-sesion-dueno-fotos-rp.sql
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
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'rp_es_del_club')), false) then raise exception 'El bloque B4 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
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

-- ===== Q5 · sql/post-junta-2/64-rp-del-club-rollback.sql (sha256 afe29b40b9c5) =====
-- ============================================================================
-- AntroApp — Rollback de 64-rp-del-club.sql
-- Fecha: 2026-11-25 (rama c-rls). Quita las restrictivas: vuelve a permitir
-- turnos/tarifas para RPs de otro antro y reservas en antros no publicados.
-- ============================================================================

drop policy if exists reservations_insert_solo_publicados on public.reservations;
drop policy if exists rp_dia_tarifa_overrides_rp_del_club_upd on public.rp_dia_tarifa_overrides;
drop policy if exists rp_dia_tarifa_overrides_rp_del_club on public.rp_dia_tarifa_overrides;
drop policy if exists rp_comision_overrides_rp_del_club_upd on public.rp_comision_overrides;
drop policy if exists rp_comision_overrides_rp_del_club on public.rp_comision_overrides;
drop policy if exists rp_attendance_rp_del_club on public.rp_attendance;
drop policy if exists rp_schedule_rp_del_club on public.rp_schedule;
drop function if exists public.rp_es_del_club(uuid, uuid);

-- ===== Q4 · sql/post-junta-2/63-bucket-fotos-limites-rollback.sql (sha256 5d51fe1f32ba) =====
-- ============================================================================
-- AntroApp — Rollback de 63-bucket-fotos-limites.sql
-- Fecha: 2026-11-25 (rama c-rls). Deja club-photos sin límites, como antes
-- (igual que en sql/esquema/esquema-prod.sql).
-- ============================================================================

update storage.buckets
set file_size_limit = null,
    allowed_mime_types = null
where id = 'club-photos';

-- ===== Q3 · sql/post-junta-2/62-clubs-dueno-valido-rollback.sql (sha256 3276c12ddf91) =====
-- ============================================================================
-- AntroApp — Rollback de 62-clubs-dueno-valido.sql
-- Fecha: 2026-11-25 (rama c-rls). Regresa las expresiones exactas de antes
-- (tomadas de pg_policies en dev). Vuelve a abrir los huecos del 62.
-- ============================================================================

alter policy "clubs insert dueno o admin" on public.clubs
  with check ((dueno_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));

-- La política original de UPDATE no tenía WITH CHECK: se recrea igual.
drop policy "clubs update dueno o admin" on public.clubs;
create policy "clubs update dueno o admin" on public.clubs as permissive for update to authenticated
  using ((dueno_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));

alter policy club_photos_insert_dueno on public.club_photos
  with check ((EXISTS ( SELECT 1
   FROM clubs c
  WHERE ((c.id = club_photos.club_id) AND (c.dueno_id = auth.uid())))) OR (current_role_name() = 'admin'::text));
alter policy club_photos_delete_dueno on public.club_photos
  using ((EXISTS ( SELECT 1
   FROM clubs c
  WHERE ((c.id = club_photos.club_id) AND (c.dueno_id = auth.uid())))) OR (current_role_name() = 'admin'::text));

alter policy verif_docs_insert on public.verificacion_documentos
  with check ((EXISTS ( SELECT 1
   FROM clubs c
  WHERE ((c.id = verificacion_documentos.club_id) AND (c.dueno_id = ( SELECT auth.uid() AS uid))))));
alter policy verif_docs_select on public.verificacion_documentos
  using (((EXISTS ( SELECT 1
   FROM clubs c
  WHERE ((c.id = verificacion_documentos.club_id) AND (c.dueno_id = ( SELECT auth.uid() AS uid))))) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text)));

alter policy club_photos_restrictiva_insert on storage.objects
  with check (((bucket_id <> 'club-photos'::text) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text) OR ((storage.foldername(name))[1] IN ( SELECT (c.id)::text AS id
   FROM clubs c
  WHERE (c.dueno_id = ( SELECT auth.uid() AS uid))))));
alter policy club_photos_restrictiva_update on storage.objects
  using (((bucket_id <> 'club-photos'::text) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text) OR ((storage.foldername(name))[1] IN ( SELECT (c.id)::text AS id
   FROM clubs c
  WHERE (c.dueno_id = ( SELECT auth.uid() AS uid))))))
  with check (((bucket_id <> 'club-photos'::text) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text) OR ((storage.foldername(name))[1] IN ( SELECT (c.id)::text AS id
   FROM clubs c
  WHERE (c.dueno_id = ( SELECT auth.uid() AS uid))))));
alter policy club_photos_restrictiva_delete on storage.objects
  using (((bucket_id <> 'club-photos'::text) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text) OR ((storage.foldername(name))[1] IN ( SELECT (c.id)::text AS id
   FROM clubs c
  WHERE (c.dueno_id = ( SELECT auth.uid() AS uid))))));
alter policy verificacion_docs_restrictiva on storage.objects
  using (((bucket_id <> 'verificacion-docs'::text) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text) OR ((storage.foldername(name))[1] IN ( SELECT (c.id)::text AS id
   FROM clubs c
  WHERE (c.dueno_id = ( SELECT auth.uid() AS uid))))))
  with check (((bucket_id <> 'verificacion-docs'::text) OR (( SELECT current_role_name() AS current_role_name) = 'admin'::text) OR ((storage.foldername(name))[1] IN ( SELECT (c.id)::text AS id
   FROM clubs c
  WHERE (c.dueno_id = ( SELECT auth.uid() AS uid))))));

drop function if exists public.dueno_tiene_club();

-- ===== Q2 · sql/post-junta-2/61-sesion-sin-acceso-rollback.sql (sha256 aa800e2c67c5) =====
-- ============================================================================
-- AntroApp — Rollback de 61-sesion-sin-acceso.sql
-- Fecha: 2026-11-25 (rama c-rls). Vuelve a dejar que un RP dado de baja o con
-- contraseña temporal lea lo suyo (pagos por día, turnos, tarifa…).
-- ============================================================================

drop policy if exists reservations_sin_acceso on public.reservations;
drop policy if exists commissions_sin_acceso on public.commissions;
drop policy if exists rp_pagos_dia_sin_acceso on public.rp_pagos_dia;
drop policy if exists rp_schedule_sin_acceso on public.rp_schedule;
drop policy if exists rp_attendance_sin_acceso on public.rp_attendance;
drop policy if exists rp_comision_overrides_sin_acceso on public.rp_comision_overrides;
drop policy if exists rp_dia_tarifa_overrides_sin_acceso on public.rp_dia_tarifa_overrides;
drop function if exists public.sesion_sin_acceso();

-- ===== Q1 · sql/post-junta-2/60-autorizacion-nulos-c-rollback.sql (sha256 5f592b9666ea) =====
-- ============================================================================
-- AntroApp — Rollback de 60-autorizacion-nulos-c.sql
-- Fecha: 2026-11-25 (rama c-rls, auditoría de RLS)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Regresa los cuerpos exactos de antes (post-junta 02 y pase 1). Vuelve a
-- abrir los dos huecos descritos en el 60.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.personal_cambiar_estado(p_profile_id uuid, p_activo boolean, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_yo      uuid := auth.uid();
  v_rol     text := public.current_role_name();
  v_motivo  text := trim(coalesce(p_motivo, ''));
  v_obj     record;
begin
  if v_yo is null or v_rol is null then
    raise exception 'Necesitas iniciar sesión.' using errcode = 'P0001';
  end if;
  if p_activo is null then
    raise exception 'Indica si se da de baja o se reactiva.' using errcode = 'P0001';
  end if;
  if char_length(v_motivo) not between 3 and 300 then
    raise exception 'Escribe el motivo (de 3 a 300 caracteres).' using errcode = 'P0001';
  end if;

  select id, role, club_id, activo, nombre into v_obj
  from public.profiles where id = p_profile_id
  for update;
  if not found or v_obj.role not in ('staff', 'gerente') or v_obj.club_id is null then
    raise exception 'Solo se puede dar de baja o reactivar a staff y gerentes.' using errcode = 'P0001';
  end if;
  if v_obj.id = v_yo then
    raise exception 'No puedes cambiar tu propio estado.' using errcode = 'P0001';
  end if;

  if not (
    v_rol = 'admin'
    or public.club_es_dueno(v_obj.club_id)
    or (v_rol = 'gerente' and public.current_club_id() = v_obj.club_id and v_obj.role = 'staff')
  ) then
    raise exception 'No tienes permiso para cambiar a esta persona.' using errcode = 'P0001';
  end if;

  if v_obj.activo is not distinct from p_activo then
    raise exception '% ya está %.', v_obj.nombre, case when p_activo then 'activo' else 'dado de baja' end using errcode = 'P0001';
  end if;

  perform set_config('antroapp.cambio_personal', 'si', true);
  update public.profiles set activo = p_activo where id = v_obj.id;
  perform set_config('antroapp.cambio_personal', '', true);
  insert into public.personal_movimientos (profile_id, club_id, accion, motivo, hecho_por)
  values (v_obj.id, v_obj.club_id, case when p_activo then 'reactivacion' else 'baja' end, v_motivo, v_yo);

  -- Cierra sus sesiones: ya no puede renovar el token. Si en algún proyecto
  -- no hubiera permiso sobre auth.sessions, la baja vale igual (RLS ya lo
  -- dejó fuera en el paso 1).
  if not p_activo then
    begin
      delete from auth.sessions where user_id = v_obj.id;
    exception when insufficient_privilege then
      null;
    end;
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.nomina_transicion_valida(p_desde text, p_hacia text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select (p_desde, p_hacia) in (
    ('pendiente', 'en_revision'), ('en_revision', 'pendiente'),
    ('en_revision', 'validada'),  ('validada', 'en_revision'),
    ('validada', 'pagada'),
    ('pendiente', 'anulada'), ('en_revision', 'anulada'), ('validada', 'anulada'));
$function$;

revoke all on function public.personal_cambiar_estado(uuid, boolean, text) from public, anon;
grant execute on function public.personal_cambiar_estado(uuid, boolean, text) to authenticated; -- como en post-junta/02 (sin service_role)
revoke all on function public.nomina_transicion_valida(text, text) from public, anon;
grant execute on function public.nomina_transicion_valida(text, text) to authenticated, service_role;

-- ===== P12 · sql/post-junta/12-higiene-permisos-rollback.sql (sha256 a9afbf09338c) =====
-- Rollback de sql/post-junta/12-higiene-permisos.sql (regresa el permiso por defecto).
grant execute on function public.lunes_de(date) to public;
grant execute on function public.siguiente_corte(timestamptz, text) to public;
grant execute on function public.mensualidad_rango_status(text) to public;
grant execute on function public.aceptaciones_fecha_servidor() to public;
grant execute on function public.clubs_candado_suscripcion() to public;

commit;
