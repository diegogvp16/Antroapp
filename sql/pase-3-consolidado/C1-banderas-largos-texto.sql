-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C1 (1 de 5): banderas-largos-texto
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-3.md):
--   T1    sql/post-junta-3/00-funciones-club.sql
--   T2    sql/post-junta-3/01-largos-texto.sql
-- ANTES de pegar (solo lectura): node scripts/db/conteos-prod.mjs (consulta largos_texto): las cuatro cifras en 0.
-- Rollback: sql/pase-3-consolidado/C1-banderas-largos-texto-rollback.sql
-- Antes de aplicar, la guarda revisa que esté el bloque anterior y que este no
-- se haya aplicado ya.
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-3-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=3
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((not exists (select 1 from pg_catalog.pg_policies where schemaname = 'public' and tablename = 'reservations' and policyname = 'reservations_select_rp_own')), false) then raise exception 'Falta el pase 2 completo (bloque B9). No se aplicó nada del bloque C1.'; end if;
  if coalesce((to_regclass('public.club_funciones') is not null), false) then raise exception 'El bloque C1 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== T1 · sql/post-junta-3/00-funciones-club.sql (sha256 482b116f13f6) =====
-- ============================================================================
-- AntroApp — Banderas de funciones por antro y por grupo (noche 4, base de
-- todo post-junta-3)
-- Fecha: 2026-11-27. Rollback: sql/post-junta-3/00-funciones-club-rollback.sql
-- Prueba (dev): node scripts/dev/probar-funciones-club.mjs
-- Requiere: pase 1 (grupos, grupo_clubs, puede_ver_club, current_role_name).
--
-- Cada función nueva de post-junta-3 va detrás de una bandera, APAGADA por
-- defecto:
--   - club_funciones: el valor de un antro (activa true/false);
--   - grupo_funciones: el valor del grupo (vale para sus antros que no
--     tengan valor propio; un antro pertenece a un solo grupo);
--   - sin fila en ninguna de las dos: apagada.
-- Solo el admin las cambia (funcion_cambiar / grupo_funcion_cambiar), con
-- bitácora en funciones_cambios. Nadie toca las tablas directo por la API.
-- funcion_activa(club, clave) es la que usan las funciones de la base;
-- mis_funciones(club) es la que usa la app (solo si puede ver ese antro).
-- Catálogo fijo (check): agregar una clave = otro SQL con su rollback.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

create table public.club_funciones (
  club_id      uuid not null references public.clubs (id) on delete cascade,
  funcion      text not null check (funcion in ('pos_ventas', 'escaner_respaldo', 'antifraude', 'lista_negra',
                                                'whatsapp', 'reportes_pdf', 'inventario', 'propinas')),
  activa       boolean not null,
  cambiado_por uuid references public.profiles (id) on delete set null,
  cambiado_en  timestamptz not null default now(),
  primary key (club_id, funcion)
);

create table public.grupo_funciones (
  grupo_id     uuid not null references public.grupos (id) on delete cascade,
  funcion      text not null check (funcion in ('pos_ventas', 'escaner_respaldo', 'antifraude', 'lista_negra',
                                                'whatsapp', 'reportes_pdf', 'inventario', 'propinas')),
  activa       boolean not null,
  cambiado_por uuid references public.profiles (id) on delete set null,
  cambiado_en  timestamptz not null default now(),
  primary key (grupo_id, funcion)
);

create table public.funciones_cambios (
  id          bigint generated always as identity primary key,
  club_id     uuid references public.clubs (id) on delete cascade,
  grupo_id    uuid references public.grupos (id) on delete cascade,
  funcion     text not null,
  activa      boolean,               -- null = se quitó el valor propio (sigue al grupo)
  hecho_por   uuid references public.profiles (id) on delete set null,
  hecho_en    timestamptz not null default now(),
  check ((club_id is null) <> (grupo_id is null))
);
create index funciones_cambios_club on public.funciones_cambios (club_id, hecho_en desc);

-- Sin acceso directo por la API (en producción lo nuevo nace abierto a anon
-- y authenticated: se quita explícito). Todo pasa por las funciones.
alter table public.club_funciones enable row level security;
alter table public.grupo_funciones enable row level security;
alter table public.funciones_cambios enable row level security;
revoke all on public.club_funciones, public.grupo_funciones, public.funciones_cambios from public, anon, authenticated;
grant all on public.club_funciones, public.grupo_funciones, public.funciones_cambios to service_role;
revoke all on sequence public.funciones_cambios_id_seq from public, anon, authenticated;
grant usage, select on sequence public.funciones_cambios_id_seq to service_role;

-- Valor efectivo: el del antro, si no el de su grupo, si no apagada.
create function public.funcion_activa(p_club_id uuid, p_funcion text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select cf.activa from public.club_funciones cf where cf.club_id = p_club_id and cf.funcion = p_funcion),
    (select gf.activa from public.grupo_funciones gf
       join public.grupo_clubs gc on gc.grupo_id = gf.grupo_id
      where gc.club_id = p_club_id and gf.funcion = p_funcion),
    false);
$$;
-- Solo para otras funciones de la base (corren como su dueño).
revoke all on function public.funcion_activa(uuid, text) from public, anon, authenticated;
grant execute on function public.funcion_activa(uuid, text) to service_role;

-- Para la app: las funciones encendidas de un antro que quien llama puede ver.
-- Sin permiso (o sin sesión) devuelve vacío, no error.
create function public.mis_funciones(p_club_id uuid)
returns setof text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not coalesce(public.puede_ver_club(p_club_id), false) then
    return;
  end if;
  return query
    select f.funcion
      from unnest(array['pos_ventas', 'escaner_respaldo', 'antifraude', 'lista_negra',
                        'whatsapp', 'reportes_pdf', 'inventario', 'propinas']) as f(funcion)
     where public.funcion_activa(p_club_id, f.funcion);
end;
$$;
revoke all on function public.mis_funciones(uuid) from public, anon;
grant execute on function public.mis_funciones(uuid) to authenticated, service_role;

-- Admin: estado de todas las banderas (propio del antro, del grupo y efectivo).
create function public.funciones_estado()
returns table (club_id uuid, club_nombre text, grupo_id uuid, grupo_nombre text, funcion text,
               valor_club boolean, valor_grupo boolean, efectiva boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin puede ver las funciones en prueba.' using errcode = 'P0001';
  end if;
  return query
    select c.id, c.nombre, g.id, g.nombre, f.funcion,
           cf.activa, gf.activa, coalesce(cf.activa, gf.activa, false)
      from public.clubs c
      cross join unnest(array['pos_ventas', 'escaner_respaldo', 'antifraude', 'lista_negra',
                              'whatsapp', 'reportes_pdf', 'inventario', 'propinas']) as f(funcion)
      left join public.grupo_clubs gc on gc.club_id = c.id
      left join public.grupos g on g.id = gc.grupo_id
      left join public.club_funciones cf on cf.club_id = c.id and cf.funcion = f.funcion
      left join public.grupo_funciones gf on gf.grupo_id = g.id and gf.funcion = f.funcion
     order by c.nombre, f.funcion;
end;
$$;
revoke all on function public.funciones_estado() from public, anon;
grant execute on function public.funciones_estado() to authenticated, service_role;

-- Admin: valor propio de un antro. p_activa null = quitar el valor propio
-- (vuelve a seguir al grupo, o apagada).
create function public.funcion_cambiar(p_club_id uuid, p_funcion text, p_activa boolean)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin puede cambiar las funciones en prueba.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.clubs where id = p_club_id) then
    raise exception 'Ese antro no existe.' using errcode = 'P0001';
  end if;
  if p_funcion is null or p_funcion not in ('pos_ventas', 'escaner_respaldo', 'antifraude', 'lista_negra',
                                            'whatsapp', 'reportes_pdf', 'inventario', 'propinas') then
    raise exception 'Esa función no existe.' using errcode = 'P0001';
  end if;
  if p_activa is null then
    delete from public.club_funciones where club_id = p_club_id and funcion = p_funcion;
  else
    insert into public.club_funciones (club_id, funcion, activa, cambiado_por)
    values (p_club_id, p_funcion, p_activa, auth.uid())
    on conflict (club_id, funcion) do update
      set activa = excluded.activa, cambiado_por = excluded.cambiado_por, cambiado_en = now();
  end if;
  insert into public.funciones_cambios (club_id, funcion, activa, hecho_por)
  values (p_club_id, p_funcion, p_activa, auth.uid());
end;
$$;
revoke all on function public.funcion_cambiar(uuid, text, boolean) from public, anon;
grant execute on function public.funcion_cambiar(uuid, text, boolean) to authenticated, service_role;

create function public.grupo_funcion_cambiar(p_grupo_id uuid, p_funcion text, p_activa boolean)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin puede cambiar las funciones en prueba.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.grupos where id = p_grupo_id) then
    raise exception 'Ese grupo no existe.' using errcode = 'P0001';
  end if;
  if p_funcion is null or p_funcion not in ('pos_ventas', 'escaner_respaldo', 'antifraude', 'lista_negra',
                                            'whatsapp', 'reportes_pdf', 'inventario', 'propinas') then
    raise exception 'Esa función no existe.' using errcode = 'P0001';
  end if;
  if p_activa is null then
    delete from public.grupo_funciones where grupo_id = p_grupo_id and funcion = p_funcion;
  else
    insert into public.grupo_funciones (grupo_id, funcion, activa, cambiado_por)
    values (p_grupo_id, p_funcion, p_activa, auth.uid())
    on conflict (grupo_id, funcion) do update
      set activa = excluded.activa, cambiado_por = excluded.cambiado_por, cambiado_en = now();
  end if;
  insert into public.funciones_cambios (grupo_id, funcion, activa, hecho_por)
  values (p_grupo_id, p_funcion, p_activa, auth.uid());
end;
$$;
revoke all on function public.grupo_funcion_cambiar(uuid, text, boolean) from public, anon;
grant execute on function public.grupo_funcion_cambiar(uuid, text, boolean) to authenticated, service_role;

-- (commit propio del archivo: lo pone el bloque)

-- ===== T2 · sql/post-junta-3/01-largos-texto.sql (sha256 f348dac7eb3e) =====
-- ============================================================================
-- AntroApp — Límite de largo en los textos que controla cualquier usuario
-- Fecha: 2026-11-27 (noche 4). Rollback: sql/post-junta-3/01-largos-texto-rollback.sql
-- Prueba (dev): node scripts/dev/probar-largos-texto.mjs
--
-- Hallazgo (revisión del bloque 7, reproducido en dev con sesión de RP):
-- profiles.nombre no tiene límite y profiles_update_propio deja que cada quien
-- cambie su nombre. Un RP puso un nombre de 20,000 letras: las pantallas que
-- listan personal (caja, nómina, /grupo, reportes) lo dibujan completo y el
-- PDF del dueño tardaba minutos en armarse. Lo mismo con el nombre del
-- cliente en una reserva de cliente o de RP (la del anónimo ya tiene 2–80 por
-- el trigger del 72).
--
-- Arreglo: checks de largo, agregados NOT VALID y VALIDADOS en la misma
-- transacción (validar no bloquea escrituras). Si alguna fila vieja rebasa el
-- límite, el archivo entero falla sin dejar nada. Diagnóstico OBLIGATORIO
-- antes del pase (solo conteos): `node scripts/db/conteos-prod.mjs`, consulta
-- largos_texto, o en el SQL Editor:
--   select count(*) filter (where char_length(nombre) > 120) as nombres,
--          count(*) filter (where char_length(telefono) > 30) as telefonos
--     from public.profiles;
--   select count(*) filter (where char_length(cliente_nombre) > 120) as nombres,
--          count(*) filter (where char_length(cliente_telefono) > 30) as telefonos
--     from public.reservations;
-- Todo debe dar 0. Si no, acortar esas filas antes de aplicar este archivo.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

alter table public.profiles
  add constraint profiles_nombre_largo check (nombre is null or char_length(nombre) <= 120) not valid,
  add constraint profiles_telefono_largo check (telefono is null or char_length(telefono) <= 30) not valid;

alter table public.reservations
  add constraint reservations_cliente_nombre_largo check (cliente_nombre is null or char_length(cliente_nombre) <= 120) not valid,
  add constraint reservations_cliente_telefono_largo check (cliente_telefono is null or char_length(cliente_telefono) <= 30) not valid;

-- Validar en la misma transacción (revisión final de la noche 4): un CHECK
-- NOT VALID se evalúa en CUALQUIER update de la fila, así que una fila vieja
-- más larga que el límite ya no se podría editar (confirmar entrada, asignar
-- mesa, dar de baja). Si hay alguna, el validate falla y TODO este archivo se
-- deshace sin dejar nada a medias: correr el diagnóstico de arriba, acortar
-- esas filas y volver a correrlo. VALIDATE no bloquea escrituras.
-- Producción el 27/11/2026 (scripts/db/conteos-prod.mjs, largos_texto): 0 y 0.
alter table public.profiles validate constraint profiles_nombre_largo;
alter table public.profiles validate constraint profiles_telefono_largo;
alter table public.reservations validate constraint reservations_cliente_nombre_largo;
alter table public.reservations validate constraint reservations_cliente_telefono_largo;

-- (commit propio del archivo: lo pone el bloque)

commit;
