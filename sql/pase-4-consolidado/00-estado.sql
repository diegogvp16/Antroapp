-- ============================================================================
-- AntroApp — Pase 4 consolidado: ¿qué bloques están aplicados? SOLO LECTURA.
-- GENERADO por scripts/pases/consolidar.mjs. Se puede pegar en el SQL Editor
-- antes y después de cada bloque: no cambia nada. Cada bloque tiene una marca
-- (un objeto que crea o quita); el detalle por paso, con huellas de funciones y
-- permisos, lo da node scripts/pase-verificar.mjs --pase=4.
-- ============================================================================
select 1 as orden, 'D1' as bloque, 'caja-incremental' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) as aplicado, '' as nota
union all
select 2 as orden, 'D2' as bloque, 'mensualidad-hashes-retencion' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) as aplicado, '' as nota
order by orden;
