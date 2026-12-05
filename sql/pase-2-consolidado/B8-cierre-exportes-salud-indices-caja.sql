-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B8 (8 de 9): cierre-exportes-salud-indices-caja
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-2.md):
--   Q19   sql/post-junta-2/30-cierre-noche.sql
--   Q20   sql/post-junta-2/31-exportes.sql
--   Q21   sql/post-junta-2/32-salud.sql
--   Q22   sql/post-junta-2/40-boleto-estado.sql
--   Q23   sql/post-junta-2/70-indices.sql
--   Q24   sql/post-junta-2/71-caja-politicas-rapidas.sql
-- Q23: índices SIN «concurrently» (las tablas de hoy son chicas: el bloqueo dura
--   milisegundos). Aun así, pegar fuera del horario de operación del antro.
-- Rollback: sql/pase-2-consolidado/B8-cierre-exportes-salud-indices-caja-rollback.sql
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
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'invitacion_revisar_cupo')), false) then raise exception 'Falta el bloque B7. No se aplicó nada del bloque B8.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_clubs_visibles')), false) then raise exception 'El bloque B8 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== Q19 · sql/post-junta-2/30-cierre-noche.sql (sha256 3c5cf4dba28f) =====
-- ============================================================================
-- AntroApp — Reporte "Cierre de la noche" por antro (B11, carril b-reportes)
-- Fecha: 2026-11-24 (rama b-reportes, desde post-junta-2)
-- Estado: APLICADO Y PROBADO SOLO EN DEV. En producción NO (va en el pase 2).
-- Requiere: pase 1 (caja por mesa, nómina y /grupo, caja idempotencia) y
--           sql/2026-11-21-grupo-conversion.sql con la autorización sin NULL
--           de sql/post-junta/10a (grupo_rendimiento_rp).
-- Rollback: sql/post-junta-2/30-cierre-noche-rollback.sql (solo quita la
--           función; no guarda datos).
--
-- Una sola función de LECTURA, reporte_cierre_noche(club, fecha), que junta
-- en un jsonb todo el cierre de una noche operativa del antro:
--   noche        estado de la caja (abierta / cerrada / sin caja), quién la
--                abrió y la cerró y cuándo; si la noche ya terminó.
--   reservas     total, personas, entraron, en puerta, consumieron, entraron
--                sin consumo, no llegaron y por llegar; y por origen.
--   consumo      total en caja (sin anulados), con y sin reserva, cuentas con
--                consumo y ticket promedio POR CUENTA (igual que /grupo).
--   walk_ins     cuentas sin reserva: número, personas, con consumo y consumo.
--   cobros       cobrado por método (sin anulados) y lo que falta por cobrar.
--   cuadre       el cuadre general guardado al cerrar la noche (contado,
--                diferencia, notas) o null si la noche sigue abierta.
--   anulaciones  consumos y cobros anulados (número y $) y mesas reabiertas.
--   mesas        mesas del antro, mesas usadas, grupos (sesiones) por estado y
--                mesas con más de un grupo.
--   comisiones   comisiones de RP (sin anuladas, también las de $0 por la
--                cuota) y pagos por día de esa noche; cuentas de RP que aún
--                no se cuadran (su comisión todavía no nace).
--   rps          grupo_rendimiento_rp(club, fecha, fecha): la MISMA función
--                de /grupo, solo los RPs con reservas o pagos esa noche.
--
-- Definiciones (las mismas de /grupo y de scripts/verificar-cuadre.mjs, para
-- que las cifras cuadren al centavo):
--   * La noche es la fecha de operación del antro (corte 08:00 en SU zona
--     horaria, club_fecha_operacion). reservations.fecha = p_fecha y la caja
--     es la caja_noches de esa fecha_operacion.
--   * Entró: puerta_estado = 'entro' (o, sin puerta, status = 'usada').
--   * Consumió: la cuenta de la reserva tiene algún consumo no anulado.
--   * La noche "ya terminó" si su fecha es anterior a la noche en curso del
--     antro o si el gerente la cerró en caja. Solo entonces hay "no
--     llegaron"; mientras sigue, quien no ha entrado está "por llegar".
--   * En puerta: parte de "por llegar" (solo con la noche abierta). Si la
--     noche ya terminó, quien se quedó en la puerta cuenta en "no llegaron".
--
-- Acceso (en la base, sin NULL que se cuele): admin, el dueño del antro, el
-- dueño de su grupo y su gerente ACTIVO. Staff, RP, cliente, cuenta sin
-- perfil, dado de baja y contraseña temporal: rechazados (P0001). El staff
-- no ve el reporte porque trae comisiones y pagos a RPs.
-- Sin datos personales de clientes: ni nombres ni teléfonos, solo conteos.
-- Los nombres que salen son del personal (quién abrió o cerró) y de los RPs.
-- ============================================================================

create or replace function public.reporte_cierre_noche(p_club_id uuid, p_fecha date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rol      text := public.current_role_name();
  v_club     record;
  v_hoy      date;
  v_noche    record;
  v_noche_id uuid;
  v_termino  boolean;
  v_momento  text;
  v_reservas jsonb;
  v_origen   jsonb;
  v_consumo  jsonb;
  v_walk     jsonb;
  v_cobros   jsonb;
  v_cuadre   jsonb;
  v_anul     jsonb;
  v_mesas    jsonb;
  v_com      jsonb;
  v_rps      jsonb;
  v_nombre_abrio  text;
  v_nombre_cerro  text;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para ver el cierre de la noche.' using errcode = 'P0001';
  end if;
  if p_club_id is null or p_fecha is null then
    raise exception 'Elige el antro y la noche.' using errcode = 'P0001';
  end if;
  -- Mismo acceso que grupo_rendimiento_rp (que se llama abajo y vuelve a
  -- autorizar). coalesce: si algo sale NULL, NO pasa.
  if not coalesce(v_rol = 'admin'
          or public.club_es_dueno(p_club_id)
          or public.club_es_dueno_grupo(p_club_id)
          or (v_rol = 'gerente' and p_club_id = public.current_club_id()
              and exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo)), false) then
    raise exception 'No tienes acceso al cierre de este antro.' using errcode = 'P0001';
  end if;

  select c.id, c.nombre, c.zona_horaria into v_club from public.clubs c where c.id = p_club_id;
  if v_club.id is null then
    raise exception 'No encontramos ese antro.' using errcode = 'P0001';
  end if;
  v_hoy := public.club_fecha_operacion(p_club_id);
  if p_fecha < date '2020-01-01' or p_fecha > v_hoy + 92 then
    raise exception 'Elige una noche entre 2020 y los próximos 3 meses.' using errcode = 'P0001';
  end if;

  select n.id, n.estado, n.abierta_por, n.abierta_en, n.cerrada_por, n.cerrada_en
    into v_noche
  from public.caja_noches n
  where n.club_id = p_club_id and n.fecha_operacion = p_fecha;
  v_noche_id := v_noche.id;

  v_termino := p_fecha < v_hoy or coalesce(v_noche.estado = 'cerrada', false);
  v_momento := case when p_fecha > v_hoy then 'futura' when p_fecha = v_hoy then 'en_curso' else 'pasada' end;

  select p.nombre into v_nombre_abrio from public.profiles p where p.id = v_noche.abierta_por;
  select p.nombre into v_nombre_cerro from public.profiles p where p.id = v_noche.cerrada_por;

  -- ---------- Reservas de la noche ----------
  with r as (
    select r.source,
           coalesce(r.personas, 0) as personas,
           coalesce(coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end) = 'entro', false) as entro,
           coalesce(r.puerta_estado = 'en_puerta', false) as en_puerta,
           cons.cent is not null as consumio,
           coalesce(cons.cent, 0) as cent
    from public.reservations r
    left join lateral (
      select sum(k.monto_centavos)::bigint as cent
      from public.mesa_cuentas mc
      join public.caja_consumos k on k.cuenta_id = mc.id and not k.anulado
      where mc.reservation_id = r.id
    ) cons on true
    where r.club_id = p_club_id and r.fecha = p_fecha
  ),
  t as (
    select case when grouping(x.source) = 1 then 'total' else coalesce(x.source, 'sin_origen') end as origen,
           count(*)::int as reservas,
           coalesce(sum(x.personas), 0)::int as personas,
           count(*) filter (where x.entro)::int as entraron,
           count(*) filter (where not x.entro and x.en_puerta and not v_termino)::int as en_puerta,
           count(*) filter (where x.consumio)::int as consumieron,
           count(*) filter (where x.entro and not x.consumio)::int as entraron_sin_consumo,
           count(*) filter (where not x.entro and v_termino)::int as no_llegaron,
           count(*) filter (where not x.entro and not v_termino)::int as por_llegar,
           coalesce(sum(x.cent), 0)::bigint as consumo_centavos
    from r x
    group by grouping sets ((x.source), ())
  )
  select
    coalesce((select to_jsonb(t) - 'origen' from t where t.origen = 'total'),
             jsonb_build_object('reservas', 0, 'personas', 0, 'entraron', 0, 'en_puerta', 0, 'consumieron', 0,
                                'entraron_sin_consumo', 0, 'no_llegaron', 0, 'por_llegar', 0, 'consumo_centavos', 0)),
    coalesce((select jsonb_agg(to_jsonb(t) order by t.origen) from t where t.origen in ('organica', 'rp')), '[]'::jsonb)
    into v_reservas, v_origen;

  -- ---------- Consumo en caja (por la noche de la caja) ----------
  select jsonb_build_object(
           'total_centavos',        coalesce(sum(k.monto_centavos), 0)::bigint,
           'con_reserva_centavos',  coalesce(sum(k.monto_centavos) filter (where k.reservation_id is not null), 0)::bigint,
           'sin_reserva_centavos',  coalesce(sum(k.monto_centavos) filter (where k.reservation_id is null), 0)::bigint,
           'cuentas_con_consumo',   count(distinct k.cuenta_id)::int,
           'renglones',             count(*)::int,
           'ticket_promedio_centavos',
             case when count(distinct k.cuenta_id) > 0
                  then round(sum(k.monto_centavos)::numeric / count(distinct k.cuenta_id))::bigint else 0 end)
    into v_consumo
  from public.caja_consumos k
  where k.noche_id = v_noche_id and k.club_id = p_club_id and not k.anulado;

  -- ---------- Cuentas sin reserva (walk-in) ----------
  with c as (
    select mc.id, mc.origen, mc.personas,
           (select sum(k.monto_centavos) from public.caja_consumos k where k.cuenta_id = mc.id and not k.anulado)::bigint as cent
    from public.mesa_cuentas mc
    join public.mesa_sesiones s on s.id = mc.sesion_id
    where s.noche_id = v_noche_id and mc.club_id = p_club_id
  )
  select jsonb_build_object(
           'cuentas_total',   count(*)::int,
           'cuentas_reserva', count(*) filter (where c.origen = 'reserva')::int,
           'cuentas',         count(*) filter (where c.origen = 'walk_in')::int,
           'personas',        coalesce(sum(c.personas) filter (where c.origen = 'walk_in'), 0)::int,
           'con_consumo',     count(*) filter (where c.origen = 'walk_in' and c.cent is not null)::int,
           'consumo_centavos', coalesce(sum(c.cent) filter (where c.origen = 'walk_in'), 0)::bigint)
    into v_walk
  from c;

  -- ---------- Cobros por método (sin anulados) ----------
  select jsonb_build_object(
           'efectivo_centavos', coalesce(sum(p.monto_centavos) filter (where p.metodo = 'efectivo'), 0)::bigint,
           'tarjeta_centavos',  coalesce(sum(p.monto_centavos) filter (where p.metodo = 'tarjeta'), 0)::bigint,
           'otro_centavos',     coalesce(sum(p.monto_centavos) filter (where p.metodo = 'otro'), 0)::bigint,
           'total_centavos',    coalesce(sum(p.monto_centavos), 0)::bigint,
           'cobros',            count(*)::int,
           'por_cobrar_centavos', (v_consumo ->> 'total_centavos')::bigint - coalesce(sum(p.monto_centavos), 0)::bigint)
    into v_cobros
  from public.caja_pagos p
  where p.noche_id = v_noche_id and p.club_id = p_club_id and not p.anulado;

  -- ---------- Cuadre general guardado al cerrar la noche ----------
  select jsonb_build_object(
           'registrado_centavos',       q.registrado_centavos,
           'cobrado_efectivo_centavos', q.cobrado_efectivo_centavos,
           'cobrado_tarjeta_centavos',  q.cobrado_tarjeta_centavos,
           'cobrado_otro_centavos',     q.cobrado_otro_centavos,
           'saldo_sin_cobrar_centavos', q.saldo_sin_cobrar_centavos,
           'contado_efectivo_centavos', q.contado_efectivo_centavos,
           'contado_tarjeta_centavos',  q.contado_tarjeta_centavos,
           'contado_otro_centavos',     q.contado_otro_centavos,
           'diferencia_centavos',       q.diferencia_centavos,
           'notas',                     q.notas,
           'hecho_en',                  q.hecho_en,
           'hecho_por_nombre',          (select p.nombre from public.profiles p where p.id = q.hecho_por))
    into v_cuadre
  from public.caja_cuadres q
  where q.noche_id = v_noche_id and q.tipo = 'noche'
  order by q.hecho_en desc
  limit 1;

  -- ---------- Anulaciones ----------
  select jsonb_build_object(
           'consumos',          (select count(*) from public.caja_consumos k where k.noche_id = v_noche_id and k.anulado)::int,
           'consumos_centavos', (select coalesce(sum(k.monto_centavos), 0) from public.caja_consumos k where k.noche_id = v_noche_id and k.anulado)::bigint,
           'cobros',            (select count(*) from public.caja_pagos p where p.noche_id = v_noche_id and p.anulado)::int,
           'cobros_centavos',   (select coalesce(sum(p.monto_centavos), 0) from public.caja_pagos p where p.noche_id = v_noche_id and p.anulado)::bigint,
           'mesas_reabiertas',  (select count(*) from public.caja_eventos e where e.noche_id = v_noche_id and e.tipo = 'reabrir_mesa')::int)
    into v_anul;

  -- ---------- Mesas y grupos ----------
  with s as (
    select s.mesa_id, s.estado from public.mesa_sesiones s
    where s.noche_id = v_noche_id and s.club_id = p_club_id
  )
  select jsonb_build_object(
           'mesas_antro',       (select count(*) from public.club_tables t where t.club_id = p_club_id)::int,
           'mesas_usadas',      (select count(distinct s.mesa_id) from s)::int,
           'grupos',            (select count(*) from s)::int,
           'grupos_abiertos',   (select count(*) from s where s.estado = 'abierta')::int,
           'grupos_cerrados',   (select count(*) from s where s.estado = 'cerrada')::int,
           'grupos_cuadrados',  (select count(*) from s where s.estado = 'cuadrada')::int,
           'mesas_varios_grupos', (select count(*) from (select s.mesa_id from s group by s.mesa_id having count(*) > 1) m)::int)
    into v_mesas;

  -- ---------- Comisiones y pagos a RPs de esa noche (sin anulados) ----------
  select jsonb_build_object(
           'comisiones',          (select count(*) from public.commissions c join public.reservations r on r.id = c.reservation_id
                                   where c.tipo = 'rp' and c.status <> 'anulada' and r.club_id = p_club_id and r.fecha = p_fecha)::int,
           'comisiones_en_cero',  (select count(*) from public.commissions c join public.reservations r on r.id = c.reservation_id
                                   where c.tipo = 'rp' and c.status <> 'anulada' and r.club_id = p_club_id and r.fecha = p_fecha
                                     and round(c.monto * 100) = 0)::int,
           'comision_centavos',   (select coalesce(sum(round(c.monto * 100)), 0) from public.commissions c join public.reservations r on r.id = c.reservation_id
                                   where c.tipo = 'rp' and c.status <> 'anulada' and r.club_id = p_club_id and r.fecha = p_fecha)::bigint,
           'pagos_dia',           (select count(*) from public.rp_pagos_dia d
                                   where d.status <> 'anulada' and d.club_id = p_club_id and d.fecha = p_fecha)::int,
           'pago_dia_centavos',   (select coalesce(sum(round(d.monto * 100)), 0) from public.rp_pagos_dia d
                                   where d.status <> 'anulada' and d.club_id = p_club_id and d.fecha = p_fecha)::bigint,
           'cuentas_rp_sin_cuadrar', (select count(*) from public.mesa_cuentas mc join public.mesa_sesiones s on s.id = mc.sesion_id
                                   where s.noche_id = v_noche_id and mc.rp_id is not null and mc.reservation_id is not null
                                     and mc.liquidada_en is null)::int)
    into v_com;
  v_com := v_com || jsonb_build_object('total_centavos',
             (v_com ->> 'comision_centavos')::bigint + (v_com ->> 'pago_dia_centavos')::bigint);

  -- ---------- Rendimiento por RP (la función de /grupo, para una noche) ----------
  select coalesce(jsonb_agg(jsonb_build_object(
           'rp_id', x.rp_id, 'rp_nombre', x.rp_nombre, 'rp_activo', x.rp_activo,
           'reservas', x.reservas, 'entraron', x.entraron, 'consumieron', x.consumieron,
           'consumo_centavos', x.consumo_centavos, 'ticket_centavos', x.ticket_centavos,
           'comisiones_centavos', x.comisiones_centavos)
         order by x.consumo_centavos desc, x.rp_nombre), '[]'::jsonb)
    into v_rps
  from public.grupo_rendimiento_rp(p_club_id, p_fecha, p_fecha) x
  where x.reservas > 0 or x.comisiones_centavos > 0;

  return jsonb_build_object(
    'version', 1,
    'club', jsonb_build_object('id', v_club.id, 'nombre', v_club.nombre, 'zona_horaria', v_club.zona_horaria),
    'fecha', p_fecha,
    'noche_en_curso', v_hoy,
    'momento', v_momento,
    'termino', v_termino,
    'noche', jsonb_build_object(
      'estado', coalesce(v_noche.estado, 'sin_caja'),
      'abierta_en', v_noche.abierta_en,
      'abierta_por_nombre', v_nombre_abrio,
      'cerrada_en', v_noche.cerrada_en,
      'cerrada_por_nombre', v_nombre_cerro),
    'reservas', v_reservas,
    'por_origen', v_origen,
    'consumo', v_consumo,
    'walk_ins', v_walk,
    'cobros', v_cobros,
    'cuadre', v_cuadre,
    'anulaciones', v_anul,
    'mesas', v_mesas,
    'comisiones', v_com,
    'rps', v_rps,
    'generado_en', now());
end;
$$;

revoke all on function public.reporte_cierre_noche(uuid, date) from public, anon;
grant execute on function public.reporte_cierre_noche(uuid, date) to authenticated, service_role;

-- ===== Q20 · sql/post-junta-2/31-exportes.sql (sha256 b96c2dd020ee) =====
-- ============================================================================
-- AntroApp — Exportables CSV de reservas, consumo y comisiones (B4, carril
-- b-reportes)
-- Fecha: 2026-11-24 (rama b-reportes, desde post-junta-2)
-- Estado: APLICADO Y PROBADO SOLO EN DEV. En producción NO (va en el pase 2).
-- Requiere: pase 1 (caja por mesa, nómina y /grupo, grupos de antros con
--           club_es_dueno_grupo, club_fecha_operacion y zona_horaria).
--           No usa columnas de la fase 2 (producto_id, cantidad, propinas) ni
--           regla_id (07-config-rp): se puede aplicar antes o después de ellos.
-- Rollback: sql/post-junta-2/31-exportes-rollback.sql (solo quita funciones;
--           no guarda datos).
--
-- Funciones de LECTURA renglón por renglón para descargar en CSV, por noche o
-- por rango (máximo 93 días, el mismo límite que /grupo):
--   reporte_exportes_info(club)                   nivel de acceso y datos del antro
--   reporte_reservas(club, desde, hasta, cursor)  una fila por reserva
--   reporte_consumos(club, desde, hasta, cursor)  una fila por renglón de caja
--                                                 (también los anulados, marcados)
--   reporte_comisiones(club, desde, hasta, cursor) una fila por comisión de RP
--                                                 o pago por día (también anulados)
--
-- Paginación: la API corta en 1000 filas. Cada función devuelve como mucho
-- p_limite (≤ 1000) filas ordenadas por la columna `orden` (texto que empieza
-- con la noche, luego la hora UTC y el id: único y estable). Para la página
-- siguiente se pasa p_despues = el `orden` de la última fila. Se termina
-- cuando llegan menos filas que el límite. Es por llave (no por OFFSET):
-- nada se repite ni se pierde aunque entren renglones nuevos a media descarga.
--
-- Definiciones (las mismas que reporte_cierre_noche y grupo_resumen, para que
-- las sumas cuadren al centavo):
--   * Noche = reservations.fecha (reservas y comisiones de reserva),
--     caja_noches.fecha_operacion (consumos) y rp_pagos_dia.fecha (pago por
--     día). Las horas salen en la zona horaria DEL ANTRO ("AAAA-MM-DD HH:MM").
--   * Estado de la reserva (los mismos conteos que reporte_cierre_noche, en
--     este orden): consumio (su cuenta tiene algún consumo no anulado) ·
--     llego_sin_consumo · no_llego (la noche ya terminó: fecha anterior a la
--     noche en curso del antro o la caja se cerró; incluye a quien se quedó
--     en la puerta) · en_puerta (solo con la noche abierta) · por_llegar.
--     no_llego = cierre.no_llegaron, en_puerta = cierre.en_puerta y
--     en_puerta + por_llegar = cierre.por_llegar.
--   * Suma de consumos no anulados del rango = grupo_resumen.consumo_centavos
--     = suma de reporte_cierre_noche.consumo.total_centavos por noche.
--   * Suma de comisiones y pagos no anulados = grupo_resumen.comisiones_centavos.
--
-- Acceso (en la base; con coalesce, sin NULL que se cuele):
--   'completo'  dueño del antro o su gerente ACTIVO: teléfono completo.
--   'admin'     admin de la plataforma: teléfono enmascarado (***1234).
--   'grupo'     dueño de grupo que no es dueño de ese antro: sin teléfono.
--   Staff, RP, cliente, cuenta sin perfil, dado de baja, contraseña temporal,
--   dueño o gerente de otro antro: rechazados (P0001). Anónimo: sin EXECUTE.
-- El teléfono se enmascara AQUÍ: el completo nunca sale de la base para
-- quien no le toca. No salen QR, ids de cliente ni correos.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Nivel de acceso a los exportes de un antro (uso interno). NULL = sin acceso.
-- ---------------------------------------------------------------------------
create or replace function public.reporte_nivel_exportes(p_club_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rol text := public.current_role_name();
begin
  if auth.uid() is null or p_club_id is null or v_rol is null then
    return null;
  end if;
  if coalesce(public.club_es_dueno(p_club_id), false) then
    return 'completo';
  end if;
  if coalesce(v_rol = 'gerente'
              and p_club_id = public.current_club_id()
              and exists (select 1 from public.profiles p where p.id = auth.uid() and p.activo), false) then
    return 'completo';
  end if;
  if coalesce(v_rol = 'admin', false) then
    return 'admin';
  end if;
  if coalesce(public.club_es_dueno_grupo(p_club_id), false) then
    return 'grupo';
  end if;
  return null;
end;
$$;

revoke all on function public.reporte_nivel_exportes(uuid) from public, anon, authenticated;
grant execute on function public.reporte_nivel_exportes(uuid) to service_role;

-- ---------------------------------------------------------------------------
-- Autoriza y valida (uso interno): sesión, acceso, antro, rango y cursor.
-- Devuelve el nivel o lanza P0001 con un mensaje para la pantalla.
-- ---------------------------------------------------------------------------
create or replace function public.reporte_exportes_autorizar(
  p_club_id uuid, p_desde date, p_hasta date, p_despues text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_nivel text;
  v_hoy   date;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para descargar reportes.' using errcode = 'P0001';
  end if;
  if p_club_id is null then
    raise exception 'Elige el antro.' using errcode = 'P0001';
  end if;
  v_nivel := public.reporte_nivel_exportes(p_club_id);
  if v_nivel is null then
    raise exception 'No tienes acceso a los reportes de este antro.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.clubs c where c.id = p_club_id) then
    raise exception 'No encontramos ese antro.' using errcode = 'P0001';
  end if;
  if p_desde is null or p_hasta is null then
    raise exception 'Elige la fecha de inicio y la de fin.' using errcode = 'P0001';
  end if;
  if p_hasta < p_desde then
    raise exception 'La fecha de inicio no puede ser después de la fecha de fin.' using errcode = 'P0001';
  end if;
  if p_hasta - p_desde > 93 then
    raise exception 'El rango máximo es de 93 días.' using errcode = 'P0001';
  end if;
  -- Sin zona (no debería pasar) se toma la noche de México: el tope no queda en NULL.
  v_hoy := coalesce(public.club_fecha_operacion(p_club_id), ((now() at time zone 'America/Mexico_City') - interval '8 hours')::date);
  if p_desde < date '2020-01-01' or p_hasta > v_hoy + 92 then
    raise exception 'Elige noches entre 2020 y los próximos 3 meses.' using errcode = 'P0001';
  end if;
  if p_despues is not null and p_despues !~ '^\d{4}-\d{2}-\d{2}\|' then
    raise exception 'Página inválida: vuelve a empezar la descarga.' using errcode = 'P0001';
  end if;
  -- "2026-13-45|..." pasa el patrón pero no es fecha: aviso claro, no error 22008.
  if p_despues is not null then
    begin
      perform split_part(p_despues, '|', 1)::date;
    exception when others then
      raise exception 'Página inválida: vuelve a empezar la descarga.' using errcode = 'P0001';
    end;
  end if;
  return v_nivel;
end;
$$;

revoke all on function public.reporte_exportes_autorizar(uuid, date, date, text) from public, anon, authenticated;
grant execute on function public.reporte_exportes_autorizar(uuid, date, date, text) to service_role;

-- ---------------------------------------------------------------------------
-- Teléfono según el nivel (uso interno).
-- ---------------------------------------------------------------------------
create or replace function public.reporte_telefono(p_telefono text, p_nivel text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_nivel = 'completo' then nullif(btrim(p_telefono), '')
    when p_nivel = 'admin' and length(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g')) >= 4
      then '***' || right(regexp_replace(p_telefono, '\D', '', 'g'), 4)
    else null
  end;
$$;

revoke all on function public.reporte_telefono(text, text) from public, anon, authenticated;
grant execute on function public.reporte_telefono(text, text) to service_role;

-- ---------------------------------------------------------------------------
-- Info para la pantalla: nivel, qué teléfono verá y datos del antro.
-- ---------------------------------------------------------------------------
create or replace function public.reporte_exportes_info(p_club_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_nivel text;
  v_club  record;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para descargar reportes.' using errcode = 'P0001';
  end if;
  v_nivel := public.reporte_nivel_exportes(p_club_id);
  if v_nivel is null then
    raise exception 'No tienes acceso a los reportes de este antro.' using errcode = 'P0001';
  end if;
  select c.id, c.nombre, c.zona_horaria into v_club from public.clubs c where c.id = p_club_id;
  if v_club.id is null then
    raise exception 'No encontramos ese antro.' using errcode = 'P0001';
  end if;
  return jsonb_build_object(
    'nivel', v_nivel,
    'telefono', case v_nivel when 'completo' then 'completo' when 'admin' then 'enmascarado' else 'sin_telefono' end,
    'club', jsonb_build_object('id', v_club.id, 'nombre', v_club.nombre, 'zona_horaria', v_club.zona_horaria),
    'noche_en_curso', public.club_fecha_operacion(p_club_id),
    'max_dias', 93,
    'limite_pagina', 1000);
end;
$$;

revoke all on function public.reporte_exportes_info(uuid) from public, anon;
grant execute on function public.reporte_exportes_info(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Reservas: una fila por reserva del rango.
-- ---------------------------------------------------------------------------
create or replace function public.reporte_reservas(
  p_club_id uuid, p_desde date, p_hasta date, p_despues text default null, p_limite integer default 1000)
returns table(
  orden text,
  folio text,
  noche date,
  creada_local text,
  cliente_nombre text,
  telefono text,
  personas integer,
  origen text,
  rp_nombre text,
  estado text,
  entrada_local text,
  llegada_tarde boolean,
  mesa text,
  consumo_centavos bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_nivel  text := public.reporte_exportes_autorizar(p_club_id, p_desde, p_hasta, p_despues);
  v_zona   text;
  v_hoy    date;
  v_lim    integer := least(greatest(coalesce(p_limite, 1000), 1), 1000);
  v_desde  date := greatest(p_desde, coalesce(split_part(p_despues, '|', 1)::date, p_desde));
begin
  select c.zona_horaria into v_zona from public.clubs c where c.id = p_club_id;
  v_hoy := public.club_fecha_operacion(p_club_id);

  return query
  with r as (
    select x.*,
           to_char(x.fecha, 'YYYY-MM-DD') || '|' ||
           to_char(coalesce(x.created_at, 'epoch'::timestamptz) at time zone 'UTC', 'YYYYMMDDHH24MISSUS') || '|' || x.id::text as k
    from public.reservations x
    where x.club_id = p_club_id and x.fecha between v_desde and p_hasta
  )
  select r.k,
         left(r.id::text, 8),
         r.fecha,
         to_char(r.created_at at time zone v_zona, 'YYYY-MM-DD HH24:MI'),
         r.cliente_nombre,
         public.reporte_telefono(r.cliente_telefono, v_nivel),
         r.personas,
         r.source,
         rp.nombre,
         case
           when coalesce(con.n, 0) > 0 then 'consumio'
           when coalesce(coalesce(r.puerta_estado, case when r.status = 'usada' then 'entro' end) = 'entro', false) then 'llego_sin_consumo'
           -- Noche terminada antes que "en puerta": quien se quedó en la
           -- puerta de una noche que ya acabó no llegó (igual que el cierre).
           when r.fecha < v_hoy or coalesce(n.estado = 'cerrada', false) then 'no_llego'
           when coalesce(r.puerta_estado = 'en_puerta', false) then 'en_puerta'
           else 'por_llegar'
         end,
         to_char(r.entrada_en at time zone v_zona, 'YYYY-MM-DD HH24:MI'),
         coalesce(r.llegada_tarde, false),
         t.numero,
         coalesce(con.cent, 0)::bigint
  from r
  left join public.profiles rp on rp.id = r.rp_id
  left join public.mesa_cuentas mc on mc.reservation_id = r.id
  left join public.mesa_sesiones s on s.id = mc.sesion_id
  left join public.club_tables t on t.id = s.mesa_id
  left join lateral (
    select count(*)::int as n, sum(k.monto_centavos)::bigint as cent
    from public.caja_consumos k
    where k.cuenta_id = mc.id and not k.anulado
  ) con on true
  left join public.caja_noches n on n.club_id = p_club_id and n.fecha_operacion = r.fecha
  where p_despues is null or r.k > p_despues
  order by r.k
  limit v_lim;
end;
$$;

revoke all on function public.reporte_reservas(uuid, date, date, text, integer) from public, anon;
grant execute on function public.reporte_reservas(uuid, date, date, text, integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Consumo en caja: una fila por renglón (anulados incluidos y marcados).
-- ---------------------------------------------------------------------------
create or replace function public.reporte_consumos(
  p_club_id uuid, p_desde date, p_hasta date, p_despues text default null, p_limite integer default 1000)
returns table(
  orden text,
  noche date,
  hora_local text,
  mesa text,
  grupo integer,
  cuenta text,
  origen_cuenta text,
  folio_reserva text,
  rp_nombre text,
  concepto text,
  monto_centavos bigint,
  anulado boolean,
  motivo_anulacion text,
  anulado_local text,
  registrado_por text,
  anulado_por text)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_nivel  text := public.reporte_exportes_autorizar(p_club_id, p_desde, p_hasta, p_despues);
  v_zona   text;
  v_lim    integer := least(greatest(coalesce(p_limite, 1000), 1), 1000);
  v_desde  date := greatest(p_desde, coalesce(split_part(p_despues, '|', 1)::date, p_desde));
begin
  select c.zona_horaria into v_zona from public.clubs c where c.id = p_club_id;

  return query
  with noches as (
    select n.id, n.fecha_operacion
    from public.caja_noches n
    where n.club_id = p_club_id and n.fecha_operacion between v_desde and p_hasta
  ),
  ses as (
    select s.id, s.mesa_id,
           row_number() over (partition by s.noche_id, s.mesa_id order by s.abierta_en, s.id)::int as num
    from public.mesa_sesiones s
    where s.noche_id in (select id from noches) and s.club_id = p_club_id
  ),
  k as (
    select x.*, nn.fecha_operacion,
           to_char(nn.fecha_operacion, 'YYYY-MM-DD') || '|' ||
           to_char(x.registrado_en at time zone 'UTC', 'YYYYMMDDHH24MISSUS') || '|' || x.id::text as llave
    from public.caja_consumos x
    join noches nn on nn.id = x.noche_id
    where x.club_id = p_club_id
  )
  select k.llave,
         k.fecha_operacion,
         to_char(k.registrado_en at time zone v_zona, 'YYYY-MM-DD HH24:MI'),
         t.numero,
         ses.num,
         mc.cliente_nombre,
         mc.origen,
         left(k.reservation_id::text, 8),
         rp.nombre,
         k.concepto,
         k.monto_centavos,
         k.anulado,
         k.motivo_anulacion,
         to_char(k.anulado_en at time zone v_zona, 'YYYY-MM-DD HH24:MI'),
         reg.nombre,
         anu.nombre
  from k
  left join ses on ses.id = k.sesion_id
  left join public.club_tables t on t.id = k.mesa_id
  left join public.mesa_cuentas mc on mc.id = k.cuenta_id
  left join public.profiles rp on rp.id = coalesce(k.rp_id, mc.rp_id)
  left join public.profiles reg on reg.id = k.registrado_por
  left join public.profiles anu on anu.id = k.anulado_por
  where p_despues is null or k.llave > p_despues
  order by k.llave
  limit v_lim;
end;
$$;

revoke all on function public.reporte_consumos(uuid, date, date, text, integer) from public, anon;
grant execute on function public.reporte_consumos(uuid, date, date, text, integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Comisiones de RP (por reserva) y pagos por día de asistencia, con su estado.
-- Las anuladas se incluyen y se marcan; no cuentan en las sumas.
-- El bono de plataforma (tipo 'plataforma') no entra.
-- ---------------------------------------------------------------------------
create or replace function public.reporte_comisiones(
  p_club_id uuid, p_desde date, p_hasta date, p_despues text default null, p_limite integer default 1000)
returns table(
  orden text,
  noche date,
  tipo text,
  rp_nombre text,
  rp_activo boolean,
  folio_reserva text,
  cliente_nombre text,
  consumo_base_centavos bigint,
  posicion_dia integer,
  monto_centavos bigint,
  estado text,
  creada_local text,
  pagada_local text,
  motivo_anulacion text)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_nivel  text := public.reporte_exportes_autorizar(p_club_id, p_desde, p_hasta, p_despues);
  v_zona   text;
  v_lim    integer := least(greatest(coalesce(p_limite, 1000), 1), 1000);
  v_desde  date := greatest(p_desde, coalesce(split_part(p_despues, '|', 1)::date, p_desde));
begin
  select c.zona_horaria into v_zona from public.clubs c where c.id = p_club_id;

  return query
  with x as (
    select 'reserva'::text as tipo, r.fecha, c.created_at, c.id, c.rp_id, r.id as rid, r.cliente_nombre,
           round(c.monto * 100)::bigint as cent, c.status, c.pagada_en, c.motivo_anulacion, null::integer as posicion
    from public.commissions c
    join public.reservations r on r.id = c.reservation_id
    where c.tipo = 'rp' and r.club_id = p_club_id and r.fecha between v_desde and p_hasta
    union all
    select 'dia'::text, d.fecha, d.created_at, d.id, d.rp_id, null::uuid, null::text,
           round(d.monto * 100)::bigint, d.status, d.pagada_en, d.motivo_anulacion, d.posicion
    from public.rp_pagos_dia d
    where d.club_id = p_club_id and d.fecha between v_desde and p_hasta
  ),
  y as (
    select x.*,
           to_char(x.fecha, 'YYYY-MM-DD') || '|' || x.tipo || '|' ||
           to_char(x.created_at at time zone 'UTC', 'YYYYMMDDHH24MISSUS') || '|' || x.id::text as llave
    from x
  )
  select y.llave,
         y.fecha,
         y.tipo,
         rp.nombre,
         rp.activo,
         left(y.rid::text, 8),
         y.cliente_nombre,
         case when y.rid is not null then (
           select coalesce(sum(k.monto_centavos), 0)::bigint
           from public.mesa_cuentas mc
           join public.caja_consumos k on k.cuenta_id = mc.id and not k.anulado
           where mc.reservation_id = y.rid) end,
         y.posicion,
         y.cent,
         y.status,
         to_char(y.created_at at time zone v_zona, 'YYYY-MM-DD HH24:MI'),
         to_char(y.pagada_en at time zone v_zona, 'YYYY-MM-DD HH24:MI'),
         y.motivo_anulacion
  from y
  left join public.profiles rp on rp.id = y.rp_id
  where p_despues is null or y.llave > p_despues
  order by y.llave
  limit v_lim;
end;
$$;

revoke all on function public.reporte_comisiones(uuid, date, date, text, integer) from public, anon;
grant execute on function public.reporte_comisiones(uuid, date, date, text, integer) to authenticated, service_role;

-- ===== Q21 · sql/post-junta-2/32-salud.sql (sha256 ba722e57e178) =====
-- ============================================================================
-- AntroApp — B8: panel de salud para el admin (/admin/salud)
-- Fecha: 2026-11-25 (rama b-reportes, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Requiere: pase 1 (app_errores, login_intentos, caja_noches,
--           club_fecha_operacion, current_role_name) y pase 2
--           (registro_intentos de post-junta/04, alertas_enviadas de
--           post-junta/11, reglas_comision y commissions.regla_id de
--           post-junta/07). reserva_intentos (post-junta-2/72) es opcional:
--           si no existe, ese bloque sale como null.
-- Rollback: sql/post-junta-2/32-salud-rollback.sql
--
-- Dos funciones de solo lectura, SOLO para el admin (activo y sin
-- contraseña temporal: lo revisa current_role_name):
--   admin_salud()        → jsonb con conteos: login (1 h / 24 h, fallidos,
--                          bloqueos activos con los mismos umbrales que
--                          lib/domain/login.ts y lib/domain/captcha.ts),
--                          registros por IP (con modo degradado), reservas
--                          sin cuenta, alertas enviadas y errores de la app
--                          agrupados.
--   admin_salud_reglas() → un renglón por antro: modo de pago, regla vigente
--                          y programada, RPs con regla propia, comisiones de
--                          la semana y códigos de alerta fijos.
-- Nunca devuelven hashes (email_hash, ip_hash, telefono_hash: sin sal se
-- revierten probando correos o teléfonos conocidos), usuario_id, navegador
-- ni digest. Solo conteos y textos que ya ve el admin.
-- ============================================================================

-- login_intentos y registro_intentos solo tienen índices por hash: contar la
-- última hora o las últimas 24 h recorrería la tabla completa.
create index if not exists login_intentos_creado on public.login_intentos (creado_en desc);
create index if not exists registro_intentos_creado on public.registro_intentos (creado_en desc);

-- ---------------------------------------------------------------------------
-- admin_salud()
-- ---------------------------------------------------------------------------
create or replace function public.admin_salud()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  -- Mismos valores que lib/domain/login.ts y lib/domain/captcha.ts (la
  -- prueba scripts/dev/probar-salud.mjs los compara: si cambian en un lado
  -- y no en el otro, la prueba falla a propósito).
  c_ventana_min        constant int := 15;
  c_max_correo_ip      constant int := 5;
  c_max_correo         constant int := 30;
  c_max_ip             constant int := 20;
  c_deg_max_correo_ip  constant int := 3;
  c_deg_max_ip         constant int := 8;
  c_registros_hora     constant int := 5;
  c_deg_registros_hora constant int := 2;
  c_reservas_ip_hora   constant int := 20;
  c_reservas_telefono  constant int := 3;

  v_ahora timestamptz := now();
  v_login jsonb;
  v_bloqueos jsonb;
  v_registro jsonb;
  v_reservas jsonb;
  v_alertas jsonb;
  v_errores jsonb;
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin ve la salud de la plataforma.' using errcode = 'P0001';
  end if;

  -- Login: totales y fallidos de la última hora y de 24 h.
  select jsonb_build_object(
    'hora', jsonb_build_object(
      'total', count(*) filter (where l.creado_en >= v_ahora - interval '1 hour'),
      'fallidos', count(*) filter (where l.creado_en >= v_ahora - interval '1 hour' and not l.exito),
      'correos', count(distinct l.email_hash) filter (where l.creado_en >= v_ahora - interval '1 hour'),
      'ips', count(distinct l.ip_hash) filter (where l.creado_en >= v_ahora - interval '1 hour')),
    'dia', jsonb_build_object(
      'total', count(*),
      'fallidos', count(*) filter (where not l.exito),
      'correos', count(distinct l.email_hash),
      'ips', count(distinct l.ip_hash)))
  into v_login
  from public.login_intentos l
  where l.creado_en >= v_ahora - interval '24 hours';

  -- Bloqueos activos (lo que /api/auth/login respondería con 429 ahora):
  --   par correo+IP: fallos de ese correo desde esa IP desde su último éxito;
  --   correo: fallos desde el último éxito, de cualquier IP;
  --   IP: todos los fallos de la ventana.
  -- Todo dentro de la ventana de 15 min. login_intentos no guarda si el
  -- intento fue en modo degradado: se cuentan aparte los que ya estarían
  -- bloqueados con los límites del modo degradado.
  with v as (
    select l.email_hash, l.ip_hash, l.exito, l.creado_en
    from public.login_intentos l
    where l.creado_en >= v_ahora - make_interval(mins => c_ventana_min)
  ),
  par as (
    select x.email_hash, x.ip_hash,
           count(*) filter (where not x.exito and x.creado_en > coalesce(x.ultimo_exito, '-infinity'::timestamptz)) as fallos
    from (select v.*, max(v.creado_en) filter (where v.exito) over (partition by v.email_hash, v.ip_hash) as ultimo_exito from v) x
    group by x.email_hash, x.ip_hash
  ),
  correo as (
    select x.email_hash,
           count(*) filter (where not x.exito and x.creado_en > coalesce(x.ultimo_exito, '-infinity'::timestamptz)) as fallos
    from (select v.*, max(v.creado_en) filter (where v.exito) over (partition by v.email_hash) as ultimo_exito from v) x
    group by x.email_hash
  ),
  ip as (
    select v.ip_hash, count(*) filter (where not v.exito) as fallos from v group by v.ip_hash
  )
  select jsonb_build_object(
    'pares_correo_ip', (select count(*) from par where par.fallos >= c_max_correo_ip),
    'correos', (select count(*) from correo where correo.fallos >= c_max_correo),
    'ips', (select count(*) from ip where ip.fallos >= c_max_ip),
    'pares_correo_ip_degradado', (select count(*) from par where par.fallos >= c_deg_max_correo_ip),
    'ips_degradado', (select count(*) from ip where ip.fallos >= c_deg_max_ip))
  into v_bloqueos;

  -- Registros (post-junta/04): por IP, con modo degradado (sin CAPTCHA
  -- verificado). "Al límite" = la siguiente petición de esa IP sería
  -- rechazada (el conteo ya llegó al máximo de su modo).
  with r as (
    select g.ip_hash, g.tipo, g.degradado, g.creado_en
    from public.registro_intentos g
    where g.creado_en >= v_ahora - interval '24 hours'
  ),
  por_ip_hora as (
    select r.ip_hash, count(*) as n, bool_or(r.degradado) as alguno_degradado
    from r where r.creado_en >= v_ahora - interval '1 hour' group by r.ip_hash
  ),
  por_ip_dia as (
    select r.ip_hash, count(*) as n, count(*) filter (where r.degradado) as degradados
    from r group by r.ip_hash
  )
  select jsonb_build_object(
    'hora', jsonb_build_object(
      'total', (select count(*) from r where r.creado_en >= v_ahora - interval '1 hour'),
      'degradados', (select count(*) from r where r.creado_en >= v_ahora - interval '1 hour' and r.degradado)),
    'dia', jsonb_build_object(
      'total', (select count(*) from r),
      'degradados', (select count(*) from r where r.degradado),
      'ips', (select count(*) from por_ip_dia),
      'ips_con_degradado', (select count(*) from por_ip_dia where por_ip_dia.degradados > 0),
      'por_tipo', coalesce((select jsonb_object_agg(t.tipo, t.n) from (select r.tipo, count(*) as n from r group by r.tipo) t), '{}'::jsonb)),
    'ips_al_limite_hora', (select count(*) from por_ip_hora
                            where por_ip_hora.n >= c_registros_hora
                               or (por_ip_hora.alguno_degradado and por_ip_hora.n >= c_deg_registros_hora)),
    -- Las 10 IPs con más registros en 24 h, sin la IP: solo cuántos y
    -- cuántos de ellos en modo degradado.
    'top_ips_dia', coalesce((select jsonb_agg(jsonb_build_object('registros', t.n, 'degradados', t.degradados) order by t.n desc, t.degradados desc)
                             from (select por_ip_dia.n, por_ip_dia.degradados from por_ip_dia order by por_ip_dia.n desc, por_ip_dia.degradados desc limit 10) t), '[]'::jsonb))
  into v_registro;

  -- Reservas sin cuenta (post-junta-2/72): solo si la tabla existe.
  if to_regclass('public.reserva_intentos') is not null then
    execute $q$
      with r as (
        select x.ip_hash, x.club_id, x.telefono_hash, x.fecha, x.creado_en
        from public.reserva_intentos x
        where x.creado_en >= $1 - interval '24 hours'
      )
      select jsonb_build_object(
        'hora', (select count(*) from r where r.creado_en >= $1 - interval '1 hour'),
        'dia', (select count(*) from r),
        'ips_al_limite_hora', (select count(*) from (select r.ip_hash from r where r.creado_en >= $1 - interval '1 hour'
                                                     group by r.ip_hash having count(*) >= $2) t),
        'telefonos_al_limite', (select count(*) from (select 1 from r group by r.club_id, r.telefono_hash, r.fecha
                                                      having count(*) >= $3) t))
    $q$ into v_reservas using v_ahora, c_reservas_ip_hora, c_reservas_telefono;
  end if;

  -- Alertas por correo enviadas (post-junta/11): la última por tipo.
  select coalesce(jsonb_agg(jsonb_build_object('tipo', t.tipo, 'ultima', t.ultima, 'veces_7d', t.veces) order by t.ultima desc), '[]'::jsonb)
  into v_alertas
  from (
    select a.tipo, max(a.enviado_en) as ultima,
           count(*) filter (where a.enviado_en >= v_ahora - interval '7 days') as veces
    from public.alertas_enviadas a
    group by a.tipo
  ) t;

  -- Errores de la app (7 días), agrupados por mensaje y ruta. El mensaje ya
  -- llega sin teléfonos, correos ni códigos (C8); no salen usuario_id,
  -- navegador, digest ni ip_hash.
  with e as (
    select x.ruta, x.mensaje, x.creado_en
    from public.app_errores x
    where x.creado_en >= v_ahora - interval '7 days'
  ),
  g as (
    select e.mensaje, e.ruta, count(*) as veces,
           count(*) filter (where e.creado_en >= v_ahora - interval '24 hours') as veces_24h,
           max(e.creado_en) as ultimo
    from e group by e.mensaje, e.ruta
  )
  select jsonb_build_object(
    'dia', (select count(*) from e where e.creado_en >= v_ahora - interval '24 hours'),
    'semana', (select count(*) from e),
    'grupos_total', (select count(*) from g),
    'grupos', coalesce((select jsonb_agg(jsonb_build_object('mensaje', left(t.mensaje, 300), 'ruta', left(t.ruta, 200),
                                                         'veces', t.veces, 'veces_24h', t.veces_24h, 'ultimo', t.ultimo)
                                         order by t.veces_24h desc, t.veces desc, t.ultimo desc)
                        from (select * from g order by g.veces_24h desc, g.veces desc, g.ultimo desc limit 40) t), '[]'::jsonb))
  into v_errores;

  return jsonb_build_object(
    'generado_en', v_ahora,
    'umbrales', jsonb_build_object(
      'ventana_minutos', c_ventana_min,
      'max_fallos_correo_ip', c_max_correo_ip,
      'max_fallos_correo', c_max_correo,
      'max_fallos_ip', c_max_ip,
      'degradado_max_fallos_correo_ip', c_deg_max_correo_ip,
      'degradado_max_fallos_ip', c_deg_max_ip,
      'registros_por_ip_hora', c_registros_hora,
      'degradado_registros_por_ip_hora', c_deg_registros_hora,
      'reservas_por_ip_hora', c_reservas_ip_hora,
      'reservas_por_telefono_noche', c_reservas_telefono),
    'login', v_login,
    'bloqueos', v_bloqueos,
    'registro', v_registro,
    'reservas_sin_cuenta', v_reservas,
    'alertas', v_alertas,
    'errores', v_errores);
end;
$$;
revoke all on function public.admin_salud() from public, anon;
grant execute on function public.admin_salud() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- admin_salud_reglas()
-- Códigos de alerta (fijos; la pantalla los traduce):
--   legacy                 modo 'reserva' sin regla nueva: sigue con
--                          clubs.comision_* (las columnas de antes).
--   sin_regla              además, esas columnas dan $0 (o están vacías) y
--                          hay RPs activos sin regla propia (o ningún RP):
--                          esos RPs no ganan comisión.
--   dia_sin_tarifas        modo 'dia' sin club_dia_tarifas.
--   regla_id_inconsistente comisiones de las últimas 4 semanas que no
--                          guardaron la regla vigente esa noche (y el RP no
--                          tiene regla propia), o que apuntan a una regla que
--                          no era la de ese antro esa noche.
--   noche_sin_cerrar       caja_noches 'abierta' de una noche que ya pasó.
--   pendientes_viejas      comisiones o pagos por día en 'pendiente' de
--                          hace más de 4 semanas.
-- ---------------------------------------------------------------------------
create or replace function public.admin_salud_reglas()
returns table (
  club_id uuid,
  nombre text,
  publicado boolean,
  modo_pago text,
  hoy date,
  semana_desde date,
  regla jsonb,
  programada jsonb,
  rps_activos int,
  rps_con_regla_propia int,
  rps_con_tarifa_dia_propia int,
  tarifas_dia int,
  comisiones_semana int,
  comisiones_semana_en_cero int,
  comision_semana_centavos bigint,
  pagos_dia_semana int,
  pagos_dia_semana_centavos bigint,
  comisiones_inconsistentes int,
  noches_sin_cerrar int,
  pendientes_viejas int,
  alertas text[]
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not coalesce(public.current_role_name() = 'admin', false) then
    raise exception 'Solo el admin ve la salud de la plataforma.' using errcode = 'P0001';
  end if;

  return query
  with b as (
    select c.id, c.nombre, c.pago_rp_modo, c.comision_monto,
           (c.estado_verificacion = 'verificado' and coalesce(c.suscripcion_activa, false)) as pub,
           public.club_fecha_operacion(c.id, now()) as dia
    from public.clubs c
  ),
  b2 as (
    select b.*, public.lunes_de(b.dia) as lunes, public.regla_comision_descripcion(b.id, b.dia) as desc_regla
    from b
  ),
  f as (
    select b2.id, b2.nombre, b2.pub, b2.pago_rp_modo, b2.comision_monto, b2.dia, b2.lunes, b2.desc_regla,
      (select jsonb_build_object('tipo', r.tipo, 'cuota', r.cuota, 'porcentaje_bp', r.porcentaje_bp,
                                 'monto_centavos', r.monto_centavos, 'vigente_desde', r.vigente_desde)
         from public.reglas_comision r
        where r.club_id = b2.id and r.vigente_desde > b2.dia
        order by r.vigente_desde desc limit 1) as prog,
      (select count(*)::int from public.profiles p
        where p.club_id = b2.id and p.role = 'rp' and p.activo is not false) as rps,
      -- Solo RPs activos de ESE antro (el mismo criterio que rps y
      -- rps_sin_propia): así "M con regla propia" es parte de "N activos".
      (select count(distinct o.rp_id)::int from public.rp_comision_overrides o
         join public.profiles p on p.id = o.rp_id
        where o.club_id = b2.id and p.club_id = b2.id and p.role = 'rp' and p.activo is not false) as rps_propia,
      (select count(*)::int from public.profiles p
        where p.club_id = b2.id and p.role = 'rp' and p.activo is not false
          and not exists (select 1 from public.rp_comision_overrides o where o.club_id = b2.id and o.rp_id = p.id)) as rps_sin_propia,
      (select count(distinct o.rp_id)::int from public.rp_dia_tarifa_overrides o
         join public.profiles p on p.id = o.rp_id
        where o.club_id = b2.id and p.club_id = b2.id and p.role = 'rp' and p.activo is not false) as rps_dia_propia,
      (select count(*)::int from public.club_dia_tarifas t where t.club_id = b2.id) as tarifas,
      cs.n as com_n, cs.cero as com_cero, cs.cent as com_cent,
      pd.n as dia_n, pd.cent as dia_cent,
      inc.n as inc_n,
      (select count(*)::int from public.caja_noches n
        where n.club_id = b2.id and n.estado = 'abierta' and n.fecha_operacion < b2.dia) as noches,
      pv.n + pv2.n as viejas
    from b2
    -- Comisiones de RP de la semana operativa (lunes a domingo, por la noche
    -- de la reserva), sin las anuladas.
    left join lateral (
      select count(*)::int as n, count(*) filter (where c.monto = 0)::int as cero,
             coalesce(sum(round(c.monto * 100)), 0)::bigint as cent
      from public.commissions c
      join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.status <> 'anulada'
        and r.club_id = b2.id and r.fecha between b2.lunes and b2.lunes + 6
    ) cs on true
    left join lateral (
      select count(*)::int as n, coalesce(sum(round(p.monto * 100)), 0)::bigint as cent
      from public.rp_pagos_dia p
      where p.club_id = b2.id and p.status <> 'anulada' and p.fecha between b2.lunes and b2.lunes + 6
    ) pd on true
    left join lateral (
      select count(*)::int as n
      from public.commissions c
      join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.status <> 'anulada'
        and r.club_id = b2.id and r.fecha >= b2.dia - 28
        and (
          (c.regla_id is null
            and not exists (select 1 from public.rp_comision_overrides o where o.club_id = b2.id and o.rp_id = c.rp_id)
            and exists (select 1 from public.reglas_comision g
                         where g.club_id = b2.id and g.vigente_desde <= r.fecha
                           and (g.vigente_hasta is null or g.vigente_hasta >= r.fecha)))
          or
          (c.regla_id is not null
            and not exists (select 1 from public.reglas_comision g
                             where g.id = c.regla_id and g.club_id = b2.id and g.vigente_desde <= r.fecha
                               and (g.vigente_hasta is null or g.vigente_hasta >= r.fecha)))
        )
    ) inc on true
    left join lateral (
      select count(*)::int as n
      from public.commissions c
      join public.reservations r on r.id = c.reservation_id
      where c.tipo = 'rp' and c.status = 'pendiente' and r.club_id = b2.id and r.fecha < b2.dia - 28
    ) pv on true
    left join lateral (
      select count(*)::int as n
      from public.rp_pagos_dia p
      where p.club_id = b2.id and p.status = 'pendiente' and p.fecha < b2.dia - 28
    ) pv2 on true
  )
  select f.id, f.nombre::text, f.pub, f.pago_rp_modo::text, f.dia, f.lunes, f.desc_regla, f.prog,
         f.rps, f.rps_propia, f.rps_dia_propia, f.tarifas,
         f.com_n, f.com_cero, f.com_cent, f.dia_n, f.dia_cent,
         f.inc_n, f.noches, f.viejas,
         array_remove(array[
           case when f.pago_rp_modo = 'reserva' and f.desc_regla ->> 'origen' = 'anterior' then 'legacy' end,
           case when f.pago_rp_modo = 'reserva' and f.desc_regla ->> 'origen' = 'anterior'
                     and coalesce(f.comision_monto, 0) = 0
                     and (f.rps_sin_propia > 0 or f.rps = 0) then 'sin_regla' end,
           case when f.pago_rp_modo = 'dia' and f.tarifas = 0 then 'dia_sin_tarifas' end,
           case when f.inc_n > 0 then 'regla_id_inconsistente' end,
           case when f.noches > 0 then 'noche_sin_cerrar' end,
           case when f.viejas > 0 then 'pendientes_viejas' end
         ]::text[], null)
  from f
  order by f.pub desc, f.nombre;
end;
$$;
revoke all on function public.admin_salud_reglas() from public, anon;
grant execute on function public.admin_salud_reglas() to authenticated, service_role;

-- ===== Q22 · sql/post-junta-2/40-boleto-estado.sql (sha256 a20afd40f439) =====
-- ============================================================================
-- AntroApp — Estado del boleto público (/r/<codigo>) y datos de la puerta
-- Fecha: 2026-11-24 (rama b-cliente, post-junta-2)
-- Estado: APLICADO Y PROBADO EN DEV. En producción NO.
-- Rollback: sql/post-junta-2/40-boleto-estado-rollback.sql (restaura la
-- versión exacta de hoy, con el mismo search_path y los mismos GRANT).
--
-- obtener_reserva_por_qr(p_qr) es la ÚNICA lectura pública de una reserva
-- (anon). Hoy devuelve el status crudo y la página siempre pinta el QR,
-- aunque la reserva ya se usó o era de otra noche. Esta versión agrega
-- columnas AL FINAL (las seis de hoy quedan iguales y en el mismo orden,
-- así el código viejo sigue funcionando):
--
--   estado_boleto  calculado en la base, nunca en el navegador:
--     'usado'   si ya entró (status 'usada', entrada_en o puerta_estado
--               'entro');
--     'vencido' si su fecha es anterior a la noche operativa del antro
--               (hora local del antro, corte 08:00, igual que
--               club_fecha_operacion);
--     'vigente' en otro caso.
--     No hay estado "cancelado": reservations_status_check solo admite
--     pendiente, confirmada y usada (ninguna pantalla cancela).
--   club_direccion, cover_modo, cover_monto, tolerancia_hora, edad_minima,
--   codigo_vestimenta: lo que el cliente necesita saber en la puerta.
--     Solo si el antro está PUBLICADO (verificado y con suscripción): de un
--     borrador o de un antro dado de baja no sale más que el nombre, igual
--     que hoy.
--
-- Sigue SIN exponer: teléfono, consumo, ids (reserva, club, cliente, RP,
-- mesa), source ni la hora exacta de entrada. El código antro-<uuid> no es
-- enumerable y se pide el código exacto (una fila como máximo).
--
-- Cambiar el tipo de retorno exige drop + create: se hace en la misma
-- transacción (aplicar-dev.mjs / SQL Editor), sin ventana sin función.
-- GRANT igual que hoy: anon, authenticated y service_role; nada a PUBLIC.
-- ============================================================================

drop function if exists public.obtener_reserva_por_qr(text);

create function public.obtener_reserva_por_qr(p_qr text)
returns table (
  cliente_nombre    text,
  fecha             date,
  personas          integer,
  status            text,
  qr_code           text,
  club_nombre       text,
  estado_boleto     text,
  club_direccion    text,
  cover_modo        text,
  cover_monto       numeric,
  tolerancia_hora   time,
  edad_minima       integer,
  codigo_vestimenta text
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.cliente_nombre,
         r.fecha,
         r.personas,
         r.status,
         r.qr_code,
         c.nombre as club_nombre,
         case
           when r.status = 'usada'
             or r.entrada_en is not null
             or r.puerta_estado = 'entro' then 'usado'
           when r.fecha < ((now() at time zone coalesce(c.zona_horaria, 'America/Mexico_City'))
                           - interval '8 hours')::date then 'vencido'
           else 'vigente'
         end as estado_boleto,
         case when pub.publicado then c.direccion end         as club_direccion,
         case when pub.publicado then c.cover_modo end        as cover_modo,
         case when pub.publicado then c.cover_monto end       as cover_monto,
         case when pub.publicado then c.tolerancia_hora end   as tolerancia_hora,
         case when pub.publicado then c.edad_minima end       as edad_minima,
         case when pub.publicado then c.codigo_vestimenta end as codigo_vestimenta
  from public.reservations r
  left join public.clubs c on c.id = r.club_id
  cross join lateral (
    select coalesce(c.estado_verificacion = 'verificado' and c.suscripcion_activa, false) as publicado
  ) pub
  where r.qr_code = p_qr
  limit 1;
$$;

comment on function public.obtener_reserva_por_qr(text) is
  'Boleto público por código QR exacto (anon). Sin teléfono, consumo ni ids. estado_boleto: vigente | usado | vencido, calculado en la base. Datos de la puerta solo de antros publicados. sql/post-junta-2/40-boleto-estado.sql';

revoke all on function public.obtener_reserva_por_qr(text) from public, anon, authenticated, service_role;
grant execute on function public.obtener_reserva_por_qr(text) to anon;
grant execute on function public.obtener_reserva_por_qr(text) to authenticated;
grant execute on function public.obtener_reserva_por_qr(text) to service_role;

-- ===== Q23 · sql/post-junta-2/70-indices.sql (sha256 649349443786) =====
-- ============================================================================
-- AntroApp — C7 (noche 3): índices que faltan, versión DEV (se aplica con scripts/db/aplicar-dev.mjs, en una transacción)
-- Fecha: 2026-11-25. Origen: auditoría de rendimiento de solo lectura en dev
-- (EXPLAIN con enable_seqscan=off y pg_stat_statements): cada uno lo usa una
-- consulta real de la app o una política/función de RLS que hoy recorre la
-- tabla completa. Ninguno cambia datos ni permisos.
-- ============================================================================

-- reservas de la noche de un antro (staff/panel, caja, firma, nómina, grupo, puerta)
create index if not exists reservations_club_fecha on public.reservations (club_id, fecha);
-- panel del RP, rp_mis_reservas, cuota
create index if not exists reservations_rp_fecha on public.reservations (rp_id, fecha) where rp_id is not null;
-- historial del cliente (/cliente/perfil)
create index if not exists reservations_cliente_creada on public.reservations (cliente_id, created_at desc) where cliente_id is not null;
-- rp_progreso_cuota y conteo semanal al cuadrar
create index if not exists commissions_rp_tipo on public.commissions (rp_id, tipo) where rp_id is not null;
-- cuadres de la noche (caja y firma)
create index if not exists caja_cuadres_noche on public.caja_cuadres (noche_id);
-- registro de actividad por antro y rango
create index if not exists caja_eventos_club_hecho on public.caja_eventos (club_id, hecho_en desc);
-- personal y RPs de un antro (políticas, nómina, grupo)
create index if not exists profiles_club_role on public.profiles (club_id, role) where club_id is not null;
-- asistencia de hoy por antro (panel de staff)
create index if not exists rp_attendance_club_fecha on public.rp_attendance (club_id, fecha);
-- turnos por antro (panel de staff)
create index if not exists rp_schedule_club_fecha on public.rp_schedule (club_id, fecha);
-- nómina y grupo en modo día
create index if not exists rp_pagos_dia_club_fecha on public.rp_pagos_dia (club_id, fecha);
-- nómina del RP en modo día
create index if not exists rp_pagos_dia_rp_fecha on public.rp_pagos_dia (rp_id, fecha);
-- mesas del antro (caja, firma, panel)
create index if not exists club_tables_club on public.club_tables (club_id);
-- galería del catálogo público y la ficha
create index if not exists club_photos_club_orden on public.club_photos (club_id, orden);
-- current_club_id() y panel del dueño
create index if not exists clubs_dueno on public.clubs (dueno_id) where dueno_id is not null;
-- club_es_dueno_grupo (se evalúa en políticas)
create index if not exists grupo_miembros_profile on public.grupo_miembros (profile_id);
-- modelo viejo: embed del dashboard del admin
create index if not exists consumption_entries_reservation on public.consumption_entries (reservation_id);

-- ===== Q24 · sql/post-junta-2/71-caja-politicas-rapidas.sql (sha256 4a02ddb22ec5) =====
-- ============================================================================
-- AntroApp — C7 parte 2 (noche 3): políticas de caja que se calculan una vez
-- por consulta, y caja_firma_noche sin RLS fila por fila
-- Fecha: 2026-11-25. Rollback: sql/post-junta-2/71-caja-politicas-rapidas-rollback.sql
-- Prueba (dev): node scripts/dev/probar-caja-politicas-rapidas.mjs
--
-- 1) Las 17 políticas de SELECT de caja (y productos de fase 2) decían
--    using ((select public.caja_puede_ver(club_id))). Como club_id es columna
--    de la fila, eso es un SubPlan correlacionado: la función corre por cada
--    fila y dos veces (permisiva y restrictiva). Medido en dev: consumos de
--    una noche con 50 renglones 58 ms con RLS contra 0.09 ms sin RLS.
--    Ahora: club_id in (select public.caja_clubs_visibles()), un conjunto que
--    no depende de la fila y Postgres calcula UNA vez por consulta (hashed
--    SubPlan). caja_clubs_visibles aplica exactamente las mismas reglas que
--    caja_puede_ver (admin; dueño; dueño de grupo; staff o gerente activo de
--    su antro; cuenta con contraseña temporal sin rol: nada). caja_puede_ver
--    se queda igual para las funciones de escritura.
-- 2) caja_firma_noche (la consulta cada 10 s cada dispositivo con la caja
--    abierta) corría con los permisos de quien llama, aplicando RLS fila por
--    fila en 6 tablas. Ahora es SECURITY DEFINER: autoriza UNA vez al inicio
--    con caja_puede_ver y lee sin RLS. Mismo resultado para quien sí puede
--    ver. Sin permiso ahora devuelve NULL (antes, con RLS ocultando todo,
--    devolvía la firma de una noche vacía); la caja no se le muestra a esa
--    cuenta, así que no cambia nada en pantalla.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

create or replace function public.caja_clubs_visibles()
returns setof uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_rol text := public.current_role_name();
  v_club uuid;
begin
  if v_uid is null or v_rol is null then
    return;
  end if;
  if v_rol = 'admin' then
    return query select c.id from public.clubs c;
    return;
  end if;
  return query select c.id from public.clubs c where c.dueno_id = v_uid;
  return query
    select gc.club_id
      from public.grupo_miembros m
      join public.grupo_clubs gc on gc.grupo_id = m.grupo_id
     where m.profile_id = v_uid and m.rol_grupo = 'dueno_grupo';
  if v_rol in ('staff', 'gerente')
     and not exists (select 1 from public.profiles p where p.id = v_uid and p.activo is false) then
    v_club := public.current_club_id();
    if v_club is not null then
      return next v_club;
    end if;
  end if;
end;
$$;
revoke all on function public.caja_clubs_visibles() from public, anon;
grant execute on function public.caja_clubs_visibles() to authenticated, service_role;

do $$
declare
  t text;
begin
  foreach t in array array['caja_consumos', 'caja_cuadres', 'caja_eventos', 'caja_noches', 'caja_pagos', 'caja_permisos', 'mesa_cuentas', 'mesa_sesiones'] loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format('create policy %I on public.%I for select to authenticated using (club_id in (select public.caja_clubs_visibles()))', t || '_select', t);
    execute format('drop policy if exists %I on public.%I', t || '_restrictiva_select', t);
    execute format('create policy %I on public.%I as restrictive for select to public using (club_id in (select public.caja_clubs_visibles()))', t || '_restrictiva_select', t);
  end loop;
  -- productos (fase 2): solo existe si se aplicó el SQL de inventario.
  if to_regclass('public.productos') is not null then
    execute 'drop policy if exists productos_select on public.productos';
    execute 'create policy productos_select on public.productos for select to authenticated using (club_id in (select public.caja_clubs_visibles()))';
  end if;
end $$;

-- caja_firma_noche: mismo cálculo, ahora SECURITY DEFINER y con la
-- autorización UNA vez al inicio. Sin permiso devuelve NULL. create or
-- replace conserva los permisos (authenticated sí, anon no).
create or replace function public.caja_firma_noche(p_club_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case when coalesce(public.caja_puede_ver(p_club_id), false) then (
    with f as (
      select public.club_fecha_operacion(p_club_id) as fecha
    ), n as (
      select id, estado from public.caja_noches
      where club_id = p_club_id and fecha_operacion = (select fecha from f)
    )
    select md5(concat_ws('|',
      (select fecha::text from f),
      (select id::text || estado from n),
      (select count(*) || ':' || count(*) filter (where anulado) || ':' || coalesce(max(registrado_en)::text, '') || ':' || coalesce(max(anulado_en)::text, '')
         from public.caja_consumos where noche_id = (select id from n)),
      (select count(*) || ':' || count(*) filter (where anulado) || ':' || coalesce(max(registrado_en)::text, '') || ':' || coalesce(max(anulado_en)::text, '')
         from public.caja_pagos where noche_id = (select id from n)),
      (select coalesce(string_agg(id::text || estado, ',' order by id), '')
         from public.mesa_sesiones where noche_id = (select id from n)),
      (select count(*) || ':' || coalesce(max(c.creada_en)::text, '')
         from public.mesa_cuentas c join public.mesa_sesiones s on s.id = c.sesion_id where s.noche_id = (select id from n)),
      (select count(*)::text from public.caja_cuadres where noche_id = (select id from n)),
      (select count(*) || ':' || coalesce(max(entrada_en)::text, '')
         from public.reservations
         where club_id = p_club_id and fecha = (select fecha from f) and (status = 'usada' or puerta_estado = 'entro')),
      (select count(*)::text from public.club_tables where club_id = p_club_id)
    ))
  ) end;
$$;
revoke all on function public.caja_firma_noche(uuid) from public, anon;
grant execute on function public.caja_firma_noche(uuid) to authenticated;

-- (commit propio del archivo: lo pone el bloque)

commit;
