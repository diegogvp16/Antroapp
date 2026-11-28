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
