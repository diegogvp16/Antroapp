-- ============================================================================
-- Rollback de sql/post-junta-7/10-app-errores-contexto.sql.
--   node scripts/db/aplicar-dev.mjs sql/post-junta-7/10-app-errores-contexto-rollback.sql
-- Quita la columna (y el contexto ya guardado). /api/errores sigue
-- funcionando: guarda los avisos sin contexto, como antes.
-- ============================================================================
begin;

alter table public.app_errores drop column if exists contexto;

commit;
