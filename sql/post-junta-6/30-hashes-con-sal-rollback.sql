-- ============================================================================
-- Rollback de sql/post-junta-6/30-hashes-con-sal.sql
-- Fecha: 2026-11-28 (noche 7, bloque 3). Diseño: docs/hashes-con-sal.md
--
-- 1. reservations_antiabuso_anon vuelve EXACTAMENTE a la del 02
--    (sql/post-junta-3/02-ip-cliente.sql): sha256 sin sal.
-- 2. Si llegó a haber pimienta (hash_pimienta_activar), las filas de
--    reserva_intentos ya son HMAC y no se pueden volver a sha256 (no se tiene
--    el texto): SE BORRAN. Se pierden los topes de reservas sin cuenta de los
--    últimos 7 días (por teléfono y noche) y de la última hora (por IP). No
--    hay otro dato en esa tabla. Si nunca se activó, no se borra nada.
-- 3. Se borran de Vault los secretos de la pimienta, y después las funciones
--    y la tabla hash_pimientas.
-- Toma el mismo candado exclusivo que activar/rotar: espera a las reservas
-- sin cuenta que estén en curso.
-- ============================================================================
begin;

select pg_advisory_xact_lock(hashtextextended('antroapp_hash_pimienta', 0));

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
  v_tel text;
  v_tel_hash text;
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
  v_tel_hash := encode(sha256(convert_to(right(v_tel, 10), 'UTF8')), 'hex');
  -- Candado por teléfono, antro y noche (hasta que termine la transacción):
  -- dos reservas a la vez del mismo teléfono se forman, y la segunda ya
  -- cuenta la primera. Sin esto las dos veían el mismo conteo y pasaban.
  perform pg_advisory_xact_lock(hashtextextended('reserva_tel|' || new.club_id::text || '|' || v_tel_hash || '|' || new.fecha::text, 0));

  if (select count(*) from public.reserva_intentos r
       where r.club_id = new.club_id and r.telefono_hash = v_tel_hash and r.fecha = new.fecha) >= 3 then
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
    v_ip_hash := encode(sha256(convert_to('reserva:' || v_ip, 'UTF8')), 'hex');
    -- Igual para el tope por IP (siempre después del de teléfono: mismo orden
    -- en todas las transacciones, sin abrazos mortales).
    perform pg_advisory_xact_lock(hashtextextended('reserva_ip|' || v_ip_hash, 0));
    if (select count(*) from public.reserva_intentos r
         where r.ip_hash = v_ip_hash and r.creado_en > now() - interval '1 hour') >= 20 then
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

do $$
declare
  v_n integer;
begin
  if exists (select 1 from public.hash_pimientas) then
    delete from public.reserva_intentos;
    get diagnostics v_n = row_count;
    raise notice 'reserva_intentos: % filas con HMAC borradas', v_n;
    delete from vault.secrets s using public.hash_pimientas p where s.id = p.vault_id;
  end if;
end;
$$;

drop function public.hash_pimienta_estado();
drop function public.hash_pimienta_retirar(boolean);
drop function public.hash_pimienta_rotar();
drop function public.hash_pimienta_activar();
drop function public.hash_pimienta_nueva_(integer);
drop function public.hash_huellas(text);
drop table public.hash_pimientas;

commit;
