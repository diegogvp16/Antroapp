-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B1 (1 de 9): alta-baja-actividad-legales
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-2.md):
--   P1    sql/post-junta/01-alta-club.sql
--   P2    sql/post-junta/02-baja-personal.sql
--   P3    sql/post-junta/03-actividad.sql
--   P4    sql/post-junta/04-antiabuso.sql
--   P5    sql/post-junta/05-legales.sql
-- Rollback: sql/pase-2-consolidado/B1-alta-baja-actividad-legales-rollback.sql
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
  if not coalesce((to_regclass('public.login_intentos') is not null), false) then raise exception 'Falta el pase 1 (tabla login_intentos). No se aplicó nada del bloque B1.'; end if;
  if coalesce((to_regclass('public.aceptaciones_legales') is not null), false) then raise exception 'El bloque B1 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== P1 · sql/post-junta/01-alta-club.sql (sha256 37528e24e235) =====
-- ============================================================================
-- AntroApp — Alta de un antro nuevo desde /admin, en una sola transacción
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Requiere: el pase 1 completo (cover, caja por mesa: grupos y zona horaria).
-- Rollback: sql/post-junta/01-alta-club-rollback.sql
--
-- Hoy dar de alta un antro con su personal exige tocar la base. Con esto,
-- /admin/alta-antro manda todo junto a POST /api/admin/alta-club, que:
--   1. verifica que quien llama sea admin (cookie de sesión),
--   2. crea las cuentas de Auth (eso no puede ir dentro de Postgres),
--   3. llama a admin_alta_club() CON LA SESIÓN DEL ADMIN: antro, mesas,
--      perfiles, grupo y bitácora en UNA transacción. Si algo falla, no queda
--      nada y la ruta borra las cuentas de Auth que había creado.
--
-- La función vuelve a exigir admin (no confía en la ruta) y toma quién lo
-- creó de auth.uid(), nunca del cuerpo.
-- ============================================================================

-- Bitácora: quién dio de alta cada antro y con qué (sin correos ni contraseñas).
-- alta_id: clave de idempotencia que genera la ruta. Si la respuesta se
-- pierde después del commit, la ruta la busca antes de deshacer nada, y un
-- reintento con la misma clave no crea un segundo antro.
-- club_id queda nulo si algún día se borra el antro: la bitácora se conserva.
create table public.club_altas (
  id          uuid primary key default gen_random_uuid(),
  alta_id     uuid not null unique,
  club_id     uuid unique references public.clubs (id) on delete set null,
  creado_por  uuid not null references public.profiles (id),
  creado_en   timestamptz not null default now(),
  publicado   boolean not null,
  resumen     jsonb not null default '{}'::jsonb
);

alter table public.club_altas enable row level security;
revoke all on public.club_altas from public, anon, authenticated;
grant select on public.club_altas to authenticated;   -- la política deja leer solo al admin
grant all on public.club_altas to service_role;

create policy club_altas_select_admin on public.club_altas for select to authenticated
  using ((select public.current_role_name()) = 'admin');
-- Sin políticas de insert/update/delete: solo escribe admin_alta_club().

-- p = {
--   club:     { nombre, direccion, ciudad, horario, zona_horaria, ambiente,
--               tipo_musica, codigo_vestimenta, edad_minima, deposito_monto,
--               cover_modo, cover_monto, tolerancia_hora },
--   publicar: bool,
--   mesas:    [ { numero, capacidad } ],
--   usuarios: [ { id, nombre, rol } ]   -- rol: gerente | staff | rp | dueno | dueno_grupo
--                                        -- (ids de auth.users recién creados, sin perfil)
--   grupo:    { modo: ninguno | nuevo | existente, nombre?, grupo_id?,
--               dueno_antro_es_dueno_grupo: bool },
--   alta_id:  uuid (idempotencia)
-- }
create or replace function public.admin_alta_club(p jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_yo       uuid := auth.uid();
  v_club     jsonb := coalesce(p -> 'club', '{}'::jsonb);
  v_publicar boolean := coalesce((p ->> 'publicar')::boolean, false);
  v_grupo    jsonb := coalesce(p -> 'grupo', '{"modo":"ninguno"}'::jsonb);
  v_modo     text := coalesce(v_grupo ->> 'modo', 'ninguno');
  v_club_id  uuid;
  v_grupo_id uuid;
  v_dueno    uuid;
  v_u        jsonb;
  v_m        jsonb;
  v_rol      text;
  v_cuenta   jsonb := '{}'::jsonb;
  v_mesas    int := 0;
  v_alta     uuid;
begin
  if v_yo is null or public.current_role_name() is distinct from 'admin' then
    raise exception 'Solo el admin da de alta antros.' using errcode = 'P0001';
  end if;

  -- Datos mínimos (la ruta ya validó; esto es la última línea).
  if char_length(trim(coalesce(v_club ->> 'nombre', ''))) not between 2 and 120
     or char_length(trim(coalesce(v_club ->> 'direccion', ''))) not between 3 and 300
     or char_length(trim(coalesce(v_club ->> 'horario', ''))) not between 3 and 120
     or char_length(trim(coalesce(v_club ->> 'ciudad', ''))) not between 2 and 80 then
    raise exception 'Faltan datos del antro: nombre, dirección, ciudad u horario.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(coalesce(p -> 'mesas', '[]'::jsonb)) <> 'array'
     or jsonb_array_length(coalesce(p -> 'mesas', '[]'::jsonb)) > 300 then
    raise exception 'Las mesas no son válidas (máximo 300).' using errcode = 'P0001';
  end if;
  if jsonb_typeof(coalesce(p -> 'usuarios', '[]'::jsonb)) <> 'array'
     or jsonb_array_length(coalesce(p -> 'usuarios', '[]'::jsonb)) > 400 then
    raise exception 'La lista de usuarios no es válida (máximo 400).' using errcode = 'P0001';
  end if;
  if v_modo not in ('ninguno', 'nuevo', 'existente') then
    raise exception 'Modo de grupo inválido.' using errcode = 'P0001';
  end if;
  begin
    v_alta := (p ->> 'alta_id')::uuid;
  exception when invalid_text_representation then
    v_alta := null;
  end;
  if v_alta is null then
    raise exception 'Falta la clave del alta.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.club_altas a where a.alta_id = v_alta) then
    raise exception 'Esta alta ya se hizo.' using errcode = 'P0001';
  end if;
  -- Rangos de lo informativo (zod los revisa antes; aquí por si llaman directo).
  if nullif(v_club ->> 'edad_minima', '') is not null
     and (v_club ->> 'edad_minima')::int not between 18 and 99 then
    raise exception 'La edad mínima va de 18 a 99.' using errcode = 'P0001';
  end if;
  if coalesce(nullif(v_club ->> 'deposito_monto', '')::numeric, 0) not between 0 and 100000 then
    raise exception 'El depósito va de $0 a $100,000.' using errcode = 'P0001';
  end if;
  if char_length(coalesce(v_club ->> 'ambiente', '')) > 500
     or char_length(coalesce(v_club ->> 'tipo_musica', '')) > 200
     or char_length(coalesce(v_club ->> 'codigo_vestimenta', '')) > 200 then
    raise exception 'Ambiente, música o vestimenta son muy largos.' using errcode = 'P0001';
  end if;

  insert into public.clubs (
    nombre, direccion, ciudad, horario, zona_horaria, ambiente, tipo_musica,
    codigo_vestimenta, edad_minima, deposito_monto, cover_modo, cover_monto,
    tolerancia_hora, estado_verificacion, verificado_en, suscripcion_activa,
    suscripcion_activada_en
  ) values (
    trim(v_club ->> 'nombre'),
    trim(v_club ->> 'direccion'),
    trim(v_club ->> 'ciudad'),
    trim(v_club ->> 'horario'),
    coalesce(nullif(v_club ->> 'zona_horaria', ''), 'America/Mexico_City'),
    nullif(trim(coalesce(v_club ->> 'ambiente', '')), ''),
    nullif(trim(coalesce(v_club ->> 'tipo_musica', '')), ''),
    nullif(trim(coalesce(v_club ->> 'codigo_vestimenta', '')), ''),
    nullif(v_club ->> 'edad_minima', '')::int,
    coalesce(nullif(v_club ->> 'deposito_monto', '')::numeric, 0),
    coalesce(nullif(v_club ->> 'cover_modo', ''), 'oculto'),
    nullif(v_club ->> 'cover_monto', '')::numeric,
    nullif(v_club ->> 'tolerancia_hora', '')::time,
    case when v_publicar then 'verificado' else 'borrador' end,
    case when v_publicar then now() end,
    v_publicar,
    case when v_publicar then now() end
  )
  returning id into v_club_id;

  for v_m in select * from jsonb_array_elements(coalesce(p -> 'mesas', '[]'::jsonb)) loop
    if char_length(trim(coalesce(v_m ->> 'numero', ''))) not between 1 and 30
       or coalesce((v_m ->> 'capacidad')::int, 0) not between 1 and 100 then
      raise exception 'Mesa inválida: "%".', coalesce(v_m ->> 'numero', '') using errcode = 'P0001';
    end if;
    if exists (select 1 from public.club_tables t where t.club_id = v_club_id and lower(t.numero) = lower(trim(v_m ->> 'numero'))) then
      raise exception 'La mesa "%" está repetida.', trim(v_m ->> 'numero') using errcode = 'P0001';
    end if;
    insert into public.club_tables (club_id, numero, capacidad)
    values (v_club_id, trim(v_m ->> 'numero'), (v_m ->> 'capacidad')::int);
    v_mesas := v_mesas + 1;
  end loop;

  for v_u in select * from jsonb_array_elements(coalesce(p -> 'usuarios', '[]'::jsonb)) loop
    v_rol := v_u ->> 'rol';
    if v_rol not in ('gerente', 'staff', 'rp', 'dueno', 'dueno_grupo') then
      raise exception 'Rol inválido: %.', coalesce(v_rol, '(vacío)') using errcode = 'P0001';
    end if;
    if char_length(trim(coalesce(v_u ->> 'nombre', ''))) not between 2 and 120 then
      raise exception 'Falta el nombre de un usuario.' using errcode = 'P0001';
    end if;
    -- Solo cuentas que acaba de crear el alta (marcadas por la ruta, de los
    -- últimos 30 minutos, sin borrar ni bloquear) y que todavía no tienen
    -- perfil: ninguna cuenta ajena se puede ligar al antro.
    if not exists (select 1 from auth.users a
                   where a.id = (v_u ->> 'id')::uuid
                     and a.raw_app_meta_data ->> 'alta_club' = 'true'
                     and a.created_at > now() - interval '30 minutes'
                     and a.deleted_at is null
                     and (a.banned_until is null or a.banned_until < now()))
       or exists (select 1 from public.profiles pr where pr.id = (v_u ->> 'id')::uuid) then
      raise exception 'Una de las cuentas no es nueva.' using errcode = 'P0001';
    end if;

    insert into public.profiles (id, nombre, role, club_id, activo)
    values (
      (v_u ->> 'id')::uuid,
      trim(v_u ->> 'nombre'),
      case when v_rol in ('dueno', 'dueno_grupo') then 'dueno' else v_rol end,
      -- El dueño se liga por clubs.dueno_id (como en /dueno/signup), no por club_id.
      case when v_rol in ('dueno', 'dueno_grupo') then null else v_club_id end,
      true
    );

    if v_rol = 'dueno' then
      if v_dueno is not null then
        raise exception 'Un antro tiene un solo dueño.' using errcode = 'P0001';
      end if;
      v_dueno := (v_u ->> 'id')::uuid;
    end if;
    v_cuenta := jsonb_set(v_cuenta, array[v_rol], to_jsonb(coalesce((v_cuenta ->> v_rol)::int, 0) + 1));
  end loop;

  if v_dueno is not null then
    update public.clubs set dueno_id = v_dueno where id = v_club_id;
  end if;

  -- Grupo.
  if v_modo = 'nuevo' then
    if char_length(trim(coalesce(v_grupo ->> 'nombre', ''))) not between 2 and 120 then
      raise exception 'Escribe el nombre del grupo.' using errcode = 'P0001';
    end if;
    insert into public.grupos (nombre) values (trim(v_grupo ->> 'nombre')) returning id into v_grupo_id;
  elsif v_modo = 'existente' then
    select g.id into v_grupo_id from public.grupos g where g.id = nullif(v_grupo ->> 'grupo_id', '')::uuid;
    if v_grupo_id is null then
      raise exception 'El grupo elegido no existe.' using errcode = 'P0001';
    end if;
  end if;

  if v_grupo_id is not null then
    insert into public.grupo_clubs (grupo_id, club_id) values (v_grupo_id, v_club_id);
    insert into public.grupo_miembros (grupo_id, profile_id, rol_grupo)
    select v_grupo_id, (u ->> 'id')::uuid, 'dueno_grupo'
    from jsonb_array_elements(coalesce(p -> 'usuarios', '[]'::jsonb)) u
    where u ->> 'rol' = 'dueno_grupo'
    on conflict do nothing;
    if coalesce((v_grupo ->> 'dueno_antro_es_dueno_grupo')::boolean, false) and v_dueno is not null then
      insert into public.grupo_miembros (grupo_id, profile_id, rol_grupo)
      values (v_grupo_id, v_dueno, 'dueno_grupo')
      on conflict do nothing;
    end if;
  elsif exists (select 1 from jsonb_array_elements(coalesce(p -> 'usuarios', '[]'::jsonb)) u where u ->> 'rol' = 'dueno_grupo') then
    raise exception 'Un dueño de grupo necesita un grupo.' using errcode = 'P0001';
  end if;

  insert into public.club_altas (alta_id, club_id, creado_por, publicado, resumen)
  values (v_alta, v_club_id, v_yo, v_publicar,
          jsonb_build_object('mesas', v_mesas, 'usuarios', v_cuenta, 'grupo', v_modo, 'grupo_id', v_grupo_id));

  return jsonb_build_object('club_id', v_club_id, 'grupo_id', v_grupo_id, 'mesas', v_mesas, 'usuarios', v_cuenta);
end;
$$;

revoke all on function public.admin_alta_club(jsonb) from public, anon;
grant execute on function public.admin_alta_club(jsonb) to authenticated, service_role;  -- adentro exige admin

-- ===== P2 · sql/post-junta/02-baja-personal.sql (sha256 508474293e23) =====
-- ============================================================================
-- AntroApp — Baja y reactivación de staff y gerentes, con motivo y bitácora
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Requiere: el pase 1 (club_es_dueno, caja).
-- Rollback: sql/post-junta/02-baja-personal-rollback.sql
--
-- 1. Un perfil dado de baja (profiles.activo = false) pierde de inmediato
--    todo lo que dependa de su rol, AUNQUE tenga la sesión abierta:
--    current_role_name() y current_club_id() devuelven NULL para él. Todas
--    las políticas de RLS y las funciones pasan por esos dos ayudantes, así
--    que deja de leer y escribir datos del antro en la siguiente consulta.
--    Sigue pudiendo leer su propio perfil (para que la app le diga que está
--    dado de baja).
-- 2. personal_cambiar_estado(): da de baja o reactiva a un staff o gerente,
--    con motivo obligatorio, y deja constancia en personal_movimientos.
--    Además cierra sus sesiones (borra auth.sessions): al vencer su token
--    (≤ 1 h) ya no puede renovarlo. Quién puede:
--      admin  → staff y gerentes de cualquier antro
--      dueño  → staff y gerentes de su antro
--      gerente→ staff de su antro (no a otros gerentes)
--      nadie  → a sí mismo
--    El UPDATE directo de profiles.activo sobre staff y gerentes queda
--    bloqueado (trigger profiles_no_escalar): siempre con motivo.
-- 3. personal_historial(): la bitácora con nombres, para admin, el dueño y
--    los gerentes del antro.
-- ============================================================================

-- 1. Ayudantes: nada para un perfil dado de baja.
create or replace function public.current_role_name()
returns text
language sql
stable
security definer
set search_path = 'public'
as $$
  select role from profiles where id = auth.uid() and activo is not false;
$$;

create or replace function public.current_club_id()
returns uuid
language sql
stable
security definer
set search_path = 'public'
as $$
  select case
    when exists (select 1 from profiles where id = auth.uid() and activo is false) then null
    else coalesce(
      (select club_id from profiles where id = auth.uid()),
      (select id from clubs where dueno_id = auth.uid())
    )
  end;
$$;

-- 2. Bitácora.
create table public.personal_movimientos (
  id          uuid primary key default gen_random_uuid(),
  profile_id  uuid not null references public.profiles (id) on delete cascade,
  club_id     uuid not null references public.clubs (id) on delete cascade,
  accion      text not null check (accion in ('baja', 'reactivacion')),
  motivo      text not null check (char_length(motivo) between 3 and 300),
  hecho_por   uuid not null references public.profiles (id),
  hecho_en    timestamptz not null default now()
);
create index personal_movimientos_club on public.personal_movimientos (club_id, hecho_en desc);

alter table public.personal_movimientos enable row level security;
revoke all on public.personal_movimientos from public, anon, authenticated;
grant select on public.personal_movimientos to authenticated;
grant all on public.personal_movimientos to service_role;

create policy personal_movimientos_select on public.personal_movimientos for select to authenticated
  using ((select public.current_role_name()) = 'admin'
         or public.club_es_dueno(club_id)
         or ((select public.current_role_name()) = 'gerente' and club_id = (select public.current_club_id())));
-- Sin políticas de escritura: solo personal_cambiar_estado().

create or replace function public.personal_cambiar_estado(p_profile_id uuid, p_activo boolean, p_motivo text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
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
$$;
revoke all on function public.personal_cambiar_estado(uuid, boolean, text) from public, anon;
grant execute on function public.personal_cambiar_estado(uuid, boolean, text) to authenticated;

-- El UPDATE directo de activo sobre staff y gerentes (que la política
-- profiles_update_mismo_club permitía al gerente y al dueño) ya no pasa: sin
-- motivo ni bitácora. Los RPs siguen igual que hoy.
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
    -- Staff y gerentes: solo por personal_cambiar_estado() (motivo y bitácora).
    if old.role in ('staff', 'gerente')
       and coalesce(current_setting('antroapp.cambio_personal', true), '') <> 'si' then
      raise exception 'Para dar de baja o reactivar a staff y gerentes usa la pantalla de Equipo (pide motivo).';
    end if;
  end if;
  return new;
end
$$;

-- 3. Historial con nombres (los dueños no comparten club_id con su equipo,
-- así que la lista no se puede armar solo con las políticas de profiles).
create or replace function public.personal_historial(p_club_id uuid, p_limite int default 50)
returns table (
  id uuid, hecho_en timestamptz, accion text, motivo text,
  persona text, persona_rol text, hecho_por text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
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
$$;
revoke all on function public.personal_historial(uuid, int) from public, anon;
grant execute on function public.personal_historial(uuid, int) to authenticated;

-- ===== P3 · sql/post-junta/03-actividad.sql (sha256 5b79bec4b05a) =====
-- ============================================================================
-- AntroApp — Registro de actividad del antro para el gerente y el dueño
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Requiere: pase 1 (caja_eventos, es_gerente_o_dueno) y
--           sql/post-junta/02-baja-personal.sql (personal_movimientos).
-- Rollback: drop function if exists public.actividad_club(uuid, date, date);
--
-- Quién cuadró, anuló, reabrió o cerró, con hora, mesa, monto y motivo, más
-- las bajas y reactivaciones de personal. Lee de caja_eventos (que ya escriben
-- las funciones de caja) y de personal_movimientos: no guarda nada nuevo.
-- Solo admin, el dueño y los gerentes activos del antro (es_gerente_o_dueno).
-- El rango es por noche operativa (corte 08:00 en la zona del antro).
-- Deja fuera lo de mucho volumen y poco interés (abrir mesa, sentar, puerta).
-- ============================================================================
create or replace function public.actividad_club(p_club_id uuid, p_desde date, p_hasta date)
returns table (
  hecho_en        timestamptz,
  tipo            text,
  mesa            text,
  monto_centavos  bigint,
  motivo          text,
  quien           text,
  quien_rol       text,
  persona         text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz     text;
  v_inicio timestamptz;
  v_fin    timestamptz;
begin
  if not public.es_gerente_o_dueno(p_club_id) then
    raise exception 'Solo el gerente o el dueño ven la actividad del antro.' using errcode = 'P0001';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 92 then
    raise exception 'Elige un rango de hasta 3 meses.' using errcode = 'P0001';
  end if;
  select c.zona_horaria into v_tz from public.clubs c where c.id = p_club_id;
  v_inicio := (p_desde + time '08:00') at time zone coalesce(v_tz, 'America/Mexico_City');
  v_fin    := (p_hasta + 1 + time '08:00') at time zone coalesce(v_tz, 'America/Mexico_City');

  return query
    select e.hecho_en,
           e.tipo,
           t.numero,
           case
             when e.tipo in ('anular_consumo', 'anular_pago') then (e.detalle ->> 'monto_centavos')::bigint
             when e.tipo in ('cuadrar_mesa', 'cerrar_mesa') then (e.detalle ->> 'registrado')::bigint
             when e.tipo = 'cerrar_noche' then (e.detalle ->> 'registrado')::bigint
           end,
           e.detalle ->> 'motivo',
           coalesce(p.nombre, 'Sistema'),
           p.role,
           null::text
    from public.caja_eventos e
    left join public.mesa_sesiones s on s.id = e.sesion_id
    left join public.club_tables t on t.id = s.mesa_id
    left join public.profiles p on p.id = e.hecho_por
    where e.club_id = p_club_id
      and e.hecho_en >= v_inicio and e.hecho_en < v_fin
      and e.tipo in ('cuadrar_mesa', 'anular_consumo', 'anular_pago', 'reabrir_mesa',
                     'cerrar_mesa', 'cerrar_noche', 'nomina_cambiar_estado')
    union all
    select m.hecho_en,
           case m.accion when 'baja' then 'personal_baja' else 'personal_reactivacion' end,
           null::text,
           null::bigint,
           m.motivo,
           h.nombre,
           h.role,
           o.nombre
    from public.personal_movimientos m
    join public.profiles h on h.id = m.hecho_por
    join public.profiles o on o.id = m.profile_id
    where m.club_id = p_club_id
      and m.hecho_en >= v_inicio and m.hecho_en < v_fin
    order by 1 desc
    limit 500;
end;
$$;
revoke all on function public.actividad_club(uuid, date, date) from public, anon;
grant execute on function public.actividad_club(uuid, date, date) to authenticated;

-- ===== P4 · sql/post-junta/04-antiabuso.sql (sha256 ed948500be4c) =====
-- ============================================================================
-- AntroApp — Límite de registros por IP (antiabuso)
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Rollback: sql/post-junta/04-antiabuso-rollback.sql
--
-- POST /api/auth/registro (solo se usa con la bandera del CAPTCHA encendida)
-- cuenta los registros por IP en la última hora: 5 normal, 2 si el CAPTCHA
-- no se pudo verificar (modo degradado). La IP se guarda como hash, sin
-- correo. Solo la escribe y la lee el servidor (service_role): sin políticas
-- para nadie más. Las filas de más de 30 días se borran con
-- antiabuso_limpiar() (docs/operacion.md, revisión semanal).
-- ============================================================================
create table public.registro_intentos (
  id         bigint generated always as identity primary key,
  ip_hash    text not null check (char_length(ip_hash) = 64),
  tipo       text not null check (tipo in ('cliente', 'dueno')),
  degradado  boolean not null default false,
  creado_en  timestamptz not null default now()
);
create index registro_intentos_ip on public.registro_intentos (ip_hash, creado_en desc);

alter table public.registro_intentos enable row level security;
revoke all on public.registro_intentos from public, anon, authenticated;
grant all on public.registro_intentos to service_role;

-- Limpieza de intentos viejos (login y registro). Solo service_role.
create or replace function public.antiabuso_limpiar()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_login int;
  v_registro int;
begin
  delete from public.login_intentos where creado_en < now() - interval '30 days';
  get diagnostics v_login = row_count;
  delete from public.registro_intentos where creado_en < now() - interval '30 days';
  get diagnostics v_registro = row_count;
  return jsonb_build_object('login_intentos', v_login, 'registro_intentos', v_registro);
end;
$$;
revoke all on function public.antiabuso_limpiar() from public, anon, authenticated;
grant execute on function public.antiabuso_limpiar() to service_role;

-- ===== P5 · sql/post-junta/05-legales.sql (sha256 9b5c948d5f03) =====
-- ============================================================================
-- AntroApp — Constancia de aceptación de términos y aviso de privacidad
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Rollback: sql/post-junta/05-legales-rollback.sql
--
-- Con la bandera NEXT_PUBLIC_LEGALES encendida, el registro del cliente y la
-- primera entrada del RP piden aceptar los Términos y el Aviso de
-- privacidad (borradores en docs/legal/). Aquí queda quién aceptó qué
-- versión y cuándo. Cada quien inserta y lee SOLO lo suyo; el admin lee todo.
-- Nadie modifica ni borra (constancia). Sin datos más allá del id.
-- ============================================================================
create table public.aceptaciones_legales (
  id          uuid primary key default gen_random_uuid(),
  profile_id  uuid not null references public.profiles (id) on delete cascade,
  documento   text not null check (documento in ('terminos', 'privacidad')),
  version     text not null check (char_length(version) between 1 and 40),
  aceptado_en timestamptz not null default now(),
  unique (profile_id, documento, version)
);

alter table public.aceptaciones_legales enable row level security;
revoke all on public.aceptaciones_legales from public, anon, authenticated;
grant select, insert on public.aceptaciones_legales to authenticated;
grant all on public.aceptaciones_legales to service_role;

create policy aceptaciones_insert_propia on public.aceptaciones_legales for insert to authenticated
  with check (profile_id = (select auth.uid()));
create policy aceptaciones_select on public.aceptaciones_legales for select to authenticated
  using (profile_id = (select auth.uid()) or (select public.current_role_name()) = 'admin');
-- aceptado_en lo pone la base: no se acepta una fecha del navegador.
create or replace function public.aceptaciones_fecha_servidor()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.aceptado_en := now();
  return new;
end;
$$;
create trigger aceptaciones_fecha_servidor before insert on public.aceptaciones_legales
  for each row execute function public.aceptaciones_fecha_servidor();

commit;
