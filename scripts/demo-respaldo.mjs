// Respaldo y conteos de lo que tocan la limpieza de la caja demo
// (sql/limpiar-demo-caja.sql) y scripts/demo-datos.mjs, SOLO del antro de
// demostración. Solo lee la base; escribe únicamente el archivo en backups/
// (que está en .gitignore). En pantalla imprime solo números, nunca nombres,
// teléfonos ni correos.
//
//   node scripts/demo-respaldo.mjs --env=.env.local            (producción: respaldo + conteos)
//   node scripts/demo-respaldo.mjs --env=.env.dev              (dev, Club Demo Dev)
//   node scripts/demo-respaldo.mjs --env=... --conteos         (solo conteos, sin archivo)
//   node scripts/demo-respaldo.mjs --env=... --comparar=backups/<archivo>.json
//       (conteos de ahora contra los del respaldo: lo de otros antros debe
//        quedar igual; sale con código 1 si cambió algo fuera del antro demo)
//
// Qué respalda del antro demo: sus reservas, sus consumos y comisiones (por
// reserva), turnos, asistencias, reglas y pagos por día de RPs, las 7 tablas
// de la caja, el nombre y horario del antro y los perfiles demo_*.

import { createRequire } from "node:module";
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const RAIZ = join(dirname(fileURLToPath(import.meta.url)), "..");
const { createClient } = createRequire(join(RAIZ, "package.json"))("@supabase/supabase-js");
const args = process.argv.slice(2);
const arg = (n) => args.find((a) => a.startsWith(`--${n}=`))?.slice(n.length + 3) ?? null;
const ARCHIVO_ENV = arg("env") ?? ".env.local";
if (!/^\.env\.(local|dev)$/.test(ARCHIVO_ENV)) salir("--env debe ser .env.local o .env.dev");
const DEV = ARCHIVO_ENV === ".env.dev";
const env = Object.fromEntries(
  readFileSync(join(RAIZ, ARCHIVO_ENV), "utf8")
    .split(/\r?\n/)
    .filter((l) => l.includes("=") && !l.trim().startsWith("#"))
    .map((l) => {
      const i = l.indexOf("=");
      return [l.slice(0, i).trim(), l.slice(i + 1).trim().replace(/^["']|["']$/g, "")];
    }),
);
const REF_DEV = "ygumrpckbtlngzspqdvo", REF_PROD = "kigltjvakwuuulvzbyri";
const refDe = (jwt) => { try { return JSON.parse(Buffer.from(jwt.split(".")[1], "base64url").toString()).ref; } catch { return null; } };
const REF = DEV ? REF_DEV : REF_PROD;
if (!env.NEXT_PUBLIC_SUPABASE_URL?.includes(REF) || refDe(env.SUPABASE_SERVICE_ROLE_KEY ?? "") !== REF) {
  salir(`${ARCHIVO_ENV} no apunta a ${DEV ? "antroapp-dev" : "producción"}. No se lee nada.`);
}
const CLUB_ID = DEV ? "0de70000-0000-4000-8000-000000000001" : "d2f531df-8116-442e-b967-4a1004fcd02e";
const CLUB_NOMBRE = DEV ? "Club Demo Dev" : "Club Demo";
const svc = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

function salir(msg) {
  console.log(`ERROR: ${msg}`);
  process.exit(1);
}
const ok = (r, d) => {
  if (r.error) salir(`${d}: ${r.error.message}`);
  return r.data;
};

// Tablas con club_id: lo del antro demo y el total de la tabla.
const POR_CLUB = [
  "reservations", "rp_schedule", "rp_attendance", "rp_comision_overrides", "rp_pagos_dia", "rp_dia_tarifa_overrides",
  "caja_noches", "mesa_sesiones", "mesa_cuentas", "caja_consumos", "caja_pagos", "caja_cuadres", "caja_eventos",
];
// Tablas sin club_id: lo de las reservas del antro demo.
const POR_RESERVA = ["commissions", "consumption_entries"];

async function todas(tabla, filtrar) {
  const filas = [];
  for (let desde = 0; ; desde += 1000) {
    const lote = ok(await filtrar(svc.from(tabla).select("*")).order("id").range(desde, desde + 999), `leer ${tabla}`);
    filas.push(...lote);
    if (lote.length < 1000) return filas;
  }
}
async function total(tabla) {
  const { count, error } = await svc.from(tabla).select("*", { count: "exact", head: true });
  if (error) salir(`contar ${tabla}: ${error.message}`);
  return count;
}
const trozos = (xs, n = 100) => Array.from({ length: Math.ceil(xs.length / n) }, (_, i) => xs.slice(i * n, i * n + n));

const club = ok(await svc.from("clubs").select("id, nombre, horario").eq("id", CLUB_ID).maybeSingle(), "club");
if (!club || club.nombre !== CLUB_NOMBRE) salir(`${CLUB_NOMBRE} no existe o cambió de nombre.`);

const datos = {};
for (const t of POR_CLUB) datos[t] = await todas(t, (q) => q.eq("club_id", CLUB_ID));
const idsReservas = datos.reservations.map((r) => r.id);
for (const t of POR_RESERVA) {
  datos[t] = [];
  for (const ids of trozos(idsReservas)) datos[t].push(...ok(await svc.from(t).select("*").in("reservation_id", ids), `leer ${t}`));
}
// Perfiles demo_* del antro (demo-datos les vuelve a escribir nombre, teléfono y activo).
const usuarios = [];
for (let pagina = 1; ; pagina++) {
  const { data, error } = await svc.auth.admin.listUsers({ page: pagina, perPage: 1000 });
  if (error) salir(`listUsers: ${error.message}`);
  usuarios.push(...data.users);
  if (data.users.length < 1000) break;
}
const idsDemo = usuarios.filter((u) => u.email?.startsWith("demo_")).map((u) => u.id);
datos.perfiles_demo = idsDemo.length
  ? ok(await svc.from("profiles").select("id, nombre, telefono, role, club_id, activo").eq("club_id", CLUB_ID).in("id", idsDemo), "perfiles demo")
  : [];

const conteos = {};
for (const t of [...POR_CLUB, ...POR_RESERVA]) {
  const tot = await total(t);
  conteos[t] = { antro_demo: datos[t].length, otros: tot - datos[t].length };
}
conteos.reservas_demo_0000000 = datos.reservations.filter((r) => r.cliente_telefono?.startsWith("0000000") && !r.cliente_id).length;
conteos.reservas_por_fecha = Object.fromEntries(
  Object.entries(datos.reservations.reduce((a, r) => ((a[r.fecha] = (a[r.fecha] ?? 0) + 1), a), {})).sort(),
);
conteos.noches_caja = datos.caja_noches.map((n) => `${n.fecha_operacion}:${n.estado}`).sort();
conteos.turnos_fijos_demo = datos.rp_schedule.filter((s) => s.es_fijo && idsDemo.includes(s.rp_id)).map((s) => JSON.stringify(s.dias_semana));
conteos.perfiles_demo = datos.perfiles_demo.length;
conteos.horario = club.horario;

console.log(`Entorno: ${DEV ? "DEV (antroapp-dev)" : "PRODUCCIÓN"} · ${CLUB_NOMBRE} · solo lectura`);
const comparar = arg("comparar");
if (comparar) {
  const antes = JSON.parse(readFileSync(join(RAIZ, comparar), "utf8")).conteos;
  let fuera = 0;
  console.log(`Tabla                     antro demo (antes → ahora)   otros antros (antes → ahora)`);
  for (const t of [...POR_CLUB, ...POR_RESERVA]) {
    const a = antes[t], b = conteos[t];
    const cambioFuera = a.otros !== b.otros;
    if (cambioFuera) fuera++;
    console.log(`${t.padEnd(25)} ${String(a.antro_demo).padStart(6)} → ${String(b.antro_demo).padEnd(6)}            ${String(a.otros).padStart(6)} → ${b.otros}${cambioFuera ? "   ✗ CAMBIÓ FUERA DEL ANTRO DEMO" : ""}`);
  }
  console.log(`Horario: «${antes.horario}» → «${conteos.horario}»`);
  console.log(`Reservas por noche ahora: ${JSON.stringify(conteos.reservas_por_fecha)}`);
  console.log(`Noches de caja ahora: ${conteos.noches_caja.join(" ") || "ninguna"}`);
  console.log(`Turnos fijos demo ahora: ${conteos.turnos_fijos_demo.join(" ")}`);
  console.log(fuera ? `✗ ${fuera} tabla(s) cambiaron fuera del antro demo` : "✓ Fuera del antro demo no cambió nada");
  process.exitCode = fuera ? 1 : 0;
} else {
  // Sin process.exit(): en Windows, Node aborta si se sale con conexiones de
  // fetch abiertas («UV_HANDLE_CLOSING»).
  console.log(JSON.stringify(conteos, null, 1));
  if (!args.includes("--conteos")) {
    const ahora = new Intl.DateTimeFormat("sv-SE", { timeZone: "America/Mexico_City", dateStyle: "short", timeStyle: "short" }).format(new Date()).replace(" ", "-").replace(":", "");
    mkdirSync(join(RAIZ, "backups"), { recursive: true });
    const archivo = join("backups", `${ahora}-${DEV ? "dev" : "prod"}-club-demo-antes-de-demo.json`);
    writeFileSync(join(RAIZ, archivo), JSON.stringify({ entorno: DEV ? "dev" : "prod", club, hecho_en: new Date().toISOString(), conteos, datos }, null, 1));
    console.log(`Respaldo: ${archivo} (${Object.values(datos).reduce((s, xs) => s + xs.length, 0)} filas; no se imprime su contenido)`);
  }
}
