-- ============================================================================
-- AntroApp — Huellas con pimienta (HMAC) en los topes de reservas sin cuenta
-- Fecha: 2026-11-28 (noche 7, bloque 3). Rollback: sql/post-junta-6/30-hashes-con-sal-rollback.sql
-- Diseño, pase, rotación y pasos para producción: docs/hashes-con-sal.md
-- Prueba (dev): node scripts/dev/probar-hashes-con-sal.mjs
-- Requiere: sql/post-junta-2/72 y 66 (reserva_intentos y el trigger) y
--           sql/post-junta-3/02-ip-cliente.sql (ip_cliente(); en el pase 2
--           es el Q10b). Extensiones: pgcrypto (extensions.hmac,
--           extensions.gen_random_bytes) y supabase_vault (ya están en
--           producción y en dev).
--
-- Problema: reserva_intentos guarda el teléfono y la IP como sha256 SIN sal.
-- Un teléfono de 10 dígitos o una IPv4 se revierten probando todos los
-- valores posibles. Esas huellas se calculan DENTRO de Postgres (trigger de
-- la reserva sin cuenta, que el anónimo inserta directo por la API), donde no
-- hay variables de entorno de Vercel.
--
-- Solución:
--   huella = HMAC-SHA256(pimienta, sha256_hex(texto)), en hex (64 caracteres)
-- con la pimienta (32 bytes aleatorios en hex) guardada en Supabase Vault:
-- cifrada en reposo, con la llave fuera de la base, y nunca en un respaldo
-- de las tablas de public. Se calcula sobre el sha256 viejo a propósito: así
-- las filas viejas se convierten en el sitio (hmac(pimienta, huella_vieja))
-- sin conocer el teléfono ni la IP, y los topes en curso no se pierden.
--
-- AL APLICAR ESTE ARCHIVO NO CAMBIA NADA: no se crea ninguna pimienta y el
-- trigger calcula exactamente el sha256 de hoy. La pimienta la crea, cuando
-- Diego lo decida, `select public.hash_pimienta_activar();` (SQL Editor).
--
-- 1. hash_pimientas: qué secreto de Vault es la pimienta actual y cuál la
--    anterior (durante una rotación). No guarda el secreto, solo su id.
-- 2. hash_huellas(texto): las huellas para comparar. Elemento 1 = con la que
--    se escribe (actual); elemento 2 = con la anterior, si hay rotación en
--    curso. Sin pimienta: un solo elemento, el sha256 de hoy.
-- 3. reservations_antiabuso_anon: idéntica a la del 02 salvo el cálculo de
--    las huellas (hash_huellas), la comparación (= any) y un candado
--    compartido que la forma detrás de una activación o rotación.
-- 4. hash_pimienta_activar(), hash_pimienta_rotar(), hash_pimienta_retirar()
--    y hash_pimienta_estado(). Las tres primeras solo las corre postgres
--    (SQL Editor): ni anon, ni authenticated, ni service_role.
-- ============================================================================
begin;

-- ---------- 1. Qué pimienta está en uso (sin el secreto) ----------
create table public.hash_pimientas (
  version     integer primary key check (version > 0),
  vault_id    uuid not null unique,                    -- vault.secrets.id
  papel       text not null unique check (papel in ('actual', 'anterior')),
  creada_en   timestamptz not null default now(),
  papel_desde timestamptz not null default now()      -- para 'anterior': cuándo se rotó
);
alter table public.hash_pimientas enable row level security;
-- Sin políticas: nadie la lee por la API. service_role solo lee (no hay
-- secreto aquí); se escribe solo con las funciones de abajo.
revoke all on public.hash_pimientas from public, anon, authenticated, service_role;
grant select on public.hash_pimientas to service_role;

-- Llave del candado entre los triggers (compartido) y activar/rotar/retirar
-- (exclusivo): hashtextextended('antroapp_hash_pimienta', 0).

-- ---------- 2. Huellas para comparar ----------
create function public.hash_huellas(p_texto text)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_base text := encode(sha256(convert_to(p_texto, 'UTF8')), 'hex');
  v_n    integer;
  v_res  text[];
begin
  select count(*) into v_n from public.hash_pimientas;
  if v_n = 0 then
    return array[v_base];  -- sin pimienta: exactamente el sha256 de hoy
  end if;
  select array_agg(encode(extensions.hmac(v_base, s.decrypted_secret, 'sha256'), 'hex')
                   order by (p.papel = 'actual') desc)
    into v_res
    from public.hash_pimientas p
    join vault.decrypted_secrets s on s.id = p.vault_id
   where s.decrypted_secret is not null and char_length(s.decrypted_secret) = 64;
  -- Si falta un secreto en Vault NO se regresa al sha256 sin sal (rompería
  -- la comparación y la privacidad): se detiene, con un error genérico.
  if coalesce(array_length(v_res, 1), 0) <> v_n then
    raise exception 'hash_huellas: falta la pimienta en Vault (ver docs/hashes-con-sal.md)' using errcode = 'XX000';
  end if;
  return v_res;
end;
$$;
revoke all on function public.hash_huellas(text) from public, anon, authenticated;
grant execute on function public.hash_huellas(text) to service_role;

-- ---------- 3. El trigger de reservas sin cuenta ----------
-- Igual a la del 02 (sql/post-junta-3/02-ip-cliente.sql) salvo lo marcado
-- con «huellas»: el candado compartido, hash_huellas y "= any".
CREATE OR REPLACE FUNCTION public.reservations_antiabuso_anon()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  -- Sin claims (SQL Editor, scripts como postgres) current_setting devuelve
  -- '' y ''::json truena: nullif lo vuelve NULL.
  v_rol text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::json ->> 'role', '');
  v_headers json;
  v_ip text;
  v_ip_hash text;
  v_ip_hashes text[];
  v_tel text;
  v_tel_hash text;
  v_tel_hashes text[];
  v_zona text;
  v_hoy date;
begin
  -- Solo el anónimo de la API. Con sesión, service role o postgres: sin cambios.
  if v_rol <> 'anon' then
    return new;
  end if;

  select c.zona_horaria into v_zona
    from public.clubs c
   where c.id = new.club_id
     and c.estado_verificacion = 'verificado'
     and c.suscripcion_activa;
  if v_zona is null then
    raise exception 'Este antro no está recibiendo reservas por ahora.' using errcode = 'P0001';
  end if;

  v_hoy := ((now() at time zone v_zona) - interval '8 hours')::date;
  if new.fecha > v_hoy + 60 then
    raise exception 'Solo se puede reservar hasta 60 días antes.' using errcode = 'P0001';
  end if;

  if new.cliente_nombre is null or char_length(btrim(new.cliente_nombre)) not between 2 and 80 then
    raise exception 'Escribe tu nombre (de 2 a 80 letras).' using errcode = 'P0001';
  end if;
  v_tel := regexp_replace(coalesce(new.cliente_telefono, ''), '\D', '', 'g');
  if char_length(v_tel) not between 10 and 15 then
    raise exception 'Escribe un teléfono de 10 dígitos.' using errcode = 'P0001';
  end if;
  -- huellas: candado compartido (muchas reservas a la vez no se estorban);
  -- activar/rotar/retirar la pimienta lo toman exclusivo, así ninguna
  -- reserva calcula con una pimienta y guarda después de que cambió.
  perform pg_advisory_xact_lock_shared(hashtextextended('antroapp_hash_pimienta', 0));
  -- huellas: [actual, anterior si hay rotación]; sin pimienta, [sha256 de hoy].
  v_tel_hashes := public.hash_huellas(right(v_tel, 10));
  v_tel_hash := v_tel_hashes[1];
  -- Candado por teléfono, antro y noche (hasta que termine la transacción):
  -- dos reservas a la vez del mismo teléfono se forman, y la segunda ya
  -- cuenta la primera. Sin esto las dos veían el mismo conteo y pasaban.
  perform pg_advisory_xact_lock(hashtextextended('reserva_tel|' || new.club_id::text || '|' || v_tel_hash || '|' || new.fecha::text, 0));

  if (select count(*) from public.reserva_intentos r
       where r.club_id = new.club_id and r.telefono_hash = any (v_tel_hashes) and r.fecha = new.fecha) >= 3 then
    raise exception 'Ya hay varias reservas con este teléfono para esa noche en este antro.' using errcode = 'P0001';
  end if;

  begin
    v_headers := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    v_headers := null;
  end;
  -- IP real: public.ip_cliente() (sql/post-junta-3/02). Antes se tomaba el PRIMER
  -- valor de x-forwarded-for, que lo escribe quien llama.
  v_ip := public.ip_cliente();
  if v_ip is not null then
    v_ip_hashes := public.hash_huellas('reserva:' || v_ip);
    v_ip_hash := v_ip_hashes[1];
    -- Igual para el tope por IP (siempre después del de teléfono: mismo orden
    -- en todas las transacciones, sin abrazos mortales).
    perform pg_advisory_xact_lock(hashtextextended('reserva_ip|' || v_ip_hash, 0));
    if (select count(*) from public.reserva_intentos r
         where r.ip_hash = any (v_ip_hashes) and r.creado_en > now() - interval '1 hour') >= 20 then
      raise exception 'Demasiadas reservas desde esta conexión. Intenta de nuevo en una hora.' using errcode = 'P0001';
    end if;
  end if;

  insert into public.reserva_intentos (ip_hash, club_id, telefono_hash, fecha)
  values (v_ip_hash, new.club_id, v_tel_hash, new.fecha);
  -- Limpieza: lo de más de 7 días ya no cuenta para ningún límite.
  delete from public.reserva_intentos where creado_en < now() - interval '7 days';

  return new;
end;
$function$
;
revoke all on function public.reservations_antiabuso_anon() from public, anon, authenticated;

-- ---------- 4. Activar, rotar, retirar y ver el estado ----------
-- Crea un secreto nuevo en Vault (32 bytes aleatorios en hex). Nunca lo
-- devuelve ni lo escribe en otra tabla.
create function public.hash_pimienta_nueva_(p_version integer)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  return vault.create_secret(
    encode(extensions.gen_random_bytes(32), 'hex'),
    'antroapp_hash_pimienta_v' || p_version || '_' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDDHH24MISSUS'),
    'Pimienta de huellas de reserva_intentos (AntroApp). No borrar a mano: docs/hashes-con-sal.md');
end;
$$;
revoke all on function public.hash_pimienta_nueva_(integer) from public, anon, authenticated, service_role;

-- Primera pimienta: convierte en el sitio las huellas viejas (sha256 sin sal)
-- a HMAC con la pimienta nueva, en la misma transacción. Los topes en curso
-- siguen contando y desde ese momento no queda ninguna huella sin sal.
create function public.hash_pimienta_activar()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id  uuid;
  v_sec text;
  v_n   integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('antroapp_hash_pimienta', 0));
  if exists (select 1 from public.hash_pimientas) then
    raise exception 'Ya hay pimienta: para cambiarla usa hash_pimienta_rotar().' using errcode = 'P0001';
  end if;
  v_id := public.hash_pimienta_nueva_(1);
  insert into public.hash_pimientas (version, vault_id, papel) values (1, v_id, 'actual');
  select s.decrypted_secret into v_sec from vault.decrypted_secrets s where s.id = v_id;
  update public.reserva_intentos r
     set telefono_hash = encode(extensions.hmac(r.telefono_hash, v_sec, 'sha256'), 'hex'),
         ip_hash = case when r.ip_hash is null then null
                        else encode(extensions.hmac(r.ip_hash, v_sec, 'sha256'), 'hex') end;
  get diagnostics v_n = row_count;
  v_sec := null;
  return jsonb_build_object('version', 1, 'filas_convertidas', v_n);
end;
$$;
revoke all on function public.hash_pimienta_activar() from public, anon, authenticated, service_role;

-- Cambio de pimienta: la actual pasa a 'anterior' (se sigue comparando con
-- ella) y se crea una nueva actual. Lo viejo no se puede convertir (no se
-- tiene el sha256 de adentro), por eso la ventana: 7 días, lo que dura una
-- fila en reserva_intentos. Después, hash_pimienta_retirar().
create function public.hash_pimienta_rotar()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_actual public.hash_pimientas%rowtype;
  v_id     uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('antroapp_hash_pimienta', 0));
  select * into v_actual from public.hash_pimientas where papel = 'actual';
  if not found then
    raise exception 'No hay pimienta: primero hash_pimienta_activar().' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.hash_pimientas where papel = 'anterior') then
    raise exception 'Ya hay una rotación en curso: primero hash_pimienta_retirar().' using errcode = 'P0001';
  end if;
  update public.hash_pimientas set papel = 'anterior', papel_desde = now() where version = v_actual.version;
  v_id := public.hash_pimienta_nueva_(v_actual.version + 1);
  insert into public.hash_pimientas (version, vault_id, papel) values (v_actual.version + 1, v_id, 'actual');
  return jsonb_build_object('version', v_actual.version + 1, 'anterior', v_actual.version,
                            'retirar_desde', now() + interval '7 days');
end;
$$;
revoke all on function public.hash_pimienta_rotar() from public, anon, authenticated, service_role;

-- Fin de la ventana: borra la pimienta anterior de Vault y las filas que se
-- guardaron con ella. Antes de 7 días se niega, salvo p_forzar (pimienta
-- filtrada: se pierden esos topes a cambio de que nada quede con ella).
create function public.hash_pimienta_retirar(p_forzar boolean default false)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_ant public.hash_pimientas%rowtype;
  v_n   integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('antroapp_hash_pimienta', 0));
  select * into v_ant from public.hash_pimientas where papel = 'anterior';
  if not found then
    raise exception 'No hay pimienta anterior que retirar.' using errcode = 'P0001';
  end if;
  if now() < v_ant.papel_desde + interval '7 days' and not coalesce(p_forzar, false) then
    raise exception 'La ventana termina el %: antes, solo con hash_pimienta_retirar(true).',
      to_char(v_ant.papel_desde + interval '7 days', 'YYYY-MM-DD HH24:MI TZ') using errcode = 'P0001';
  end if;
  delete from public.reserva_intentos where creado_en < v_ant.papel_desde;
  get diagnostics v_n = row_count;
  delete from public.hash_pimientas where version = v_ant.version;
  delete from vault.secrets where id = v_ant.vault_id;
  return jsonb_build_object('retirada', v_ant.version, 'filas_borradas', v_n);
end;
$$;
revoke all on function public.hash_pimienta_retirar(boolean) from public, anon, authenticated, service_role;

-- Estado sin secretos (para verificar en el SQL Editor o desde el servidor).
create function public.hash_pimienta_estado()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'activa', exists (select 1 from public.hash_pimientas where papel = 'actual'),
    'version_actual', (select version from public.hash_pimientas where papel = 'actual'),
    'version_anterior', (select version from public.hash_pimientas where papel = 'anterior'),
    'anterior_desde', (select papel_desde from public.hash_pimientas where papel = 'anterior'),
    'secretos_en_vault', (select count(*) from public.hash_pimientas p join vault.secrets s on s.id = p.vault_id));
$$;
revoke all on function public.hash_pimienta_estado() from public, anon, authenticated;
grant execute on function public.hash_pimienta_estado() to service_role;

commit;
