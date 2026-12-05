-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B1 (1 de 9): alta-baja-actividad-legales — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-2.md):
--   P5    sql/post-junta/05-legales-rollback.sql
--   P4    sql/post-junta/04-antiabuso-rollback.sql
--   P3    sql/post-junta/03-actividad-rollback.sql
--   P2    sql/post-junta/02-baja-personal-rollback.sql
--   P1    sql/post-junta/01-alta-club-rollback.sql
-- Bloque que revierte: sql/pase-2-consolidado/B1-alta-baja-actividad-legales.sql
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
  if not coalesce((to_regclass('public.aceptaciones_legales') is not null), false) then raise exception 'El bloque B1 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((to_regclass('public.alertas_enviadas') is not null), false) then raise exception 'Primero se revierte el bloque B2 (Pase 2). No cambió nada.'; end if;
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

-- ===== P5 · sql/post-junta/05-legales-rollback.sql (sha256 d06e64d2fd5b) =====
-- Rollback de sql/post-junta/05-legales.sql (borra la constancia de aceptaciones).
drop table if exists public.aceptaciones_legales;
drop function if exists public.aceptaciones_fecha_servidor();

-- ===== P4 · sql/post-junta/04-antiabuso-rollback.sql (sha256 eb57f92e0c48) =====
-- Rollback de sql/post-junta/04-antiabuso.sql.
drop function if exists public.antiabuso_limpiar();
drop table if exists public.registro_intentos;

-- ===== P3 · sql/post-junta/03-actividad-rollback.sql (sha256 443b74643bab) =====
-- Rollback de sql/post-junta/03-actividad.sql (no guarda datos: solo se quita la función).
drop function if exists public.actividad_club(uuid, date, date);

-- ===== P2 · sql/post-junta/02-baja-personal-rollback.sql (sha256 e71e05a8d1e3) =====
-- Rollback de sql/post-junta/02-baja-personal.sql.
-- Regresa current_role_name() y current_club_id() a como estaban (un perfil
-- dado de baja vuelve a "ver" con su rol si conserva la sesión) y quita la
-- función y la bitácora. NO reactiva a nadie: los perfiles con activo = false
-- se quedan así.
drop function if exists public.personal_historial(uuid, int);
drop function if exists public.personal_cambiar_estado(uuid, boolean, text);
drop table if exists public.personal_movimientos;

create or replace function public.current_role_name()
returns text
language sql
stable
security definer
set search_path = 'public'
as $$
  select role from profiles where id = auth.uid();
$$;

create or replace function public.current_club_id()
returns uuid
language sql
stable
security definer
set search_path = 'public'
as $$
  select coalesce(
    (select club_id from profiles where id = auth.uid()),
    (select id from clubs where dueno_id = auth.uid())
  );
$$;

create or replace function public.profiles_bloquear_cambio_privilegios()
returns trigger
language plpgsql
security definer
set search_path = 'public', 'pg_temp'
as $$
begin
  if auth.uid() is null or public.current_role_name() = 'admin' then
    return new;
  end if;
  if new.role is distinct from old.role then
    raise exception 'No puedes cambiar el rol de un perfil.';
  end if;
  if new.club_id is distinct from old.club_id then
    raise exception 'No puedes cambiar el club de un perfil.';
  end if;
  if new.activo is distinct from old.activo then
    if old.id = auth.uid() then
      raise exception 'No puedes cambiar tu propio estado activo.';
    end if;
    if public.current_role_name() = 'staff' and old.role <> 'rp' then
      raise exception 'El staff solo da de baja o reactiva RPs.';
    end if;
  end if;
  return new;
end
$$;

-- ===== P1 · sql/post-junta/01-alta-club-rollback.sql (sha256 bc11c4f0bff1) =====
-- Rollback de sql/post-junta/01-alta-club.sql.
-- No borra los antros dados de alta con el asistente: solo la función y la
-- bitácora (club_altas). Los antros quedan como cualquier otro.
drop function if exists public.admin_alta_club(jsonb);
drop table if exists public.club_altas;

commit;
