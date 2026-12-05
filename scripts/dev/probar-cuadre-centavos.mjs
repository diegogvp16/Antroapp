// Cobertura del CUADRE y el CIERRE DE NOCHE al centavo, contra antroapp-dev.
// No cambia ninguna regla: arma una noche completa por el camino real (RPC
// con sesiones de gerente y staff) y compara cada cifra contra la suma
// directa de los renglones, contra lo que calcula el navegador
// (lib/domain/caja.ts, lib/domain/propinas.ts, lib/domain/cierre-noche.ts)
// y contra los reportes de la base.
//
//   node scripts/dev/probar-cuadre-centavos.mjs
//
// Casos: centavos sueltos, consumos anulados, pagos parciales en efectivo,
// tarjeta y otro, pago anulado y vuelto a cobrar, cobro repetido con la misma
// clave, pago por cuenta, varias cuentas (reserva de RP y walk-in) y varios
// grupos en la misma mesa, grupo que se va sin consumir, mesa reabierta,
// montos grandes, propinas al cobrar y sueltas (con y sin mesa, anuladas),
// reparto de propinas con residuo, cierre con faltante de efectivo, y que
// después del cierre ya no entra nada. Al final corre verificar-cuadre sobre
// el antro de prueba y borra todo lo que creó.
import { createRequire } from "node:module";
import { randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { verificarEnvDev, conectarDevEscritura } from "../db/conexion.mjs";
import { importarTs } from "./cargar-ts.mjs";

const env = verificarEnvDev();
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const { createClient } = createRequire(path.join(RAIZ, "package.json"))("@supabase/supabase-js");
const caja = await importarTs("../../lib/domain/caja.ts", import.meta.url);
const { totalPropinas } = await importarTs("../../lib/domain/propinas.ts", import.meta.url);
const { normalizarReporte } = await importarTs("../../lib/domain/cierre-noche.ts", import.meta.url);
const opts = { auth: { persistSession: false, autoRefreshToken: false } };
const svc = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, opts);

let pasan = 0, fallan = 0;
function revisar(cond, texto, detalle = "") {
  if (cond) pasan++; else fallan++;
  console.log((cond ? "OK     " : "FALLA  ") + texto + (cond || !detalle ? "" : "  — " + detalle));
  return cond;
}
const ok = (r, d) => { if (r.error) throw new Error(`${d}: ${r.error.message}`); return r.data; };
// Espera que la llamada falle con un mensaje que contenga `parte`.
async function rechaza(promesa, parte, texto) {
  const r = await promesa;
  revisar(Boolean(r.error) && r.error.message.includes(parte), texto, r.error ? r.error.message : "no dio error");
}

const sql1 = async (texto, params) => {
  const c = await conectarDevEscritura();
  try { return (await c.q(texto, params))[0] ?? null; } finally { await c.fin(); }
};

const TAG = "cuadre" + randomUUID().slice(0, 6);
const PASS = "Prueba-" + randomUUID();
const ids = [];
let clubId = null;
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

// Modelo esperado de la noche, armado aquí a mano (independiente del SQL).
const esperado = { sesiones: new Map(), propinas: { efectivo: 0, tarjeta: 0, otro: 0 } };
const ses = (id) => {
  if (!esperado.sesiones.has(id)) esperado.sesiones.set(id, { registrado: 0, efectivo: 0, tarjeta: 0, otro: 0 });
  return esperado.sesiones.get(id);
};

try {
  const dueno = await cuenta("dueno", "dueno");
  const club = ok(await svc.from("clubs").insert({ nombre: `Antro ${TAG}`, direccion: "Calle 1", horario: "Vie", dueno_id: dueno.id, pago_rp_modo: "reserva", comision_tipo: "fijo", comision_monto: 100, comision_desbloqueo_reservas: 0 }).select("id").single(), "club");
  clubId = club.id;
  const mesas = ok(await svc.from("club_tables").insert(Array.from({ length: 8 }, (_, i) => ({ club_id: clubId, numero: String(i + 1), capacidad: 8 }))).select("id, numero"), "mesas")
    .sort((a, b) => Number(a.numero) - Number(b.numero)).map((m) => m.id);
  ok(await svc.from("club_funciones").insert({ club_id: clubId, funcion: "propinas", activa: true }), "propinas activas");
  const g = (await cuenta("gerente", "gerente", clubId)).c;
  const staff = [];
  for (let i = 0; i < 3; i++) staff.push(await cuenta(`staff${i}`, "staff", clubId));
  const s0 = staff[0].c;
  const rp = await cuenta("rp", "rp", clubId);
  const noche = hoyMx();
  const reserva = async () => {
    const r = { id: randomUUID(), cliente_nombre: `Cliente ${TAG}`, cliente_telefono: "0000000777", personas: 4, status: "usada", puerta_estado: "entro", entrada_en: new Date().toISOString(), source: "rp", rp_id: rp.id, club_id: clubId, fecha: noche, qr_code: `antro-${randomUUID()}` };
    ok(await svc.from("reservations").insert(r), "reserva");
    return r.id;
  };
  const consumo = async (quien, sesion, cta, m) => {
    const id = ok(await quien.rpc("caja_registrar_consumo", { p_cuenta_id: cta, p_monto_centavos: m, p_concepto: "Prueba" }), "consumo");
    ses(sesion).registrado += m;
    return { id, m, sesion };
  };
  const anularConsumo = async (quien, c) => {
    ok(await quien.rpc("caja_anular_consumo", { p_consumo_id: c.id, p_motivo: "Error de captura" }), "anular consumo");
    ses(c.sesion).registrado -= c.m;
  };
  const pago = async (quien, sesion, metodo, m, extra = {}) => {
    const id = ok(await quien.rpc("caja_registrar_pago", { p_sesion_id: sesion, p_cuenta_id: extra.cuenta ?? null, p_metodo: metodo, p_monto_centavos: m, p_clave: extra.clave ?? null, p_saldo_esperado: extra.saldo ?? null, p_propina_centavos: extra.propina ?? 0 }), "pago " + metodo);
    if (!extra.repetido) {
      ses(sesion)[metodo] += m;
      esperado.propinas[metodo] += extra.propina ?? 0;
    }
    return { id, m, metodo, sesion, propina: extra.propina ?? 0 };
  };
  const saldo = (sesion) => { const s = ses(sesion); return s.registrado - (s.efectivo + s.tarjeta + s.otro); };

  // ---------------------------------------------------------------- Mesa 1
  // Una reserva de RP, centavos sueltos, un consumo anulado, tres pagos
  // parciales (efectivo, tarjeta con propina, otro) con el saldo que vio el staff.
  console.log("-- Mesa 1: centavos sueltos, anulado y pagos parciales");
  const m1 = ok(await s0.rpc("caja_abrir_mesa", { p_mesa_id: mesas[0] }), "abrir mesa 1");
  const c1 = ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m1, p_reservation_id: await reserva() }), "sentar");
  await consumo(s0, m1, c1, 12345);
  const x1 = await consumo(s0, m1, c1, 6789);
  await consumo(s0, m1, c1, 1);
  await consumo(s0, m1, c1, 99);
  await anularConsumo(g, x1);
  await pago(s0, m1, "efectivo", 5001, { saldo: saldo(m1) });
  await rechaza(s0.rpc("caja_registrar_pago", { p_sesion_id: m1, p_cuenta_id: null, p_metodo: "tarjeta", p_monto_centavos: 100, p_saldo_esperado: saldo(m1) + 1 }),
    "El saldo de la mesa cambió", "cobro con un saldo viejo: se rechaza y no cobra");
  await pago(s0, m1, "tarjeta", 4000, { saldo: saldo(m1), propina: 1550 });
  await rechaza(s0.rpc("caja_cerrar_mesa", { p_sesion_id: m1 }), "saldo pendiente", "no cierra con saldo pendiente");
  await pago(s0, m1, "otro", saldo(m1), { saldo: saldo(m1) });
  revisar(saldo(m1) === 0, `mesa 1: saldo 0 (consumo ${ses(m1).registrado})`);
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m1 }), "cerrar mesa 1");

  // ---------------------------------------------------------------- Mesa 2
  // Tres grupos en la misma mesa: (A) reserva + walk-in pagando cada cuenta,
  // con un cobro repetido por la misma clave; (B) monto grande; (C) se va
  // sin consumir.
  console.log("-- Mesa 2: tres grupos, pago por cuenta, clave repetida, monto grande, grupo sin consumo");
  const m2a = ok(await s0.rpc("caja_abrir_mesa", { p_mesa_id: mesas[1] }), "abrir mesa 2 grupo A");
  const c2r = ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m2a, p_reservation_id: await reserva() }), "sentar reserva");
  const c2w = ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m2a, p_cliente_nombre: "Walk-in " + TAG, p_personas: 3 }), "sentar walk-in");
  await consumo(s0, m2a, c2r, 33333);
  await consumo(s0, m2a, c2w, 77777);
  await consumo(s0, m2a, c2w, 5);
  const clave = randomUUID();
  const p2 = await pago(s0, m2a, "tarjeta", 33333, { cuenta: c2r, clave });
  const p2bis = await pago(s0, m2a, "tarjeta", 33333, { cuenta: c2r, clave, repetido: true });
  revisar(p2.id === p2bis.id, "el mismo cobro enviado dos veces (misma clave) queda una sola vez");
  await rechaza(s0.rpc("caja_registrar_pago", { p_sesion_id: m2a, p_cuenta_id: c2r, p_metodo: "efectivo", p_monto_centavos: 33333, p_clave: clave }),
    "con otros datos", "la misma clave con otros datos se rechaza");
  await pago(s0, m2a, "efectivo", 77782, { cuenta: c2w });
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m2a }), "cerrar grupo A");
  ok(await g.rpc("caja_cuadrar_mesa", { p_sesion_id: m2a, p_notas: "Grupo A" }), "cuadrar grupo A");
  await rechaza(s0.rpc("caja_registrar_consumo", { p_cuenta_id: c2r, p_monto_centavos: 100, p_concepto: "Tarde" }), "", "grupo A cuadrado: ya no acepta consumos");

  const m2b = ok(await s0.rpc("caja_abrir_mesa", { p_mesa_id: mesas[1] }), "abrir mesa 2 grupo B");
  revisar(m2b !== m2a, "la mesa cuadrada abre una sesión nueva para el siguiente grupo");
  const c2b = ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m2b, p_cliente_nombre: "Mesa grande " + TAG, p_personas: 12 }), "sentar grupo B");
  await consumo(s0, m2b, c2b, 99_999_999);
  await consumo(s0, m2b, c2b, 1);
  await pago(s0, m2b, "tarjeta", 60_000_000);
  await pago(s0, m2b, "efectivo", 39_999_999);
  await pago(s0, m2b, "otro", 1);
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m2b }), "cerrar grupo B");
  ok(await g.rpc("caja_cuadrar_mesa", { p_sesion_id: m2b }), "cuadrar grupo B");

  const m2c = ok(await s0.rpc("caja_abrir_mesa", { p_mesa_id: mesas[1] }), "abrir mesa 2 grupo C");
  ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m2c, p_reservation_id: await reserva() }), "sentar grupo C");
  ses(m2c);
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m2c }), "cerrar grupo C sin consumo");
  ok(await g.rpc("caja_cuadrar_mesa", { p_sesion_id: m2c }), "cuadrar grupo C");

  // ---------------------------------------------------------------- Mesa 3
  // Pago anulado y vuelto a cobrar; mesa cerrada, reabierta para un cargo
  // tardío y cerrada otra vez. Propina al cobrar anulada sola.
  console.log("-- Mesa 3: pago anulado, reapertura y propina de cobro anulada");
  const m3 = ok(await s0.rpc("caja_abrir_mesa", { p_mesa_id: mesas[2] }), "abrir mesa 3");
  const c3 = ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m3, p_cliente_nombre: "Walk-in 3 " + TAG, p_personas: 2 }), "sentar");
  await consumo(s0, m3, c3, 45050);
  const mal = await pago(s0, m3, "tarjeta", 45050, { propina: 999 });
  ok(await g.rpc("caja_anular_pago", { p_pago_id: mal.id, p_motivo: "Terminal rechazó" }), "anular pago");
  ses(m3).tarjeta -= 45050;
  esperado.propinas.tarjeta -= 999; // la propina del cobro anulado tampoco cuenta
  await rechaza(s0.rpc("caja_cerrar_mesa", { p_sesion_id: m3 }), "saldo pendiente", "pago anulado: la mesa vuelve a deber");
  const conPropina = await pago(s0, m3, "efectivo", 45050, { propina: 4505 });
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m3 }), "cerrar mesa 3");
  ok(await g.rpc("caja_reabrir_mesa", { p_sesion_id: m3, p_motivo: "Faltó una botella" }), "reabrir");
  await consumo(s0, m3, c3, 120001);
  await pago(s0, m3, "tarjeta", 120001);
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m3 }), "cerrar mesa 3 otra vez");
  ok(await g.rpc("propinas_anular_de_cobro", { p_pago_id: conPropina.id, p_motivo: "Se capturó de más" }), "anular propina del cobro");
  esperado.propinas.efectivo -= 4505;
  revisar(saldo(m3) === 0, "mesa 3: saldo 0 después de reabrir y cobrar el cargo tardío");

  // --------------------------------------------------------------- Propinas sueltas
  console.log("-- Propinas sueltas");
  const nocheId = ok(await svc.from("mesa_sesiones").select("noche_id").eq("id", m1).single(), "noche").noche_id;
  const prop = async (quien, metodo, m, sesion = null, cta = null) => {
    const id = ok(await quien.rpc("caja_registrar_propina", { p_noche_id: nocheId, p_sesion_id: sesion, p_cuenta_id: cta, p_metodo: metodo, p_monto_centavos: m }), "propina suelta");
    esperado.propinas[metodo] += m;
    return { id, m, metodo };
  };
  await prop(s0, "efectivo", 2001, m1, c1);
  await prop(staff[1].c, "tarjeta", 333);
  await prop(staff[2].c, "efectivo", 1); // sin mesa: deja un residuo de 1 centavo en el reparto
  const pAnular = await prop(s0, "otro", 777, m3);
  ok(await g.rpc("caja_anular_propina", { p_propina_id: pAnular.id, p_motivo: "Duplicada" }), "anular propina suelta");
  esperado.propinas.otro -= 777;
  await rechaza(s0.rpc("caja_registrar_propina", { p_noche_id: nocheId, p_sesion_id: m2a, p_cuenta_id: null, p_metodo: "efectivo", p_monto_centavos: 100 }),
    "ya está cuadrada", "propina en una mesa cuadrada: se pide sin mesa");

  // --------------------------------------------------------------- Cuadres de mesa
  ok(await g.rpc("caja_cuadrar_mesa", { p_sesion_id: m1 }), "cuadrar mesa 1");
  // Mesa 4 queda abierta para probar que la noche no cierra.
  const m4 = ok(await s0.rpc("caja_abrir_mesa", { p_mesa_id: mesas[3] }), "abrir mesa 4");
  const c4 = ok(await s0.rpc("caja_sentar_cliente", { p_sesion_id: m4, p_cliente_nombre: "Walk-in 4 " + TAG, p_personas: 2 }), "sentar");
  await consumo(s0, m4, c4, 10);
  await rechaza(g.rpc("caja_cerrar_noche", { p_noche_id: nocheId, p_contado_efectivo_centavos: 0, p_contado_tarjeta_centavos: 0, p_contado_otro_centavos: 0 }),
    "Faltan 2 mesas por cuadrar", "la noche no cierra con mesas sin cuadrar (mesa 3 cerrada y mesa 4 abierta)");
  await pago(s0, m4, "efectivo", 10);
  ok(await s0.rpc("caja_cerrar_mesa", { p_sesion_id: m4 }), "cerrar mesa 4");
  ok(await g.rpc("caja_cuadrar_mesa", { p_sesion_id: m4 }), "cuadrar mesa 4");
  ok(await g.rpc("caja_cuadrar_mesa", { p_sesion_id: m3 }), "cuadrar mesa 3");

  console.log("-- Cuadre de cada mesa contra el modelo, los renglones y el navegador");
  const consumos = ok(await g.from("caja_consumos").select("id, sesion_id, cuenta_id, monto_centavos, anulado").eq("noche_id", nocheId), "consumos (gerente)");
  const pagos = ok(await g.from("caja_pagos").select("id, sesion_id, cuenta_id, metodo, monto_centavos, anulado, propina_centavos").eq("noche_id", nocheId), "pagos (gerente)");
  const cuadres = ok(await svc.from("caja_cuadres").select("*").eq("noche_id", nocheId), "cuadres");
  for (const [sid, e] of esperado.sesiones) {
    const q = cuadres.find((x) => x.tipo === "mesa" && x.sesion_id === sid);
    const nav = caja.resumenSesion(sid, consumos, pagos);
    // caja_totales_sesion es interna (sin EXECUTE para la API): por SQL directo.
    const t = await sql1("select * from public.caja_totales_sesion($1)", [sid]);
    const guardado = q && [Number(q.registrado_centavos), Number(q.cobrado_efectivo_centavos), Number(q.cobrado_tarjeta_centavos), Number(q.cobrado_otro_centavos), Number(q.saldo_sin_cobrar_centavos)];
    const modelo = [e.registrado, e.efectivo, e.tarjeta, e.otro, 0];
    const delNav = [nav.consumido, nav.porMetodo.efectivo, nav.porMetodo.tarjeta, nav.porMetodo.otro, nav.saldo];
    const deBase = [Number(t.registrado), Number(t.efectivo), Number(t.tarjeta), Number(t.otro), Number(t.registrado) - Number(t.efectivo) - Number(t.tarjeta) - Number(t.otro)];
    const igual = JSON.stringify(guardado) === JSON.stringify(modelo) && JSON.stringify(delNav) === JSON.stringify(modelo) && JSON.stringify(deBase) === JSON.stringify(modelo);
    revisar(igual, `cuadre ${sid.slice(0, 8)}: consumo ${e.registrado} = efectivo ${e.efectivo} + tarjeta ${e.tarjeta} + otro ${e.otro} (guardado = modelo = navegador = base)`,
      JSON.stringify({ guardado, modelo, delNav, deBase }));
  }
  revisar(cuadres.filter((x) => x.tipo === "mesa").length === esperado.sesiones.size, `un cuadre por grupo (${esperado.sesiones.size}), ni más ni menos`);

  // --------------------------------------------------------------- Cierre de la noche
  console.log("-- Cierre de la noche");
  const total = { registrado: 0, efectivo: 0, tarjeta: 0, otro: 0 };
  for (const e of esperado.sesiones.values()) for (const k of Object.keys(total)) total[k] += e[k];
  const propNav = totalPropinas(pagos, ok(await g.from("caja_propinas").select("anulado, metodo, monto_centavos").eq("noche_id", nocheId), "propinas"),
    new Set(ok(await svc.from("propinas_cobro_anuladas").select("pago_id").eq("noche_id", nocheId), "propinas anuladas").map((x) => x.pago_id)));
  revisar(["efectivo", "tarjeta", "otro"].every((k) => propNav.porMetodo[k] === esperado.propinas[k]), `propinas por método (navegador = modelo): ${JSON.stringify(esperado.propinas)}`, JSON.stringify(propNav.porMetodo));
  const repProp = ok(await g.rpc("propinas_reporte_noche", { p_club_id: clubId, p_fecha: noche }), "reporte de propinas");
  const mismoPorMetodo = (x, y) => ["efectivo", "tarjeta", "otro"].every((k) => Number(x?.[k]) === Number(y?.[k]));
  revisar(Number(repProp.total_centavos) === propNav.total && mismoPorMetodo(repProp.por_metodo, esperado.propinas),
    `reporte de propinas de la base = navegador (${propNav.total})`, JSON.stringify(repProp.por_metodo));
  const sumaMesas = (repProp.por_mesa ?? []).reduce((s, x) => s + Number(x.total_centavos), 0);
  revisar(sumaMesas === propNav.total, "propinas por mesa (incluida «sin mesa») suman el total");

  // Faltan 50 centavos de efectivo en el conteo físico; tarjeta y otro exactos.
  const contado = { efectivo: total.efectivo - 50, tarjeta: total.tarjeta, otro: total.otro };
  await rechaza(g.rpc("caja_cerrar_noche", { p_noche_id: nocheId, p_contado_efectivo_centavos: -1, p_contado_tarjeta_centavos: 0, p_contado_otro_centavos: 0 }),
    "Captura el conteo", "conteo negativo: se rechaza");
  ok(await g.rpc("caja_cerrar_noche", { p_noche_id: nocheId, p_contado_efectivo_centavos: contado.efectivo, p_contado_tarjeta_centavos: contado.tarjeta, p_contado_otro_centavos: contado.otro, p_notas: "Prueba" }), "cerrar noche");
  const qn = ok(await svc.from("caja_cuadres").select("*").eq("noche_id", nocheId).eq("tipo", "noche").single(), "cuadre de la noche");
  const sumaCuadres = (k) => cuadres.filter((x) => x.tipo === "mesa").reduce((s, x) => s + Number(x[k]), 0);
  revisar(Number(qn.registrado_centavos) === total.registrado && sumaCuadres("registrado_centavos") === total.registrado,
    `noche: consumo ${total.registrado} = suma de los cuadres de mesa = modelo`);
  revisar(Number(qn.cobrado_efectivo_centavos) === total.efectivo && Number(qn.cobrado_tarjeta_centavos) === total.tarjeta && Number(qn.cobrado_otro_centavos) === total.otro
    && sumaCuadres("cobrado_efectivo_centavos") === total.efectivo && sumaCuadres("cobrado_tarjeta_centavos") === total.tarjeta && sumaCuadres("cobrado_otro_centavos") === total.otro,
    `noche: cobrado por método = suma de los cuadres de mesa (${total.efectivo} / ${total.tarjeta} / ${total.otro})`);
  revisar(Number(qn.saldo_sin_cobrar_centavos) === 0, "noche: sin saldo por cobrar");
  const difNav = caja.diferenciaConteo(contado, caja.cobradoPorMetodo(pagos));
  revisar(Number(qn.diferencia_centavos) === -50 && difNav === -50, "noche: faltante de 50 centavos (base = navegador = -50)", `${qn.diferencia_centavos} / ${difNav}`);
  revisar(Number(qn.registrado_centavos) + 0 === caja.sumarVigentes(consumos), "noche: consumo = suma de renglones vigentes que lee el gerente");

  const rep = normalizarReporte(ok(await g.rpc("reporte_cierre_noche", { p_club_id: clubId, p_fecha: noche }), "reporte de cierre"));
  revisar(rep.consumo.total_centavos === total.registrado && rep.cobros.total_centavos === total.efectivo + total.tarjeta + total.otro && rep.cobros.por_cobrar_centavos === 0,
    "reporte de cierre: consumo y cobros = caja", JSON.stringify({ consumo: rep.consumo.total_centavos, cobros: rep.cobros }));
  revisar(rep.cobros.efectivo_centavos === total.efectivo && rep.cobros.tarjeta_centavos === total.tarjeta && rep.cobros.otro_centavos === total.otro, "reporte de cierre: cobros por método = caja");
  revisar(rep.cuadre?.diferencia_centavos === -50 && rep.cuadre?.registrado_centavos === total.registrado, "reporte de cierre: el cuadre guardado de la noche");
  revisar(rep.consumo.con_reserva_centavos + rep.consumo.sin_reserva_centavos === rep.consumo.total_centavos, "reporte de cierre: con reserva + sin reserva = total");
  revisar(rep.anulaciones.consumos === 1 && rep.anulaciones.consumos_centavos === 6789 && rep.anulaciones.cobros === 1 && rep.anulaciones.cobros_centavos === 45050 && rep.anulaciones.mesas_reabiertas === 1,
    "reporte de cierre: anulaciones (1 consumo de 6,789, 1 cobro de 45,050) y 1 reapertura", JSON.stringify(rep.anulaciones));
  revisar(rep.mesas.grupos === 6 && rep.mesas.grupos_cuadrados === 6 && rep.mesas.mesas_varios_grupos === 1 && rep.mesas.mesas_usadas === 4,
    "reporte de cierre: 6 grupos cuadrados en 4 mesas, una con varios grupos", JSON.stringify(rep.mesas));
  revisar(rep.noche.estado === "cerrada", "reporte de cierre: noche cerrada");

  console.log("-- Después del cierre");
  await rechaza(s0.rpc("caja_registrar_propina", { p_noche_id: nocheId, p_sesion_id: null, p_cuenta_id: null, p_metodo: "efectivo", p_monto_centavos: 100 }),
    "La noche ya está cerrada", "ya no entran propinas");
  await rechaza(g.rpc("caja_cerrar_noche", { p_noche_id: nocheId, p_contado_efectivo_centavos: 0, p_contado_tarjeta_centavos: 0, p_contado_otro_centavos: 0 }),
    "ya está cerrada", "no se cierra dos veces");
  await rechaza(g.rpc("caja_reabrir_mesa", { p_sesion_id: m1, p_motivo: "Intento" }), "", "una mesa cuadrada no se reabre");

  // --------------------------------------------------------------- Reparto de propinas
  console.log("-- Reparto de propinas (residuo al centavo)");
  ok(await g.rpc("propinas_config_guardar", { p_club_id: clubId, p_pct_personal: 85, p_pct_rp: 10, p_pct_casa: 5, p_incluye_gerente: false }), "regla de propinas");
  const part = staff.map((s) => s.id);
  const lineas = ok(await g.rpc("propinas_calcular", { p_noche_id: nocheId, p_participantes: part, p_pct_personal: 85, p_pct_rp: 10, p_pct_casa: 5, p_incluye_gerente: false }), "calcular reparto");
  const sumaLineas = lineas.reduce((s, l) => s + Number(l.monto_centavos), 0);
  revisar(sumaLineas === propNav.total, `reparto: las líneas suman el total de propinas (${sumaLineas} = ${propNav.total})`, JSON.stringify(lineas));
  const personal = lineas.filter((l) => l.tipo === "personal").map((l) => Number(l.monto_centavos));
  revisar(personal.length === 3 && Math.max(...personal) - Math.min(...personal) <= 1, `reparto: el personal recibe partes iguales con diferencia de a lo más un centavo (${personal.join(", ")})`);
  revisar(new Set(personal).size === 2, "reparto: el caso sí tiene residuo (no todas las partes son iguales)");
  ok(await g.rpc("propinas_repartir", { p_noche_id: nocheId, p_participantes: part, p_total_visto: propNav.total, p_pct_personal: 85, p_pct_rp: 10, p_pct_casa: 5, p_incluye_gerente: false }), "repartir");
  const guardadas = ok(await svc.from("propinas_reparto_lineas").select("monto_centavos").eq("club_id", clubId), "líneas guardadas");
  revisar(guardadas.reduce((s, l) => s + Number(l.monto_centavos), 0) === propNav.total, "reparto guardado: suma = total de propinas");
  const qn2 = ok(await svc.from("caja_cuadres").select("registrado_centavos, cobrado_efectivo_centavos, cobrado_tarjeta_centavos, cobrado_otro_centavos, diferencia_centavos").eq("noche_id", nocheId).eq("tipo", "noche").single(), "cuadre de la noche");
  revisar(Number(qn2.registrado_centavos) === total.registrado && Number(qn2.diferencia_centavos) === -50, "las propinas no mueven el cuadre ni el cierre");

  // --------------------------------------------------------------- Comisión
  const coms = ok(await svc.from("commissions").select("monto, reservation_id").eq("tipo", "rp").eq("rp_id", rp.id), "comisiones");
  revisar(coms.length === 2 && coms.every((c) => Math.round(Number(c.monto) * 100) === 10000),
    "comisión: 2 reservas de RP con consumo ($100 fijo cada una); la del grupo que no consumió no genera", JSON.stringify(coms));

  // --------------------------------------------------------------- verificar-cuadre
  console.log("-- verificar-cuadre sobre el antro de prueba (solo lectura)");
  try {
    const salida = execFileSync(process.execPath, [path.join(RAIZ, "scripts/verificar-cuadre.mjs"), `--club=${clubId}`], { cwd: RAIZ, encoding: "utf8" });
    const linea = salida.trim().split("\n").filter((l) => /diferencia|revisi/i.test(l)).slice(-2).join(" · ");
    revisar(true, "verificar-cuadre sin diferencias: " + linea);
  } catch (e) {
    revisar(false, "verificar-cuadre encontró diferencias", (e.stdout ?? e.message).toString().slice(-600));
  }
} catch (e) {
  revisar(false, "error inesperado: " + e.message);
} finally {
  const db = await conectarDevEscritura();
  try {
    await db.q("begin");
    await db.q("set local antroapp.borrado_pruebas = 'on'");
    if (clubId) {
      const c = [clubId];
      for (const t of ["propinas_reparto_lineas", "propinas_repartos", "propinas_cobro_anuladas", "caja_propinas", "propinas_config", "club_funciones",
        "caja_eventos", "caja_cuadres", "caja_pagos", "caja_consumos", "mesa_cuentas", "mesa_sesiones", "caja_noches", "caja_permisos"])
        await db.q(`delete from public.${t} where club_id = any($1::uuid[])`, [c]);
      await db.q("delete from public.commissions where reservation_id in (select id from public.reservations where club_id = any($1::uuid[]))", [c]);
      for (const t of ["reservations", "club_tables"]) await db.q(`delete from public.${t} where club_id = any($1::uuid[])`, [c]);
    }
    if (ids.length) await db.q("delete from public.profiles where id = any($1::uuid[])", [ids]);
    if (clubId) await db.q("delete from public.clubs where id = $1", [clubId]);
    await db.q("commit");
  } catch (e) {
    await db.q("rollback");
    console.log("Limpieza falló: " + e.message);
    process.exitCode = 1;
  } finally {
    await db.fin();
  }
  for (const id of ids) await svc.auth.admin.deleteUser(id);
  console.log(`\nLimpieza: ${clubId ? 1 : 0} antro y ${ids.length} cuentas de prueba borrados.`);
  console.log(`\n${pasan} pasan, ${fallan} fallan`);
  if (fallan) process.exitCode = 1;
}
