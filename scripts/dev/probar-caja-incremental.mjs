// SOLO DEV. Caja incremental (bandera NEXT_PUBLIC_CAJA_INCREMENTAL,
// sql/post-junta-6/10-caja-incremental.sql, docs/caja-incremental.md).
//
//   node scripts/dev/probar-caja-incremental.mjs base
//      Sin navegador: corre el MISMO motor de la app (lib/caja-incremental.ts,
//      importado tal cual) con sesiones reales contra antroapp-dev. Permisos de
//      caja_cambios_noche; cada tipo de cambio (puerta, abrir, sentar, consumo,
//      cobro, anular, cerrar, reabrir, cuadrar, mesa nueva, segundo grupo,
//      cerrar la noche); transacciones que terminan en otro orden; control que
//      detecta lo que falta; respuestas perdidas a media sincronización;
//      sincronizaciones juntas; 3 sesiones operando al azar con 2 teléfonos
//      revisando; al final, lo que armó cada teléfono contra una descarga
//      completa CAMPO POR CAMPO, y el cuadre (scripts/verificar-cuadre.mjs).
//
//   PLAYWRIGHT_DESDE=<carpeta> node scripts/dev/probar-caja-incremental.mjs navegador --base=http://localhost:3042
//      La app con la bandera prendida (build de producción contra dev). 3
//      teléfonos con /staff/caja: uno con red lenta (CDP), uno con red que se
//      corta (peticiones abortadas y respuestas perdidas después de que la
//      base respondió) y uno normal, mientras otras sesiones operan. Al final
//      cada teléfono = descarga completa, campo por campo. Pantalla oculta:
//      ninguna revisión; al volver a verse, una de inmediato.
//
//   PLAYWRIGHT_DESDE=<carpeta> node scripts/dev/probar-caja-incremental.mjs medir --bases=http://localhost:3041,http://localhost:3042 [--segundos=120]
//      Mide MB por hora y consultas por minuto de UN teléfono con la caja
//      abierta mientras 7 actores operan (como probar-carga-noche: 4 staff y
//      3 gerentes, 0.3–1 s entre operaciones), con la misma noche (60 mesas,
//      500 reservas, ~1,200 consumos) para cada app de la lista, una tras
//      otra (p. ej. la de la bandera apagada y la de la bandera prendida).
//
//   node scripts/dev/probar-caja-incremental.mjs limpiar-restos
//      Borra antros "T n7caja …" y cuentas t_n7caja_…@example.com que haya
//      dejado una corrida interrumpida.
//
// Cada modo arma su propio antro ("T n7caja <tag>", cuentas
// t_n7caja_<rol>_<tag>@example.com) y lo borra al terminar, aunque falle. No
// toca Club Demo Dev. Se niega a correr contra producción (verificarEnvDev,
// conectarDevEscritura) y solo acepta apps en localhost.

import { createRequire, registerHooks } from "node:module";
import { randomUUID } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { verificarEnvDev, conectarDevEscritura, REF_PROD } from "../db/conexion.mjs";

const env = verificarEnvDev();
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const req = createRequire(path.join(RAIZ, "package.json"));
const { createClient } = req("@supabase/supabase-js");

// Los .ts del motor se importan tal cual (Node quita los tipos). Sus imports
// relativos no llevan extensión: se resuelven a .ts.
registerHooks({
  resolve(spec, ctx, next) {
    try {
      return next(spec, ctx);
    } catch (e) {
      if (spec.startsWith(".") && !/\.[cm]?[jt]sx?$/.test(spec)) return next(spec + ".ts", ctx);
      throw e;
    }
  },
});
process.removeAllListeners("warning"); // el aviso de "module type" de los .ts
const dom = await import(pathToFileURL(path.join(RAIZ, "lib/domain/caja-incremental.ts")).href);
const { SincronizadorCaja } = await import(pathToFileURL(path.join(RAIZ, "lib/caja-incremental.ts")).href);

const MODO = process.argv[2] ?? "base";
const arg = (n, def = null) => process.argv.find((a) => a.startsWith(`--${n}=`))?.split("=").slice(1).join("=") ?? def;
const BASE = arg("base", "http://localhost:3042");
const BASES = (arg("bases") ?? BASE).split(",");
const SEGUNDOS = Number(arg("segundos", "120"));
for (const b of BASES)
  if (!/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(b) || b.includes(REF_PROD)) {
    console.log("ABORTO: la app debe ser local (contra antroapp-dev).");
    process.exit(1);
  }
const DIR = path.join(RAIZ, "screenshots-caja-incremental");
mkdirSync(DIR, { recursive: true });

const opciones = { auth: { persistSession: false, autoRefreshToken: false } };
const svc = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, opciones);
const nuevoAnon = (extra = {}) => createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, { ...opciones, ...extra });
const ok = (r, d) => {
  if (r.error) throw new Error(`${d}: ${r.error.message}`);
  return r.data;
};
const dormir = (ms) => new Promise((r) => setTimeout(r, ms));
const azar = (xs) => xs[Math.floor(Math.random() * xs.length)];

const resultados = [];
function revisar(nombre, paso, detalle = "") {
  resultados.push(paso);
  console.log(`${paso ? "PASA " : "FALLA"}  ${nombre}${detalle ? "  — " + detalle : ""}`);
}

// ---------------------------------------------------------------- columnas
// Copia de app/staff/caja/page.tsx (sin fase 2).
const COLUMNAS_SESION = "id, mesa_id, estado, abierta_por, abierta_en, cerrada_en, cuadrada_por, cuadrada_en";
const COLUMNAS_CUENTA = "id, sesion_id, reservation_id, rp_id, origen, cliente_nombre, personas, creada_en";
const COLUMNAS_CONSUMO =
  "id, sesion_id, cuenta_id, monto_centavos, concepto, registrado_por, registrado_en, anulado, anulado_por, anulado_en, motivo_anulacion, clave_cliente";
const COLUMNAS_PAGO =
  "id, sesion_id, cuenta_id, metodo, monto_centavos, referencia, registrado_por, registrado_en, anulado, anulado_por, anulado_en, motivo_anulacion, clave_cliente";
const COLUMNAS_CUADRE =
  "id, sesion_id, tipo, registrado_centavos, cobrado_efectivo_centavos, cobrado_tarjeta_centavos, cobrado_otro_centavos, saldo_sin_cobrar_centavos, contado_efectivo_centavos, contado_tarjeta_centavos, contado_otro_centavos, diferencia_centavos, notas, hecho_por, hecho_en";
const COLUMNAS = {
  sesiones: dom.listaColumnas(COLUMNAS_SESION),
  cuentas: dom.listaColumnas(COLUMNAS_CUENTA),
  consumos: dom.listaColumnas(COLUMNAS_CONSUMO),
  pagos: dom.listaColumnas(COLUMNAS_PAGO),
  cuadres: dom.listaColumnas(COLUMNAS_CUADRE),
};
const comparador = new Intl.Collator("es", { numeric: true, sensitivity: "base" });
const ordenarMesas = (m) => [...m].sort((a, b) => comparador.compare(String(a.numero), String(b.numero)));

// ---------------------------------------------------------------- descarga completa
// La misma que la página (cargarCaja con versiones), con la sesión que se le dé.
async function todas(armar, que) {
  const total = [];
  for (let desde = 0; ; desde += 1000) {
    const lote = ok(await armar().range(desde, desde + 999), que);
    total.push(...lote);
    if (lote.length < 1000) return total;
  }
}
async function descargaCompleta(c, clubId) {
  const fecha = ok(await c.rpc("club_fecha_operacion", { p_club_id: clubId }), "fecha");
  const [mesasR, nocheR, resR] = await Promise.all([
    c.from("club_tables").select("id, numero, capacidad").eq("club_id", clubId),
    c.from("caja_noches").select("id, club_id, fecha_operacion, estado, cerrada_en").eq("club_id", clubId).eq("fecha_operacion", fecha).maybeSingle(),
    c.from("reservations").select("id, cliente_nombre, personas, source, rp_id").eq("club_id", clubId).eq("fecha", fecha)
      .or("status.eq.usada,puerta_estado.eq.entro").order("cliente_nombre", { ascending: true }).order("id"),
  ]);
  const mesas = ordenarMesas(ok(mesasR, "mesas"));
  const noche = ok(nocheR, "noche");
  const reservas = ok(resR, "reservas");
  let sesiones = [], cuentas = [], consumos = [], pagos = [], cuadres = [];
  const versiones = dom.versionesVacias();
  if (noche) {
    const V = ", version_tx";
    [sesiones, consumos, pagos, cuadres, cuentas] = await Promise.all([
      todas(() => c.from("mesa_sesiones").select(COLUMNAS_SESION + V).eq("noche_id", noche.id).order("abierta_en").order("id"), "sesiones"),
      todas(() => c.from("caja_consumos").select(COLUMNAS_CONSUMO + V).eq("noche_id", noche.id).order("registrado_en").order("id"), "consumos"),
      todas(() => c.from("caja_pagos").select(COLUMNAS_PAGO + V).eq("noche_id", noche.id).order("registrado_en").order("id"), "pagos"),
      todas(() => c.from("caja_cuadres").select(COLUMNAS_CUADRE + V).eq("noche_id", noche.id).order("id"), "cuadres"),
      todas(() => c.from("mesa_cuentas").select(`${COLUMNAS_CUENTA}${V}, mesa_sesiones!inner(noche_id)`).eq("mesa_sesiones.noche_id", noche.id).order("creada_en").order("id"), "cuentas"),
    ]);
    cuentas = cuentas.map((x) => { const y = { ...x }; delete y.mesa_sesiones; return y; });
    for (const [t, filas] of Object.entries({ sesiones, cuentas, consumos, pagos, cuadres })) {
      const s = dom.separarVersiones(filas);
      versiones[t] = s.versiones;
      if (t === "sesiones") sesiones = s.filas;
      if (t === "cuentas") cuentas = s.filas;
      if (t === "consumos") consumos = s.filas;
      if (t === "pagos") pagos = s.filas;
      if (t === "cuadres") cuadres = s.filas;
    }
  }
  const sentadas = new Set(cuentas.map((x) => x.reservation_id).filter(Boolean));
  const reservasSentables = reservas.filter((r) => !sentadas.has(r.id));
  const ids = new Set();
  const ag = (id) => id && ids.add(id);
  cuentas.forEach((x) => ag(x.rp_id));
  reservasSentables.forEach((x) => ag(x.rp_id));
  sesiones.forEach((s) => { ag(s.abierta_por); ag(s.cuadrada_por); });
  [...consumos, ...pagos].forEach((k) => { ag(k.registrado_por); ag(k.anulado_por); });
  cuadres.forEach((q) => ag(q.hecho_por));
  const nombres = {};
  if (ids.size) for (const p of ok(await c.from("profiles").select("id, nombre").in("id", [...ids]), "nombres")) nombres[p.id] = p.nombre;
  return { fecha, datos: { noche, mesas, sesiones, cuentas, consumos, pagos, cuadres, reservasSentables, nombres, productos: [] }, versiones };
}

// Diferencias campo por campo entre lo que armó un teléfono y la verdad.
function comparar(tel, ver) {
  const d = [];
  const igual = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const difFila = (a, b) => {
    for (const k of new Set([...Object.keys(a ?? {}), ...Object.keys(b ?? {})])) if (!igual(a?.[k], b?.[k])) return `${k}: ${JSON.stringify(a?.[k])} ≠ ${JSON.stringify(b?.[k])}`;
    return null;
  };
  if (!tel) return ["el teléfono no tiene datos"];
  const x = difFila(tel.noche, ver.noche);
  if (x) d.push(`noche ${x}`);
  for (const t of ["mesas", "sesiones", "cuentas", "consumos", "pagos", "cuadres"]) {
    const A = tel[t], B = ver[t];
    if (A.length !== B.length) { d.push(`${t}: ${A.length} filas vs ${B.length}`); continue; }
    for (let i = 0; i < B.length; i++) {
      const f = difFila(A[i], B[i]);
      if (f) { d.push(`${t}[${i}] ${B[i].id.slice(0, 8)} ${f}`); break; }
    }
  }
  const porId = (xs) => [...xs].sort((a, b) => (a.id < b.id ? -1 : 1));
  const RA = porId(tel.reservasSentables), RB = porId(ver.reservasSentables);
  if (RA.length !== RB.length) d.push(`reservasSentables: ${RA.length} vs ${RB.length}`);
  else for (let i = 0; i < RB.length; i++) { const f = difFila(RA[i], RB[i]); if (f) { d.push(`reservasSentables ${f}`); break; } }
  for (const [id, n] of Object.entries(ver.nombres)) if (tel.nombres[id] !== n) { d.push(`nombre de ${id.slice(0, 8)}`); break; }
  return d;
}

// ---------------------------------------------------------------- escenario
const PRODUCTOS = [["Cerveza", 9000], ["Tequila", 15000], ["Botella whisky", 180000], ["Refresco", 4500], ["Agua", 3500], ["Shot", 8000], ["Mezcal", 16000], ["Botella vodka", 150000]];
function nuevoEscenario() {
  const tag = randomUUID().slice(0, 6);
  return { tag, pass: "N7caja-" + randomUUID(), clubId: randomUUID(), U: {}, S: {} };
}
async function crearUsuario(e, clave, role, conClub = true) {
  const email = `t_n7caja_${clave}_${e.tag}@example.com`;
  const u = ok(await svc.auth.admin.createUser({ email, password: e.pass, email_confirm: true }), "crear " + clave);
  ok(await svc.from("profiles").upsert({ id: u.user.id, nombre: `T n7caja ${clave} ${e.tag}`, role, club_id: conClub ? e.clubId : null, activo: true }), "perfil " + clave);
  e.U[clave] = { id: u.user.id, email };
  return u.user.id;
}
async function entrar(e, clave) {
  const c = nuevoAnon();
  const r = ok(await c.auth.signInWithPassword({ email: e.U[clave].email, password: e.pass }), "login " + clave);
  e.S[clave] = { c, session: r.session };
  return c;
}
async function crearClub(e, { mesas, reservas, personal }) {
  const dueno = await crearUsuario(e, "dueno", "dueno", false);
  ok(await svc.from("clubs").insert({ id: e.clubId, nombre: `T n7caja ${e.tag}`, direccion: "Calle Prueba 7", horario: "22:00-05:00", dueno_id: dueno, suscripcion_activa: false }), "club");
  ok(await svc.from("clubs").update({ estado_verificacion: "verificado", verificado_en: new Date().toISOString(), suscripcion_activa: true, pago_rp_modo: "reserva", comision_tipo: "fijo", comision_monto: 150, comision_desbloqueo_reservas: 0 }).eq("id", e.clubId), "publicar");
  for (const [clave, rol] of personal) await crearUsuario(e, clave, rol);
  const rps = Object.entries(e.U).filter(([k]) => k.startsWith("rp")).map(([, u]) => u.id);
  const ms = ok(await svc.from("club_tables").insert(Array.from({ length: mesas }, (_, i) => ({ club_id: e.clubId, numero: String(i + 1), capacidad: 6 + (i % 5) }))).select("id, numero"), "mesas");
  e.mesas = ordenarMesas(ms).map((m) => m.id);
  const db = await conectarDevEscritura();
  const [{ fecha }] = await db.q("select public.club_fecha_operacion($1)::text as fecha", [e.clubId]);
  await db.fin();
  e.fecha = fecha;
  e.reservas = Array.from({ length: reservas }, (_, i) => ({
    id: randomUUID(), cliente_nombre: `Cliente N7 ${String(i + 1).padStart(3, "0")}`, cliente_telefono: "0000000" + String(100 + (i % 900)),
    personas: 2 + (i % 5), status: "confirmada", source: rps.length && i % 7 ? "rp" : "organica", rp_id: rps.length && i % 7 ? rps[i % rps.length] : null,
    club_id: e.clubId, fecha, qr_code: `antro-${randomUUID()}`,
  }));
  for (let i = 0; i < e.reservas.length; i += 250) ok(await svc.from("reservations").insert(e.reservas.slice(i, i + 250)), "reservas");
}
async function limpiar(e) {
  if (!e) return;
  const ids = Object.values(e.U).map((u) => u.id);
  const db = await conectarDevEscritura();
  try {
    await db.q("begin");
    await db.q("set local antroapp.borrado_pruebas = 'on'");
    for (const t of ["caja_eventos", "caja_cuadres", "caja_pagos", "caja_consumos", "mesa_cuentas", "mesa_sesiones", "caja_noches", "caja_permisos"])
      await db.q(`delete from public.${t} where club_id = $1`, [e.clubId]);
    await db.q("delete from public.commissions where reservation_id in (select id from public.reservations where club_id = $1)", [e.clubId]);
    await db.q("delete from public.reservations where club_id = $1", [e.clubId]);
    await db.q("delete from public.club_tables where club_id = $1", [e.clubId]);
    // profiles.club_id → clubs y clubs.dueno_id → profiles: primero se suelta el dueño.
    await db.q("update public.clubs set dueno_id = null where id = $1", [e.clubId]);
    await db.q("delete from public.profiles where club_id = $1 or id = any($2::uuid[])", [e.clubId, ids]);
    await db.q("delete from public.clubs where id = $1", [e.clubId]);
    await db.q("commit");
  } catch (x) {
    await db.q("rollback").catch(() => {});
    console.log("  error en limpieza:", x.message);
  }
  for (const id of ids) await svc.auth.admin.deleteUser(id).catch(() => {});
  const [r] = await db.q(
    `select (select count(*) from public.clubs where nombre like $1)::int clubs, (select count(*) from public.profiles where nombre like $1)::int perfiles,
            (select count(*) from auth.users where email like $2)::int usuarios`,
    [`%n7caja ${e.tag}%`, `%n7caja%${e.tag}%`],
  );
  await db.fin();
  console.log(`Limpieza (restos): ${JSON.stringify(r)}`);
}
async function limpiarRestos() {
  const db = await conectarDevEscritura();
  const clubs = await db.q("select id, nombre from public.clubs where nombre like 'T n7caja %'");
  const usuarios = await db.q("select id, email from auth.users where email like 't\\_n7caja\\_%@example.com'");
  await db.fin();
  for (const c of clubs) await limpiar({ clubId: c.id, U: {}, tag: c.nombre.split(" ").pop() });
  const db2 = await conectarDevEscritura();
  if (usuarios.length) await db2.q("delete from public.profiles where id = any($1::uuid[])", [usuarios.map((u) => u.id)]);
  await db2.fin();
  for (const u of usuarios) await svc.auth.admin.deleteUser(u.id).catch(() => {});
  console.log(`Restos borrados: ${clubs.length} antros, ${usuarios.length} cuentas.`);
}

const llamar = async (c, fn, a) => ok(await c.rpc(fn, a), fn);
const consumo = (c, cuenta, monto = 9000, concepto = "1 × Cerveza") => llamar(c, "caja_registrar_consumo", { p_cuenta_id: cuenta, p_monto_centavos: monto, p_concepto: concepto, p_clave: randomUUID() });
const pago = (c, sesion, monto, saldo, metodo = "efectivo") => llamar(c, "caja_registrar_pago", { p_sesion_id: sesion, p_cuenta_id: null, p_metodo: metodo, p_monto_centavos: monto, p_clave: randomUUID(), p_saldo_esperado: saldo });
const entrada = async (c, r) => { await llamar(c, "puerta_escanear", { p_qr: r.qr_code }); await llamar(c, "puerta_confirmar_entrada", { p_reservation_id: r.id }); };

// Cliente con la sesión de alguien y fallas a pedido: `reglas` = [{ ruta,
// veces, despues }] — despues: la petición SÍ llega a la base y se pierde la
// respuesta (como cuando se va la señal a media respuesta).
function clienteConFallas(token) {
  const reglas = [];
  const llamadas = { cambios: 0, total: 0 };
  const f = async (url, init) => {
    const u = String(url);
    llamadas.total++;
    if (u.includes("/rpc/caja_cambios_noche")) llamadas.cambios++;
    const r = reglas.find((x) => x.veces > 0 && u.includes(x.ruta));
    if (r) {
      r.veces--;
      if (r.despues) await fetch(url, init).then((x) => x.text());
      throw new TypeError("Failed to fetch");
    }
    return fetch(url, init);
  };
  return { c: nuevoAnon({ accessToken: async () => token, global: { fetch: f } }), reglas, llamadas };
}
const motorPara = (c, clubId) =>
  new SincronizadorCaja({ clubId, cliente: () => c, cargarCompleta: (id) => descargaCompleta(c, id), columnas: COLUMNAS, ordenarMesas, conProductos: false, columnasProducto: "" });

// Sincroniza y compara contra una descarga completa con la sesión de `verdad`.
async function sincronizarYComparar(nombre, motor, verdad, clubId, { completasEsperadas = null } = {}) {
  const antes = motor.estadisticas.completas;
  await motor.sincronizar(false);
  const v = await descargaCompleta(verdad, clubId);
  const d = comparar(motor.datos, v.datos);
  const completas = motor.estadisticas.completas - antes;
  const okCompletas = completasEsperadas === null || completas === completasEsperadas;
  revisar(nombre, d.length === 0 && okCompletas, [...d, okCompletas ? "" : `descargas completas: ${completas} (esperadas ${completasEsperadas}; ${motor.estadisticas.motivos.at(-1)})`].filter(Boolean).join(" | "));
  return d.length === 0;
}

function verificarCuadre(clubId) {
  const r = spawnSync(process.execPath, ["scripts/verificar-cuadre.mjs", `--club=${clubId}`], { cwd: RAIZ, encoding: "utf8" });
  const ultima = (r.stdout ?? "").trim().split("\n").filter(Boolean).slice(-2).join(" / ");
  return { ok: r.status === 0, resumen: ultima.slice(0, 200) };
}

// ================================================================ BASE
async function base() {
  const e = nuevoEscenario();
  try {
    await crearClub(e, { mesas: 6, reservas: 14, personal: [["staffA", "staff"], ["staffB", "staff"], ["gerente", "gerente"], ["rp1", "rp"], ["rp2", "rp"], ["cliente", "cliente"]] });
    const A = await entrar(e, "staffA");
    const B = await entrar(e, "staffB");
    const G = await entrar(e, "gerente");
    const Cl = await entrar(e, "cliente");
    console.log(`Escenario: T n7caja ${e.tag}, noche ${e.fecha}, 6 mesas, 14 reservas`);

    console.log("\n== Permisos de caja_cambios_noche");
    const anon = await nuevoAnon().rpc("caja_cambios_noche", { p_club_id: e.clubId, p_desde: null });
    revisar("anónimo no la puede llamar", !!anon.error, anon.error?.message ?? "sí pudo");
    const cl = await Cl.rpc("caja_cambios_noche", { p_club_id: e.clubId, p_desde: null });
    revisar("un cliente recibe NULL (sin datos)", !cl.error && cl.data === null, JSON.stringify(cl.data)?.slice(0, 80));
    const ajeno = await A.rpc("caja_cambios_noche", { p_club_id: randomUUID(), p_desde: null });
    revisar("staff de otro antro recibe NULL", !ajeno.error && ajeno.data === null);
    const propio = await A.rpc("caja_cambios_noche", { p_club_id: e.clubId, p_desde: null });
    revisar("staff de su antro recibe marca y firmas", !propio.error && typeof propio.data?.marca === "string" && !!propio.data?.firma_reservas, propio.error?.message ?? "");

    const fA = clienteConFallas(e.S.staffA.session.access_token);
    const T = motorPara(fA.c, e.clubId);
    const T2 = motorPara(G, e.clubId);
    console.log("\n== Cada tipo de cambio llega por la revisión incremental");
    await sincronizarYComparar("primera carga sin noche de caja (descarga completa)", T, A, e.clubId, { completasEsperadas: 1 });
    await sincronizarYComparar("revisión sin cambios: incremental", T, A, e.clubId, { completasEsperadas: 0 });
    for (const r of e.reservas.slice(0, 6)) await entrada(B, r);
    await sincronizarYComparar("puerta: 6 entradas (reservas por sentar)", T, A, e.clubId, { completasEsperadas: 0 });
    const s1 = await llamar(A, "caja_abrir_mesa", { p_mesa_id: e.mesas[0] });
    await sincronizarYComparar("abrir la primera mesa crea la noche: descarga completa", T, A, e.clubId, { completasEsperadas: 1 });
    revisar("…con el motivo «cambio de noche de caja»", T.estadisticas.motivos.at(-1) === "cambio de noche de caja", T.estadisticas.motivos.at(-1));
    const c1 = await llamar(A, "caja_sentar_cliente", { p_sesion_id: s1, p_reservation_id: e.reservas[0].id });
    const c2 = await llamar(B, "caja_sentar_cliente", { p_sesion_id: s1, p_cliente_nombre: "Grupo sin reserva", p_personas: 3 });
    await sincronizarYComparar("sentar una reserva y un walk-in", T, A, e.clubId, { completasEsperadas: 0 });
    const k = [];
    for (let i = 0; i < 5; i++) k.push(await consumo(i % 2 ? A : B, i % 2 ? c1 : c2, PRODUCTOS[i][1], `1 × ${PRODUCTOS[i][0]}`));
    const total = PRODUCTOS.slice(0, 5).reduce((s, p) => s + p[1], 0);
    const p1 = await pago(A, s1, 10000, total);
    await sincronizarYComparar("5 consumos y un cobro", T, A, e.clubId, { completasEsperadas: 0 });
    await llamar(G, "caja_anular_consumo", { p_consumo_id: k[1], p_motivo: "Se capturó doble" });
    await sincronizarYComparar("anular un consumo (UPDATE)", T, A, e.clubId, { completasEsperadas: 0 });
    await llamar(G, "caja_anular_pago", { p_pago_id: p1, p_motivo: "Terminal rechazó" });
    await sincronizarYComparar("anular un cobro (UPDATE)", T, A, e.clubId, { completasEsperadas: 0 });
    const saldo = total - PRODUCTOS[1][1];
    await pago(B, s1, saldo, saldo, "tarjeta");
    await llamar(G, "caja_cerrar_mesa", { p_sesion_id: s1 });
    await sincronizarYComparar("cobrar todo y cerrar la mesa", T, A, e.clubId, { completasEsperadas: 0 });
    await llamar(G, "caja_reabrir_mesa", { p_sesion_id: s1, p_motivo: "Pidieron otra ronda" });
    await sincronizarYComparar("reabrir la mesa (UPDATE de estado hacia atrás)", T, A, e.clubId, { completasEsperadas: 0 });
    const extra = await consumo(A, c1, 4500, "1 × Refresco");
    await pago(A, s1, 4500, 4500);
    await llamar(G, "caja_cerrar_mesa", { p_sesion_id: s1 });
    await llamar(G, "caja_cuadrar_mesa", { p_sesion_id: s1, p_notas: null });
    await sincronizarYComparar("cerrar y cuadrar (cuadre nuevo y cuentas liquidadas)", T, A, e.clubId, { completasEsperadas: 0 });
    const s1b = await llamar(B, "caja_abrir_mesa", { p_mesa_id: e.mesas[0] });
    await llamar(B, "caja_sentar_cliente", { p_sesion_id: s1b, p_reservation_id: e.reservas[1].id });
    await sincronizarYComparar("segundo grupo en la misma mesa", T, A, e.clubId, { completasEsperadas: 0 });
    const [vip] = ok(await svc.from("club_tables").insert({ club_id: e.clubId, numero: "VIP 1", capacidad: 10 }).select("id"), "mesa nueva");
    await sincronizarYComparar("mesa nueva en el antro (firma de mesas)", T, A, e.clubId, { completasEsperadas: 0 });
    await sincronizarYComparar("un segundo teléfono (gerente) arma lo mismo", T2, A, e.clubId);
    void extra;

    console.log("\n== Transacciones que terminan en otro orden (sin depender de relojes)");
    // La rápida va en otra mesa: dos escrituras en la MISMA mesa se esperan
    // (bloqueo de la sesión) y no podrían terminar en otro orden.
    const sVip = await llamar(A, "caja_abrir_mesa", { p_mesa_id: vip.id });
    const cVip = await llamar(A, "caja_sentar_cliente", { p_sesion_id: sVip, p_cliente_nombre: "Grupo VIP", p_personas: 6 });
    const db = await conectarDevEscritura();
    const [ses] = await db.q("select id, mesa_id, noche_id from public.mesa_sesiones where id = $1", [s1b]);
    const [cuenta] = await db.q("select id, reservation_id, rp_id from public.mesa_cuentas where sesion_id = $1 limit 1", [s1b]);
    await db.q("begin");
    const [lenta] = await db.q(
      `insert into public.caja_consumos (club_id, noche_id, sesion_id, mesa_id, cuenta_id, reservation_id, rp_id, monto_centavos, concepto, registrado_por)
       values ($1, $2, $3, $4, $5, $6, $7, 15000, '1 × Tequila (transacción lenta)', $8) returning id, version_tx`,
      [e.clubId, ses.noche_id, ses.id, ses.mesa_id, cuenta.id, cuenta.reservation_id, cuenta.rp_id, e.U.staffA.id],
    );
    // Otra escritura EMPIEZA después y TERMINA antes.
    const rapida = await Promise.race([consumo(B, cVip, 9000, "1 × Cerveza (rápida)"), dormir(15_000).then(() => null)]);
    revisar("la escritura rápida termina mientras la lenta sigue abierta", !!rapida);
    await T.sincronizar(false);
    const vista = T.datos.consumos.find((x) => x.id === rapida);
    const [{ v: vRapida } = { v: "0" }] = await db.q("select version_tx::text v from public.caja_consumos where id = $1", [rapida]);
    revisar("la rápida ya se ve y la lenta (sin terminar) no", !!vista && !T.datos.consumos.some((x) => x.id === lenta.id));
    revisar("la lenta tiene versión MENOR que la rápida (una marca «la mayor que vi» la perdería)", BigInt(lenta.version_tx) < BigInt(vRapida), `${lenta.version_tx} < ${vRapida}`);
    await db.q("commit");
    await db.fin();
    await sincronizarYComparar("al terminar la lenta, la siguiente revisión la trae (sin descarga completa)", T, A, e.clubId, { completasEsperadas: 0 });

    console.log("\n== El control detecta lo que el teléfono armó mal");
    const estado = T.estado; // interno, solo para la prueba
    estado.datos = { ...estado.datos, consumos: estado.datos.consumos.slice(1) };
    await sincronizarYComparar("falta una fila → descarga completa", T, A, e.clubId, { completasEsperadas: 1 });
    revisar("…con el motivo del control", /^control: consumos: \d+ filas/.test(T.estadisticas.motivos.at(-1)), T.estadisticas.motivos.at(-1));
    const pid = T.datos.pagos[0].id;
    T.estado.versiones.pagos.set(pid, 1);
    await sincronizarYComparar("una versión vieja → descarga completa", T, A, e.clubId, { completasEsperadas: 1 });
    const vigente = T.estado.datos.consumos.findIndex((x) => !x.anulado);
    T.estado.datos = { ...T.estado.datos, consumos: T.estado.datos.consumos.map((x, i) => (i === vigente ? { ...x, monto_centavos: x.monto_centavos + 1 } : x)) };
    await sincronizarYComparar("un centavo de más → descarga completa", T, A, e.clubId, { completasEsperadas: 1 });
    revisar("desajustes contados: 3", T.estadisticas.desajustes === 3, String(T.estadisticas.desajustes));

    console.log("\n== Cortes a media sincronización");
    const marcaAntes = T.estado.marca;
    await consumo(A, cuenta.id, 8000, "1 × Shot");
    fA.reglas.push({ ruta: "/rpc/caja_cambios_noche", veces: 1, despues: true });
    let fallo = await T.sincronizar(false).then(() => null, (x) => x);
    revisar("respuesta perdida DESPUÉS de que la base respondió: error de red", !!fallo && /failed to fetch/i.test(fallo.message), fallo?.message);
    revisar("…y no se aplicó nada (misma marca)", T.estado.marca === marcaAntes);
    await sincronizarYComparar("…la siguiente revisión trae lo mismo, sin duplicar", T, A, e.clubId, { completasEsperadas: 0 });
    await entrada(B, e.reservas[7]);
    // postgrest-js reintenta solo un GET hasta 3 veces: se corta 4 veces.
    fA.reglas.push({ ruta: "/rest/v1/reservations", veces: 4 });
    fallo = await T.sincronizar(false).then(() => null, (x) => x);
    revisar("corte al leer las reservas (después de los cambios): error, nada aplicado", !!fallo && !T.datos.reservasSentables.some((r) => r.id === e.reservas[7].id));
    await sincronizarYComparar("…la siguiente revisión completa todo", T, A, e.clubId, { completasEsperadas: 0 });
    const datosAntes = T.datos;
    fA.reglas.push({ ruta: "/rest/v1/caja_consumos", veces: 4 });
    fallo = await T.sincronizar(true).then(() => null, (x) => x);
    revisar("corte a media descarga completa: error y se queda lo anterior", !!fallo && T.datos === datosAntes);
    await sincronizarYComparar("…la siguiente sale bien", T, A, e.clubId);

    console.log("\n== Sincronizaciones juntas (una a la vez)");
    const antes = fA.llamadas.cambios;
    const rs = await Promise.all(Array.from({ length: 6 }, () => T.sincronizar(false)));
    revisar("6 pedidas a la vez: a lo más 2 llamadas", fA.llamadas.cambios - antes <= 2, `${fA.llamadas.cambios - antes} llamadas`);
    revisar("…y las que esperaron ven el mismo resultado final", rs.slice(1).every((r) => r.datos === rs[rs.length - 1].datos));

    console.log("\n== 3 sesiones operando al azar, 2 teléfonos revisando");
    const { desajustes: d0 } = T.estadisticas;
    const sesiones = new Map();
    sesiones.set(sVip, { id: sVip, mesa: vip.id, cuentas: [cVip], consumos: [], pagos: [], registrado: 0, pagado: 0, ocupada: false });
    for (const [i, m] of e.mesas.slice(1).entries()) {
      const s = await llamar(i % 2 ? A : B, "caja_abrir_mesa", { p_mesa_id: m });
      const r = e.reservas[8 + i];
      if (r) await entrada(A, r);
      const cu = r ? await llamar(A, "caja_sentar_cliente", { p_sesion_id: s, p_reservation_id: r.id }) : await llamar(A, "caja_sentar_cliente", { p_sesion_id: s, p_cliente_nombre: `Grupo ${i}`, p_personas: 2 });
      sesiones.set(s, { id: s, mesa: m, cuentas: [cu], consumos: [], pagos: [], registrado: 0, pagado: 0, ocupada: false });
    }
    let parar = false;
    const errores = {};
    const ops = { total: 0 };
    const reg = async (c, fn, a) => {
      const r = await c.rpc(fn, a);
      ops.total++;
      if (r.error) { errores[`${fn}: ${r.error.message.slice(0, 50)}`] = (errores[`${fn}: ${r.error.message.slice(0, 50)}`] ?? 0) + 1; return null; }
      return r.data ?? true;
    };
    const libres = () => [...sesiones.values()].filter((s) => !s.ocupada);
    const opStaff = async (c) => {
      const s = azar(libres());
      if (!s) return;
      s.ocupada = true;
      try {
        if (Math.random() < 0.8) {
          const [n, p] = azar(PRODUCTOS);
          const id = await reg(c, "caja_registrar_consumo", { p_cuenta_id: azar(s.cuentas), p_monto_centavos: p, p_concepto: `1 × ${n}`, p_clave: randomUUID() });
          if (id) { s.consumos.push({ id, monto: p }); s.registrado += p; }
        } else if (s.registrado - s.pagado > 5000) {
          const saldo = s.registrado - s.pagado, monto = Math.floor(saldo / 3);
          const id = await reg(c, "caja_registrar_pago", { p_sesion_id: s.id, p_cuenta_id: null, p_metodo: "tarjeta", p_monto_centavos: monto, p_clave: randomUUID(), p_saldo_esperado: saldo });
          if (id) { s.pagos.push({ id, monto }); s.pagado += monto; }
        }
      } finally { s.ocupada = false; }
    };
    let grupos = 0;
    const opGerente = async (c) => {
      const s = azar(libres().filter((x) => x.consumos.length));
      if (!s) return;
      s.ocupada = true;
      try {
        const r = Math.random();
        if (r < 0.4) {
          const k = s.consumos.find((x) => x.monto <= s.registrado - s.pagado);
          if (k && (await reg(c, "caja_anular_consumo", { p_consumo_id: k.id, p_motivo: "Se capturó doble" }))) { s.consumos.splice(s.consumos.indexOf(k), 1); s.registrado -= k.monto; }
        } else if (r < 0.6 && s.pagos.length) {
          const p = s.pagos.pop();
          if (await reg(c, "caja_anular_pago", { p_pago_id: p.id, p_motivo: "Mesa equivocada" })) s.pagado -= p.monto; else s.pagos.push(p);
        } else if (r < 0.8) {
          // Rotar la mesa: cobrar lo que falta, cerrar, (a veces reabrir y volver a cerrar), cuadrar y nuevo grupo.
          const saldo = s.registrado - s.pagado;
          if (saldo > 0 && !(await reg(c, "caja_registrar_pago", { p_sesion_id: s.id, p_cuenta_id: null, p_metodo: "efectivo", p_monto_centavos: saldo, p_clave: randomUUID(), p_saldo_esperado: saldo }))) return;
          s.pagado += Math.max(0, saldo);
          if (!(await reg(c, "caja_cerrar_mesa", { p_sesion_id: s.id }))) return;
          if (Math.random() < 0.3) {
            await reg(c, "caja_reabrir_mesa", { p_sesion_id: s.id, p_motivo: "Otra ronda" });
            await reg(c, "caja_cerrar_mesa", { p_sesion_id: s.id });
          }
          if (!(await reg(c, "caja_cuadrar_mesa", { p_sesion_id: s.id, p_notas: null }))) return;
          sesiones.delete(s.id);
          const nueva = await reg(c, "caja_abrir_mesa", { p_mesa_id: s.mesa });
          if (nueva) {
            grupos++;
            const cu = await reg(c, "caja_sentar_cliente", { p_sesion_id: nueva, p_cliente_nombre: `Grupo nuevo ${grupos}`, p_personas: 3 });
            sesiones.set(nueva, { id: nueva, mesa: s.mesa, cuentas: cu ? [cu] : [], consumos: [], pagos: [], registrado: 0, pagado: 0, ocupada: false });
          }
        }
      } finally { s.ocupada = false; }
    };
    const actor = async (op, c) => { while (!parar) { await op(c).catch((x) => { errores[`excepción ${x.message.slice(0, 40)}`] = 1; }); await dormir(50 + Math.random() * 200); } };
    const revisor = async (m, ms) => { while (!parar) { await m.sincronizar(false).catch(() => {}); await dormir(ms); } };
    const vivos = [actor(opStaff, A), actor(opStaff, B), actor(opStaff, A), actor(opGerente, G), revisor(T, 250), revisor(T2, 400)];
    await dormir(40_000);
    parar = true;
    await Promise.all(vivos);
    console.log(`  ${ops.total} operaciones, ${grupos} mesas rotadas; errores esperables: ${JSON.stringify(errores)}`);
    await sincronizarYComparar("teléfono 1 = descarga completa al final", T, A, e.clubId);
    await sincronizarYComparar("teléfono 2 = descarga completa al final", T2, G, e.clubId);
    revisar("ningún desajuste del control durante la carga (nada se perdió)", T.estadisticas.desajustes === d0 && T2.estadisticas.desajustes === 0, `T ${T.estadisticas.desajustes - d0}, T2 ${T2.estadisticas.desajustes}`);
    console.log(`  teléfono 1: ${JSON.stringify({ ...T.estadisticas, motivos: undefined })}`);
    console.log(`  teléfono 2: ${JSON.stringify({ ...T2.estadisticas, motivos: undefined })}`);

    console.log("\n== Cerrar la noche y cuadre exacto");
    await cerrarTodo(e, G);
    await sincronizarYComparar("noche cerrada: el teléfono la ve igual", T, A, e.clubId, { completasEsperadas: 0 });
    revisar("…y dice «cerrada»", T.datos.noche?.estado === "cerrada");
    const vc = verificarCuadre(e.clubId);
    revisar("verificar-cuadre del antro: sin diferencias", vc.ok, vc.resumen);
  } finally {
    await limpiar(e);
  }
}

// Cobra lo que falte, cierra y cuadra todas las mesas, y cierra la noche.
async function cerrarTodo(e, G) {
  const db = await conectarDevEscritura();
  const abiertas = await db.q(
    `select s.id, s.estado, coalesce((select sum(monto_centavos) from public.caja_consumos k where k.sesion_id = s.id and not k.anulado), 0)
            - coalesce((select sum(monto_centavos) from public.caja_pagos p where p.sesion_id = s.id and not p.anulado), 0) as saldo
       from public.mesa_sesiones s join public.caja_noches n on n.id = s.noche_id
      where n.club_id = $1 and n.fecha_operacion = $2 and s.estado <> 'cuadrada'`,
    [e.clubId, e.fecha],
  );
  const [noche] = await db.q("select id from public.caja_noches where club_id = $1 and fecha_operacion = $2", [e.clubId, e.fecha]);
  await db.fin();
  for (const s of abiertas) {
    const saldo = Number(s.saldo);
    if (s.estado === "abierta") {
      if (saldo > 0) await pago(G, s.id, saldo, saldo, "tarjeta");
      await llamar(G, "caja_cerrar_mesa", { p_sesion_id: s.id });
    }
    await llamar(G, "caja_cuadrar_mesa", { p_sesion_id: s.id, p_notas: null });
  }
  const db2 = await conectarDevEscritura();
  const [t] = await db2.q(
    `select coalesce(sum(monto_centavos) filter (where metodo = 'efectivo'), 0)::bigint ef, coalesce(sum(monto_centavos) filter (where metodo = 'tarjeta'), 0)::bigint ta,
            coalesce(sum(monto_centavos) filter (where metodo = 'otro'), 0)::bigint ot from public.caja_pagos where noche_id = $1 and not anulado`,
    [noche.id],
  );
  await db2.fin();
  await llamar(G, "caja_cerrar_noche", { p_noche_id: noche.id, p_contado_efectivo_centavos: Number(t.ef), p_contado_tarjeta_centavos: Number(t.ta), p_contado_otro_centavos: Number(t.ot), p_notas: null });
}

// ================================================================ NAVEGADOR
async function cargarPlaywright() {
  try {
    return req("playwright");
  } catch {
    if (!process.env.PLAYWRIGHT_DESDE) {
      console.log("Falta Playwright: define PLAYWRIGHT_DESDE (carpeta con node_modules/playwright).");
      process.exit(1);
    }
    return import(pathToFileURL(path.join(process.env.PLAYWRIGHT_DESDE, "node_modules", "playwright", "index.mjs")).href);
  }
}

// La sesión de Node, como cookie de @supabase/ssr (sin otro inicio de sesión:
// los límites de Auth de dev son compartidos).
function cookiesDeSesion(session, base) {
  const ref = new URL(env.NEXT_PUBLIC_SUPABASE_URL).hostname.split(".")[0];
  const nombre = `sb-${ref}-auth-token`;
  const valor = "base64-" + Buffer.from(JSON.stringify(session)).toString("base64url");
  const url = new URL(base);
  const trozos = [];
  for (let i = 0; i < valor.length; i += 3180) trozos.push(valor.slice(i, i + 3180));
  const comun = { domain: url.hostname, path: "/", httpOnly: false, secure: false, sameSite: "Lax", expires: Math.floor(Date.now() / 1000) + 3600 };
  return trozos.length === 1 ? [{ name: nombre, value: valor, ...comun }] : trozos.map((v, i) => ({ name: `${nombre}.${i}`, value: v, ...comun }));
}
async function abrirCaja(navegador, base, session, nombre, errores) {
  const ctx = await navegador.newContext({ viewport: { width: 390, height: 844 } });
  await ctx.addCookies(cookiesDeSesion(session, base));
  const p = await ctx.newPage();
  p.on("pageerror", (x) => errores.push(`${nombre}: ${x.message.slice(0, 160)}`));
  const red = { n: 0, bytes: 0, cambios: 0, supa: 0, vuelo: 0, ultimo: 0 };
  p.on("request", () => { red.vuelo++; });
  const fin = async (r, bien) => {
    red.vuelo--;
    red.ultimo = Date.now();
    red.n++;
    const u = r.url();
    if (u.includes("supabase.co")) red.supa++;
    if (u.includes("/rpc/caja_cambios_noche")) red.cambios++;
    if (bien) { const s = await r.sizes().catch(() => null); if (s) red.bytes += s.responseBodySize + s.responseHeadersSize; }
  };
  p.on("requestfinished", (r) => fin(r, true));
  p.on("requestfailed", (r) => fin(r, false));
  await p.goto(base + "/staff/caja");
  return { ctx, p, red };
}
const datosDe = (p) => p.evaluate(() => window.__cajaIncremental?.datos ?? null);
const statsDe = (p) => p.evaluate(() => (window.__cajaIncremental ? { ...window.__cajaIncremental.estadisticas } : null));

async function navegador() {
  const { chromium } = await cargarPlaywright();
  const e = nuevoEscenario();
  const errores = [];
  const nav = await chromium.launch();
  try {
    await crearClub(e, { mesas: 8, reservas: 24, personal: [["staffA", "staff"], ["staffB", "staff"], ["gerente", "gerente"], ["rp1", "rp"]] });
    const A = await entrar(e, "staffA");
    const B = await entrar(e, "staffB");
    const G = await entrar(e, "gerente");
    console.log(`Escenario: T n7caja ${e.tag}, noche ${e.fecha}, contra ${BASE}`);
    // Una noche con algo: 5 mesas abiertas con un cliente cada una.
    const sesiones = [];
    for (const [i, m] of e.mesas.slice(0, 5).entries()) {
      await entrada(A, e.reservas[i]);
      const s = await llamar(A, "caja_abrir_mesa", { p_mesa_id: m });
      const cu = await llamar(A, "caja_sentar_cliente", { p_sesion_id: s, p_reservation_id: e.reservas[i].id });
      for (let j = 0; j < 4; j++) await consumo(B, cu, PRODUCTOS[(i + j) % 8][1]);
      sesiones.push({ id: s, mesa: m, cuentas: [cu] });
    }

    const lenta = await abrirCaja(nav, BASE, e.S.staffA.session, "lenta", errores);
    const cortada = await abrirCaja(nav, BASE, e.S.staffB.session, "cortada", errores);
    const normal = await abrirCaja(nav, BASE, e.S.gerente.session, "normal", errores);
    for (const t of [lenta, cortada, normal]) await t.p.waitForFunction(() => !!window.__cajaIncremental?.datos, null, { timeout: 90_000 });
    revisar("las 3 cajas cargan con la bandera prendida (motor incremental activo)", true);
    const cdp = await lenta.ctx.newCDPSession(lenta.p);
    await cdp.send("Network.enable");
    // Red lenta: ~3G con mala señal (latencia 600 ms, 400 kbit/s).
    await cdp.send("Network.emulateNetworkConditions", { offline: false, latency: 600, downloadThroughput: 50_000, uploadThroughput: 25_000 });
    // Red que se corta: la mitad de las peticiones a Supabase fallan; de las de
    // caja_cambios_noche, la mitad DESPUÉS de que la base respondió.
    let cortar = true;
    const cortes = { antes: 0, despues: 0 };
    await cortada.p.route(/supabase\.co\/rest\//, async (route) => {
      const u = route.request().url();
      if (cortar && Math.random() < 0.5) {
        if (u.includes("caja_cambios_noche") && Math.random() < 0.5) {
          await route.fetch().catch(() => {});
          cortes.despues++;
          return route.abort("connectionreset");
        }
        cortes.antes++;
        return route.abort("internetdisconnected");
      }
      return route.continue();
    });

    console.log("\n== 50 s de operación con red lenta y red que se corta");
    let parar = false;
    let n = 0;
    const operar = async (c, gerente) => {
      while (!parar) {
        const s = azar(sesiones);
        try {
          if (gerente && Math.random() < 0.2) {
            const k = ok(await svc.from("caja_consumos").select("id").eq("sesion_id", s.id).eq("anulado", false).limit(1), "consumo a anular");
            if (k[0]) await llamar(c, "caja_anular_consumo", { p_consumo_id: k[0].id, p_motivo: "Prueba de anulación" });
          } else await consumo(c, azar(s.cuentas), azar(PRODUCTOS)[1]);
          n++;
        } catch { /* una mesa ocupada o un saldo que cambió: sigue */ }
        await dormir(400 + Math.random() * 600);
      }
    };
    const vivos = [operar(A, false), operar(B, false), operar(G, true)];
    await dormir(50_000);
    parar = true;
    await Promise.all(vivos);
    cortar = false;
    await cdp.send("Network.emulateNetworkConditions", { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
    console.log(`  ${n} operaciones; cortes: ${cortes.antes} antes de llegar, ${cortes.despues} con la respuesta perdida`);
    // Dos revisiones (10 s cada una) sin fallas para alcanzar.
    await dormir(23_000);
    const verdad = await descargaCompleta(G, e.clubId);
    for (const [nombre, t] of [["red lenta", lenta], ["red que se corta", cortada], ["red normal", normal]]) {
      const d = comparar(await datosDe(t.p), verdad.datos);
      revisar(`teléfono con ${nombre} = descarga completa, campo por campo`, d.length === 0, d.join(" | "));
      console.log(`  ${nombre}: ${JSON.stringify(await statsDe(t.p))}`);
    }
    const st = await statsDe(cortada.p);
    revisar("los cortes no provocaron descargas completas de más (solo la primera)", st.completas <= 1 + Math.ceil(st.desajustes), JSON.stringify({ completas: st.completas, desajustes: st.desajustes }));

    console.log("\n== Pantalla oculta");
    await normal.p.evaluate(() => {
      Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
      document.dispatchEvent(new Event("visibilitychange"));
    });
    const c0 = normal.red.cambios;
    await consumo(A, sesiones[0].cuentas[0], 9000);
    await dormir(25_000);
    revisar("oculta 25 s: ninguna revisión", normal.red.cambios === c0, `${normal.red.cambios - c0} revisiones`);
    await normal.p.evaluate(() => {
      Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "visible" });
      document.dispatchEvent(new Event("visibilitychange"));
    });
    await dormir(2_500);
    revisar("al volver a verse: revisa de inmediato (< 2.5 s)", normal.red.cambios > c0, `${normal.red.cambios - c0}`);
    const d2 = comparar(await datosDe(normal.p), (await descargaCompleta(G, e.clubId)).datos);
    revisar("…y queda igual a la descarga completa", d2.length === 0, d2.join(" | "));

    console.log("\n== Cerrar la noche y cuadre exacto");
    await cerrarTodo(e, G);
    await dormir(12_000);
    const fin = await descargaCompleta(G, e.clubId);
    for (const [nombre, t] of [["red lenta", lenta], ["red que se corta", cortada], ["red normal", normal]]) {
      const d = comparar(await datosDe(t.p), fin.datos);
      revisar(`noche cerrada: teléfono con ${nombre} igual`, d.length === 0 && fin.datos.noche?.estado === "cerrada", d.join(" | "));
    }
    await normal.p.screenshot({ path: path.join(DIR, "noche-cerrada.png") });
    const vc = verificarCuadre(e.clubId);
    revisar("verificar-cuadre del antro: sin diferencias", vc.ok, vc.resumen);
    revisar("sin errores de página", errores.length === 0, errores.slice(0, 3).join(" | "));
  } finally {
    await nav.close().catch(() => {});
    await limpiar(e);
  }
}

// ================================================================ MEDIR
async function medir() {
  const { chromium } = await cargarPlaywright();
  const e = nuevoEscenario();
  const MESAS = 60;
  const resultado = { fecha: new Date().toISOString(), segundos: SEGUNDOS, apps: {} };
  let nav = null;
  try {
    const personal = [["staff1", "staff"], ["staff2", "staff"], ["staff3", "staff"], ["gerente1", "gerente"], ["gerente2", "gerente"], ["observador", "staff"]];
    for (let i = 1; i <= 15; i++) personal.push([`rp${i}`, "rp"]);
    const t0 = Date.now();
    await crearClub(e, { mesas: MESAS, reservas: 500, personal });
    const S = [await entrar(e, "staff1"), await entrar(e, "staff2"), await entrar(e, "staff3")];
    const G = [await entrar(e, "gerente1"), await entrar(e, "gerente2")];
    await entrar(e, "observador");
    const enParalelo = async (tareas, n) => { let i = 0; await Promise.all(Array.from({ length: n }, async () => { while (i < tareas.length) await tareas[i++](); })); };
    const entran = e.reservas.filter((_, i) => i % 5 !== 4).slice(0, 300);
    await enParalelo(entran.map((r, i) => () => entrada(S[i % 3], r)), 6);
    let k = 0;
    const siguiente = () => entran[k++];
    // Como probar-carga-noche: grupo 1 cuadrado y grupo 2 abierto en cada mesa.
    await enParalelo(e.mesas.map((m, i) => async () => {
      const s = S[i % 3], g = G[i % 2];
      const ses1 = await llamar(s, "caja_abrir_mesa", { p_mesa_id: m });
      let total = 0;
      for (let c = 0; c < 2; c++) {
        const cu = await llamar(s, "caja_sentar_cliente", { p_sesion_id: ses1, p_reservation_id: siguiente().id });
        for (let j = 0; j < 4 + ((i + c) % 3); j++) { const p = PRODUCTOS[(i + c + j * 3) % 8][1]; await consumo(s, cu, p); total += p; }
      }
      await pago(s, ses1, total, total, i % 2 ? "efectivo" : "tarjeta");
      await llamar(g, "caja_cerrar_mesa", { p_sesion_id: ses1 });
      await llamar(g, "caja_cuadrar_mesa", { p_sesion_id: ses1, p_notas: null });
      const ses2 = await llamar(s, "caja_abrir_mesa", { p_mesa_id: m });
      let total2 = 0;
      for (let c = 0; c < (i % 3 === 0 ? 3 : 2); c++) {
        const r = c < 2 ? siguiente() : null;
        const cu = r ? await llamar(s, "caja_sentar_cliente", { p_sesion_id: ses2, p_reservation_id: r.id }) : await llamar(s, "caja_sentar_cliente", { p_sesion_id: ses2, p_cliente_nombre: `Grupo ${i}`, p_personas: 4 });
        for (let j = 0; j < 3 + ((i + c) % 3); j++) { const p = PRODUCTOS[(i + c + j * 5) % 8][1]; await consumo(s, cu, p); total2 += p; }
      }
      await pago(s, ses2, Math.floor(total2 * 0.4), total2);
    }), 7);
    const db = await conectarDevEscritura();
    const [cuenta] = await db.q("select (select count(*) from public.caja_consumos where club_id = $1)::int consumos, (select count(*) from public.caja_pagos where club_id = $1)::int pagos, (select count(*) from public.mesa_sesiones where club_id = $1)::int sesiones", [e.clubId]);
    await db.fin();
    resultado.noche = cuenta;
    console.log(`Noche armada en ${Math.round((Date.now() - t0) / 1000)} s: ${JSON.stringify(cuenta)}`);

    nav = await chromium.launch();
    for (const base of BASES) {
      // La misma carga para cada app: 4 actores de staff y 3 de gerente.
      const carga = cargaMedida(e, S, G);
      await dormir(2000);
      const errores = [];
      const t = await abrirCaja(nav, base, e.S.observador.session, "medir", errores);
      await t.p.getByRole("button", { name: new RegExp(`^Mesa ${MESAS},`) }).waitFor({ timeout: 90_000 });
      const carga0 = { n: t.red.n, bytes: t.red.bytes };
      const incremental = await t.p.evaluate(() => !!window.__cajaIncremental);
      await dormir(3000);
      t.red.n = 0; t.red.bytes = 0; t.red.supa = 0; t.red.cambios = 0;
      await dormir(SEGUNDOS * 1000);
      const red = { ...t.red };
      const stats = await statsDe(t.p);
      const datosCarga = await carga.detener();
      const porHora = 3600 / SEGUNDOS;
      resultado.apps[base] = {
        incremental,
        carga_inicial: { consultas: carga0.n, kb: Math.round(carga0.bytes / 1024) },
        ventana: { consultas: red.n, a_supabase: red.supa, kb: Math.round(red.bytes / 1024) },
        mb_por_hora: +((red.bytes * porHora) / 1024 / 1024).toFixed(1),
        consultas_por_minuto: +((red.n * 60) / SEGUNDOS).toFixed(1),
        motor: stats,
        carga: datosCarga,
        errores_pagina: errores.length,
      };
      console.log(`${base} (${incremental ? "incremental" : "como hoy"}): ${JSON.stringify(resultado.apps[base])}`);
      await t.ctx.close();
    }
  } finally {
    if (nav) await nav.close().catch(() => {});
    writeFileSync(path.join(DIR, `medidas-${Date.now()}.json`), JSON.stringify(resultado, null, 2));
    await limpiar(e);
  }
}

// 4 actores de staff (sobre 3 sesiones) y 3 de gerente (sobre 2): consumo,
// cobro, puerta y sentar; anular, rotar mesas. 0.3–1 s entre operaciones.
function cargaMedida(e, S, G) {
  let parar = false;
  const st = { ops: 0, errores: 0, inicio: Date.now() };
  const reg = async (c, fn, a) => { const r = await c.rpc(fn, a); st.ops++; if (r.error) { st.errores++; return null; } return r.data ?? true; };
  const mesas = new Map();
  const listo = (async () => {
    const db = await conectarDevEscritura();
    const ses = await db.q("select s.id, s.mesa_id from public.mesa_sesiones s join public.caja_noches n on n.id = s.noche_id where n.club_id = $1 and s.estado = 'abierta'", [e.clubId]);
    for (const s of ses) {
      const cu = (await db.q("select id from public.mesa_cuentas where sesion_id = $1", [s.id])).map((x) => x.id);
      const [m] = await db.q("select coalesce((select sum(monto_centavos) from public.caja_consumos where sesion_id = $1 and not anulado),0)::bigint r, coalesce((select sum(monto_centavos) from public.caja_pagos where sesion_id = $1 and not anulado),0)::bigint p", [s.id]);
      mesas.set(s.id, { id: s.id, mesa: s.mesa_id, cuentas: cu, consumos: [], registrado: Number(m.r), pagado: Number(m.p), ocupada: false });
    }
    const pend = await db.q("select id, qr_code from public.reservations where club_id = $1 and puerta_estado is null", [e.clubId]);
    await db.fin();
    return pend;
  })();
  let pendientes = [];
  const libres = () => [...mesas.values()].filter((s) => !s.ocupada);
  const opStaff = async (c) => {
    const r = Math.random();
    if (r < 0.15 && pendientes.length) {
      const res = pendientes.shift();
      if (!(await reg(c, "puerta_escanear", { p_qr: res.qr_code }))) return;
      if (!(await reg(c, "puerta_confirmar_entrada", { p_reservation_id: res.id }))) return;
      const s = azar(libres());
      if (s) { s.ocupada = true; const cu = await reg(c, "caja_sentar_cliente", { p_sesion_id: s.id, p_reservation_id: res.id }); if (cu) s.cuentas.push(cu); s.ocupada = false; }
      return;
    }
    const s = azar(libres().filter((x) => x.cuentas.length));
    if (!s) return;
    s.ocupada = true;
    try {
      if (r < 0.85) {
        const [n, p] = azar(PRODUCTOS);
        const id = await reg(c, "caja_registrar_consumo", { p_cuenta_id: azar(s.cuentas), p_monto_centavos: p, p_concepto: `1 × ${n}`, p_clave: randomUUID() });
        if (id) { s.consumos.push({ id, monto: p }); s.registrado += p; }
      } else {
        const saldo = s.registrado - s.pagado;
        if (saldo < 20000) return;
        const monto = Math.floor(saldo * 0.3);
        if (await reg(c, "caja_registrar_pago", { p_sesion_id: s.id, p_cuenta_id: null, p_metodo: "tarjeta", p_monto_centavos: monto, p_clave: randomUUID(), p_saldo_esperado: saldo })) s.pagado += monto;
      }
    } finally { s.ocupada = false; }
  };
  let grupos = 0;
  const opGerente = async (c) => {
    const r = Math.random();
    const s = azar(libres().filter((x) => x.cuentas.length));
    if (!s || r < 0.55) return; // el gerente también mira (no escribe)
    s.ocupada = true;
    try {
      if (r < 0.75) {
        const k = s.consumos.find((x) => x.monto <= s.registrado - s.pagado);
        if (k && (await reg(c, "caja_anular_consumo", { p_consumo_id: k.id, p_motivo: "Se capturó doble" }))) { s.consumos.splice(s.consumos.indexOf(k), 1); s.registrado -= k.monto; }
      } else {
        const saldo = s.registrado - s.pagado;
        if (saldo > 0 && !(await reg(c, "caja_registrar_pago", { p_sesion_id: s.id, p_cuenta_id: null, p_metodo: "tarjeta", p_monto_centavos: saldo, p_clave: randomUUID(), p_saldo_esperado: saldo }))) return;
        s.pagado += Math.max(0, saldo);
        if (!(await reg(c, "caja_cerrar_mesa", { p_sesion_id: s.id }))) return;
        if (!(await reg(c, "caja_cuadrar_mesa", { p_sesion_id: s.id, p_notas: null }))) return;
        mesas.delete(s.id);
        const nueva = await reg(c, "caja_abrir_mesa", { p_mesa_id: s.mesa });
        if (!nueva) return;
        grupos++;
        const cu = await reg(c, "caja_sentar_cliente", { p_sesion_id: nueva, p_cliente_nombre: `Grupo nuevo ${grupos}`, p_personas: 3 });
        mesas.set(nueva, { id: nueva, mesa: s.mesa, cuentas: cu ? [cu] : [], consumos: [], registrado: 0, pagado: 0, ocupada: false });
      }
    } finally { s.ocupada = false; }
  };
  const actor = async (op, c) => { pendientes = pendientes.length ? pendientes : await listo; await dormir(Math.random() * 1000); while (!parar) { await op(c).catch(() => { st.errores++; }); await dormir(300 + Math.random() * 700); } };
  const vivos = [actor(opStaff, S[0]), actor(opStaff, S[1]), actor(opStaff, S[2]), actor(opStaff, S[0]), actor(opGerente, G[0]), actor(opGerente, G[1]), actor(opGerente, G[0])];
  return {
    async detener() {
      parar = true;
      await Promise.all(vivos);
      const seg = (Date.now() - st.inicio) / 1000;
      return { segundos: Math.round(seg), operaciones_por_segundo: +(st.ops / seg).toFixed(1), errores: st.errores, mesas_rotadas: grupos };
    },
  };
}

// ================================================================ main
try {
  if (MODO === "base") await base();
  else if (MODO === "navegador") await navegador();
  else if (MODO === "medir") await medir();
  else if (MODO === "limpiar-restos") await limpiarRestos();
  else throw new Error(`Modo desconocido: ${MODO}`);
} catch (x) {
  console.log(`\nERROR: ${x.stack ?? x.message}`);
  resultados.push(false);
}
if (resultados.length) {
  const pasan = resultados.filter(Boolean).length;
  console.log(`\n${pasan}/${resultados.length} pasan`);
}
process.exit(resultados.every(Boolean) ? 0 : 1);
