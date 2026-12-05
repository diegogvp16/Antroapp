-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B4 (4 de 9): permisos-sesion-dueno-fotos-rp
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-2.md):
--   P12   sql/post-junta/12-higiene-permisos.sql
--   Q1    sql/post-junta-2/60-autorizacion-nulos-c.sql
--   Q2    sql/post-junta-2/61-sesion-sin-acceso.sql
--   Q3    sql/post-junta-2/62-clubs-dueno-valido.sql
--   Q4    sql/post-junta-2/63-bucket-fotos-limites.sql
--   Q5    sql/post-junta-2/64-rp-del-club.sql
-- Rollback: sql/pase-2-consolidado/B4-permisos-sesion-dueno-fotos-rp-rollback.sql
-- Antes de aplicar, la guarda revisa que esté el bloque anterior y que este no
-- se haya aplicado ya.
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-2-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=2
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((to_regclass('public.alertas_enviadas') is not null), false) then raise exception 'Falta el bloque B2. No se aplicó nada del bloque B4.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'rp_es_del_club')), false) then raise exception 'El bloque B4 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== P12 · sql/post-junta/12-higiene-permisos.sql (sha256 9ec3b47bd783) =====
-- ============================================================================
-- AntroApp — Higiene de permisos de funciones nuevas (auditoría de cierre)
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Rollback: sql/post-junta/12-higiene-permisos-rollback.sql
--
-- La auditoría encontró que el anónimo podía ejecutar cinco funciones nuevas
-- (ayudantes sin datos y funciones de trigger). No exponían nada, pero no
-- tienen por qué estar abiertas: solo las usan otras funciones de la base y
-- los triggers (un trigger no necesita permiso de ejecución para dispararse).
-- ============================================================================
revoke all on function public.lunes_de(date) from public, anon, authenticated;
revoke all on function public.siguiente_corte(timestamptz, text) from public, anon, authenticated;
revoke all on function public.mensualidad_rango_status(text) from public, anon, authenticated;
revoke all on function public.aceptaciones_fecha_servidor() from public, anon, authenticated;
revoke all on function public.clubs_candado_suscripcion() from public, anon, authenticated;

-- ===== Q1 · sql/post-junta-2/60-autorizacion-nulos-c.sql (sha256 6600d624bcd0) =====
-- ============================================================================
-- AntroApp — Dos autorizaciones más que no deben quedar en NULL
-- Fecha: 2026-11-25 (rama c-rls, auditoría de RLS)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Rollback: sql/post-junta-2/60-autorizacion-nulos-c-rollback.sql
--
-- Hallazgos del escaneo de funciones (docs/auditoria-rls.md):
--  1. personal_cambiar_estado (post-junta 02; NO está en producción): un
--     gerente con profiles.club_id nulo pasaba la autorización y daba de baja
--     o reactivaba staff de CUALQUIER antro. Probado en dev con sesión real.
--     Requiere un perfil anómalo (gerente sin antro; hoy solo lo crea el admin
--     a mano), por eso es BAJO, pero falla abierto.
--  2. nomina_transicion_valida (pase 1; SÍ está en producción): con
--     p_desde o p_hacia nulos devolvía NULL y nomina_cambiar_estado no
--     rechazaba. Inocuo (el UPDATE con status = NULL no toca filas), se
--     endurece para que la regla sea "falla cerrada".
-- Cuerpos tomados del catálogo de dev; solo cambian esas líneas.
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

  -- coalesce: un gerente con club_id nulo (perfil anómalo) daba NULL en
  -- "current_club_id() = v_obj.club_id" y el "if not (NULL)" lo dejaba pasar.
  if not coalesce(
    v_rol = 'admin'
    or public.club_es_dueno(v_obj.club_id)
    or (v_rol = 'gerente' and public.current_club_id() = v_obj.club_id and v_obj.role = 'staff')
  , false) then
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
  -- coalesce: con un estado nulo la comparación daba NULL y el
  -- "if not nomina_transicion_valida(…)" de nomina_cambiar_estado no rechazaba.
  select coalesce((p_desde, p_hacia) in (
    ('pendiente', 'en_revision'), ('en_revision', 'pendiente'),
    ('en_revision', 'validada'),  ('validada', 'en_revision'),
    ('validada', 'pagada'),
    ('pendiente', 'anulada'), ('en_revision', 'anulada'), ('validada', 'anulada')), false);
$function$;

revoke all on function public.personal_cambiar_estado(uuid, boolean, text) from public, anon;
grant execute on function public.personal_cambiar_estado(uuid, boolean, text) to authenticated; -- como en post-junta/02 (sin service_role)
revoke all on function public.nomina_transicion_valida(text, text) from public, anon;
grant execute on function public.nomina_transicion_valida(text, text) to authenticated, service_role;

-- ===== Q2 · sql/post-junta-2/61-sesion-sin-acceso.sql (sha256 fbd2deb5dd0d) =====
-- ============================================================================
-- AntroApp — Una sesión dada de baja o con contraseña temporal no ve "lo suyo"
-- Fecha: 2026-11-25 (rama c-rls, auditoría de RLS)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Rollback: sql/post-junta-2/61-sesion-sin-acceso-rollback.sql
--
-- current_role_name() ya es NULL para un perfil con activo = false o con
-- app_metadata.debe_cambiar (post-junta 02 y 08), y con eso se cierran todas
-- las políticas por rol. Pero varias políticas dejan ver "lo propio" solo con
-- rp_id = auth.uid() o cliente_id = auth.uid(), sin pasar por el rol. Probado
-- en dev con sesión real (auditoría c-rls):
--  * Un RP dado de baja (activo = false; su sesión sigue viva porque la baja
--    de RPs no cierra sesiones) leía sus pagos por día (rp_pagos_dia, es
--    nómina), turnos, asistencias y su tarifa propia. En PRODUCCIÓN también:
--    la restrictiva del pase 1 (soy_rp_dado_de_baja) solo cubre reservations
--    y commissions.
--  * Un RP con contraseña temporal sin cambiar (alta de antros, post-junta)
--    leía sus reservas con nombre y teléfono de sus clientes, comisiones,
--    turnos, asistencias, pagos y tarifa. No aplica a producción todavía
--    (ahí no hay contraseñas temporales).
--
-- Arreglo: un ayudante sesion_sin_acceso() y una política RESTRICTIVA de
-- SELECT (se aplica con AND sobre todas las demás) en cada tabla con
-- "lo propio" de un RP o cliente. Solo afecta a authenticated: el anónimo
-- (reservar sin cuenta, boleto público) no cambia.
-- ============================================================================

create or replace function public.sesion_sin_acceso()
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- true = la sesión no debe ver nada propio: perfil dado de baja o
  -- contraseña temporal sin cambiar. Nunca devuelve NULL.
  select auth.uid() is not null
     and (exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false)
          or coalesce((auth.jwt() -> 'app_metadata' ->> 'debe_cambiar')::boolean, false));
$function$;

revoke all on function public.sesion_sin_acceso() from public, anon;
grant execute on function public.sesion_sin_acceso() to authenticated, service_role;

create policy reservations_sin_acceso on public.reservations as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));
create policy commissions_sin_acceso on public.commissions as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));
create policy rp_pagos_dia_sin_acceso on public.rp_pagos_dia as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));
create policy rp_schedule_sin_acceso on public.rp_schedule as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));
create policy rp_attendance_sin_acceso on public.rp_attendance as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));
create policy rp_comision_overrides_sin_acceso on public.rp_comision_overrides as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));
create policy rp_dia_tarifa_overrides_sin_acceso on public.rp_dia_tarifa_overrides as restrictive for select to authenticated
  using (not (select public.sesion_sin_acceso()));

-- ===== Q3 · sql/post-junta-2/62-clubs-dueno-valido.sql (sha256 d0d4abd052a1) =====
-- ============================================================================
-- AntroApp — Dueño válido para crear y editar antros, documentos y archivos
-- Fecha: 2026-11-25 (rama c-rls, auditoría de RLS)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Rollback: sql/post-junta-2/62-clubs-dueno-valido-rollback.sql
--
-- Hallazgos (probados con sesión real en dev):
--  1. "clubs insert dueno o admin" solo pide dueno_id = auth.uid(): un
--     CLIENTE, un RP o un staff crean un antro a su nombre directo contra la
--     API (nace en borrador por clubs_candado_insert). Con eso pasan a ser
--     "dueños" (club_es_dueno) de ese antro: suben archivos al bucket público
--     club-photos y mandan documentos de verificación. También en
--     PRODUCCIÓN (misma política). Medio-bajo.
--  2. Un dueño que ya tiene antro crea un segundo antro directo contra la API
--     y rompe su propio /dueno/panel (.maybeSingle) y current_club_id()
--     (deuda 6 de CLAUDE.md). También en PRODUCCIÓN.
--  3. Un dueño con contraseña temporal sin cambiar (alta de antros) edita su
--     antro, sube fotos y documentos y crea otro antro: las políticas de
--     clubs, club_photos, verificacion_documentos y las restrictivas de
--     Storage comparan dueno_id = auth.uid() sin pasar por el rol. Lo mismo
--     un dueño dado de baja (activo = false). Solo post-junta (no aplica a
--     producción hasta que haya contraseñas temporales).
--
-- Arreglo:
--  * INSERT en clubs: admin, o un perfil con rol "dueno" (activo y sin
--    contraseña temporal) a su nombre y SIN otro antro. El auto-registro
--    (/dueno/signup y /api/auth/registro) crea el perfil dueño y luego el
--    antro: sigue funcionando. DECISIÓN para Diego: "un dueño, un antro" en
--    la base (los dueños con varios antros van por grupos y el alta del
--    admin, que no pasa por esta política).
--  * UPDATE en clubs, fotos y documentos: club_es_dueno() (exige rol), que
--    ya usan las funciones nuevas.
--  * Storage: las 4 restrictivas exigen además current_role_name() no nulo.
-- El admin se lee con current_role_name() (respeta baja y contraseña
-- temporal), ya no con "exists profiles role = admin".
-- ============================================================================

create or replace function public.dueno_tiene_club()
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  select exists (select 1 from public.clubs c where c.dueno_id = auth.uid());
$function$;
revoke all on function public.dueno_tiene_club() from public, anon;
grant execute on function public.dueno_tiene_club() to authenticated, service_role;

alter policy "clubs insert dueno o admin" on public.clubs
  with check (coalesce((select public.current_role_name()) = 'admin', false)
    or (dueno_id = (select auth.uid())
        and coalesce((select public.current_role_name()) = 'dueno', false)
        and not (select public.dueno_tiene_club())));

alter policy "clubs update dueno o admin" on public.clubs
  using (coalesce((select public.current_role_name()) = 'admin', false) or public.club_es_dueno(id))
  with check (coalesce((select public.current_role_name()) = 'admin', false) or (dueno_id = (select auth.uid()) and public.club_es_dueno(id)));

alter policy club_photos_insert_dueno on public.club_photos
  with check (public.club_es_dueno(club_id) or coalesce((select public.current_role_name()) = 'admin', false));
alter policy club_photos_delete_dueno on public.club_photos
  using (public.club_es_dueno(club_id) or coalesce((select public.current_role_name()) = 'admin', false));

alter policy verif_docs_insert on public.verificacion_documentos
  with check (public.club_es_dueno(club_id));
alter policy verif_docs_select on public.verificacion_documentos
  using (public.club_es_dueno(club_id) or coalesce((select public.current_role_name()) = 'admin', false));

alter policy club_photos_restrictiva_insert on storage.objects
  with check (bucket_id <> 'club-photos' or coalesce((select public.current_role_name()) = 'admin', false) or ((select public.current_role_name()) is not null and (storage.foldername(name))[1] in (select c.id::text from public.clubs c where c.dueno_id = (select auth.uid()))));
alter policy club_photos_restrictiva_update on storage.objects
  using (bucket_id <> 'club-photos' or coalesce((select public.current_role_name()) = 'admin', false) or ((select public.current_role_name()) is not null and (storage.foldername(name))[1] in (select c.id::text from public.clubs c where c.dueno_id = (select auth.uid()))))
  with check (bucket_id <> 'club-photos' or coalesce((select public.current_role_name()) = 'admin', false) or ((select public.current_role_name()) is not null and (storage.foldername(name))[1] in (select c.id::text from public.clubs c where c.dueno_id = (select auth.uid()))));
alter policy club_photos_restrictiva_delete on storage.objects
  using (bucket_id <> 'club-photos' or coalesce((select public.current_role_name()) = 'admin', false) or ((select public.current_role_name()) is not null and (storage.foldername(name))[1] in (select c.id::text from public.clubs c where c.dueno_id = (select auth.uid()))));
alter policy verificacion_docs_restrictiva on storage.objects
  using (bucket_id <> 'verificacion-docs' or coalesce((select public.current_role_name()) = 'admin', false) or ((select public.current_role_name()) is not null and (storage.foldername(name))[1] in (select c.id::text from public.clubs c where c.dueno_id = (select auth.uid()))))
  with check (bucket_id <> 'verificacion-docs' or coalesce((select public.current_role_name()) = 'admin', false) or ((select public.current_role_name()) is not null and (storage.foldername(name))[1] in (select c.id::text from public.clubs c where c.dueno_id = (select auth.uid()))));

-- ===== Q4 · sql/post-junta-2/63-bucket-fotos-limites.sql (sha256 7a8bbe9a31ab) =====
-- ============================================================================
-- AntroApp — Límites del bucket público club-photos
-- Fecha: 2026-11-25 (rama c-rls, auditoría de RLS)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Rollback: sql/post-junta-2/63-bucket-fotos-limites-rollback.sql
--
-- Hallazgo (también en PRODUCCIÓN, el bucket es igual: sin límite de tamaño
-- ni de tipo): un dueño (y hoy, sin el 62, cualquier cliente o RP que se
-- crea un antro) sube al bucket PÚBLICO cualquier archivo de cualquier
-- tamaño: probado en dev con un HTML (Supabase lo sirve como text/plain, así
-- que no ejecuta script) y un archivo de 11 MB. Es hosting gratis a costa
-- del proyecto y contenido arbitrario con la URL de AntroApp.
--
-- Arreglo: 10 MB como verificacion-docs y solo imágenes de foto (sin SVG,
-- que puede llevar script). /dueno/panel revisa los mismos límites antes de
-- subir (lib/fotos-club.ts: misma lista en accept, tope de 10 MB y un aviso
-- con el motivo); si cambian aquí, cambiar también allá.
-- DECISIÓN para Diego: el tope de 10 MB (fotos de celular: 2–8 MB).
-- Los archivos que ya están no se tocan: el límite aplica al subir.
-- ============================================================================

update storage.buckets
set file_size_limit = 10485760,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'image/avif', 'image/gif']
where id = 'club-photos';

-- ===== Q5 · sql/post-junta-2/64-rp-del-club.sql (sha256 03b9401c7e05) =====
-- ============================================================================
-- AntroApp — Turnos, asistencias y tarifas solo de RPs del mismo antro;
--            reservas sin cuenta solo en antros publicados
-- Fecha: 2026-11-25 (rama c-rls, auditoría de RLS)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Rollback: sql/post-junta-2/64-rp-del-club-rollback.sql
--
-- Hallazgos (probados con sesión real en dev; también en PRODUCCIÓN, son
-- las mismas políticas del esquema de producción):
--  1. El staff de A asigna turnos y registra asistencias de un RP de B en
--     el antro A, y el gerente de A le pone tarifa propia (por reserva y por
--     día): las políticas solo revisan club_id = current_club_id(), no que el
--     rp_id sea de ese antro. El RP de B ve esos turnos y esa tarifa en su
--     panel y la asistencia puede generar pagos por día en A. La pantalla del
--     staff ya rechaza un QR de otro antro ("wrong-club"); la base no. Bajo.
--  2. (Defensa en profundidad, NO es hueco.) Reservar sin cuenta o como
--     cliente en un antro que NO está publicado ya lo rechaza hoy la
--     política de INSERT: su subconsulta de clubs.zona_horaria corre con el
--     RLS de quien llama, no ve el borrador, la fecha mínima sale NULL y el
--     INSERT se niega (comprobado el 25/11 con este SQL quitado: ni el
--     anónimo ni el cliente pudieron). Además el trigger del 72 lo rechaza
--     con mensaje para el anónimo. Esta restrictiva deja la regla escrita
--     en un solo lugar (puede_ver_club) por si la política cambia.
--
-- Arreglo: políticas RESTRICTIVAS (AND sobre las de hoy), sin tocar las
-- permisivas: rp_es_del_club(rp, club) en INSERT (y UPDATE donde hay
-- UPDATE) de rp_schedule, rp_attendance, rp_comision_overrides y
-- rp_dia_tarifa_overrides (el admin queda libre); puede_ver_club(club_id)
-- en INSERT de reservations (el RP en su antro, aunque esté en borrador,
-- sigue pudiendo: puede_ver_club incluye al personal del antro).
-- ============================================================================

create or replace function public.rp_es_del_club(p_rp_id uuid, p_club_id uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- Nunca NULL: con datos nulos responde false.
  select coalesce(exists (select 1 from public.profiles p
                          where p.id = p_rp_id and p.role = 'rp' and p.club_id = p_club_id), false);
$function$;
revoke all on function public.rp_es_del_club(uuid, uuid) from public, anon;
grant execute on function public.rp_es_del_club(uuid, uuid) to authenticated, service_role;

create policy rp_schedule_rp_del_club on public.rp_schedule as restrictive for insert to authenticated
  with check (coalesce((select public.current_role_name()) = 'admin', false) or public.rp_es_del_club(rp_id, club_id));
create policy rp_attendance_rp_del_club on public.rp_attendance as restrictive for insert to authenticated
  with check (coalesce((select public.current_role_name()) = 'admin', false) or public.rp_es_del_club(rp_id, club_id));
create policy rp_comision_overrides_rp_del_club on public.rp_comision_overrides as restrictive for insert to authenticated
  with check (coalesce((select public.current_role_name()) = 'admin', false) or public.rp_es_del_club(rp_id, club_id));
create policy rp_comision_overrides_rp_del_club_upd on public.rp_comision_overrides as restrictive for update to authenticated
  using (true)
  with check (coalesce((select public.current_role_name()) = 'admin', false) or public.rp_es_del_club(rp_id, club_id));
create policy rp_dia_tarifa_overrides_rp_del_club on public.rp_dia_tarifa_overrides as restrictive for insert to authenticated
  with check (coalesce((select public.current_role_name()) = 'admin', false) or public.rp_es_del_club(rp_id, club_id));
create policy rp_dia_tarifa_overrides_rp_del_club_upd on public.rp_dia_tarifa_overrides as restrictive for update to authenticated
  using (true)
  with check (coalesce((select public.current_role_name()) = 'admin', false) or public.rp_es_del_club(rp_id, club_id));

create policy reservations_insert_solo_publicados on public.reservations as restrictive for insert to anon, authenticated
  with check (coalesce(public.puede_ver_club(club_id), false));

commit;
