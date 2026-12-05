-- ============================================================================
-- AntroApp — Pase 3 consolidado: ¿qué bloques están aplicados? SOLO LECTURA.
-- GENERADO por scripts/pases/consolidar.mjs. Se puede pegar en el SQL Editor
-- antes y después de cada bloque: no cambia nada. Cada bloque tiene una marca
-- (un objeto que crea o quita); el detalle por paso, con huellas de funciones y
-- permisos, lo da node scripts/pase-verificar.mjs --pase=3.
-- ============================================================================
select 1 as orden, 'C1' as bloque, 'banderas-largos-texto' as nombre, coalesce((to_regclass('public.club_funciones') is not null), false) as aplicado, '' as nota
union all
select 2 as orden, 'C2' as bloque, 'pos-escaner-antifraude' as nombre, coalesce((to_regclass('public.fraude_reglas') is not null), false) as aplicado, '' as nota
union all
select 3 as orden, 'C3' as bloque, 'lista-negra-contacto-whatsapp-pdf' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'reporte_pdf_noche')), false) as aplicado, '' as nota
union all
select 4 as orden, 'C4' as bloque, 'inventario-propinas' as nombre, coalesce((to_regclass('public.caja_propinas') is not null), false) as aplicado, 'opcional (fase2)' as nota
union all
select 5 as orden, 'C5' as bloque, 'indices-de-carga' as nombre, coalesce((to_regclass('public.commissions_created_at') is not null), false) as aplicado, '' as nota
order by orden;
