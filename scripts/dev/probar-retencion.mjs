// SOLO DEV. Pruebas de la baja de clientes y de la purga por plazos
// (sql/post-junta-6/40-retencion.sql, docs/retencion.md).
//
//   node scripts/dev/probar-retencion.mjs
//
// Todo corre en transacciones REPEATABLE READ que al final SE DESHACEN: las
// cuentas, reservas, bloqueos y demás filas de prueba (marca t_n7ret_) no
// quedan en dev, y la foto de la base no cambia aunque otros carriles
// escriban a la vez. No se toca la caja (no se puede borrar); el cuadre se
// compara antes y después dentro de la transacción.
//
// 1. Autorización: anónimo, cliente, RP, staff, gerente, dueño, cuenta sin
//    perfil, staff dado de baja, admin con contraseña temporal y service
//    role no pueden dar de baja ni fijar plazos; nadie fuera de la service
//    role purga de verdad; el admin solo ve la vista previa.
// 2. Baja por cuenta (Club Demo Dev, con caja): anonimiza todo lo personal del
//    cliente de prueba, borra su cuenta de Auth, el boleto viejo ya no abre;
//    nada de otros cambia; caja, cuadres, comisiones, nómina, /grupo, cierre
//    de la noche y panel del RP iguales al centavo; idempotente.
// 3. Baja por teléfono conservando bloqueos abiertos: solo reservas sin
//    cuenta de ese teléfono; su cuenta y lo demás de esa persona no cambian.
// 4. El candado de la lista negra sigue cerrado fuera de la baja.
// 5. Purga con plazos por defecto: no cambia NINGUNA fila de ninguna tabla.
// 6. Purga con plazos: solo lo vencido (filas de prueba de hace 3,100 días);
//    lo reciente y lo de otros, igual; idempotente.
// 7. Con la pimienta de la base activa (en una transacción revertida), la
//    baja encuentra y borra los topes de reserva de ese teléfono.
import { createHash, randomUUID } from "node:crypto";
import { conectarDevEscritura } from "../db/conexion.mjs";

const DEMO = "0de70000-0000-4000-8000-000000000001";
const TIJUANA = "0de70000-0000-4000-8000-000000000004";
const res = [];
const nota = (t, ok, d = "") => { res.push(ok); console.log(`${ok ? "OK   " : "FALLA"}  ${t}${d ? "  — " + d : ""}`); };
const db = await conectarDevEscritura();
const sha = (t) => createHash("sha256").update(t).digest("hex");
const rnd7 = () => String(Math.floor(Math.random() * 1e7)).padStart(7, "0");

const correos = ["dev_admin", "dev_dueno", "dev_gerente", "dev_staff", "dev_rp", "dev_cliente"];
const ids = Object.fromEntries((await db.q(
  `select split_part(u.email, '@', 1) as clave, u.id from auth.users u join public.profiles p on p.id = u.id
    where split_part(u.email, '@', 1) = any($1) and u.email like '%@example.com'`, [correos])).map((r) => [r.clave, r.id]));
for (const c of correos) if (!ids[c]) throw new Error(`falta la cuenta ${c}@example.com en dev`);
ids.sin_perfil = "11111111-2222-4333-8444-555555555555";

// ---------- Sesiones simuladas (rol + claims, como PostgREST) ----------
async function como(uid, fn, extra = {}) {
  await db.q("savepoint s");
  try {
    if (uid === "anon") {
      await db.q(`select set_config('request.jwt.claims', '{"role":"anon"}', true)`);
      await db.q("set local role anon");
    } else if (uid === "service_role") {
      await db.q(`select set_config('request.jwt.claims', '{"role":"service_role"}', true)`);
      await db.q("set local role service_role");
    } else {
      await db.q(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify({ sub: uid, role: "authenticated", ...extra })]);
      await db.q("set local role authenticated");
    }
    const r = await fn();
    await db.q("release savepoint s").catch(() => {});
    return r;
  } catch (e) {
    await db.q("rollback to savepoint s").catch(() => {});
    return { error: e.code ?? "?", mensaje: e.message };
  } finally {
    await db.q("reset role").catch(() => {});
    await db.q(`select set_config('request.jwt.claims', '', true)`).catch(() => {});
  }
}
async function intento(uid, sql, args, extra) {
  await db.q("savepoint t");
  try {
    return await como(uid, () => db.q(sql, args), extra);
  } finally {
    await db.q("rollback to savepoint t").catch(() => {});
  }
}
const ok = (r) => Array.isArray(r);
const err = (r) => (Array.isArray(r) ? "ok" : `${r.error}: ${r.mensaje}`);
const baja = (uid, a) => como(uid, () => db.q(
  `select public.cliente_baja(p_correo => $1, p_telefono => $2, p_correo_hashes => $3, p_referencia => $4,
                              p_simular => $5, p_conservar_bloqueos => $6) as r`,
  [a.correo ?? null, a.telefono ?? null, a.hash ? [a.hash] : null, a.ref ?? null, a.simular ?? true, a.conservar ?? false]));
const purgar = (uid, simular) => como(uid, () => db.q(`select public.retencion_purgar($1) as r`, [simular]));

// ---------- Fotos de la base ----------
let TABLAS = null;
async function tablas() {
  TABLAS ??= (await db.q(
    `select c.relname as t, exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped) as con_id
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind = 'r' order by 1`));
  return TABLAS;
}
// Ids (por tabla) de las filas que mencionan algún patrón.
async function idsCon(patron) {
  const r = {};
  for (const { t, con_id } of await tablas()) {
    if (!con_id) continue;
    const [x] = await db.q(`select coalesce(array_agg(to_jsonb(z) ->> 'id'), '{}') as ids from public.${t} z where z::text ~* $1`, [patron]);
    if (x.ids.length) r[t] = x.ids;
  }
  return r;
}
// Huella (filas y suma de hashes) de cada tabla, sin las filas excluidas.
async function foto(excluir = {}, sinTablas = []) {
  const r = {};
  for (const { t, con_id } of await tablas()) {
    if (sinTablas.includes(t)) continue;
    const ex = excluir[t] ?? [];
    const [x] = await db.q(
      `select count(*)::int as n, coalesce(sum(hashtext(z::text)::bigint), 0)::text as h from public.${t} z
        where ${con_id ? `coalesce(to_jsonb(z) ->> 'id', '') <> all ($1::text[])` : `$1::text[] is not null`}`, [ex]);
    r[t] = `${x.n}/${x.h}`;
  }
  return r;
}
function difFotos(a, b) {
  return Object.keys({ ...a, ...b }).filter((k) => a[k] !== b[k]);
}
// Cuántas filas de cada tabla mencionan el patrón (para "no queda nada").
async function quedan(patron) {
  const r = {};
  for (const { t } of await tablas()) {
    const [x] = await db.q(`select count(*)::int as n from public.${t} z where z::text ~* $1`, [patron]);
    if (x.n) r[t] = x.n;
  }
  return r;
}
// Quita nombres, teléfonos y códigos (lo único que la baja cambia) para
// comparar reportes al centavo.
function sinNombres(v) {
  if (Array.isArray(v)) return v.map(sinNombres);
  if (v && typeof v === "object") {
    return Object.fromEntries(Object.keys(v).sort().filter((k) => !/nombre|telefono|qr/i.test(k)).map((k) => [k, sinNombres(v[k])]));
  }
  return v;
}

// ============================================================================
// 1–4. Autorización y baja (todo se deshace)
// ============================================================================
async function partesBaja() {
  await db.q("begin isolation level repeatable read");
  try {
    const plazosNulos = await db.q(`select count(*)::int as n from public.retencion_plazos where dias is not null`);
    nota("los plazos de dev están en su valor por defecto (todos vacíos)", plazosNulos[0].n === 0, `${plazosNulos[0].n} con plazo`);

    // ---------- Datos de prueba ----------
    const uid = randomUUID();
    const otro = randomUUID();
    const staffBaja = randomUUID();
    const correo = `t_n7ret_cli_${uid.slice(0, 8)}@example.com`;
    const correoOtro = `t_n7ret_otr_${otro.slice(0, 8)}@example.com`;
    const tel = "559" + rnd7();
    const telOtro = "558" + rnd7();
    const NOMBRE = "t_n7ret_cli Nombre";
    await db.q(`insert into auth.users (id, email) values ($1, $2), ($3, $4), ($5, $6)`,
      [uid, correo, otro, correoOtro, staffBaja, `t_n7ret_stf_${staffBaja.slice(0, 8)}@example.com`]);
    await db.q(`insert into public.profiles (id, nombre, telefono, role) values ($1, $2, $3, 'cliente'), ($4, 't_n7ret_otr Nombre', $5, 'cliente')`,
      [uid, NOMBRE, `+52 ${tel}`, otro, telOtro]);
    await db.q(`insert into public.profiles (id, nombre, role, club_id, activo) values ($1, 't_n7ret_stf', 'staff', $2, false)`, [staffBaja, DEMO]);

    // Dos reservas reales de Club Demo Dev con caja y comisión (noches ya
    // cerradas) pasan a ser de la cuenta de prueba, y una a la del "otro".
    const conCaja = await db.q(
      // Una por noche: la base admite una reserva por cuenta, antro y día.
      `select distinct on (r.fecha) r.id, r.rp_id, r.fecha::text as fecha, r.qr_code from public.reservations r
        where r.club_id = $1 and r.cliente_id is null and r.rp_id is not null
          and exists (select 1 from public.mesa_cuentas m where m.reservation_id = r.id and m.liquidada_en is not null)
          and exists (select 1 from public.commissions x where x.reservation_id = r.id and x.tipo = 'rp')
          and exists (select 1 from public.caja_noches n where n.club_id = r.club_id and n.fecha_operacion = r.fecha and n.estado = 'cerrada')
        order by r.fecha, r.id limit 3`, [DEMO]);
    nota("hay reservas con caja, cuadre y comisión en Club Demo Dev para la prueba", conCaja.length === 3, `${conCaja.length}`);
    if (conCaja.length < 3) throw new Error("faltan datos demo en dev (corre demo-datos en dev)");
    const [r1, r2, r3] = conCaja;
    await db.q(`update public.reservations set cliente_id = $1 where id = any ($2)`, [uid, [r1.id, r2.id]]);
    await db.q(`update public.reservations set cliente_id = $1 where id = $2`, [otro, r3.id]);
    const qrSinCuenta = `antro-t_n7ret_${randomUUID()}`;
    const [{ manana }] = await db.q(`select (((now() at time zone 'America/Mexico_City') - interval '8 hours')::date + 1)::text as manana`);
    await db.q(
      `insert into public.reservations (cliente_nombre, cliente_telefono, club_id, source, fecha, personas, status, qr_code)
       values ('t_n7ret_cli Sin Cuenta', $1, $2, 'organica', $3, 2, 'pendiente', $4),
              ('t_n7ret_otr Sin Cuenta', $5, $2, 'organica', $3, 2, 'pendiente', $6)`,
      [`${tel.slice(0, 2)} ${tel.slice(2)}`, DEMO, manana, qrSinCuenta, telOtro, `antro-t_n7ret_${randomUUID()}`]);
    // Lista negra: uno abierto (Demo) y uno cerrado (Tijuana) del cliente; uno abierto del otro.
    const [b1] = await db.q(`insert into public.club_bloqueos (club_id, telefono, cliente_id, nombre, motivo)
      values ($1, $2, $3, 't_n7ret_cli Bloq', 't_n7ret_cli motivo') returning id`, [DEMO, tel, uid]);
    const [b2] = await db.q(`insert into public.club_bloqueos (club_id, telefono, nombre, motivo, desbloqueado_en, motivo_desbloqueo)
      values ($1, $2, 't_n7ret_cli Bloq2', 't_n7ret_cli motivo 2', now(), 't_n7ret_cli perdón') returning id`, [TIJUANA, tel]);
    const [b3] = await db.q(`insert into public.club_bloqueos (club_id, telefono, cliente_id, nombre, motivo)
      values ($1, $2, $3, 't_n7ret_otr Bloq', 't_n7ret_otr motivo') returning id`, [DEMO, telOtro, otro]);
    await db.q(`insert into public.lista_negra_eventos (club_id, tipo, telefono, bloqueo_id, detalle) values
      ($1, 'bloqueo', $2, $3, '{"motivo":"t_n7ret_cli motivo","dias":null}'),
      ($1, 'ver_telefono', $2, $3, '{}'),
      ($4, 'desbloqueo', $2, $5, '{"motivo":"t_n7ret_cli perdón","manual":true}'),
      ($1, 'bloqueo', $6, $7, '{"motivo":"t_n7ret_otr motivo"}')`, [DEMO, tel, b1.id, TIJUANA, b2.id, telOtro, b3.id]);
    // Antifraude: alerta de "cliente repetido" con el sujeto real (HMAC).
    const alerta = async (t, tag) => (await db.q(
      `insert into public.fraude_alertas (club_id, regla, sujeto, ventana_inicio, ventana_fin, rp_id, rp_ids, resumen, evidencia)
       select $1::uuid, 'cliente_repetido',
              'tel:' || encode(extensions.hmac($1::uuid::text || ':' || public.fraude_tel10($2::text), s.clave, 'sha256'), 'hex') || ':' || $3::uuid::text,
              current_date, current_date, $3::uuid, array[$3::uuid],
              'Cliente ' || public.fraude_enmascarar_tel($2::text) || ': llega un RP más ' || $4::text,
              jsonb_build_object('telefono', public.fraude_enmascarar_tel($2::text), 'marca', $4::text)
         from public.fraude_secreto s returning id`, [DEMO, t, ids.dev_rp, tag]))[0].id;
    const a1 = await alerta(tel, "n7tag_cli");
    const a2 = await alerta(telOtro, "n7tag_otr");
    await db.q(`insert into public.fraude_alertas_cambios (alerta_id, club_id, de, a, nota, resumen, evidencia)
      select id, club_id, 'revisar', 'descartada', 'n7tag_cli visto ' || (evidencia ->> 'telefono'), resumen, evidencia
        from public.fraude_alertas where id = any ($1)`, [[a1, a2]]);
    // Huellas, errores, aceptaciones, correos y contactos.
    await db.q(`insert into public.reserva_intentos (club_id, telefono_hash, fecha) values ($1, $2, current_date), ($1, $3, current_date)`,
      [DEMO, sha(tel.slice(-10)), sha(telOtro.slice(-10))]);
    await db.q(`insert into public.login_intentos (email_hash, ip_hash, exito) values ($1, $3, false), ($2, $3, false)`,
      [sha(correo), sha(correoOtro), sha("t_n7ret_ip")]);
    await db.q(`insert into public.app_errores (mensaje, usuario_id) values ('t_n7ret_cli error', $1), ('t_n7ret_otr error', $2)`, [uid, otro]);
    await db.q(`insert into public.aceptaciones_legales (profile_id, documento, version) values ($1, 'privacidad', 't_n7ret'), ($2, 'privacidad', 't_n7ret')`, [uid, otro]);
    await db.q(`insert into public.correos_salida (plantilla, destinatario, asunto, cuerpo, estado, entorno) values
      ('t_n7ret', $1, 'Hola t_n7ret_cli', 'x', 'archivado', 'development'), ('t_n7ret', $2, 'Hola t_n7ret_otr', 'x', 'archivado', 'development')`,
      [correo, correoOtro]);
    await db.q(`insert into public.contactos_clubes (nombre, club_nombre, ciudad, correo) values ('t_n7ret_cli', 'Antro X', 'CDMX', $1)`, [correo]);

    // ========================= 1. Autorización =========================
    console.log("\n== 1. Autorización ==");
    const nadie = [["anónimo", "anon"], ["cliente", ids.dev_cliente], ["RP", ids.dev_rp], ["staff", ids.dev_staff],
      ["gerente", ids.dev_gerente], ["dueño", ids.dev_dueno], ["cuenta sin perfil", ids.sin_perfil],
      ["staff dado de baja", staffBaja], ["service role", "service_role"]];
    const extraTemporal = { app_metadata: { debe_cambiar: true } };
    for (const [quien, u, extra] of [...nadie, ["admin con contraseña temporal", ids.dev_admin, extraTemporal]]) {
      const intentos = [
        await intento(u, `select public.cliente_baja($1, null, null, null, true, false)`, [correo], extra),
        await intento(u, `select public.cliente_baja($1, null, null, null, false, false)`, [correo], extra),
        await intento(u, `select public.retencion_plazo_fijar('app_errores', 30)`, [], extra),
      ];
      nota(`${quien}: no da de baja ni ve la vista previa ni fija plazos`, intentos.every((x) => !ok(x)), intentos.map(err).join(" | ").slice(0, 160));
      if (u !== "service_role") {
        const p = [await intento(u, `select public.retencion_purgar(false)`, [], extra), await intento(u, `select public.retencion_purgar(true)`, [], extra)];
        nota(`${quien}: no purga ni ve la vista previa`, p.every((x) => !ok(x)), p.map(err).join(" | ").slice(0, 120));
        const vistas = [];
        for (const t of ["retencion_plazos", "cliente_bajas", "retencion_ejecuciones"]) {
          const x = await intento(u, `select count(*)::int as n from public.${t}`, [], extra);
          vistas.push(ok(x) ? x[0].n === 0 : true);
        }
        nota(`${quien}: no lee plazos ni bitácoras`, vistas.every(Boolean));
      }
    }
    const admPurga = await intento(ids.dev_admin, `select public.retencion_purgar(false)`, []);
    nota("admin: no puede purgar de verdad", !ok(admPurga), err(admPurga));
    const admVista = await intento(ids.dev_admin, `select public.retencion_purgar(true) as r`, []);
    nota("admin: sí ve la vista previa de la purga", ok(admVista) && admVista[0].r.simulado === true, err(admVista));
    const svcPurga = await intento("service_role", `select public.retencion_purgar(false) as r`, []);
    nota("service role: sí purga (con plazos vacíos no hace nada)", ok(svcPurga) && svcPurga[0].r.filas === 0 && svcPurga[0].r.configurados === 0, err(svcPurga));
    const admLee = await intento(ids.dev_admin, `select count(*)::int as n from public.retencion_plazos`, []);
    nota("admin: lee los 9 plazos", ok(admLee) && admLee[0].n === 9, err(admLee));
    const malos = [
      await intento(ids.dev_admin, `select public.cliente_baja(null, null)`, []),
      await intento(ids.dev_admin, `select public.cliente_baja('no-es-correo', null)`, []),
      await intento(ids.dev_admin, `select public.cliente_baja(null, '12')`, []),
      await intento(ids.dev_admin, `select public.cliente_baja($1, null, null, null, true)`, [`dev_gerente@example.com`]),
      await intento(ids.dev_admin, `select public.retencion_plazo_fijar('app_errores', 3)`, []),
      await intento(ids.dev_admin, `select public.retencion_plazo_fijar('otra_cosa', 30)`, []),
    ];
    nota("admin: rechaza solicitud vacía, correo o teléfono inválidos, cuenta de personal y plazos fuera de rango",
      malos.every((x) => !ok(x) && x.error === "P0001"), malos.map(err).join(" | ").slice(0, 200));

    // ========================= 2. Baja por cuenta =========================
    console.log("\n== 2. Baja por cuenta (Club Demo Dev) ==");
    const PERSONAL = [uid, correo, tel, "t_n7ret_cli"].map((s) => s.replace(/[.+]/g, "\\$&")).join("|");
    const MARCAS = `${PERSONAL}|n7tag_cli|${b1.id}|${b2.id}|${sha(tel.slice(-10))}|${sha(correo)}`;
    const excluir = await idsCon(MARCAS);
    excluir.fraude_alertas = [...new Set([...(excluir.fraude_alertas ?? []), a1])];
    const antesOtros = await foto(excluir, ["cliente_bajas"]);
    // Cuadre: reportes que salen de la caja, antes.
    const lunes = (await db.q(`select (date_trunc('week', $1::date))::date::text as l`, [r1.fecha]))[0].l;
    const reportes = async () => ({
      // Como verificar-cuadre (postgres) y como la pantalla del gerente.
      nominaDatos: await db.q(`select * from public.nomina_semana_datos($1, $2::date, null) order by rp_id`, [DEMO, lunes]),
      nomina: await intento(ids.dev_gerente, `select * from public.nomina_semana($1, extract(isoyear from $2::date)::int, extract(week from $2::date)::int)`, [DEMO, lunes]),
      grupo: await intento(ids.dev_admin, `select * from public.grupo_resumen($1, $2) order by club_id`, [lunes, r2.fecha]),
      cierre1: await intento(ids.dev_gerente, `select public.reporte_cierre_noche($1, $2) as r`, [DEMO, r1.fecha]),
      cierre2: await intento(ids.dev_gerente, `select public.reporte_cierre_noche($1, $2) as r`, [DEMO, r2.fecha]),
      panelRp1: await intento(r1.rp_id, `select * from public.rp_mis_reservas($1, $2) order by reservation_id`, [lunes, r2.fecha]),
      panelRp2: await intento(r2.rp_id, `select * from public.rp_mis_reservas($1, $2) order by reservation_id`, [lunes, r2.fecha]),
    });
    const montos = () => db.q(
      `select md5(string_agg(x, '|' order by x)) as h, count(*)::int as n from (
         select 'r' || id || consumo_monto || status || source || coalesce(rp_id::text, '') || fecha || personas
                || coalesce(mesa_id::text, '') || coalesce(puerta_estado, '') || coalesce(entrada_en::text, '') as x
           from public.reservations where club_id = $1
         union all select 'k' || k::text from public.caja_consumos k where club_id = $1
         union all select 'p' || p::text from public.caja_pagos p where club_id = $1
         union all select 'q' || q::text from public.caja_cuadres q where club_id = $1
         union all select 'm' || m::text from public.mesa_cuentas m where club_id = $1
         union all select 's' || s::text from public.mesa_sesiones s where club_id = $1
         union all select 'c' || c::text from public.commissions c join public.reservations r on r.id = c.reservation_id where r.club_id = $1
         union all select 'd' || d::text from public.rp_pagos_dia d where club_id = $1
         union all select 'e' || e::text from public.consumption_entries e join public.reservations r on r.id = e.reservation_id where r.club_id = $1
       ) z`, [DEMO]);
    const montosAntes = await montos();
    const repAntes = await reportes();
    const repOk = Object.entries(repAntes).every(([, v]) => ok(v));
    nota("reportes de caja legibles antes (nómina, /grupo, cierre, panel del RP)", repOk,
      Object.entries(repAntes).filter(([, v]) => !ok(v)).map(([k, v]) => `${k}: ${err(v)}`).join(" | "));
    nota("los reportes traen las reservas de la prueba (no comparan vacío con vacío)", repOk && repAntes.nominaDatos.length > 0
      && repAntes.nomina.length > 0 && repAntes.grupo.length > 0 && repAntes.cierre1[0].r !== null
      && repAntes.panelRp1.some((x) => x.reservation_id === r1.id) && repAntes.panelRp2.some((x) => x.reservation_id === r2.id));
    const boletoAntes = await intento("anon", `select cliente_nombre from public.obtener_reserva_por_qr($1)`, [r1.qr_code]);
    nota("antes: el boleto público muestra el nombre", ok(boletoAntes) && boletoAntes.length === 1);
    const mesasConNombre = (await db.q(`select count(*)::int as n from public.mesa_cuentas where reservation_id = any ($1)`, [[r1.id, r2.id]]))[0].n;

    // Vista previa: cuenta, no cambia nada.
    const fotoTodo0 = await foto({}, []);
    const vista = await baja(ids.dev_admin, { correo, telefono: tel, hash: sha(correo), simular: true });
    const v = ok(vista) ? vista[0].r : {};
    nota("vista previa: encuentra la cuenta y cuenta lo que se va", ok(vista) && v.cuenta === true && v.nombre === NOMBRE
      && v.reservas === 3 && v.reservas_futuras === 1 && v.bloqueos === 2 && v.telefono_perfil_incluido === true && v.alertas_fraude === 1 && v.reserva_intentos === 1 && v.login_intentos === 1
      && v.app_errores === 1 && v.aceptaciones_legales === 1 && v.correos_salida === 1 && v.contactos_clubes === 1
      && v.lista_negra_eventos === 3 && v.mesa_cuentas === mesasConNombre, JSON.stringify(v).slice(0, 300));
    nota("vista previa: no cambia ninguna fila", difFotos(fotoTodo0, await foto({}, [])).length === 0);

    // La baja de verdad.
    const hecha = await baja(ids.dev_admin, { correo, telefono: tel, hash: sha(correo), ref: "FOLIO-T-N7RET", simular: false });
    const h = ok(hecha) ? hecha[0].r : {};
    nota("baja: termina y borra la cuenta", ok(hecha) && h.cuenta_borrada === true, err(hecha) + " " + JSON.stringify(h).slice(0, 200));
    nota("baja: avisa que el nombre en las cuentas de mesa queda pendiente (candado de caja)",
      h.mesa_cuentas_pendientes === mesasConNombre, `${h.mesa_cuentas_pendientes} de ${mesasConNombre}`);
    const cuenta = await db.q(`select (select count(*) from auth.users where id = $1 or lower(email) = $2)::int as u,
        (select count(*) from auth.identities where user_id = $1)::int as i,
        (select count(*) from auth.sessions where user_id = $1)::int as s,
        (select count(*) from public.profiles where id = $1)::int as p`, [uid, correo]);
    nota("Auth: sin usuario, identidades, sesiones ni perfil", Object.values(cuenta[0]).every((n) => n === 0), JSON.stringify(cuenta[0]));
    const resto = await quedan(PERSONAL);
    const restoSinCaja = Object.fromEntries(Object.entries(resto).filter(([t]) => t !== "mesa_cuentas"));
    nota("no queda correo, teléfono, nombre ni id del cliente en ninguna tabla", Object.keys(restoSinCaja).length === 0, JSON.stringify(resto));
    const quedanEnCaja = (await db.q(`select count(*)::int as n from public.mesa_cuentas m where m::text ~* $1`, [PERSONAL]))[0].n;
    nota("cuentas de mesa: siguen con el nombre original de la reserva (pendiente, no se modifica la caja)", quedanEnCaja === 0 && mesasConNombre > 0);
    const rs = await db.q(`select id, cliente_nombre, cliente_telefono, cliente_id, qr_code from public.reservations where id = any ($1)`,
      [[r1.id, r2.id]]);
    nota("reservas de la cuenta: «[baja]», sin teléfono, sin cuenta y con otro código",
      rs.length === 2 && rs.every((x) => x.cliente_nombre === "[baja]" && x.cliente_telefono === null && x.cliente_id === null && x.qr_code.startsWith("baja-")));
    const boletoViejo = await intento("anon", `select * from public.obtener_reserva_por_qr($1)`, [r1.qr_code]);
    const boletoSinCuenta = await intento("anon", `select * from public.obtener_reserva_por_qr($1)`, [qrSinCuenta]);
    nota("boleto /r/<código> viejo: ya no encuentra nada", ok(boletoViejo) && boletoViejo.length === 0 && ok(boletoSinCuenta) && boletoSinCuenta.length === 0);
    const sinCuentaTel = await db.q(`select count(*)::int as n from public.reservations where cliente_nombre = '[baja]' and fecha = $1 and club_id = $2 and cliente_telefono is null`, [manana, DEMO]);
    nota("la reserva sin cuenta con su teléfono también quedó anonimizada", sinCuentaTel[0].n >= 1);
    const bl = await db.q(`select id, telefono, nombre, motivo, cliente_id, desbloqueado_en is not null as cerrado, motivo_desbloqueo
      from public.club_bloqueos where id = any ($1) order by bloqueado_en`, [[b1.id, b2.id]]);
    nota("bloqueos: sin teléfono, nombre, motivo ni cuenta, y cerrados",
      bl.length === 2 && bl.every((x) => x.telefono === "000000000000000" && x.nombre === null && x.motivo === "[tachado]" && x.cliente_id === null && x.cerrado),
      JSON.stringify(bl.map((x) => [x.telefono, x.motivo, x.motivo_desbloqueo])));
    const ev = await db.q(`select telefono, detalle from public.lista_negra_eventos where bloqueo_id = any ($1)`, [[b1.id, b2.id]]);
    nota("bitácora de lista negra: sin teléfono y con el motivo tachado (los renglones se quedan)",
      ev.length === 3 && ev.every((x) => x.telefono === null && (x.detalle.motivo === undefined || x.detalle.motivo === "[tachado]")));
    const al = await db.q(`select sujeto, resumen, evidencia from public.fraude_alertas where id = $1`, [a1]);
    const alc = await db.q(`select resumen, nota, evidencia from public.fraude_alertas_cambios where alerta_id = $1`, [a1]);
    nota("antifraude: sujeto nuevo y sin los 4 dígitos en resumen, evidencia y bitácora",
      al[0].sujeto.startsWith("baja:") && !/\*{6}\d{4}/.test(al[0].resumen) && al[0].evidencia.telefono === "[baja]"
      && alc.every((x) => !/\*{6}\d{4}/.test(x.resumen + x.nota) && x.evidencia.telefono === "[baja]"));
    const registro = await db.q(`select * from public.cliente_bajas order by hecho_en desc limit 1`);
    const reg = registro[0] ?? {};
    nota("registro de la baja: quién, cuándo, folio y conteos, sin datos del cliente",
      reg.hecho_por === ids.dev_admin && reg.referencia === "FOLIO-T-N7RET" && reg.cuenta_borrada === true
      && !new RegExp(PERSONAL, "i").test(JSON.stringify(reg)) && reg.resultado.nombre === undefined, JSON.stringify(reg.resultado).slice(0, 200));

    // Nada de otros.
    const despuesOtros = await foto(excluir, ["cliente_bajas"]);
    const cambiadas = difFotos(antesOtros, despuesOtros);
    nota("nada de otros cambió (todas las tablas, sin las filas de la persona)", cambiadas.length === 0, cambiadas.join(", "));
    const otroIntacto = await db.q(`select (select count(*) from public.profiles where id = $1 and nombre = 't_n7ret_otr Nombre')::int
      + (select count(*) from public.reservations where id = $2 and cliente_id = $1)::int
      + (select count(*) from public.club_bloqueos where id = $3 and nombre = 't_n7ret_otr Bloq')::int
      + (select count(*) from public.app_errores where usuario_id = $1)::int
      + (select count(*) from public.login_intentos where email_hash = $4)::int as n`, [otro, r3.id, b3.id, sha(correoOtro)]);
    nota("la otra cuenta de prueba sigue completa", otroIntacto[0].n === 5);

    // Cuadre al centavo.
    const montosDespues = await montos();
    nota("caja, cuadres, cuentas, comisiones, nómina y consumos del antro: idénticos", montosAntes[0].h === montosDespues[0].h,
      `${montosAntes[0].n} filas`);
    const repDespues = await reportes();
    for (const k of Object.keys(repAntes)) {
      const a = JSON.stringify(sinNombres(repAntes[k])), b = JSON.stringify(sinNombres(repDespues[k]));
      nota(`reporte «${k}» igual al centavo (sin nombres)`, ok(repDespues[k]) && a === b, ok(repDespues[k]) ? "" : err(repDespues[k]));
    }

    // Idempotencia.
    const fotoTodo1 = await foto({}, []);
    const otraVez = await baja(ids.dev_admin, { correo, telefono: tel, hash: sha(correo), ref: "FOLIO-T-N7RET", simular: false });
    nota("segunda baja: no encuentra nada y no cambia nada (ni otra fila de registro)",
      ok(otraVez) && otraVez[0].r.sin_datos === true && difFotos(fotoTodo1, await foto({}, [])).length === 0, err(otraVez));

    // ========================= 3. Baja por teléfono =========================
    console.log("\n== 3. Baja por teléfono, conservando bloqueos abiertos ==");
    const antes3 = await foto({}, []);
    const t3 = await baja(ids.dev_admin, { telefono: `+52 1 ${telOtro}`, simular: false, conservar: true });
    const z = ok(t3) ? t3[0].r : {};
    nota("baja por teléfono: sin cuenta, 1 reserva sin cuenta, 1 bloqueo, 1 alerta, 1 huella", ok(t3) && z.cuenta === false && z.reservas === 1
      && z.bloqueos === 1 && z.alertas_fraude === 1 && z.reserva_intentos === 1 && z.login_intentos === 0, err(t3) + " " + JSON.stringify(z).slice(0, 200));
    const sc = await db.q(`select cliente_nombre, cliente_telefono from public.reservations where club_id = $1 and cliente_nombre like 't_n7ret_otr%'`, [DEMO]);
    nota("reserva sin cuenta de ese teléfono anonimizada", sc.length === 0);
    const b3d = await db.q(`select telefono, nombre, motivo, cliente_id, desbloqueado_en from public.club_bloqueos where id = $1`, [b3.id]);
    nota("bloqueo abierto conservado: con teléfono, sin nombre, motivo ni cuenta, sigue abierto",
      b3d[0].telefono === telOtro && b3d[0].nombre === null && b3d[0].motivo === "[tachado]" && b3d[0].cliente_id === null && b3d[0].desbloqueado_en === null);
    const otroCuenta = await db.q(`select (select count(*) from public.profiles where id = $1 and nombre = 't_n7ret_otr Nombre')::int
      + (select count(*) from public.reservations where id = $2 and cliente_id = $1)::int
      + (select count(*) from public.app_errores where usuario_id = $1)::int
      + (select count(*) from public.aceptaciones_legales where profile_id = $1)::int as n`, [otro, r3.id]);
    nota("por teléfono no toca la cuenta ni las reservas con cuenta de esa persona", otroCuenta[0].n === 4);
    const cambiadas3 = difFotos(antes3, await foto({}, []));
    const esperadas3 = ["club_bloqueos", "lista_negra_eventos", "fraude_alertas", "fraude_alertas_cambios", "reservations", "reserva_intentos", "cliente_bajas"];
    nota("solo cambiaron las tablas esperadas", cambiadas3.every((t) => esperadas3.includes(t)), cambiadas3.join(", "));
    const antes3b = await foto({}, []);
    const t3b = await baja(ids.dev_admin, { telefono: telOtro, simular: false, conservar: true });
    nota("segunda baja por teléfono: idempotente", ok(t3b) && t3b[0].r.sin_datos === true && difFotos(antes3b, await foto({}, [])).length === 0,
      ok(t3b) ? JSON.stringify(t3b[0].r).slice(0, 200) : err(t3b));

    // ========================= 4. El candado sigue =========================
    console.log("\n== 4. Candado de la lista negra fuera de la baja ==");
    const c1 = await intento("service_role", `update public.club_bloqueos set telefono = '000000000000000' where id = $1`, [b3.id]);
    const c2 = await intento("service_role", `delete from public.lista_negra_eventos where bloqueo_id = $1`, [b3.id]);
    await db.q("savepoint c");
    let c3;
    try {
      await db.q(`select set_config('antroapp.anonimizar', 'on', true)`);
      await db.q(`update public.club_bloqueos set bloqueado_en = now() - interval '1 day' where id = $1`, [b3.id]);
      c3 = "ok";
    } catch (e) {
      c3 = e.message;
    } finally {
      await db.q("rollback to savepoint c");
    }
    nota("sin la baja no se cambia el teléfono de un bloqueo ni se borra la bitácora", !ok(c1) && !ok(c2), `${err(c1)} | ${err(c2)}`);
    nota("en modo anonimizar tampoco se cambia otra cosa (fecha del bloqueo)", c3 !== "ok", c3);
  } finally {
    await db.q("rollback");
  }
}

// ============================================================================
// 5–6. Purga (todo se deshace)
// ============================================================================
async function partesPurga() {
  console.log("\n== 5. Purga con plazos por defecto ==");
  await db.q("begin isolation level repeatable read");
  try {
    const antes = await foto({}, []);
    const p = await purgar("service_role", false);
    nota("purga de verdad con plazos vacíos: 0 tipos, 0 filas", ok(p) && p[0].r.configurados === 0 && p[0].r.filas === 0, err(p));
    const cambiadas = difFotos(antes, await foto({}, []));
    nota(`no cambió ninguna fila de las ${Object.keys(antes).length} tablas (ni la bitácora)`, cambiadas.length === 0, cambiadas.join(", "));
  } finally {
    await db.q("rollback");
  }

  console.log("\n== 6. Purga con plazos (solo lo vencido) ==");
  await db.q("begin isolation level repeatable read");
  try {
    const tipos = (await db.q(`select tipo from public.retencion_plazos order by tipo`)).map((x) => x.tipo);
    for (const t of tipos) {
      const r = await como(ids.dev_admin, () => db.q(`select public.retencion_plazo_fijar($1, 3000)`, [t]));
      if (!ok(r)) nota(`fijar plazo de ${t}`, false, err(r));
    }
    const fijados = await db.q(`select count(*)::int as n from public.retencion_plazos where dias = 3000 and actualizado_por = $1`, [ids.dev_admin]);
    const bit = await db.q(`select count(*)::int as n from public.retencion_ejecuciones where origen = 'plazo' and hecho_por = $1`, [ids.dev_admin]);
    nota("admin fija los 9 plazos y queda en la bitácora", fijados[0].n === 9 && bit[0].n >= 9);

    // Filas de prueba: viejas (hace 3,100 días) y recientes (ayer).
    const VIEJO = "now() - interval '3100 days'";
    const AYER = "now() - interval '1 day'";
    const [club] = await db.q(`insert into public.clubs (nombre, direccion, horario) values ('t_n7ret_ Club', 'x', 'x') returning id`);
    const [{ hoy }] = await db.q(`select (((now() at time zone 'America/Mexico_City') - interval '8 hours')::date)::text as hoy`);
    const ins = async (sql, args = []) => db.q(sql, args);
    for (const [cuando, tag] of [[VIEJO, "viejo"], [AYER, "nuevo"]]) {
      await ins(`insert into public.login_intentos (email_hash, ip_hash, exito, creado_en) values ($1, $1, false, ${cuando})`, [sha("t_n7ret_" + tag)]);
      await ins(`insert into public.registro_intentos (ip_hash, tipo, creado_en) values ($1, 'cliente', ${cuando})`, [sha("t_n7ret_r" + tag)]);
      await ins(`insert into public.reserva_intentos (club_id, telefono_hash, fecha, creado_en) values ($1, $2, current_date, ${cuando})`, [club.id, sha("t_n7ret_t" + tag)]);
      await ins(`insert into public.invitacion_intentos (ip_hash, accion, creado_en) values ($1, 'consultar', ${cuando})`, [sha("t_n7ret_i" + tag)]);
      await ins(`insert into public.contacto_intentos (correo_hash, creado_en) values ($1, ${cuando})`, [sha("t_n7ret_c" + tag)]);
      await ins(`insert into public.app_errores (mensaje, creado_en) values ($1, ${cuando})`, ["t_n7ret_err_" + tag]);
      await ins(`insert into public.contactos_clubes (nombre, club_nombre, ciudad, correo, creado_en) values ($1, 'Antro', 'CDMX', $2, ${cuando})`,
        ["t_n7ret_con_" + tag, `t_n7ret_con_${tag}@example.com`]);
      await ins(`insert into public.invitaciones (club_id, rol, correo, nombre, creada_en, expira_en, revocada_en)
        values ($1, 'rp', $2, $3, ${cuando}, ${cuando} + interval '7 days', ${cuando === VIEJO ? VIEJO : "null"})`,
        [club.id, `t_n7ret_inv_${tag}@example.com`, "t_n7ret_inv_" + tag]);
    }
    // Reservas: vieja, vieja en noche con caja abierta (no se toca) y de ayer.
    const fViejo = (await db.q(`select ($1::date - 3100)::text as f`, [hoy]))[0].f;
    const fCaja = (await db.q(`select ($1::date - 3101)::text as f`, [hoy]))[0].f;
    const fAyer = (await db.q(`select ($1::date - 1)::text as f`, [hoy]))[0].f;
    for (const [f, tag] of [[fViejo, "viejo"], [fCaja, "caja"], [fAyer, "nuevo"]]) {
      await ins(`insert into public.reservations (cliente_nombre, cliente_telefono, club_id, source, fecha, personas, status, qr_code)
        values ($1, '5550001111', $2, 'organica', $3, 2, 'pendiente', $4)`, ["t_n7ret_res_" + tag, club.id, f, `antro-t_n7ret_res_${tag}_${randomUUID()}`]);
    }
    await ins(`insert into public.caja_noches (club_id, fecha_operacion, estado) values ($1, $2, 'abierta')`, [club.id, fCaja]);

    const MIAS = "t_n7ret_|" + ["viejo", "nuevo", "rviejo", "rnuevo", "tviejo", "tnuevo", "iviejo", "inuevo", "cviejo", "cnuevo"].map((t) => sha("t_n7ret_" + t)).join("|");
    const excluir = await idsCon(MIAS);
    const antes = await foto(excluir, ["retencion_ejecuciones"]);
    const vista = await purgar(ids.dev_admin, true);
    const tv = ok(vista) ? vista[0].r.tipos : {};
    const esperado = { reservas_contacto: 1, login_intentos: 1, registro_intentos: 1, reserva_intentos: 1, invitacion_intentos: 1,
      contacto_intentos: 1, app_errores: 1, invitaciones_cerradas: 1, contactos_clubes: 1 };
    const coincide = (t) => Object.entries(esperado).every(([k, n]) => t[k]?.filas === n);
    nota("vista previa (admin): 1 fila vencida por tipo, la de prueba", ok(vista) && coincide(tv), JSON.stringify(tv).slice(0, 300));
    const p = await purgar("service_role", false);
    const tp = ok(p) ? p[0].r.tipos : {};
    nota("purga de verdad: la misma fila vencida por tipo", ok(p) && coincide(tp), JSON.stringify(tp).slice(0, 300));
    const quedanMias = await db.q(`select
        (select count(*) from public.login_intentos where email_hash = $1)::int as login_viejo,
        (select count(*) from public.login_intentos where email_hash = $2)::int as login_nuevo,
        (select count(*) from public.app_errores where mensaje = 't_n7ret_err_viejo')::int as err_viejo,
        (select count(*) from public.app_errores where mensaje = 't_n7ret_err_nuevo')::int as err_nuevo,
        (select count(*) from public.contactos_clubes where nombre = 't_n7ret_con_viejo')::int as con_viejo,
        (select count(*) from public.contactos_clubes where nombre = 't_n7ret_con_nuevo')::int as con_nuevo,
        (select count(*) from public.invitaciones where club_id = $3 and nombre = '[anonimizado]' and telefono is null)::int as inv_anon,
        (select count(*) from public.invitaciones where nombre = 't_n7ret_inv_nuevo')::int as inv_nuevo,
        (select count(*) from public.reservations where club_id = $3 and cliente_nombre = '[anonimizado]' and cliente_telefono is null and qr_code like 'anon-%')::int as res_anon,
        (select count(*) from public.reservations where cliente_nombre in ('t_n7ret_res_caja', 't_n7ret_res_nuevo'))::int as res_intactas`,
      [sha("t_n7ret_viejo"), sha("t_n7ret_nuevo"), club.id]);
    const m = quedanMias[0];
    nota("lo vencido se fue o se anonimizó; lo reciente y la noche con caja abierta, intactos",
      m.login_viejo === 0 && m.login_nuevo === 1 && m.err_viejo === 0 && m.err_nuevo === 1 && m.con_viejo === 0 && m.con_nuevo === 1
      && m.inv_anon === 1 && m.inv_nuevo === 1 && m.res_anon === 1 && m.res_intactas === 2, JSON.stringify(m));
    const cambiadas = difFotos(antes, await foto(excluir, ["retencion_ejecuciones"]));
    nota("nada de otros cambió", cambiadas.length === 0, cambiadas.join(", "));
    const bit2 = await db.q(`select count(*)::int as n from public.retencion_ejecuciones where origen = 'purga'
      and (resultado ->> 'filas')::int = 9 and hecho_en = now()`);
    nota("la purga quedó en la bitácora (solo conteos)", bit2[0].n === 1);
    const otra = await purgar("service_role", false);
    nota("segunda purga: 0 filas (idempotente)", ok(otra) && otra[0].r.filas === 0, ok(otra) ? JSON.stringify(otra[0].r.filas) : err(otra));
  } finally {
    await db.q("rollback");
  }
}

// ============================================================================
// 7. Con la pimienta de la base activa (sql/post-junta-6/30), la baja sigue
//    encontrando los topes de reserva de ese teléfono. Transacción corta y
//    revertida: hash_pimienta_activar() crea el secreto en Vault y convierte
//    las huellas; el rollback deshace las dos cosas.
// ============================================================================
async function partePimienta() {
  console.log("\n== 7. Baja con la pimienta activa ==");
  const estado = async () => (await db.q(
    `select (select count(*) from public.hash_pimientas)::int as pim,
            (select count(*) from vault.secrets where name like 'antroapp_hash_pimienta%')::int as vault`))[0];
  const e0 = await estado();
  nota("antes: sin pimienta (0 en hash_pimientas, 0 secretos en Vault)", e0.pim === 0 && e0.vault === 0, JSON.stringify(e0));
  if (e0.pim !== 0) return;
  await db.q("begin");
  try {
    const tel = "557" + rnd7();
    const otroTel = "556" + rnd7();
    await db.q(`insert into public.reserva_intentos (club_id, telefono_hash, fecha) values ($1, $2, current_date), ($1, $3, current_date)`,
      [DEMO, sha(tel), sha(otroTel)]);
    const act = await db.q(`select public.hash_pimienta_activar() as r`);
    nota("pimienta activada dentro de la transacción (convierte las huellas)", act[0].r.version === 1 && act[0].r.filas_convertidas >= 2,
      JSON.stringify(act[0].r));
    const sinSal = await db.q(`select count(*)::int as n from public.reserva_intentos where telefono_hash = any ($1)`, [[sha(tel), sha(otroTel)]]);
    nota("ya no hay huellas sin sal de la prueba", sinSal[0].n === 0);
    const v = await baja(ids.dev_admin, { telefono: tel, simular: true });
    nota("vista previa con pimienta: encuentra su tope de reserva", ok(v) && v[0].r.reserva_intentos === 1, ok(v) ? JSON.stringify(v[0].r.reserva_intentos) : err(v));
    const antes = (await db.q(`select count(*)::int as n from public.reserva_intentos`))[0].n;
    const b = await baja(ids.dev_admin, { telefono: tel, simular: false });
    const despues = (await db.q(`select count(*)::int as n from public.reserva_intentos`))[0].n;
    nota("baja con pimienta: borra solo ese tope (el del otro teléfono se queda)", ok(b) && b[0].r.reserva_intentos === 1 && antes - despues === 1,
      ok(b) ? `${antes} → ${despues}` : err(b));
  } finally {
    await db.q("rollback");
  }
  const e1 = await estado();
  nota("después: la pimienta quedó desactivada (0 y 0)", e1.pim === 0 && e1.vault === 0, JSON.stringify(e1));
}

try {
  await partesBaja();
  await partesPurga();
  await partePimienta();
} catch (e) {
  nota("la prueba terminó sin errores inesperados", false, e.message);
} finally {
  const restos = await db.q(`select (select count(*) from auth.users where email like 't\\_n7ret\\_%')::int
      + (select count(*) from public.clubs where nombre like 't\\_n7ret\\_%')::int
      + (select count(*) from public.reservations where cliente_nombre like 't\\_n7ret\\_%' or qr_code like 'antro-t\\_n7ret\\_%')::int
      + (select count(*) from public.cliente_bajas)::int as n`);
  nota("sin restos de la prueba en dev (cuentas, antros, reservas, bajas)", restos[0].n === 0, `${restos[0].n}`);
  await db.fin();
}
const fallas = res.filter((x) => !x).length;
console.log(`\n${res.length - fallas}/${res.length} en verde`);
process.exit(fallas ? 1 : 0);
