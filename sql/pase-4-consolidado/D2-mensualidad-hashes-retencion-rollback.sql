-- ============================================================================
-- AntroApp — Pase 4 consolidado, bloque D2 (2 de 2): mensualidad-hashes-retencion — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-4.md):
--   N4    sql/post-junta-6/40-retencion-rollback.sql
--   N3    sql/post-junta-6/30-hashes-con-sal-rollback.sql
--   N2    sql/post-junta-6/20-mensualidad-hallazgos-rollback.sql
-- Bloque que revierte: sql/pase-4-consolidado/D2-mensualidad-hashes-retencion.sql
-- Antes de revertir, la guarda revisa que este bloque esté aplicado y que no haya
-- ninguno posterior aplicado (los rollbacks van en orden inverso).
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-4-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=4
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'El bloque D2 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
end
$guarda$;

-- ===== N4 · sql/post-junta-6/40-retencion-rollback.sql (sha256 d75110304225) =====
-- ============================================================================
-- AntroApp — Rollback de sql/post-junta-6/40-retencion.sql
-- Deja el esquema como antes: quita las funciones y tablas de retención y
-- regresa lista_negra_sin_borrar a la versión de sql/post-junta-3/40.
--
-- OJO: las bajas ya hechas NO se deshacen (los datos anonimizados no
-- vuelven) y su bitácora (cliente_bajas, retencion_ejecuciones) se pierde
-- con el rollback. Si ya hubo bajas en producción, respaldar antes esas dos
-- tablas (solo traen conteos, folio y fechas).
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.retencion_purgar(boolean);
drop function if exists public.retencion_plazo_fijar(text, integer);
drop function if exists public.cliente_baja(text, text, text[], text, boolean, boolean);
drop table if exists public.cliente_bajas;
drop table if exists public.retencion_ejecuciones;
drop table if exists public.retencion_plazos;

-- Versión original (sql/post-junta-3/40-lista-negra.sql), sin el modo anonimizar.
create or replace function public.lista_negra_sin_borrar()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_old    jsonb;
  v_new    jsonb;
  v_tachar boolean;
begin
  if current_user = 'postgres' and current_setting('antroapp.borrado_pruebas', true) = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'DELETE' then
    -- Cascada desde clubs: cuando corre, el antro ya se borró.
    if not exists (select 1 from public.clubs c where c.id = old.club_id) then
      return old;
    end if;
    raise exception 'En la lista negra nada se borra: se desbloquea con motivo (%)', tg_table_name;
  end if;
  if tg_op = 'TRUNCATE' then
    raise exception 'En la lista negra nada se borra: se desbloquea con motivo (%)', tg_table_name;
  end if;

  v_old := to_jsonb(old);
  v_new := to_jsonb(new);
  v_tachar := coalesce(current_setting('antroapp.tachado', true) = 'on', false);
  if tg_table_name = 'lista_negra_eventos' then
    if v_tachar and (v_new - array['hecho_por', 'detalle']) = (v_old - array['hecho_por', 'detalle'])
       and (new.detalle - 'motivo') = (old.detalle - 'motivo')
       and coalesce(new.detalle ->> 'motivo', '[tachado]') = '[tachado]'
       and new.hecho_por is not distinct from old.hecho_por then
      return new;
    end if;
    if (v_new - 'hecho_por') is distinct from (v_old - 'hecho_por')
       or (new.hecho_por is not null and new.hecho_por is distinct from old.hecho_por) then
      raise exception 'La bitácora de la lista negra no se modifica';
    end if;
    return new;
  end if;

  -- club_bloqueos. Tachado: motivo y motivo de desbloqueo a «[tachado]»,
  -- nombre a NULL; nada más.
  if v_tachar then
    if (new.motivo is distinct from old.motivo and new.motivo <> '[tachado]')
       or (new.motivo_desbloqueo is distinct from old.motivo_desbloqueo and new.motivo_desbloqueo is distinct from '[tachado]')
       or (new.nombre is distinct from old.nombre and new.nombre is not null) then
      raise exception 'Solo se puede tachar';
    end if;
    v_old := v_old - array['motivo', 'motivo_desbloqueo', 'nombre'];
    v_new := v_new - array['motivo', 'motivo_desbloqueo', 'nombre'];
  end if;
  if (v_new - array['bloqueado_por', 'desbloqueado_por', 'cliente_id', 'desbloqueado_en', 'motivo_desbloqueo'])
       is distinct from (v_old - array['bloqueado_por', 'desbloqueado_por', 'cliente_id', 'desbloqueado_en', 'motivo_desbloqueo'])
     or (new.bloqueado_por is not null and new.bloqueado_por is distinct from old.bloqueado_por)
     or (new.cliente_id is not null and new.cliente_id is distinct from old.cliente_id) then
    raise exception 'Un bloqueo no se edita: se desbloquea con motivo y se crea otro';
  end if;
  if old.desbloqueado_en is not null then
    if new.desbloqueado_en is distinct from old.desbloqueado_en
       or (new.motivo_desbloqueo is distinct from old.motivo_desbloqueo and not v_tachar)
       or (new.desbloqueado_por is not null and new.desbloqueado_por is distinct from old.desbloqueado_por) then
      raise exception 'Ese bloqueo ya se cerró';
    end if;
  end if;
  return new;
end;
$$;

-- (commit propio del archivo: lo pone el bloque)

-- ===== N3 · sql/post-junta-6/30-hashes-con-sal-rollback.sql (sha256 22aa96c76dfd) =====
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
-- (begin propio del archivo: lo pone el bloque)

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

-- (commit propio del archivo: lo pone el bloque)

-- ===== N2 · sql/post-junta-6/20-mensualidad-hallazgos-rollback.sql (sha256 e988a92ac43f) =====
-- Rollback de sql/post-junta-6/20-mensualidad-hallazgos.sql: regresa las dos
-- funciones de mensualidad a como quedaron con sql/post-junta/08 (copia
-- textual), quita el trigger de RPs y sus funciones y las columnas nuevas.
-- Datos: las suscripciones que el arreglo dejó «Sin suscripción» (primer
-- pago que expiró sin cobrarse) se quedan así; con las funciones viejas son
-- una fila inofensiva y así nadie pierde la publicación por el rollback.
drop trigger if exists reservations_mensualidad_rp on public.reservations;
drop function if exists public.reservations_mensualidad_rp();
drop function if exists public.rp_reservas_pausadas();
drop function if exists public.mensualidad_sin_reservas_rp(uuid);
drop function if exists public.mensualidad_marcar_pago(uuid);

-- 3a/3b. Aplica el estado de una suscripción de Stripe a su antro.
-- Devuelve el estado resultante, o 'viejo' / 'otra' si no se aplicó.
create or replace function public.mensualidad_aplicar_suscripcion(
  p_club uuid, p_sub text, p_customer text, p_status text, p_creado timestamptz,
  p_periodo_fin timestamptz, p_cancelar_al_final boolean, p_price text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_act    public.suscripciones%rowtype;
  v_plan   public.planes%rowtype;
  v_zona   text;
  v_gracia timestamptz;
  v_estado text;
begin
  insert into public.suscripciones (club_id) values (p_club) on conflict (club_id) do nothing;
  select * into v_act from public.suscripciones where club_id = p_club for update;

  -- Otra suscripción del mismo antro mientras la guardada sigue viva: no cambia nada.
  if v_act.stripe_subscription_id is not null and v_act.stripe_subscription_id <> p_sub
     and v_act.estado in ('activa', 'en_gracia') then
    return 'otra';
  end if;
  -- Desorden: un evento más viejo no pisa; del mismo segundo, gana el estado más avanzado.
  if v_act.stripe_subscription_id is not distinct from p_sub and v_act.ultimo_evento_en is not null and (
       p_creado < v_act.ultimo_evento_en
       or (p_creado = v_act.ultimo_evento_en
           and public.mensualidad_rango_status(p_status) < public.mensualidad_rango_status(coalesce(v_act.estado_stripe, 'incomplete')))) then
    return 'viejo';
  end if;

  select * into v_plan from public.planes where stripe_price_id = p_price;
  select coalesce(zona_horaria, 'America/Mexico_City') into v_zona from public.clubs where id = p_club;
  v_gracia := case when v_act.stripe_subscription_id is not distinct from p_sub then v_act.gracia_hasta end;
  if p_status in ('past_due', 'unpaid', 'paused') then
    v_gracia := coalesce(v_gracia, public.siguiente_corte(now() + make_interval(days => coalesce(v_plan.dias_gracia, 7)), v_zona));
    v_estado := case when now() < v_gracia then 'en_gracia' else 'vencida' end;
  elsif p_status in ('canceled', 'incomplete_expired') then
    v_gracia := public.siguiente_corte(now(), v_zona);
    v_estado := 'cancelada';
  elsif p_status in ('active', 'trialing') then
    v_gracia := null;
    v_estado := 'activa';
  else
    v_gracia := null;
    v_estado := 'sin_suscripcion';
  end if;

  update public.suscripciones set
    plan_id = coalesce(v_plan.id, plan_id),
    stripe_subscription_id = p_sub,
    stripe_customer_id = coalesce(p_customer, stripe_customer_id),
    estado = v_estado,
    estado_stripe = p_status,
    periodo_fin = p_periodo_fin,
    gracia_hasta = v_gracia,
    cancelar_al_final = coalesce(p_cancelar_al_final, false),
    ultimo_evento_en = p_creado,
    actualizado_en = now()
  where club_id = p_club;

  -- Solo publica; despublicar es de la tarea diaria, después del corte.
  if v_estado in ('activa', 'en_gracia') then
    update public.clubs set suscripcion_activa = true, suscripcion_activada_en = now()
    where id = p_club and not suscripcion_activa;
  end if;
  return v_estado;
end;
$$;
revoke all on function public.mensualidad_aplicar_suscripcion(uuid, text, text, text, timestamptz, timestamptz, boolean, text) from public, anon, authenticated;
grant execute on function public.mensualidad_aplicar_suscripcion(uuid, text, text, text, timestamptz, timestamptz, boolean, text) to service_role;

-- 3c. Tarea diaria, sin carreras.
create or replace function public.mensualidad_vencimientos()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_vencidas int;
  v_fuera int;
  v_dentro int;
begin
  update public.suscripciones set estado = 'vencida', actualizado_en = now()
  where estado = 'en_gracia' and gracia_hasta < now();
  get diagnostics v_vencidas = row_count;

  update public.clubs c set suscripcion_activa = false
  where c.suscripcion_activa
    and exists (select 1 from public.suscripciones s
                where s.club_id = c.id and s.estado in ('vencida', 'cancelada')
                  and (s.gracia_hasta is null or s.gracia_hasta <= now()));
  get diagnostics v_fuera = row_count;

  -- Si un pago llegó y algo lo dejó oculto, se vuelve a publicar.
  update public.clubs c set suscripcion_activa = true, suscripcion_activada_en = now()
  where not c.suscripcion_activa
    and exists (select 1 from public.suscripciones s where s.club_id = c.id and s.estado in ('activa', 'en_gracia'));
  get diagnostics v_dentro = row_count;

  return jsonb_build_object('vencidas', v_vencidas, 'despublicados', v_fuera, 'republicados', v_dentro);
end;
$$;
revoke all on function public.mensualidad_vencimientos() from public, anon, authenticated;
grant execute on function public.mensualidad_vencimientos() to service_role;

alter table public.suscripciones
  drop column if exists primer_pago_en,
  drop column if exists stripe_price_id,
  drop column if exists precio_desconocido;

commit;
