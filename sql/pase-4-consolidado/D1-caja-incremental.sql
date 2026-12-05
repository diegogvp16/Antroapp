-- ============================================================================
-- AntroApp — Pase 4 consolidado, bloque D1 (1 de 2): caja-incremental
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-4.md):
--   N1    sql/post-junta-6/10-caja-incremental.sql
-- Rollback: sql/pase-4-consolidado/D1-caja-incremental-rollback.sql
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
  if not coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'Falta el pase 3 completo (bloque C5). No se aplicó nada del bloque D1.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'El bloque D1 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== N1 · sql/post-junta-6/10-caja-incremental.sql (sha256 74b7416435e7) =====
-- ============================================================================
-- AntroApp — noche 7 (post-junta-6): caja incremental.
-- Fecha: 2026-11-28. Diseño y medidas: docs/caja-incremental.md
--   node scripts/db/aplicar-dev.mjs sql/post-junta-6/10-caja-incremental.sql
-- Rollback: sql/post-junta-6/10-caja-incremental-rollback.sql
-- Prueba (dev): node scripts/dev/probar-caja-incremental.mjs base
--
-- Hoy /staff/caja vuelve a bajar TODA la noche cada vez que la firma de la
-- noche cambia (~330 MB por hora por teléfono con 7 personas operando,
-- docs/prueba-carga.md §1). Con esto, la revisión periódica pide solo lo que
-- cambió desde la última vez. Solo lo usa el código con la bandera
-- NEXT_PUBLIC_CAJA_INCREMENTAL=1; sin la bandera nada lee esto.
--
-- 1) Versión por fila: version_tx = id (64 bits) de la transacción que
--    insertó o modificó la fila por última vez, en mesa_sesiones,
--    mesa_cuentas, caja_consumos, caja_pagos y caja_cuadres. La pone un
--    trigger BEFORE INSERT OR UPDATE (anular, cerrar, reabrir, cuadrar y
--    liquidar son UPDATE). No es una hora: no depende de ningún reloj.
--    Las filas que ya existían quedan en NULL (la app las tiene por la
--    descarga completa; si se modifican, toman versión).
--
--    ORDEN DE TRIGGERS: Postgres dispara los BEFORE de una tabla en orden
--    alfabético. <tabla>_version_tx va DESPUÉS de <tabla>_sin_borrar y de
--    <tabla>_insert_coherente ('v' > 's' > 'i'): caja_sin_borrar compara
--    to_jsonb(new) contra to_jsonb(old) y vería la versión nueva como un
--    cambio prohibido si este trigger corriera antes. No renombrar.
--
-- 2) caja_cambios_noche(p_club_id, p_desde): SECURITY DEFINER, autoriza UNA
--    vez con caja_puede_ver (mismas reglas que las políticas de SELECT de
--    caja, caja_clubs_visibles). Sin permiso devuelve NULL. Devuelve:
--      marca     la foto (snapshot) de esta consulta, como texto de
--                pg_snapshot ("xmin:xmax:xip,…"). La siguiente revisión pide
--                p_desde = marca y recibe las filas cuya transacción NO era
--                visible en esa foto (terminó después o seguía abierta):
--                exactamente lo que esa lectura no vio, aunque las
--                transacciones terminen en otro orden. Se usa la foto
--                completa y no solo su xmin: con solo el xmin, una
--                transacción larga de cualquier otro proceso (en dev pasa:
--                una sesión "idle in transaction") haría que cada revisión
--                volviera a traer todo lo de la noche desde entonces.
--      fecha, noche                noche operativa y su fila (siempre).
--      control                    por tabla [filas, suma de version_tx] y
--                                 los montos vigentes: la app los compara
--                                 con lo que armó y, si no cuadran, baja
--                                 todo otra vez.
--      firma_mesas, firma_reservas, firma_productos
--                                 md5 de las mesas, de las reservas con
--                                 entrada aún sin sentar y del catálogo
--                                 (fase 2). Solo la firma: esas filas la
--                                 app las lee por PostgREST (con RLS) cuando
--                                 la firma cambia.
--      sesiones, cuentas, consumos, pagos, cuadres
--                                 filas que no eran visibles en p_desde
--                                 (solo si p_desde no es NULL).
--    Todo sale de la MISMA foto: la función es STABLE, así que cada consulta
--    de adentro usa el snapshot de la llamada.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

-- 1) Columna de versión. Sin default (un default volátil reescribiría la
--    tabla): la pone el trigger.
alter table public.mesa_sesiones add column if not exists version_tx bigint;
alter table public.mesa_cuentas  add column if not exists version_tx bigint;
alter table public.caja_consumos add column if not exists version_tx bigint;
alter table public.caja_pagos    add column if not exists version_tx bigint;
alter table public.caja_cuadres  add column if not exists version_tx bigint;

create or replace function public.caja_marcar_version()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Id de la transacción de nivel superior (también dentro de un bloque
  -- begin … exception, que es una subtransacción): es el que decide cuándo
  -- la fila se vuelve visible.
  new.version_tx := (pg_current_xact_id()::text)::bigint;
  return new;
end;
$$;
revoke all on function public.caja_marcar_version() from public, anon, authenticated;

drop trigger if exists mesa_sesiones_version_tx on public.mesa_sesiones;
create trigger mesa_sesiones_version_tx before insert or update on public.mesa_sesiones
  for each row execute function public.caja_marcar_version();
drop trigger if exists mesa_cuentas_version_tx on public.mesa_cuentas;
create trigger mesa_cuentas_version_tx before insert or update on public.mesa_cuentas
  for each row execute function public.caja_marcar_version();
drop trigger if exists caja_consumos_version_tx on public.caja_consumos;
create trigger caja_consumos_version_tx before insert or update on public.caja_consumos
  for each row execute function public.caja_marcar_version();
drop trigger if exists caja_pagos_version_tx on public.caja_pagos;
create trigger caja_pagos_version_tx before insert or update on public.caja_pagos
  for each row execute function public.caja_marcar_version();
drop trigger if exists caja_cuadres_version_tx on public.caja_cuadres;
create trigger caja_cuadres_version_tx before insert or update on public.caja_cuadres
  for each row execute function public.caja_marcar_version();

-- 2) Cambios de la noche desde una marca.
drop function if exists public.caja_cambios_noche(uuid, bigint);  -- versión previa (solo dev)
create or replace function public.caja_cambios_noche(p_club_id uuid, p_desde text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_marca text;
  v_desde pg_snapshot;
  v_fecha date;
  v_noche public.caja_noches%rowtype;
  v_firma_productos text;
  r jsonb;
begin
  if not coalesce(public.caja_puede_ver(p_club_id), false) then
    return null;
  end if;

  v_marca := pg_current_snapshot()::text;
  -- Una marca que no es una foto válida es un error: la app baja todo.
  v_desde := p_desde::pg_snapshot;
  v_fecha := public.club_fecha_operacion(p_club_id);
  select * into v_noche from public.caja_noches n where n.club_id = p_club_id and n.fecha_operacion = v_fecha;

  -- Fase 2: el catálogo solo existe si se aplicó el SQL de inventario.
  if to_regclass('public.productos') is not null then
    execute $q$
      select md5(coalesce(string_agg(concat_ws('|', p.id, p.nombre, p.categoria, p.precio_centavos, p.existencias, p.existencias_minimas), ',' order by p.id), ''))
        from public.productos p where p.club_id = $1 and p.activo
    $q$ into v_firma_productos using p_club_id;
  end if;

  r := jsonb_build_object(
    'marca', v_marca,
    'fecha', v_fecha,
    'noche', case when v_noche.id is null then null else jsonb_build_object(
      'id', v_noche.id, 'club_id', v_noche.club_id, 'fecha_operacion', v_noche.fecha_operacion,
      'estado', v_noche.estado, 'cerrada_en', v_noche.cerrada_en) end,
    'firma_mesas', (
      select md5(coalesce(string_agg(concat_ws('|', t.id, t.numero, t.capacidad), ',' order by t.id), ''))
        from public.club_tables t where t.club_id = p_club_id),
    -- Las mismas reservas que la caja ofrece para sentar: con entrada esta
    -- noche y sin cuenta en ninguna mesa.
    'firma_reservas', (
      select md5(coalesce(string_agg(concat_ws('|', x.id, x.cliente_nombre, x.personas, x.source, x.rp_id), ',' order by x.id), ''))
        from public.reservations x
       where x.club_id = p_club_id and x.fecha = v_fecha
         and (x.status = 'usada' or x.puerta_estado = 'entro')
         and not exists (select 1 from public.mesa_cuentas c where c.reservation_id = x.id)),
    'firma_productos', v_firma_productos
  );
  if v_noche.id is null then
    return r;
  end if;

  r := r || jsonb_build_object('control', jsonb_build_object(
    'sesiones', (select jsonb_build_array(count(*), coalesce(sum(s.version_tx), 0))
                   from public.mesa_sesiones s where s.noche_id = v_noche.id),
    'cuentas', (select jsonb_build_array(count(*), coalesce(sum(c.version_tx), 0))
                  from public.mesa_cuentas c join public.mesa_sesiones s on s.id = c.sesion_id
                 where s.noche_id = v_noche.id),
    'consumos', (select jsonb_build_array(count(*), coalesce(sum(k.version_tx), 0))
                   from public.caja_consumos k where k.noche_id = v_noche.id),
    'pagos', (select jsonb_build_array(count(*), coalesce(sum(p.version_tx), 0))
                from public.caja_pagos p where p.noche_id = v_noche.id),
    'cuadres', (select jsonb_build_array(count(*), coalesce(sum(q.version_tx), 0))
                  from public.caja_cuadres q where q.noche_id = v_noche.id),
    'consumo_vigente', (select coalesce(sum(k.monto_centavos) filter (where not k.anulado), 0)
                          from public.caja_consumos k where k.noche_id = v_noche.id),
    'cobrado_vigente', (select coalesce(sum(p.monto_centavos) filter (where not p.anulado), 0)
                          from public.caja_pagos p where p.noche_id = v_noche.id)
  ));

  if p_desde is not null then
    r := r || jsonb_build_object(
      -- Sin las columnas que la caja no usa (antro, noche, mesa…): menos bytes.
      'sesiones', (select coalesce(jsonb_agg(to_jsonb(s) - array['club_id', 'noche_id', 'cerrada_por'] order by s.abierta_en, s.id), '[]'::jsonb)
                     from public.mesa_sesiones s where s.noche_id = v_noche.id and s.version_tx is not null and not pg_visible_in_snapshot((s.version_tx::text)::xid8, v_desde)),
      'cuentas', (select coalesce(jsonb_agg(to_jsonb(c) - array['club_id', 'creada_por', 'liquidada_en'] order by c.creada_en, c.id), '[]'::jsonb)
                    from public.mesa_cuentas c join public.mesa_sesiones s on s.id = c.sesion_id
                   where s.noche_id = v_noche.id and c.version_tx is not null and not pg_visible_in_snapshot((c.version_tx::text)::xid8, v_desde)),
      'consumos', (select coalesce(jsonb_agg(to_jsonb(k) - array['club_id', 'noche_id', 'mesa_id', 'reservation_id', 'rp_id'] order by k.registrado_en, k.id), '[]'::jsonb)
                     from public.caja_consumos k where k.noche_id = v_noche.id and k.version_tx is not null and not pg_visible_in_snapshot((k.version_tx::text)::xid8, v_desde)),
      'pagos', (select coalesce(jsonb_agg(to_jsonb(p) - array['club_id', 'noche_id'] order by p.registrado_en, p.id), '[]'::jsonb)
                  from public.caja_pagos p where p.noche_id = v_noche.id and p.version_tx is not null and not pg_visible_in_snapshot((p.version_tx::text)::xid8, v_desde)),
      'cuadres', (select coalesce(jsonb_agg(to_jsonb(q) - array['club_id', 'noche_id'] order by q.id), '[]'::jsonb)
                    from public.caja_cuadres q where q.noche_id = v_noche.id and q.version_tx is not null and not pg_visible_in_snapshot((q.version_tx::text)::xid8, v_desde))
    );
  end if;
  return r;
end;
$$;
revoke all on function public.caja_cambios_noche(uuid, text) from public, anon;
grant execute on function public.caja_cambios_noche(uuid, text) to authenticated, service_role;

-- (commit propio del archivo: lo pone el bloque)

commit;
