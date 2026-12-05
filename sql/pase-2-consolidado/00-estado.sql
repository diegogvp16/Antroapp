-- ============================================================================
-- AntroApp — Pase 2 consolidado: ¿qué bloques están aplicados? SOLO LECTURA.
-- GENERADO por scripts/pases/consolidar.mjs. Se puede pegar en el SQL Editor
-- antes y después de cada bloque: no cambia nada. Cada bloque tiene una marca
-- (un objeto que crea o quita); el detalle por paso, con huellas de funciones y
-- permisos, lo da node scripts/pase-verificar.mjs --pase=2.
-- ============================================================================
select 1 as orden, 'B1' as bloque, 'alta-baja-actividad-legales' as nombre, coalesce((to_regclass('public.aceptaciones_legales') is not null), false) as aplicado, '' as nota
union all
select 2 as orden, 'B2' as bloque, 'mensualidad-reglas-seguridad' as nombre, coalesce((to_regclass('public.alertas_enviadas') is not null), false) as aplicado, '' as nota
union all
select 3 as orden, 'B3' as bloque, 'fase2-inventario-catalogo' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'producto_importar')), false) as aplicado, 'opcional (fase2)' as nota
union all
select 4 as orden, 'B4' as bloque, 'permisos-sesion-dueno-fotos-rp' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'rp_es_del_club')), false) as aplicado, '' as nota
union all
select 5 as orden, 'B5' as bloque, 'concurrencia-antiabuso-ip' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'ip_cliente')), false) as aplicado, '' as nota
union all
select 6 as orden, 'B6' as bloque, 'alta-reglas-clonar-grupo' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = '_config_normalizar')), false) as aplicado, '' as nota
union all
select 7 as orden, 'B7' as bloque, 'correos-invitaciones-importar' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'invitacion_revisar_cupo')), false) as aplicado, '' as nota
union all
select 8 as orden, 'B8' as bloque, 'cierre-exportes-salud-indices-caja' as nombre, coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_clubs_visibles')), false) as aplicado, '' as nota
union all
select 9 as orden, 'B9' as bloque, 'rp-visibilidad' as nombre, coalesce((not exists (select 1 from pg_catalog.pg_policies where schemaname = 'public' and tablename = 'reservations' and policyname = 'reservations_select_rp_own')), false) as aplicado, '' as nota
order by orden;
