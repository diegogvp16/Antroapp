-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C3 (3 de 5): lista-negra-contacto-whatsapp-pdf — ROLLBACK
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Revierte, en este orden (pasos de docs/pase-3.md):
--   T10   sql/post-junta-3/70-reportes-pdf-rollback.sql
--   T9    sql/post-junta-3/60-whatsapp-plantillas-rollback.sql
--   T8    sql/post-junta-3/50-para-clubes-rollback.sql
--   T7    sql/post-junta-3/40-lista-negra-rollback.sql
-- Bloque que revierte: sql/pase-3-consolidado/C3-lista-negra-contacto-whatsapp-pdf.sql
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
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'reporte_pdf_noche')), false) then raise exception 'El bloque C3 no está aplicado: no hay nada que revertir (no cambió nada).'; end if;
  if coalesce((to_regclass('public.caja_propinas') is not null), false) then raise exception 'Primero se revierte el bloque C4 (Pase 3). No cambió nada.'; end if;
  if coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'Primero se revierte el bloque C5 (Pase 3). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'caja_cambios_noche')), false) then raise exception 'Primero se revierte el bloque D1 (Pase 4). No cambió nada.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retencion_purgar')), false) then raise exception 'Primero se revierte el bloque D2 (Pase 4). No cambió nada.'; end if;
end
$guarda$;

-- ===== T10 · sql/post-junta-3/70-reportes-pdf-rollback.sql (sha256 a54f46dee14c) =====
-- ============================================================================
-- Rollback de sql/post-junta-3/70-reportes-pdf.sql
-- Solo quita las 3 funciones (no hay tablas ni datos). La pantalla
-- /grupo/reportes muestra "todavía no está disponible" si faltan.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

drop function if exists public.reporte_pdf_semana(uuid, date);
drop function if exists public.reporte_pdf_noche(uuid, date);
drop function if exists public.reporte_pdf_autorizar(uuid);

-- (commit propio del archivo: lo pone el bloque)

-- ===== T9 · sql/post-junta-3/60-whatsapp-plantillas-rollback.sql (sha256 2490674ec581) =====
-- Rollback de sql/post-junta-3/60-whatsapp-plantillas.sql: quita las
-- plantillas de WhatsApp por antro y la lista de la noche para mensajes.
-- OJO: borra los textos propios de todos los antros y su bitácora (los de
-- fábrica viven en el código). Si hay que conservarlos, respaldarlos antes.
-- Va ANTES del rollback de 40-lista-negra.sql.
-- (begin propio del archivo: lo pone el bloque)
drop function if exists public.clientes_noche(uuid, int);
drop function if exists public.whatsapp_reserva(uuid);
drop function if exists public._clientes_estado(uuid, uuid, date, text, text);
drop function if exists public.whatsapp_plantilla_guardar(uuid, text, text);
drop function if exists public.whatsapp_plantillas(uuid);
drop function if exists public._whatsapp_trabaja(uuid);
drop table if exists public.whatsapp_plantillas_cambios;
drop table if exists public.club_whatsapp_plantillas;
-- (commit propio del archivo: lo pone el bloque)

-- ===== T8 · sql/post-junta-3/50-para-clubes-rollback.sql (sha256 f4b6fbe5375e) =====
-- Rollback de sql/post-junta-3/50-para-clubes.sql: quita las banderas de
-- plataforma, el formulario de contacto de /para-clubes y su bitácora.
-- NO toca public.ip_cliente() (es de sql/post-junta-3/02-ip-cliente.sql).
-- ANTES de correrlo con datos reales: exportar contactos_clubes (trae
-- nombres, correos y teléfonos de antros interesados) y para_clubes_bitacora.
-- La página /para-clubes da 404 sin estas funciones (no truena) y la tarea
-- diaria solo anota que falta contacto_intentos_limpiar.
-- (begin propio del archivo: lo pone el bloque)
drop function if exists public.contacto_club_borrar(uuid);
drop function if exists public.contacto_club_marcar(uuid, text);
drop function if exists public.contactos_clubes_conteo();
drop function if exists public.contactos_clubes_admin(text, integer, integer);
drop function if exists public.para_clubes_contacto_enviar(text, text, text, text, text, text, text, text);
drop function if exists public.contacto_intentos_limpiar();
drop function if exists public.contacto_huella(text);
drop table if exists public.contacto_intentos;
drop table if exists public.contacto_sal;
drop table if exists public.contactos_clubes;
drop function if exists public.plataforma_banderas_estado();
drop function if exists public.plataforma_bandera_cambiar(text, boolean);
drop function if exists public.para_clubes_activa();
drop table if exists public.para_clubes_bitacora;
drop table if exists public.plataforma_banderas;
-- (commit propio del archivo: lo pone el bloque)

-- ===== T7 · sql/post-junta-3/40-lista-negra-rollback.sql (sha256 6191f44efcb0) =====
-- Rollback de sql/post-junta-3/40-lista-negra.sql: quita la lista negra y la
-- política de no-show (trigger nuevo de reservations, funciones y tablas).
-- OJO: borra los bloqueos, la política y la bitácora de todos los antros.
-- Si hay datos que conservar, respaldarlos antes (docs/respaldos.md).
-- Si ya se aplicó 60-whatsapp-plantillas.sql, correr antes su rollback
-- (clientes_noche usa las funciones de aquí).
-- (begin propio del archivo: lo pone el bloque)
drop trigger if exists reservations_lista_negra_cambio on public.reservations;
drop trigger if exists reservations_lista_negra on public.reservations;
drop function if exists public.reservations_lista_negra();

drop function if exists public.lista_negra_tachar(uuid);
drop function if exists public.lista_negra_aviso(uuid, text);
drop function if exists public.lista_negra_historial(uuid, int);
drop function if exists public.lista_negra_noshows(uuid);
drop function if exists public.lista_negra_ver_telefono(uuid, uuid);
drop function if exists public.lista_negra_bloqueos(uuid, boolean);
drop function if exists public.lista_negra_desbloquear(uuid, uuid, uuid, text);
drop function if exists public.lista_negra_bloquear(uuid, text, uuid, text, int, text);
drop function if exists public.lista_negra_politica_guardar(uuid, int, int, int);
drop function if exists public.lista_negra_politica(uuid);
drop function if exists public._lista_negra_exigir(uuid);
drop function if exists public._lista_negra_manual(uuid, text, uuid);
drop function if exists public._lista_negra_auto(uuid, text);
drop function if exists public._lista_negra_noshows(uuid, date, text);
drop function if exists public._lista_negra_politica(uuid);
drop function if exists public._lista_negra_ve_avisos(uuid);
drop function if exists public._lista_negra_gestiona(uuid);
drop function if exists public._lista_negra_mascara(text);
drop index if exists public.reservations_club_tel_fecha;
drop function if exists public.lista_negra_tel(text);

-- Los triggers "nada se borra" impedirían el drop de filas, no el de la
-- tabla: drop table no dispara triggers de fila.
drop table if exists public.lista_negra_eventos;
drop table if exists public.club_noshow_politica;
drop table if exists public.club_bloqueos;
drop function if exists public.lista_negra_sin_borrar();
-- (commit propio del archivo: lo pone el bloque)

commit;
