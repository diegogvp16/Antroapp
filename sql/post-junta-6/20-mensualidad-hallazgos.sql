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
