-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B7 (7 de 9): correos-invitaciones-importar
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-2.md):
--   Q14   sql/post-junta-2/20-correos-salida.sql
--   Q15   sql/post-junta-2/21-invitaciones.sql
--   Q16   sql/post-junta-2/22-importar-mesas.sql
--   Q17   sql/post-junta-2/23-importar-personal.sql
--   Q18   sql/post-junta-2/24-invitaciones-cupos.sql
-- ANTES de pegar (solo lectura): sql/post-junta-2/22-importar-mesas-diagnostico.sql — si devuelve filas, NO seguir.
-- Rollback: sql/pase-2-consolidado/B7-correos-invitaciones-importar-rollback.sql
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
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = '_config_normalizar')), false) then raise exception 'Falta el bloque B6. No se aplicó nada del bloque B7.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'invitacion_revisar_cupo')), false) then raise exception 'El bloque B7 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== Q14 · sql/post-junta-2/20-correos-salida.sql (sha256 ce2bd58398e8) =====
-- ============================================================================
-- AntroApp — Bandeja de salida de correos (B7, modo "archivo")
-- Fecha: 2026-11-24 (rama b-equipo, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Rollback: sql/post-junta-2/20-correos-salida-rollback.sql
--
-- Todo correo que manda la app pasa por lib/correo.ts y deja aquí una fila:
-- se haya mandado de verdad (estado 'enviado'), solo archivado (modo
-- "archivo", o vista previa / dev con un destinatario fuera de la lista
-- blanca) o con falla del proveedor ('fallido'). El admin la revisa en
-- /admin/correos. Los correos de Supabase Auth (recuperar contraseña,
-- confirmar registro) NO pasan por aquí: los manda Supabase.
--
-- Guarda datos personales (el correo del destinatario): solo la lee el admin
-- (RLS), nadie la escribe desde el navegador (sin políticas de escritura ni
-- GRANT), solo el servidor con service_role. Las filas de más de 30 días las
-- borra correos_purgar(), que llama la tarea diaria.
-- ============================================================================

create table public.correos_salida (
  id            uuid primary key default gen_random_uuid(),
  creado_en     timestamptz not null default now(),
  -- Qué correo es (p. ej. 'alerta:pico_errores'); sirve para filtrar.
  plantilla     text not null check (plantilla ~ '^[a-z0-9_:.-]{1,80}$'),
  destinatario  text not null check (char_length(destinatario) between 3 and 320 and destinatario ~ '^[^@\s]+@[^@\s]+$'),
  asunto        text not null check (char_length(asunto) between 1 and 200 and asunto !~ '[\r\n]'),
  -- Texto plano, ya sin los secretos que pidió ocultar quien lo mandó.
  cuerpo        text not null check (char_length(cuerpo) <= 20000),
  estado        text not null check (estado in ('archivado', 'enviado', 'fallido')),
  -- Por qué quedó así (modo archivo, fuera de producción, código del proveedor…).
  motivo        text check (char_length(motivo) <= 300),
  -- Entorno de Vercel que lo generó: production, preview, development o local.
  entorno       text not null check (entorno in ('production', 'preview', 'development', 'local')),
  club_id       uuid references public.clubs (id) on delete set null,
  proveedor_id  text check (char_length(proveedor_id) <= 120),
  enviado_en    timestamptz
);
create index correos_salida_creado on public.correos_salida (creado_en desc);
create index correos_salida_estado on public.correos_salida (estado, creado_en desc);

alter table public.correos_salida enable row level security;

-- Solo el admin lee. coalesce: una cuenta sin perfil, dada de baja o con
-- contraseña temporal tiene current_role_name() nulo y no pasa.
create policy correos_salida_select_admin on public.correos_salida
  for select to authenticated
  using (coalesce((select public.current_role_name()) = 'admin', false));

-- Sin políticas de insert/update/delete: desde el navegador nadie escribe.
-- GRANT explícitos (en dev la exposición automática está apagada; en
-- producción está encendida y hay que quitarla).
revoke all on public.correos_salida from public, anon, authenticated;
grant select on public.correos_salida to authenticated;
grant all on public.correos_salida to service_role;

-- Purga: borra lo de más de p_dias días (de 7 a 365). Solo el servidor.
create or replace function public.correos_purgar(p_dias integer default 30)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_borrados integer;
begin
  if not coalesce(p_dias between 7 and 365, false) then
    raise exception 'Los días a conservar van de 7 a 365.' using errcode = 'P0001';
  end if;
  delete from public.correos_salida where creado_en < now() - make_interval(days => p_dias);
  get diagnostics v_borrados = row_count;
  return v_borrados;
end;
$$;
revoke all on function public.correos_purgar(integer) from public, anon, authenticated;
grant execute on function public.correos_purgar(integer) to service_role;

-- ===== Q15 · sql/post-junta-2/21-invitaciones.sql (sha256 08541fc8e98a) =====
-- ============================================================================
-- AntroApp — Invitaciones de personal por correo (B12)
-- Fecha: 2026-11-24 (rama b-equipo, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Rollback: sql/post-junta-2/21-invitaciones-rollback.sql
-- Requiere: 20-correos-salida.sql (el correo sale por lib/correo.ts).
--
-- Flujo:
--   1. Quien invita llama invitacion_crear CON SU SESIÓN (POST
--      /api/equipo/invitar). La base decide si puede: es la misma matriz de
--      /api/admin/create-staff, pero aquí, con coalesce(…, false):
--        admin          -> gerente | staff | rp en cualquier antro
--        dueño          -> gerente | staff | rp solo en SUS antros
--        gerente, staff -> solo rp, solo en SU antro
--        cualquier otro (cliente, rp, sin perfil, dado de baja, contraseña
--        temporal, anónimo) -> nada
--      El club y el rol quedan FIJOS en la fila: al aceptar se toman de aquí,
--      nunca del formulario.
--   2. El servidor (service_role) pide el token con invitacion_emitir_token:
--      32 bytes al azar, se devuelve UNA vez y en la base solo queda su
--      sha256. Vence a las 72 h.
--   3. La persona abre /invitacion/<token>, elige su contraseña y el servidor
--      crea la cuenta de Auth (con el correo de la invitación) y llama
--      invitacion_aceptar: bloquea la fila, revisa que siga pendiente, que la
--      cuenta sea la recién creada para ESTA invitación y que no tenga
--      perfil, y crea el perfil con el rol y el club de la invitación. Un
--      solo uso.
--   Reenviar cambia el token (el anterior deja de servir) y da otras 72 h.
--   Revocar la cierra. Nada se borra.
--
-- Límites: 30 envíos (crear + reenviar) por persona por hora, 2 minutos
-- entre reenvíos de la misma invitación, 400 pendientes por antro y una sola
-- pendiente por correo y antro. Consultar y aceptar por IP los cuenta la ruta
-- pública en invitacion_intentos.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------------
create table public.invitaciones (
  id                uuid primary key default gen_random_uuid(),
  club_id           uuid not null references public.clubs (id) on delete cascade,
  rol               text not null check (rol in ('gerente', 'staff', 'rp')),
  correo            text not null check (
                      char_length(correo) between 3 and 254
                      and correo = lower(correo)
                      and correo ~ '^[^@\s,;<>"'']+@[^@\s,;<>"'']+\.[^@\s,;<>"'']+$'),
  nombre            text not null check (char_length(nombre) between 2 and 120 and nombre !~ '[\r\n\t]'),
  -- sha256 del token; el token en claro nunca se guarda. Nulo mientras no se
  -- ha emitido (recién creada o recién reenviada).
  token_hash        bytea unique check (octet_length(token_hash) = 32),
  token_emitido_en  timestamptz,
  envios            integer not null default 0 check (envios >= 0),
  invitado_por      uuid references public.profiles (id) on delete set null,
  creada_en         timestamptz not null default now(),
  expira_en         timestamptz not null default now() + interval '72 hours',
  aceptada_en       timestamptz,
  aceptada_por      uuid references public.profiles (id) on delete set null,
  revocada_en       timestamptz,
  revocada_por      uuid references public.profiles (id) on delete set null,
  check (aceptada_en is null or revocada_en is null)
);
create index invitaciones_club on public.invitaciones (club_id, creada_en desc);
create index invitaciones_club_correo on public.invitaciones (club_id, correo);

-- Bitácora de envíos: sirve para el límite por persona y por invitación.
create table public.invitacion_envios (
  id             bigint generated always as identity primary key,
  invitacion_id  uuid not null references public.invitaciones (id) on delete cascade,
  hecho_por      uuid not null,
  tipo           text not null check (tipo in ('crear', 'reenviar')),
  hecho_en       timestamptz not null default now()
);
create index invitacion_envios_por on public.invitacion_envios (hecho_por, hecho_en desc);
create index invitacion_envios_inv on public.invitacion_envios (invitacion_id, hecho_en desc);

-- Intentos de la página pública (consultar / aceptar) por IP, con la IP en
-- hash. Solo el servidor.
create table public.invitacion_intentos (
  id         bigint generated always as identity primary key,
  ip_hash    text not null check (char_length(ip_hash) = 64),
  accion     text not null check (accion in ('consultar', 'aceptar')),
  creado_en  timestamptz not null default now()
);
create index invitacion_intentos_ip on public.invitacion_intentos (ip_hash, accion, creado_en desc);

alter table public.invitaciones enable row level security;
alter table public.invitacion_envios enable row level security;
alter table public.invitacion_intentos enable row level security;

-- ---------------------------------------------------------------------------
-- 2. ¿Puede la sesión actual invitar (o reenviar / revocar) este rol en este
--    antro? Único punto de la matriz. Siempre true o false, nunca NULL.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_puede(p_club_id uuid, p_rol text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  -- Nulo para cuenta sin perfil, dada de baja o con contraseña temporal.
  v_rol  text := public.current_role_name();
  v_club uuid;
begin
  if auth.uid() is null or v_rol is null or p_club_id is null
     or not coalesce(p_rol in ('gerente', 'staff', 'rp'), false) then
    return false;
  end if;
  if v_rol = 'admin' then
    return exists (select 1 from public.clubs c where c.id = p_club_id);
  end if;
  if v_rol = 'dueno' then
    return coalesce(public.club_es_dueno(p_club_id), false);
  end if;
  if v_rol in ('gerente', 'staff') then
    select p.club_id into v_club
    from public.profiles p
    where p.id = auth.uid() and p.activo is not false;
    return coalesce(p_rol = 'rp' and v_club = p_club_id, false);
  end if;
  return false;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. RLS: cada quien ve las invitaciones que podría gestionar. Escritura
--    solo por funciones (restrictivas en false por si alguien agrega una
--    permisiva después).
-- ---------------------------------------------------------------------------
create policy invitaciones_select on public.invitaciones
  for select to authenticated
  using (coalesce((select public.invitacion_puede(invitaciones.club_id, invitaciones.rol)), false));
create policy invitaciones_restrictiva_insert on public.invitaciones as restrictive for insert to public with check (false);
create policy invitaciones_restrictiva_update on public.invitaciones as restrictive for update to public using (false);
create policy invitaciones_restrictiva_delete on public.invitaciones as restrictive for delete to public using (false);

-- GRANT explícitos. token_hash NO se expone: select por columnas.
revoke all on public.invitaciones from public, anon, authenticated;
grant select (id, club_id, rol, correo, nombre, token_emitido_en, envios, invitado_por,
              creada_en, expira_en, aceptada_en, aceptada_por, revocada_en, revocada_por)
  on public.invitaciones to authenticated;
grant all on public.invitaciones to service_role;

revoke all on public.invitacion_envios from public, anon, authenticated;
grant all on public.invitacion_envios to service_role;
revoke all on public.invitacion_intentos from public, anon, authenticated;
grant all on public.invitacion_intentos to service_role;

-- ---------------------------------------------------------------------------
-- 4. Crear (con la sesión de quien invita). Devuelve solo el id: el token lo
--    emite el servidor, así quien invita nunca lo ve.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_crear(p_club_id uuid, p_rol text, p_correo text, p_nombre text)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_correo text := lower(btrim(coalesce(p_correo, '')));
  v_nombre text := btrim(regexp_replace(coalesce(p_nombre, ''), '\s+', ' ', 'g'));
  v_id     uuid;
begin
  if not coalesce(p_rol in ('gerente', 'staff', 'rp'), false) then
    raise exception 'Solo se puede invitar como gerente, staff o RP.' using errcode = 'P0001';
  end if;
  if not coalesce(public.invitacion_puede(p_club_id, p_rol), false) then
    raise exception 'No puedes invitar a alguien con ese rol en este antro.' using errcode = 'P0001';
  end if;
  if not coalesce(char_length(v_correo) between 3 and 254
                  and v_correo ~ '^[^@\s,;<>"'']+@[^@\s,;<>"'']+\.[^@\s,;<>"'']+$', false) then
    raise exception 'Revisa el correo: no parece válido.' using errcode = 'P0001';
  end if;
  if not coalesce(char_length(v_nombre) between 2 and 120, false) then
    raise exception 'Escribe el nombre (de 2 a 120 letras).' using errcode = 'P0001';
  end if;

  -- Candados: uno por persona (límite por hora) y uno por antro + correo
  -- (una sola pendiente), para que dos envíos simultáneos no pasen los dos.
  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitacion:' || p_club_id::text || ':' || v_correo, 0));

  if (select count(*) from public.invitacion_envios e
      where e.hecho_por = v_uid and e.hecho_en > now() - interval '1 hour') >= 30 then
    raise exception 'Llegaste al límite de 30 invitaciones por hora. Intenta más tarde.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.invitaciones i
      where i.club_id = p_club_id and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) >= 400 then
    raise exception 'Este antro ya tiene 400 invitaciones pendientes. Revoca o espera a que venzan.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.invitaciones i
             where i.club_id = p_club_id and i.correo = v_correo
               and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) then
    raise exception 'Ya hay una invitación pendiente para ese correo. Puedes reenviarla.' using errcode = 'P0001';
  end if;

  insert into public.invitaciones (club_id, rol, correo, nombre, invitado_por)
  values (p_club_id, p_rol, v_correo, v_nombre, v_uid)
  returning id into v_id;
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo) values (v_id, v_uid, 'crear');
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Reenviar (con la sesión de quien reenvía): invalida el token anterior y
--    da otras 72 h. Sirve también para una vencida. El servidor emite
--    después el token nuevo.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_reenviar(p_id uuid)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v     public.invitaciones%rowtype;
begin
  select * into v from public.invitaciones where id = p_id for update;
  -- Sin permiso o inexistente: el mismo mensaje (no revela invitaciones ajenas).
  if not found or not coalesce(public.invitacion_puede(v.club_id, v.rol), false) then
    raise exception 'No encontramos esa invitación.' using errcode = 'P0001';
  end if;
  if v.aceptada_en is not null then
    raise exception 'Esa invitación ya se aceptó.' using errcode = 'P0001';
  end if;
  if v.revocada_en is not null then
    raise exception 'Esa invitación está revocada. Crea una nueva.' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  if (select count(*) from public.invitacion_envios e
      where e.hecho_por = v_uid and e.hecho_en > now() - interval '1 hour') >= 30 then
    raise exception 'Llegaste al límite de 30 invitaciones por hora. Intenta más tarde.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.invitacion_envios e
             where e.invitacion_id = v.id and e.hecho_en > now() - interval '2 minutes') then
    raise exception 'Acabas de enviarla. Espera un par de minutos antes de reenviarla.' using errcode = 'P0001';
  end if;
  -- Una vencida no se revive si ya hay otra pendiente para el mismo correo.
  if exists (select 1 from public.invitaciones i
             where i.id <> v.id and i.club_id = v.club_id and i.correo = v.correo
               and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) then
    raise exception 'Ya hay otra invitación pendiente para ese correo.' using errcode = 'P0001';
  end if;

  update public.invitaciones
     set token_hash = null, token_emitido_en = null, expira_en = now() + interval '72 hours'
   where id = v.id;
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo) values (v.id, v_uid, 'reenviar');
  return v.id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Revocar (con la sesión). Una aceptada ya no se revoca: a esa persona se
--    le da de baja en Equipo.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_revocar(p_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v public.invitaciones%rowtype;
begin
  select * into v from public.invitaciones where id = p_id for update;
  if not found or not coalesce(public.invitacion_puede(v.club_id, v.rol), false) then
    raise exception 'No encontramos esa invitación.' using errcode = 'P0001';
  end if;
  if v.aceptada_en is not null then
    raise exception 'Esa invitación ya se aceptó: si ya no trabaja aquí, dala de baja en Equipo.' using errcode = 'P0001';
  end if;
  if v.revocada_en is not null then
    raise exception 'Esa invitación ya estaba revocada.' using errcode = 'P0001';
  end if;
  update public.invitaciones set revocada_en = now(), revocada_por = auth.uid() where id = v.id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Emitir el token (solo el servidor, justo después de crear o reenviar).
--    Solo funciona sobre una pendiente SIN token: no sirve para sacar un
--    segundo token de una invitación ya enviada.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_emitir_token(p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v       public.invitaciones%rowtype;
  v_token text;
begin
  select * into v from public.invitaciones where id = p_id for update;
  if not found or v.aceptada_en is not null or v.revocada_en is not null
     or v.expira_en <= now() or v.token_hash is not null then
    raise exception 'La invitación no está lista para enviarse.' using errcode = 'P0001';
  end if;
  -- 32 bytes de dos UUID v4 (generador criptográfico de Postgres), sin
  -- depender de pgcrypto. El token son 64 caracteres hexadecimales.
  v_token := encode(sha256(uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid())), 'hex');
  update public.invitaciones
     set token_hash = sha256(convert_to(v_token, 'UTF8')), token_emitido_en = now(), envios = envios + 1
   where id = v.id;
  return v_token;
end;
$$;

-- Estado legible de una fila (para consultar y para el servidor).
create or replace function public.invitacion_estado(p_aceptada timestamptz, p_revocada timestamptz, p_expira timestamptz)
returns text
language sql
stable
set search_path = ''
as $$
  select case
    when p_aceptada is not null then 'aceptada'
    when p_revocada is not null then 'revocada'
    when p_expira <= now() then 'vencida'
    else 'pendiente'
  end;
$$;

-- ---------------------------------------------------------------------------
-- 8. Consultar por token (solo el servidor; la ruta pública cuenta intentos
--    por IP). Sin token_hash ni ids de personas.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_consultar(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  select jsonb_build_object(
           'id', i.id,
           'estado', public.invitacion_estado(i.aceptada_en, i.revocada_en, i.expira_en),
           'correo', i.correo,
           'nombre', i.nombre,
           'rol', i.rol,
           'club_id', i.club_id,
           'club_nombre', c.nombre,
           'expira_en', i.expira_en)
    into v
  from public.invitaciones i
  join public.clubs c on c.id = i.club_id
  where i.token_hash = sha256(convert_to(p_token, 'UTF8'));
  return v;
end;
$$;

-- ---------------------------------------------------------------------------
-- 9. Aceptar (solo el servidor, después de crear la cuenta de Auth). Todo en
--    una transacción: perfil con el rol y club DE LA INVITACIÓN y la marca de
--    aceptada. Si algo no cuadra, error y el servidor borra la cuenta nueva.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_aceptar(p_token text, p_user_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v        public.invitaciones%rowtype;
  v_correo text;
  v_creado timestamptz;
  v_meta   jsonb;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' or p_user_id is null then
    raise exception 'Esta invitación no existe o ya no sirve.' using errcode = 'P0001';
  end if;
  select * into v from public.invitaciones
  where token_hash = sha256(convert_to(p_token, 'UTF8'))
  for update;
  if not found then
    raise exception 'Esta invitación no existe o ya no sirve.' using errcode = 'P0001';
  end if;
  if v.aceptada_en is not null then
    raise exception 'Esta invitación ya se usó. Inicia sesión con tu correo.' using errcode = 'P0001';
  end if;
  if v.revocada_en is not null then
    raise exception 'Esta invitación fue cancelada. Pide una nueva a quien te invitó.' using errcode = 'P0001';
  end if;
  if v.expira_en <= now() then
    raise exception 'Esta invitación venció. Pide que te la reenvíen.' using errcode = 'P0001';
  end if;

  -- La cuenta tiene que ser la que el servidor acaba de crear PARA esta
  -- invitación: mismo correo, marcada con su id y de hace menos de 10
  -- minutos. Nunca se liga una cuenta que ya existía.
  select lower(u.email), u.created_at, coalesce(u.raw_app_meta_data, '{}'::jsonb)
    into v_correo, v_creado, v_meta
  from auth.users u where u.id = p_user_id;
  if not found or v_correo is distinct from v.correo
     or v_creado < now() - interval '10 minutes'
     or (v_meta ->> 'invitacion_id') is distinct from v.id::text then
    raise exception 'La cuenta no corresponde a esta invitación.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.profiles p where p.id = p_user_id) then
    raise exception 'La cuenta no corresponde a esta invitación.' using errcode = 'P0001';
  end if;

  insert into public.profiles (id, nombre, role, club_id, activo)
  values (p_user_id, v.nombre, v.rol, v.club_id, true);
  update public.invitaciones set aceptada_en = now(), aceptada_por = p_user_id where id = v.id;
  return jsonb_build_object('rol', v.rol, 'club_id', v.club_id, 'correo', v.correo);
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. Limpieza (tarea diaria): intentos de más de 7 días y envíos de más de
--     30. Las invitaciones se conservan (son la bitácora de quién invitó a
--     quién).
-- ---------------------------------------------------------------------------
create or replace function public.invitaciones_limpiar()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_intentos integer;
  v_envios   integer;
begin
  delete from public.invitacion_intentos where creado_en < now() - interval '7 days';
  get diagnostics v_intentos = row_count;
  delete from public.invitacion_envios where hecho_en < now() - interval '30 days';
  get diagnostics v_envios = row_count;
  return jsonb_build_object('intentos', v_intentos, 'envios', v_envios);
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. Permisos de ejecución
-- ---------------------------------------------------------------------------
revoke all on function public.invitacion_puede(uuid, text) from public, anon;
grant execute on function public.invitacion_puede(uuid, text) to authenticated, service_role;

revoke all on function public.invitacion_crear(uuid, text, text, text) from public, anon;
grant execute on function public.invitacion_crear(uuid, text, text, text) to authenticated, service_role;
revoke all on function public.invitacion_reenviar(uuid) from public, anon;
grant execute on function public.invitacion_reenviar(uuid) to authenticated, service_role;
revoke all on function public.invitacion_revocar(uuid) from public, anon;
grant execute on function public.invitacion_revocar(uuid) to authenticated, service_role;

revoke all on function public.invitacion_estado(timestamptz, timestamptz, timestamptz) from public, anon;
grant execute on function public.invitacion_estado(timestamptz, timestamptz, timestamptz) to authenticated, service_role;

-- Solo el servidor.
revoke all on function public.invitacion_emitir_token(uuid) from public, anon, authenticated;
grant execute on function public.invitacion_emitir_token(uuid) to service_role;
revoke all on function public.invitacion_consultar(text) from public, anon, authenticated;
grant execute on function public.invitacion_consultar(text) to service_role;
revoke all on function public.invitacion_aceptar(text, uuid) from public, anon, authenticated;
grant execute on function public.invitacion_aceptar(text, uuid) to service_role;
revoke all on function public.invitaciones_limpiar() from public, anon, authenticated;
grant execute on function public.invitaciones_limpiar() to service_role;

notify pgrst, 'reload schema';

-- ===== Q16 · sql/post-junta-2/22-importar-mesas.sql (sha256 8ec634ae51bd) =====
-- ============================================================================
-- AntroApp — Importar mesas desde un CSV a un antro existente (B1a)
-- Fecha: 2026-11-25 (rama b-equipo, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Rollback: sql/post-junta-2/22-importar-mesas-rollback.sql
-- ANTES, en producción: sql/post-junta-2/22-importar-mesas-diagnostico.sql
--   (solo lectura). Si devuelve filas, hay mesas repetidas en algún antro y
--   el índice no se puede crear: este archivo se detiene con un aviso claro
--   y no cambia nada. Hay que renombrar (no borrar: puede haber reservas o
--   caja apuntando a ellas) las repetidas y volver a correrlo.
--
-- 1. Índice único por antro y nombre de mesa, sin importar mayúsculas ni
--    espacios de las orillas: (club_id, lower(btrim(numero))). Hoy se podían
--    crear dos mesas «5» en el mismo antro.
-- 2. mesas_importar(p_club_id, p_filas): alta o actualización de capacidad
--    por nombre, TODO O NADA, máximo 300 filas y 300 mesas por antro. Solo
--    el dueño de ese antro y el admin: la misma regla que la RLS de
--    club_tables (club_tables_insert_dueno). Nunca borra ni renombra: las
--    reservas, la caja y los consumos apuntan a las mesas.
--
-- La función autoriza con coalesce(…, false): una cuenta sin perfil, dada de
-- baja o con contraseña temporal (current_role_name() nulo) no pasa. No usa
-- current_club_id(), que falla si un dueño tiene dos antros: usa
-- club_es_dueno(p_club_id).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Índice único (con aviso si hay repetidas)
-- ---------------------------------------------------------------------------
do $$
declare
  v_grupos integer;
begin
  select count(*) into v_grupos
  from (select 1 from public.club_tables
        group by club_id, lower(btrim(numero)) having count(*) > 1) d;
  if v_grupos > 0 then
    raise exception 'Hay % nombres de mesa repetidos dentro de un mismo antro. Corre 22-importar-mesas-diagnostico.sql, renombra las repetidas y vuelve a intentar. No se cambió nada.', v_grupos;
  end if;
end;
$$;

create unique index club_tables_numero_unico on public.club_tables (club_id, lower(btrim(numero)));

-- ---------------------------------------------------------------------------
-- 2. Importar
--    p_filas: [ { linea?: int, numero: text, capacidad: int } ]
--    linea es solo para el mensaje de error («Línea 7: …»); si no viene, se
--    usa la posición. Devuelve { creadas, actualizadas, iguales, total }.
-- ---------------------------------------------------------------------------
create or replace function public.mesas_importar(p_club_id uuid, p_filas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_rol        text := public.current_role_name();
  v_fila       jsonb;
  v_pos        integer := 0;
  v_linea      integer;
  v_numero     text;
  v_cap        jsonb;
  v_claves     text[] := '{}';
  v_numeros    text[] := '{}';
  v_caps       integer[] := '{}';
  v_existentes integer;
  v_nuevas     integer;
  v_creadas    integer;
  v_cambiadas  integer;
begin
  if auth.uid() is null or p_club_id is null
     or not coalesce(v_rol = 'admin' or public.club_es_dueno(p_club_id), false) then
    raise exception 'Solo el dueño del antro o el admin pueden importar mesas.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.clubs c where c.id = p_club_id) then
    raise exception 'El antro no existe.' using errcode = 'P0001';
  end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then
    raise exception 'No viene ninguna mesa.' using errcode = 'P0001';
  end if;
  if jsonb_array_length(p_filas) > 300 then
    raise exception 'Máximo 300 mesas por importación (vienen %).', jsonb_array_length(p_filas) using errcode = 'P0001';
  end if;

  -- Una importación a la vez por antro (dos pestañas a la vez no se pisan).
  perform pg_advisory_xact_lock(hashtextextended('mesas_importar:' || p_club_id::text, 0));

  -- Se valida TODO antes de escribir nada.
  for v_fila in select value from jsonb_array_elements(p_filas) loop
    v_pos := v_pos + 1;
    v_linea := case when jsonb_typeof(v_fila -> 'linea') = 'number'
                     and (v_fila ->> 'linea') ~ '^\d{1,6}$' then (v_fila ->> 'linea')::integer
                    else v_pos end;
    if jsonb_typeof(v_fila) <> 'object' then
      raise exception 'Línea %: la fila no es válida.', v_linea using errcode = 'P0001';
    end if;
    v_numero := btrim(coalesce(v_fila ->> 'numero', ''));
    if not coalesce(char_length(v_numero) between 1 and 30 and v_numero !~ '[\r\n\t]', false) then
      raise exception 'Línea %: el nombre de la mesa va de 1 a 30 caracteres.', v_linea using errcode = 'P0001';
    end if;
    v_cap := v_fila -> 'capacidad';
    if not coalesce(jsonb_typeof(v_cap) = 'number' and (v_cap #>> '{}') ~ '^\d{1,3}$'
                    and (v_cap #>> '{}')::integer between 1 and 100, false) then
      raise exception 'Línea %: la capacidad es un número entero de 1 a 100.', v_linea using errcode = 'P0001';
    end if;
    if lower(v_numero) = any (v_claves) then
      raise exception 'Línea %: la mesa «%» viene repetida en el archivo.', v_linea, v_numero using errcode = 'P0001';
    end if;
    v_claves := v_claves || lower(v_numero);
    v_numeros := v_numeros || v_numero;
    v_caps := v_caps || (v_cap #>> '{}')::integer;
  end loop;

  select count(*) into v_existentes from public.club_tables t where t.club_id = p_club_id;
  select count(*) into v_nuevas
  from unnest(v_claves) k
  where not exists (select 1 from public.club_tables t where t.club_id = p_club_id and lower(btrim(t.numero)) = k);
  if v_existentes + v_nuevas > 300 then
    raise exception 'El antro quedaría con % mesas; el máximo es 300.', v_existentes + v_nuevas using errcode = 'P0001';
  end if;

  -- Alta o cambio de capacidad. A una mesa que ya existe NO se le cambia el
  -- nombre (se queda como estaba escrito); las que no vienen no se tocan.
  with escritas as (
    insert into public.club_tables (club_id, numero, capacidad)
    select p_club_id, n, c from unnest(v_numeros, v_caps) as x(n, c)
    on conflict (club_id, lower(btrim(numero)))
    do update set capacidad = excluded.capacidad
      where public.club_tables.capacidad is distinct from excluded.capacidad
    returning (xmax = 0) as nueva
  )
  select count(*) filter (where nueva), count(*) filter (where not nueva)
    into v_creadas, v_cambiadas
  from escritas;

  return jsonb_build_object(
    'creadas', v_creadas,
    'actualizadas', v_cambiadas,
    'iguales', cardinality(v_numeros) - v_creadas - v_cambiadas,
    'total', v_existentes + v_creadas);
end;
$$;

revoke all on function public.mesas_importar(uuid, jsonb) from public, anon;
grant execute on function public.mesas_importar(uuid, jsonb) to authenticated, service_role;

notify pgrst, 'reload schema';

-- ===== Q17 · sql/post-junta-2/23-importar-personal.sql (sha256 15129f090c48) =====
-- ============================================================================
-- AntroApp — RPs y staff en lote desde un CSV: invitaciones en lote (B1b)
-- Fecha: 2026-11-25 (rama b-equipo, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Rollback: sql/post-junta-2/23-importar-personal-rollback.sql
-- Requiere: 20-correos-salida.sql y 21-invitaciones.sql.
--
-- Decisión: la alta masiva NO crea cuentas con contraseña temporal; crea
-- INVITACIONES de B12 en lote. Así:
--   - es todo o nada de verdad: una sola transacción de Postgres, sin
--     cuentas de Auth creadas a medias que luego haya que borrar;
--   - nadie maneja contraseñas ajenas: cada persona elige la suya al
--     aceptar, con el enlace (un solo uso, vence a las 72 h);
--   - el rol y el antro quedan fijos en la invitación, con la misma matriz
--     de create-staff (invitacion_puede, siempre con coalesce);
--   - revocar, reenviar y la lista de Equipo ya funcionan para ellas.
--
-- Qué agrega:
--   1. invitaciones.telefono (opcional, 10 dígitos) e invitaciones.lote_id.
--      Al aceptar, el teléfono pasa al perfil.
--   2. invitacion_lotes: bitácora de cada importación (quién, cuándo,
--      cuántas). Su id es la clave de idempotencia que manda la pantalla:
--      si la respuesta se pierde y se reintenta, no se duplica nada.
--   3. invitaciones_importar(p_club_id, p_rol, p_lote_id, p_filas): con la
--      SESIÓN de quien importa. Valida TODO antes de escribir; un error en
--      cualquier fila («Línea N: …») y no se guarda ninguna.
--      Límites: 400 filas por lote, 5 lotes por persona por hora, 400
--      pendientes por antro (contando las del lote) y una sola pendiente
--      por correo y antro. No acepta un correo que ya es del equipo de ESE
--      antro (no dice nada de otros antros: no sirve para averiguar quién
--      tiene cuenta en la plataforma).
--   4. invitaciones_emitir_tokens_lote(p_lote_id): solo el servidor; emite
--      los tokens de todas las invitaciones del lote en una llamada (la
--      base guarda solo su sha256) y los devuelve UNA vez.
--   5. invitacion_aceptar: igual que en el 21, más el teléfono al perfil.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Bitácora de lotes y columnas nuevas
-- ---------------------------------------------------------------------------
create table public.invitacion_lotes (
  id         uuid primary key,
  club_id    uuid not null references public.clubs (id) on delete cascade,
  rol        text not null check (rol in ('gerente', 'staff', 'rp')),
  hecho_por  uuid references public.profiles (id) on delete set null,
  hecho_en   timestamptz not null default now(),
  total      integer not null check (total between 1 and 400)
);
create index invitacion_lotes_por on public.invitacion_lotes (hecho_por, hecho_en desc);
create index invitacion_lotes_club on public.invitacion_lotes (club_id, hecho_en desc);

alter table public.invitaciones
  add column telefono text check (telefono ~ '^[0-9]{10}$'),
  add column lote_id  uuid references public.invitacion_lotes (id) on delete set null;
create index invitaciones_lote on public.invitaciones (lote_id) where lote_id is not null;

alter table public.invitacion_lotes enable row level security;

create policy invitacion_lotes_select on public.invitacion_lotes
  for select to authenticated
  using (coalesce((select public.invitacion_puede(invitacion_lotes.club_id, invitacion_lotes.rol)), false));
create policy invitacion_lotes_restrictiva_insert on public.invitacion_lotes as restrictive for insert to public with check (false);
create policy invitacion_lotes_restrictiva_update on public.invitacion_lotes as restrictive for update to public using (false);
create policy invitacion_lotes_restrictiva_delete on public.invitacion_lotes as restrictive for delete to public using (false);

revoke all on public.invitacion_lotes from public, anon, authenticated;
grant select on public.invitacion_lotes to authenticated;
grant all on public.invitacion_lotes to service_role;

-- Las columnas nuevas, legibles para quien ya ve la invitación (la RLS de
-- invitaciones no cambia). token_hash sigue sin exponerse.
grant select (telefono, lote_id) on public.invitaciones to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Teléfono mexicano a 10 dígitos. Nulo si viene vacío O si no es válido
--    (quien llama distingue: texto con algo y resultado nulo = inválido).
--    Acepta espacios, guiones, paréntesis, puntos y +52 / 52 / 521.
-- ---------------------------------------------------------------------------
create or replace function public.telefono_mx_10(p text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when d ~ '^[0-9]{10}$' then d
    when d ~ '^52[0-9]{10}$' then substr(d, 3)
    when d ~ '^521[0-9]{10}$' then substr(d, 4)
  end
  from (select regexp_replace(coalesce(p, ''), '[[:space:]().+-]', '', 'g') as d) x;
$$;

-- ---------------------------------------------------------------------------
-- 3. Importar (con la sesión de quien importa)
--    p_filas: [ { linea?: int, nombre: text, correo: text, telefono?: text } ]
--    Devuelve { lote_id, creadas, repetido }.
-- ---------------------------------------------------------------------------
create or replace function public.invitaciones_importar(p_club_id uuid, p_rol text, p_lote_id uuid, p_filas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := auth.uid();
  v_lote     public.invitacion_lotes%rowtype;
  v_fila     jsonb;
  v_pos      integer := 0;
  v_linea    integer;
  v_nombre   text;
  v_correo   text;
  v_tel      text;
  v_lineas   integer[] := '{}';
  v_nombres  text[] := '{}';
  v_correos  text[] := '{}';
  v_tels     text[] := '{}';
  v_n        integer;
  v_choque   integer;
begin
  if not coalesce(p_rol in ('gerente', 'staff', 'rp'), false) then
    raise exception 'Solo se puede invitar como gerente, staff o RP.' using errcode = 'P0001';
  end if;
  if not coalesce(public.invitacion_puede(p_club_id, p_rol), false) then
    raise exception 'No puedes invitar a alguien con ese rol en este antro.' using errcode = 'P0001';
  end if;
  if p_lote_id is null then
    raise exception 'Falta la clave de la importación.' using errcode = 'P0001';
  end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then
    raise exception 'No viene ninguna persona.' using errcode = 'P0001';
  end if;
  v_n := jsonb_array_length(p_filas);
  if v_n > 400 then
    raise exception 'Máximo 400 personas por importación (vienen %).', v_n using errcode = 'P0001';
  end if;

  -- Mismo candado por persona que invitacion_crear, más uno por lote.
  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitacion_lote:' || p_lote_id::text, 0));

  -- Idempotencia: el mismo lote reintentado devuelve lo que ya se guardó.
  select * into v_lote from public.invitacion_lotes where id = p_lote_id;
  if found then
    if v_lote.hecho_por is distinct from v_uid or v_lote.club_id <> p_club_id or v_lote.rol <> p_rol then
      raise exception 'Esa clave de importación ya se usó. Vuelve a revisar la lista.' using errcode = 'P0001';
    end if;
    return jsonb_build_object('lote_id', v_lote.id, 'creadas', v_lote.total, 'repetido', true);
  end if;

  if (select count(*) from public.invitacion_lotes l
      where l.hecho_por = v_uid and l.hecho_en > now() - interval '1 hour') >= 5 then
    raise exception 'Llegaste al límite de 5 importaciones por hora. Intenta más tarde.' using errcode = 'P0001';
  end if;

  -- Se valida TODO antes de escribir.
  for v_fila in select value from jsonb_array_elements(p_filas) loop
    v_pos := v_pos + 1;
    v_linea := case when jsonb_typeof(v_fila -> 'linea') = 'number'
                     and (v_fila ->> 'linea') ~ '^\d{1,6}$' then (v_fila ->> 'linea')::integer
                    else v_pos end;
    if jsonb_typeof(v_fila) <> 'object' then
      raise exception 'Línea %: la fila no es válida.', v_linea using errcode = 'P0001';
    end if;
    v_nombre := btrim(regexp_replace(coalesce(v_fila ->> 'nombre', ''), '\s+', ' ', 'g'));
    if not coalesce(char_length(v_nombre) between 2 and 120, false) then
      raise exception 'Línea %: el nombre va de 2 a 120 letras.', v_linea using errcode = 'P0001';
    end if;
    v_correo := lower(btrim(coalesce(v_fila ->> 'correo', '')));
    if not coalesce(char_length(v_correo) between 3 and 254
                    and v_correo ~ '^[^@\s,;<>"'']+@[^@\s,;<>"'']+\.[^@\s,;<>"'']+$', false) then
      raise exception 'Línea %: revisa el correo, no parece válido.', v_linea using errcode = 'P0001';
    end if;
    v_tel := public.telefono_mx_10(v_fila ->> 'telefono');
    if v_tel is null and btrim(coalesce(v_fila ->> 'telefono', '')) <> '' then
      raise exception 'Línea %: el teléfono debe tener 10 dígitos.', v_linea using errcode = 'P0001';
    end if;
    if v_correo = any (v_correos) then
      raise exception 'Línea %: el correo % viene repetido en la lista.', v_linea, v_correo using errcode = 'P0001';
    end if;
    v_lineas := v_lineas || v_linea;
    v_nombres := v_nombres || v_nombre;
    v_correos := v_correos || v_correo;
    v_tels := v_tels || v_tel;
  end loop;

  -- Un candado por antro + correo, el mismo de invitacion_crear: una
  -- invitación suelta al mismo correo, al mismo tiempo, no pasa doble.
  perform pg_advisory_xact_lock(hashtextextended('invitacion:' || p_club_id::text || ':' || c, 0))
  from unnest(v_correos) c order by c;

  if (select count(*) from public.invitaciones i
      where i.club_id = p_club_id and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) + v_n > 400 then
    raise exception 'El antro pasaría de 400 invitaciones pendientes. Revoca algunas o importa menos a la vez.' using errcode = 'P0001';
  end if;

  select x.l into v_choque
  from unnest(v_lineas, v_correos) as x(l, c)
  where exists (select 1 from public.invitaciones i
                where i.club_id = p_club_id and i.correo = x.c
                  and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now())
  order by x.l limit 1;
  if v_choque is not null then
    raise exception 'Línea %: ya hay una invitación pendiente para ese correo. Puedes reenviarla desde Equipo.', v_choque using errcode = 'P0001';
  end if;

  -- Ya es del equipo de ESTE antro (o es su dueño). Solo este antro: no se
  -- revela si el correo tiene cuenta en otro lado.
  select x.l into v_choque
  from unnest(v_lineas, v_correos) as x(l, c)
  where exists (select 1 from auth.users u
                join public.profiles p on p.id = u.id
                where lower(u.email) = x.c
                  and (p.club_id = p_club_id
                       or exists (select 1 from public.clubs cl where cl.id = p_club_id and cl.dueno_id = u.id)))
  order by x.l limit 1;
  if v_choque is not null then
    raise exception 'Línea %: ese correo ya es del equipo de este antro.', v_choque using errcode = 'P0001';
  end if;

  insert into public.invitacion_lotes (id, club_id, rol, hecho_por, total)
  values (p_lote_id, p_club_id, p_rol, v_uid, v_n);

  insert into public.invitaciones (club_id, rol, correo, nombre, telefono, invitado_por, lote_id)
  select p_club_id, p_rol, x.c, x.n, x.t, v_uid, p_lote_id
  from unnest(v_correos, v_nombres, v_tels) as x(c, n, t);

  return jsonb_build_object('lote_id', p_lote_id, 'creadas', v_n, 'repetido', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Emitir los tokens de un lote (solo el servidor, justo después de
--    importar). Solo las pendientes SIN token: no sirve para sacar otra vez
--    los enlaces de un lote ya emitido (para eso está «Reenviar»).
--    Devuelve [ { id, token } ].
-- ---------------------------------------------------------------------------
create or replace function public.invitaciones_emitir_tokens_lote(p_lote_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id     uuid;
  v_token  text;
  v_salida jsonb := '[]'::jsonb;
begin
  for v_id in
    select i.id from public.invitaciones i
    where i.lote_id = p_lote_id and i.aceptada_en is null and i.revocada_en is null
      and i.expira_en > now() and i.token_hash is null
    order by i.creada_en, i.id
    for update
  loop
    v_token := encode(sha256(uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid())), 'hex');
    update public.invitaciones
       set token_hash = sha256(convert_to(v_token, 'UTF8')), token_emitido_en = now(), envios = envios + 1
     where id = v_id;
    v_salida := v_salida || jsonb_build_object('id', v_id, 'token', v_token);
  end loop;
  return v_salida;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Aceptar: el mismo del 21, y el teléfono de la invitación pasa al perfil.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_aceptar(p_token text, p_user_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v        public.invitaciones%rowtype;
  v_correo text;
  v_creado timestamptz;
  v_meta   jsonb;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' or p_user_id is null then
    raise exception 'Esta invitación no existe o ya no sirve.' using errcode = 'P0001';
  end if;
  select * into v from public.invitaciones
  where token_hash = sha256(convert_to(p_token, 'UTF8'))
  for update;
  if not found then
    raise exception 'Esta invitación no existe o ya no sirve.' using errcode = 'P0001';
  end if;
  if v.aceptada_en is not null then
    raise exception 'Esta invitación ya se usó. Inicia sesión con tu correo.' using errcode = 'P0001';
  end if;
  if v.revocada_en is not null then
    raise exception 'Esta invitación fue cancelada. Pide una nueva a quien te invitó.' using errcode = 'P0001';
  end if;
  if v.expira_en <= now() then
    raise exception 'Esta invitación venció. Pide que te la reenvíen.' using errcode = 'P0001';
  end if;

  select lower(u.email), u.created_at, coalesce(u.raw_app_meta_data, '{}'::jsonb)
    into v_correo, v_creado, v_meta
  from auth.users u where u.id = p_user_id;
  if not found or v_correo is distinct from v.correo
     or v_creado < now() - interval '10 minutes'
     or (v_meta ->> 'invitacion_id') is distinct from v.id::text then
    raise exception 'La cuenta no corresponde a esta invitación.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.profiles p where p.id = p_user_id) then
    raise exception 'La cuenta no corresponde a esta invitación.' using errcode = 'P0001';
  end if;

  insert into public.profiles (id, nombre, telefono, role, club_id, activo)
  values (p_user_id, v.nombre, v.telefono, v.rol, v.club_id, true);
  update public.invitaciones set aceptada_en = now(), aceptada_por = p_user_id where id = v.id;
  return jsonb_build_object('rol', v.rol, 'club_id', v.club_id, 'correo', v.correo);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Permisos de ejecución
-- ---------------------------------------------------------------------------
revoke all on function public.telefono_mx_10(text) from public, anon;
grant execute on function public.telefono_mx_10(text) to authenticated, service_role;

revoke all on function public.invitaciones_importar(uuid, text, uuid, jsonb) from public, anon;
grant execute on function public.invitaciones_importar(uuid, text, uuid, jsonb) to authenticated, service_role;

revoke all on function public.invitaciones_emitir_tokens_lote(uuid) from public, anon, authenticated;
grant execute on function public.invitaciones_emitir_tokens_lote(uuid) to service_role;

revoke all on function public.invitacion_aceptar(text, uuid) from public, anon, authenticated;
grant execute on function public.invitacion_aceptar(text, uuid) to service_role;

notify pgrst, 'reload schema';

-- ===== Q18 · sql/post-junta-2/24-invitaciones-cupos.sql (sha256 832253bb3df6) =====
-- ============================================================================
-- AntroApp — Cupos de invitaciones (sueltas + lote), antro sin verificar,
-- revocar con límite y «volver a sacar los enlaces» de un lote (B12 / B1b)
-- Fecha: 2026-11-25 (rama b-equipo, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Rollback: sql/post-junta-2/24-invitaciones-cupos-rollback.sql
-- Requiere: 21-invitaciones.sql y 23-importar-personal.sql.
--
-- Arregla lo que encontró la revisión del carril:
--   1. Los lotes no contaban para el límite de 30 por persona por hora (solo
--      contaba invitacion_envios y el lote no escribía ahí). Ahora TODO envío
--      deja una fila en invitacion_envios (crear, reenviar, lote, relote) y
--      un solo punto, invitacion_revisar_cupo, aplica los topes:
--        - sueltas (crear + reenviar): 30 por persona por hora (como antes);
--        - todo junto (sueltas + lote + volver a sacar): 400 por persona por
--          hora y 1,000 por persona por día;
--        - por antro, todo junto y de quien sea: 800 por día;
--        - antro SIN verificar (estado_verificacion <> 'verificado'), salvo
--          el admin: 20 por día para el antro y 20 por día para la persona,
--          sumando todos sus antros sin verificar (un segundo antro en
--          borrador no da cupo nuevo). Así quien se registra solo en
--          /dueno/signup no puede usar la plataforma para mandar correos en
--          masa a direcciones cualquiera.
--      Revocar ya no libera cupo (el cupo cuenta envíos, no pendientes) y
--      además tiene su propio límite: 150 por persona por hora.
--   2. invitacion_reenviar no tomaba el candado de antro + correo: una
--      reenviada y una nueva al mismo correo, a la vez, podían quedar las dos
--      pendientes. Ahora lo toma, en el mismo orden que crear e importar
--      (persona → antro → correo).
--   3. Si la respuesta del lote se perdía, no había cómo recuperar los
--      enlaces sin reenviar uno por uno (30 por hora). Nuevo
--      invitaciones_reemitir_lote: solo quien importó, dentro de 24 h, hasta
--      3 veces por lote; cambia los tokens de las pendientes del lote (los
--      anteriores dejan de servir) y el servidor los vuelve a emitir y a
--      mandar. Cuenta como envíos de lote (no de las 30 sueltas).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Bitácora: tipos nuevos y marca de reemisión en el lote
-- ---------------------------------------------------------------------------
alter table public.invitacion_envios drop constraint invitacion_envios_tipo_check;
alter table public.invitacion_envios
  add constraint invitacion_envios_tipo_check
  check (tipo in ('crear', 'reenviar', 'lote', 'relote', 'revocar'));

alter table public.invitacion_lotes
  add column reemisiones  integer not null default 0 check (reemisiones between 0 and 3),
  add column reemitido_en timestamptz;

-- ---------------------------------------------------------------------------
-- 2. Un solo punto para los cupos. Interna: la llaman las funciones de
--    invitar, ya autorizadas y con sus candados tomados. Lanza el aviso.
--    p_n: cuántas invitaciones salen; p_suelta: crear/reenviar (cuentan
--    también contra las 30 sueltas por hora).
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_revisar_cupo(p_club_id uuid, p_n integer, p_suelta boolean)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := auth.uid();
  v_rol        text := public.current_role_name();
  v_verificado boolean;
begin
  if v_uid is null or p_club_id is null or not coalesce(p_n >= 1, false) then
    raise exception 'No puedes invitar a alguien con ese rol en este antro.' using errcode = 'P0001';
  end if;

  if coalesce(p_suelta, true)
     and (select count(*) from public.invitacion_envios e
          where e.hecho_por = v_uid and e.tipo in ('crear', 'reenviar')
            and e.hecho_en > now() - interval '1 hour') + p_n > 30 then
    raise exception 'Llegaste al límite de 30 invitaciones por hora. Intenta más tarde.' using errcode = 'P0001';
  end if;

  if (select count(*) from public.invitacion_envios e
      where e.hecho_por = v_uid and e.tipo <> 'revocar'
        and e.hecho_en > now() - interval '1 hour') + p_n > 400 then
    raise exception 'Llegaste al límite de 400 invitaciones por hora (sueltas y en lote). Intenta más tarde.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.invitacion_envios e
      where e.hecho_por = v_uid and e.tipo <> 'revocar'
        and e.hecho_en > now() - interval '24 hours') + p_n > 1000 then
    raise exception 'Llegaste al límite de 1,000 invitaciones por día. Intenta mañana.' using errcode = 'P0001';
  end if;

  select coalesce(c.estado_verificacion = 'verificado', false) into v_verificado
  from public.clubs c where c.id = p_club_id;
  v_verificado := coalesce(v_verificado, false);

  if v_verificado or v_rol = 'admin' then
    if (select count(*) from public.invitacion_envios e
        join public.invitaciones i on i.id = e.invitacion_id
        where i.club_id = p_club_id and e.tipo <> 'revocar'
          and e.hecho_en > now() - interval '24 hours') + p_n > 800 then
      raise exception 'Este antro llegó al límite de 800 invitaciones por día. Intenta mañana.' using errcode = 'P0001';
    end if;
  else
    if (select count(*) from public.invitacion_envios e
        join public.invitaciones i on i.id = e.invitacion_id
        where i.club_id = p_club_id and e.tipo <> 'revocar'
          and e.hecho_en > now() - interval '24 hours') + p_n > 20
       or (select count(*) from public.invitacion_envios e
           join public.invitaciones i on i.id = e.invitacion_id
           join public.clubs c on c.id = i.club_id
           where e.hecho_por = v_uid and e.tipo <> 'revocar'
             and c.estado_verificacion is distinct from 'verificado'
             and e.hecho_en > now() - interval '24 hours') + p_n > 20 then
      raise exception 'Mientras el antro no esté verificado se pueden mandar hasta 20 invitaciones al día. Termina la verificación en el panel del dueño.' using errcode = 'P0001';
    end if;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Crear: igual que en el 21, con el candado de antro y el cupo común.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_crear(p_club_id uuid, p_rol text, p_correo text, p_nombre text)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_correo text := lower(btrim(coalesce(p_correo, '')));
  v_nombre text := btrim(regexp_replace(coalesce(p_nombre, ''), '\s+', ' ', 'g'));
  v_id     uuid;
begin
  if not coalesce(p_rol in ('gerente', 'staff', 'rp'), false) then
    raise exception 'Solo se puede invitar como gerente, staff o RP.' using errcode = 'P0001';
  end if;
  if not coalesce(public.invitacion_puede(p_club_id, p_rol), false) then
    raise exception 'No puedes invitar a alguien con ese rol en este antro.' using errcode = 'P0001';
  end if;
  if not coalesce(char_length(v_correo) between 3 and 254
                  and v_correo ~ '^[^@\s,;<>"'']+@[^@\s,;<>"'']+\.[^@\s,;<>"'']+$', false) then
    raise exception 'Revisa el correo: no parece válido.' using errcode = 'P0001';
  end if;
  if not coalesce(char_length(v_nombre) between 2 and 120, false) then
    raise exception 'Escribe el nombre (de 2 a 120 letras).' using errcode = 'P0001';
  end if;

  -- Candados, siempre en este orden: persona → antro → antro + correo.
  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitar_club:' || p_club_id::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitacion:' || p_club_id::text || ':' || v_correo, 0));

  perform public.invitacion_revisar_cupo(p_club_id, 1, true);
  if (select count(*) from public.invitaciones i
      where i.club_id = p_club_id and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) >= 400 then
    raise exception 'Este antro ya tiene 400 invitaciones pendientes. Revoca o espera a que venzan.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.invitaciones i
             where i.club_id = p_club_id and i.correo = v_correo
               and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) then
    raise exception 'Ya hay una invitación pendiente para ese correo. Puedes reenviarla.' using errcode = 'P0001';
  end if;

  insert into public.invitaciones (club_id, rol, correo, nombre, invitado_por)
  values (p_club_id, p_rol, v_correo, v_nombre, v_uid)
  returning id into v_id;
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo) values (v_id, v_uid, 'crear');
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Reenviar: igual que en el 21, más el candado de antro + correo (la
--    carrera con una invitación nueva al mismo correo) y el cupo común.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_reenviar(p_id uuid)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v     public.invitaciones%rowtype;
begin
  select * into v from public.invitaciones where id = p_id for update;
  -- Sin permiso o inexistente: el mismo mensaje (no revela invitaciones ajenas).
  if not found or not coalesce(public.invitacion_puede(v.club_id, v.rol), false) then
    raise exception 'No encontramos esa invitación.' using errcode = 'P0001';
  end if;
  if v.aceptada_en is not null then
    raise exception 'Esa invitación ya se aceptó.' using errcode = 'P0001';
  end if;
  if v.revocada_en is not null then
    raise exception 'Esa invitación está revocada. Crea una nueva.' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitar_club:' || v.club_id::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitacion:' || v.club_id::text || ':' || v.correo, 0));

  perform public.invitacion_revisar_cupo(v.club_id, 1, true);
  if exists (select 1 from public.invitacion_envios e
             where e.invitacion_id = v.id and e.tipo <> 'revocar'
               and e.hecho_en > now() - interval '2 minutes') then
    raise exception 'Acabas de enviarla. Espera un par de minutos antes de reenviarla.' using errcode = 'P0001';
  end if;
  -- Una vencida no se revive si ya hay otra pendiente para el mismo correo.
  if exists (select 1 from public.invitaciones i
             where i.id <> v.id and i.club_id = v.club_id and i.correo = v.correo
               and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) then
    raise exception 'Ya hay otra invitación pendiente para ese correo.' using errcode = 'P0001';
  end if;

  update public.invitaciones
     set token_hash = null, token_emitido_en = null, expira_en = now() + interval '72 hours'
   where id = v.id;
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo) values (v.id, v_uid, 'reenviar');
  return v.id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Revocar: igual que en el 21, con límite de 150 por persona por hora y
--    su fila en la bitácora.
-- ---------------------------------------------------------------------------
create or replace function public.invitacion_revocar(p_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v     public.invitaciones%rowtype;
begin
  select * into v from public.invitaciones where id = p_id for update;
  if not found or not coalesce(public.invitacion_puede(v.club_id, v.rol), false) then
    raise exception 'No encontramos esa invitación.' using errcode = 'P0001';
  end if;
  if v.aceptada_en is not null then
    raise exception 'Esa invitación ya se aceptó: si ya no trabaja aquí, dala de baja en Equipo.' using errcode = 'P0001';
  end if;
  if v.revocada_en is not null then
    raise exception 'Esa invitación ya estaba revocada.' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  if (select count(*) from public.invitacion_envios e
      where e.hecho_por = v_uid and e.tipo = 'revocar'
        and e.hecho_en > now() - interval '1 hour') >= 150 then
    raise exception 'Llegaste al límite de 150 invitaciones revocadas por hora. Intenta más tarde.' using errcode = 'P0001';
  end if;

  update public.invitaciones set revocada_en = now(), revocada_por = v_uid where id = v.id;
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo) values (v.id, v_uid, 'revocar');
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Importar: igual que en el 23, con el candado de antro, el cupo común
--    (el lote entero cuenta) y una fila 'lote' por invitación en la bitácora.
-- ---------------------------------------------------------------------------
create or replace function public.invitaciones_importar(p_club_id uuid, p_rol text, p_lote_id uuid, p_filas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := auth.uid();
  v_lote     public.invitacion_lotes%rowtype;
  v_fila     jsonb;
  v_pos      integer := 0;
  v_linea    integer;
  v_nombre   text;
  v_correo   text;
  v_tel      text;
  v_lineas   integer[] := '{}';
  v_nombres  text[] := '{}';
  v_correos  text[] := '{}';
  v_tels     text[] := '{}';
  v_n        integer;
  v_choque   integer;
begin
  if not coalesce(p_rol in ('gerente', 'staff', 'rp'), false) then
    raise exception 'Solo se puede invitar como gerente, staff o RP.' using errcode = 'P0001';
  end if;
  if not coalesce(public.invitacion_puede(p_club_id, p_rol), false) then
    raise exception 'No puedes invitar a alguien con ese rol en este antro.' using errcode = 'P0001';
  end if;
  if p_lote_id is null then
    raise exception 'Falta la clave de la importación.' using errcode = 'P0001';
  end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then
    raise exception 'No viene ninguna persona.' using errcode = 'P0001';
  end if;
  v_n := jsonb_array_length(p_filas);
  if v_n > 400 then
    raise exception 'Máximo 400 personas por importación (vienen %).', v_n using errcode = 'P0001';
  end if;

  -- Candados: persona → lote → antro → (después) antro + correo.
  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitacion_lote:' || p_lote_id::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitar_club:' || p_club_id::text, 0));

  -- Idempotencia: el mismo lote reintentado devuelve lo que ya se guardó.
  select * into v_lote from public.invitacion_lotes where id = p_lote_id;
  if found then
    if v_lote.hecho_por is distinct from v_uid or v_lote.club_id <> p_club_id or v_lote.rol <> p_rol then
      raise exception 'Esa clave de importación ya se usó. Vuelve a revisar la lista.' using errcode = 'P0001';
    end if;
    return jsonb_build_object('lote_id', v_lote.id, 'creadas', v_lote.total, 'repetido', true);
  end if;

  if (select count(*) from public.invitacion_lotes l
      where l.hecho_por = v_uid and l.hecho_en > now() - interval '1 hour') >= 5 then
    raise exception 'Llegaste al límite de 5 importaciones por hora. Intenta más tarde.' using errcode = 'P0001';
  end if;
  -- El lote entero cuenta para los cupos por persona y por antro.
  perform public.invitacion_revisar_cupo(p_club_id, v_n, false);

  -- Se valida TODO antes de escribir.
  for v_fila in select value from jsonb_array_elements(p_filas) loop
    v_pos := v_pos + 1;
    v_linea := case when jsonb_typeof(v_fila -> 'linea') = 'number'
                     and (v_fila ->> 'linea') ~ '^\d{1,6}$' then (v_fila ->> 'linea')::integer
                    else v_pos end;
    if jsonb_typeof(v_fila) <> 'object' then
      raise exception 'Línea %: la fila no es válida.', v_linea using errcode = 'P0001';
    end if;
    v_nombre := btrim(regexp_replace(coalesce(v_fila ->> 'nombre', ''), '\s+', ' ', 'g'));
    if not coalesce(char_length(v_nombre) between 2 and 120, false) then
      raise exception 'Línea %: el nombre va de 2 a 120 letras.', v_linea using errcode = 'P0001';
    end if;
    v_correo := lower(btrim(coalesce(v_fila ->> 'correo', '')));
    if not coalesce(char_length(v_correo) between 3 and 254
                    and v_correo ~ '^[^@\s,;<>"'']+@[^@\s,;<>"'']+\.[^@\s,;<>"'']+$', false) then
      raise exception 'Línea %: revisa el correo, no parece válido.', v_linea using errcode = 'P0001';
    end if;
    v_tel := public.telefono_mx_10(v_fila ->> 'telefono');
    if v_tel is null and btrim(coalesce(v_fila ->> 'telefono', '')) <> '' then
      raise exception 'Línea %: el teléfono debe tener 10 dígitos.', v_linea using errcode = 'P0001';
    end if;
    if v_correo = any (v_correos) then
      raise exception 'Línea %: el correo % viene repetido en la lista.', v_linea, v_correo using errcode = 'P0001';
    end if;
    v_lineas := v_lineas || v_linea;
    v_nombres := v_nombres || v_nombre;
    v_correos := v_correos || v_correo;
    v_tels := v_tels || v_tel;
  end loop;

  -- Un candado por antro + correo, el mismo de invitacion_crear y de
  -- invitacion_reenviar: una invitación suelta al mismo correo, al mismo
  -- tiempo, no pasa doble.
  perform pg_advisory_xact_lock(hashtextextended('invitacion:' || p_club_id::text || ':' || c, 0))
  from unnest(v_correos) c order by c;

  if (select count(*) from public.invitaciones i
      where i.club_id = p_club_id and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()) + v_n > 400 then
    raise exception 'El antro pasaría de 400 invitaciones pendientes. Revoca algunas o importa menos a la vez.' using errcode = 'P0001';
  end if;

  select x.l into v_choque
  from unnest(v_lineas, v_correos) as x(l, c)
  where exists (select 1 from public.invitaciones i
                where i.club_id = p_club_id and i.correo = x.c
                  and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now())
  order by x.l limit 1;
  if v_choque is not null then
    raise exception 'Línea %: ya hay una invitación pendiente para ese correo. Puedes reenviarla desde Equipo.', v_choque using errcode = 'P0001';
  end if;

  -- Ya es del equipo de ESTE antro (o es su dueño). Solo este antro: no se
  -- revela si el correo tiene cuenta en otro lado.
  select x.l into v_choque
  from unnest(v_lineas, v_correos) as x(l, c)
  where exists (select 1 from auth.users u
                join public.profiles p on p.id = u.id
                where lower(u.email) = x.c
                  and (p.club_id = p_club_id
                       or exists (select 1 from public.clubs cl where cl.id = p_club_id and cl.dueno_id = u.id)))
  order by x.l limit 1;
  if v_choque is not null then
    raise exception 'Línea %: ese correo ya es del equipo de este antro.', v_choque using errcode = 'P0001';
  end if;

  insert into public.invitacion_lotes (id, club_id, rol, hecho_por, total)
  values (p_lote_id, p_club_id, p_rol, v_uid, v_n);

  with nuevas as (
    insert into public.invitaciones (club_id, rol, correo, nombre, telefono, invitado_por, lote_id)
    select p_club_id, p_rol, x.c, x.n, x.t, v_uid, p_lote_id
    from unnest(v_correos, v_nombres, v_tels) as x(c, n, t)
    returning id
  )
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo)
  select nuevas.id, v_uid, 'lote' from nuevas;

  return jsonb_build_object('lote_id', p_lote_id, 'creadas', v_n, 'repetido', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Volver a sacar los enlaces de un lote (con la sesión de quien lo
--    importó). Para cuando la respuesta del lote se perdió o fallaron los
--    tokens: limpia el token de las pendientes del lote (los enlaces
--    anteriores dejan de servir) y el servidor los vuelve a emitir con
--    invitaciones_emitir_tokens_lote y a mandar. Solo quien importó, dentro
--    de 24 h, hasta 3 veces por lote, y cuenta para los cupos (no para las
--    30 sueltas). No alarga el vencimiento.
--    Devuelve { lote_id, pendientes, reemisiones }.
-- ---------------------------------------------------------------------------
create or replace function public.invitaciones_reemitir_lote(p_lote_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_lote public.invitacion_lotes%rowtype;
  v_ids  uuid[];
  v_n    integer;
begin
  select * into v_lote from public.invitacion_lotes where id = p_lote_id for update;
  -- Inexistente, de otra persona o sin permiso: el mismo mensaje.
  if not found or v_uid is null or v_lote.hecho_por is distinct from v_uid
     or not coalesce(public.invitacion_puede(v_lote.club_id, v_lote.rol), false) then
    raise exception 'No encontramos esa importación.' using errcode = 'P0001';
  end if;
  if v_lote.hecho_en < now() - interval '24 hours' then
    raise exception 'Esa importación tiene más de 24 horas: usa «Reenviar» en cada invitación.' using errcode = 'P0001';
  end if;
  if v_lote.reemisiones >= 3 then
    raise exception 'Ya sacaste los enlaces de esta importación 3 veces. Usa «Reenviar» en cada invitación.' using errcode = 'P0001';
  end if;

  select coalesce(array_agg(i.id order by i.id), '{}') into v_ids
  from (select i.id from public.invitaciones i
        where i.lote_id = p_lote_id and i.aceptada_en is null and i.revocada_en is null and i.expira_en > now()
        order by i.id
        for update) i;
  v_n := coalesce(array_length(v_ids, 1), 0);
  if v_n = 0 then
    raise exception 'No queda ninguna invitación pendiente en esa importación.' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('invitar:' || v_uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('invitar_club:' || v_lote.club_id::text, 0));
  perform public.invitacion_revisar_cupo(v_lote.club_id, v_n, false);

  update public.invitaciones set token_hash = null, token_emitido_en = null where id = any (v_ids);
  insert into public.invitacion_envios (invitacion_id, hecho_por, tipo)
  select x, v_uid, 'relote' from unnest(v_ids) x;
  update public.invitacion_lotes set reemisiones = reemisiones + 1, reemitido_en = now() where id = p_lote_id;

  return jsonb_build_object('lote_id', p_lote_id, 'pendientes', v_n, 'reemisiones', v_lote.reemisiones + 1);
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. Permisos de ejecución
-- ---------------------------------------------------------------------------
-- Interna: solo la llaman las funciones de arriba (que son del dueño de las
-- funciones). Nadie desde la API.
revoke all on function public.invitacion_revisar_cupo(uuid, integer, boolean) from public, anon, authenticated, service_role;

revoke all on function public.invitacion_crear(uuid, text, text, text) from public, anon;
grant execute on function public.invitacion_crear(uuid, text, text, text) to authenticated, service_role;
revoke all on function public.invitacion_reenviar(uuid) from public, anon;
grant execute on function public.invitacion_reenviar(uuid) to authenticated, service_role;
revoke all on function public.invitacion_revocar(uuid) from public, anon;
grant execute on function public.invitacion_revocar(uuid) to authenticated, service_role;
revoke all on function public.invitaciones_importar(uuid, text, uuid, jsonb) from public, anon;
grant execute on function public.invitaciones_importar(uuid, text, uuid, jsonb) to authenticated, service_role;
revoke all on function public.invitaciones_reemitir_lote(uuid) from public, anon;
grant execute on function public.invitaciones_reemitir_lote(uuid) to authenticated, service_role;


notify pgrst, 'reload schema';

commit;
