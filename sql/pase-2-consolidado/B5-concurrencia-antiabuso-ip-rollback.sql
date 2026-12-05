-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B5 (5 de 9): concurrencia-antiabuso-ip — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-2.md):
--   Q10b  sql/post-junta-3/02-ip-cliente-rollback.sql
--   Q10   sql/post-junta-2/66-reservas-antiabuso-concurrencia-rollback.sql
--   Q9    sql/post-junta-2/72-reservas-antiabuso-rollback.sql
--   Q8    sql/post-junta-2/68-un-antro-por-dueno-candado-rollback.sql
--   Q7    sql/post-junta-2/67-club-photos-listar-rollback.sql
--   Q6    sql/post-junta-2/65-concurrencia-puerta-cobro-rollback.sql
-- Bloque que revierte: sql/pase-2-consolidado/B5-concurrencia-antiabuso-ip.sql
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
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'ip_cliente')), false) then raise exception 'El bloque B5 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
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

-- ===== Q10b · sql/post-junta-3/02-ip-cliente-rollback.sql (sha256 43959da381c8) =====
-- Rollback de sql/post-junta-3/02-ip-cliente.sql: reservations_antiabuso_anon
-- vuelve EXACTAMENTE a la del 66 (primer valor de x-forwarded-for) y se borra
-- ip_cliente(). Si el 50 de post-junta-3 ya está aplicado, primero su rollback
-- (usa ip_cliente()).
-- (begin propio del archivo: lo pone el bloque)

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
  v_ip := nullif(btrim(split_part(coalesce(v_headers ->> 'x-forwarded-for', v_headers ->> 'x-real-ip', ''), ',', 1)), '');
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

drop function if exists public.ip_cliente();

-- (commit propio del archivo: lo pone el bloque)

-- ===== Q10 · sql/post-junta-2/66-reservas-antiabuso-concurrencia-rollback.sql (sha256 080581c605ca) =====
-- ============================================================================
-- AntroApp — Rollback de sql/post-junta-2/66-reservas-antiabuso-concurrencia.sql
-- Regresa reservations_antiabuso_anon() a la versión del 72 (copiada del
-- catálogo de dev el 25/11/2026; el cuerpo es idéntico al de
-- sql/post-junta-2/72-reservas-antiabuso.sql). Sin candados.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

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

  if (select count(*) from public.reserva_intentos r
       where r.club_id = new.club_id and r.telefono_hash = v_tel_hash and r.fecha = new.fecha) >= 3 then
    raise exception 'Ya hay varias reservas con este teléfono para esa noche en este antro.' using errcode = 'P0001';
  end if;

  begin
    v_headers := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    v_headers := null;
  end;
  v_ip := nullif(btrim(split_part(coalesce(v_headers ->> 'x-forwarded-for', v_headers ->> 'x-real-ip', ''), ',', 1)), '');
  if v_ip is not null then
    v_ip_hash := encode(sha256(convert_to('reserva:' || v_ip, 'UTF8')), 'hex');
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

-- (commit propio del archivo: lo pone el bloque)

-- ===== Q9 · sql/post-junta-2/72-reservas-antiabuso-rollback.sql (sha256 a174ced5e5ac) =====
-- Rollback de sql/post-junta-2/72-reservas-antiabuso.sql: quita los límites de
-- la reserva sin cuenta (vuelve a quedar solo la política de forma).
-- (begin propio del archivo: lo pone el bloque)
drop trigger if exists reservations_antiabuso_anon on public.reservations;
drop function if exists public.reservations_antiabuso_anon();
drop table if exists public.reserva_intentos;
-- (commit propio del archivo: lo pone el bloque)

-- ===== Q8 · sql/post-junta-2/68-un-antro-por-dueno-candado-rollback.sql (sha256 e410e2baf983) =====
-- ============================================================================
-- AntroApp — Rollback de 68-un-antro-por-dueno-candado.sql
-- Fecha: 2026-11-25 (rama c-rls). Quita el trigger y su función: "un dueño,
-- un antro" queda solo con la lectura del WITH CHECK del 62 (dos altas a la
-- vez del mismo dueño vuelven a pasar las dos).
-- ============================================================================

drop trigger if exists clubs_un_antro_por_dueno on public.clubs;
drop function if exists public.clubs_un_antro_por_dueno();

-- ===== Q7 · sql/post-junta-2/67-club-photos-listar-rollback.sql (sha256 ddb6b1082936) =====
-- ============================================================================
-- AntroApp — Rollback de 67-club-photos-listar.sql
-- Fecha: 2026-11-25 (rama c-rls). Quita la restrictiva de SELECT: el bucket
-- club-photos vuelve a listarse completo por la API (igual que en
-- sql/esquema/esquema-prod.sql). Vuelve a abrir el hueco del 67.
-- ============================================================================

drop policy if exists club_photos_restrictiva_select on storage.objects;

-- ===== Q6 · sql/post-junta-2/65-concurrencia-puerta-cobro-rollback.sql (sha256 6b581fb58333) =====
-- ============================================================================
-- AntroApp — Rollback de sql/post-junta-2/65-concurrencia-puerta-cobro.sql
-- Regresa puerta_escanear, puerta_confirmar_entrada y caja_registrar_pago a la
-- versión de antes del 65:
--   - las dos de puerta y la de pago CON propina (fase 2): copiadas del
--     catálogo de dev el 25/11/2026 con pg_get_functiondef;
--   - la de pago SIN propina (sin fase 2, como producción): la de
--     sql/2026-11-21-caja-idempotencia.sql, tal cual.
-- Sin cambios de firma: los GRANT se conservan (se dejan explícitos).
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

CREATE OR REPLACE FUNCTION public.puerta_escanear(p_qr text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id uuid;
  v_res public.reservations%rowtype;
begin
  select id into v_id from public.reservations where qr_code = trim(p_qr);
  if v_id is null then
    raise exception 'Reserva no encontrada en tu antro';
  end if;
  v_res := public.puerta_reserva_para_escribir(v_id);

  if coalesce(v_res.puerta_estado, case when v_res.status = 'usada' then 'entro' end)
     is not distinct from 'entro' then
    raise exception 'Esta reserva ya entró';
  end if;

  if v_res.puerta_estado is null then
    update public.reservations
    set puerta_estado = 'en_puerta', en_puerta_en = now(), en_puerta_por = auth.uid()
    where id = v_res.id
    returning * into v_res;
    perform public.caja_evento(v_res.club_id, null, null, 'puerta_escanear',
      jsonb_build_object('reservation_id', v_res.id));
  end if;

  return jsonb_build_object(
    'reservation_id', v_res.id,
    'cliente_nombre', v_res.cliente_nombre,
    'personas', v_res.personas,
    'source', v_res.source,
    'rp_nombre', (select p.nombre from public.profiles p where p.id = v_res.rp_id),
    'puerta_estado', v_res.puerta_estado);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.puerta_confirmar_entrada(p_reservation_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_res public.reservations%rowtype;
begin
  v_res := public.puerta_reserva_para_escribir(p_reservation_id);
  if v_res.puerta_estado is distinct from 'en_puerta' then
    raise exception 'Primero escanea el QR';
  end if;

  update public.reservations
  set puerta_estado = 'entro',
      status = 'usada',
      entrada_en = now(),
      entrada_por = auth.uid(),
      llegada_tarde = public.puerta_es_tarde(v_res.club_id, v_res.fecha, now())
  where id = v_res.id;

  perform public.caja_evento(v_res.club_id, null, null, 'puerta_confirmar_entrada',
    jsonb_build_object('reservation_id', v_res.id));
end;
$function$
;

do $bloque$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'caja_pagos' and column_name = 'propina_centavos') then
    execute $f8$
CREATE OR REPLACE FUNCTION public.caja_registrar_pago(p_sesion_id uuid, p_cuenta_id uuid, p_metodo text, p_monto_centavos bigint, p_referencia text DEFAULT NULL::text, p_clave uuid DEFAULT NULL::uuid, p_saldo_esperado bigint DEFAULT NULL::bigint, p_propina_centavos bigint DEFAULT 0)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_sesion public.mesa_sesiones%rowtype;
  v_previo public.caja_pagos%rowtype;
  v_t record;
  v_saldo bigint;
  v_id uuid;
begin
  if p_clave is not null then
    select * into v_previo from public.caja_pagos
    where registrado_por = auth.uid() and clave_cliente = p_clave;
    if found then
      if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
         or v_previo.metodo is distinct from p_metodo or v_previo.propina_centavos is distinct from coalesce(p_propina_centavos, 0) then
        raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
      end if;
      return v_previo.id;
    end if;
  end if;

  v_sesion := public.caja_sesion_para_escribir(p_sesion_id, 'abierta');
  if not public.caja_tiene_permiso(v_sesion.club_id, 'cobrar') then
    raise exception 'No tienes permiso para cobrar';
  end if;
  if p_metodo is null or p_metodo not in ('efectivo', 'tarjeta', 'otro') then
    raise exception 'Método de pago inválido';
  end if;
  if p_monto_centavos is null or p_monto_centavos < 1 or p_monto_centavos > 100000000 then
    raise exception 'Monto inválido';
  end if;
  if coalesce(p_propina_centavos, 0) < 0 or coalesce(p_propina_centavos, 0) > 100000000 then
    raise exception 'Propina inválida';
  end if;
  if p_cuenta_id is not null
     and not exists (select 1 from public.mesa_cuentas where id = p_cuenta_id and sesion_id = p_sesion_id) then
    raise exception 'La cuenta no es de esta mesa';
  end if;

  if p_saldo_esperado is not null then
    select * into v_t from public.caja_totales_sesion(p_sesion_id);
    v_saldo := v_t.registrado - (v_t.efectivo + v_t.tarjeta + v_t.otro);
    if v_saldo <> p_saldo_esperado then
      raise exception 'El saldo de la mesa cambió mientras cobrabas (ahora es $%). Revisa y vuelve a cobrar.',
        to_char(v_saldo / 100.0, 'FM999,999,990.00');
    end if;
  end if;

  begin
    insert into public.caja_pagos (club_id, noche_id, sesion_id, cuenta_id, metodo, monto_centavos, referencia,
                                   registrado_por, clave_cliente, propina_centavos)
    values (v_sesion.club_id, v_sesion.noche_id, v_sesion.id, p_cuenta_id, p_metodo, p_monto_centavos,
            nullif(trim(p_referencia), ''), auth.uid(), p_clave, coalesce(p_propina_centavos, 0))
    returning id into v_id;
  exception when unique_violation then
    select * into v_previo from public.caja_pagos
    where registrado_por = auth.uid() and clave_cliente = p_clave;
    return v_previo.id;
  end;
  return v_id;
end;
$function$
$f8$;
  else
    execute $f7$
create or replace function public.caja_registrar_pago(
  p_sesion_id uuid, p_cuenta_id uuid, p_metodo text, p_monto_centavos bigint, p_referencia text default null,
  p_clave uuid default null, p_saldo_esperado bigint default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sesion public.mesa_sesiones%rowtype;
  v_previo public.caja_pagos%rowtype;
  v_t record;
  v_saldo bigint;
  v_id uuid;
begin
  if p_clave is not null then
    select * into v_previo from public.caja_pagos
    where registrado_por = auth.uid() and clave_cliente = p_clave;
    if found then
      if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
         or v_previo.metodo is distinct from p_metodo then
        raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
      end if;
      return v_previo.id;
    end if;
  end if;

  v_sesion := public.caja_sesion_para_escribir(p_sesion_id, 'abierta');
  if not public.caja_tiene_permiso(v_sesion.club_id, 'cobrar') then
    raise exception 'No tienes permiso para cobrar';
  end if;
  if p_metodo is null or p_metodo not in ('efectivo', 'tarjeta', 'otro') then
    raise exception 'Método de pago inválido';
  end if;
  if p_monto_centavos is null or p_monto_centavos < 1 or p_monto_centavos > 100000000 then
    raise exception 'Monto inválido';
  end if;
  if p_cuenta_id is not null
     and not exists (select 1 from public.mesa_cuentas where id = p_cuenta_id and sesion_id = p_sesion_id) then
    raise exception 'La cuenta no es de esta mesa';
  end if;

  -- La mesa ya está bloqueada (caja_sesion_para_escribir hace for update):
  -- nadie más registra en ella hasta que esto termine.
  if p_saldo_esperado is not null then
    select * into v_t from public.caja_totales_sesion(p_sesion_id);
    v_saldo := v_t.registrado - (v_t.efectivo + v_t.tarjeta + v_t.otro);
    if v_saldo <> p_saldo_esperado then
      raise exception 'El saldo de la mesa cambió mientras cobrabas (ahora es $%). Revisa y vuelve a cobrar.',
        to_char(v_saldo / 100.0, 'FM999,999,990.00');
    end if;
  end if;

  begin
    insert into public.caja_pagos (club_id, noche_id, sesion_id, cuenta_id, metodo, monto_centavos, referencia,
                                   registrado_por, clave_cliente)
    values (v_sesion.club_id, v_sesion.noche_id, v_sesion.id, p_cuenta_id, p_metodo, p_monto_centavos,
            nullif(trim(p_referencia), ''), auth.uid(), p_clave)
    returning id into v_id;
  exception when unique_violation then
    select * into v_previo from public.caja_pagos
    where registrado_por = auth.uid() and clave_cliente = p_clave;
    if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
       or v_previo.metodo is distinct from p_metodo then
      raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
    end if;
    return v_previo.id;
  end;
  return v_id;
end;
$$
$f7$;
  end if;
end
$bloque$;

revoke all on function public.puerta_escanear(text) from public, anon;
grant execute on function public.puerta_escanear(text) to authenticated;
revoke all on function public.puerta_confirmar_entrada(uuid) from public, anon;
grant execute on function public.puerta_confirmar_entrada(uuid) to authenticated;

-- (commit propio del archivo: lo pone el bloque)

commit;
