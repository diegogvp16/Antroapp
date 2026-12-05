-- ============================================================================
-- AntroApp — Pase 3 consolidado, bloque C5 (5 de 5): indices-de-carga
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-3.md):
--   T12b  sql/post-junta-4/10-indices-carga.sql
-- T12b: índices SIN «concurrently» (las tablas de hoy son chicas: el bloqueo dura
--   milisegundos). Aun así, pegar fuera del horario de operación del antro.
-- Rollback: sql/pase-3-consolidado/C5-indices-de-carga-rollback.sql
-- Antes de aplicar, la guarda revisa que esté el bloque anterior y que este no
-- se haya aplicado ya.
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-3-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=3
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'reporte_pdf_noche')), false) then raise exception 'Falta el bloque C3. No se aplicó nada del bloque C5.'; end if;
  if coalesce((to_regclass('public.commissions_created_at') is not null), false) then raise exception 'El bloque C5 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== T12b · sql/post-junta-4/10-indices-carga.sql (sha256 642bb78a1d44) =====
-- ============================================================================
-- AntroApp — post-junta-4, prueba de carga: políticas de reservas y
-- comisiones que se calculan UNA vez por consulta (no por fila) y un índice
-- para las comisiones del mes en el panel del admin.
-- Fecha: 2026-11-28. Versión DEV (todo en una transacción):
--   node scripts/db/aplicar-dev.mjs sql/post-junta-4/10-indices-carga.sql
-- Rollback: sql/post-junta-4/10-indices-carga-rollback.sql
-- Producción: sql/post-junta-4/10-indices-carga-prod.sql (el índice con
-- CONCURRENTLY) y su rollback 10-indices-carga-prod-rollback.sql.
-- Evidencia (EXPLAIN ANALYZE como cada rol) y medidas: docs/prueba-carga.md
--   node scripts/dev/probar-carga-noche.mjs explicar [--volumen-anio] [--con=<este archivo>]
--
-- 1) Políticas. Seis políticas de SELECT llaman current_role_name(),
--    current_club_id() o auth.uid() "sueltas". Así Postgres las ejecuta POR
--    CADA FILA que revisa (current_role_name() lee profiles y el JWT).
--    Medido en dev con una noche de 500 reservas y un año de historia:
--      - puerta (/staff/panel, reservas de la noche): 20 ms → 1.5 ms
--      - caja (reservas con entrada): 18 ms → 1.7 ms
--      - admin, reservas de 30 días: 207 ms → 5 ms
--      - admin, comisiones de 30 días: 233 ms → 15 ms (con el índice)
--      - gerente, comisiones de la semana: 43 ms → 5 ms
--    El costo viejo crece con las filas de la ventana (todas las de todos
--    los antros en el caso del admin): ~30 µs por reserva y ~65 µs por
--    comisión.
--    El arreglo es el que ya usan las demás políticas del proyecto
--    (profiles, caja, grupos): envolver la llamada en (select …) para que
--    Postgres la calcule una vez por consulta (InitPlan). Las tres funciones
--    son STABLE y solo dependen de auth.uid() y del JWT, que no cambian
--    dentro de una consulta: el resultado es el mismo para cada fila,
--    incluido NULL (cuenta sin perfil, dada de baja o con contraseña
--    temporal). No cambia quién ve qué. ALTER POLICY conserva nombre, tipo
--    (permisiva), comando y roles (authenticated); solo cambia USING.
-- 2) Índice. El panel del admin pide las comisiones de los últimos 30 días
--    de TODOS los antros (created_at >= …). Sin índice recorre la tabla
--    completa, que crece con cada cuadre. (Las reservas de 30 días ya usan
--    reservations_club_fecha; no hace falta otro índice.)
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

-- ---------- 1. Políticas ----------
alter policy reservations_select_admin on public.reservations
  using ((select public.current_role_name()) = 'admin'::text);

alter policy reservations_select_club_staff on public.reservations
  using (((select public.current_role_name()) = any (array['staff'::text, 'gerente'::text, 'dueno'::text]))
         and (club_id = (select public.current_club_id())));

alter policy reservations_select_cliente_own on public.reservations
  using (cliente_id = (select auth.uid()));

alter policy commissions_select_club_staff on public.commissions
  using (exists (
    select 1 from public.reservations r
    where r.id = commissions.reservation_id
      and ((((select public.current_role_name()) = any (array['staff'::text, 'gerente'::text, 'dueno'::text]))
            and (r.club_id = (select public.current_club_id())))
           or ((select public.current_role_name()) = 'admin'::text))));

alter policy commissions_select_rp_own on public.commissions
  using (rp_id = (select auth.uid()));

alter policy consumption_entries_select_club_staff on public.consumption_entries
  using (exists (
    select 1 from public.reservations r
    where r.id = consumption_entries.reservation_id
      and ((((select public.current_role_name()) = any (array['staff'::text, 'gerente'::text, 'dueno'::text]))
            and (r.club_id = (select public.current_club_id())))
           or ((select public.current_role_name()) = 'admin'::text))));

-- ---------- 2. Índice (panel del admin, comisiones de 30 días) ----------
create index if not exists commissions_created_at on public.commissions (created_at);

-- (commit propio del archivo: lo pone el bloque)

-- Verificación (6 políticas con "SELECT current_role_name()" / "SELECT auth.uid()" y 1 índice):
--   select tablename, policyname, qual from pg_policies
--    where schemaname = 'public' and policyname in ('reservations_select_admin', 'reservations_select_club_staff',
--          'reservations_select_cliente_own', 'commissions_select_club_staff', 'commissions_select_rp_own',
--          'consumption_entries_select_club_staff');
--   select indexname from pg_indexes where schemaname = 'public' and indexname = 'commissions_created_at';

commit;
