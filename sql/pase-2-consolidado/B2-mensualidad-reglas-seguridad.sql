-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B2 (2 de 9): mensualidad-reglas-seguridad
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-2.md):
--   P6    sql/post-junta/06-mensualidad.sql
--   P7    sql/post-junta/07-config-rp.sql
--   P8    sql/post-junta/08-revision-seguridad.sql
--   P9    sql/post-junta/10-autorizacion-sin-nulos.sql
--   P10   sql/post-junta/11-alertas.sql
-- Rollback: sql/pase-2-consolidado/B2-mensualidad-reglas-seguridad-rollback.sql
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
  if not coalesce((to_regclass('public.aceptaciones_legales') is not null), false) then raise exception 'Falta el bloque B1. No se aplicó nada del bloque B2.'; end if;
  if coalesce((to_regclass('public.alertas_enviadas') is not null), false) then raise exception 'El bloque B2 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== P6 · sql/post-junta/06-mensualidad.sql (sha256 db3a11c192e7) =====
-- ============================================================================
-- AntroApp — Mensualidad del antro con Stripe (modo de prueba primero)
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Rollback: sql/post-junta/06-mensualidad-rollback.sql
--
-- Todo esto solo se usa con la bandera NEXT_PUBLIC_MENSUALIDAD encendida
-- (docs/stripe-mensualidad.md). Con la bandera apagada nadie escribe aquí y
-- clubs.suscripcion_activa sigue funcionando como hoy (botón simulado).
--
--   planes             : planes configurables (precio en Stripe; aquí solo
--                        el id del precio y lo que Stripe reporta).
--   suscripciones      : estado por antro (activa, en_gracia, vencida,
--                        cancelada, sin_suscripcion), lo escribe el webhook.
--   pagos_mensualidad  : historial de facturas (pagadas y fallidas).
--   stripe_eventos     : eventos ya procesados (idempotencia del webhook).
--   config_plataforma  : 'mensualidad_real' = true cuando el cobro es real;
--                        entonces suscripcion_activa queda bajo candado
--                        (deuda 2 de CLAUDE.md): solo el webhook (service_role)
--                        y el admin la cambian.
--
-- Escribe el servidor con service_role (webhook y rutas). Lectura: el admin
-- todo; el dueño, lo de su antro; nadie más (ni gerente ni staff).
-- ============================================================================

create table public.config_plataforma (
  clave       text primary key check (clave in ('mensualidad_real')),
  valor       jsonb not null,
  actualizado_en timestamptz not null default now()
);
insert into public.config_plataforma (clave, valor) values ('mensualidad_real', 'false');
alter table public.config_plataforma enable row level security;
revoke all on public.config_plataforma from public, anon, authenticated;
grant select on public.config_plataforma to authenticated;
grant all on public.config_plataforma to service_role;
create policy config_plataforma_select_admin on public.config_plataforma for select to authenticated
  using ((select public.current_role_name()) = 'admin');

create table public.planes (
  id               uuid primary key default gen_random_uuid(),
  clave            text not null unique check (clave ~ '^[a-z0-9_-]{2,40}$'),
  nombre           text not null check (char_length(nombre) between 2 and 80),
  descripcion      text check (char_length(descripcion) <= 300),
  stripe_price_id  text not null unique check (stripe_price_id ~ '^price_[A-Za-z0-9]+$'),
  -- Lo que reporta Stripe del precio (informativo; el cobro lo hace Stripe).
  monto_centavos   bigint check (monto_centavos >= 0),
  moneda           text not null default 'mxn',
  dias_gracia      int not null default 7 check (dias_gracia between 0 and 60),
  activo           boolean not null default true,
  creado_en        timestamptz not null default now()
);
alter table public.planes enable row level security;
revoke all on public.planes from public, anon, authenticated;
grant select, insert, update on public.planes to authenticated;  -- políticas: leer dueño/admin, escribir solo admin
grant all on public.planes to service_role;
create policy planes_select on public.planes for select to authenticated
  using ((select public.current_role_name()) in ('admin', 'dueno'));
create policy planes_insert_admin on public.planes for insert to authenticated
  with check ((select public.current_role_name()) = 'admin');
create policy planes_update_admin on public.planes for update to authenticated
  using ((select public.current_role_name()) = 'admin')
  with check ((select public.current_role_name()) = 'admin');

create table public.suscripciones (
  club_id                 uuid primary key references public.clubs (id) on delete cascade,
  plan_id                 uuid references public.planes (id),
  stripe_customer_id      text unique,
  stripe_subscription_id  text unique,
  estado                  text not null default 'sin_suscripcion'
                            check (estado in ('sin_suscripcion', 'activa', 'en_gracia', 'vencida', 'cancelada')),
  estado_stripe           text,
  periodo_fin             timestamptz,
  gracia_hasta            timestamptz,
  cancelar_al_final       boolean not null default false,
  -- created del último evento aplicado: un evento más viejo no pisa uno nuevo.
  ultimo_evento_en        timestamptz,
  actualizado_en          timestamptz not null default now()
);
alter table public.suscripciones enable row level security;
revoke all on public.suscripciones from public, anon, authenticated;
grant select on public.suscripciones to authenticated;
grant all on public.suscripciones to service_role;
create policy suscripciones_select on public.suscripciones for select to authenticated
  using ((select public.current_role_name()) = 'admin' or public.club_es_dueno(club_id));

create table public.pagos_mensualidad (
  id                 uuid primary key default gen_random_uuid(),
  club_id            uuid not null references public.clubs (id) on delete cascade,
  stripe_invoice_id  text not null unique,
  monto_centavos     bigint not null check (monto_centavos >= 0),
  moneda             text not null,
  estado             text not null check (estado in ('pagado', 'fallido', 'pendiente', 'anulado')),
  periodo_inicio     timestamptz,
  periodo_fin        timestamptz,
  url_factura        text,
  creado_en          timestamptz not null default now(),
  actualizado_en     timestamptz not null default now()
);
create index pagos_mensualidad_club on public.pagos_mensualidad (club_id, creado_en desc);
alter table public.pagos_mensualidad enable row level security;
revoke all on public.pagos_mensualidad from public, anon, authenticated;
grant select on public.pagos_mensualidad to authenticated;
grant all on public.pagos_mensualidad to service_role;
create policy pagos_mensualidad_select on public.pagos_mensualidad for select to authenticated
  using ((select public.current_role_name()) = 'admin' or public.club_es_dueno(club_id));

create table public.stripe_eventos (
  id            text primary key check (id ~ '^evt_[A-Za-z0-9]+$'),
  tipo          text not null,
  recibido_en   timestamptz not null default now(),
  procesado_en  timestamptz,
  error         text
);
alter table public.stripe_eventos enable row level security;
revoke all on public.stripe_eventos from public, anon, authenticated;
grant all on public.stripe_eventos to service_role;
-- Sin políticas: solo el servidor.

-- Candado de suscripcion_activa cuando el cobro es real.
create or replace function public.clubs_candado_suscripcion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or coalesce(public.current_role_name(), '') = 'admin' then
    return new;  -- service_role (webhook, cron) y admin
  end if;
  if coalesce((select (valor)::text::boolean from public.config_plataforma where clave = 'mensualidad_real'), false) then
    if tg_op = 'INSERT' then
      new.suscripcion_activa := false;
      new.suscripcion_activada_en := null;
    elsif new.suscripcion_activa is distinct from old.suscripcion_activa
          or new.suscripcion_activada_en is distinct from old.suscripcion_activada_en then
      raise exception 'La suscripción se activa con el pago de la mensualidad.' using errcode = 'P0001';
    end if;
  end if;
  return new;
end;
$$;
create trigger clubs_candado_suscripcion before insert or update on public.clubs
  for each row execute function public.clubs_candado_suscripcion();

-- ===== P7 · sql/post-junta/07-config-rp.sql (sha256 c3aaf5d40e9f) =====
-- ============================================================================
-- AntroApp — Configuración por antro: qué ve el RP y regla de comisión
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Requiere: pase 1 (caja_liquidar_cuenta, rp_progreso_cuota,
--           rp_nivel_visibilidad, es_gerente_o_dueno, club_fecha_operacion).
-- Rollback: sql/post-junta/07-config-rp-rollback.sql
--
-- Lo edita el dueño o el gerente en su panel; queda en una bitácora.
--   1. Qué ve el RP de sus clientes (club_config_rp): solo estado, estado y
--      monto, o estado, monto y botellas (renglones de consumo). Aplica al
--      momento (no es dinero).
--   2. Regla de comisión del antro (reglas_comision, con vigencia):
--        porcentaje  → % del consumo de la cuenta
--        fijo        → $X por reserva que consume
--        cuota       → las primeras N reservas de la semana no pagan; desde
--                      la N+1 cada una paga $X
--      Un cambio vale SIEMPRE desde el lunes siguiente (semana de nómina):
--      nunca retroactivo. La comisión guarda con qué regla se calculó.
--   Compatibilidad: un antro SIN regla nueva sigue con lo de hoy
--   (clubs.comision_*); y la regla personalizada de un RP
--   (rp_comision_overrides) sigue ganando sobre la del antro.
--   El staff no lee estas tablas (deuda 9, para lo nuevo).
-- ============================================================================

create table public.club_config_rp (
  club_id           uuid primary key references public.clubs (id) on delete cascade,
  nivel_visibilidad text not null default 'estado_monto'
                      check (nivel_visibilidad in ('estado', 'estado_monto', 'estado_monto_botellas')),
  actualizado_por   uuid references public.profiles (id),
  actualizado_en    timestamptz not null default now()
);

create table public.reglas_comision (
  id               uuid primary key default gen_random_uuid(),
  club_id          uuid not null references public.clubs (id) on delete cascade,
  tipo             text not null check (tipo in ('porcentaje', 'fijo', 'cuota')),
  cuota            int not null default 0 check (cuota between 0 and 100),
  porcentaje_bp    int check (porcentaje_bp between 1 and 10000),          -- 1000 = 10 %
  monto_centavos   bigint check (monto_centavos between 1 and 10000000),   -- hasta $100,000
  vigente_desde    date not null check (extract(isodow from vigente_desde) = 1),  -- siempre lunes
  vigente_hasta    date,
  creada_por       uuid not null references public.profiles (id),
  creada_en        timestamptz not null default now(),
  check (vigente_hasta is null or vigente_hasta >= vigente_desde),
  check (
    (tipo = 'porcentaje' and porcentaje_bp is not null and monto_centavos is null and cuota = 0) or
    (tipo = 'fijo' and monto_centavos is not null and porcentaje_bp is null and cuota = 0) or
    (tipo = 'cuota' and monto_centavos is not null and porcentaje_bp is null and cuota >= 1)
  )
);
create unique index reglas_comision_una_abierta on public.reglas_comision (club_id) where vigente_hasta is null;
create index reglas_comision_club on public.reglas_comision (club_id, vigente_desde);

create table public.config_rp_cambios (
  id             uuid primary key default gen_random_uuid(),
  club_id        uuid not null references public.clubs (id) on delete cascade,
  que            text not null check (que in ('visibilidad', 'regla_comision')),
  antes          jsonb,
  despues        jsonb not null,
  vigente_desde  date,
  hecho_por      uuid not null references public.profiles (id),
  hecho_en       timestamptz not null default now()
);
create index config_rp_cambios_club on public.config_rp_cambios (club_id, hecho_en desc);

alter table public.commissions add column regla_id uuid references public.reglas_comision (id);

-- RLS: leen admin, dueño y gerente del antro (es_gerente_o_dueno). El staff y
-- el RP no. Nadie escribe directo: solo las funciones de abajo.
alter table public.club_config_rp enable row level security;
alter table public.reglas_comision enable row level security;
alter table public.config_rp_cambios enable row level security;
revoke all on public.club_config_rp, public.reglas_comision, public.config_rp_cambios from public, anon, authenticated;
grant select on public.club_config_rp, public.reglas_comision, public.config_rp_cambios to authenticated;
grant all on public.club_config_rp, public.reglas_comision, public.config_rp_cambios to service_role;
create policy club_config_rp_select on public.club_config_rp for select to authenticated
  using (public.es_gerente_o_dueno(club_id));
create policy reglas_comision_select on public.reglas_comision for select to authenticated
  using (public.es_gerente_o_dueno(club_id));
create policy config_rp_cambios_select on public.config_rp_cambios for select to authenticated
  using (public.es_gerente_o_dueno(club_id));

-- Lunes de la semana de una fecha.
create or replace function public.lunes_de(p_fecha date)
returns date
language sql
immutable
set search_path = ''
as $$
  select p_fecha - (extract(isodow from p_fecha)::int - 1);
$$;

-- Regla del antro vigente en una noche (nula si no hay: se usa lo de hoy).
create or replace function public.regla_comision_vigente(p_club uuid, p_fecha date)
returns public.reglas_comision
language sql
stable
security definer
set search_path = ''
as $$
  select r.* from public.reglas_comision r
  where r.club_id = p_club and r.vigente_desde <= p_fecha
    and (r.vigente_hasta is null or r.vigente_hasta >= p_fecha)
  order by r.vigente_desde desc
  limit 1;
$$;
revoke all on function public.regla_comision_vigente(uuid, date) from public, anon, authenticated;

-- Qué ve el RP: lo configurado, o "estado y monto" (lo de hoy).
create or replace function public.rp_nivel_visibilidad(p_club_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select c.nivel_visibilidad from public.club_config_rp c where c.club_id = p_club_id), 'estado_monto');
$$;

-- Descripción de la regla en vigor (nueva o la de hoy), para la bitácora y la pantalla.
create or replace function public.regla_comision_descripcion(p_club uuid, p_fecha date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_r public.reglas_comision;
  v_c public.clubs%rowtype;
begin
  v_r := public.regla_comision_vigente(p_club, p_fecha);
  if v_r.id is not null then
    return jsonb_build_object('origen', 'regla', 'id', v_r.id, 'tipo', v_r.tipo, 'cuota', v_r.cuota,
      'porcentaje_bp', v_r.porcentaje_bp, 'monto_centavos', v_r.monto_centavos, 'vigente_desde', v_r.vigente_desde);
  end if;
  select * into v_c from public.clubs where id = p_club;
  -- Lo de hoy: desbloqueo D = la D-ésima ya paga, o sea cuota N = D − 1.
  return jsonb_build_object('origen', 'anterior',
    'tipo', case when coalesce(v_c.comision_desbloqueo_reservas, 0) > 1 then 'cuota'
                 when v_c.comision_tipo = 'porcentaje' then 'porcentaje' else 'fijo' end,
    'cuota', greatest(coalesce(v_c.comision_desbloqueo_reservas, 0) - 1, 0),
    'porcentaje_bp', case when v_c.comision_tipo = 'porcentaje' then round(v_c.comision_monto * 100)::int end,
    'monto_centavos', case when v_c.comision_tipo = 'fijo' then round(v_c.comision_monto * 100)::bigint end,
    'modo_pago', v_c.pago_rp_modo);
end;
$$;
revoke all on function public.regla_comision_descripcion(uuid, date) from public, anon, authenticated;

-- Configuración completa para la pantalla del dueño o gerente.
create or replace function public.config_rp_actual(p_club uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_hoy date;
  v_prog public.reglas_comision;
begin
  if not public.es_gerente_o_dueno(p_club) then
    raise exception 'Solo el dueño o el gerente ven la configuración de los RPs.' using errcode = 'P0001';
  end if;
  v_hoy := public.club_fecha_operacion(p_club, now());
  select * into v_prog from public.reglas_comision
  where club_id = p_club and vigente_desde > v_hoy order by vigente_desde desc limit 1;
  return jsonb_build_object(
    'nivel_visibilidad', public.rp_nivel_visibilidad(p_club),
    'modo_pago', (select pago_rp_modo from public.clubs where id = p_club),
    'vigente', public.regla_comision_descripcion(p_club, v_hoy),
    'programada', case when v_prog.id is null then null else jsonb_build_object(
      'tipo', v_prog.tipo, 'cuota', v_prog.cuota, 'porcentaje_bp', v_prog.porcentaje_bp,
      'monto_centavos', v_prog.monto_centavos, 'vigente_desde', v_prog.vigente_desde) end,
    'siguiente_lunes', public.lunes_de(v_hoy) + 7,
    'rps_con_regla_propia', (select count(*) from public.rp_comision_overrides o where o.club_id = p_club));
end;
$$;
revoke all on function public.config_rp_actual(uuid) from public, anon;
grant execute on function public.config_rp_actual(uuid) to authenticated;

create or replace function public.config_rp_cambiar_visibilidad(p_club uuid, p_nivel text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_antes text;
begin
  if not public.es_gerente_o_dueno(p_club) then
    raise exception 'Solo el dueño o el gerente cambian lo que ven los RPs.' using errcode = 'P0001';
  end if;
  if p_nivel not in ('estado', 'estado_monto', 'estado_monto_botellas') then
    raise exception 'Opción inválida.' using errcode = 'P0001';
  end if;
  v_antes := public.rp_nivel_visibilidad(p_club);
  if v_antes = p_nivel then
    return;
  end if;
  insert into public.club_config_rp (club_id, nivel_visibilidad, actualizado_por, actualizado_en)
  values (p_club, p_nivel, auth.uid(), now())
  on conflict (club_id) do update set nivel_visibilidad = excluded.nivel_visibilidad,
    actualizado_por = excluded.actualizado_por, actualizado_en = excluded.actualizado_en;
  insert into public.config_rp_cambios (club_id, que, antes, despues, vigente_desde, hecho_por)
  values (p_club, 'visibilidad', to_jsonb(v_antes), to_jsonb(p_nivel), public.club_fecha_operacion(p_club, now()), auth.uid());
end;
$$;
revoke all on function public.config_rp_cambiar_visibilidad(uuid, text) from public, anon;
grant execute on function public.config_rp_cambiar_visibilidad(uuid, text) to authenticated;

-- Cambia la regla del antro DESDE EL LUNES SIGUIENTE. Si ya había un cambio
-- programado (todavía no vigente), lo reemplaza.
create or replace function public.config_rp_cambiar_regla(
  p_club uuid, p_tipo text, p_cuota int, p_porcentaje_bp int, p_monto_centavos bigint)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_hoy     date;
  v_desde   date;
  v_abierta public.reglas_comision;
  v_antes   jsonb;
  v_id      uuid;
begin
  if not public.es_gerente_o_dueno(p_club) then
    raise exception 'Solo el dueño o el gerente cambian la regla de pago de los RPs.' using errcode = 'P0001';
  end if;
  if p_tipo = 'porcentaje' and (p_porcentaje_bp is null or p_porcentaje_bp not between 1 and 10000) then
    raise exception 'El porcentaje va de 0.01 %% a 100 %%.' using errcode = 'P0001';
  elsif p_tipo in ('fijo', 'cuota') and (p_monto_centavos is null or p_monto_centavos not between 1 and 10000000) then
    raise exception 'El monto va de $0.01 a $100,000.' using errcode = 'P0001';
  elsif p_tipo = 'cuota' and (p_cuota is null or p_cuota not between 1 and 100) then
    raise exception 'La cuota va de 1 a 100 reservas.' using errcode = 'P0001';
  elsif p_tipo not in ('porcentaje', 'fijo', 'cuota') then
    raise exception 'Tipo de regla inválido.' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('regla_comision|' || p_club::text, 0));
  v_hoy := public.club_fecha_operacion(p_club, now());
  v_desde := public.lunes_de(v_hoy) + 7;
  v_antes := coalesce(
    (select jsonb_build_object('tipo', r.tipo, 'cuota', r.cuota, 'porcentaje_bp', r.porcentaje_bp,
       'monto_centavos', r.monto_centavos, 'vigente_desde', r.vigente_desde, 'programada', true)
     from public.reglas_comision r where r.club_id = p_club and r.vigente_desde >= v_desde),
    public.regla_comision_descripcion(p_club, v_hoy));

  -- Lo programado (aún no vigente) se reemplaza; lo vigente se cierra el domingo.
  delete from public.reglas_comision where club_id = p_club and vigente_desde >= v_desde;
  select * into v_abierta from public.reglas_comision where club_id = p_club and vigente_hasta is null for update;
  if v_abierta.id is not null then
    update public.reglas_comision set vigente_hasta = v_desde - 1 where id = v_abierta.id;
  end if;
  insert into public.reglas_comision (club_id, tipo, cuota, porcentaje_bp, monto_centavos, vigente_desde, creada_por)
  values (p_club, p_tipo,
          case when p_tipo = 'cuota' then p_cuota else 0 end,
          case when p_tipo = 'porcentaje' then p_porcentaje_bp end,
          case when p_tipo in ('fijo', 'cuota') then p_monto_centavos end,
          v_desde, auth.uid())
  returning id into v_id;

  insert into public.config_rp_cambios (club_id, que, antes, despues, vigente_desde, hecho_por)
  values (p_club, 'regla_comision', v_antes,
          jsonb_build_object('tipo', p_tipo, 'cuota', case when p_tipo = 'cuota' then p_cuota else 0 end,
            'porcentaje_bp', case when p_tipo = 'porcentaje' then p_porcentaje_bp end,
            'monto_centavos', case when p_tipo in ('fijo', 'cuota') then p_monto_centavos end),
          v_desde, auth.uid());
  return jsonb_build_object('regla_id', v_id, 'vigente_desde', v_desde);
end;
$$;
revoke all on function public.config_rp_cambiar_regla(uuid, text, int, int, bigint) from public, anon;
grant execute on function public.config_rp_cambiar_regla(uuid, text, int, int, bigint) to authenticated;

-- Bitácora con nombres, para la pantalla.
create or replace function public.config_rp_historial(p_club uuid)
returns table (hecho_en timestamptz, que text, antes jsonb, despues jsonb, vigente_desde date, quien text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.es_gerente_o_dueno(p_club) then
    raise exception 'Solo el dueño o el gerente ven estos cambios.' using errcode = 'P0001';
  end if;
  return query
    select c.hecho_en, c.que, c.antes, c.despues, c.vigente_desde, p.nombre
    from public.config_rp_cambios c join public.profiles p on p.id = c.hecho_por
    where c.club_id = p_club order by c.hecho_en desc limit 50;
end;
$$;
revoke all on function public.config_rp_historial(uuid) from public, anon;
grant execute on function public.config_rp_historial(uuid) to authenticated;

-- Liquidación de la cuenta: igual que antes, pero si el antro tiene regla
-- nueva vigente para ESA noche (y el RP no tiene regla propia), la usa.
create or replace function public.caja_liquidar_cuenta(p_cuenta_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cuenta public.mesa_cuentas%rowtype;
  v_res public.reservations%rowtype;
  v_club public.clubs%rowtype;
  v_regla public.reglas_comision;
  v_fecha date;
  v_lunes date;
  v_base bigint;
  v_tipo text;
  v_monto numeric;
  v_desbloqueo int;
  v_conteo int;
  v_centavos bigint;
  v_propia boolean;
begin
  select * into v_cuenta from public.mesa_cuentas where id = p_cuenta_id for update;
  if not found or v_cuenta.liquidada_en is not null then
    return;
  end if;

  select coalesce(sum(monto_centavos), 0) into v_base
  from public.caja_consumos where cuenta_id = v_cuenta.id and not anulado;

  if v_base > 0 and v_cuenta.reservation_id is not null then
    select * into v_res from public.reservations where id = v_cuenta.reservation_id;
    select * into v_club from public.clubs where id = v_cuenta.club_id;
    select n.fecha_operacion into v_fecha
    from public.mesa_sesiones s join public.caja_noches n on n.id = s.noche_id
    where s.id = v_cuenta.sesion_id;
    v_lunes := v_fecha - (extract(isodow from v_fecha)::int - 1);

    if v_res.source = 'rp' and v_cuenta.rp_id is not null and v_club.pago_rp_modo = 'reserva' then
      select o.comision_tipo, o.comision_monto, o.comision_desbloqueo_reservas
        into v_tipo, v_monto, v_desbloqueo
      from public.rp_comision_overrides o
      where o.club_id = v_club.id and o.rp_id = v_cuenta.rp_id;
      v_propia := found;
      if not v_propia then
        v_regla := public.regla_comision_vigente(v_club.id, v_fecha);
        if v_regla.id is null then
          v_tipo := v_club.comision_tipo;
          v_monto := v_club.comision_monto;
          v_desbloqueo := v_club.comision_desbloqueo_reservas;
        end if;
      end if;

      perform pg_advisory_xact_lock(hashtextextended(v_cuenta.rp_id::text || '|' || v_lunes::text, 0));
      select count(*) into v_conteo
      from public.commissions c
      join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.rp_id = v_cuenta.rp_id and r.club_id = v_club.id
        and c.status <> 'anulada'
        and r.fecha between v_lunes and v_lunes + 6;

      if v_regla.id is not null then
        -- Regla nueva: cuota N = las primeras N de la semana no pagan.
        v_centavos := case v_regla.tipo
          when 'porcentaje' then round(v_base * v_regla.porcentaje_bp / 10000.0)
          when 'fijo' then v_regla.monto_centavos
          else case when v_conteo < v_regla.cuota then 0 else v_regla.monto_centavos end
        end;
      else
        -- Lo de hoy (desbloqueo D: la D-ésima ya paga).
        v_centavos := case
          when (v_conteo + 1) < coalesce(v_desbloqueo, 0) then 0
          when v_tipo = 'fijo' then round(coalesce(v_monto, 0) * 100)
          else round(v_base * coalesce(v_monto, 0) / 100)
        end;
      end if;

      insert into public.commissions (reservation_id, rp_id, tipo, monto, status, regla_id)
      values (v_res.id, v_cuenta.rp_id, 'rp', round(v_centavos / 100.0, 2), 'pendiente', v_regla.id)
      on conflict (reservation_id) do nothing;
    end if;

    update public.reservations set consumo_monto = round(v_base / 100.0, 2) where id = v_res.id;
  end if;

  update public.mesa_cuentas set liquidada_en = now() where id = v_cuenta.id;
end;
$$;

-- Progreso de la cuota del RP: con regla nueva vigente hoy (sin regla
-- propia del RP) usa esa; si no, lo de hoy. Se devuelve con la convención
-- que ya usa el panel: "cuota" = número de la primera reserva que paga.
create or replace function public.rp_progreso_cuota()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rp     uuid := auth.uid();
  v_club   uuid := public.current_club_id();
  v_modo   text;
  v_tipo   text;
  v_monto  numeric;
  v_n      int;
  v_lunes  date;
  v_llevas int;
  v_hoy    date;
  v_regla  public.reglas_comision;
begin
  if v_rp is null or public.current_role_name() is distinct from 'rp' or v_club is null then
    raise exception 'Solo para RPs';
  end if;
  if exists (select 1 from public.profiles p where p.id = v_rp and p.activo is false) then
    raise exception 'Tu cuenta está desactivada';
  end if;
  select c.pago_rp_modo into v_modo from public.clubs c where c.id = v_club;
  v_hoy := public.club_fecha_operacion(v_club, now());
  select o.comision_tipo, o.comision_monto, o.comision_desbloqueo_reservas
    into v_tipo, v_monto, v_n
  from public.rp_comision_overrides o
  where o.club_id = v_club and o.rp_id = v_rp;
  if not found then
    v_regla := public.regla_comision_vigente(v_club, v_hoy);
    if v_regla.id is not null then
      v_tipo := 'fijo';
      v_monto := v_regla.monto_centavos / 100.0;
      v_n := case when v_regla.tipo = 'cuota' then v_regla.cuota + 1 else 0 end;
    else
      select c.comision_tipo, c.comision_monto, c.comision_desbloqueo_reservas
        into v_tipo, v_monto, v_n
      from public.clubs c where c.id = v_club;
    end if;
  end if;

  if v_modo is distinct from 'reserva' or coalesce(v_n, 0) <= 1 then
    return jsonb_build_object('tiene_cuota', false);
  end if;

  v_lunes := v_hoy - (extract(isodow from v_hoy)::int - 1);
  select count(*) into v_llevas
  from public.commissions c join public.reservations r on r.id = c.reservation_id
  where c.tipo = 'rp' and c.rp_id = v_rp and r.club_id = v_club and c.status <> 'anulada'
    and r.fecha between v_lunes and v_lunes + 6;

  return jsonb_build_object(
    'tiene_cuota', true,
    'cuota', v_n,
    'llevas', v_llevas,
    'semana_desde', v_lunes,
    'semana_hasta', v_lunes + 6,
    'tipo', v_tipo,
    'monto', v_monto,
    'siguiente_paga', (v_llevas + 1) >= v_n);
end;
$$;

-- ===== P8 · sql/post-junta/08-revision-seguridad.sql (sha256 ed6aad7e8b57) =====
-- ============================================================================
-- AntroApp — Arreglos de la revisión de seguridad de post-junta
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Requiere: sql/post-junta/02, 05 y 06.
-- Rollback: sql/post-junta/08-revision-seguridad-rollback.sql
--
-- 1. Contraseña temporal (alta de antros): mientras la cuenta tenga
--    app_metadata.debe_cambiar en su token, current_role_name() es nulo: no
--    ve ni hace nada hasta elegir su contraseña (la pantalla ya la manda a
--    /cambiar-contrasena; esto lo impone la base aunque se salte la pantalla).
-- 2. Legales: solo se acepta una versión publicada (versiones_legales).
-- 3. Mensualidad:
--    a) mensualidad_aplicar_suscripcion(): compara y escribe con candado en
--       UNA transacción (dos eventos simultáneos ya no se pisan) y desempata
--       eventos del mismo segundo por el estado más avanzado
--       (incomplete < activo/atrasado < cancelado).
--    b) Mientras la suscripción guardada siga viva, los eventos de OTRA
--       suscripción del mismo antro no cambian su estado.
--    c) mensualidad_vencimientos(): vence, despublica y vuelve a publicar en
--       una sola sentencia por paso (sin carreras con el webhook).
--    d) stripe_eventos.procesando_desde: cada evento lo procesa un solo
--       servidor a la vez.
-- ============================================================================

-- 1. Sin rol mientras deba cambiar su contraseña temporal.
create or replace function public.current_role_name()
returns text
language sql
stable
security definer
set search_path = 'public'
as $$
  select role from profiles
  where id = auth.uid() and activo is not false
    and coalesce((auth.jwt() -> 'app_metadata' ->> 'debe_cambiar')::boolean, false) = false;
$$;

-- 2. Versiones publicadas de los documentos legales.
create table public.versiones_legales (
  version       text primary key check (char_length(version) between 1 and 40),
  publicada_en  timestamptz not null default now()
);
insert into public.versiones_legales (version) values ('2026-11-24-borrador');
alter table public.versiones_legales enable row level security;
revoke all on public.versiones_legales from public, anon, authenticated;
grant select on public.versiones_legales to authenticated;
grant all on public.versiones_legales to service_role;
create policy versiones_legales_select on public.versiones_legales for select to authenticated using (true);

drop policy aceptaciones_insert_propia on public.aceptaciones_legales;
create policy aceptaciones_insert_propia on public.aceptaciones_legales for insert to authenticated
  with check (profile_id = (select auth.uid())
              and exists (select 1 from public.versiones_legales v where v.version = aceptaciones_legales.version));

-- 3d. Reclamo de eventos.
alter table public.stripe_eventos add column procesando_desde timestamptz;

-- Siguiente corte de las 08:00 (zona del antro) en o después de un instante.
create or replace function public.siguiente_corte(p_desde timestamptz, p_zona text)
returns timestamptz
language sql
stable
set search_path = ''
as $$
  select case
    when (p_desde at time zone p_zona)::time <= time '08:00'
      then ((p_desde at time zone p_zona)::date + time '08:00') at time zone p_zona
    else ((p_desde at time zone p_zona)::date + 1 + time '08:00') at time zone p_zona
  end;
$$;

create or replace function public.mensualidad_rango_status(p_status text)
returns int
language sql
immutable
set search_path = ''
as $$
  select case p_status
    when 'incomplete' then 0
    when 'incomplete_expired' then 1
    when 'canceled' then 3
    else 2
  end;
$$;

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

-- 1b. Lo mismo para el dueño y el dueño de grupo: sin rol vigente (dado de
-- baja o con contraseña temporal) no cuenta como dueño. Quedan políticas que
-- comparan clubs.dueno_id = auth.uid() directo (ver docs/reporte-post-junta.md).
create or replace function public.club_es_dueno(p_club_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
     and public.current_role_name() is not null
     and exists (select 1 from public.clubs c where c.id = p_club_id and c.dueno_id = auth.uid());
$$;

create or replace function public.club_es_dueno_grupo(p_club_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
     and public.current_role_name() is not null
     and exists (
       select 1
       from public.grupo_miembros m
       join public.grupo_clubs gc on gc.grupo_id = m.grupo_id
       where m.profile_id = auth.uid()
         and m.rol_grupo = 'dueno_grupo'
         and gc.club_id = p_club_id);
$$;

-- ===== P9 · sql/post-junta/10-autorizacion-sin-nulos.sql (sha256 b86c5457109d) =====
-- ============================================================================
-- AntroApp — Autorización que nunca queda en NULL
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- IMPORTANTE: corrige un hueco ALTO del SQL del PASE 1 (candidato-pase):
--   aplicar en el mismo pase, inmediatamente después de sus funciones.
-- Rollback: sql/post-junta/10-autorizacion-sin-nulos-rollback.sql
--
-- En plpgsql, "if not (rol = 'admin' or ...) then raise" NO rechaza cuando
-- la condición da NULL, y da NULL si current_role_name() es nulo: una cuenta
-- de Auth sin perfil (cualquiera la crea con signUp directo a Supabase), un
-- perfil dado de baja o con contraseña temporal. Probado en dev ANTES de
-- este arreglo: una cuenta sin perfil leía nomina_semana y
-- grupo_rendimiento_rp de cualquier antro, y actividad_club.
-- Arreglo mínimo: los ayudantes de autorización devuelven false en vez de
-- NULL (coalesce) y las condiciones en línea van dentro de coalesce(…, false).
-- Cuerpos tomados del catálogo de dev; solo cambian esas líneas.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.caja_tiene_permiso(p_club_id uuid, p_permiso text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
  v_permitido boolean;
begin
  if auth.uid() is null then
    return false;
  end if;
  if v_rol = 'admin' then
    return true;
  end if;
  if public.club_es_dueno(p_club_id) then
    return true;
  end if;
  -- El dueño de grupo LEE todos sus antros (caja_puede_ver) pero no opera la
  -- caja (decisión 13). Si se decide que sí, basta con:
  --   if public.club_es_dueno_grupo(p_club_id) then return true; end if;
  if v_rol is null or v_rol not in ('staff', 'gerente') or public.current_club_id() is distinct from p_club_id then
    return false;
  end if;
  if exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false) then
    return false;
  end if;

  -- 1) Casilla de la persona.
  select cp.permitido into v_permitido
  from public.caja_permisos cp
  where cp.club_id = p_club_id and cp.permiso = p_permiso and cp.profile_id = auth.uid();
  if found then
    return v_permitido;
  end if;

  -- 2) Casilla del rol.
  select cp.permitido into v_permitido
  from public.caja_permisos cp
  where cp.club_id = p_club_id and cp.permiso = p_permiso and cp.rol = v_rol;
  if found then
    return v_permitido;
  end if;

  -- 3) Valores por defecto.
  if v_rol = 'gerente' then
    return true;
  end if;
  return p_permiso in ('puerta', 'abrir_mesa', 'registrar_consumo', 'cobrar', 'cerrar_mesa');
end;
$function$
;

CREATE OR REPLACE FUNCTION public.caja_configurar_permiso(p_club_id uuid, p_permiso text, p_rol text, p_profile_id uuid, p_permitido boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not coalesce(public.current_role_name() = 'admin' or public.club_es_dueno(p_club_id), false) then
    raise exception 'Solo el dueño o el admin configuran permisos de caja';
  end if;
  if (p_rol is null) = (p_profile_id is null) then
    raise exception 'Indica un rol o una persona, no los dos';
  end if;
  if p_profile_id is not null and not exists (
       select 1 from public.profiles
       where id = p_profile_id and club_id = p_club_id and role in ('staff', 'gerente')) then
    raise exception 'La persona no es staff ni gerente de este antro';
  end if;

  if p_rol is not null then
    insert into public.caja_permisos (club_id, permiso, rol, permitido, actualizado_por)
    values (p_club_id, p_permiso, p_rol, p_permitido, auth.uid())
    on conflict (club_id, permiso, rol) where rol is not null
    do update set permitido = excluded.permitido, actualizado_por = auth.uid(), actualizado_en = now();
  else
    insert into public.caja_permisos (club_id, permiso, profile_id, permitido, actualizado_por)
    values (p_club_id, p_permiso, p_profile_id, p_permitido, auth.uid())
    on conflict (club_id, permiso, profile_id) where profile_id is not null
    do update set permitido = excluded.permitido, actualizado_por = auth.uid(), actualizado_en = now();
  end if;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.grupo_rendimiento_rp(p_club_id uuid, p_desde date, p_hasta date)
 RETURNS TABLE(rp_id uuid, rp_nombre text, rp_activo boolean, reservas integer, por_venir integer, entraron integer, consumieron integer, consumo_centavos bigint, ticket_centavos bigint, comisiones_centavos bigint, noches_cerradas_reservas integer, noches_cerradas_consumieron integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
  v_hoy date;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión';
  end if;
  if not coalesce(v_rol = 'admin'
          or public.club_es_dueno(p_club_id)
          or public.club_es_dueno_grupo(p_club_id)
          or (v_rol = 'gerente' and p_club_id = public.current_club_id()
              and exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo)), false) then
    raise exception 'No tienes acceso a este antro';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 93 then
    raise exception 'Rango de fechas inválido (máximo 93 días)';
  end if;
  v_hoy := public.club_fecha_operacion(p_club_id);

  return query
  with res as (
    select r.rp_id, count(*)::int as n,
           count(*) filter (where r.fecha > v_hoy)::int as por_venir,
           count(*) filter (where coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end)
                                  is not distinct from 'entro')::int as entraron,
           count(*) filter (where exists (
             select 1 from public.mesa_cuentas mc join public.caja_consumos k on k.cuenta_id = mc.id
             where mc.reservation_id = r.id and not k.anulado))::int as consumieron,
           count(*) filter (where (r.fecha < v_hoy or exists (select 1 from public.caja_noches nc where nc.club_id = r.club_id and nc.fecha_operacion = r.fecha and nc.estado = 'cerrada')))::int as cerradas,
           count(*) filter (where (r.fecha < v_hoy or exists (select 1 from public.caja_noches nc where nc.club_id = r.club_id and nc.fecha_operacion = r.fecha and nc.estado = 'cerrada')) and exists (
             select 1 from public.mesa_cuentas mc join public.caja_consumos k on k.cuenta_id = mc.id
             where mc.reservation_id = r.id and not k.anulado))::int as consumieron_cerradas
    from public.reservations r
    where r.club_id = p_club_id and r.source = 'rp' and r.rp_id is not null
      and r.fecha between p_desde and p_hasta
    group by r.rp_id
  ),
  con as (
    -- Consumo de las cuentas que vienen de reservas del RP en el rango.
    select r.rp_id, sum(k.monto_centavos)::bigint as cent
    from public.reservations r
    join public.mesa_cuentas mc on mc.reservation_id = r.id
    join public.caja_consumos k on k.cuenta_id = mc.id and not k.anulado
    where r.club_id = p_club_id and r.source = 'rp' and r.rp_id is not null
      and r.fecha between p_desde and p_hasta
    group by r.rp_id
  ),
  com as (
    select x.rp_id, sum(x.cent)::bigint as cent from (
      select c.rp_id, round(c.monto * 100)::bigint as cent
      from public.commissions c join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.status <> 'anulada' and r.club_id = p_club_id
        and r.fecha between p_desde and p_hasta
      union all
      select d.rp_id, round(d.monto * 100)::bigint
      from public.rp_pagos_dia d
      where d.status <> 'anulada' and d.club_id = p_club_id and d.fecha between p_desde and p_hasta
    ) x group by x.rp_id
  ),
  rps as (
    select p.id from public.profiles p where p.role = 'rp' and p.club_id = p_club_id
    union select res.rp_id from res
    union select com.rp_id from com
  )
  select rps.id, p.nombre, coalesce(p.activo, true),
         coalesce(res.n, 0), coalesce(res.por_venir, 0), coalesce(res.entraron, 0), coalesce(res.consumieron, 0),
         coalesce(con.cent, 0),
         case when coalesce(res.consumieron, 0) > 0 then round(coalesce(con.cent, 0)::numeric / res.consumieron)::bigint else 0 end,
         coalesce(com.cent, 0),
         coalesce(res.cerradas, 0), coalesce(res.consumieron_cerradas, 0)
  from rps
  left join public.profiles p on p.id = rps.id
  left join res on res.rp_id = rps.id
  left join con on con.rp_id = rps.id
  left join com on com.rp_id = rps.id
  where rps.id is not null
  order by coalesce(con.cent, 0) desc, p.nombre;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.es_gerente_o_dueno(p_club_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
begin
  if auth.uid() is null then
    return false;
  end if;
  if v_rol = 'admin' or public.club_es_dueno(p_club_id) then
    return true;
  end if;
  return coalesce(v_rol = 'gerente'
     and public.current_club_id() = p_club_id
     and not exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false), false);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.caja_puede_ver(p_club_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
begin
  if v_rol = 'admin' then
    return true;
  end if;
  if public.club_es_dueno(p_club_id) or public.club_es_dueno_grupo(p_club_id) then
    return true;
  end if;
  return coalesce(v_rol in ('staff', 'gerente') and public.current_club_id() = p_club_id
    and not exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo is false), false);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.puede_ver_club(p_club_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_rol text := public.current_role_name();
begin
  if exists (select 1 from public.clubs c
             where c.id = p_club_id and c.estado_verificacion = 'verificado' and c.suscripcion_activa) then
    return true;
  end if;
  if v_rol = 'admin' then
    return true;
  end if;
  if public.club_es_dueno(p_club_id) or public.club_es_dueno_grupo(p_club_id) then
    return true;
  end if;
  return coalesce(v_rol in ('staff', 'gerente', 'rp') and public.current_club_id() = p_club_id, false);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.personal_historial(p_club_id uuid, p_limite integer DEFAULT 50)
 RETURNS TABLE(id uuid, hecho_en timestamp with time zone, accion text, motivo text, persona text, persona_rol text, hecho_por text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not coalesce(
    public.current_role_name() = 'admin'
    or public.club_es_dueno(p_club_id)
    or (public.current_role_name() = 'gerente' and public.current_club_id() = p_club_id)
  , false) then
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
$function$
;

-- ===== P10 · sql/post-junta/11-alertas.sql (sha256 bd5602c0b3fc) =====
-- ============================================================================
-- AntroApp — Registro de alertas por correo enviadas (monitoreo)
-- Fecha: 2026-11-24 (rama post-junta)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO (va en el "pase 2").
-- Rollback: sql/post-junta/11-alertas-rollback.sql
--
-- lib/alertas.ts manda como máximo una alerta de cada tipo por hora; aquí
-- queda cuándo se mandó. Solo el servidor (service_role) la usa. Sin datos
-- personales: solo el tipo y la hora.
-- ============================================================================
create table public.alertas_enviadas (
  id          bigint generated always as identity primary key,
  tipo        text not null check (char_length(tipo) between 1 and 80),
  enviado_en  timestamptz not null default now()
);
create index alertas_enviadas_tipo on public.alertas_enviadas (tipo, enviado_en desc);
alter table public.alertas_enviadas enable row level security;
revoke all on public.alertas_enviadas from public, anon, authenticated;
grant all on public.alertas_enviadas to service_role;

commit;
