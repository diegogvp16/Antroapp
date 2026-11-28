-- ============================================================================
-- AntroApp — Rollback de sql/post-junta-6/40-retencion.sql
-- Deja el esquema como antes: quita las funciones y tablas de retención y
-- regresa lista_negra_sin_borrar a la versión de sql/post-junta-3/40.
--
-- OJO: las bajas ya hechas NO se deshacen (los datos anonimizados no
-- vuelven) y su bitácora (cliente_bajas, retencion_ejecuciones) se pierde
-- con el rollback. Si ya hubo bajas en producción, respaldar antes esas dos
-- tablas (solo traen conteos, folio y fechas).
-- ============================================================================
begin;

drop function if exists public.retencion_purgar(boolean);
drop function if exists public.retencion_plazo_fijar(text, integer);
drop function if exists public.cliente_baja(text, text, text[], text, boolean, boolean);
drop table if exists public.cliente_bajas;
drop table if exists public.retencion_ejecuciones;
drop table if exists public.retencion_plazos;

-- Versión original (sql/post-junta-3/40-lista-negra.sql), sin el modo anonimizar.
create or replace function public.lista_negra_sin_borrar()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_old    jsonb;
  v_new    jsonb;
  v_tachar boolean;
begin
  if current_user = 'postgres' and current_setting('antroapp.borrado_pruebas', true) = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'DELETE' then
    -- Cascada desde clubs: cuando corre, el antro ya se borró.
    if not exists (select 1 from public.clubs c where c.id = old.club_id) then
      return old;
    end if;
    raise exception 'En la lista negra nada se borra: se desbloquea con motivo (%)', tg_table_name;
  end if;
  if tg_op = 'TRUNCATE' then
    raise exception 'En la lista negra nada se borra: se desbloquea con motivo (%)', tg_table_name;
  end if;

  v_old := to_jsonb(old);
  v_new := to_jsonb(new);
  v_tachar := coalesce(current_setting('antroapp.tachado', true) = 'on', false);
  if tg_table_name = 'lista_negra_eventos' then
    if v_tachar and (v_new - array['hecho_por', 'detalle']) = (v_old - array['hecho_por', 'detalle'])
       and (new.detalle - 'motivo') = (old.detalle - 'motivo')
       and coalesce(new.detalle ->> 'motivo', '[tachado]') = '[tachado]'
       and new.hecho_por is not distinct from old.hecho_por then
      return new;
    end if;
    if (v_new - 'hecho_por') is distinct from (v_old - 'hecho_por')
       or (new.hecho_por is not null and new.hecho_por is distinct from old.hecho_por) then
      raise exception 'La bitácora de la lista negra no se modifica';
    end if;
    return new;
  end if;

  -- club_bloqueos. Tachado: motivo y motivo de desbloqueo a «[tachado]»,
  -- nombre a NULL; nada más.
  if v_tachar then
    if (new.motivo is distinct from old.motivo and new.motivo <> '[tachado]')
       or (new.motivo_desbloqueo is distinct from old.motivo_desbloqueo and new.motivo_desbloqueo is distinct from '[tachado]')
       or (new.nombre is distinct from old.nombre and new.nombre is not null) then
      raise exception 'Solo se puede tachar';
    end if;
    v_old := v_old - array['motivo', 'motivo_desbloqueo', 'nombre'];
    v_new := v_new - array['motivo', 'motivo_desbloqueo', 'nombre'];
  end if;
  if (v_new - array['bloqueado_por', 'desbloqueado_por', 'cliente_id', 'desbloqueado_en', 'motivo_desbloqueo'])
       is distinct from (v_old - array['bloqueado_por', 'desbloqueado_por', 'cliente_id', 'desbloqueado_en', 'motivo_desbloqueo'])
     or (new.bloqueado_por is not null and new.bloqueado_por is distinct from old.bloqueado_por)
     or (new.cliente_id is not null and new.cliente_id is distinct from old.cliente_id) then
    raise exception 'Un bloqueo no se edita: se desbloquea con motivo y se crea otro';
  end if;
  if old.desbloqueado_en is not null then
    if new.desbloqueado_en is distinct from old.desbloqueado_en
       or (new.motivo_desbloqueo is distinct from old.motivo_desbloqueo and not v_tachar)
       or (new.desbloqueado_por is not null and new.desbloqueado_por is distinct from old.desbloqueado_por) then
      raise exception 'Ese bloqueo ya se cerró';
    end if;
  end if;
  return new;
end;
$$;

commit;
