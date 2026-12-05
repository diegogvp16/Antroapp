-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C2 (2 de 5): pos-escaner-antifraude
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-3.md):
--   T4    sql/post-junta-3/10-pos-ventas.sql
--   T5    sql/post-junta-3/20-escaner-respaldo.sql
--   T6    sql/post-junta-3/30-antifraude-rps.sql
-- Rollback: sql/pase-3-consolidado/C2-pos-escaner-antifraude-rollback.sql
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
  if not coalesce((to_regclass('public.club_funciones') is not null), false) then raise exception 'Falta el bloque C1. No se aplicó nada del bloque C2.'; end if;
  if coalesce((to_regclass('public.fraude_reglas') is not null), false) then raise exception 'El bloque C2 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== T4 · sql/post-junta-3/10-pos-ventas.sql (sha256 d7d639d6a680) =====
-- ============================================================================
-- AntroApp — Ventas del POS: importar, ligar a mesa y cuenta, y conciliar
-- con la caja (noche 4, bloque 1, rama n4-pos)
-- Fecha: 2026-11-27 (revisión 2). Estado: APLICADO Y PROBADO EN DEV. En
-- producción NO.
-- Rollback: sql/post-junta-3/10-pos-ventas-rollback.sql
-- Pruebas (dev): node scripts/dev/probar-pos.mjs y probar-pos-carga.mjs
-- Requiere: sql/post-junta-3/00-funciones-club.sql (bandera pos_ventas) y la
-- caja por mesa (caja_noches, mesa_sesiones, mesa_cuentas, caja_consumos).
--
-- Qué hace:
--   - pos_mapeos: mapeos de columnas guardados por antro (nombre + config).
--   - pos_importaciones: una fila por archivo importado (hash SHA-256 del
--     archivo: el mismo archivo no entra dos veces).
--   - pos_importacion_lineas: qué llaves de línea trajo cada archivo
--     (también las que se saltaron por repetidas). Deshacer un archivo
--     conserva las líneas que también trae otro archivo vigente.
--   - pos_ventas: una fila por línea de venta del POS, con su llave
--     (clave): la misma línea no entra dos veces aunque venga en otro
--     archivo. Ligada (o no) a mesa, noche, sesión y cuenta de la caja.
--   - Funciones para preparar (vista previa), importar (todo o nada),
--     deshacer, asignar o quitar cuenta, volver a ligar, conciliar por
--     noche y administrar los mapeos.
--
-- Lo que NO hace, a propósito: no crea caja_consumos ni toca totales de
-- caja, comisiones ni nómina. Las ventas del POS son un registro aparte,
-- solo para comparar. Si la caja se borra (limpieza de demo o de pruebas),
-- las ventas se quedan y solo pierden la liga (on delete set null).
--
-- Rendimiento: la validación y la liga son por conjuntos (una consulta para
-- todas las líneas), no línea por línea: 5,000 líneas en un antro de 50
-- mesas caben con holgura en los 8 s de statement_timeout de authenticated
-- (medido: scripts/dev/probar-pos-carga.mjs).
--
-- Quién: admin, dueño del antro, dueño del grupo del antro y gerente del
-- antro (activos, sin contraseña temporal). El staff puro, RP y cliente no.
-- Todo detrás de la bandera pos_ventas del antro (apagada por defecto).
-- Nadie toca las tablas directo por la API: solo por estas funciones.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

-- ----------------------------------------------------------------------------
-- 1. Tablas
-- ----------------------------------------------------------------------------
create table public.pos_mapeos (
  id              uuid primary key default gen_random_uuid(),
  club_id         uuid not null references public.clubs (id) on delete cascade,
  nombre          text not null check (char_length(btrim(nombre)) between 1 and 60),
  config          jsonb not null check (jsonb_typeof(config) = 'object' and pg_column_size(config) <= 8000),
  creado_por      uuid references public.profiles (id) on delete set null,
  creado_en       timestamptz not null default now(),
  actualizado_por uuid references public.profiles (id) on delete set null,
  actualizado_en  timestamptz not null default now()
);
create unique index pos_mapeos_nombre on public.pos_mapeos (club_id, lower(btrim(nombre)));

create table public.pos_importaciones (
  id                uuid primary key default gen_random_uuid(),
  club_id           uuid not null references public.clubs (id) on delete cascade,
  archivo_nombre    text not null check (char_length(archivo_nombre) between 1 and 200),
  archivo_hash      text not null check (archivo_hash ~ '^[0-9a-f]{64}$'),
  formato           text not null check (formato in ('csv', 'xlsx')),
  mapeo_id          uuid references public.pos_mapeos (id) on delete set null,
  lineas_archivo    int not null check (lineas_archivo >= 0),
  lineas_nuevas     int not null check (lineas_nuevas >= 0),
  lineas_repetidas  int not null check (lineas_repetidas >= 0),
  total_centavos    bigint not null,           -- suma de las líneas nuevas
  noches            date[] not null default '{}',  -- noches de las ventas del archivo
  importado_por     uuid references public.profiles (id) on delete set null,
  importado_en      timestamptz not null default now(),
  deshecha_por      uuid references public.profiles (id) on delete set null,
  deshecha_en       timestamptz,
  motivo_deshacer   text check (char_length(motivo_deshacer) <= 300),
  check ((deshecha_en is null) = (motivo_deshacer is null))
);
-- El mismo archivo no se importa dos veces (salvo que se haya deshecho).
create unique index pos_importaciones_hash on public.pos_importaciones (club_id, archivo_hash) where deshecha_en is null;
create index pos_importaciones_club on public.pos_importaciones (club_id, importado_en desc);

-- Llaves que trajo cada archivo (nuevas y repetidas). Al deshacer un
-- archivo, una línea que también trae otro archivo vigente pasa a ese.
create table public.pos_importacion_lineas (
  importacion_id  uuid not null references public.pos_importaciones (id) on delete cascade,
  club_id         uuid not null references public.clubs (id) on delete cascade,
  clave           text not null check (clave ~ '^[0-9a-f]{64}$'),
  primary key (importacion_id, clave)
);
create index pos_importacion_lineas_clave on public.pos_importacion_lineas (club_id, clave);

create table public.pos_ventas (
  id                        uuid primary key default gen_random_uuid(),
  club_id                   uuid not null references public.clubs (id) on delete cascade,
  importacion_id            uuid not null references public.pos_importaciones (id) on delete cascade,
  linea                     int not null check (linea >= 1),
  clave                     text not null check (clave ~ '^[0-9a-f]{64}$'),
  ticket                    text not null check (char_length(ticket) between 1 and 60),
  fecha_hora_local          timestamp not null,     -- como viene en el archivo (hora del antro)
  fecha_hora                timestamptz not null,   -- el mismo instante con la zona del antro
  fecha_operacion           date not null,          -- noche (corte 08:00, como club_fecha_operacion)
  mesa_texto                text check (char_length(mesa_texto) <= 60),
  cuenta_texto              text check (char_length(cuenta_texto) <= 60),
  producto                  text not null check (char_length(producto) between 1 and 120),
  cantidad                  numeric(12, 3) not null,
  precio_unitario_centavos  bigint check (precio_unitario_centavos between -100000000 and 100000000),
  total_centavos            bigint not null check (total_centavos between -100000000 and 100000000),
  metodo_pago               text check (char_length(metodo_pago) <= 40),
  mesero                    text check (char_length(mesero) <= 80),
  -- Ligas con la caja: si la caja se borra (limpieza de demo o de pruebas),
  -- la venta se queda y solo pierde la liga (pos_ventas_caja_borrada).
  mesa_id                   uuid references public.club_tables (id) on delete set null,
  noche_id                  uuid references public.caja_noches (id) on delete set null,
  sesion_id                 uuid references public.mesa_sesiones (id) on delete set null,
  cuenta_id                 uuid references public.mesa_cuentas (id) on delete set null,
  liga                      text not null check (liga in ('auto', 'manual', 'ninguna')),
  estado_liga               text not null check (estado_liga in (
                              'ligada', 'varias_cuentas', 'varias_sesiones', 'sin_cuenta', 'sin_sesion',
                              'sin_noche', 'mesa_desconocida', 'mesa_ambigua', 'sin_mesa', 'desligada',
                              'caja_borrada')),
  ligada_por                uuid references public.profiles (id) on delete set null,
  ligada_en                 timestamptz,
  check ((cuenta_id is not null) = (estado_liga = 'ligada')),
  check ((liga = 'ninguna') = (cuenta_id is null))
);
-- La misma línea no entra dos veces en el antro.
create unique index pos_ventas_clave on public.pos_ventas (club_id, clave);
create index pos_ventas_noche on public.pos_ventas (club_id, fecha_operacion);
create index pos_ventas_importacion on public.pos_ventas (importacion_id);
create index pos_ventas_cuenta on public.pos_ventas (cuenta_id) where cuenta_id is not null;
create index pos_ventas_sesion on public.pos_ventas (sesion_id) where sesion_id is not null;
create index pos_ventas_noche_id on public.pos_ventas (noche_id) where noche_id is not null;

-- Cuando la caja borra la cuenta, el «on delete set null» deja la venta sin
-- cuenta: aquí se marca como «caja_borrada» (sin liga) para que los check
-- de arriba sigan valiendo. Corre antes de los check.
create function public.pos_ventas_caja_borrada()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.cuenta_id is not null and new.cuenta_id is null and new.estado_liga = 'ligada' then
    new.estado_liga := 'caja_borrada';
    new.liga := 'ninguna';
    new.ligada_por := null;
    new.ligada_en := null;
  end if;
  return new;
end;
$$;
revoke all on function public.pos_ventas_caja_borrada() from public, anon, authenticated;
create trigger pos_ventas_caja_borrada before update on public.pos_ventas
  for each row execute function public.pos_ventas_caja_borrada();

-- Sin acceso directo por la API (en producción lo nuevo nace abierto a anon
-- y authenticated: se quita explícito). Todo pasa por las funciones.
alter table public.pos_mapeos enable row level security;
alter table public.pos_importaciones enable row level security;
alter table public.pos_importacion_lineas enable row level security;
alter table public.pos_ventas enable row level security;
revoke all on public.pos_mapeos, public.pos_importaciones, public.pos_importacion_lineas, public.pos_ventas
  from public, anon, authenticated;
grant all on public.pos_mapeos, public.pos_importaciones, public.pos_importacion_lineas, public.pos_ventas to service_role;


-- ----------------------------------------------------------------------------
-- 2. Ayudantes internos (solo los llaman otras funciones de la base)
-- ----------------------------------------------------------------------------

-- ¿Quien llama puede usar las ventas del POS de este antro? Admin, dueño,
-- dueño del grupo o gerente del antro, con perfil activo y sin contraseña
-- temporal (current_role_name() nulo = no).
create function public.pos_puede_usar(p_club_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or p_club_id is null or public.current_role_name() is null then
    return false;
  end if;
  return coalesce(public.es_gerente_o_dueno(p_club_id), false)
      or coalesce(public.club_es_dueno_grupo(p_club_id), false);
end;
$$;
revoke all on function public.pos_puede_usar(uuid) from public, anon, authenticated;
grant execute on function public.pos_puede_usar(uuid) to service_role;

-- Autoriza (primero) y revisa la bandera del antro. Lanza el aviso si no.
create function public.pos_exigir(p_club_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce(public.pos_puede_usar(p_club_id), false) then
    raise exception 'Solo el gerente, el dueño o el admin de este antro pueden usar las ventas del POS.' using errcode = 'P0001';
  end if;
  if not coalesce(public.funcion_activa(p_club_id, 'pos_ventas'), false) then
    raise exception 'Esta función no está activa para este antro.' using errcode = 'P0001';
  end if;
end;
$$;
revoke all on function public.pos_exigir(uuid) from public, anon, authenticated;
grant execute on function public.pos_exigir(uuid) to service_role;

-- Llave de mesa tolerante: minúsculas, sin espacios de más, sin «mesa»,
-- «mesa no.», «no.», «#» ni «m» delante de un número, y sin ceros a la
-- izquierda («Mesa 05» = «5», «M-12» no se toca). Se usa solo si el texto
-- exacto (sin mayúsculas ni orillas) no encuentra mesa.
create function public.pos_clave_mesa(p text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(
    regexp_replace(
      regexp_replace(
        regexp_replace(
          regexp_replace(lower(btrim(coalesce(p, ''))), '\s+', ' ', 'g'),
          '^(mesa(\s*no\.?)?|no\.|#)\s*', ''),
        '^m\s*(?=\d)', ''),
      '^0+(?=\d)', ''),
    '');
$$;
revoke all on function public.pos_clave_mesa(text) from public, anon, authenticated;
grant execute on function public.pos_clave_mesa(text) to service_role;

-- Valida y normaliza las líneas que manda la pantalla. TODO o NADA: la
-- primera línea mala (en orden del archivo) detiene todo con «Línea N: …».
-- p_lineas: [ { linea, ticket, fecha_hora: 'AAAA-MM-DDTHH:MM[:SS]' (hora del
--   antro), mesa?, cuenta?, producto, cantidad?, precio_unitario_centavos?,
--   total_centavos, metodo_pago?, mesero?, cuenta_id? (asignación a mano) } ]
-- La llave (o_clave) sale de los campos de la venta más la ocurrencia:
-- dos líneas idénticas del mismo archivo son dos ventas (1.ª y 2.ª), y la
-- misma línea en otro archivo da la misma llave.
-- Todo por conjuntos (sin bucle por línea).
create function public.pos_leer_lineas(p_club_id uuid, p_lineas jsonb)
returns table (o_linea int, o_ticket text, o_local timestamp, o_instante timestamptz, o_fecha date,
               o_mesa text, o_cuenta text, o_producto text, o_cantidad numeric, o_precio bigint,
               o_total bigint, o_metodo text, o_mesero text, o_cuenta_id uuid, o_clave text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_zona   text;
  v_max    timestamp;
  v_error  text;
begin
  select c.zona_horaria into v_zona from public.clubs c where c.id = p_club_id;
  if v_zona is null then
    raise exception 'Ese antro no existe.' using errcode = 'P0001';
  end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'El archivo no trae ventas.' using errcode = 'P0001';
  end if;
  if jsonb_array_length(p_lineas) > 5000 then
    raise exception 'Máximo 5,000 líneas por importación (vienen %). Parte el archivo por noche.', jsonb_array_length(p_lineas) using errcode = 'P0001';
  end if;
  v_max := (now() at time zone v_zona) + interval '1 day';

  -- Primera línea con problema (las condiciones del CASE van en orden: un
  -- cast solo se evalúa si las anteriores ya revisaron el texto).
  with e as (
    select x.pos, x.v,
           case when jsonb_typeof(x.v) = 'object' and (x.v ->> 'linea') ~ '^[0-9]{1,7}$'
                     and jsonb_typeof(x.v -> 'linea') = 'number' then (x.v ->> 'linea')::int end as n
      from jsonb_array_elements(p_lineas) with ordinality as x(v, pos)
  ), fm as (
    select e.*, regexp_match(e.v ->> 'fecha_hora', '^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$') as fh
      from e
  ), f as (
    select fm.*,
           case when jsonb_typeof(fm.v -> 'ticket') not in ('string', 'null') then 'ticket'
                when jsonb_typeof(fm.v -> 'mesa') not in ('string', 'null') then 'mesa'
                when jsonb_typeof(fm.v -> 'cuenta') not in ('string', 'null') then 'cuenta'
                when jsonb_typeof(fm.v -> 'producto') not in ('string', 'null') then 'producto'
                when jsonb_typeof(fm.v -> 'metodo_pago') not in ('string', 'null') then 'metodo_pago'
                when jsonb_typeof(fm.v -> 'mesero') not in ('string', 'null') then 'mesero' end as no_texto,
           case when char_length(btrim(fm.v ->> 'ticket')) > 60 then 'ticket:60'
                when char_length(btrim(fm.v ->> 'mesa')) > 60 then 'mesa:60'
                when char_length(btrim(fm.v ->> 'cuenta')) > 60 then 'cuenta:60'
                when char_length(btrim(fm.v ->> 'producto')) > 120 then 'producto:120'
                when char_length(btrim(fm.v ->> 'metodo_pago')) > 40 then 'metodo_pago:40'
                when char_length(btrim(fm.v ->> 'mesero')) > 80 then 'mesero:80' end as largo,
           fm.fh[1]::int as a, fm.fh[2]::int as m, fm.fh[3]::int as d, fm.fh[4]::int as hh, fm.fh[5]::int as mi,
           coalesce(fm.fh[6]::int, 0) as ss
      from fm
  ), r as (
    select f.pos, case
      when jsonb_typeof(f.v) <> 'object' then format('Línea %s: no es una venta.', f.pos)
      when f.n is null or f.n < 1 then format('Venta %s: falta el número de línea.', f.pos)
      when f.no_texto is not null then format('Línea %s: «%s» debe ser texto.', f.n, f.no_texto)
      when f.largo is not null then format('Línea %s: «%s» tiene más de %s caracteres.', f.n, split_part(f.largo, ':', 1), split_part(f.largo, ':', 2))
      when btrim(coalesce(f.v ->> 'ticket', '')) = '' then format('Línea %s: falta el ticket o folio.', f.n)
      when btrim(coalesce(f.v ->> 'producto', '')) = '' then format('Línea %s: falta el producto.', f.n)
      when f.fh is null
        then format('Línea %s: falta la fecha y hora, o no tiene el formato AAAA-MM-DDTHH:MM.', f.n)
      -- (En SQL el orden de un OR no está garantizado: cada cast va en su
      -- propio WHEN, después del WHEN que revisa el texto.)
      when f.a < 2020 or f.a > 2999 or f.m < 1 or f.m > 12 or f.d < 1 or f.hh > 23 or f.mi > 59 or f.ss > 59
        then format('Línea %s: la fecha y hora «%s» no existe o está fuera de rango.', f.n, f.v ->> 'fecha_hora')
      when f.d > extract(day from (make_date(f.a, f.m, 1) + interval '1 month - 1 day'))
        then format('Línea %s: la fecha y hora «%s» no existe o está fuera de rango.', f.n, f.v ->> 'fecha_hora')
      when (f.v ->> 'fecha_hora')::timestamp > v_max
        then format('Línea %s: la fecha %s está fuera de rango (no se aceptan fechas futuras).', f.n, f.v ->> 'fecha_hora')
      when coalesce(jsonb_typeof(f.v -> 'total_centavos'), 'null') <> 'number' or coalesce(f.v ->> 'total_centavos', '') !~ '^-?[0-9]{1,9}$'
        then format('Línea %s: el total debe ser un entero en centavos de hasta $1,000,000.', f.n)
      when abs((f.v ->> 'total_centavos')::bigint) > 100000000
        then format('Línea %s: el total debe ser un entero en centavos de hasta $1,000,000.', f.n)
      when coalesce(jsonb_typeof(f.v -> 'precio_unitario_centavos'), 'null') not in ('null', 'number')
           or (jsonb_typeof(f.v -> 'precio_unitario_centavos') = 'number' and (f.v ->> 'precio_unitario_centavos') !~ '^-?[0-9]{1,9}$')
        then format('Línea %s: el precio unitario debe ser un entero en centavos.', f.n)
      when jsonb_typeof(f.v -> 'precio_unitario_centavos') = 'number' and abs((f.v ->> 'precio_unitario_centavos')::bigint) > 100000000
        then format('Línea %s: el precio unitario debe ser un entero en centavos.', f.n)
      when coalesce(jsonb_typeof(f.v -> 'cantidad'), 'null') not in ('null', 'number')
           or (jsonb_typeof(f.v -> 'cantidad') = 'number' and (f.v ->> 'cantidad') !~ '^-?[0-9]{1,6}(\.[0-9]{1,3})?$')
        then format('Línea %s: la cantidad debe ser un número con hasta 3 decimales.', f.n)
      when jsonb_typeof(f.v -> 'cantidad') = 'number' and ((f.v ->> 'cantidad')::numeric = 0 or abs((f.v ->> 'cantidad')::numeric) > 10000)
        then format('Línea %s: la cantidad va de -10,000 a 10,000 y no puede ser 0.', f.n)
      when coalesce(jsonb_typeof(f.v -> 'cuenta_id'), 'null') <> 'null'
           and (jsonb_typeof(f.v -> 'cuenta_id') <> 'string'
                or (f.v ->> 'cuenta_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        then format('Línea %s: la cuenta elegida no es válida.', f.n)
      end as error
      from f
  )
  select r.error into v_error from r where r.error is not null order by r.pos limit 1;
  if v_error is not null then
    raise exception '%', v_error using errcode = 'P0001';
  end if;

  if exists (select 1 from jsonb_array_elements(p_lineas) e group by (e ->> 'linea') having count(*) > 1) then
    raise exception 'Hay números de línea repetidos en el archivo.' using errcode = 'P0001';
  end if;

  -- Ya validado: normalizar en una sola consulta. La noche es la misma
  -- cuenta que club_fecha_operacion (hora local del antro − 8 h).
  return query
  with l as (
    select (e ->> 'linea')::int as linea,
           regexp_replace(btrim(e ->> 'ticket'), '[\r\n\t]+', ' ', 'g') as ticket,
           (e ->> 'fecha_hora')::timestamp as loc,
           nullif(regexp_replace(btrim(coalesce(e ->> 'mesa', '')), '[\r\n\t]+', ' ', 'g'), '') as mesa,
           nullif(regexp_replace(btrim(coalesce(e ->> 'cuenta', '')), '[\r\n\t]+', ' ', 'g'), '') as cuenta,
           regexp_replace(btrim(e ->> 'producto'), '[\r\n\t]+', ' ', 'g') as producto,
           coalesce((e ->> 'cantidad')::numeric, 1)::numeric(12, 3) as cantidad,
           (e ->> 'precio_unitario_centavos')::bigint as precio,
           (e ->> 'total_centavos')::bigint as total,
           nullif(btrim(coalesce(e ->> 'metodo_pago', '')), '') as metodo,
           nullif(btrim(coalesce(e ->> 'mesero', '')), '') as mesero,
           (e ->> 'cuenta_id')::uuid as cuenta_id
      from jsonb_array_elements(p_lineas) e
  ), b as (
    select l.*, (l.loc at time zone v_zona) as instante,
           concat_ws(chr(31), l.ticket, to_char(l.loc, 'YYYY-MM-DD"T"HH24:MI:SS'), lower(coalesce(l.mesa, '')),
                     lower(coalesce(l.cuenta, '')), lower(l.producto), l.cantidad::text, l.total::text) as base
      from l
  ), o as (
    select b.*, row_number() over (partition by b.base order by b.linea) as oc from b
  )
  select o.linea, o.ticket, o.loc, o.instante,
         ((o.instante at time zone v_zona) - interval '8 hours')::date,
         o.mesa, o.cuenta, o.producto, o.cantidad, o.precio, o.total, o.metodo, o.mesero, o.cuenta_id,
         encode(sha256(convert_to(o.base || chr(31) || o.oc::text, 'UTF8')), 'hex')
    from o
   order by o.linea;
end;
$$;
revoke all on function public.pos_leer_lineas(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.pos_leer_lineas(uuid, jsonb) to service_role;

-- Cuentas candidatas (para elegir a mano) de unas sesiones.
create function public.pos_candidatos(p_sesiones uuid[])
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'cuenta_id', c.id, 'cliente_nombre', c.cliente_nombre, 'sesion_id', c.sesion_id,
           'mesa_numero', t.numero, 'creada_en', c.creada_en)
           order by s.abierta_en, c.creada_en), '[]'::jsonb)
    from public.mesa_cuentas c
    join public.mesa_sesiones s on s.id = c.sesion_id
    join public.club_tables t on t.id = s.mesa_id
   where c.sesion_id = any (p_sesiones);
$$;
revoke all on function public.pos_candidatos(uuid[]) from public, anon, authenticated;
grant execute on function public.pos_candidatos(uuid[]) to service_role;

-- Liga un lote de ventas con la caja, POR TICKET y por conjuntos.
-- p_items: [ { k (texto), ticket, fecha (noche), mesa, cuenta, instante } ]
-- Reglas (ver docs/pos.md):
--   1. Mesa: texto igual a club_tables.numero (sin mayúsculas ni orillas);
--      si no, con la llave tolerante pos_clave_mesa. Dos mesas = ambigua.
--   2. Noche: fecha (corte 08:00) → caja_noches del antro.
--   3. Las líneas se agrupan por ticket + noche + mesa + etiqueta de cuenta.
--      Sesión: la que cubre la hora de la PRIMERA y de la ÚLTIMA línea del
--      ticket, con tolerancia (15 min antes de abrir, 60 min después de
--      cerrar). Si alguna de las dos horas cae en dos sesiones (otra mesa
--      se abrió dentro de la tolerancia) o el ticket cae en sesiones
--      distintas: 'varias_sesiones' (se elige a mano). Ninguna: 'sin_sesion'.
--   4. Cuenta: si la sesión tiene una sola, esa; si no, la que se llame
--      igual que la «cuenta» del POS; si no, la única creada antes de la
--      primera línea (+15 min). Si siguen varias: 'varias_cuentas'.
-- Devuelve una fila por item: estado, mesa, noche, sesión, cuenta y, si no
-- quedó ligada, las cuentas candidatas.
create function public.pos_resolver_lote(p_club_id uuid, p_items jsonb)
returns table (o_k text, o_estado text, o_mesa_id uuid, o_mesa_numero text, o_noche_id uuid,
               o_sesion_id uuid, o_cuenta_id uuid, o_grupo text, o_candidatos jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  with it as (
    select x ->> 'k' as k, x ->> 'ticket' as ticket, (x ->> 'fecha')::date as fecha,
           nullif(btrim(coalesce(x ->> 'mesa', '')), '') as mesa,
           nullif(lower(btrim(coalesce(x ->> 'cuenta', ''))), '') as cuenta,
           (x ->> 'instante')::timestamptz as t
      from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) x
  ), mesas as materialized (
    select t.id, t.numero, lower(btrim(t.numero)) as k1, public.pos_clave_mesa(t.numero) as k2
      from public.club_tables t where t.club_id = p_club_id
  ), textos as (
    select distinct it.mesa from it where it.mesa is not null
  ), mt as (
    select x.mesa,
           coalesce((select array_agg(m.id) from mesas m where m.k1 = lower(x.mesa)),
                    (select array_agg(m.id) from mesas m where m.k2 = public.pos_clave_mesa(x.mesa))) as ids
      from textos x
  ), noches as (
    select n.id, n.fecha_operacion from public.caja_noches n
     where n.club_id = p_club_id and n.fecha_operacion in (select distinct it.fecha from it)
  ), lm as materialized (
    select it.k, it.ticket, it.fecha, it.cuenta, it.t,
           case when it.mesa is not null and cardinality(mt.ids) = 1 then mt.ids[1] end as mesa_id,
           case when it.mesa is null then 'sin_mesa' when mt.ids is null then 'mesa_desconocida'
                when cardinality(mt.ids) > 1 then 'mesa_ambigua' end as estado_mesa,
           n.id as noche_id
      from it
      left join mt on mt.mesa = it.mesa
      left join noches n on n.fecha_operacion = it.fecha
  ), lg as materialized (
    select lm.*, concat_ws(chr(31), lm.ticket, lm.fecha::text, lm.mesa_id::text, coalesce(lm.cuenta, '')) as gk
      from lm
  ), ses as materialized (
    select s.id, s.mesa_id, s.noche_id, s.abierta_en,
           case when s.estado = 'abierta' then 'infinity'::timestamptz
                else coalesce(s.cerrada_en, s.cuadrada_en, 'infinity'::timestamptz) end as fin
      from public.mesa_sesiones s
     where s.club_id = p_club_id and s.noche_id in (select n.id from noches n)
  ), g as (
    select lg.gk, min(lg.mesa_id::text)::uuid as mesa_id, min(lg.noche_id::text)::uuid as noche_id,
           min(lg.cuenta) as cuenta, min(lg.t) as t1, max(lg.t) as t2
      from lg
     where lg.estado_mesa is null and lg.noche_id is not null
     group by lg.gk
  ), gs as (
    select g.*,
           array(select s.id from ses s where s.mesa_id = g.mesa_id and s.noche_id = g.noche_id
                   and g.t1 >= s.abierta_en - interval '15 minutes' and g.t1 <= s.fin + interval '60 minutes'
                 order by s.abierta_en) as s1,
           array(select s.id from ses s where s.mesa_id = g.mesa_id and s.noche_id = g.noche_id
                   and g.t2 >= s.abierta_en - interval '15 minutes' and g.t2 <= s.fin + interval '60 minutes'
                 order by s.abierta_en) as s2,
           array(select s.id from ses s where s.mesa_id = g.mesa_id and s.noche_id = g.noche_id order by s.abierta_en) as todas
      from g
  ), gr as (
    select gs.*,
           case when cardinality(gs.s1) = 1 and gs.s1 = gs.s2 then gs.s1[1] end as sesion,
           case when cardinality(gs.s1) = 0 and cardinality(gs.s2) = 0 then 'sin_sesion'
                when cardinality(gs.s1) = 1 and gs.s1 = gs.s2 then null
                else 'varias_sesiones' end as est
      from gs
  ), gc as (
    select gr.*,
           (select array_agg(c.id order by c.creada_en) from public.mesa_cuentas c where c.sesion_id = gr.sesion) as cuentas,
           (select array_agg(c.id) from public.mesa_cuentas c
             where c.sesion_id = gr.sesion and gr.cuenta is not null and lower(btrim(c.cliente_nombre)) = gr.cuenta) as por_nombre,
           (select array_agg(c.id) from public.mesa_cuentas c
             where c.sesion_id = gr.sesion and c.creada_en <= gr.t1 + interval '15 minutes') as previas
      from gr
  ), gf as (
    select gc.gk, gc.sesion,
           case when gc.est is not null or gc.cuentas is null then null
                when cardinality(gc.cuentas) = 1 then gc.cuentas[1]
                when cardinality(gc.por_nombre) = 1 then gc.por_nombre[1]
                when cardinality(gc.previas) = 1 then gc.previas[1] end as cuenta_id,
           case when gc.est is not null then gc.est
                when gc.cuentas is null then 'sin_cuenta'
                when cardinality(gc.cuentas) = 1 or cardinality(gc.por_nombre) = 1 or cardinality(gc.previas) = 1 then 'ligada'
                else 'varias_cuentas' end as estado,
           case when gc.est = 'sin_sesion' then gc.todas
                when gc.est = 'varias_sesiones' then array(select distinct u from unnest(gc.s1 || gc.s2) u)
                else array[gc.sesion] end as cand
      from gc
  ), gj as (
    select gf.*, case when gf.cuenta_id is null then public.pos_candidatos(gf.cand) end as candidatos from gf
  )
  select lg.k,
         coalesce(lg.estado_mesa, case when lg.noche_id is null then 'sin_noche' end, gj.estado),
         lg.mesa_id, m.numero, lg.noche_id, gj.sesion, gj.cuenta_id,
         case when gj.candidatos is not null then left(md5(lg.gk), 16) end, gj.candidatos
    from lg
    left join gj on gj.gk = lg.gk and lg.estado_mesa is null and lg.noche_id is not null
    left join mesas m on m.id = lg.mesa_id;
$$;
revoke all on function public.pos_resolver_lote(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.pos_resolver_lote(uuid, jsonb) to service_role;


-- ----------------------------------------------------------------------------
-- 3. Funciones para la app
-- ----------------------------------------------------------------------------

-- Antros donde quien llama puede usar las ventas del POS y la bandera está
-- encendida, con la noche en curso de cada uno (en su zona horaria).
create function public.pos_mis_antros()
returns table (club_id uuid, nombre text, zona_horaria text, noche_en_curso date)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_role_name() is null then
    return;
  end if;
  return query
    select c.id, c.nombre, c.zona_horaria, public.club_fecha_operacion(c.id)
      from public.clubs c
     where coalesce(public.pos_puede_usar(c.id), false)
       and coalesce(public.funcion_activa(c.id, 'pos_ventas'), false)
     order by c.nombre;
end;
$$;
revoke all on function public.pos_mis_antros() from public, anon;
grant execute on function public.pos_mis_antros() to authenticated, service_role;

-- Mapeos guardados del antro.
create function public.pos_mapeos_lista(p_club_id uuid)
returns table (id uuid, nombre text, config jsonb, actualizado_en timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.pos_exigir(p_club_id);
  return query
    select m.id, m.nombre, m.config, m.actualizado_en
      from public.pos_mapeos m
     where m.club_id = p_club_id
     order by m.actualizado_en desc;
end;
$$;
revoke all on function public.pos_mapeos_lista(uuid) from public, anon;
grant execute on function public.pos_mapeos_lista(uuid) to authenticated, service_role;

-- Guarda (o reemplaza, por nombre) un mapeo. config:
--   { columnas: { <campo>: <encabezado del archivo> },
--     formato_fecha?: 'dmy'|'mdy', formato_montos?: 'punto'|'coma' }
-- Campos: ticket, fecha (puede traer la hora), hora, mesa, cuenta, producto,
-- cantidad, precio_unitario, total, metodo_pago, mesero. Máximo 30 mapeos
-- por antro.
create function public.pos_mapeo_guardar(p_club_id uuid, p_nombre text, p_config jsonb)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id     uuid;
  v_nombre text := btrim(coalesce(p_nombre, ''));
  v_k      text;
  v_v      jsonb;
begin
  perform public.pos_exigir(p_club_id);
  if char_length(v_nombre) < 1 or char_length(v_nombre) > 60 then
    raise exception 'El nombre del mapeo va de 1 a 60 caracteres.' using errcode = 'P0001';
  end if;
  if p_config is null or jsonb_typeof(p_config) <> 'object' or pg_column_size(p_config) > 8000 then
    raise exception 'El mapeo no es válido.' using errcode = 'P0001';
  end if;
  if exists (select 1 from jsonb_object_keys(p_config) k where k not in ('columnas', 'formato_fecha', 'formato_montos')) then
    raise exception 'El mapeo trae datos que no se reconocen.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_config -> 'columnas') is distinct from 'object' then
    raise exception 'El mapeo no dice qué columna es cada dato.' using errcode = 'P0001';
  end if;
  for v_k, v_v in select key, value from jsonb_each(p_config -> 'columnas') loop
    if v_k not in ('ticket', 'fecha', 'hora', 'mesa', 'cuenta', 'producto', 'cantidad',
                   'precio_unitario', 'total', 'metodo_pago', 'mesero') then
      raise exception 'El mapeo trae un dato que no existe: «%».', v_k using errcode = 'P0001';
    end if;
    if jsonb_typeof(v_v) <> 'string' or char_length(v_v #>> '{}') not between 1 and 120 then
      raise exception 'La columna de «%» no es válida.', v_k using errcode = 'P0001';
    end if;
  end loop;
  if p_config ? 'formato_fecha' and coalesce(p_config ->> 'formato_fecha', '') not in ('dmy', 'mdy') then
    raise exception 'El formato de fecha va «dmy» (día/mes/año) o «mdy» (mes/día/año).' using errcode = 'P0001';
  end if;
  if p_config ? 'formato_montos' and coalesce(p_config ->> 'formato_montos', '') not in ('punto', 'coma') then
    raise exception 'El formato de montos va «punto» (1,234.50) o «coma» (1.234,50).' using errcode = 'P0001';
  end if;

  -- Un candado por antro (bloque 9, C5 «D2»): sin él, dos gerentes que
  -- guardan a la vez un mapeo NUEVO con el mismo nombre chocaban en el índice
  -- único (el segundo veía «Eso ya está registrado») y el tope de 30 se podía
  -- rebasar. Con el candado el segundo espera y reemplaza al primero.
  perform pg_advisory_xact_lock(hashtextextended('pos_mapeo|' || p_club_id::text, 0));
  select m.id into v_id from public.pos_mapeos m
   where m.club_id = p_club_id and lower(btrim(m.nombre)) = lower(v_nombre)
   for update;
  if v_id is not null then
    update public.pos_mapeos
       set nombre = v_nombre, config = p_config, actualizado_por = auth.uid(), actualizado_en = now()
     where id = v_id;
    return v_id;
  end if;
  if (select count(*) from public.pos_mapeos m where m.club_id = p_club_id) >= 30 then
    raise exception 'Máximo 30 mapeos por antro: borra uno que ya no uses.' using errcode = 'P0001';
  end if;
  insert into public.pos_mapeos (club_id, nombre, config, creado_por, actualizado_por)
  values (p_club_id, v_nombre, p_config, auth.uid(), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.pos_mapeo_guardar(uuid, text, jsonb) from public, anon;
grant execute on function public.pos_mapeo_guardar(uuid, text, jsonb) to authenticated, service_role;

create function public.pos_mapeo_borrar(p_mapeo_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_club uuid;
begin
  select m.club_id into v_club from public.pos_mapeos m where m.id = p_mapeo_id;
  -- Sin distinguir «no existe» de «no es tuyo».
  if v_club is null or not coalesce(public.pos_puede_usar(v_club), false) then
    raise exception 'Solo el gerente, el dueño o el admin de este antro pueden usar las ventas del POS.' using errcode = 'P0001';
  end if;
  perform public.pos_exigir(v_club);
  delete from public.pos_mapeos where id = p_mapeo_id;
end;
$$;
revoke all on function public.pos_mapeo_borrar(uuid) from public, anon;
grant execute on function public.pos_mapeo_borrar(uuid) to authenticated, service_role;

-- Vista previa: valida todo (los mismos errores que importar), dice qué
-- líneas ya estaban importadas y cómo se ligaría cada una. No escribe nada.
-- Devuelve { lineas: [ { linea, repetida, fecha_operacion, estado, mesa_id,
--   mesa_numero, sesion_id, cuenta_id, grupo } ], grupos: { grupo: [cuentas
--   candidatas] }, archivo_importado_en? }. Las candidatas van una vez por
--   grupo (ticket + noche + mesa), no por línea: la respuesta pesa menos.
create function public.pos_preparar(p_club_id uuid, p_lineas jsonb, p_archivo_hash text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_lineas jsonb;
  v_grupos jsonb;
  v_ya     timestamptz;
begin
  perform public.pos_exigir(p_club_id);
  with l as materialized (
    select * from public.pos_leer_lineas(p_club_id, p_lineas)
  ), r as materialized (
    select * from public.pos_resolver_lote(p_club_id, (
      select jsonb_agg(jsonb_build_object('k', l.o_linea::text, 'ticket', l.o_ticket, 'fecha', l.o_fecha,
                                          'mesa', l.o_mesa, 'cuenta', l.o_cuenta, 'instante', l.o_instante))
        from l))
  ), lin as (
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'linea', l.o_linea, 'repetida', v.id is not null, 'fecha_operacion', l.o_fecha,
             'estado', r.o_estado, 'mesa_id', r.o_mesa_id, 'mesa_numero', r.o_mesa_numero,
             'sesion_id', r.o_sesion_id, 'cuenta_id', r.o_cuenta_id, 'grupo', r.o_grupo))
             order by l.o_linea), '[]'::jsonb) as j
      from l
      join r on r.o_k = l.o_linea::text
      left join public.pos_ventas v on v.club_id = p_club_id and v.clave = l.o_clave
  ), gru as (
    select coalesce(jsonb_object_agg(x.o_grupo, x.o_candidatos), '{}'::jsonb) as j
      from (select distinct on (r.o_grupo) r.o_grupo, r.o_candidatos from r where r.o_grupo is not null) x
  )
  select lin.j, gru.j into v_lineas, v_grupos from lin, gru;
  if p_archivo_hash is not null then
    select i.importado_en into v_ya from public.pos_importaciones i
     where i.club_id = p_club_id and i.archivo_hash = p_archivo_hash and i.deshecha_en is null;
  end if;
  return jsonb_build_object('lineas', v_lineas, 'grupos', v_grupos, 'archivo_importado_en', v_ya);
end;
$$;
revoke all on function public.pos_preparar(uuid, jsonb, text) from public, anon;
grant execute on function public.pos_preparar(uuid, jsonb, text) to authenticated, service_role;

-- Importa TODO o NADA. Las líneas ya importadas (misma llave) se saltan y
-- se cuentan como repetidas; si todas lo son, no se crea nada. El mismo
-- archivo (hash) no entra dos veces. Una línea con cuenta_id queda ligada
-- a mano (la cuenta debe ser del antro y de la noche de la venta).
-- Devuelve { importacion_id, nuevas, repetidas, ligadas, sin_ligar, total_centavos }.
create function public.pos_importar(p_club_id uuid, p_archivo_nombre text, p_archivo_hash text, p_formato text,
                                    p_mapeo_id uuid, p_lineas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id        uuid;
  v_ya        timestamptz;
  v_total     int;
  v_nuevas    int;
  v_suma      bigint;
  v_mala      int;
  v_ligadas   int;
begin
  perform public.pos_exigir(p_club_id);
  if char_length(btrim(coalesce(p_archivo_nombre, ''))) not between 1 and 200 then
    raise exception 'Falta el nombre del archivo.' using errcode = 'P0001';
  end if;
  if p_archivo_hash is null or p_archivo_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Falta la huella del archivo.' using errcode = 'P0001';
  end if;
  if p_formato is null or p_formato not in ('csv', 'xlsx') then
    raise exception 'El formato va «csv» o «xlsx».' using errcode = 'P0001';
  end if;
  if p_mapeo_id is not null and not exists (select 1 from public.pos_mapeos m where m.id = p_mapeo_id and m.club_id = p_club_id) then
    raise exception 'Ese mapeo no es de este antro.' using errcode = 'P0001';
  end if;

  -- Una importación (o un deshacer) a la vez por antro: conteos exactos.
  perform pg_advisory_xact_lock(hashtext('pos_importar:' || p_club_id::text));

  select i.importado_en into v_ya from public.pos_importaciones i
   where i.club_id = p_club_id and i.archivo_hash = p_archivo_hash and i.deshecha_en is null;
  if v_ya is not null then
    raise exception 'Este archivo ya se importó el % (hora del centro). No se agregó nada.',
      to_char(v_ya at time zone 'America/Mexico_City', 'DD/MM/YYYY HH24:MI') using errcode = 'P0001';
  end if;

  -- Líneas validadas, si ya existían y cómo se ligan (por conjuntos).
  create temporary table pos_tmp_lineas on commit drop as
  with l as materialized (
    select * from public.pos_leer_lineas(p_club_id, p_lineas)
  ), r as (
    select * from public.pos_resolver_lote(p_club_id, (
      select jsonb_agg(jsonb_build_object('k', l.o_linea::text, 'ticket', l.o_ticket, 'fecha', l.o_fecha,
                                          'mesa', l.o_mesa, 'cuenta', l.o_cuenta, 'instante', l.o_instante))
        from l))
  )
  select l.*, r.o_estado, r.o_mesa_id, r.o_noche_id, r.o_sesion_id, r.o_cuenta_id as o_cuenta_auto,
         exists (select 1 from public.pos_ventas v where v.club_id = p_club_id and v.clave = l.o_clave) as o_repetida
    from l join r on r.o_k = l.o_linea::text;

  select count(*)::int, count(*) filter (where not t.o_repetida)::int,
         coalesce(sum(t.o_total) filter (where not t.o_repetida), 0)::bigint
    into v_total, v_nuevas, v_suma
    from pg_temp.pos_tmp_lineas t;
  if v_nuevas = 0 then
    raise exception 'Todas las líneas de este archivo ya estaban importadas: no se agregó nada.' using errcode = 'P0001';
  end if;

  -- Cuentas elegidas a mano: del antro y de la noche de la venta.
  select t.o_linea into v_mala
    from pg_temp.pos_tmp_lineas t
    left join public.mesa_cuentas c on c.id = t.o_cuenta_id and c.club_id = p_club_id
    left join public.mesa_sesiones s on s.id = c.sesion_id
    left join public.caja_noches n on n.id = s.noche_id and n.club_id = p_club_id and n.fecha_operacion = t.o_fecha
   where t.o_cuenta_id is not null and n.id is null
   order by t.o_linea
   limit 1;
  if v_mala is not null then
    raise exception 'Línea %: la cuenta elegida no es de esa noche de este antro.', v_mala using errcode = 'P0001';
  end if;

  insert into public.pos_importaciones (club_id, archivo_nombre, archivo_hash, formato, mapeo_id,
                                        lineas_archivo, lineas_nuevas, lineas_repetidas, total_centavos, noches, importado_por)
  values (p_club_id, btrim(p_archivo_nombre), p_archivo_hash, p_formato, p_mapeo_id,
          v_total, v_nuevas, v_total - v_nuevas, v_suma,
          (select array_agg(distinct t.o_fecha order by t.o_fecha) from pg_temp.pos_tmp_lineas t), auth.uid())
  returning id into v_id;

  insert into public.pos_importacion_lineas (importacion_id, club_id, clave)
  select v_id, p_club_id, t.o_clave from pg_temp.pos_tmp_lineas t;

  insert into public.pos_ventas (club_id, importacion_id, linea, clave, ticket, fecha_hora_local, fecha_hora, fecha_operacion,
                                 mesa_texto, cuenta_texto, producto, cantidad, precio_unitario_centavos, total_centavos,
                                 metodo_pago, mesero, mesa_id, noche_id, sesion_id, cuenta_id, liga, estado_liga,
                                 ligada_por, ligada_en)
  select p_club_id, v_id, t.o_linea, t.o_clave, t.o_ticket, t.o_local, t.o_instante, t.o_fecha,
         t.o_mesa, t.o_cuenta, t.o_producto, t.o_cantidad, t.o_precio, t.o_total, t.o_metodo, t.o_mesero,
         case when t.o_cuenta_id is not null then s.mesa_id else t.o_mesa_id end,
         case when t.o_cuenta_id is not null then s.noche_id else t.o_noche_id end,
         case when t.o_cuenta_id is not null then s.id else t.o_sesion_id end,
         coalesce(t.o_cuenta_id, t.o_cuenta_auto),
         case when t.o_cuenta_id is not null then 'manual' when t.o_cuenta_auto is not null then 'auto' else 'ninguna' end,
         case when t.o_cuenta_id is not null then 'ligada' else t.o_estado end,
         case when t.o_cuenta_id is not null then auth.uid() end,
         case when coalesce(t.o_cuenta_id, t.o_cuenta_auto) is not null then now() end
    from pg_temp.pos_tmp_lineas t
    left join public.mesa_cuentas c on c.id = t.o_cuenta_id
    left join public.mesa_sesiones s on s.id = c.sesion_id
   where not t.o_repetida
   order by t.o_linea;

  select count(*) filter (where v.cuenta_id is not null)::int into v_ligadas
    from public.pos_ventas v where v.importacion_id = v_id;
  drop table pg_temp.pos_tmp_lineas;
  -- Tras una carga grande, estadísticas al día: sin ellas el planeador cree
  -- que las tablas están vacías y la siguiente consulta (historial, vista
  -- previa) puede tardar segundos. ANALYZE muestrea: cuesta poco y no bloquea
  -- lecturas ni escrituras.
  if v_total >= 200 then
    analyze public.pos_ventas, public.pos_importacion_lineas, public.pos_importaciones;
  end if;

  return jsonb_build_object('importacion_id', v_id, 'nuevas', v_nuevas, 'repetidas', v_total - v_nuevas,
                            'ligadas', v_ligadas, 'sin_ligar', v_nuevas - v_ligadas, 'total_centavos', v_suma);
exception
  when unique_violation then
    raise exception 'Este archivo o estas líneas se acaban de importar en otra sesión. No se agregó nada.' using errcode = 'P0001';
end;
$$;
revoke all on function public.pos_importar(uuid, text, text, text, uuid, jsonb) from public, anon;
grant execute on function public.pos_importar(uuid, text, text, text, uuid, jsonb) to authenticated, service_role;

-- Importaciones del antro (las 50 más recientes). lineas_propias: ventas
-- que se borrarían al deshacerla (las que no trae ningún otro archivo vigente).
create function public.pos_importaciones_lista(p_club_id uuid)
returns table (id uuid, archivo_nombre text, formato text, lineas_archivo int, lineas_nuevas int,
               lineas_repetidas int, lineas_propias int, total_centavos bigint, importado_en timestamptz,
               importado_por_nombre text, deshecha_en timestamptz, motivo_deshacer text, noches date[])
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.pos_exigir(p_club_id);
  -- Por conjuntos (joins, sin subconsultas por venta): en cuántos archivos
  -- vigentes aparece cada llave; una venta es «propia» de su archivo si
  -- ningún otro vigente la trae (n = 1, el suyo).
  return query
    with imps as (
      select i.* from public.pos_importaciones i
       where i.club_id = p_club_id
       order by i.importado_en desc
       limit 50
    ), cuantas as (
      select il.clave, count(*) as n
        from public.pos_importacion_lineas il
        join public.pos_importaciones o on o.id = il.importacion_id and o.deshecha_en is null
       where il.club_id = p_club_id
       group by il.clave
    ), propias as (
      select v.importacion_id as iid, count(*) filter (where coalesce(c.n, 0) <= 1)::int as n
        from public.pos_ventas v
        left join cuantas c on c.clave = v.clave
       where v.club_id = p_club_id and v.importacion_id in (select imps.id from imps)
       group by v.importacion_id
    )
    select i.id, i.archivo_nombre, i.formato, i.lineas_archivo, i.lineas_nuevas, i.lineas_repetidas,
           coalesce(pr.n, 0), i.total_centavos, i.importado_en, p.nombre, i.deshecha_en, i.motivo_deshacer, i.noches
      from imps i
      left join propias pr on pr.iid = i.id
      left join public.profiles p on p.id = i.importado_por
     order by i.importado_en desc;
end;
$$;
revoke all on function public.pos_importaciones_lista(uuid) from public, anon;
grant execute on function public.pos_importaciones_lista(uuid) to authenticated, service_role;

-- Deshacer una importación (p. ej. se mapeó mal una columna). Sus ventas
-- que también trae otro archivo vigente pasan a ese archivo; las demás se
-- borran. La importación queda marcada con motivo y su archivo se puede
-- volver a importar. Toma el mismo candado que importar. No toca la caja.
-- Devuelve { borradas, conservadas }.
create function public.pos_importacion_deshacer(p_importacion_id uuid, p_motivo text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_club        uuid;
  v_deshecha    timestamptz;
  v_conservadas int;
  v_borradas    int;
begin
  select i.club_id into v_club from public.pos_importaciones i where i.id = p_importacion_id;
  if v_club is null or not coalesce(public.pos_puede_usar(v_club), false) then
    raise exception 'Solo el gerente, el dueño o el admin de este antro pueden usar las ventas del POS.' using errcode = 'P0001';
  end if;
  perform public.pos_exigir(v_club);
  if char_length(btrim(coalesce(p_motivo, ''))) not between 3 and 300 then
    raise exception 'Escribe el motivo (de 3 a 300 caracteres).' using errcode = 'P0001';
  end if;
  perform pg_advisory_xact_lock(hashtext('pos_importar:' || v_club::text));
  select i.deshecha_en into v_deshecha from public.pos_importaciones i where i.id = p_importacion_id for update;
  if v_deshecha is not null then
    raise exception 'Esa importación ya se deshizo.' using errcode = 'P0001';
  end if;

  -- Las que también trae otro archivo vigente pasan al más antiguo de ellos
  -- (por conjuntos: un join, no una subconsulta por venta).
  with mias as (
    select v.id, v.clave from public.pos_ventas v where v.importacion_id = p_importacion_id
  ), otra as (
    select distinct on (il.clave) il.clave, il.importacion_id
      from public.pos_importacion_lineas il
      join public.pos_importaciones i on i.id = il.importacion_id and i.deshecha_en is null
      join mias m on m.clave = il.clave
     where il.club_id = v_club and il.importacion_id <> p_importacion_id
     order by il.clave, i.importado_en, i.id
  )
  update public.pos_ventas v
     set importacion_id = otra.importacion_id
    from mias join otra on otra.clave = mias.clave
   where v.id = mias.id;
  get diagnostics v_conservadas = row_count;
  delete from public.pos_ventas where importacion_id = p_importacion_id;
  get diagnostics v_borradas = row_count;
  delete from public.pos_importacion_lineas where importacion_id = p_importacion_id;
  update public.pos_importaciones
     set deshecha_en = now(), deshecha_por = auth.uid(), motivo_deshacer = btrim(p_motivo)
   where id = p_importacion_id;
  if v_borradas + v_conservadas >= 200 then
    analyze public.pos_ventas, public.pos_importacion_lineas, public.pos_importaciones;
  end if;
  return jsonb_build_object('borradas', v_borradas, 'conservadas', v_conservadas);
end;
$$;
revoke all on function public.pos_importacion_deshacer(uuid, text) from public, anon;
grant execute on function public.pos_importacion_deshacer(uuid, text) to authenticated, service_role;

-- Asignar a mano (o reasignar) una cuenta a unas ventas de la misma noche.
-- Con p_cuenta_id nulo, les quita la cuenta («desligada»: «volver a ligar»
-- no la vuelve a poner sola). Devuelve cuántas cambió.
create function public.pos_asignar(p_club_id uuid, p_venta_ids uuid[], p_cuenta_id uuid)
returns int
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_fechas date[];
  v_n      int;
  v_sesion uuid;
  v_mesa   uuid;
  v_noche  uuid;
begin
  perform public.pos_exigir(p_club_id);
  if p_venta_ids is null or cardinality(p_venta_ids) = 0 or cardinality(p_venta_ids) > 1000 then
    raise exception 'Elige de 1 a 1,000 ventas.' using errcode = 'P0001';
  end if;
  select array_agg(distinct v.fecha_operacion), count(*)::int into v_fechas, v_n
    from public.pos_ventas v where v.id = any (p_venta_ids) and v.club_id = p_club_id;
  if v_n <> (select count(distinct x) from unnest(p_venta_ids) x) then
    raise exception 'Alguna de esas ventas no es de este antro.' using errcode = 'P0001';
  end if;
  if p_cuenta_id is null then
    update public.pos_ventas
       set cuenta_id = null, sesion_id = null, liga = 'ninguna', estado_liga = 'desligada',
           ligada_por = auth.uid(), ligada_en = now()
     where id = any (p_venta_ids) and club_id = p_club_id;
    get diagnostics v_n = row_count;
    return v_n;
  end if;
  if cardinality(v_fechas) <> 1 then
    raise exception 'Esas ventas son de noches distintas: asígnalas por separado.' using errcode = 'P0001';
  end if;
  select s.id, s.mesa_id, n.id into v_sesion, v_mesa, v_noche
    from public.mesa_cuentas c
    join public.mesa_sesiones s on s.id = c.sesion_id
    join public.caja_noches n on n.id = s.noche_id
   where c.id = p_cuenta_id and c.club_id = p_club_id and n.club_id = p_club_id and n.fecha_operacion = v_fechas[1];
  if v_sesion is null then
    raise exception 'Esa cuenta no es de esa noche de este antro.' using errcode = 'P0001';
  end if;
  update public.pos_ventas
     set cuenta_id = p_cuenta_id, sesion_id = v_sesion, mesa_id = v_mesa, noche_id = v_noche,
         liga = 'manual', estado_liga = 'ligada', ligada_por = auth.uid(), ligada_en = now()
   where id = any (p_venta_ids) and club_id = p_club_id;
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function public.pos_asignar(uuid, uuid[], uuid) from public, anon;
grant execute on function public.pos_asignar(uuid, uuid[], uuid) to authenticated, service_role;

-- Volver a ligar las ventas de una noche que no se ligaron ni se quitaron a
-- mano (por si la caja cambió después de importar). Devuelve cuántas cambiaron.
create function public.pos_religar(p_club_id uuid, p_fecha date)
returns int
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n int;
begin
  perform public.pos_exigir(p_club_id);
  if p_fecha is null then
    raise exception 'Elige la noche.' using errcode = 'P0001';
  end if;
  perform pg_advisory_xact_lock(hashtext('pos_importar:' || p_club_id::text));
  with r as (
    select * from public.pos_resolver_lote(p_club_id, (
      select jsonb_agg(jsonb_build_object('k', v.id::text, 'ticket', v.ticket, 'fecha', v.fecha_operacion,
                                          'mesa', v.mesa_texto, 'cuenta', v.cuenta_texto, 'instante', v.fecha_hora))
        from public.pos_ventas v
       where v.club_id = p_club_id and v.fecha_operacion = p_fecha and v.liga <> 'manual' and v.estado_liga <> 'desligada'))
  )
  update public.pos_ventas v
     set mesa_id = r.o_mesa_id, noche_id = r.o_noche_id, sesion_id = r.o_sesion_id, cuenta_id = r.o_cuenta_id,
         liga = case when r.o_cuenta_id is not null then 'auto' else 'ninguna' end,
         estado_liga = r.o_estado,
         ligada_en = case when r.o_cuenta_id is not null then now() end, ligada_por = null
    from r
   where v.id = r.o_k::uuid
     and (v.cuenta_id is distinct from r.o_cuenta_id or v.sesion_id is distinct from r.o_sesion_id
          or v.mesa_id is distinct from r.o_mesa_id or v.noche_id is distinct from r.o_noche_id
          or v.estado_liga is distinct from r.o_estado);
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function public.pos_religar(uuid, date) from public, anon;
grant execute on function public.pos_religar(uuid, date) to authenticated, service_role;

-- Conciliación de una noche: por cuenta de la caja, consumo registrado en
-- caja (sin anulados) contra el total del POS ligado a esa cuenta. Además,
-- las ventas del POS sin cuenta: por sesión (nivel 'mesa_sin_cuenta') o
-- por mesa / texto de mesa (nivel 'sin_mesa'). Estados: coincide,
-- diferencia, solo_pos, solo_caja. Las cuentas sin consumo ni ventas no salen.
create function public.pos_conciliacion(p_club_id uuid, p_fecha date)
returns table (nivel text, mesa_id uuid, mesa_numero text, sesion_id uuid, sesion_abierta_en timestamptz,
               sesion_estado text, cuenta_id uuid, cliente_nombre text, caja_centavos bigint, pos_centavos bigint,
               pos_lineas int, pos_tickets int, estado text)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  perform public.pos_exigir(p_club_id);
  if p_fecha is null then
    raise exception 'Elige la noche.' using errcode = 'P0001';
  end if;
  return query
  with noche as (
    select n.id from public.caja_noches n where n.club_id = p_club_id and n.fecha_operacion = p_fecha
  ), cuentas as (
    select c.id as cid, c.cliente_nombre as cnombre, s.id as sid, s.abierta_en as sabierta, s.estado as sestado,
           s.mesa_id as mid, t.numero as mnum
      from public.mesa_cuentas c
      join public.mesa_sesiones s on s.id = c.sesion_id
      join public.club_tables t on t.id = s.mesa_id
     where s.noche_id in (select id from noche)
  ), caja as (
    select k.cuenta_id as cid, sum(k.monto_centavos)::bigint as total
      from public.caja_consumos k
     where k.noche_id in (select id from noche) and not k.anulado
     group by k.cuenta_id
  ), pos as (
    select v.* from public.pos_ventas v where v.club_id = p_club_id and v.fecha_operacion = p_fecha
  ), pos_cuenta as (
    select p.cuenta_id as cid, sum(p.total_centavos)::bigint as total, count(*)::int as lineas,
           count(distinct p.ticket)::int as tickets
      from pos p where p.cuenta_id is not null group by p.cuenta_id
  ), filas as (
    select 'cuenta'::text as f_nivel, c.mid, c.mnum, c.sid, c.sabierta, c.sestado, c.cid, c.cnombre,
           coalesce(k.total, 0)::bigint as f_caja, coalesce(pc.total, 0)::bigint as f_pos,
           coalesce(pc.lineas, 0) as f_lineas, coalesce(pc.tickets, 0) as f_tickets
      from cuentas c
      left join caja k on k.cid = c.cid
      left join pos_cuenta pc on pc.cid = c.cid
    union all
    select 'mesa_sin_cuenta', s.mesa_id, t.numero, s.id, s.abierta_en, s.estado, null::uuid, null::text,
           0::bigint, sum(p.total_centavos)::bigint, count(*)::int, count(distinct p.ticket)::int
      from pos p
      join public.mesa_sesiones s on s.id = p.sesion_id
      join public.club_tables t on t.id = s.mesa_id
     where p.cuenta_id is null
     group by s.mesa_id, t.numero, s.id, s.abierta_en, s.estado
    union all
    select 'sin_mesa', p.mesa_id, coalesce(t.numero, p.mesa_texto), null::uuid, null::timestamptz, null::text,
           null::uuid, null::text, 0::bigint, sum(p.total_centavos)::bigint, count(*)::int, count(distinct p.ticket)::int
      from pos p
      left join public.club_tables t on t.id = p.mesa_id
     where p.cuenta_id is null and p.sesion_id is null
     group by p.mesa_id, coalesce(t.numero, p.mesa_texto)
  )
  select f.f_nivel, f.mid, f.mnum, f.sid, f.sabierta, f.sestado, f.cid, f.cnombre, f.f_caja, f.f_pos,
         f.f_lineas, f.f_tickets,
         case when f.f_nivel <> 'cuenta' then 'solo_pos'
              when f.f_lineas = 0 then 'solo_caja'
              when f.f_caja = 0 then 'solo_pos'
              when f.f_caja = f.f_pos then 'coincide'
              else 'diferencia' end
    from filas f
   where f.f_caja <> 0 or f.f_lineas > 0
   order by f.mnum nulls last, f.sabierta nulls last, f.f_nivel, f.cnombre;
end;
$$;
revoke all on function public.pos_conciliacion(uuid, date) from public, anon;
grant execute on function public.pos_conciliacion(uuid, date) to authenticated, service_role;

-- Tickets del POS de una noche (ligados o no), para asignar, reasignar o
-- quitar la cuenta. Uno por ticket + mesa + cuenta + estado.
create function public.pos_tickets(p_club_id uuid, p_fecha date)
returns table (ticket text, mesa_texto text, mesa_id uuid, mesa_numero text, sesion_id uuid, cuenta_id uuid,
               cliente_nombre text, liga text, estado_liga text, total_centavos bigint, lineas int,
               venta_ids uuid[], primera timestamptz, ultima timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  perform public.pos_exigir(p_club_id);
  if p_fecha is null then
    raise exception 'Elige la noche.' using errcode = 'P0001';
  end if;
  return query
    select v.ticket, v.mesa_texto, v.mesa_id, t.numero, v.sesion_id, v.cuenta_id, c.cliente_nombre,
           v.liga, v.estado_liga, sum(v.total_centavos)::bigint, count(*)::int, array_agg(v.id order by v.linea),
           min(v.fecha_hora), max(v.fecha_hora)
      from public.pos_ventas v
      left join public.club_tables t on t.id = v.mesa_id
      left join public.mesa_cuentas c on c.id = v.cuenta_id
     where v.club_id = p_club_id and v.fecha_operacion = p_fecha
     group by v.ticket, v.mesa_texto, v.mesa_id, t.numero, v.sesion_id, v.cuenta_id, c.cliente_nombre, v.liga, v.estado_liga
     order by min(v.fecha_hora), v.ticket;
end;
$$;
revoke all on function public.pos_tickets(uuid, date) from public, anon;
grant execute on function public.pos_tickets(uuid, date) to authenticated, service_role;

-- Cuentas de la caja de una noche (para elegir a cuál va una venta).
create function public.pos_cuentas_noche(p_club_id uuid, p_fecha date)
returns table (cuenta_id uuid, cliente_nombre text, sesion_id uuid, mesa_id uuid, mesa_numero text,
               abierta_en timestamptz, cerrada_en timestamptz, creada_en timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  perform public.pos_exigir(p_club_id);
  if p_fecha is null then
    raise exception 'Elige la noche.' using errcode = 'P0001';
  end if;
  return query
    select c.id, c.cliente_nombre, s.id, s.mesa_id, t.numero, s.abierta_en, coalesce(s.cerrada_en, s.cuadrada_en), c.creada_en
      from public.mesa_cuentas c
      join public.mesa_sesiones s on s.id = c.sesion_id
      join public.club_tables t on t.id = s.mesa_id
      join public.caja_noches n on n.id = s.noche_id
     where n.club_id = p_club_id and n.fecha_operacion = p_fecha
     order by t.numero, s.abierta_en, c.creada_en;
end;
$$;
revoke all on function public.pos_cuentas_noche(uuid, date) from public, anon;
grant execute on function public.pos_cuentas_noche(uuid, date) to authenticated, service_role;

-- (commit propio del archivo: lo pone el bloque)

-- ===== T5 · sql/post-junta-3/20-escaner-respaldo.sql (sha256 47953eb15170) =====
-- ============================================================================
-- AntroApp — Escáner de respaldo (noche 4, bloque 2): código a mano y
-- entradas sin señal, detrás de la bandera `escaner_respaldo`.
-- Fecha: 2026-11-27. Rollback: sql/post-junta-3/20-escaner-respaldo-rollback.sql
-- Pruebas (dev): node scripts/dev/probar-escaner-respaldo-base.mjs
--                node scripts/dev/probar-escaner-respaldo.mjs [url]
-- Requiere: sql/post-junta-3/00-funciones-club.sql (funcion_activa) y las
-- funciones de puerta (sql/post-junta-2/65-concurrencia-puerta-cobro.sql).
--
-- No cambia ninguna función existente. Las tres funciones de puerta nuevas
-- terminan SIEMPRE en puerta_escanear / puerta_confirmar_entrada (las mismas
-- que usa el escáner con cámara): mismo permiso 'puerta', misma noche
-- operativa del antro, mismo candado contra dos confirmaciones a la vez.
--
--   puerta_copia_noche(club)            copia mínima de las reservas de esta
--                                       noche para validar sin señal: sin
--                                       teléfono, sin consumo y SIN el código
--                                       QR (solo su huella SHA-256 y los 6
--                                       últimos caracteres). A quien ya
--                                       entró no se le manda el nombre. Si
--                                       hay más de 3,000 lo dice (truncada).
--   puerta_escanear_codigo(club, cod    el código corto del boleto (6 a 12
--     [, reserva])                      caracteres del final del QR). Solo
--                                       reservas de ESTA noche y de ESTE
--                                       antro. Si 2 a 5 coinciden devuelve
--                                       las opciones con el nombre recortado
--                                       ("Ana G.") para elegir viendo la
--                                       identificación; con la reserva
--                                       elegida (que también tiene que
--                                       coincidir con el código) sigue.
--                                       Luego puerta_escanear.
--   puerta_entrada_diferida(club, id,   envía una entrada que se confirmó sin
--     clave, escaneado_en)              señal: puerta_escanear +
--                                       puerta_confirmar_entrada en una sola
--                                       transacción. Reintento con la misma
--                                       clave y la misma reserva =
--                                       "ya_enviada" (aunque la bandera se
--                                       haya apagado mientras); si otra
--                                       persona u otro teléfono ya la
--                                       registró = "ya_entro" (no es error).
--                                       La hora del teléfono solo se anota en
--                                       caja_eventos (índice parcial propio
--                                       para buscar la clave).
--   boleto_muestra_codigo(qr)           el boleto (/r/[codigo], sin sesión)
--                                       muestra el código corto solo si el
--                                       antro tiene la bandera encendida.
--
-- Todas: autorización primero, luego la bandera ('Esta función no está
-- activa para este antro.'). Errores para la persona con P0001.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

-- ---------------------------------------------------------------------------
-- 1) Copia de la noche para la puerta sin señal
-- ---------------------------------------------------------------------------
create function public.puerta_copia_noche(p_club_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_noche date;
  v_zona text;
  v_total int;
  v_reservas jsonb;
begin
  if not coalesce(public.caja_tiene_permiso(p_club_id, 'puerta'), false) then
    raise exception 'No tienes permiso para la puerta de este antro.' using errcode = 'P0001';
  end if;
  if not coalesce(public.funcion_activa(p_club_id, 'escaner_respaldo'), false) then
    raise exception 'Esta función no está activa para este antro.' using errcode = 'P0001';
  end if;

  select coalesce(c.zona_horaria, 'America/Mexico_City') into v_zona from public.clubs c where c.id = p_club_id;
  v_noche := public.club_fecha_operacion(p_club_id, now());

  select count(*) into v_total
  from public.reservations r
  where r.club_id = p_club_id and r.fecha = v_noche and r.qr_code is not null;

  -- Tope de 3,000 (unos 600 KB en el teléfono). Si una noche lo pasa, van
  -- primero las que faltan por entrar y la copia dice "truncada".
  select coalesce(jsonb_agg(x.fila order by x.orden, x.id), '[]'::jsonb) into v_reservas
  from (
    select r.id,
           (coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end) is not distinct from 'entro') as orden,
           jsonb_build_object(
             'reservation_id', r.id,
             'qr_sha256', encode(sha256(convert_to(r.qr_code, 'UTF8')), 'hex'),
             'sufijo', upper(right(r.qr_code, 6)),
             'entro', coalesce(coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end) = 'entro', false),
             'entrada_en', r.entrada_en,
             -- Nombre y RP solo de quien falta por entrar.
             'cliente_nombre', case when coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end)
                                         is distinct from 'entro' then r.cliente_nombre end,
             'personas', r.personas,
             'source', r.source,
             'rp_nombre', case when coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end)
                                    is distinct from 'entro'
                               then (select p.nombre from public.profiles p where p.id = r.rp_id) end
           ) as fila
    from public.reservations r
    where r.club_id = p_club_id
      and r.fecha = v_noche
      and r.qr_code is not null
    order by 2, r.id
    limit 3000
  ) x;

  return jsonb_build_object(
    'club_id', p_club_id,
    'noche', v_noche,
    'generada_en', now(),
    -- La copia no sirve después de las 08:00 del día siguiente (hora del antro).
    'vence_en', ((v_noche + 1)::timestamp + interval '8 hours') at time zone v_zona,
    'total', v_total,
    'truncada', v_total > 3000,
    'reservas', v_reservas);
end;
$$;
revoke all on function public.puerta_copia_noche(uuid) from public, anon, authenticated;
grant execute on function public.puerta_copia_noche(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2) Código corto del boleto (cámara que no lee, QR roto)
-- ---------------------------------------------------------------------------
create function public.puerta_escanear_codigo(p_club_id uuid, p_codigo text, p_reservation_id uuid default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_codigo text;
  v_noche date;
  v_coinciden jsonb;
  v_n int;
  v_qr text;
begin
  if not coalesce(public.caja_tiene_permiso(p_club_id, 'puerta'), false) then
    raise exception 'No tienes permiso para la puerta de este antro.' using errcode = 'P0001';
  end if;
  if not coalesce(public.funcion_activa(p_club_id, 'escaner_respaldo'), false) then
    raise exception 'Esta función no está activa para este antro.' using errcode = 'P0001';
  end if;

  -- Se aceptan espacios y guiones (el boleto lo muestra "AB1 2C3").
  v_codigo := lower(regexp_replace(coalesce(p_codigo, ''), '[\s-]', '', 'g'));
  if v_codigo !~ '^[0-9a-f]*$' then
    raise exception 'El código solo lleva números y letras de la A a la F.' using errcode = 'P0001';
  end if;
  if length(v_codigo) < 6 then
    raise exception 'Escribe los 6 caracteres del código del boleto.' using errcode = 'P0001';
  end if;
  if length(v_codigo) > 12 then
    raise exception 'El código es más largo que el del boleto. Escribe solo el código o escanea el QR.' using errcode = 'P0001';
  end if;

  -- Solo reservas de esta noche y de este antro, a lo más 6 (para saber si
  -- son más de 5).
  v_noche := public.club_fecha_operacion(p_club_id, now());
  select jsonb_agg(q.fila), count(*) into v_coinciden, v_n
  from (
    select jsonb_build_object(
             'reservation_id', r.id,
             'qr', r.qr_code,
             -- Nombre recortado: el de pila y la inicial del siguiente.
             'nombre', split_part(btrim(r.cliente_nombre), ' ', 1)
                       || coalesce(' ' || nullif(left(split_part(btrim(r.cliente_nombre), ' ', 2), 1), '') || '.', ''),
             'personas', r.personas) as fila
    from public.reservations r
    where r.club_id = p_club_id
      and r.fecha = v_noche
      and r.qr_code is not null
      and lower(right(r.qr_code, length(v_codigo))) = v_codigo
    order by r.created_at, r.id
    limit 6
  ) q;

  if coalesce(v_n, 0) = 0 then
    raise exception 'No hay ninguna reserva de esta noche con ese código.' using errcode = 'P0001';
  end if;

  if p_reservation_id is not null then
    -- La elegida de la lista: tiene que ser una de las que coinciden.
    select e ->> 'qr' into v_qr from jsonb_array_elements(v_coinciden) e
    where (e ->> 'reservation_id')::uuid = p_reservation_id;
    if v_qr is null then
      raise exception 'No hay ninguna reserva de esta noche con ese código.' using errcode = 'P0001';
    end if;
  elsif v_n = 1 then
    v_qr := v_coinciden -> 0 ->> 'qr';
  elsif v_n <= 5 then
    -- Varias: se devuelven para elegir (sin QR), nunca se escanea a ciegas.
    return jsonb_build_object(
      'ambiguo', true,
      'opciones', (select jsonb_agg(e - 'qr') from jsonb_array_elements(v_coinciden) e));
  else
    raise exception 'Hay más de una reserva de esta noche con ese código. Escribe más caracteres o escanea el QR.' using errcode = 'P0001';
  end if;

  -- El mismo camino que la cámara.
  return public.puerta_escanear(v_qr);
end;
$$;
revoke all on function public.puerta_escanear_codigo(uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.puerta_escanear_codigo(uuid, text, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3) Entrada confirmada sin señal, enviada al volver la señal
-- ---------------------------------------------------------------------------
-- Buscar la clave de un envío sin recorrer todos los eventos del antro.
create index caja_eventos_puerta_clave on public.caja_eventos (club_id, (detalle ->> 'clave'))
  where tipo = 'puerta_entrada_diferida';

create function public.puerta_entrada_diferida(p_club_id uuid, p_reservation_id uuid, p_clave uuid,
                                               p_escaneado_en timestamptz)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_qr text;
  v_res public.reservations%rowtype;
  v_zona text;
  v_previa text;
begin
  if not coalesce(public.caja_tiene_permiso(p_club_id, 'puerta'), false) then
    raise exception 'No tienes permiso para la puerta de este antro.' using errcode = 'P0001';
  end if;
  if p_reservation_id is null or p_clave is null then
    raise exception 'Faltan datos de la entrada.' using errcode = 'P0001';
  end if;
  -- hora_local: la hora de la entrada en la zona del antro, para la pantalla.
  select coalesce(c.zona_horaria, 'America/Mexico_City') into v_zona from public.clubs c where c.id = p_club_id;

  -- Reintento del mismo envío (respuesta perdida): ya quedó, no es error.
  -- Va ANTES de revisar la bandera: si la apagaron entre el envío y el
  -- reintento, lo que sí se guardó se reporta como guardado. La clave vale
  -- solo para su reserva y su antro.
  select e.detalle ->> 'reservation_id' into v_previa
  from public.caja_eventos e
  where e.club_id = p_club_id
    and e.tipo = 'puerta_entrada_diferida'
    and e.detalle ->> 'clave' = p_clave::text
    and e.hecho_por = auth.uid()
  limit 1;
  if v_previa is not null then
    if v_previa is distinct from p_reservation_id::text then
      raise exception 'Esa clave de envío ya se usó con otra reserva.' using errcode = 'P0001';
    end if;
    select * into v_res from public.reservations r where r.id = p_reservation_id and r.club_id = p_club_id;
    return jsonb_build_object('resultado', 'ya_enviada', 'entrada_en', v_res.entrada_en,
      'hora_local', to_char(v_res.entrada_en at time zone v_zona, 'HH24:MI'));
  end if;

  if not coalesce(public.funcion_activa(p_club_id, 'escaner_respaldo'), false) then
    raise exception 'Esta función no está activa para este antro.' using errcode = 'P0001';
  end if;

  select r.qr_code into v_qr from public.reservations r
  where r.id = p_reservation_id and r.club_id = p_club_id;
  if v_qr is null then
    raise exception 'Reserva no encontrada en tu antro' using errcode = 'P0001';
  end if;

  begin
    perform public.puerta_escanear(v_qr);
    perform public.puerta_confirmar_entrada(p_reservation_id);
  exception when raise_exception then
    -- Otra persona u otro teléfono la confirmó mientras tanto: no se
    -- registra dos veces y se dice quién (tú u otra cuenta) y a qué hora.
    if sqlerrm like 'Esta reserva ya entró%' then
      select * into v_res from public.reservations r where r.id = p_reservation_id and r.club_id = p_club_id;
      return jsonb_build_object(
        'resultado', 'ya_entro',
        'por_ti', coalesce(v_res.entrada_por = auth.uid(), false),
        'entrada_en', v_res.entrada_en,
        'hora_local', to_char(v_res.entrada_en at time zone v_zona, 'HH24:MI'),
        'mensaje', sqlerrm);
    end if;
    raise;
  end;

  select * into v_res from public.reservations r where r.id = p_reservation_id and r.club_id = p_club_id;
  perform public.caja_evento(p_club_id, null, null, 'puerta_entrada_diferida',
    jsonb_build_object('reservation_id', p_reservation_id, 'clave', p_clave,
                       'escaneado_en', p_escaneado_en, 'recibido_en', now()));
  return jsonb_build_object('resultado', 'entro', 'entrada_en', v_res.entrada_en,
    'hora_local', to_char(v_res.entrada_en at time zone v_zona, 'HH24:MI'));
end;
$$;
revoke all on function public.puerta_entrada_diferida(uuid, uuid, uuid, timestamptz) from public, anon, authenticated;
grant execute on function public.puerta_entrada_diferida(uuid, uuid, uuid, timestamptz) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4) ¿El boleto muestra el código corto? Solo con la bandera encendida.
--    Recibe el QR completo (quien lo tiene ya ve el boleto entero) y solo
--    contesta sí o no.
-- ---------------------------------------------------------------------------
create function public.boleto_muestra_codigo(p_qr text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select public.funcion_activa(r.club_id, 'escaner_respaldo')
       from public.reservations r
      where r.qr_code = trim(p_qr)),
    false);
$$;
revoke all on function public.boleto_muestra_codigo(text) from public, anon, authenticated;
grant execute on function public.boleto_muestra_codigo(text) to anon, authenticated, service_role;

-- (commit propio del archivo: lo pone el bloque)

-- ===== T6 · sql/post-junta-3/30-antifraude-rps.sql (sha256 b0a7c70e800b) =====
-- ============================================================================
-- AntroApp — Revisión de RPs (antifraude), bloque 3 de la noche 4
-- Fecha: 2026-11-27. Rollback: sql/post-junta-3/30-antifraude-rps-rollback.sql
-- Pruebas (dev): node scripts/dev/probar-fraude-dominio.mjs
--                node scripts/dev/probar-fraude.mjs
--                node scripts/dev/probar-fraude-carga.mjs
--                node scripts/dev/probar-fraude-pantalla.mjs
-- Requiere: 00-funciones-club.sql (funcion_activa), pase 1 (caja por mesa,
-- grupos, es_gerente_o_dueno, club_es_dueno_grupo) y pgcrypto (extensions).
--
-- Qué hace:
--   - 3 reglas por antro (cliente repetido entre RPs, ráfaga de reservas,
--     consumo atípico), cada una con on/off y umbrales enteros con valor por
--     defecto y límites (fraude_catalogo). Sin fila propia: la regla está
--     encendida con los valores por defecto.
--   - La detección se calcula BAJO PEDIDO (fraude_detectar), como mucho una
--     vez cada 2 minutos por antro, con datos que ya existen: reservations y
--     la caja por mesa. NO agrega triggers ni redefine funciones existentes.
--   - Las alertas no se duplican: volver a buscar actualiza la evidencia de
--     las que siguen "Por revisar", marca las que ya no se cumplen
--     (ya_no_aplica_en) y no toca las ya revisadas.
--   - Revisión: revisar → descartada | confirmada (y reabrir), siempre con
--     nota; la bitácora guarda quién, cuándo, de, a, nota y la evidencia de
--     ese momento.
--   - Quién: gerente activo del antro, su dueño, el dueño de su grupo y el
--     admin. El staff puro y los RPs no ven nada (ni sobre sí mismos).
--   - Todo detrás de la bandera por antro 'antifraude' (apagada por defecto).
--   - Las tablas no se tocan por la API: todo pasa por estas funciones.
--   - Teléfonos: la evidencia y las notas solo llevan los 4 últimos dígitos
--     (******1234); el sujeto de "cliente repetido" es un HMAC con una clave
--     de la instalación que no se lee por la API.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

-- ---------------------------------------------------------------------------
-- Catálogo fijo: reglas, parámetros, valor por defecto y límites (enteros).
-- ---------------------------------------------------------------------------
create function public.fraude_catalogo()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'cliente_repetido', jsonb_build_object(
      'dias',    jsonb_build_object('etiqueta', 'Días hacia atrás', 'defecto', 30, 'min', 1, 'max', 180),
      'min_rps', jsonb_build_object('etiqueta', 'RPs distintos', 'defecto', 2, 'min', 2, 'max', 10)),
    'rafaga', jsonb_build_object(
      'min_reservas', jsonb_build_object('etiqueta', 'Reservas', 'defecto', 8, 'min', 3, 'max', 100),
      'minutos',      jsonb_build_object('etiqueta', 'Minutos', 'defecto', 10, 'min', 1, 'max', 240)),
    'consumo_atipico', jsonb_build_object(
      'pct_bajo',          jsonb_build_object('etiqueta', '% de la mediana (bajo)', 'defecto', 20, 'min', 1, 'max', 90),
      'min_cuentas_bajas', jsonb_build_object('etiqueta', 'Cuentas bajas por semana', 'defecto', 3, 'min', 1, 'max', 50),
      'factor_alto',       jsonb_build_object('etiqueta', 'Veces la mediana (alto)', 'defecto', 5, 'min', 2, 'max', 50),
      'muestra_minima',    jsonb_build_object('etiqueta', 'Cuentas mínimas para la mediana', 'defecto', 20, 'min', 5, 'max', 1000),
      'dias_referencia',   jsonb_build_object('etiqueta', 'Días de referencia', 'defecto', 60, 'min', 7, 'max', 365)));
$$;
revoke all on function public.fraude_catalogo() from public, anon;
grant execute on function public.fraude_catalogo() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.fraude_reglas (
  club_id      uuid not null references public.clubs (id) on delete cascade,
  regla        text not null check (regla in ('cliente_repetido', 'rafaga', 'consumo_atipico')),
  activa       boolean not null default true,
  parametros   jsonb not null default '{}'::jsonb,
  cambiado_por uuid references public.profiles (id) on delete set null,
  cambiado_en  timestamptz not null default now(),
  primary key (club_id, regla)
);

create table public.fraude_reglas_cambios (
  id        bigint generated always as identity primary key,
  club_id   uuid not null references public.clubs (id) on delete cascade,
  regla     text not null,
  antes     jsonb,                 -- null = estaba con los valores por defecto
  despues   jsonb not null,        -- {activa, parametros}
  hecho_por uuid references public.profiles (id) on delete set null,
  hecho_en  timestamptz not null default now()
);
create index fraude_reglas_cambios_club on public.fraude_reglas_cambios (club_id, hecho_en desc);

create table public.fraude_alertas (
  id              uuid primary key default gen_random_uuid(),
  club_id         uuid not null references public.clubs (id) on delete cascade,
  regla           text not null check (regla in ('cliente_repetido', 'rafaga', 'consumo_atipico')),
  sujeto          text not null,    -- clave estable del sujeto (nunca un teléfono en claro)
  ventana_inicio  date not null,    -- noche (o lunes de la semana) de la alerta
  ventana_fin     date not null,
  rp_id           uuid references public.profiles (id) on delete set null,
  rp_ids          uuid[] not null default '{}',
  resumen         text not null,
  evidencia       jsonb not null,
  estado          text not null default 'revisar' check (estado in ('revisar', 'descartada', 'confirmada')),
  creada_en       timestamptz not null default now(),
  actualizada_en  timestamptz not null default now(),
  ya_no_aplica_en timestamptz,      -- "Por revisar" que en una búsqueda posterior ya no se cumplió
  revisada_por    uuid references public.profiles (id) on delete set null,
  revisada_en     timestamptz,
  unique (club_id, regla, sujeto, ventana_inicio)
);
create index fraude_alertas_club_ventana on public.fraude_alertas (club_id, ventana_inicio desc);
-- Cliente repetido: una sola alerta por (teléfono, RP que llega), sin
-- importar la noche; una pareja descartada no vuelve a salir.
create unique index fraude_alertas_cliente_unica on public.fraude_alertas (club_id, regla, sujeto)
  where regla = 'cliente_repetido';

create table public.fraude_alertas_cambios (
  id        bigint generated always as identity primary key,
  alerta_id uuid not null references public.fraude_alertas (id) on delete cascade,
  club_id   uuid not null references public.clubs (id) on delete cascade,
  de        text not null,
  a         text not null,
  nota      text not null,          -- ya enmascarada
  resumen   text not null,          -- lo que decía la alerta en ese momento
  evidencia jsonb not null,         -- la evidencia con la que se decidió
  hecho_por uuid references public.profiles (id) on delete set null,
  hecho_en  timestamptz not null default now()
);
create index fraude_alertas_cambios_alerta on public.fraude_alertas_cambios (alerta_id, hecho_en);

-- Última búsqueda por antro (límite de una cada 2 minutos y lo que encontró).
create table public.fraude_detecciones (
  club_id   uuid primary key references public.clubs (id) on delete cascade,
  hecho_en  timestamptz not null,
  hecho_por uuid references public.profiles (id) on delete set null,
  desde     date,
  hasta     date,
  resumen   jsonb
);

-- Clave de la instalación para el HMAC del teléfono. Solo la leen las
-- funciones (dueño postgres): ni anon, ni authenticated, ni service_role.
create table public.fraude_secreto (
  id    boolean primary key default true check (id),
  clave text not null
);
insert into public.fraude_secreto (clave) values (encode(extensions.gen_random_bytes(32), 'hex'));

-- Sin acceso directo por la API (en producción lo nuevo nace abierto a anon
-- y authenticated: se quita explícito). Todo pasa por las funciones.
alter table public.fraude_reglas enable row level security;
alter table public.fraude_reglas_cambios enable row level security;
alter table public.fraude_alertas enable row level security;
alter table public.fraude_alertas_cambios enable row level security;
alter table public.fraude_detecciones enable row level security;
alter table public.fraude_secreto enable row level security;
revoke all on public.fraude_reglas, public.fraude_reglas_cambios, public.fraude_alertas,
              public.fraude_alertas_cambios, public.fraude_detecciones
  from public, anon, authenticated;
grant all on public.fraude_reglas, public.fraude_reglas_cambios, public.fraude_alertas,
             public.fraude_alertas_cambios, public.fraude_detecciones
  to service_role;
revoke all on public.fraude_secreto from public, anon, authenticated, service_role;
revoke all on sequence public.fraude_reglas_cambios_id_seq, public.fraude_alertas_cambios_id_seq
  from public, anon, authenticated;
grant usage, select on sequence public.fraude_reglas_cambios_id_seq, public.fraude_alertas_cambios_id_seq
  to service_role;

-- ---------------------------------------------------------------------------
-- Ayudantes internos (no se llaman desde la API)
-- ---------------------------------------------------------------------------

-- Quién revisa a los RPs de un antro: el admin, su dueño, su gerente activo
-- (es_gerente_o_dueno) o el dueño de su grupo. El staff puro y el RP no.
create function public.fraude_puede_revisar(p_club_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    auth.uid() is not null
    and public.current_role_name() is not null
    and (coalesce(public.es_gerente_o_dueno(p_club_id), false)
         or coalesce(public.club_es_dueno_grupo(p_club_id), false)),
    false);
$$;
revoke all on function public.fraude_puede_revisar(uuid) from public, anon, authenticated;
grant execute on function public.fraude_puede_revisar(uuid) to service_role;

-- Autoriza primero y luego revisa la bandera. Un antro inexistente da el
-- mismo aviso que uno ajeno (no se adivina qué antros existen).
create function public.fraude_autorizar(p_club_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_club_id is null
     or not coalesce(public.fraude_puede_revisar(p_club_id), false)
     or not exists (select 1 from public.clubs c where c.id = p_club_id) then
    raise exception 'No tienes permiso para revisar a los RPs de este antro.' using errcode = 'P0001';
  end if;
  if not coalesce(public.funcion_activa(p_club_id, 'antifraude'), false) then
    raise exception 'Esta función no está activa para este antro.' using errcode = 'P0001';
  end if;
end;
$$;
revoke all on function public.fraude_autorizar(uuid) from public, anon, authenticated;
grant execute on function public.fraude_autorizar(uuid) to service_role;

-- Parámetros efectivos de una regla: los por defecto, encima los guardados.
create function public.fraude_parametros(p_club_id uuid, p_regla text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(k.key,
           coalesce(case when jsonb_typeof(r.parametros -> k.key) = 'number' then r.parametros -> k.key end,
                    k.value -> 'defecto')), '{}'::jsonb)
  from jsonb_each(public.fraude_catalogo() -> p_regla) k
  left join public.fraude_reglas r on r.club_id = p_club_id and r.regla = p_regla;
$$;
revoke all on function public.fraude_parametros(uuid, text) from public, anon, authenticated;
grant execute on function public.fraude_parametros(uuid, text) to service_role;

create function public.fraude_regla_activa(p_club_id uuid, p_regla text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select r.activa from public.fraude_reglas r where r.club_id = p_club_id and r.regla = p_regla), true);
$$;
revoke all on function public.fraude_regla_activa(uuid, text) from public, anon, authenticated;
grant execute on function public.fraude_regla_activa(uuid, text) to service_role;

-- Teléfono a 10 dígitos, tolerante a como lo teclean los RPs: se quedan
-- solo los dígitos y se quita el prefijo 52 / 521 / 044 / 045 / 01 / 1.
-- Lo que no da 10 dígitos es "ilegible" (se cuenta en el resumen).
-- Sin "set search_path" a propósito: así Postgres la mete dentro de la
-- consulta (inlining) y no paga una llamada por reserva. No es security
-- definer y solo usa funciones de pg_catalog, escritas con su esquema.
create function public.fraude_tel10(p text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  -- La MISMA clave que lista_negra_tel (40) y claveTelefono
  -- (lib/domain/whatsapp.ts): 10 dígitos si es de México en una forma
  -- conocida; si no, todos los dígitos (8 a 15); si no, NULL. Ya no se quita
  -- un "1" inicial (convertía un +1 212 555 1234 en un número de México).
  select case
    when d ~ '^[0-9]{10}$' then d
    when d ~ '^52[0-9]{10}$' then substr(d, 3)
    when d ~ '^521[0-9]{10}$' then substr(d, 4)
    when d ~ '^04[45][0-9]{10}$' then substr(d, 4)
    when d ~ '^01[0-9]{10}$' then substr(d, 3)
    when char_length(d) between 8 and 15 then d
  end
  from (select pg_catalog.regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g') as d) x;
$$;
revoke all on function public.fraude_tel10(text) from public, anon, authenticated;
grant execute on function public.fraude_tel10(text) to service_role;

-- "5512345678" -> "******5678".
create function public.fraude_enmascarar_tel(p_tel10 text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_tel10 is null or length(p_tel10) < 4 then null else '******' || right(p_tel10, 4) end;
$$;
revoke all on function public.fraude_enmascarar_tel(text) from public, anon, authenticated;
grant execute on function public.fraude_enmascarar_tel(text) to service_role;

-- En texto libre (notas): toda secuencia de 10 o más dígitos (con espacios,
-- guiones, puntos o paréntesis entre ellos) queda como ******1234.
create function public.fraude_enmascarar_texto(p text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text := p;
  m text;
begin
  if p is null then
    return null;
  end if;
  for m in select (regexp_matches(p, '\+?[0-9](?:[ ().-]*[0-9]){9,}', 'g'))[1] loop
    v := replace(v, m, '******' || right(regexp_replace(m, '[^0-9]', '', 'g'), 4));
  end loop;
  return v;
end;
$$;
revoke all on function public.fraude_enmascarar_texto(text) from public, anon, authenticated;
grant execute on function public.fraude_enmascarar_texto(text) to service_role;

-- Nombre de un perfil SOLO si es del antro, su dueño o del grupo del antro
-- (p. ej. el dueño de grupo): nunca nombres de cuentas de otros antros. El
-- admin sale sin nombre ("Administración" en la pantalla).
create function public.fraude_nombre(p_club_id uuid, p_profile_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select p.nombre from public.profiles p
   where p.id = p_profile_id
     and (p.club_id = p_club_id
          or exists (select 1 from public.clubs c where c.id = p_club_id and c.dueno_id = p.id)
          or exists (select 1 from public.grupo_miembros m
                       join public.grupo_clubs gc on gc.grupo_id = m.grupo_id
                      where gc.club_id = p_club_id and m.profile_id = p.id));
$$;
revoke all on function public.fraude_nombre(uuid, uuid) from public, anon, authenticated;
grant execute on function public.fraude_nombre(uuid, uuid) to service_role;

-- ---------------------------------------------------------------------------
-- Para la app
-- ---------------------------------------------------------------------------

-- Antros que quien llama puede revisar, con su bandera. Sin permiso (dado
-- de baja, contraseña temporal, otro rol) devuelve vacío: la pantalla
-- distingue "sin permiso" de "no está activa".
create function public.fraude_mis_antros()
returns table (club_id uuid, nombre text, zona_horaria text, activa boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id, c.nombre, c.zona_horaria, coalesce(public.funcion_activa(c.id, 'antifraude'), false)
    from public.clubs c
   where auth.uid() is not null
     and coalesce(public.fraude_puede_revisar(c.id), false)
   order by c.nombre, c.id;
$$;
revoke all on function public.fraude_mis_antros() from public, anon;
grant execute on function public.fraude_mis_antros() to authenticated, service_role;

create function public.fraude_reglas_leer(p_club_id uuid)
returns table (regla text, activa boolean, parametros jsonb, limites jsonb, propia boolean,
               cambiado_en timestamptz, cambiado_por_nombre text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.fraude_autorizar(p_club_id);
  return query
    select k.key, public.fraude_regla_activa(p_club_id, k.key), public.fraude_parametros(p_club_id, k.key),
           k.value, r.club_id is not null, r.cambiado_en, public.fraude_nombre(p_club_id, r.cambiado_por)
      from jsonb_each(public.fraude_catalogo()) k
      left join public.fraude_reglas r on r.club_id = p_club_id and r.regla = k.key
     order by array_position(array['cliente_repetido', 'rafaga', 'consumo_atipico'], k.key);
end;
$$;
revoke all on function public.fraude_reglas_leer(uuid) from public, anon;
grant execute on function public.fraude_reglas_leer(uuid) to authenticated, service_role;

-- Guarda una regla: on/off y los umbrales que se manden (los demás se quedan
-- como estaban). Valida contra el catálogo y deja el cambio en la bitácora.
create function public.fraude_regla_guardar(p_club_id uuid, p_regla text, p_activa boolean, p_parametros jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_cat jsonb := public.fraude_catalogo() -> p_regla;
  v_antes jsonb;
  v_nuevos jsonb;
  v_par record;
  v_lim jsonb;
  v_num numeric;
  v_activa boolean;
begin
  perform public.fraude_autorizar(p_club_id);
  if p_regla is null or v_cat is null then
    raise exception 'Esa regla no existe.' using errcode = 'P0001';
  end if;
  if p_parametros is not null and jsonb_typeof(p_parametros) <> 'object' then
    raise exception 'Los umbrales no son válidos.' using errcode = 'P0001';
  end if;

  v_nuevos := public.fraude_parametros(p_club_id, p_regla);
  for v_par in select key, value from jsonb_each(coalesce(p_parametros, '{}'::jsonb)) loop
    v_lim := v_cat -> v_par.key;
    if v_lim is null then
      raise exception 'Ese umbral no existe para esta regla.' using errcode = 'P0001';
    end if;
    if jsonb_typeof(v_par.value) <> 'number' then
      raise exception '«%» debe ser un número entero.', v_lim ->> 'etiqueta' using errcode = 'P0001';
    end if;
    v_num := (v_par.value #>> '{}')::numeric;
    if v_num <> trunc(v_num) then
      raise exception '«%» debe ser un número entero.', v_lim ->> 'etiqueta' using errcode = 'P0001';
    end if;
    if v_num < (v_lim ->> 'min')::numeric or v_num > (v_lim ->> 'max')::numeric then
      raise exception '«%» debe estar entre % y %.', v_lim ->> 'etiqueta', v_lim ->> 'min', v_lim ->> 'max'
        using errcode = 'P0001';
    end if;
    v_nuevos := v_nuevos || jsonb_build_object(v_par.key, v_num::bigint);
  end loop;

  select jsonb_build_object('activa', r.activa, 'parametros', public.fraude_parametros(p_club_id, p_regla))
    into v_antes
    from public.fraude_reglas r where r.club_id = p_club_id and r.regla = p_regla
    for update;
  v_activa := coalesce(p_activa, public.fraude_regla_activa(p_club_id, p_regla));

  if coalesce(v_antes, jsonb_build_object('activa', true, 'parametros', public.fraude_parametros(p_club_id, p_regla)))
     = jsonb_build_object('activa', v_activa, 'parametros', v_nuevos) then
    return;
  end if;

  insert into public.fraude_reglas (club_id, regla, activa, parametros, cambiado_por)
  values (p_club_id, p_regla, v_activa, v_nuevos, auth.uid())
  on conflict (club_id, regla) do update
    set activa = excluded.activa, parametros = excluded.parametros,
        cambiado_por = excluded.cambiado_por, cambiado_en = now();

  insert into public.fraude_reglas_cambios (club_id, regla, antes, despues, hecho_por)
  values (p_club_id, p_regla, v_antes, jsonb_build_object('activa', v_activa, 'parametros', v_nuevos), auth.uid());
end;
$$;
revoke all on function public.fraude_regla_guardar(uuid, text, boolean, jsonb) from public, anon;
grant execute on function public.fraude_regla_guardar(uuid, text, boolean, jsonb) to authenticated, service_role;

create function public.fraude_reglas_cambios_leer(p_club_id uuid, p_limite integer default 30)
returns table (id bigint, regla text, antes jsonb, despues jsonb, hecho_por_nombre text, hecho_en timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.fraude_autorizar(p_club_id);
  return query
    select c.id, c.regla, c.antes, c.despues, public.fraude_nombre(p_club_id, c.hecho_por), c.hecho_en
      from public.fraude_reglas_cambios c
     where c.club_id = p_club_id
     order by c.hecho_en desc, c.id desc
     limit greatest(1, least(coalesce(p_limite, 30), 200));
end;
$$;
revoke all on function public.fraude_reglas_cambios_leer(uuid, integer) from public, anon;
grant execute on function public.fraude_reglas_cambios_leer(uuid, integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Detección bajo pedido. Para un antro y un rango de noches (máx. 63), una
-- vez cada 2 minutos por antro, evalúa las reglas encendidas y guarda las
-- alertas sin duplicar. Sin subconsultas por fila: ventanas y joins.
--
-- Definiciones exactas (también en docs/post-junta-3/fraude.md):
--   cliente_repetido  Teléfono a 10 dígitos (fraude_tel10). Una reserva de
--     RP es una "llegada" del RP X al teléfono si X no tenía otra reserva de
--     ese teléfono en los `dias` días anteriores. Hay alerta si en esa
--     llegada, contando las reservas de RP del teléfono con noche entre
--     "su noche - dias" y "su noche" (hasta esa reserva), hay al menos
--     min_rps RPs distintos. Una alerta por (teléfono, RP que llega): la
--     misma pareja no vuelve a salir (descartada o no) aunque siga
--     reservando; solo un RP nuevo hace otra alerta.
--   rafaga  Ventana: noche operativa en que se CREARON las reservas
--     (created_at, corte 08:00 en la zona del antro). Hay alerta para
--     (RP, noche) si en algún intervalo [t, t + minutos] de esa noche el RP
--     creó al menos min_reservas reservas (source = 'rp').
--   consumo_atipico  Ventana: semana. Mediana de la semana = mediana del
--     consumo (sin anulados) de TODAS las cuentas cuadradas del antro con
--     consumo > 0 cuyas noches caen en los dias_referencia días que terminan
--     el domingo de esa semana; solo si esa muestra tiene al menos
--     muestra_minima cuentas. Para cada RP, sus cuentas cuadradas con
--     consumo > 0 de esa semana: bajo si consumo < round(mediana × pct_bajo
--     / 100) (alerta con min_cuentas_bajas o más); alto si consumo >
--     mediana × factor_alto (alerta con 1 o más).
-- ---------------------------------------------------------------------------
create function public.fraude_detectar(p_club_id uuid, p_desde date, p_hasta date)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
-- Solo mientras corre esta función: sin ciclos anidados. Los CTE se estiman
-- en pocas filas y el planificador a veces cruzaba dos de 10 mil filas con
-- un ciclo anidado (cuadrático, más de 8 s); con hash/merge tarda < 3 s.
set enable_nestloop = off
as $$
declare
  v_zona text;
  v_lunes_desde date;
  v_lunes_hasta date;
  v_domingo_hasta date;
  v_p jsonb;
  v_n_det int;
  v_n_nuevas int;
  v_n_act int;
  v_n_ya_no int;
  v_res jsonb := '{}'::jsonb;
  v_avisos jsonb;
  v_i_desde timestamptz;
  v_i_hasta timestamptz;
  v_dias int;
  v_k int;
  v_min int;
  v_int interval;
  v_ult timestamptz;
  v_tels jsonb;
  v_resumen jsonb;
  v_clave text;
begin
  perform public.fraude_autorizar(p_club_id);
  if p_desde is null or p_hasta is null or p_desde > p_hasta then
    raise exception 'Elige un rango de noches válido.' using errcode = 'P0001';
  end if;
  if p_hasta - p_desde > 62 then
    raise exception 'El rango máximo es de 63 noches.' using errcode = 'P0001';
  end if;
  if p_hasta > public.club_fecha_operacion(p_club_id) + 1 then
    raise exception 'El rango no puede terminar después de mañana.' using errcode = 'P0001';
  end if;

  -- Una búsqueda por antro cada 2 minutos; dos a la vez se forman en fila.
  insert into public.fraude_detecciones (club_id, hecho_en) values (p_club_id, '-infinity')
  on conflict (club_id) do nothing;
  select d.hecho_en into v_ult from public.fraude_detecciones d where d.club_id = p_club_id for update;
  if v_ult > now() - interval '2 minutes' then
    raise exception 'Ya se buscaron alertas de este antro hace menos de 2 minutos. Intenta de nuevo en un momento.'
      using errcode = 'P0001';
  end if;

  select c.zona_horaria into v_zona from public.clubs c where c.id = p_club_id;
  v_lunes_desde := date_trunc('week', p_desde::timestamp)::date;
  v_lunes_hasta := date_trunc('week', p_hasta::timestamp)::date;
  v_domingo_hasta := v_lunes_hasta + 6;
  v_i_desde := (p_desde + time '08:00') at time zone v_zona;
  v_i_hasta := (p_hasta + 1 + time '08:00') at time zone v_zona;

  -- Teléfonos de reservas de RP del rango que no se pueden leer.
  select jsonb_build_object(
           'ilegibles', count(*) filter (where btrim(coalesce(r.cliente_telefono, '')) <> ''
                                           and public.fraude_tel10(r.cliente_telefono) is null),
           'sin_telefono', count(*) filter (where btrim(coalesce(r.cliente_telefono, '')) = ''))
    into v_tels
    from public.reservations r
   where r.club_id = p_club_id and r.source = 'rp' and r.fecha between p_desde and p_hasta;

  -- ---------------- cliente_repetido ----------------
  if public.fraude_regla_activa(p_club_id, 'cliente_repetido') then
    v_p := public.fraude_parametros(p_club_id, 'cliente_repetido');
    v_dias := (v_p ->> 'dias')::int;
    v_k := (v_p ->> 'min_rps')::int;
    -- Clave del HMAC (se lee una vez): sujeto = HMAC-SHA256(antro:teléfono),
    -- no se puede recalcular desde fuera de la base.
    select s.clave into v_clave from public.fraude_secreto s;
    with b as (
      select r.id, r.fecha, r.rp_id, r.created_at, coalesce(r.created_at, '-infinity'::timestamptz) as creada,
             r.status, p.nombre as rp_nombre, public.fraude_tel10(r.cliente_telefono) as tel
        from public.reservations r
        join public.profiles p on p.id = r.rp_id and p.club_id = p_club_id and p.role = 'rp'
       where r.club_id = p_club_id and r.source = 'rp'
         and r.fecha between p_desde - v_dias and p_hasta
    ), candidatos as (
      -- Solo teléfonos que en todo el periodo tienen min_rps RPs distintos.
      select b.tel from b where b.tel is not null group by b.tel having count(distinct b.rp_id) >= v_k
    ), bt as (
      select b.*, lag(b.fecha) over (partition by b.tel, b.rp_id order by b.fecha, b.creada, b.id) as previa_mismo_rp
        from b join candidatos c on c.tel = b.tel
    ), llegadas as (
      select * from bt
       where bt.fecha between p_desde and p_hasta
         and (bt.previa_mismo_rp is null or bt.fecha - bt.previa_mismo_rp > v_dias)
    ), det0 as (
      select e.id as llegada_id, e.tel, e.rp_id, e.fecha,
             count(distinct y.rp_id)::int as n_rps,
             array_agg(distinct y.rp_id order by y.rp_id) as rps,
             jsonb_agg(jsonb_build_object('reservation_id', y.id, 'fecha', y.fecha, 'rp_id', y.rp_id,
                                          'rp_nombre', y.rp_nombre, 'creada_en', y.created_at, 'status', y.status)
                       order by y.fecha, y.creada, y.id) as reservas
        from llegadas e
        join bt y on y.tel = e.tel and y.fecha between e.fecha - v_dias and e.fecha
                 and (y.fecha, y.creada, y.id) <= (e.fecha, e.creada, e.id)
       group by e.id, e.tel, e.rp_id, e.fecha
      having count(distinct y.rp_id) >= v_k
    ), det as (
      -- Una por (teléfono, RP que llega): la llegada más reciente del rango.
      select distinct on (d.tel, d.rp_id) d.*,
             'tel:' || encode(extensions.hmac(p_club_id::text || ':' || d.tel, v_clave, 'sha256'), 'hex') || ':' || d.rp_id as sujeto
        from det0 d
       order by d.tel, d.rp_id, d.fecha desc, d.llegada_id
    ), ins as (
      insert into public.fraude_alertas as a (club_id, regla, sujeto, ventana_inicio, ventana_fin, rp_id, rp_ids, resumen, evidencia)
      select p_club_id, 'cliente_repetido', det.sujeto, det.fecha, det.fecha, det.rp_id, det.rps,
             format('Cliente %s: llega un RP más (%s RPs distintos en %s días)',
                    public.fraude_enmascarar_tel(det.tel), det.n_rps, v_dias),
             jsonb_build_object('telefono', public.fraude_enmascarar_tel(det.tel), 'parametros', v_p,
                                'rp_nombre', (select p.nombre from public.profiles p where p.id = det.rp_id),
                                'rps_distintos', det.n_rps, 'reservas', det.reservas)
        from det
      on conflict (club_id, regla, sujeto) where regla = 'cliente_repetido' do update
        set ventana_inicio = excluded.ventana_inicio, ventana_fin = excluded.ventana_fin, rp_id = excluded.rp_id,
            rp_ids = excluded.rp_ids, resumen = excluded.resumen, evidencia = excluded.evidencia,
            actualizada_en = now(), ya_no_aplica_en = null
        where a.estado = 'revisar' and (a.evidencia is distinct from excluded.evidencia or a.ya_no_aplica_en is not null)
      returning (xmax::text = '0') as nueva
    ), ya_no as (
      update public.fraude_alertas a set ya_no_aplica_en = now()
       where a.club_id = p_club_id and a.regla = 'cliente_repetido' and a.estado = 'revisar'
         and a.ya_no_aplica_en is null and a.ventana_inicio between p_desde and p_hasta
         -- not in (subconsulta con hash), no not exists: con la estimación de
         -- 1 fila del CTE, not exists se vuelve un ciclo anidado cuadrático.
         and a.sujeto not in (select det.sujeto from det)
      returning 1
    )
    select (select count(*) from det), count(*) filter (where nueva), count(*) filter (where not nueva),
           (select count(*) from ya_no)
      into v_n_det, v_n_nuevas, v_n_act, v_n_ya_no from ins;
    v_res := v_res || jsonb_build_object('cliente_repetido', jsonb_build_object('activa', true,
      'detectadas', v_n_det, 'nuevas', v_n_nuevas, 'actualizadas', v_n_act, 'ya_no_aplican', v_n_ya_no));
  else
    v_res := v_res || jsonb_build_object('cliente_repetido', jsonb_build_object('activa', false));
  end if;

  -- ---------------- rafaga ----------------
  if public.fraude_regla_activa(p_club_id, 'rafaga') then
    v_p := public.fraude_parametros(p_club_id, 'rafaga');
    v_min := (v_p ->> 'min_reservas')::int;
    v_int := make_interval(mins => (v_p ->> 'minutos')::int);
    with r as (
      select x.id, x.rp_id, x.created_at, p.nombre as rp_nombre,
             ((x.created_at at time zone v_zona) - interval '8 hours')::date as noche
        from public.reservations x
        join public.profiles p on p.id = x.rp_id and p.club_id = p_club_id and p.role = 'rp'
       where x.club_id = p_club_id and x.source = 'rp' and x.created_at is not null
         and x.created_at >= v_i_desde and x.created_at < v_i_hasta
    ), c as (
      select r.*,
             count(*) over (partition by r.rp_id, r.noche order by r.created_at
                            range between current row and v_int following) as n,
             count(*) over (partition by r.rp_id, r.noche) as total_noche
        from r
    ), mejor as (
      select distinct on (c.rp_id, c.noche) c.rp_id, c.noche, c.rp_nombre, c.created_at as desde, c.n, c.total_noche
        from c where c.n >= v_min
       order by c.rp_id, c.noche, c.n desc, c.created_at, c.id
    ), det as (
      select m.rp_id, m.noche, m.rp_nombre, m.desde, m.n, m.total_noche,
             max(r.created_at) as hasta, jsonb_agg(r.id order by r.created_at, r.id) as ids
        from mejor m
        join r on r.rp_id = m.rp_id and r.noche = m.noche and r.created_at between m.desde and m.desde + v_int
       group by m.rp_id, m.noche, m.rp_nombre, m.desde, m.n, m.total_noche
    ), ins as (
      insert into public.fraude_alertas as a (club_id, regla, sujeto, ventana_inicio, ventana_fin, rp_id, rp_ids, resumen, evidencia)
      select p_club_id, 'rafaga', 'rp:' || det.rp_id, det.noche, det.noche, det.rp_id, array[det.rp_id],
             format('%s reservas creadas en %s min (de %s a %s)', det.n,
                    greatest(1, ceil(extract(epoch from det.hasta - det.desde) / 60))::int,
                    to_char(det.desde at time zone v_zona, 'HH24:MI'), to_char(det.hasta at time zone v_zona, 'HH24:MI')),
             jsonb_build_object('rp_nombre', det.rp_nombre, 'parametros', v_p, 'reservas', det.n,
                                'desde', det.desde, 'hasta', det.hasta, 'total_noche', det.total_noche,
                                'reservation_ids', det.ids)
        from det
      on conflict (club_id, regla, sujeto, ventana_inicio) do update
        set ventana_fin = excluded.ventana_fin, rp_id = excluded.rp_id, rp_ids = excluded.rp_ids,
            resumen = excluded.resumen, evidencia = excluded.evidencia, actualizada_en = now(), ya_no_aplica_en = null
        where a.estado = 'revisar' and (a.evidencia is distinct from excluded.evidencia or a.ya_no_aplica_en is not null)
      returning (xmax::text = '0') as nueva
    ), ya_no as (
      update public.fraude_alertas a set ya_no_aplica_en = now()
       where a.club_id = p_club_id and a.regla = 'rafaga' and a.estado = 'revisar'
         and a.ya_no_aplica_en is null and a.ventana_inicio between p_desde and p_hasta
         and (a.sujeto, a.ventana_inicio) not in (select 'rp:' || det.rp_id, det.noche from det)
      returning 1
    )
    select (select count(*) from det), count(*) filter (where nueva), count(*) filter (where not nueva),
           (select count(*) from ya_no)
      into v_n_det, v_n_nuevas, v_n_act, v_n_ya_no from ins;
    v_res := v_res || jsonb_build_object('rafaga', jsonb_build_object('activa', true,
      'detectadas', v_n_det, 'nuevas', v_n_nuevas, 'actualizadas', v_n_act, 'ya_no_aplican', v_n_ya_no));
  else
    v_res := v_res || jsonb_build_object('rafaga', jsonb_build_object('activa', false));
  end if;

  -- ---------------- consumo_atipico ----------------
  if public.fraude_regla_activa(p_club_id, 'consumo_atipico') then
    v_p := public.fraude_parametros(p_club_id, 'consumo_atipico');
    v_dias := (v_p ->> 'dias_referencia')::int;
    with cu0 as materialized (
      -- Cuentas cuadradas de las noches que hacen falta (índice caja_noches
      -- (club, fecha) y mesa_cuentas_sesion).
      select mc.id as cuenta_id, mc.rp_id, mc.reservation_id, n.fecha_operacion as fecha
        from public.caja_noches n
        join public.mesa_sesiones s on s.noche_id = n.id
        join public.mesa_cuentas mc on mc.sesion_id = s.id and mc.liquidada_en is not null
       where n.club_id = p_club_id
         and n.fecha_operacion between v_lunes_desde + 6 - (v_dias - 1) and v_domingo_hasta
    ), cu as materialized (
      -- Consumo por cuenta con el índice caja_consumos_cuenta (una búsqueda
      -- por cuenta). Un join + group by aquí puede volverse cuadrático si
      -- el planificador cree que caja_consumos es chica.
      select c.*, coalesce((select sum(cc.monto_centavos) from public.caja_consumos cc
                             where cc.cuenta_id = c.cuenta_id and not cc.anulado), 0)::bigint as consumo
        from cu0 c
    ), semanas as (
      select g::date as w from generate_series(v_lunes_desde::timestamp, v_lunes_hasta::timestamp, interval '1 week') g
    ), ref as materialized (
      -- materialized: una fila por semana, calculada UNA vez (si se mete en
      -- el join de abajo, el planificador puede recalcularla por cada cuenta).
      select s.w, count(c.cuenta_id)::int as muestra,
             -- Mediana de enteros: exacta en double; a numeric para redondear igual que la app.
             (percentile_cont(0.5) within group (order by c.consumo))::numeric as mediana
        from semanas s
        left join cu c on c.consumo > 0 and c.fecha between s.w + 6 - (v_dias - 1) and s.w + 6
       group by s.w
    ), rpc as materialized (
      select ref.w, ref.muestra, round(ref.mediana)::bigint as mediana_c,
             round(ref.mediana * (v_p ->> 'pct_bajo')::int / 100.0)::bigint as umbral_bajo,
             ref.mediana * (v_p ->> 'factor_alto')::int as umbral_alto,
             c.cuenta_id, c.rp_id, c.reservation_id, c.fecha, c.consumo, p.nombre as rp_nombre
        from ref
        join cu c on c.fecha between ref.w and ref.w + 6 and c.consumo > 0 and c.rp_id is not null
        join public.profiles p on p.id = c.rp_id and p.club_id = p_club_id and p.role = 'rp'
       where ref.muestra >= (v_p ->> 'muestra_minima')::int
    ), por_rp as (
      select rpc.w, rpc.rp_id, count(*)::int as n from rpc group by rpc.w, rpc.rp_id
    ), tipos as (
      select rpc.*, case when rpc.consumo < rpc.umbral_bajo then 'bajo'
                         when rpc.consumo > rpc.umbral_alto then 'alto' end as tipo
        from rpc
    ), det as (
      select t.w, t.rp_id, t.rp_nombre, t.tipo, t.muestra, t.mediana_c, t.umbral_bajo,
             ceil(t.umbral_alto)::bigint as umbral_alto_c, count(*)::int as n,
             'rp:' || t.rp_id || ':' || t.tipo as sujeto,
             jsonb_agg(jsonb_build_object('cuenta_id', t.cuenta_id, 'reservation_id', t.reservation_id,
                                          'fecha', t.fecha, 'consumo_centavos', t.consumo)
                       order by t.fecha, t.consumo, t.cuenta_id) as cuentas
        from tipos t
       where t.tipo is not null
       group by t.w, t.rp_id, t.rp_nombre, t.tipo, t.muestra, t.mediana_c, t.umbral_bajo, t.umbral_alto
      having (t.tipo = 'bajo' and count(*) >= (v_p ->> 'min_cuentas_bajas')::int) or t.tipo = 'alto'
    ), ins as (
      insert into public.fraude_alertas as a (club_id, regla, sujeto, ventana_inicio, ventana_fin, rp_id, rp_ids, resumen, evidencia)
      select p_club_id, 'consumo_atipico', det.sujeto, det.w, det.w + 6, det.rp_id, array[det.rp_id],
             case when det.tipo = 'bajo'
                  then format('%s cuentas con consumo menor a $%s (%s%% de la mediana del antro, $%s)', det.n,
                              to_char(det.umbral_bajo / 100.0, 'FM999,999,990.00'), v_p ->> 'pct_bajo',
                              to_char(det.mediana_c / 100.0, 'FM999,999,990.00'))
                  else format('%s cuenta(s) con consumo mayor a %s veces la mediana del antro ($%s)', det.n,
                              v_p ->> 'factor_alto', to_char(det.mediana_c / 100.0, 'FM999,999,990.00')) end,
             jsonb_build_object('tipo', det.tipo, 'rp_nombre', det.rp_nombre, 'parametros', v_p,
                                'mediana_centavos', det.mediana_c, 'muestra', det.muestra,
                                'umbral_centavos', case when det.tipo = 'bajo' then det.umbral_bajo else det.umbral_alto_c end,
                                'cuentas_rp_semana', (select pr.n from por_rp pr where pr.w = det.w and pr.rp_id = det.rp_id),
                                'cuentas', det.cuentas)
        from det
      on conflict (club_id, regla, sujeto, ventana_inicio) do update
        set ventana_fin = excluded.ventana_fin, rp_id = excluded.rp_id, rp_ids = excluded.rp_ids,
            resumen = excluded.resumen, evidencia = excluded.evidencia, actualizada_en = now(), ya_no_aplica_en = null
        where a.estado = 'revisar' and (a.evidencia is distinct from excluded.evidencia or a.ya_no_aplica_en is not null)
      returning (xmax::text = '0') as nueva
    ), ya_no as (
      update public.fraude_alertas a set ya_no_aplica_en = now()
       where a.club_id = p_club_id and a.regla = 'consumo_atipico' and a.estado = 'revisar'
         and a.ya_no_aplica_en is null and a.ventana_inicio between v_lunes_desde and v_lunes_hasta
         and (a.sujeto, a.ventana_inicio) not in (select det.sujeto, det.w from det)
      returning 1
    )
    select (select count(*) from det), count(*) filter (where nueva), count(*) filter (where not nueva),
           (select count(*) from ya_no),
           (select coalesce(jsonb_agg(jsonb_build_object('semana', ref.w, 'muestra', ref.muestra) order by ref.w), '[]'::jsonb)
              from ref where ref.muestra < (v_p ->> 'muestra_minima')::int)
      into v_n_det, v_n_nuevas, v_n_act, v_n_ya_no, v_avisos from ins;
    v_res := v_res || jsonb_build_object('consumo_atipico', jsonb_build_object('activa', true,
      'detectadas', v_n_det, 'nuevas', v_n_nuevas, 'actualizadas', v_n_act, 'ya_no_aplican', v_n_ya_no,
      'semanas_sin_muestra', v_avisos));
  else
    v_res := v_res || jsonb_build_object('consumo_atipico', jsonb_build_object('activa', false));
  end if;

  v_resumen := jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'telefonos', v_tels, 'reglas', v_res);
  update public.fraude_detecciones
     set hecho_en = now(), hecho_por = auth.uid(), desde = p_desde, hasta = p_hasta, resumen = v_resumen
   where club_id = p_club_id;
  return v_resumen;
end;
$$;
revoke all on function public.fraude_detectar(uuid, date, date) from public, anon;
grant execute on function public.fraude_detectar(uuid, date, date) to authenticated, service_role;

-- Última búsqueda del antro (para mostrarla al abrir, sin volver a buscar).
create function public.fraude_ultima_deteccion(p_club_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_d public.fraude_detecciones%rowtype;
begin
  perform public.fraude_autorizar(p_club_id);
  select * into v_d from public.fraude_detecciones where club_id = p_club_id and hecho_en > '-infinity';
  if not found then
    return null;
  end if;
  return jsonb_build_object('hecho_en', v_d.hecho_en, 'hecho_por_nombre', public.fraude_nombre(p_club_id, v_d.hecho_por),
                            'desde', v_d.desde, 'hasta', v_d.hasta, 'resumen', v_d.resumen,
                            'siguiente_en', v_d.hecho_en + interval '2 minutes');
end;
$$;
revoke all on function public.fraude_ultima_deteccion(uuid) from public, anon;
grant execute on function public.fraude_ultima_deteccion(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Revisión
-- ---------------------------------------------------------------------------
create function public.fraude_alertas_listar(
  p_club_id uuid, p_estado text default null, p_regla text default null, p_rp_id uuid default null,
  p_desde date default null, p_hasta date default null, p_limite integer default 100, p_desplazamiento integer default 0)
returns table (id uuid, regla text, estado text, ventana_inicio date, ventana_fin date, rp_id uuid,
               rp_nombre text, rp_nombres text[], resumen text, creada_en timestamptz,
               actualizada_en timestamptz, ya_no_aplica_en timestamptz, revisada_en timestamptz,
               revisada_por_nombre text, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.fraude_autorizar(p_club_id);
  if p_estado is not null and p_estado not in ('revisar', 'descartada', 'confirmada') then
    raise exception 'Ese estado no existe.' using errcode = 'P0001';
  end if;
  if p_regla is not null and (public.fraude_catalogo() -> p_regla) is null then
    raise exception 'Esa regla no existe.' using errcode = 'P0001';
  end if;
  return query
    select a.id, a.regla, a.estado, a.ventana_inicio, a.ventana_fin, a.rp_id,
           public.fraude_nombre(p_club_id, a.rp_id),
           coalesce((select array_agg(coalesce(public.fraude_nombre(p_club_id, u.x), 'RP') order by u.o)
                       from unnest(a.rp_ids) with ordinality u(x, o)), '{}'::text[]),
           a.resumen, a.creada_en, a.actualizada_en, a.ya_no_aplica_en, a.revisada_en,
           public.fraude_nombre(p_club_id, a.revisada_por),
           count(*) over ()
      from public.fraude_alertas a
     where a.club_id = p_club_id
       and (p_estado is null or a.estado = p_estado)
       and (p_regla is null or a.regla = p_regla)
       and (p_rp_id is null or p_rp_id = any (a.rp_ids))
       and (p_desde is null or a.ventana_fin >= p_desde)
       and (p_hasta is null or a.ventana_inicio <= p_hasta)
     order by a.ventana_inicio desc, a.creada_en desc, a.id
     limit greatest(1, least(coalesce(p_limite, 100), 200))
    offset greatest(0, coalesce(p_desplazamiento, 0));
end;
$$;
revoke all on function public.fraude_alertas_listar(uuid, text, text, uuid, date, date, integer, integer) from public, anon;
grant execute on function public.fraude_alertas_listar(uuid, text, text, uuid, date, date, integer, integer) to authenticated, service_role;

-- RPs que aparecen en las alertas del antro (para el filtro).
create function public.fraude_alertas_rps(p_club_id uuid)
returns table (rp_id uuid, nombre text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.fraude_autorizar(p_club_id);
  return query
    select distinct u.x, public.fraude_nombre(p_club_id, u.x)
      from public.fraude_alertas a cross join unnest(a.rp_ids) u(x)
     where a.club_id = p_club_id and public.fraude_nombre(p_club_id, u.x) is not null
     order by 2, 1;
end;
$$;
revoke all on function public.fraude_alertas_rps(uuid) from public, anon;
grant execute on function public.fraude_alertas_rps(uuid) to authenticated, service_role;

-- Detalle con evidencia y bitácora (con la evidencia de cada decisión).
-- Alerta inexistente o ajena: mismo aviso.
create function public.fraude_alerta_detalle(p_alerta_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_a public.fraude_alertas%rowtype;
begin
  select * into v_a from public.fraude_alertas where id = p_alerta_id;
  if not found or not coalesce(public.fraude_puede_revisar(v_a.club_id), false) then
    raise exception 'Esa alerta no existe o no es de tu antro.' using errcode = 'P0001';
  end if;
  perform public.fraude_autorizar(v_a.club_id);
  return jsonb_build_object(
    'id', v_a.id, 'club_id', v_a.club_id, 'regla', v_a.regla, 'estado', v_a.estado,
    'ventana_inicio', v_a.ventana_inicio, 'ventana_fin', v_a.ventana_fin,
    'rp_id', v_a.rp_id, 'rp_nombre', public.fraude_nombre(v_a.club_id, v_a.rp_id),
    'resumen', v_a.resumen, 'evidencia', v_a.evidencia,
    'creada_en', v_a.creada_en, 'actualizada_en', v_a.actualizada_en, 'ya_no_aplica_en', v_a.ya_no_aplica_en,
    'revisada_en', v_a.revisada_en, 'revisada_por_nombre', public.fraude_nombre(v_a.club_id, v_a.revisada_por),
    'cambios', coalesce((
      select jsonb_agg(jsonb_build_object('de', c.de, 'a', c.a, 'nota', c.nota, 'resumen', c.resumen,
                                          'evidencia', c.evidencia,
                                          'hecho_por_nombre', public.fraude_nombre(v_a.club_id, c.hecho_por),
                                          'hecho_en', c.hecho_en) order by c.hecho_en, c.id)
        from public.fraude_alertas_cambios c where c.alerta_id = v_a.id), '[]'::jsonb));
end;
$$;
revoke all on function public.fraude_alerta_detalle(uuid) from public, anon;
grant execute on function public.fraude_alerta_detalle(uuid) to authenticated, service_role;

-- revisar → descartada | confirmada, o reabrir (→ revisar). Nota obligatoria
-- (se guarda enmascarada) y foto de la evidencia de ese momento.
create function public.fraude_alerta_cambiar(p_alerta_id uuid, p_estado text, p_nota text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_a public.fraude_alertas%rowtype;
  v_nota text := btrim(coalesce(p_nota, ''));
begin
  select * into v_a from public.fraude_alertas where id = p_alerta_id for update;
  if not found or not coalesce(public.fraude_puede_revisar(v_a.club_id), false) then
    raise exception 'Esa alerta no existe o no es de tu antro.' using errcode = 'P0001';
  end if;
  perform public.fraude_autorizar(v_a.club_id);
  if p_estado is null or p_estado not in ('revisar', 'descartada', 'confirmada') then
    raise exception 'Ese estado no existe.' using errcode = 'P0001';
  end if;
  if char_length(v_nota) < 5 then
    raise exception 'Escribe una nota de al menos 5 caracteres.' using errcode = 'P0001';
  end if;
  if char_length(v_nota) > 1000 then
    raise exception 'La nota no puede pasar de 1000 caracteres.' using errcode = 'P0001';
  end if;
  if v_a.estado = p_estado then
    raise exception 'La alerta ya está en ese estado.' using errcode = 'P0001';
  end if;
  if not coalesce((v_a.estado = 'revisar' and p_estado in ('descartada', 'confirmada'))
                  or (v_a.estado in ('descartada', 'confirmada') and p_estado = 'revisar'), false) then
    raise exception 'Primero vuelve a poner la alerta en revisión.' using errcode = 'P0001';
  end if;

  update public.fraude_alertas
     set estado = p_estado,
         revisada_por = case when p_estado = 'revisar' then null else auth.uid() end,
         revisada_en = case when p_estado = 'revisar' then null else now() end
   where id = v_a.id;
  insert into public.fraude_alertas_cambios (alerta_id, club_id, de, a, nota, resumen, evidencia, hecho_por)
  values (v_a.id, v_a.club_id, v_a.estado, p_estado, public.fraude_enmascarar_texto(v_nota),
          v_a.resumen, v_a.evidencia, auth.uid());
end;
$$;
revoke all on function public.fraude_alerta_cambiar(uuid, text, text) from public, anon;
grant execute on function public.fraude_alerta_cambiar(uuid, text, text) to authenticated, service_role;

-- (commit propio del archivo: lo pone el bloque)

commit;
