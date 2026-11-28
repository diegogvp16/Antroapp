-- ============================================================================
-- Rollback de sql/post-junta-6/10-caja-incremental.sql (caja incremental).
--   node scripts/db/aplicar-dev.mjs sql/post-junta-6/10-caja-incremental-rollback.sql
-- Antes de correrlo en un entorno con la bandera NEXT_PUBLIC_CAJA_INCREMENTAL=1
-- prendida no pasa nada grave: la app detecta que falta la función
-- (PGRST202) y vuelve sola a la revisión de siempre (firma + descarga
-- completa). Deja las cinco tablas como estaban (sin version_tx).
-- ============================================================================
begin;

drop function if exists public.caja_cambios_noche(uuid, text);
drop function if exists public.caja_cambios_noche(uuid, bigint);

drop trigger if exists mesa_sesiones_version_tx on public.mesa_sesiones;
drop trigger if exists mesa_cuentas_version_tx on public.mesa_cuentas;
drop trigger if exists caja_consumos_version_tx on public.caja_consumos;
drop trigger if exists caja_pagos_version_tx on public.caja_pagos;
drop trigger if exists caja_cuadres_version_tx on public.caja_cuadres;
drop function if exists public.caja_marcar_version();

alter table public.mesa_sesiones drop column if exists version_tx;
alter table public.mesa_cuentas  drop column if exists version_tx;
alter table public.caja_consumos drop column if exists version_tx;
alter table public.caja_pagos    drop column if exists version_tx;
alter table public.caja_cuadres  drop column if exists version_tx;

commit;
