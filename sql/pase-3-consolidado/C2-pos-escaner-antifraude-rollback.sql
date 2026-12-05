-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C2 (2 de 5): pos-escaner-antifraude — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-3.md):
--   T6    sql/post-junta-3/30-antifraude-rps-rollback.sql
--   T5    sql/post-junta-3/20-escaner-respaldo-rollback.sql
--   T4    sql/post-junta-3/10-pos-ventas-rollback.sql
-- Bloque que revierte: sql/pase-3-consolidado/C2-pos-escaner-antifraude.sql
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
  if not coalesce((to_regclass('public.fraude_reglas') is not null), false) then raise exception 'El bloque C2 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'reporte_pdf_noche')), false) then raise exception 'Primero se revierte el bloque C3 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.caja_propinas') is not null), false) then raise exception 'Primero se revierte el bloque C4 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'Primero se revierte el bloque C5 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Primero se revierte el bloque D1 (Pase 4). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== T6 · sql/post-junta-3/30-antifraude-rps-rollback.sql (sha256 b758967fa62e) =====
-- ============================================================================
-- Rollback de sql/post-junta-3/30-antifraude-rps.sql (revisión de RPs).
-- Borra las funciones y las tablas nuevas, con sus alertas, reglas,
-- bitácoras, últimas búsquedas y la clave del HMAC. No toca nada que
-- existiera antes (la bandera 'antifraude' vive en el SQL 00).
-- Ojo: reaplicar después genera una clave nueva; como el rollback borra las
-- alertas, no queda nada que dependa de la anterior.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.fraude_alerta_cambiar(uuid, text, text);
drop function if exists public.fraude_alerta_detalle(uuid);
drop function if exists public.fraude_alertas_rps(uuid);
drop function if exists public.fraude_alertas_listar(uuid, text, text, uuid, date, date, integer, integer);
drop function if exists public.fraude_ultima_deteccion(uuid);
drop function if exists public.fraude_detectar(uuid, date, date);
drop function if exists public.fraude_reglas_cambios_leer(uuid, integer);
drop function if exists public.fraude_regla_guardar(uuid, text, boolean, jsonb);
drop function if exists public.fraude_reglas_leer(uuid);
drop function if exists public.fraude_mis_antros();
drop function if exists public.fraude_nombre(uuid, uuid);
drop function if exists public.fraude_enmascarar_texto(text);
drop function if exists public.fraude_enmascarar_tel(text);
drop function if exists public.fraude_tel10(text);
drop function if exists public.fraude_regla_activa(uuid, text);
drop function if exists public.fraude_parametros(uuid, text);
drop function if exists public.fraude_autorizar(uuid);
drop function if exists public.fraude_puede_revisar(uuid);

drop table if exists public.fraude_secreto;
drop table if exists public.fraude_detecciones;
drop table if exists public.fraude_alertas_cambios;
drop table if exists public.fraude_alertas;
drop table if exists public.fraude_reglas_cambios;
drop table if exists public.fraude_reglas;

drop function if exists public.fraude_catalogo();

-- (commit propio del archivo: lo pone el bloque)

-- ===== T5 · sql/post-junta-3/20-escaner-respaldo-rollback.sql (sha256 57e373120252) =====
-- ============================================================================
-- AntroApp — Rollback de sql/post-junta-3/20-escaner-respaldo.sql
-- Quita las cuatro funciones del escáner de respaldo y su índice en
-- caja_eventos. No toca datos: las entradas que ya se enviaron quedan como
-- cualquier entrada (reservations) y su evento 'puerta_entrada_diferida' se
-- queda en caja_eventos (no se borra).
-- Antes de correrlo, apagar la bandera escaner_respaldo en todos los antros
-- (la app la consulta; sin estas funciones el escáner de respaldo falla).
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.boleto_muestra_codigo(text);
drop function if exists public.puerta_entrada_diferida(uuid, uuid, uuid, timestamptz);
drop index if exists public.caja_eventos_puerta_clave;
drop function if exists public.puerta_escanear_codigo(uuid, text, uuid);
drop function if exists public.puerta_escanear_codigo(uuid, text); -- versión del primer borrador
drop function if exists public.puerta_copia_noche(uuid);

-- (commit propio del archivo: lo pone el bloque)

-- ===== T4 · sql/post-junta-3/10-pos-ventas-rollback.sql (sha256 fb0f52f3024b) =====
-- ============================================================================
-- AntroApp — Rollback de sql/post-junta-3/10-pos-ventas.sql
-- Fecha: 2026-11-27 (revisión 2). Deja el esquema como antes de aplicarlo.
-- OJO: borra las ventas del POS importadas, los mapeos y las importaciones.
-- No toca la caja (las ventas del POS nunca la cambiaron).
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function public.pos_cuentas_noche(uuid, date);
drop function public.pos_tickets(uuid, date);
drop function public.pos_conciliacion(uuid, date);
drop function public.pos_religar(uuid, date);
drop function public.pos_asignar(uuid, uuid[], uuid);
drop function public.pos_importacion_deshacer(uuid, text);
drop function public.pos_importaciones_lista(uuid);
drop function public.pos_importar(uuid, text, text, text, uuid, jsonb);
drop function public.pos_preparar(uuid, jsonb, text);
drop function public.pos_mapeo_borrar(uuid);
drop function public.pos_mapeo_guardar(uuid, text, jsonb);
drop function public.pos_mapeos_lista(uuid);
drop function public.pos_mis_antros();
drop function public.pos_resolver_lote(uuid, jsonb);
drop function public.pos_candidatos(uuid[]);
drop function public.pos_leer_lineas(uuid, jsonb);
drop function public.pos_clave_mesa(text);
drop function public.pos_exigir(uuid);
drop function public.pos_puede_usar(uuid);

drop table public.pos_ventas;
drop function public.pos_ventas_caja_borrada();
drop table public.pos_importacion_lineas;
drop table public.pos_importaciones;
drop table public.pos_mapeos;

-- (commit propio del archivo: lo pone el bloque)

commit;
