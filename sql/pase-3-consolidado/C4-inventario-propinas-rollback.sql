-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C4 (4 de 5): inventario-propinas — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-3.md):
--   T12   sql/post-junta-3/81-propinas-rollback.sql
--   T11   sql/post-junta-3/80-inventario-rollback.sql
-- OPCIONAL: solo si el pase lleva la fase 2 (inventario y propinas).
-- Bloque que revierte: sql/pase-3-consolidado/C4-inventario-propinas.sql
-- Antes de revertir, la guarda revisa que este bloque esté aplicado y que no haya
-- ninguno posterior aplicado (los rollbacks van en orden inverso).
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-3-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=3
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((to_regclass('public.caja_propinas') is not null), false) then raise exception 'El bloque C4 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'Primero se revierte el bloque C5 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Primero se revierte el bloque D1 (Pase 4). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== T12 · sql/post-junta-3/81-propinas-rollback.sql (sha256 480c69144bfc) =====
-- ============================================================================
-- Rollback de sql/post-junta-3/81-propinas.sql
--
-- AVISO: ESTE ROLLBACK BORRA REGISTROS DE DINERO. Se pierden, sin forma de
-- recuperarlos, las propinas sueltas (caja_propinas), las anulaciones de
-- propinas de cobros (propinas_cobro_anuladas), la regla del reparto de cada
-- antro (propinas_config) y los repartos con sus líneas. La propina capturada
-- al cobrar (caja_pagos.propina_centavos, fase 2) NO se toca. Los eventos de
-- caja de propinas se quedan (caja_sin_borrar no deja borrarlos).
--
-- ANTES de correrlo, respalda y guarda el resultado de esta consulta (una
-- sola fila con todo en JSON; en el SQL Editor: copiar el valor):
--
--   select jsonb_build_object(
--     'respaldado_en',           now(),
--     'caja_propinas',           (select coalesce(jsonb_agg(t), '[]') from public.caja_propinas t),
--     'propinas_cobro_anuladas', (select coalesce(jsonb_agg(t), '[]') from public.propinas_cobro_anuladas t),
--     'propinas_config',         (select coalesce(jsonb_agg(t), '[]') from public.propinas_config t),
--     'propinas_repartos',       (select coalesce(jsonb_agg(t), '[]') from public.propinas_repartos t),
--     'propinas_reparto_lineas', (select coalesce(jsonb_agg(t), '[]') from public.propinas_reparto_lineas t)
--   ) as respaldo_propinas;
--
-- Ninguna función existente cambió con el 81, así que no hay nada que
-- restaurar: solo se quita lo nuevo.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.propinas_reporte_noche(uuid, date);
drop function if exists public.propinas_anular_reparto(uuid, text);
drop function if exists public.propinas_repartir(uuid, uuid[], bigint, int, int, int, boolean);
drop function if exists public.propinas_calcular(uuid, uuid[], int, int, int, boolean);
drop function if exists public.propinas_regla(uuid);
drop function if exists public.propinas_partes(uuid, int, int);
drop function if exists public.propinas_de_noche(uuid);
drop function if exists public.propinas_detalle(uuid);
drop function if exists public.propinas_anular_de_cobro(uuid, text);
drop function if exists public.propinas_config_guardar(uuid, int, int, int, boolean);
drop function if exists public.propinas_config_leer(uuid);
drop function if exists public.caja_anular_propina(uuid, text);
drop function if exists public.caja_registrar_propina(uuid, uuid, uuid, text, bigint, text, uuid);

drop table if exists public.propinas_cobro_anuladas;
drop table if exists public.propinas_reparto_lineas;
drop table if exists public.propinas_repartos;
drop table if exists public.propinas_config;
drop table if exists public.caja_propinas;
drop function if exists public.propinas_candado();

-- (commit propio del archivo: lo pone el bloque)

-- ===== T11 · sql/post-junta-3/80-inventario-rollback.sql (sha256 7f6049d70e08) =====
-- ============================================================================
-- Rollback de sql/post-junta-3/80-inventario.sql
-- Deja la bitácora como la dejó la fase 2: los movimientos nuevos (entrada,
-- merma, conteo) NO se borran; pasan a «ajuste» con la misma cantidad (las
-- existencias siguen cuadrando con la bitácora) y su detalle queda en el
-- motivo. Se pierden las columnas costo, referencia, contado, clave y orden.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.inventario_reporte_noche(uuid, date);
drop function if exists public.inventario_historial(uuid, int);
drop function if exists public.inventario_conteo(uuid, int, text, uuid, int);
drop function if exists public.inventario_merma(uuid, int, text, uuid);
drop function if exists public.inventario_entrada(uuid, int, bigint, text, uuid);
drop function if exists public.inventario_movimiento_previo(uuid, uuid, text, int, int);
drop function if exists public.inventario_producto_para_escribir(uuid);

update public.producto_movimientos
   set motivo = left(case tipo
                       when 'entrada' then 'Entrada' || coalesce(' (' || referencia || ')', '')
                       when 'merma' then 'Merma: ' || coalesce(motivo, '')
                       else 'Conteo (' || coalesce(contado::text, '?') || '): ' || coalesce(motivo, '')
                     end, 300),
       tipo = 'ajuste'
 where tipo in ('entrada', 'merma', 'conteo');

drop index if exists public.producto_movimientos_club_hecho;
drop index if exists public.producto_movimientos_clave;
alter table public.producto_movimientos
  drop column orden,
  drop column clave_cliente,
  drop column contado,
  drop column referencia,
  drop column costo_centavos;

alter table public.producto_movimientos drop constraint producto_movimientos_tipo_check;
alter table public.producto_movimientos add constraint producto_movimientos_tipo_check
  check (tipo in ('alta', 'ajuste', 'venta', 'anulacion'));

-- (commit propio del archivo: lo pone el bloque)

commit;
