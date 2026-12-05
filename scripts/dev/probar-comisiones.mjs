// Pruebas de las REGLAS DE COMISIÓN del RP, unitarias y de integración, contra
// antroapp-dev. No cambian ninguna regla de negocio: fijan lo que hace hoy el
// cálculo (caja_liquidar_cuenta, sql/post-junta/07-config-rp.sql) y lo
// comparan contra un modelo de referencia escrito aquí, independiente del SQL.
//
//   node scripts/dev/probar-comisiones.mjs
//
// Unitarias (sin base): textos y validación de la regla (lib/domain/config-rp.ts),
// semanas ISO de la nómina (lib/domain/nomina.ts) y el modelo de referencia.
// Unitarias en la base (funciones puras de SQL): lunes_de, club_fecha_operacion
// (corte de las 08:00) y regla_comision_vigente / regla_comision_descripcion.
// Integración (camino real: reserva → puerta → mesa → cuenta → consumo → pago
// → cierre → cuadre):
//   porcentaje (redondeo al centavo, consumos anulados), monto fijo, con cuota
//   (la N+1 paga), la regla «anterior» de clubs.comision_* (desbloqueo D: la
//   D-ésima paga), regla propia del RP, grupos por mesa (varias cuentas,
//   walk-in), grupo que se retira sin consumir, cancelaciones (comisiones
//   anuladas en la nómina), reserva que cambia de RP, RP de otro antro,
//   empates (dos cuadres a la vez del mismo RP), cambio de regla a mitad de
//   semana, modo «por día», reserva orgánica, y que el panel del RP y la
//   nómina digan lo mismo que las comisiones.
// Al final borra todo lo que creó.
import { createRequire } from "node:module";
import { randomUUID } from "node:crypto";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { verificarEnvDev, conectarDevEscritura } from "../db/conexion.mjs";
import { importarTs } from "./cargar-ts.mjs";

const env = verificarEnvDev();
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const { createClient } = createRequire(path.join(RAIZ, "package.json"))("@supabase/supabase-js");
const { describirRegla, porcentajeABp, validarRegla } = await importarTs("../../lib/domain/config-rp.ts", import.meta.url);
const { semanaIsoDe, lunesDeSemana } = await importarTs("../../lib/domain/nomina.ts", import.meta.url);
const opts = { auth: { persistSession: false, autoRefreshToken: false } };
const svc = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, opts);

let pasan = 0, fallan = 0;
const hallazgos = [];
function revisar(cond, texto, detalle = "") {
  if (cond) pasan++; else fallan++;
  console.log((cond ? "OK     " : "FALLA  ") + texto + (cond || !detalle ? "" : "  — " + detalle));
  return cond;
}
const hallazgo = (t) => { hallazgos.push(t); console.log("NOTA   " + t); };
const ok = (r, d) => { if (r.error) throw new Error(`${d}: ${r.error.message}`); return r.data; };

// ---------------------------------------------------------------------------
// Modelo de referencia (independiente del SQL): la comisión de UNA cuenta.
//   regla: {origen: "regla", tipo, cuota, porcentaje_bp, monto_centavos}
//        | {origen: "anterior", tipo: "fijo"|"porcentaje", monto (pesos o %), desbloqueo}
//   previas: comisiones no anuladas del RP en esa semana y antro.
// Devuelve null si no nace comisión (sin consumo), o los centavos.
// ---------------------------------------------------------------------------
const redondear = (x) => Math.sign(x) * Math.round(Math.abs(x)); // mitad hacia afuera, como round() de Postgres
export function comisionEsperada(regla, baseCentavos, previas) {
  if (!(baseCentavos > 0)) return null;
  if (regla.origen === "regla") {
    if (regla.tipo === "porcentaje") return redondear((baseCentavos * regla.porcentaje_bp) / 10000);
    if (regla.tipo === "fijo") return regla.monto_centavos;
    return previas < regla.cuota ? 0 : regla.monto_centavos;
  }
  if (previas + 1 < (regla.desbloqueo ?? 0)) return 0;
  if (regla.tipo === "fijo") return redondear((regla.monto ?? 0) * 100);
  return redondear((baseCentavos * (regla.monto ?? 0)) / 100);
}

// ---------------------------------------------------------------------------
// Escenario de integración
// ---------------------------------------------------------------------------
const TAG = "comis" + randomUUID().slice(0, 6);
const PASS = "Prueba-" + randomUUID();
const ids = [];
const clubs = [];
async function cuenta(clave, role, club_id = null) {
  const email = `${TAG}_${clave}@example.com`;
  const u = ok(await svc.auth.admin.createUser({ email, password: PASS, email_confirm: true }), "usuario " + clave);
  ids.push(u.user.id);
  ok(await svc.from("profiles").insert({ id: u.user.id, nombre: `${clave} ${TAG}`, role, club_id }), "perfil " + clave);
  const c = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, opts);
  ok(await c.auth.signInWithPassword({ email, password: PASS }), "login " + clave);
  return { id: u.user.id, c };
}
const hoyMx = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Mexico_City" }).format(new Date(Date.now() - 8 * 3600e3));
const lunesDe = (f) => {
  const d = new Date(f + "T12:00:00Z");
  return new Date(d.getTime() - ((d.getUTCDay() + 6) % 7) * 86400e3).toISOString().slice(0, 10);
};
const sumar = (f, n) => new Date(Date.parse(f + "T12:00:00Z") + n * 86400e3).toISOString().slice(0, 10);

async function nuevoClub(clave, config) {
  const dueno = await cuenta(`dueno${clave}`, "dueno");
  const club = ok(await svc.from("clubs").insert({ nombre: `Antro ${clave} ${TAG}`, direccion: "Calle 1", horario: "Vie", dueno_id: dueno.id, pago_rp_modo: "reserva", comision_tipo: "fijo", comision_monto: 100, comision_desbloqueo_reservas: 0, ...config }).select("id").single(), "club " + clave);
  const mesas = ok(await svc.from("club_tables").insert(Array.from({ length: 24 }, (_, i) => ({ club_id: club.id, numero: String(i + 1), capacidad: 8 }))).select("id"), "mesas");
  const c = { clave, id: club.id, noche: hoyMx(), mesas: mesas.map((m) => m.id), dueno };
  clubs.push(c);
  c.gerente = await cuenta(`gerente${clave}`, "gerente", club.id);
  c.rps = [];
  for (let i = 0; i < 3; i++) c.rps.push(await cuenta(`rp${clave}${i}`, "rp", club.id));
  return c;
}
async function reserva(club, rpId, { source = "rp" } = {}) {
  const r = { id: randomUUID(), cliente_nombre: `Cliente ${TAG}`, cliente_telefono: "0000000777", personas: 4, status: "usada", puerta_estado: "entro", entrada_en: new Date().toISOString(), source, rp_id: source === "rp" ? rpId : null, club_id: club.id, fecha: club.noche, qr_code: `antro-${randomUUID()}` };
  ok(await svc.from("reservations").insert(r), "reserva");
  return r.id;
}
// Una mesa con varias cuentas. cuentas: [{reserva?, walkin?, consumos: [centavos], anular: [índices]}]
// Cobra todo en partes (efectivo y tarjeta), cierra y (si cuadrar) cuadra.
async function mesa(club, quien, cuentas, { cuadrar = true } = {}) {
  const sesion = ok(await quien.rpc("caja_abrir_mesa", { p_mesa_id: club.mesas.shift() }), "abrir mesa");
  const ctas = [];
  for (const x of cuentas) {
    const cta = x.reserva
      ? ok(await quien.rpc("caja_sentar_cliente", { p_sesion_id: sesion, p_reservation_id: x.reserva }), "sentar")
      : ok(await quien.rpc("caja_sentar_cliente", { p_sesion_id: sesion, p_cliente_nombre: "Walk-in " + TAG, p_personas: 2 }), "walk-in");
    const consumos = [];
    for (const m of x.consumos ?? []) consumos.push(ok(await quien.rpc("caja_registrar_consumo", { p_cuenta_id: cta, p_monto_centavos: m, p_concepto: "Prueba" }), "consumo"));
    for (const i of x.anular ?? []) ok(await quien.rpc("caja_anular_consumo", { p_consumo_id: consumos[i], p_motivo: "Error de captura" }), "anular");
    ctas.push(cta);
  }
  const total = cuentas.reduce((s, x) => s + (x.consumos ?? []).reduce((a, m, i) => a + ((x.anular ?? []).includes(i) ? 0 : m), 0), 0);
  if (total > 0) {
    const efectivo = Math.floor(total / 3);
    if (efectivo > 0) ok(await quien.rpc("caja_registrar_pago", { p_sesion_id: sesion, p_cuenta_id: null, p_metodo: "efectivo", p_monto_centavos: efectivo }), "pago efectivo");
    ok(await quien.rpc("caja_registrar_pago", { p_sesion_id: sesion, p_cuenta_id: null, p_metodo: "tarjeta", p_monto_centavos: total - efectivo }), "pago tarjeta");
  }
  ok(await quien.rpc("caja_cerrar_mesa", { p_sesion_id: sesion }), "cerrar");
  if (cuadrar) ok(await quien.rpc("caja_cuadrar_mesa", { p_sesion_id: sesion }), "cuadrar");
  return { sesion, ctas };
}
const comision = async (resId) => {
  const c = ok(await svc.from("commissions").select("monto, rp_id, regla_id, status").eq("reservation_id", resId).maybeSingle(), "comisión");
  return c ? { centavos: Math.round(Number(c.monto) * 100), rp: c.rp_id, regla: c.regla_id, status: c.status } : null;
};
async function previasNoAnuladas(club, rpId) {
  const lunes = lunesDe(club.noche);
  const { data } = await svc.from("commissions").select("status, reservations!inner(club_id, fecha)").eq("tipo", "rp").eq("rp_id", rpId)
    .eq("reservations.club_id", club.id).gte("reservations.fecha", lunes).lte("reservations.fecha", sumar(lunes, 6));
  return (data ?? []).filter((x) => x.status !== "anulada").length;
}
// Cuadra una reserva del RP con esos consumos y compara contra el modelo.
async function caso(club, rpIdx, consumos, regla, texto, { anular = [] } = {}) {
  const rp = club.rps[rpIdx];
  const previas = await previasNoAnuladas(club, rp.id);
  const res = await reserva(club, rp.id);
  await mesa(club, club.gerente.c, [{ reserva: res, consumos, anular }]);
  const base = consumos.reduce((s, m, i) => s + (anular.includes(i) ? 0 : m), 0);
  const esperado = comisionEsperada(regla, base, previas);
  const real = await comision(res);
  revisar((real?.centavos ?? null) === esperado, `${texto}: esperado ${esperado ?? "sin comisión"}, base ${base}, previas ${previas}`, JSON.stringify(real));
  return { res, real };
}
async function insertarRegla(club, regla) {
  return ok(await svc.from("reglas_comision").insert({ club_id: club.id, vigente_desde: lunesDe(club.noche), creada_por: club.dueno.id, cuota: 0, ...regla }).select("id").single(), "regla").id;
}

try {
  // ======================= UNITARIAS (sin base) =======================
  console.log("-- Unitarias");
  revisar(porcentajeABp("0.01") === 1 && porcentajeABp("100") === 10000 && porcentajeABp("100.01") === null && porcentajeABp("7,5") === 750 && porcentajeABp("") === null && porcentajeABp("1.234") === null, "porcentaje a puntos base: límites 0.01 y 100, coma decimal, máximo 2 decimales");
  revisar(validarRegla({ tipo: "cuota", cuota: 100, porcentaje_bp: null, monto_centavos: 1 }) === null && validarRegla({ tipo: "cuota", cuota: 101, porcentaje_bp: null, monto_centavos: 1 }) !== null && validarRegla({ tipo: "cuota", cuota: 1.5, porcentaje_bp: null, monto_centavos: 1 }) !== null, "cuota: de 1 a 100, entera");
  revisar(validarRegla({ tipo: "fijo", cuota: 0, porcentaje_bp: null, monto_centavos: 10_000_000 }) === null && validarRegla({ tipo: "fijo", cuota: 0, porcentaje_bp: null, monto_centavos: 10_000_001 }) !== null && validarRegla({ tipo: "fijo", cuota: 0, porcentaje_bp: null, monto_centavos: 0 }) !== null, "monto: de $0.01 a $100,000");
  revisar(describirRegla({ tipo: "porcentaje", cuota: 0, porcentaje_bp: 1250, monto_centavos: null }).startsWith("12.5 %") && describirRegla({ tipo: "fijo", cuota: 0, porcentaje_bp: null, monto_centavos: 15050 }).includes("150.50"), "textos: 12.5 % y $150.50");
  revisar(describirRegla({ tipo: "cuota", cuota: 4, porcentaje_bp: 1000, monto_centavos: null }).includes("10 % del consumo"), "regla anterior de porcentaje con desbloqueo: se describe con el porcentaje");
  const s1 = semanaIsoDe("2026-12-31"), s2 = semanaIsoDe("2027-01-03"), s3 = semanaIsoDe("2027-01-04");
  revisar(s1.anio === 2026 && s1.semana === 53 && s2.semana === 53 && s2.anio === 2026 && s3.anio === 2027 && s3.semana === 1 && lunesDeSemana(s3) === "2027-01-04" && lunesDeSemana(s1) === "2026-12-28", "semana ISO: 2026 tiene 53 semanas; el domingo 3/ene/2027 es de la 53 de 2026");
  revisar(semanaIsoDe("2026-12-06").semana === semanaIsoDe("2026-11-30").semana && semanaIsoDe("2026-12-07").semana === semanaIsoDe("2026-11-30").semana + 1, "semana: el domingo cierra la semana y el lunes abre otra");
  // Modelo de referencia
  revisar(comisionEsperada({ origen: "regla", tipo: "porcentaje", porcentaje_bp: 1000 }, 12345, 0) === 1235 && comisionEsperada({ origen: "regla", tipo: "porcentaje", porcentaje_bp: 1000 }, 12344, 0) === 1234, "modelo: 10 % de $123.45 = $12.35 (medio centavo hacia arriba)");
  revisar(comisionEsperada({ origen: "regla", tipo: "cuota", cuota: 2, monto_centavos: 20000 }, 1, 1) === 0 && comisionEsperada({ origen: "regla", tipo: "cuota", cuota: 2, monto_centavos: 20000 }, 1, 2) === 20000, "modelo: cuota 2 → la 3.ª paga");
  revisar(comisionEsperada({ origen: "anterior", tipo: "fijo", monto: 150, desbloqueo: 3 }, 1, 1) === 0 && comisionEsperada({ origen: "anterior", tipo: "fijo", monto: 150, desbloqueo: 3 }, 1, 2) === 15000, "modelo: desbloqueo 3 → la 3.ª paga (cuota 2)");
  revisar(comisionEsperada({ origen: "regla", tipo: "fijo", monto_centavos: 100 }, 0, 0) === null, "modelo: sin consumo no nace comisión");

  // ================= UNITARIAS EN LA BASE (funciones puras) =================
  console.log("-- Funciones de SQL");
  const db = await conectarDevEscritura();
  try {
    const [f] = await db.q(`select public.lunes_de('2026-12-06') as dom, public.lunes_de('2026-12-07') as lun, public.lunes_de('2027-01-03') as cruza,
      ('2026-12-06'::date - (extract(isodow from '2026-12-06'::date)::int - 1))::text as en_linea`);
    revisar(String(f.dom).startsWith("2026-11-30") || f.dom.toISOString?.().startsWith("2026-11-30"), "lunes_de(domingo 6/dic) = lunes 30/nov");
    const t = (x) => (x instanceof Date ? x.toISOString().slice(0, 10) : String(x).slice(0, 10));
    revisar(t(f.lun) === "2026-12-07" && t(f.cruza) === "2026-12-28" && f.en_linea === "2026-11-30", "lunes_de(lunes) es el mismo día; el 3/ene/2027 es de la semana del 28/dic; la fórmula en línea de caja_liquidar_cuenta da lo mismo");
  } finally { await db.fin(); }

  // Funciones internas (sin EXECUTE para la API, ni para service_role): por SQL directo.
  const sql1 = async (texto, params) => {
    const c = await conectarDevEscritura();
    try { return (await c.q(texto, params))[0]?.r ?? null; } finally { await c.fin(); }
  };

  // ======================= INTEGRACIÓN =======================
  console.log("-- Integración (camino real de la caja)");
  const A = await nuevoClub("A", {}); // regla nueva de porcentaje
  const B = await nuevoClub("B", {}); // monto fijo
  const C = await nuevoClub("C", {}); // cuota
  const D = await nuevoClub("D", { comision_tipo: "porcentaje", comision_monto: 8, comision_desbloqueo_reservas: 3 }); // regla anterior
  const E = await nuevoClub("E", { pago_rp_modo: "dia" }); // pago por día

  const fechaOp = await sql1("select public.club_fecha_operacion($1, $2)::text as r", [A.id, "2026-12-08T13:59:00Z"]);
  const fechaOp2 = await sql1("select public.club_fecha_operacion($1, $2)::text as r", [A.id, "2026-12-08T14:00:00Z"]);
  revisar(fechaOp === "2026-12-07" && fechaOp2 === "2026-12-08", "noche operativa: martes 07:59 (CDMX) aún es la noche del lunes; 08:00 ya es martes", `${fechaOp} ${fechaOp2}`);

  // --- A: porcentaje ---
  const rA = { origen: "regla", tipo: "porcentaje", porcentaje_bp: 1000 };
  const idA = await insertarRegla(A, { tipo: "porcentaje", porcentaje_bp: 1000 });
  const vig = await sql1("select to_jsonb(public.regla_comision_vigente($1, $2::date)) as r", [A.id, A.noche]);
  revisar(vig?.id === idA, "regla_comision_vigente encuentra la regla de esta semana");
  const antes = await sql1("select to_jsonb(public.regla_comision_vigente($1, $2::date)) as r", [A.id, sumar(lunesDe(A.noche), -1)]);
  revisar(!antes?.id, "y el domingo anterior no hay regla (no es retroactiva)");
  await caso(A, 0, [12345], rA, "porcentaje 10 % de $123.45 (medio centavo)");
  const x1 = await caso(A, 0, [50000, 30000, 7], rA, "porcentaje con tres consumos");
  revisar(x1.real?.regla === idA, "la comisión guarda con qué regla se calculó");
  await caso(A, 0, [100000, 25000], rA, "porcentaje con un consumo anulado (no cuenta en la base)", { anular: [1] });
  await caso(A, 1, [3], rA, "porcentaje de $0.03: 0.3 centavos se redondea a 0 (nace en $0)");
  // Grupo que se retira sin consumir: todo anulado → no nace comisión.
  {
    const res = await reserva(A, A.rps[1].id);
    await mesa(A, A.gerente.c, [{ reserva: res, consumos: [20000], anular: [0] }]);
    revisar((await comision(res)) === null, "grupo que se retira sin consumir (consumo anulado): no nace comisión");
    const c2 = (await svc.from("reservations").select("consumo_monto").eq("id", res).single()).data;
    revisar(c2.consumo_monto === null || Number(c2.consumo_monto) === 0, "y la reserva no queda con consumo", JSON.stringify(c2));
  }

  // --- B: monto fijo ---
  const rB = { origen: "regla", tipo: "fijo", monto_centavos: 15000 };
  await insertarRegla(B, { tipo: "fijo", monto_centavos: 15000 });
  await caso(B, 0, [1], rB, "fijo $150 con consumo de $0.01 (no hay consumo mínimo)");
  await caso(B, 0, [999999], rB, "fijo $150 con consumo grande");
  // Grupos por mesa: dos reservas de RPs distintos + walk-in en la misma mesa.
  {
    const r0 = await reserva(B, B.rps[1].id), r1 = await reserva(B, B.rps[2].id), org = await reserva(B, null, { source: "organica" });
    await mesa(B, B.gerente.c, [{ reserva: r0, consumos: [40000] }, { reserva: r1, consumos: [10000] }, { walkin: true, consumos: [25000] }, { reserva: org, consumos: [5000] }]);
    const [c0, c1, co] = [await comision(r0), await comision(r1), await comision(org)];
    revisar(c0?.centavos === 15000 && c0.rp === B.rps[1].id && c1?.centavos === 15000 && c1.rp === B.rps[2].id, "mesa con 4 grupos: cada reserva de RP paga a su RP");
    revisar(co === null, "la reserva orgánica en la misma mesa no genera comisión de RP");
    const { count } = await svc.from("commissions").select("id", { count: "exact", head: true }).in("reservation_id", [r0, r1, org]);
    revisar(count === 2, "el walk-in no genera comisión (2 comisiones para 4 grupos)");
  }
  // Mesa abierta en dos grupos (un grupo cuadra, el siguiente abre sesión nueva).
  {
    const mesaId = B.mesas[0];
    const r0 = await reserva(B, B.rps[0].id), r1 = await reserva(B, B.rps[0].id);
    await mesa(B, B.gerente.c, [{ reserva: r0, consumos: [1000] }]);
    B.mesas.unshift(mesaId); // la misma mesa, segundo grupo de la noche
    await mesa(B, B.gerente.c, [{ reserva: r1, consumos: [2000] }]);
    revisar((await comision(r0))?.centavos === 15000 && (await comision(r1))?.centavos === 15000, "la misma mesa con dos grupos en la noche: cada grupo genera la suya");
  }
  // Reserva que cambia de RP.
  {
    const r = await reserva(B, B.rps[1].id);
    const { sesion, ctas } = await mesa(B, B.gerente.c, [{ reserva: r, consumos: [3000] }], { cuadrar: false });
    const cambio = await B.gerente.c.from("reservations").update({ rp_id: B.rps[2].id }).eq("id", r).select("id");
    revisar(!!cambio.error || (cambio.data ?? []).length === 0, "el gerente no puede cambiar el RP de una reserva (candado reservations_campos_fijos)", JSON.stringify(cambio.error?.message ?? cambio.data));
    ok(await svc.from("reservations").update({ rp_id: B.rps[2].id }).eq("id", r), "cambio de RP por service_role");
    ok(await B.gerente.c.rpc("caja_cuadrar_mesa", { p_sesion_id: sesion }), "cuadrar");
    const c = await comision(r);
    const rpCuenta = (await svc.from("mesa_cuentas").select("rp_id").eq("id", ctas[0]).single()).data.rp_id;
    revisar(c?.rp === B.rps[1].id && rpCuenta === B.rps[1].id, "si el RP de la reserva cambia DESPUÉS de sentarla (solo el admin o service_role pueden), la comisión es del RP de la cuenta (el original)");
    hallazgo("Reserva que cambia de RP después de sentarla: la comisión va al RP guardado en la cuenta (el original), no al de la reserva. Solo el admin o service_role pueden cambiarlo (candado reservations_campos_fijos), así que en la práctica no pasa; si algún día el admin corrige un RP, hay que corregir también mesa_cuentas.rp_id o la comisión.");
    // Antes de sentarla: el RP nuevo es el que cobra.
    const r2 = await reserva(B, B.rps[1].id);
    ok(await svc.from("reservations").update({ rp_id: B.rps[2].id }).eq("id", r2), "cambio de RP antes de sentar");
    await mesa(B, B.gerente.c, [{ reserva: r2, consumos: [3000] }]);
    revisar((await comision(r2))?.rp === B.rps[2].id, "si el RP cambia ANTES de sentarla, cobra el RP nuevo");
  }
  // RP de otro antro.
  {
    const r = await reserva(B, A.rps[0].id);
    await mesa(B, B.gerente.c, [{ reserva: r, consumos: [3000] }]);
    revisar((await comision(r)) === null, "una reserva con un RP de OTRO antro no genera comisión (la cuenta queda sin RP)");
  }

  // --- C: cuota 2, $200 ---
  const rC = { origen: "regla", tipo: "cuota", cuota: 2, monto_centavos: 20000 };
  await insertarRegla(C, { tipo: "cuota", cuota: 2, monto_centavos: 20000 });
  const p0 = (await C.rps[0].c.rpc("rp_progreso_cuota")).data;
  revisar(p0?.tiene_cuota && p0.cuota === 3 && p0.llevas === 0 && p0.siguiente_paga === false, "panel del RP antes de empezar: cuota (la 3.ª paga), llevas 0", JSON.stringify(p0));
  await caso(C, 0, [50000], rC, "cuota: 1.ª reserva en $0");
  // Grupo sin consumo a la mitad: no cuenta para la cuota.
  {
    const res = await reserva(C, C.rps[0].id);
    await mesa(C, C.gerente.c, [{ reserva: res, consumos: [] }]);
    revisar((await comision(res)) === null, "cuota: un grupo que llegó y se fue sin consumir no cuenta para la cuota");
  }
  await caso(C, 0, [50000], rC, "cuota: 2.ª reserva con consumo en $0");
  const p2 = (await C.rps[0].c.rpc("rp_progreso_cuota")).data;
  revisar(p2?.llevas === 2 && p2.siguiente_paga === true, "panel del RP: llevas 2, la siguiente paga", JSON.stringify(p2));
  await caso(C, 0, [100], rC, "cuota: 3.ª reserva paga $200");
  await caso(C, 0, [100], rC, "cuota: 4.ª reserva paga $200");
  // Cancelaciones: el gerente anula la semana del RP en la nómina; la cuota vuelve a empezar.
  {
    const sem = semanaIsoDe(C.noche);
    const anul = await C.gerente.c.rpc("nomina_cambiar_estado", { p_club_id: C.id, p_rp_id: C.rps[0].id, p_anio: sem.anio, p_semana: sem.semana, p_desde: "pendiente", p_hacia: "anulada", p_motivo: "Prueba de cancelación" });
    revisar(!anul.error && anul.data?.comisiones === 4, "el gerente anula las 4 comisiones de la semana del RP en la nómina", JSON.stringify(anul.error ?? anul.data));
    await caso(C, 0, [100], rC, "después de anular la semana, la cuota vuelve a empezar: la siguiente en $0");
    hallazgo("Cancelaciones: las comisiones anuladas no cuentan para la cuota (así está documentado). Si el gerente anula la semana de un RP, las siguientes reservas de esa semana vuelven a llenar la cuota desde cero. Es coherente con la regla, pero conviene que el gerente lo sepa al anular.");
  }
  // Empates: dos cuadres A LA VEZ del mismo RP (otro RP, cuota 2, ya lleva 1).
  {
    await caso(C, 1, [100], rC, "empate (preparación): 1.ª del RP 2 en $0");
    const r1 = await reserva(C, C.rps[1].id), r2 = await reserva(C, C.rps[1].id);
    const m1 = await mesa(C, C.gerente.c, [{ reserva: r1, consumos: [1000] }], { cuadrar: false });
    const m2 = await mesa(C, C.gerente.c, [{ reserva: r2, consumos: [1000] }], { cuadrar: false });
    const [q1, q2] = await Promise.all([
      C.gerente.c.rpc("caja_cuadrar_mesa", { p_sesion_id: m1.sesion }),
      C.dueno.c.rpc("caja_cuadrar_mesa", { p_sesion_id: m2.sesion }),
    ]);
    revisar(!q1.error && !q2.error, "dos cuadres a la vez del mismo RP no fallan", JSON.stringify([q1.error?.message, q2.error?.message]));
    const montos = [(await comision(r1))?.centavos, (await comision(r2))?.centavos].sort((a, b) => a - b);
    revisar(montos[0] === 0 && montos[1] === 20000, "empate: exactamente una en $0 (la 2.ª) y otra en $200 (la 3.ª), no las dos en $0", JSON.stringify(montos));
  }
  // Dos cuentas del mismo RP en la MISMA mesa, cuadradas en el mismo cuadre.
  {
    const rp = C.rps[2];
    const r1 = await reserva(C, rp.id), r2 = await reserva(C, rp.id), r3 = await reserva(C, rp.id);
    await mesa(C, C.gerente.c, [{ reserva: r1, consumos: [1000] }, { reserva: r2, consumos: [2000] }, { reserva: r3, consumos: [3000] }]);
    const ms = [await comision(r1), await comision(r2), await comision(r3)].map((x) => x?.centavos);
    revisar(ms.filter((m) => m === 0).length === 2 && ms.filter((m) => m === 20000).length === 1, "tres grupos del mismo RP en una mesa con cuota 2: dos en $0 y uno en $200", JSON.stringify(ms));
    hallazgo("Empate en un mismo cuadre: caja_cuadrar_mesa liquida las cuentas sin un orden fijo (no hay ORDER BY), así que no está definido CUÁL de los grupos del mismo RP es «la 3.ª». Con cuota el total es el mismo (todas pagan igual), pero el renglón de cada reserva en la nómina puede variar. Si importa, ordenar por creada_en.");
  }

  // --- D: regla anterior (clubs.comision_*): 8 %, desbloqueo 3 ---
  const rD = { origen: "anterior", tipo: "porcentaje", monto: 8, desbloqueo: 3 };
  await caso(D, 0, [10000], rD, "regla anterior 8 % con desbloqueo 3: 1.ª en $0");
  await caso(D, 0, [10000], rD, "regla anterior: 2.ª en $0");
  await caso(D, 0, [12345], rD, "regla anterior: 3.ª paga 8 % de $123.45 = $9.88");
  const desc = await sql1("select public.regla_comision_descripcion($1, $2::date) as r", [D.id, D.noche]);
  revisar(desc?.origen === "anterior" && desc.tipo === "cuota" && desc.cuota === 2 && desc.porcentaje_bp === 800, "la descripción de la regla anterior: cuota 2 (desbloqueo 3) y 8 %", JSON.stringify(desc));
  const pD = (await D.rps[0].c.rpc("rp_progreso_cuota")).data;
  revisar(pD?.tiene_cuota && pD.cuota === 3 && pD.llevas === 3 && pD.siguiente_paga, "panel del RP con la regla anterior: cuota 3, llevas 3", JSON.stringify(pD));
  // Regla propia del RP (override) con cuota, a mitad de semana.
  {
    const rp = D.rps[1];
    await caso(D, 1, [10000], rD, "RP 2 con la regla del antro: 1.ª en $0");
    ok(await svc.from("rp_comision_overrides").insert({ club_id: D.id, rp_id: rp.id, comision_tipo: "fijo", comision_monto: 50, comision_desbloqueo_reservas: 2 }), "regla propia a mitad de semana");
    const rO = { origen: "anterior", tipo: "fijo", monto: 50, desbloqueo: 2 };
    await caso(D, 1, [10000], rO, "regla propia del RP creada a mitad de semana: vale de inmediato y cuenta la reserva previa (la 2.ª ya paga $50)");
    hallazgo("Cambio de regla a mitad de semana: la regla del antro solo cambia desde el lunes siguiente (config_rp_cambiar_regla), pero una regla propia de un RP (rp_comision_overrides) vale desde el momento en que se guarda, y su desbloqueo cuenta las reservas de esa semana calculadas con la regla anterior. No es un error de cálculo, pero es distinto de la regla del antro: si se quiere lo mismo, la regla propia también debería valer desde el lunes.");
  }
  // Cambio de regla programado: esta semana sigue la anterior.
  {
    const prog = await D.dueno.c.rpc("config_rp_cambiar_regla", { p_club: D.id, p_tipo: "fijo", p_cuota: null, p_porcentaje_bp: null, p_monto_centavos: 99900 });
    revisar(!prog.error && prog.data?.vigente_desde === sumar(lunesDe(D.noche), 7), "el dueño cambia la regla a mitad de semana: vale desde el lunes siguiente", JSON.stringify(prog.error ?? prog.data));
    await caso(D, 2, [10000], rD, "después del cambio, esta semana se sigue pagando con la regla anterior (1.ª del RP 3 en $0)");
  }

  // --- E: pago por día ---
  {
    const r = await reserva(E, E.rps[0].id);
    await mesa(E, E.gerente.c, [{ reserva: r, consumos: [50000] }]);
    revisar((await comision(r)) === null, "antro con pago por día: el cuadre no genera comisión por reserva");
    revisar(((await E.rps[0].c.rpc("rp_progreso_cuota")).data)?.tiene_cuota === false, "y el RP no ve cuota");
  }

  // --- Reabrir: una mesa cuadrada no se reabre ni recalcula ---
  {
    const r = await reserva(B, B.rps[0].id);
    const { sesion } = await mesa(B, B.gerente.c, [{ reserva: r, consumos: [1000] }]);
    const re = await B.gerente.c.rpc("caja_reabrir_mesa", { p_sesion_id: sesion, p_motivo: "Prueba" });
    revisar(!!re.error, "una mesa cuadrada no se reabre", re.error?.message);
    const { count } = await svc.from("commissions").select("id", { count: "exact", head: true }).eq("reservation_id", r);
    revisar(count === 1, "y la comisión no se duplica");
  }

  // --- Nómina = comisiones ---
  for (const club of [A, B, C, D]) {
    const sem = semanaIsoDe(club.noche);
    const nom = ok(await club.gerente.c.rpc("nomina_semana", { p_club_id: club.id, p_anio: sem.anio, p_semana: sem.semana }), "nómina");
    const { data: coms } = await svc.from("commissions").select("rp_id, monto, status, reservations!inner(club_id)").eq("tipo", "rp").eq("reservations.club_id", club.id);
    const porRp = {};
    for (const c of coms ?? []) if (c.status !== "anulada") porRp[c.rp_id] = (porRp[c.rp_id] ?? 0) + Math.round(Number(c.monto) * 100);
    const iguales = Object.entries(porRp).every(([rp, cent]) => Number(nom.find((f) => f.rp_id === rp)?.comision_centavos ?? -1) === cent);
    revisar(iguales, `nómina del antro ${club.clave}: lo de cada RP es la suma de sus comisiones no anuladas`, JSON.stringify({ porRp, nom: nom.map((f) => [f.rp_id, f.comision_centavos]) }));
  }
} catch (e) {
  revisar(false, "error inesperado: " + e.message);
} finally {
  const clubIds = clubs.map((c) => c.id);
  const db = await conectarDevEscritura();
  try {
    await db.q("begin");
    await db.q("set local antroapp.borrado_pruebas = 'on'");
    if (clubIds.length) {
      for (const t of ["caja_eventos", "caja_cuadres", "caja_pagos", "caja_consumos", "mesa_cuentas", "mesa_sesiones", "caja_noches", "caja_permisos"])
        await db.q(`delete from public.${t} where club_id = any($1::uuid[])`, [clubIds]);
      await db.q("delete from public.commissions where reservation_id in (select id from public.reservations where club_id = any($1::uuid[]))", [clubIds]);
      for (const t of ["config_rp_cambios", "reglas_comision", "club_config_rp", "rp_comision_overrides", "reservations", "club_tables"])
        await db.q(`delete from public.${t} where club_id = any($1::uuid[])`, [clubIds]);
    }
    if (ids.length) await db.q("delete from public.profiles where id = any($1::uuid[])", [ids]);
    if (clubIds.length) await db.q("delete from public.clubs where id = any($1::uuid[])", [clubIds]);
    await db.q("commit");
  } catch (e) {
    await db.q("rollback");
    console.log("Limpieza falló: " + e.message);
  } finally {
    await db.fin();
  }
  for (const id of ids) await svc.auth.admin.deleteUser(id);
  console.log(`\nLimpieza: ${clubIds.length} antros y ${ids.length} cuentas de prueba borrados.`);
  console.log(`\nHallazgos (${hallazgos.length}):`);
  for (const h of hallazgos) console.log("  - " + h);
  console.log(`\n${pasan} pasan, ${fallan} fallan`);
  if (fallan) process.exitCode = 1;
}
