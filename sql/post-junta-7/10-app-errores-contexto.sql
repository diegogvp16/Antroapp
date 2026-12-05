-- ============================================================================
-- AntroApp — noche 8 (post-junta-7): contexto en app_errores.
-- Fecha: 2026-12-04. Rollback: sql/post-junta-7/10-app-errores-contexto-rollback.sql
--   node scripts/db/aplicar-dev.mjs sql/post-junta-7/10-app-errores-contexto.sql
-- Prueba (dev): node scripts/dev/probar-app-errores-contexto.mjs
--
-- Requiere: pase 1 (app_errores, sql/2026-11-20-estabilidad.sql).
-- Va en el pase que siga al 4. El código funciona con y sin esta columna:
-- /api/errores intenta guardar el contexto y, si la columna no existe
-- (PGRST204 / 42703), guarda el aviso como hoy.
--
-- Una columna jsonb con el contexto del error SIN datos personales (lo arma
-- lib/domain/contexto-error.ts con una lista cerrada de campos): versión del
-- deploy, entorno, rol y antro de quien estaba, x-vercel-id de la petición,
-- si estaba sin conexión, si era la app instalada y el ancho de pantalla.
-- Solo un objeto y de hasta 1 KB: nadie llena la tabla por aquí.
-- No cambia permisos: app_errores sigue legible solo por el admin (RLS) y la
-- escribe solo /api/errores con la service role.
-- ============================================================================
begin;

alter table public.app_errores
  add column contexto jsonb
  constraint app_errores_contexto_objeto
    check (contexto is null or (jsonb_typeof(contexto) = 'object' and pg_column_size(contexto) <= 1024));

comment on column public.app_errores.contexto is
  'Contexto sin datos personales (lib/domain/contexto-error.ts): version, entorno, rol, club_id, peticion, en_linea, instalada, ancho.';

commit;
