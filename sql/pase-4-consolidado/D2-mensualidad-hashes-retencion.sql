-- ============================================================================
-- AntroApp — Pase 4 consolidado, bloque D2 (2 de 2): mensualidad-hashes-retencion
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-4.md):
--   N2    sql/post-junta-6/20-mensualidad-hallazgos.sql
--   N3    sql/post-junta-6/30-hashes-con-sal.sql
--   N4    sql/post-junta-6/40-retencion.sql
-- Rollback: sql/pase-4-consolidado/D2-mensualidad-hashes-retencion-rollback.sql
-- Antes de aplicar, la guarda revisa que esté el bloque anterior y que este no
-- se haya aplicado ya.
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-4-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=4
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Falta el bloque D1. No se aplicó nada del bloque D2.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'El bloque D2 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== N2 · sql/post-junta-6/20-mensualidad-hallazgos.sql (sha256 c7c047c81dec) =====
-- ============================================================================
-- AntroApp — Mensualidad: arreglos de los hallazgos 1, 3 y 5 (precio
-- desconocido) de docs/stripe-prueba-dev.md
-- Fecha: 2026-11-28 (rama post-junta-6, noche 7)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2",
--         después de sql/post-junta/12).
-- Requiere: sql/post-junta/06-mensualidad.sql y 08-revision-seguridad.sql
--           (redefine sus dos funciones de mensualidad con la misma firma),
--           sql/2026-11-20-estabilidad.sql (app_errores) y las funciones
--           current_role_name() / current_club_id().
-- Rollback: sql/post-junta-6/20-mensualidad-hallazgos-rollback.sql
--
-- Todo esto solo actúa si hay filas en `suscripciones`, que solo escribe el
-- webhook de Stripe con la bandera NEXT_PUBLIC_MENSUALIDAD encendida. Con la
-- bandera apagada la tabla queda vacía y nada cambia.
--
-- 1. Cortesía (hallazgo 1). suscripciones.primer_pago_en: la primera vez que
--    la suscripción estuvo vigente (active, trialing, past_due o unpaid) o
--    que llegó una factura pagada. Mientras siga nulo, un final sin pago
--    (incomplete_expired, o canceled de una suscripción que nunca se cobró)
--    deja el antro «Sin suscripción», no «Cancelada»: un antro publicado por
--    el admin (cortesía) que intenta pagar y no termina sigue publicado. Si
--    ya pagó alguna vez y deja de pagar, aplican la gracia y la cancelación
--    normales. La tarea diaria, además, solo despublica antros que ya
--    pagaron alguna vez.
--    Nota: «trialing» cuenta como vigente para que una prueba gratis no deje
--    un antro publicado para siempre al cancelarla (hoy no hay pruebas).
-- 2. RPs de un antro vencido o cancelado (hallazgo 3). Trigger
--    reservations_mensualidad_rp (BEFORE INSERT): una reserva nueva con
--    source = 'rp' se rechaza con un aviso P0001 si el antro dejó de
--    mostrarse por falta de pago: no publicado (suscripcion_activa = false,
--    lo quita la tarea diaria después del corte de las 08:00) Y con la
--    suscripción vencida o cancelada, fuera de gracia y con algún pago
--    previo. Un antro de cortesía, uno en borrador o uno sin fila de
--    mensualidad no se bloquea. Solo INSERT: el check-in, la caja y las
--    reservas ya hechas siguen igual. rp_reservas_pausadas() deja que el
--    panel del RP lo avise antes de llenar el formulario.
-- 3. Precio desconocido (hallazgo 5, primera parte). suscripciones guarda el
--    price_… que cobra Stripe (stripe_price_id) y precio_desconocido. Si el
--    precio no es de ningún plan: plan_id queda nulo (ya no se muestra el
--    plan anterior como si siguiera), el evento se aplica igual (estado,
--    periodo, gracia) y se registra un aviso en app_errores (lo ve el admin
--    en «Errores recientes») la primera vez que llega ese precio. La gracia
--    usa los días del plan anterior (o 7).
-- ============================================================================

-- ---------- Columnas nuevas ----------
alter table public.suscripciones
  add column primer_pago_en timestamptz,
  add column stripe_price_id text,
  add column precio_desconocido boolean not null default false;

-- Lo que ya hay: pagó alguna vez si hay una factura pagada o si estuvo vigente.
update public.suscripciones s set primer_pago_en = coalesce(
    (select min(p.creado_en) from public.pagos_mensualidad p where p.club_id = s.club_id and p.estado = 'pagado'),
    s.actualizado_en)
where s.primer_pago_en is null
  and (s.estado in ('activa', 'en_gracia', 'vencida')
       or s.estado_stripe in ('active', 'trialing', 'past_due', 'unpaid', 'paused', 'canceled')
       or exists (select 1 from public.pagos_mensualidad p where p.club_id = s.club_id and p.estado = 'pagado'));
-- El caso del hallazgo: un primer pago que expiró sin cobrarse nunca.
update public.suscripciones set estado = 'sin_suscripcion', gracia_hasta = null, actualizado_en = now()
where estado = 'cancelada' and primer_pago_en is null;

-- ---------- 1 y 3. Aplicar el estado de una suscripción ----------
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
  v_nombre text;
  v_gracia timestamptz;
  v_estado text;
  v_dias   int;
  v_desconocido boolean;
  v_pago   timestamptz;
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
  v_desconocido := p_price is not null and v_plan.id is null;
  v_dias := coalesce(v_plan.dias_gracia, (select pl.dias_gracia from public.planes pl where pl.id = v_act.plan_id), 7);
  select coalesce(zona_horaria, 'America/Mexico_City'), nombre into v_zona, v_nombre from public.clubs where id = p_club;

  -- ¿Ya pagó alguna vez? (vigente ahora o antes, o con una factura pagada)
  v_pago := coalesce(v_act.primer_pago_en,
                     case when p_status in ('active', 'trialing', 'past_due', 'unpaid') then now() end);

  v_gracia := case when v_act.stripe_subscription_id is not distinct from p_sub then v_act.gracia_hasta end;
  if p_status in ('past_due', 'unpaid', 'paused') then
    v_gracia := coalesce(v_gracia, public.siguiente_corte(now() + make_interval(days => v_dias), v_zona));
    v_estado := case when now() < v_gracia then 'en_gracia' else 'vencida' end;
  elsif p_status in ('canceled', 'incomplete_expired') and v_pago is null then
    -- Nunca se completó un pago: el antro vuelve a como estaba (cortesía incluida).
    v_gracia := null;
    v_estado := 'sin_suscripcion';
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
    plan_id = case when p_price is null then plan_id else v_plan.id end,
    stripe_price_id = coalesce(p_price, stripe_price_id),
    precio_desconocido = case when p_price is null then precio_desconocido else v_desconocido end,
    primer_pago_en = v_pago,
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

  -- Precio que no es de ningún plan: aviso para el admin, una vez por precio.
  if v_desconocido and (v_act.stripe_price_id is distinct from p_price or not v_act.precio_desconocido) then
    insert into public.app_errores (ruta, mensaje)
    values ('/api/stripe/webhook',
            left(format('Mensualidad: la suscripción de «%s» cobra un precio de Stripe que no es de ningún plan (%s). '
                        'Dalo de alta en /admin/mensualidad; mientras tanto el antro aparece sin plan.',
                        coalesce(v_nombre, 'un antro'), p_price), 1000));
  end if;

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

-- Una factura pagada también cuenta como pago completado (la llama el
-- webhook con invoice.paid / invoice.payment_succeeded).
create or replace function public.mensualidad_marcar_pago(p_club uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into public.suscripciones (club_id, primer_pago_en) values (p_club, now())
  on conflict (club_id) do update set primer_pago_en = coalesce(public.suscripciones.primer_pago_en, excluded.primer_pago_en);
$$;
revoke all on function public.mensualidad_marcar_pago(uuid) from public, anon, authenticated;
grant execute on function public.mensualidad_marcar_pago(uuid) to service_role;

-- ---------- 1. Tarea diaria: solo despublica a quien ya pagó alguna vez ----------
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
                  and s.primer_pago_en is not null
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

-- ---------- 2. RPs en un antro que dejó de mostrarse por falta de pago ----------
-- Verdadero solo si el antro NO está publicado y la causa es la mensualidad:
-- vencida o cancelada, fuera de gracia y con algún pago previo.
create or replace function public.mensualidad_sin_reservas_rp(p_club uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    exists (select 1 from public.clubs c
            join public.suscripciones s on s.club_id = c.id
            where c.id = p_club
              and not c.suscripcion_activa
              and s.estado in ('vencida', 'cancelada')
              and s.primer_pago_en is not null
              and (s.gracia_hasta is null or s.gracia_hasta <= now())),
    false);
$$;
revoke all on function public.mensualidad_sin_reservas_rp(uuid) from public, anon, authenticated;
grant execute on function public.mensualidad_sin_reservas_rp(uuid) to service_role;

create or replace function public.reservations_mensualidad_rp()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.source = 'rp' and public.mensualidad_sin_reservas_rp(new.club_id) then
    raise exception 'Este antro no está recibiendo reservas nuevas por ahora (la mensualidad está vencida). Avísale al gerente o al dueño.'
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke all on function public.reservations_mensualidad_rp() from public, anon, authenticated;
create trigger reservations_mensualidad_rp before insert on public.reservations
  for each row execute function public.reservations_mensualidad_rp();

-- Para el panel del RP: ¿su antro está en pausa por la mensualidad?
-- Solo responde por el antro de quien llama (y solo a un RP activo).
create or replace function public.rp_reservas_pausadas()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_role_name() = 'rp'
                  and public.mensualidad_sin_reservas_rp(public.current_club_id()), false);
$$;
revoke all on function public.rp_reservas_pausadas() from public, anon, authenticated;
grant execute on function public.rp_reservas_pausadas() to authenticated, service_role;

-- ===== N3 · sql/post-junta-6/30-hashes-con-sal.sql (sha256 e6972bab7ae0) =====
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
-- (begin propio del archivo: lo pone el bloque)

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

-- (commit propio del archivo: lo pone el bloque)

-- ===== N4 · sql/post-junta-6/40-retencion.sql (sha256 eda2cad55c21) =====
-- ============================================================================
-- AntroApp — Baja de cliente (cancelación / oposición) y purga por plazos
-- (noche 7, carril de retención). Fecha: 2026-11-28.
-- Rollback: sql/post-junta-6/40-retencion-rollback.sql
-- Prueba (dev): node scripts/dev/probar-retencion.mjs
-- Documento: docs/retencion.md
--
-- Requiere (en este orden, todos ya en dev):
--   - pase 2: sql/post-junta/04-antiabuso.sql (login_intentos con hash,
--     registro_intentos), 05-legales.sql (aceptaciones_legales),
--     sql/post-junta-2/20-correos-salida.sql, 21-invitaciones.sql,
--     72-reservas-antiabuso.sql (reserva_intentos);
--   - noche 7: sql/post-junta-6/30-hashes-con-sal.sql (hash_huellas). El 40
--     va DESPUÉS del 30. Si se deshace el 30 con el 40 puesto, cliente_baja()
--     falla al llamar hash_huellas: primero el rollback del 40.
--   - pase 3: sql/post-junta-3/02-ip-cliente.sql, 30-antifraude-rps.sql
--     (fraude_alertas, fraude_secreto, fraude_tel10), 40-lista-negra.sql
--     (club_bloqueos, lista_negra_eventos, lista_negra_tel y el trigger
--     lista_negra_sin_borrar que aquí se amplía), 50-para-clubes.sql
--     (contactos_clubes, contacto_intentos).
--   Si falta alguna tabla, el archivo se niega a correr (bloque 0).
--
-- Qué hace (nada se dispara solo: todo detrás de banderas de la app):
--   1. retencion_plazos: plazo en días por tipo de dato. TODOS NACEN NULOS:
--      con los plazos por defecto la purga no borra ni anonimiza nada.
--      Se cambian con retencion_plazo_fijar() (solo admin), mínimo 7 días.
--   2. retencion_ejecuciones: bitácora de cada purga real y de cada cambio
--      de plazo (solo conteos; nunca datos de personas).
--   3. cliente_bajas: bitácora de cada baja de cliente: quién, cuándo,
--      por cuenta / por teléfono, folio opcional de la solicitud y
--      conteos. No guarda correo, teléfono, nombre ni id del cliente.
--   4. lista_negra_sin_borrar: se le agrega un modo «anonimizar» (solo lo
--      enciende cliente_baja(), dentro de su transacción) que permite
--      quitar teléfono, nombre, motivos y cliente de un bloqueo y cerrarlo,
--      y quitar el teléfono y el motivo de su bitácora. Todo lo demás del
--      trigger queda igual (sigue sin poderse borrar nada).
--   5. cliente_baja(): solo admin (coalesce(…, false): una cuenta sin
--      perfil, dada de baja o con contraseña temporal no pasa). Con
--      p_simular = true (por defecto) solo cuenta. Con false anonimiza la
--      persona en todas las tablas, borra su cuenta de Auth y deja registro.
--      Los montos (caja, cuadres, comisiones, nómina) no se tocan.
--   6. retencion_purgar(): la purga por plazos. De verdad solo la corre la
--      service role (la tarea diaria app/api/cron/retencion); el admin solo
--      puede pedir la vista previa (p_simular = true).
--
-- Lo que NO hace (y por qué, en docs/retencion.md):
--   - No toca mesa_cuentas.cliente_nombre: el trigger caja_sin_borrar no
--     deja cambiar una cuenta de mesa salvo «liquidada». cliente_baja()
--     lo intenta y, si el candado lo impide, lo cuenta como pendiente.
--   - No toca caja_pagos.referencia, pos_ventas, ni las bitácoras de caja.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

-- ---------------------------------------------------------------------------
-- 0. Dependencias
-- ---------------------------------------------------------------------------
do $$
declare
  v_falta text;
begin
  select string_agg(t, ', ') into v_falta
    from unnest(array['public.club_bloqueos', 'public.lista_negra_eventos', 'public.fraude_alertas',
                      'public.fraude_alertas_cambios', 'public.fraude_secreto', 'public.reserva_intentos',
                      'public.login_intentos', 'public.registro_intentos', 'public.invitacion_intentos',
                      'public.contacto_intentos', 'public.app_errores', 'public.aceptaciones_legales',
                      'public.correos_salida', 'public.invitaciones', 'public.contactos_clubes',
                      'public.mesa_cuentas', 'public.caja_noches']) t
   where to_regclass(t) is null;
  if v_falta is not null then
    raise exception 'Faltan tablas de los pases 2 y 3: %', v_falta;
  end if;
  if to_regprocedure('public.hash_huellas(text)') is null then
    raise exception 'Falta sql/post-junta-6/30-hashes-con-sal.sql (hash_huellas): aplícalo antes del 40';
  end if;
  if to_regprocedure('public.lista_negra_tel(text)') is null or to_regprocedure('public.fraude_tel10(text)') is null
     or to_regprocedure('public.lista_negra_sin_borrar()') is null then
    raise exception 'Faltan funciones del pase 3 (lista_negra_tel, fraude_tel10, lista_negra_sin_borrar)';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 1. Plazos por tipo de dato (todos nulos = no se purga nada)
-- ---------------------------------------------------------------------------
create table public.retencion_plazos (
  tipo            text primary key check (tipo in (
                    'reservas_contacto', 'login_intentos', 'registro_intentos', 'reserva_intentos',
                    'invitacion_intentos', 'contacto_intentos', 'app_errores', 'invitaciones_cerradas',
                    'contactos_clubes')),
  dias            integer check (dias is null or dias between 7 and 3650),
  accion          text not null check (accion in ('borrar', 'anonimizar')),
  descripcion     text not null,
  actualizado_por uuid references public.profiles (id) on delete set null,
  actualizado_en  timestamptz not null default now()
);
insert into public.retencion_plazos (tipo, dias, accion, descripcion) values
  ('reservas_contacto', null, 'anonimizar',
   'Nombre, teléfono y boleto de reservas de noches ya pasadas (sin caja abierta). Montos, mesa, RP y estado se quedan.'),
  ('login_intentos', null, 'borrar', 'Intentos de inicio de sesión (huella del correo y de la IP).'),
  ('registro_intentos', null, 'borrar', 'Intentos de registro (huella de la IP).'),
  ('reserva_intentos', null, 'borrar', 'Topes de reservas sin cuenta (huella del teléfono y de la IP).'),
  ('invitacion_intentos', null, 'borrar', 'Intentos en la página de invitación (huella de la IP).'),
  ('contacto_intentos', null, 'borrar', 'Envíos del formulario de /para-clubes (huellas con sal).'),
  ('app_errores', null, 'borrar', 'Errores de la app (mensaje, ruta, navegador, cuenta y huella de la IP).'),
  ('invitaciones_cerradas', null, 'anonimizar',
   'Nombre, correo y teléfono de invitaciones aceptadas, revocadas o vencidas.'),
  ('contactos_clubes', null, 'borrar', 'Contactos que dejan los antros en /para-clubes.');

alter table public.retencion_plazos enable row level security;
revoke all on public.retencion_plazos from public, anon, authenticated;
grant select on public.retencion_plazos to authenticated;
grant all on public.retencion_plazos to service_role;
create policy retencion_plazos_select_admin on public.retencion_plazos
  for select to authenticated using (coalesce(public.current_role_name() = 'admin', false));

-- ---------------------------------------------------------------------------
-- 2. Bitácora de purgas y de cambios de plazo
-- ---------------------------------------------------------------------------
create table public.retencion_ejecuciones (
  id         bigint generated always as identity primary key,
  hecho_en   timestamptz not null default now(),
  hecho_por  uuid references public.profiles (id) on delete set null,
  origen     text not null check (origen in ('purga', 'plazo')),
  resultado  jsonb not null
);
create index retencion_ejecuciones_fecha on public.retencion_ejecuciones (hecho_en desc);
alter table public.retencion_ejecuciones enable row level security;
revoke all on public.retencion_ejecuciones from public, anon, authenticated;
grant select on public.retencion_ejecuciones to authenticated;
grant all on public.retencion_ejecuciones to service_role;
revoke all on sequence public.retencion_ejecuciones_id_seq from public, anon, authenticated;
grant usage, select on sequence public.retencion_ejecuciones_id_seq to service_role;
create policy retencion_ejecuciones_select_admin on public.retencion_ejecuciones
  for select to authenticated using (coalesce(public.current_role_name() = 'admin', false));

-- ---------------------------------------------------------------------------
-- 3. Bitácora de bajas de cliente (sin datos del cliente)
-- ---------------------------------------------------------------------------
create table public.cliente_bajas (
  id                  uuid primary key default gen_random_uuid(),
  hecho_por           uuid references public.profiles (id) on delete set null,
  hecho_en            timestamptz not null default now(),
  por_cuenta          boolean not null,
  por_telefono        boolean not null,
  conservar_bloqueos  boolean not null,
  -- Folio de la solicitud (ARCO). Sin datos de la persona: lo dice la pantalla.
  referencia          text check (referencia is null or char_length(btrim(referencia)) between 3 and 80),
  cuenta_borrada      boolean not null,
  resultado           jsonb not null
);
create index cliente_bajas_fecha on public.cliente_bajas (hecho_en desc);
alter table public.cliente_bajas enable row level security;
revoke all on public.cliente_bajas from public, anon, authenticated;
grant select on public.cliente_bajas to authenticated;
grant all on public.cliente_bajas to service_role;
create policy cliente_bajas_select_admin on public.cliente_bajas
  for select to authenticated using (coalesce(public.current_role_name() = 'admin', false));

-- ---------------------------------------------------------------------------
-- 4. Lista negra: modo «anonimizar» (solo desde cliente_baja)
--    Igual que la versión de sql/post-junta-3/40-lista-negra.sql, más el
--    bloque marcado «Anonimizar». antroapp.anonimizar solo lo enciende
--    cliente_baja() con set_config(…, true) dentro de su transacción; por la
--    API nadie puede llamar set_config.
-- ---------------------------------------------------------------------------
create or replace function public.lista_negra_sin_borrar()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_old    jsonb;
  v_new    jsonb;
  v_tachar boolean;
  v_anon   boolean;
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
  v_anon := coalesce(current_setting('antroapp.anonimizar', true) = 'on', false);

  -- Anonimizar (baja de un cliente). Se anida por tabla: las columnas de una
  -- no existen en la otra.
  if v_anon then
    if tg_table_name = 'lista_negra_eventos' then
      -- Solo: teléfono a NULL y motivo a «[tachado]».
      if (v_new - array['telefono', 'detalle']) = (v_old - array['telefono', 'detalle'])
         and (new.telefono is null or new.telefono is not distinct from old.telefono)
         and (new.detalle - 'motivo') = (old.detalle - 'motivo')
         and coalesce(new.detalle ->> 'motivo', '[tachado]') in ('[tachado]', coalesce(old.detalle ->> 'motivo', '[tachado]')) then
        return new;
      end if;
      raise exception 'Al anonimizar solo se quitan el teléfono y el motivo de la bitácora';
    end if;
    -- club_bloqueos: teléfono al marcador, nombre y cliente a NULL, motivos
    -- tachados y, si seguía abierto, cerrado. Nada más.
    if (v_new - array['telefono', 'nombre', 'motivo', 'motivo_desbloqueo', 'cliente_id', 'desbloqueado_en', 'desbloqueado_por'])
         = (v_old - array['telefono', 'nombre', 'motivo', 'motivo_desbloqueo', 'cliente_id', 'desbloqueado_en', 'desbloqueado_por'])
       and (new.telefono = old.telefono or new.telefono = '000000000000000')
       and (new.nombre is null or new.nombre is not distinct from old.nombre)
       and (new.motivo = old.motivo or new.motivo = '[tachado]')
       and (new.cliente_id is null or new.cliente_id is not distinct from old.cliente_id)
       and (new.motivo_desbloqueo is not distinct from old.motivo_desbloqueo
            or coalesce(new.motivo_desbloqueo in ('[tachado]', '[baja de cliente]'), false))
       and (new.desbloqueado_en is not distinct from old.desbloqueado_en
            or (old.desbloqueado_en is null and new.desbloqueado_en is not null))
       and (new.desbloqueado_por is not distinct from old.desbloqueado_por or old.desbloqueado_en is null) then
      return new;
    end if;
    raise exception 'Al anonimizar un bloqueo solo se quitan sus datos y se cierra';
  end if;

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

-- ---------------------------------------------------------------------------
-- 5. Baja de un cliente
--   p_correo     correo de su cuenta (opcional si va p_telefono).
--   p_telefono   teléfono (opcional): reservas SIN cuenta, bloqueos, alertas
--                antifraude y topes con ese número. Quien lo pide tiene que
--                acreditar que es suyo: lo revisa el admin. El teléfono del
--                perfil no se usa si no se da aquí (la vista previa lo avisa).
--   p_correo_hashes huellas del correo con las que se guardan los intentos
--                de login (las calcula la ruta /api/admin/baja-cliente con la
--                misma función que el login, hashesTexto: la actual y, en un
--                cambio de pimienta, la anterior). Opcional.
--   p_referencia folio de la solicitud, sin datos de la persona. Opcional.
--   p_simular    true (por defecto): solo cuenta, no cambia nada.
--   p_conservar_bloqueos  true: un bloqueo ABIERTO del antro se queda con
--                su teléfono (sin nombre ni motivo). Por defecto false: se
--                cierra y se anonimiza. Lo decide Diego con el abogado.
-- ---------------------------------------------------------------------------
create function public.cliente_baja(
  p_correo text default null,
  p_telefono text default null,
  p_correo_hashes text[] default null,
  p_referencia text default null,
  p_simular boolean default true,
  p_conservar_bloqueos boolean default false
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_marca     constant text := '[baja]';
  c_tel_anon  constant text := '000000000000000';
  v_admin     uuid := auth.uid();
  v_correo    text := nullif(lower(btrim(coalesce(p_correo, ''))), '');
  v_tel_txt   text := nullif(btrim(coalesce(p_telefono, '')), '');
  v_tel       text;
  v_uid       uuid;
  v_email     text;
  v_perfil    public.profiles%rowtype;
  v_tels      text[];
  v_hashes    text[];
  v_res       uuid[];
  v_bloq      uuid[];
  v_tels_cons text[];
  v_alertas   uuid[];
  v_clave     text;
  v_hoy       date := ((now() at time zone 'America/Mexico_City') - interval '8 hours')::date;
  v_ref       text := nullif(btrim(coalesce(p_referencia, '')), '');
  v_hashes_correo text[] := coalesce((select array_agg(distinct lower(btrim(x))) from unnest(p_correo_hashes) x
                                      where nullif(btrim(x), '') is not null), '{}');
  n           integer;
  v_pend      integer := 0;
  v_borrada   boolean := false;
  v_motivo_cuenta text;
  r           jsonb;
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin de AntroApp puede dar de baja a un cliente.' using errcode = 'P0001';
  end if;
  if v_correo is null and v_tel_txt is null then
    raise exception 'Indica el correo de la cuenta o el teléfono.' using errcode = 'P0001';
  end if;
  if v_correo is not null and (char_length(v_correo) > 254 or v_correo !~ '^[^@\s]+@[^@\s]+$') then
    raise exception 'Ese correo no es válido.' using errcode = 'P0001';
  end if;
  if v_tel_txt is not null then
    v_tel := public.lista_negra_tel(v_tel_txt);
    if v_tel is null then
      raise exception 'Ese teléfono no es válido.' using errcode = 'P0001';
    end if;
  end if;
  if v_ref is not null and char_length(v_ref) not between 3 and 80 then
    raise exception 'El folio va de 3 a 80 caracteres (sin datos de la persona).' using errcode = 'P0001';
  end if;
  if cardinality(v_hashes_correo) > 4 or exists (select 1 from unnest(v_hashes_correo) x where x !~ '^[0-9a-f]{64}$') then
    raise exception 'Huella de correo inválida.' using errcode = 'P0001';
  end if;

  -- La cuenta (si existe). Solo clientes: el personal se da de baja en Equipo.
  if v_correo is not null then
    select u.id, lower(u.email) into v_uid, v_email from auth.users u where lower(u.email) = v_correo limit 1;
    if v_uid is not null then
      select * into v_perfil from public.profiles p where p.id = v_uid;
      if v_perfil.id is not null and v_perfil.role <> 'cliente' then
        raise exception 'Esa cuenta no es de cliente. Al personal se le da de baja desde Equipo.' using errcode = 'P0001';
      end if;
    end if;
  end if;

  -- Teléfono de la persona: solo el que da el admin (después de acreditar
  -- que es suyo). El de su perfil NO se usa solo: la vista previa avisa si
  -- tiene uno, para que el admin lo agregue si corresponde.
  v_tels := case when v_tel is null then '{}'::text[] else array[v_tel] end;
  -- Huellas de reserva_intentos con hash_huellas() (sql/post-junta-6/30): sin
  -- pimienta es el sha256 de siempre; con pimienta, el HMAC actual y, en una
  -- rotación, también el anterior. Mismo texto que el trigger
  -- reservations_antiabuso_anon: los últimos 10 dígitos.
  select coalesce(array_agg(distinct h), '{}') into v_hashes
    from unnest(v_tels) t
    cross join lateral unnest(public.hash_huellas(right(t, 10))) h;

  -- Reservas: las de su cuenta y, con teléfono, las SIN cuenta con ese teléfono.
  select coalesce(array_agg(r.id), '{}') into v_res
    from public.reservations r
   where (v_uid is not null and r.cliente_id = v_uid)
      or (v_tel is not null and r.cliente_id is null and public.lista_negra_tel(r.cliente_telefono) = v_tel);

  -- Bloqueos: los ligados a su cuenta o a sus teléfonos.
  -- (Sin los que ya quedaron anonimizados: así la baja es idempotente.)
  select coalesce(array_agg(b.id), '{}') into v_bloq
    from public.club_bloqueos b
   where ((v_uid is not null and b.cliente_id = v_uid) or b.telefono = any (v_tels))
     and not (b.nombre is null and b.motivo = '[tachado]' and b.cliente_id is null
              and (b.telefono = c_tel_anon or (p_conservar_bloqueos and b.desbloqueado_en is null)));
  select coalesce(array_agg(distinct b.telefono), '{}') into v_tels_cons
    from public.club_bloqueos b
   where p_conservar_bloqueos and b.desbloqueado_en is null
     and ((v_uid is not null and b.cliente_id = v_uid) or b.telefono = any (v_tels));

  -- Alertas antifraude de «cliente repetido» con esos teléfonos (el sujeto es
  -- un HMAC del antro y el teléfono con la clave de fraude_secreto).
  select s.clave into v_clave from public.fraude_secreto s limit 1;
  select coalesce(array_agg(distinct a.id), '{}') into v_alertas
    from public.fraude_alertas a
    cross join unnest(v_tels) t(tel)
   where v_clave is not null and a.regla = 'cliente_repetido'
     and starts_with(a.sujeto, 'tel:' || encode(extensions.hmac(a.club_id::text || ':' || public.fraude_tel10(t.tel), v_clave, 'sha256'), 'hex') || ':');

  r := jsonb_build_object(
    'cuenta', v_uid is not null,
    'reservas', cardinality(v_res),
    'reservas_futuras', (select count(*) from public.reservations x where x.id = any (v_res) and x.fecha >= v_hoy),
    'antros', (select count(distinct x.club_id) from public.reservations x where x.id = any (v_res)),
    'mesa_cuentas', (select count(*) from public.mesa_cuentas m where m.reservation_id = any (v_res) and m.cliente_nombre <> c_marca),
    'bloqueos', cardinality(v_bloq),
    'bloqueos_abiertos', (select count(*) from public.club_bloqueos b where b.id = any (v_bloq) and b.desbloqueado_en is null),
    'lista_negra_eventos', (select count(*) from public.lista_negra_eventos e
                              where (e.telefono = any (v_tels) or e.bloqueo_id = any (v_bloq))
                                and ((e.telefono is not null and not e.telefono = any (v_tels_cons))
                                     or coalesce(e.detalle ->> 'motivo', '[tachado]') <> '[tachado]')),
    'alertas_fraude', cardinality(v_alertas),
    'reserva_intentos', (select count(*) from public.reserva_intentos i where i.telefono_hash = any (v_hashes)),
    'login_intentos', (select count(*) from public.login_intentos i where i.email_hash = any (v_hashes_correo)),
    'app_errores', (select count(*) from public.app_errores e where v_uid is not null and e.usuario_id = v_uid),
    'aceptaciones_legales', (select count(*) from public.aceptaciones_legales a where v_uid is not null and a.profile_id = v_uid),
    'correos_salida', (select count(*) from public.correos_salida s where v_email is not null and lower(s.destinatario) = v_email),
    'contactos_clubes', (select count(*) from public.contactos_clubes k where v_email is not null and lower(k.correo) = v_email)
  );

  if p_simular then
    -- Solo para que el admin confirme que es la persona correcta.
    return r || jsonb_build_object('simulado', true, 'nombre', v_perfil.nombre,
                                   'telefono_perfil', public.fraude_enmascarar_tel(public.lista_negra_tel(v_perfil.telefono)),
                                   'telefono_perfil_incluido', public.lista_negra_tel(v_perfil.telefono) is not distinct from v_tel);
  end if;

  -- Idempotente: si ya no queda nada, no cambia nada ni deja otra fila.
  if v_uid is null and cardinality(v_res) = 0 and cardinality(v_bloq) = 0 and cardinality(v_alertas) = 0
     and (r ->> 'lista_negra_eventos')::int = 0 and (r ->> 'reserva_intentos')::int = 0
     and (r ->> 'login_intentos')::int = 0 then
    return r || jsonb_build_object('simulado', false, 'sin_datos', true);
  end if;

  -- a) Lista negra (modo anonimizar del trigger, solo en esta transacción).
  perform set_config('antroapp.anonimizar', 'on', true);
  update public.lista_negra_eventos e
     set telefono = case when e.telefono = any (v_tels_cons) then e.telefono else null end,
         detalle = case when e.detalle ? 'motivo' then jsonb_set(e.detalle, '{motivo}', '"[tachado]"') else e.detalle end
   where (e.telefono = any (v_tels) or e.bloqueo_id = any (v_bloq))
     and ((e.telefono is not null and not e.telefono = any (v_tels_cons))
          or coalesce(e.detalle ->> 'motivo', '[tachado]') <> '[tachado]');
  update public.club_bloqueos b
     set nombre = null,
         motivo = '[tachado]',
         cliente_id = null,
         telefono = case when b.desbloqueado_en is null and p_conservar_bloqueos then b.telefono else c_tel_anon end,
         desbloqueado_en = case when b.desbloqueado_en is null and not p_conservar_bloqueos then now() else b.desbloqueado_en end,
         desbloqueado_por = case when b.desbloqueado_en is null and not p_conservar_bloqueos then v_admin else b.desbloqueado_por end,
         motivo_desbloqueo = case
           when b.desbloqueado_en is null and not p_conservar_bloqueos then '[baja de cliente]'
           when b.motivo_desbloqueo is null or b.motivo_desbloqueo in ('Venció.', '[baja de cliente]') then b.motivo_desbloqueo
           else '[tachado]' end
   where b.id = any (v_bloq);
  perform set_config('antroapp.anonimizar', 'off', true);

  -- b) Antifraude: el sujeto deja de poder recalcularse y la evidencia pierde
  --    los 4 dígitos. Las reservas que cita ya quedan anonimizadas.
  update public.fraude_alertas a
     set sujeto = 'baja:' || gen_random_uuid(),
         resumen = regexp_replace(a.resumen, '\*{6}[0-9]{4}', c_marca, 'g'),
         evidencia = case when a.evidencia ? 'telefono' then jsonb_set(a.evidencia, '{telefono}', to_jsonb(c_marca)) else a.evidencia end
   where a.id = any (v_alertas);
  update public.fraude_alertas_cambios k
     set resumen = regexp_replace(k.resumen, '\*{6}[0-9]{4}', c_marca, 'g'),
         nota = regexp_replace(k.nota, '\*{6}[0-9]{4}', c_marca, 'g'),
         evidencia = case when k.evidencia ? 'telefono' then jsonb_set(k.evidencia, '{telefono}', to_jsonb(c_marca)) else k.evidencia end
   where k.alerta_id = any (v_alertas);

  -- c) Reservas: sin nombre, teléfono ni cuenta, y con otro código (el enlace
  --    /r/<código> viejo ya no encuentra nada). Montos, mesa, RP, estado y
  --    puerta se quedan: de ahí salen caja, comisiones y nómina.
  update public.reservations x
     set cliente_nombre = c_marca,
         cliente_telefono = null,
         cliente_id = null,
         qr_code = 'baja-' || gen_random_uuid()
   where x.id = any (v_res);

  -- d) Nombre en la cuenta de mesa: lo protege caja_sin_borrar (no se
  --    desactiva). Se intenta por si un día el candado lo permite; si no,
  --    queda contado como pendiente.
  begin
    perform set_config('antroapp.anonimizar', 'on', true);
    update public.mesa_cuentas m set cliente_nombre = c_marca
     where m.reservation_id = any (v_res) and m.cliente_nombre <> c_marca;
    perform set_config('antroapp.anonimizar', 'off', true);
  exception when others then
    select count(*) into v_pend from public.mesa_cuentas m
     where m.reservation_id = any (v_res) and m.cliente_nombre <> c_marca;
  end;

  -- e) Huellas, errores, aceptaciones, correos y contactos.
  delete from public.reserva_intentos i where i.telefono_hash = any (v_hashes);
  delete from public.login_intentos i where i.email_hash = any (v_hashes_correo);
  if v_uid is not null then
    delete from public.app_errores e where e.usuario_id = v_uid;
    delete from public.aceptaciones_legales a where a.profile_id = v_uid;
  end if;
  if v_email is not null then
    delete from public.correos_salida s where lower(s.destinatario) = v_email;
    delete from public.contactos_clubes k where lower(k.correo) = v_email;
  end if;

  -- f) La cuenta: primero se vacía el perfil (por si no se puede borrar) y
  --    luego se borra de Auth (sesiones e identidades se van en cascada).
  if v_uid is not null then
    update public.profiles p set nombre = c_marca, telefono = null, activo = false where p.id = v_uid;
    begin
      delete from auth.users u where u.id = v_uid;
      v_borrada := found;
    exception
      when foreign_key_violation then
        v_borrada := false;
        v_motivo_cuenta := 'La cuenta tiene registros que no se pueden soltar; quedó vacía y desactivada.';
      when insufficient_privilege then
        v_borrada := false;
        v_motivo_cuenta := 'La base no dejó borrar la cuenta de Auth; quedó vacía y desactivada. Bórrala desde el panel de Supabase.';
    end;
  end if;

  r := r || jsonb_build_object('simulado', false, 'mesa_cuentas_pendientes', v_pend, 'cuenta_borrada', v_borrada)
         || case when v_motivo_cuenta is not null then jsonb_build_object('cuenta_motivo', v_motivo_cuenta) else '{}'::jsonb end;

  insert into public.cliente_bajas (hecho_por, por_cuenta, por_telefono, conservar_bloqueos, referencia, cuenta_borrada, resultado)
  values (v_admin, v_correo is not null, v_tel is not null, p_conservar_bloqueos, v_ref, v_borrada,
          r - array['nombre', 'cuenta_motivo']);
  return r;
end;
$$;
revoke all on function public.cliente_baja(text, text, text[], text, boolean, boolean) from public, anon, authenticated;
grant execute on function public.cliente_baja(text, text, text[], text, boolean, boolean) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. Cambiar un plazo (solo admin). p_dias NULL = no purgar ese tipo.
-- ---------------------------------------------------------------------------
create function public.retencion_plazo_fijar(p_tipo text, p_dias integer)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_antes integer;
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin de AntroApp cambia los plazos de conservación.' using errcode = 'P0001';
  end if;
  if p_dias is not null and p_dias not between 7 and 3650 then
    raise exception 'El plazo va de 7 a 3650 días (o vacío para no borrar).' using errcode = 'P0001';
  end if;
  select dias into v_antes from public.retencion_plazos where tipo = p_tipo for update;
  if not found then
    raise exception 'No existe ese tipo de dato.' using errcode = 'P0001';
  end if;
  if v_antes is not distinct from p_dias then
    return;
  end if;
  update public.retencion_plazos
     set dias = p_dias, actualizado_por = auth.uid(), actualizado_en = now()
   where tipo = p_tipo;
  insert into public.retencion_ejecuciones (hecho_por, origen, resultado)
  values (auth.uid(), 'plazo', jsonb_build_object('tipo', p_tipo, 'antes', v_antes, 'despues', p_dias));
end;
$$;
revoke all on function public.retencion_plazo_fijar(text, integer) from public, anon, authenticated;
grant execute on function public.retencion_plazo_fijar(text, integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 7. Purga por plazos
--   De verdad: solo la service role (tarea diaria). Vista previa: también el
--   admin. Con todos los plazos nulos regresa sin tocar nada (ni bitácora).
--   Cada tipo procesa a lo más 20,000 filas por corrida («tope»).
-- ---------------------------------------------------------------------------
create function public.retencion_purgar(p_simular boolean default true)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_tope    constant integer := 20000;
  v_jwt_rol text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::json ->> 'role', '');
  v_hoy     date := ((now() at time zone 'America/Mexico_City') - interval '8 hours')::date;
  v_p       record;
  v_corte   timestamptz;
  n         integer;
  v_res     jsonb := '{}'::jsonb;
  v_conf    integer := 0;
  v_total   integer := 0;
begin
  if not (v_jwt_rol = 'service_role'
          or (coalesce(p_simular, true) and coalesce(public.current_role_name() = 'admin', false))) then
    raise exception 'La purga solo la corre la tarea programada; el admin puede ver la vista previa.' using errcode = 'P0001';
  end if;
  p_simular := coalesce(p_simular, true);

  for v_p in select tipo, dias from public.retencion_plazos where dias is not null order by tipo loop
    v_conf := v_conf + 1;
    v_corte := now() - make_interval(days => v_p.dias);
    n := 0;
    if v_p.tipo = 'reservas_contacto' then
      if p_simular then
        select count(*) into n from (
          select 1 from public.reservations r
           where r.fecha < v_hoy - v_p.dias
             and not (r.cliente_nombre in ('[anonimizado]', '[baja]') and r.cliente_telefono is null)
             and not exists (select 1 from public.caja_noches k where k.club_id = r.club_id
                               and k.fecha_operacion = r.fecha and k.estado = 'abierta')
           limit c_tope) x;
      else
        update public.reservations r
           set cliente_nombre = '[anonimizado]', cliente_telefono = null, qr_code = 'anon-' || gen_random_uuid()
         where r.id in (
           select r2.id from public.reservations r2
            where r2.fecha < v_hoy - v_p.dias
              and not (r2.cliente_nombre in ('[anonimizado]', '[baja]') and r2.cliente_telefono is null)
              and not exists (select 1 from public.caja_noches k where k.club_id = r2.club_id
                                and k.fecha_operacion = r2.fecha and k.estado = 'abierta')
            limit c_tope);
        get diagnostics n = row_count;
      end if;
    elsif v_p.tipo = 'invitaciones_cerradas' then
      if p_simular then
        select count(*) into n from (
          select 1 from public.invitaciones i
           where coalesce(i.aceptada_en, i.revocada_en, i.expira_en) < v_corte and i.nombre <> '[anonimizado]'
           limit c_tope) x;
      else
        update public.invitaciones i
           set nombre = '[anonimizado]', correo = 'anonimizado@anonimizado.invalid', telefono = null
         where i.id in (
           select i2.id from public.invitaciones i2
            where coalesce(i2.aceptada_en, i2.revocada_en, i2.expira_en) < v_corte and i2.nombre <> '[anonimizado]'
            limit c_tope);
        get diagnostics n = row_count;
      end if;
    else
      -- Tablas que se borran por fecha de creación.
      if p_simular then
        execute format('select count(*) from (select 1 from public.%I where creado_en < $1 limit %s) x', v_p.tipo, c_tope)
          into n using v_corte;
      else
        execute format('delete from public.%I where ctid in (select ctid from public.%I where creado_en < $1 limit %s)',
                       v_p.tipo, v_p.tipo, c_tope)
          using v_corte;
        get diagnostics n = row_count;
      end if;
    end if;
    v_total := v_total + n;
    v_res := v_res || jsonb_build_object(v_p.tipo, jsonb_build_object('dias', v_p.dias, 'filas', n, 'tope', n >= c_tope));
  end loop;

  v_res := jsonb_build_object('simulado', p_simular, 'configurados', v_conf, 'filas', v_total, 'tipos', v_res);
  if not p_simular and v_conf > 0 then
    insert into public.retencion_ejecuciones (hecho_por, origen, resultado) values (auth.uid(), 'purga', v_res);
  end if;
  return v_res;
end;
$$;
revoke all on function public.retencion_purgar(boolean) from public, anon, authenticated;
grant execute on function public.retencion_purgar(boolean) to authenticated, service_role;

-- (commit propio del archivo: lo pone el bloque)

commit;
