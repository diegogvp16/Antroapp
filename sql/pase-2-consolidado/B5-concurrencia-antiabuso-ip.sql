-- ============================================================================
-- AntroApp — Pase 2 consolidado, bloque B5 (5 de 9): concurrencia-antiabuso-ip
-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un
-- archivo de abajo, se regenera y se vuelve a ensayar en dev.
-- Contiene, en este orden (pasos de docs/pase-2.md):
--   Q6    sql/post-junta-2/65-concurrencia-puerta-cobro.sql
--   Q7    sql/post-junta-2/67-club-photos-listar.sql
--   Q8    sql/post-junta-2/68-un-antro-por-dueno-candado.sql
--   Q9    sql/post-junta-2/72-reservas-antiabuso.sql
--   Q10   sql/post-junta-2/66-reservas-antiabuso-concurrencia.sql
--   Q10b  sql/post-junta-3/02-ip-cliente.sql
-- Rollback: sql/pase-2-consolidado/B5-concurrencia-antiabuso-ip-rollback.sql
-- Antes de aplicar, la guarda revisa que esté el bloque anterior y que este no
-- se haya aplicado ya.
-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.
-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.
-- Esperado: «Success. No rows returned». Verificación (solo lectura):
--   sql/pase-2-consolidado/00-estado.sql, o node scripts/pase-verificar.mjs --pase=2
-- ============================================================================

begin;

do $guarda$
begin
  if not coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'rp_es_del_club')), false) then raise exception 'Falta el bloque B4. No se aplicó nada del bloque B5.'; end if;
  if coalesce((exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'ip_cliente')), false) then raise exception 'El bloque B5 ya está aplicado. No se repite (no cambió nada).'; end if;
end
$guarda$;

-- ===== Q6 · sql/post-junta-2/65-concurrencia-puerta-cobro.sql (sha256 78e8009f96aa) =====
-- ============================================================================
-- AntroApp — C5 (noche 3): puerta y cobro idempotentes también en paralelo
-- Fecha: 2026-11-25. Rollback: sql/post-junta-2/65-concurrencia-puerta-cobro-rollback.sql
-- Prueba (dev): node scripts/dev/probar-concurrencia-noche3.mjs
--
-- Encontrado con scripts/dev/probar-concurrencia-noche3.mjs (sesiones reales,
-- peticiones a la vez):
--
-- 1) puerta_confirmar_entrada: dos staff confirman la misma reserva a la vez.
--    La entrada se registraba una sola vez (el "for update" de
--    puerta_reserva_para_escribir ya serializa), pero el segundo recibía
--    "Primero escanea el QR", que es falso y confunde en la puerta. Ahora
--    recibe "Esta reserva ya entró a las HH:MM." (hora del antro). Lo mismo
--    en puerta_escanear, que ya decía "Esta reserva ya entró" y ahora
--    agrega la hora.
--
-- 2) caja_registrar_pago: la clave de idempotencia se buscaba ANTES de
--    bloquear la mesa. Con el mismo cobro enviado varias veces a la vez (mala
--    señal + reintento), todos pasaban esa búsqueda sin ver nada, esperaban
--    el candado de la mesa y, al entrar, el primero cobraba y los demás
--    tronaban con "El saldo de la mesa cambió" (el saldo ya incluía su propio
--    cobro). No se cobraba doble, pero el staff veía un error por un cobro
--    que sí entró y podía volver a cobrarlo con otra clave. Ahora la clave se
--    busca otra vez ya con la mesa bloqueada: el reintento devuelve el mismo
--    cobro, sin error. La búsqueda previa (sin candado) se queda para que el
--    reintento tardío con la mesa ya cerrada siga funcionando.
--
-- Sin cambios de firma ni de permisos: create or replace conserva los GRANT
-- y al final se dejan explícitos (solo authenticated, ni public ni anon).
-- caja_registrar_pago va en un bloque "do" porque tiene dos versiones
-- (con o sin la fase 2); se corrige la que exista.
-- Orden en producción: después del SQL del pase 1/2 (noche2:
-- 2026-11-21-caja-idempotencia.sql) y, si se pasa, después de la fase 2 (P11).
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

create or replace function public.puerta_escanear(p_qr text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_id uuid;
  v_res public.reservations%rowtype;
  v_zona text;
begin
  select id into v_id from public.reservations where qr_code = trim(p_qr);
  if v_id is null then
    raise exception 'Reserva no encontrada en tu antro';
  end if;
  v_res := public.puerta_reserva_para_escribir(v_id);

  if coalesce(v_res.puerta_estado, case when v_res.status = 'usada' then 'entro' end)
     is not distinct from 'entro' then
    select c.zona_horaria into v_zona from public.clubs c where c.id = v_res.club_id;
    raise exception 'Esta reserva ya entró%.',
      coalesce(' a las ' || to_char(v_res.entrada_en at time zone coalesce(v_zona, 'America/Mexico_City'), 'HH24:MI'), '');
  end if;

  if v_res.puerta_estado is null then
    update public.reservations
    set puerta_estado = 'en_puerta', en_puerta_en = now(), en_puerta_por = auth.uid()
    where id = v_res.id
    returning * into v_res;
    perform public.caja_evento(v_res.club_id, null, null, 'puerta_escanear',
      jsonb_build_object('reservation_id', v_res.id));
  end if;

  return jsonb_build_object(
    'reservation_id', v_res.id,
    'cliente_nombre', v_res.cliente_nombre,
    'personas', v_res.personas,
    'source', v_res.source,
    'rp_nombre', (select p.nombre from public.profiles p where p.id = v_res.rp_id),
    'puerta_estado', v_res.puerta_estado);
end;
$function$;

create or replace function public.puerta_confirmar_entrada(p_reservation_id uuid)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_res public.reservations%rowtype;
  v_zona text;
begin
  -- Bloquea la reserva ("for update"): dos confirmaciones a la vez se
  -- forman, y la segunda ya ve la entrada de la primera.
  v_res := public.puerta_reserva_para_escribir(p_reservation_id);
  if coalesce(v_res.puerta_estado, case when v_res.status = 'usada' then 'entro' end)
     is not distinct from 'entro' then
    select c.zona_horaria into v_zona from public.clubs c where c.id = v_res.club_id;
    raise exception 'Esta reserva ya entró%.',
      coalesce(' a las ' || to_char(v_res.entrada_en at time zone coalesce(v_zona, 'America/Mexico_City'), 'HH24:MI'), '');
  end if;
  if v_res.puerta_estado is distinct from 'en_puerta' then
    raise exception 'Primero escanea el QR';
  end if;

  update public.reservations
  set puerta_estado = 'entro',
      status = 'usada',
      entrada_en = now(),
      entrada_por = auth.uid(),
      llegada_tarde = public.puerta_es_tarde(v_res.club_id, v_res.fecha, now())
  where id = v_res.id;

  perform public.caja_evento(v_res.club_id, null, null, 'puerta_confirmar_entrada',
    jsonb_build_object('reservation_id', v_res.id));
end;
$function$;


-- caja_registrar_pago existe en dos versiones según si se pasó la fase 2
-- (sql/fase2/2026-11-21-inventario-propinas.sql, que agrega p_propina_centavos
-- y la columna caja_pagos.propina_centavos). Se corrige la que haya.
-- OJO: si la fase 2 se pasa DESPUÉS de este archivo, su create function
-- vuelve a poner la versión sin el arreglo: hay que correr este 65 otra vez.
do $bloque$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'caja_pagos' and column_name = 'propina_centavos') then
    execute $f8$
create or replace function public.caja_registrar_pago(p_sesion_id uuid, p_cuenta_id uuid, p_metodo text, p_monto_centavos bigint, p_referencia text default null::text, p_clave uuid default null::uuid, p_saldo_esperado bigint default null::bigint, p_propina_centavos bigint default 0)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_sesion public.mesa_sesiones%rowtype;
  v_previo public.caja_pagos%rowtype;
  v_t record;
  v_saldo bigint;
  v_id uuid;
  v_vuelta int;
begin
  -- La clave se busca dos veces: antes del candado (reintento tardío con la
  -- mesa ya cerrada) y otra vez con la mesa bloqueada (el mismo cobro
  -- enviado varias veces a la vez: el primero entra y los demás, al pasar el
  -- candado, ya lo ven y devuelven el mismo, en vez de "el saldo cambió").
  for v_vuelta in 1..2 loop
    if v_vuelta = 2 then
      v_sesion := public.caja_sesion_para_escribir(p_sesion_id, 'abierta');
    end if;
    if p_clave is not null then
      select * into v_previo from public.caja_pagos
      where registrado_por = auth.uid() and clave_cliente = p_clave;
      if found then
        if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
           or v_previo.metodo is distinct from p_metodo or v_previo.propina_centavos is distinct from coalesce(p_propina_centavos, 0) then
          raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
        end if;
        return v_previo.id;
      end if;
    end if;
  end loop;

  if not coalesce(public.caja_tiene_permiso(v_sesion.club_id, 'cobrar'), false) then
    raise exception 'No tienes permiso para cobrar';
  end if;
  if p_metodo is null or p_metodo not in ('efectivo', 'tarjeta', 'otro') then
    raise exception 'Método de pago inválido';
  end if;
  if p_monto_centavos is null or p_monto_centavos < 1 or p_monto_centavos > 100000000 then
    raise exception 'Monto inválido';
  end if;
  if coalesce(p_propina_centavos, 0) < 0 or coalesce(p_propina_centavos, 0) > 100000000 then
    raise exception 'Propina inválida';
  end if;
  if p_cuenta_id is not null
     and not exists (select 1 from public.mesa_cuentas where id = p_cuenta_id and sesion_id = p_sesion_id) then
    raise exception 'La cuenta no es de esta mesa';
  end if;

  if p_saldo_esperado is not null then
    select * into v_t from public.caja_totales_sesion(p_sesion_id);
    v_saldo := v_t.registrado - (v_t.efectivo + v_t.tarjeta + v_t.otro);
    if v_saldo <> p_saldo_esperado then
      raise exception 'El saldo de la mesa cambió mientras cobrabas (ahora es $%). Revisa y vuelve a cobrar.',
        to_char(v_saldo / 100.0, 'FM999,999,990.00');
    end if;
  end if;

  begin
    insert into public.caja_pagos (club_id, noche_id, sesion_id, cuenta_id, metodo, monto_centavos, referencia,
                                   registrado_por, clave_cliente, propina_centavos)
    values (v_sesion.club_id, v_sesion.noche_id, v_sesion.id, p_cuenta_id, p_metodo, p_monto_centavos,
            nullif(trim(p_referencia), ''), auth.uid(), p_clave, coalesce(p_propina_centavos, 0))
    returning id into v_id;
  exception when unique_violation then
    -- La misma clave ya usada (en otra mesa o con otros datos): no se cobra.
    select * into v_previo from public.caja_pagos
    where registrado_por = auth.uid() and clave_cliente = p_clave;
    if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
       or v_previo.metodo is distinct from p_metodo or v_previo.propina_centavos is distinct from coalesce(p_propina_centavos, 0) then
      raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
    end if;
    return v_previo.id;
  end;
  return v_id;
end;
$function$
$f8$;
    execute 'revoke all on function public.caja_registrar_pago(uuid, uuid, text, bigint, text, uuid, bigint, bigint) from public, anon';
    execute 'grant execute on function public.caja_registrar_pago(uuid, uuid, text, bigint, text, uuid, bigint, bigint) to authenticated';
  else
    execute $f7$
create or replace function public.caja_registrar_pago(
  p_sesion_id uuid, p_cuenta_id uuid, p_metodo text, p_monto_centavos bigint, p_referencia text default null,
  p_clave uuid default null, p_saldo_esperado bigint default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_sesion public.mesa_sesiones%rowtype;
  v_previo public.caja_pagos%rowtype;
  v_t record;
  v_saldo bigint;
  v_id uuid;
  v_vuelta int;
begin
  -- La clave se busca dos veces: antes del candado (reintento tardío con la
  -- mesa ya cerrada) y otra vez con la mesa bloqueada (el mismo cobro
  -- enviado varias veces a la vez: el primero entra y los demás, al pasar el
  -- candado, ya lo ven y devuelven el mismo, en vez de "el saldo cambió").
  for v_vuelta in 1..2 loop
    if v_vuelta = 2 then
      v_sesion := public.caja_sesion_para_escribir(p_sesion_id, 'abierta');
    end if;
    if p_clave is not null then
      select * into v_previo from public.caja_pagos
      where registrado_por = auth.uid() and clave_cliente = p_clave;
      if found then
        if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
           or v_previo.metodo is distinct from p_metodo then
          raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
        end if;
        return v_previo.id;
      end if;
    end if;
  end loop;

  if not coalesce(public.caja_tiene_permiso(v_sesion.club_id, 'cobrar'), false) then
    raise exception 'No tienes permiso para cobrar';
  end if;
  if p_metodo is null or p_metodo not in ('efectivo', 'tarjeta', 'otro') then
    raise exception 'Método de pago inválido';
  end if;
  if p_monto_centavos is null or p_monto_centavos < 1 or p_monto_centavos > 100000000 then
    raise exception 'Monto inválido';
  end if;
  if p_cuenta_id is not null
     and not exists (select 1 from public.mesa_cuentas where id = p_cuenta_id and sesion_id = p_sesion_id) then
    raise exception 'La cuenta no es de esta mesa';
  end if;

  if p_saldo_esperado is not null then
    select * into v_t from public.caja_totales_sesion(p_sesion_id);
    v_saldo := v_t.registrado - (v_t.efectivo + v_t.tarjeta + v_t.otro);
    if v_saldo <> p_saldo_esperado then
      raise exception 'El saldo de la mesa cambió mientras cobrabas (ahora es $%). Revisa y vuelve a cobrar.',
        to_char(v_saldo / 100.0, 'FM999,999,990.00');
    end if;
  end if;

  begin
    insert into public.caja_pagos (club_id, noche_id, sesion_id, cuenta_id, metodo, monto_centavos, referencia,
                                   registrado_por, clave_cliente)
    values (v_sesion.club_id, v_sesion.noche_id, v_sesion.id, p_cuenta_id, p_metodo, p_monto_centavos,
            nullif(trim(p_referencia), ''), auth.uid(), p_clave)
    returning id into v_id;
  exception when unique_violation then
    select * into v_previo from public.caja_pagos
    where registrado_por = auth.uid() and clave_cliente = p_clave;
    if v_previo.sesion_id is distinct from p_sesion_id or v_previo.monto_centavos is distinct from p_monto_centavos
       or v_previo.metodo is distinct from p_metodo then
      raise exception 'Ese cobro ya se había guardado con otros datos. Revisa los cobros de la mesa.';
    end if;
    return v_previo.id;
  end;
  return v_id;
end;
$function$
$f7$;
    execute 'revoke all on function public.caja_registrar_pago(uuid, uuid, text, bigint, text, uuid, bigint) from public, anon';
    execute 'grant execute on function public.caja_registrar_pago(uuid, uuid, text, bigint, text, uuid, bigint) to authenticated';
  end if;
end
$bloque$;

revoke all on function public.puerta_escanear(text) from public, anon;
grant execute on function public.puerta_escanear(text) to authenticated;
revoke all on function public.puerta_confirmar_entrada(uuid) from public, anon;
grant execute on function public.puerta_confirmar_entrada(uuid) to authenticated;

-- (commit propio del archivo: lo pone el bloque)

-- ===== Q7 · sql/post-junta-2/67-club-photos-listar.sql (sha256 a6d75f3162e6) =====
-- ============================================================================
-- AntroApp — club-photos: nadie lista ni lee por la API las carpetas de un
-- antro que no puede ver
-- Fecha: 2026-11-25 (rama c-rls, corrección de la revisión del carril)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/auditoria-rls.mjs). En producción NO.
-- Rollback: sql/post-junta-2/67-club-photos-listar-rollback.sql
-- Requiere: public.puede_ver_club(uuid) (sql/2026-11-20-caja-por-mesa.sql,
-- ya en producción desde el pase 1).
--
-- Hallazgo (también en PRODUCCIÓN: sql/esquema/esquema-prod.sql tiene la
-- permisiva club_photos_storage_select_public con
-- using (bucket_id = 'club-photos') para public): el ANÓNIMO lista el bucket
-- completo con storage.from('club-photos').list(''). Ve las carpetas, que son
-- el id del antro, también de antros NO publicados (borradores como Panic
-- Room), y dentro de ellas los nombres de las fotos, que llevan el nombre
-- original del archivo. Lo mismo un cliente o el dueño de otro antro. Probado
-- en dev: 4 carpetas, 2 de antros no publicados, con sus archivos.
--
-- Arreglo: una RESTRICTIVA de SELECT (se aplica con AND sobre la permisiva
-- abierta) para club-photos: pasa el admin, o la carpeta es de un antro que
-- quien llama puede ver (puede_ver_club: publicado, o su dueño, dueño de su
-- grupo, su staff/RPs). Una ruta sin carpeta de antro (archivo suelto en la
-- raíz) solo la ve el admin.
--
-- Lo que NO cambia:
--  * La galería: las URL públicas (/storage/v1/object/public/…) no pasan por
--    RLS. El catálogo y la ficha siguen mostrando las fotos.
--  * El dueño sigue subiendo y borrando: la carpeta es de su antro, así que
--    la fila nueva pasa este SELECT (el upload la regresa con RETURNING) y el
--    borrado la encuentra.
--  * verificacion-docs no se toca (bucket_id <> 'club-photos').
-- La subconsulta no depende de la fila: Postgres la calcula una vez por
-- consulta (un conjunto con los antros visibles), no una vez por archivo.
-- ============================================================================

create policy club_photos_restrictiva_select on storage.objects
  as restrictive for select to public
  using (
    bucket_id <> 'club-photos'
    or coalesce((select public.current_role_name()) = 'admin', false)
    or coalesce((storage.foldername(name))[1] in (
         select c.id::text from public.clubs c where public.puede_ver_club(c.id)
       ), false)
  );

-- ===== Q8 · sql/post-junta-2/68-un-antro-por-dueno-candado.sql (sha256 ad092e42b4d6) =====
-- ============================================================================
-- AntroApp — "Un dueño, un antro" con candado (dos altas a la vez)
-- Fecha: 2026-11-25 (rama c-rls, corrección de la revisión del carril)
-- Estado: APLICADO Y PROBADO EN DEV (scripts/dev/probar-concurrencia-noche3.mjs,
-- caso 6). En producción NO.
-- Rollback: sql/post-junta-2/68-un-antro-por-dueno-candado-rollback.sql
-- Requiere: sql/post-junta-2/62-clubs-dueno-valido.sql (dueno_tiene_club()).
--
-- Hallazgo: el 62 revisa "un dueño, un antro" con una lectura en el WITH
-- CHECK de "clubs insert dueno o admin" (dueno_tiene_club()), sin candado ni
-- índice único. Dos INSERT del mismo dueño a la vez no ven la fila del otro
-- (aún sin confirmar) y pasan los dos: quedan dos antros y /dueno/panel se
-- rompe (deuda 6). Probado en dev con una carrera forzada (dos transacciones
-- abiertas con el JWT del mismo dueño): las dos entraban.
--
-- Arreglo: trigger BEFORE INSERT en clubs que, para una sesión de la API
-- (current_user = authenticated) que no es admin, toma un candado por dueño
-- (pg_advisory_xact_lock) y vuelve a contar ya con el candado. La segunda
-- alta espera a que la primera confirme y entonces ve su antro y se rechaza
-- con un aviso (P0001). Si la primera se deshace, la segunda pasa.
--
-- Alcance, igual que la política del 62 (que solo aplica por la API):
--  * El admin no pasa por el candado (da de alta los antros de un grupo).
--  * Las funciones SECURITY DEFINER (_admin_alta_club_base) y la service role
--    corren como postgres / service_role: no pasan por el candado.
-- La función del trigger es SECURITY INVOKER a propósito: así current_user
-- dice si la llamada viene de la API o de una función de la base.
-- No es un índice único: con uno, el admin tampoco podría darle a un dueño
-- un segundo antro (DECISIÓN 1 para Diego en docs/post-junta-2/c-rls.md).
-- ============================================================================

create or replace function public.clubs_un_antro_por_dueno()
 returns trigger
 language plpgsql
 set search_path to ''
as $function$
begin
  if current_user <> 'authenticated' or new.dueno_id is null
     or coalesce(public.current_role_name() = 'admin', false) then
    return new;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('club_dueno|' || new.dueno_id::text, 0));
  -- Con el candado, una lectura nueva ya ve el antro que la otra alta confirmó.
  if coalesce(public.dueno_tiene_club(), false) then
    raise exception 'Ya tienes un antro registrado. Para sumar otro, pídelo al equipo de AntroApp.'
      using errcode = 'P0001';
  end if;
  return new;
end;
$function$;
revoke all on function public.clubs_un_antro_por_dueno() from public, anon;
grant execute on function public.clubs_un_antro_por_dueno() to authenticated, service_role;

drop trigger if exists clubs_un_antro_por_dueno on public.clubs;
create trigger clubs_un_antro_por_dueno
  before insert on public.clubs
  for each row execute function public.clubs_un_antro_por_dueno();

-- ===== Q9 · sql/post-junta-2/72-reservas-antiabuso.sql (sha256 d7a4a6aaa250) =====
-- ============================================================================
-- AntroApp — C3 (noche 3): reservas sin cuenta con límites y validación en la base
-- Fecha: 2026-11-25. Rollback: sql/post-junta-2/72-reservas-antiabuso-rollback.sql
-- Prueba (dev): node scripts/dev/probar-reservas-antiabuso.mjs
--
-- La reserva sin cuenta la inserta el navegador directo en Supabase con la
-- anon key (pública), así que la ruta de la app no puede ponerle límites: van
-- en la base. Hasta hoy la política reservations_insert_anonimo cuidaba la
-- forma (orgánica, pendiente, sin RP ni consumo, 1–20 personas, de hoy en
-- adelante) pero:
--   - no había límite: un script llenaba de reservas falsas la puerta de un
--     antro (la lista de staff, la caja y los reportes);
--   - no revisaba que el antro estuviera publicado: se podía reservar en un
--     borrador oculto (p. ej. un negocio que aún no autoriza su alta);
--   - no había tope de fecha ni de largo de nombre y teléfono.
--
-- Este trigger, SOLO para el rol anon (las cuentas con sesión y la service
-- role no pasan por aquí), rechaza con un mensaje claro (P0001, la app lo
-- muestra tal cual):
--   - antro no publicado (verificado y con suscripción activa);
--   - fecha a más de 60 días de la noche operativa del antro;
--   - nombre fuera de 2–80 caracteres, teléfono sin 10–15 dígitos;
--   - más de 3 reservas del mismo teléfono en el mismo antro y la misma noche;
--   - más de 20 reservas sin cuenta desde la misma IP en una hora.
-- La IP sale del encabezado x-forwarded-for que el gateway de Supabase pone en
-- request.headers (el navegador no la puede falsificar: el gateway la
-- reescribe) y se guarda como sha256, no en claro. Si no viene IP, solo
-- aplican los demás límites.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

create table if not exists public.reserva_intentos (
  id bigint generated always as identity primary key,
  ip_hash text,
  club_id uuid not null,
  telefono_hash text not null,
  fecha date not null,
  creado_en timestamptz not null default now()
);
create index if not exists reserva_intentos_ip on public.reserva_intentos (ip_hash, creado_en) where ip_hash is not null;
create index if not exists reserva_intentos_tel on public.reserva_intentos (club_id, telefono_hash, fecha);

alter table public.reserva_intentos enable row level security;
-- Sin políticas: nadie la lee ni la escribe con sesión; solo el trigger
-- (SECURITY DEFINER) y la service role.
revoke all on table public.reserva_intentos from public, anon, authenticated;
grant all on table public.reserva_intentos to service_role;

create or replace function public.reservations_antiabuso_anon()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  -- Sin claims (SQL Editor, scripts como postgres) current_setting devuelve
  -- '' y ''::json truena: nullif lo vuelve NULL.
  v_rol text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::json ->> 'role', '');
  v_headers json;
  v_ip text;
  v_ip_hash text;
  v_tel text;
  v_tel_hash text;
  v_zona text;
  v_hoy date;
begin
  -- Solo el anónimo de la API. Con sesión, service role o postgres: sin cambios.
  if v_rol <> 'anon' then
    return new;
  end if;

  select c.zona_horaria into v_zona
    from public.clubs c
   where c.id = new.club_id
     and c.estado_verificacion = 'verificado'
     and c.suscripcion_activa;
  if v_zona is null then
    raise exception 'Este antro no está recibiendo reservas por ahora.' using errcode = 'P0001';
  end if;

  v_hoy := ((now() at time zone v_zona) - interval '8 hours')::date;
  if new.fecha > v_hoy + 60 then
    raise exception 'Solo se puede reservar hasta 60 días antes.' using errcode = 'P0001';
  end if;

  if new.cliente_nombre is null or char_length(btrim(new.cliente_nombre)) not between 2 and 80 then
    raise exception 'Escribe tu nombre (de 2 a 80 letras).' using errcode = 'P0001';
  end if;
  v_tel := regexp_replace(coalesce(new.cliente_telefono, ''), '\D', '', 'g');
  if char_length(v_tel) not between 10 and 15 then
    raise exception 'Escribe un teléfono de 10 dígitos.' using errcode = 'P0001';
  end if;
  v_tel_hash := encode(sha256(convert_to(right(v_tel, 10), 'UTF8')), 'hex');

  if (select count(*) from public.reserva_intentos r
       where r.club_id = new.club_id and r.telefono_hash = v_tel_hash and r.fecha = new.fecha) >= 3 then
    raise exception 'Ya hay varias reservas con este teléfono para esa noche en este antro.' using errcode = 'P0001';
  end if;

  begin
    v_headers := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    v_headers := null;
  end;
  v_ip := nullif(btrim(split_part(coalesce(v_headers ->> 'x-forwarded-for', v_headers ->> 'x-real-ip', ''), ',', 1)), '');
  if v_ip is not null then
    v_ip_hash := encode(sha256(convert_to('reserva:' || v_ip, 'UTF8')), 'hex');
    if (select count(*) from public.reserva_intentos r
         where r.ip_hash = v_ip_hash and r.creado_en > now() - interval '1 hour') >= 20 then
      raise exception 'Demasiadas reservas desde esta conexión. Intenta de nuevo en una hora.' using errcode = 'P0001';
    end if;
  end if;

  insert into public.reserva_intentos (ip_hash, club_id, telefono_hash, fecha)
  values (v_ip_hash, new.club_id, v_tel_hash, new.fecha);
  -- Limpieza: lo de más de 7 días ya no cuenta para ningún límite.
  delete from public.reserva_intentos where creado_en < now() - interval '7 days';

  return new;
end;
$$;

revoke all on function public.reservations_antiabuso_anon() from public, anon, authenticated;

drop trigger if exists reservations_antiabuso_anon on public.reservations;
create trigger reservations_antiabuso_anon
  before insert on public.reservations
  for each row execute function public.reservations_antiabuso_anon();

-- (commit propio del archivo: lo pone el bloque)

-- ===== Q10 · sql/post-junta-2/66-reservas-antiabuso-concurrencia.sql (sha256 09a6fa126d42) =====
-- ============================================================================
-- AntroApp — C5 (noche 3): topes de reservas sin cuenta también en paralelo
-- Fecha: 2026-11-25. Rollback: sql/post-junta-2/66-reservas-antiabuso-concurrencia-rollback.sql
-- Prueba (dev): node scripts/dev/probar-concurrencia-noche3.mjs (caso 2h)
-- VA DESPUÉS de sql/post-junta-2/72-reservas-antiabuso.sql (redefine su
-- función; sin el 72 se detiene con un error y no cambia nada).
--
-- El trigger del 72 contaba los intentos (3 por teléfono, antro y noche; 20
-- por IP en una hora) y luego insertaba el suyo, sin candado. Dos reservas
-- sin cuenta enviadas a la vez veían el mismo conteo y pasaban las dos: con
-- una ráfaga se rebasaba el tope (probado con dos transacciones abiertas: la
-- "4a" del mismo teléfono entraba). Ahora cada conteo va detrás de un candado
-- de transacción (pg_advisory_xact_lock) por teléfono+antro+noche y por IP:
-- la segunda espera a la primera y ya la cuenta. Solo afecta al anónimo (el
-- trigger sale antes para sesiones, service role y postgres); la espera es
-- de milisegundos y solo entre reservas del mismo teléfono o la misma IP.
-- Sin cambios de firma, GRANT ni trigger; el resto del cuerpo, idéntico al 72.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

do $$
begin
  if to_regprocedure('public.reservations_antiabuso_anon()') is null then
    raise exception 'Falta sql/post-junta-2/72-reservas-antiabuso.sql: aplícalo antes que este.';
  end if;
end
$$;

CREATE OR REPLACE FUNCTION public.reservations_antiabuso_anon()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  -- Sin claims (SQL Editor, scripts como postgres) current_setting devuelve
  -- '' y ''::json truena: nullif lo vuelve NULL.
  v_rol text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::json ->> 'role', '');
  v_headers json;
  v_ip text;
  v_ip_hash text;
  v_tel text;
  v_tel_hash text;
  v_zona text;
  v_hoy date;
begin
  -- Solo el anónimo de la API. Con sesión, service role o postgres: sin cambios.
  if v_rol <> 'anon' then
    return new;
  end if;

  select c.zona_horaria into v_zona
    from public.clubs c
   where c.id = new.club_id
     and c.estado_verificacion = 'verificado'
     and c.suscripcion_activa;
  if v_zona is null then
    raise exception 'Este antro no está recibiendo reservas por ahora.' using errcode = 'P0001';
  end if;

  v_hoy := ((now() at time zone v_zona) - interval '8 hours')::date;
  if new.fecha > v_hoy + 60 then
    raise exception 'Solo se puede reservar hasta 60 días antes.' using errcode = 'P0001';
  end if;

  if new.cliente_nombre is null or char_length(btrim(new.cliente_nombre)) not between 2 and 80 then
    raise exception 'Escribe tu nombre (de 2 a 80 letras).' using errcode = 'P0001';
  end if;
  v_tel := regexp_replace(coalesce(new.cliente_telefono, ''), '\D', '', 'g');
  if char_length(v_tel) not between 10 and 15 then
    raise exception 'Escribe un teléfono de 10 dígitos.' using errcode = 'P0001';
  end if;
  v_tel_hash := encode(sha256(convert_to(right(v_tel, 10), 'UTF8')), 'hex');
  -- Candado por teléfono, antro y noche (hasta que termine la transacción):
  -- dos reservas a la vez del mismo teléfono se forman, y la segunda ya
  -- cuenta la primera. Sin esto las dos veían el mismo conteo y pasaban.
  perform pg_advisory_xact_lock(hashtextextended('reserva_tel|' || new.club_id::text || '|' || v_tel_hash || '|' || new.fecha::text, 0));

  if (select count(*) from public.reserva_intentos r
       where r.club_id = new.club_id and r.telefono_hash = v_tel_hash and r.fecha = new.fecha) >= 3 then
    raise exception 'Ya hay varias reservas con este teléfono para esa noche en este antro.' using errcode = 'P0001';
  end if;

  begin
    v_headers := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    v_headers := null;
  end;
  v_ip := nullif(btrim(split_part(coalesce(v_headers ->> 'x-forwarded-for', v_headers ->> 'x-real-ip', ''), ',', 1)), '');
  if v_ip is not null then
    v_ip_hash := encode(sha256(convert_to('reserva:' || v_ip, 'UTF8')), 'hex');
    -- Igual para el tope por IP (siempre después del de teléfono: mismo orden
    -- en todas las transacciones, sin abrazos mortales).
    perform pg_advisory_xact_lock(hashtextextended('reserva_ip|' || v_ip_hash, 0));
    if (select count(*) from public.reserva_intentos r
         where r.ip_hash = v_ip_hash and r.creado_en > now() - interval '1 hour') >= 20 then
      raise exception 'Demasiadas reservas desde esta conexión. Intenta de nuevo en una hora.' using errcode = 'P0001';
    end if;
  end if;

  insert into public.reserva_intentos (ip_hash, club_id, telefono_hash, fecha)
  values (v_ip_hash, new.club_id, v_tel_hash, new.fecha);
  -- Limpieza: lo de más de 7 días ya no cuenta para ningún límite.
  delete from public.reserva_intentos where creado_en < now() - interval '7 days';

  return new;
end;
$function$
;

revoke all on function public.reservations_antiabuso_anon() from public, anon, authenticated;

-- (commit propio del archivo: lo pone el bloque)

-- ===== Q10b · sql/post-junta-3/02-ip-cliente.sql (sha256 bfd88df5c1c9) =====
-- ============================================================================
-- AntroApp — La IP de los topes anti-abuso ya no la decide quien llama
-- Fecha: 2026-11-27 (noche 4). Rollback: sql/post-junta-3/02-ip-cliente-rollback.sql
-- Prueba (dev): node scripts/dev/probar-ip-cliente.mjs
-- Requiere: sql/post-junta-2/72 y 66 (reservations_antiabuso_anon).
-- Orden: va CON EL PASE 2, como paso Q10b, justo después del Q10 (el 66).
--        Verificación y rollback: docs/pase-2.md, «Q10b».
--
-- Hallazgo (revisión del bloque 5, CONFIRMADO en dev): el gateway de Supabase
-- AGREGA la IP real al final de x-forwarded-for, después de lo que mande el
-- cliente. Con "X-Forwarded-For: 1.2.3.4" la base ve "1.2.3.4,<IP real>".
-- El 72/66 tomaba el PRIMER valor: cualquiera elegía su "IP" y se saltaba el
-- tope de 20 reservas sin cuenta por IP por hora (el comentario del 72 decía
-- que el navegador no la podía falsificar: era falso). cf-connecting-ip sí
-- trae la IP real (Cloudflare lo reescribe siempre).
--
-- Arreglo: public.ip_cliente() — cf-connecting-ip; si no viene, el ÚLTIMO
-- valor de x-forwarded-for (el que puso el proxy de confianza); si no,
-- x-real-ip. Solo caracteres de IP (0-9 a-f : .) y 45 como máximo; si no,
-- NULL (sin tope por IP, como antes sin encabezados). Lo usan los topes de
-- reservas sin cuenta (este archivo) y el formulario de /para-clubes (50).
-- reservations_antiabuso_anon queda idéntica a la del 66 salvo la línea de
-- la IP. Nada de lo que va después en el pase 2 (Q11 en adelante) la redefine.
-- ============================================================================
-- (begin propio del archivo: lo pone el bloque)

create function public.ip_cliente()
returns text
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_h   json;
  v_ip  text;
  v_xff text[];
begin
  begin
    v_h := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    return null;
  end;
  if v_h is null then
    return null;
  end if;
  v_ip := nullif(btrim(v_h ->> 'cf-connecting-ip'), '');
  if v_ip is null then
    v_xff := string_to_array(coalesce(v_h ->> 'x-forwarded-for', ''), ',');
    if array_length(v_xff, 1) is not null then
      v_ip := nullif(btrim(v_xff[array_length(v_xff, 1)]), '');
    end if;
  end if;
  if v_ip is null then
    v_ip := nullif(btrim(v_h ->> 'x-real-ip'), '');
  end if;
  if v_ip is null or char_length(v_ip) > 45 or v_ip !~ '^[0-9A-Fa-f:.]+$' then
    return null;
  end if;
  return lower(v_ip);
end;
$$;
-- Solo para otras funciones de la base (corren como su dueño).
revoke all on function public.ip_cliente() from public, anon, authenticated;
grant execute on function public.ip_cliente() to service_role;

CREATE OR REPLACE FUNCTION public.reservations_antiabuso_anon()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  -- Sin claims (SQL Editor, scripts como postgres) current_setting devuelve
  -- '' y ''::json truena: nullif lo vuelve NULL.
  v_rol text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::json ->> 'role', '');
  v_headers json;
  v_ip text;
  v_ip_hash text;
  v_tel text;
  v_tel_hash text;
  v_zona text;
  v_hoy date;
begin
  -- Solo el anónimo de la API. Con sesión, service role o postgres: sin cambios.
  if v_rol <> 'anon' then
    return new;
  end if;

  select c.zona_horaria into v_zona
    from public.clubs c
   where c.id = new.club_id
     and c.estado_verificacion = 'verificado'
     and c.suscripcion_activa;
  if v_zona is null then
    raise exception 'Este antro no está recibiendo reservas por ahora.' using errcode = 'P0001';
  end if;

  v_hoy := ((now() at time zone v_zona) - interval '8 hours')::date;
  if new.fecha > v_hoy + 60 then
    raise exception 'Solo se puede reservar hasta 60 días antes.' using errcode = 'P0001';
  end if;

  if new.cliente_nombre is null or char_length(btrim(new.cliente_nombre)) not between 2 and 80 then
    raise exception 'Escribe tu nombre (de 2 a 80 letras).' using errcode = 'P0001';
  end if;
  v_tel := regexp_replace(coalesce(new.cliente_telefono, ''), '\D', '', 'g');
  if char_length(v_tel) not between 10 and 15 then
    raise exception 'Escribe un teléfono de 10 dígitos.' using errcode = 'P0001';
  end if;
  v_tel_hash := encode(sha256(convert_to(right(v_tel, 10), 'UTF8')), 'hex');
  -- Candado por teléfono, antro y noche (hasta que termine la transacción):
  -- dos reservas a la vez del mismo teléfono se forman, y la segunda ya
  -- cuenta la primera. Sin esto las dos veían el mismo conteo y pasaban.
  perform pg_advisory_xact_lock(hashtextextended('reserva_tel|' || new.club_id::text || '|' || v_tel_hash || '|' || new.fecha::text, 0));

  if (select count(*) from public.reserva_intentos r
       where r.club_id = new.club_id and r.telefono_hash = v_tel_hash and r.fecha = new.fecha) >= 3 then
    raise exception 'Ya hay varias reservas con este teléfono para esa noche en este antro.' using errcode = 'P0001';
  end if;

  begin
    v_headers := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    v_headers := null;
  end;
  -- IP real: public.ip_cliente() (sql/post-junta-3/02). Antes se tomaba el PRIMER
  -- valor de x-forwarded-for, que lo escribe quien llama.
  v_ip := public.ip_cliente();
  if v_ip is not null then
    v_ip_hash := encode(sha256(convert_to('reserva:' || v_ip, 'UTF8')), 'hex');
    -- Igual para el tope por IP (siempre después del de teléfono: mismo orden
    -- en todas las transacciones, sin abrazos mortales).
    perform pg_advisory_xact_lock(hashtextextended('reserva_ip|' || v_ip_hash, 0));
    if (select count(*) from public.reserva_intentos r
         where r.ip_hash = v_ip_hash and r.creado_en > now() - interval '1 hour') >= 20 then
      raise exception 'Demasiadas reservas desde esta conexión. Intenta de nuevo en una hora.' using errcode = 'P0001';
    end if;
  end if;

  insert into public.reserva_intentos (ip_hash, club_id, telefono_hash, fecha)
  values (v_ip_hash, new.club_id, v_tel_hash, new.fecha);
  -- Limpieza: lo de más de 7 días ya no cuenta para ningún límite.
  delete from public.reserva_intentos where creado_en < now() - interval '7 days';

  return new;
end;
$function$
;

revoke all on function public.reservations_antiabuso_anon() from public, anon, authenticated;

-- (commit propio del archivo: lo pone el bloque)

commit;
