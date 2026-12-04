// Cambia SOLO el horario (clubs.horario) del antro de demostración, con su
// rollback. No toca ningún otro campo ni otro antro.
//
//   node scripts/demo-horario.mjs --env=.env.local --horario="Lun a Sáb 9pm a 3am"        (simula)
//   node scripts/demo-horario.mjs --env=.env.local --horario="Lun a Sáb 9pm a 3am" --si   (escribe)
//   Rollback: el mismo comando con el horario anterior, que este script imprime
//   y guarda en backups/demo-horario-<prod|dev>-anterior.json; por ejemplo:
//   node scripts/demo-horario.mjs --env=.env.local --horario="Mié a Sáb 9pm a 3am" --si
//
// --env=.env.dev cambia "Club Demo Dev" en antroapp-dev (ensayo).

import { createRequire } from "node:module";
import { readFileSync, writeFileSync, existsSync, mkdirSync } from "node:fs";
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
const REF = DEV ? "ygumrpckbtlngzspqdvo" : "kigltjvakwuuulvzbyri";
const refDe = (jwt) => { try { return JSON.parse(Buffer.from(jwt.split(".")[1], "base64url").toString()).ref; } catch { return null; } };
if (!env.NEXT_PUBLIC_SUPABASE_URL?.includes(REF) || refDe(env.SUPABASE_SERVICE_ROLE_KEY ?? "") !== REF) {
  salir(`${ARCHIVO_ENV} no apunta a ${DEV ? "antroapp-dev" : "producción"}. No se toca nada.`);
}
const CLUB_ID = DEV ? "0de70000-0000-4000-8000-000000000001" : "d2f531df-8116-442e-b967-4a1004fcd02e";
const CLUB_NOMBRE = DEV ? "Club Demo Dev" : "Club Demo";
const HORARIO = arg("horario")?.trim();
if (!HORARIO || HORARIO.length > 120) salir('Falta --horario="..." (máximo 120 caracteres).');
const svc = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

function salir(msg) {
  console.log(`ERROR: ${msg}`);
  process.exit(1);
}

console.log(`Entorno: ${DEV ? "DEV (antroapp-dev)" : "PRODUCCIÓN"}`);
const { data: club, error } = await svc.from("clubs").select("id, nombre, horario").eq("id", CLUB_ID).maybeSingle();
if (error) salir(`leer el antro: ${error.message}`);
if (!club || club.nombre !== CLUB_NOMBRE) salir(`${CLUB_NOMBRE} no existe o cambió de nombre; no se toca nada.`);
console.log(`Horario actual de ${CLUB_NOMBRE}: «${club.horario}»`);
// Sin process.exit() en las salidas normales: en Windows, Node aborta si se
// sale con conexiones de fetch abiertas («UV_HANDLE_CLOSING»).
if (club.horario === HORARIO) {
  console.log("Ya tiene ese horario: no hay nada que cambiar.");
} else if (!args.includes("--si")) {
  console.log(`Horario nuevo: «${HORARIO}»`);
  console.log(`Rollback: node scripts/demo-horario.mjs --env=${ARCHIVO_ENV} --horario="${club.horario}" --si`);
  console.log("\nSimulación: no se escribió nada. Agrega --si para aplicar.");
} else {
  console.log(`Horario nuevo: «${HORARIO}»`);
  console.log(`Rollback: node scripts/demo-horario.mjs --env=${ARCHIVO_ENV} --horario="${club.horario}" --si`);
  const respaldo = join(RAIZ, "backups", `demo-horario-${DEV ? "dev" : "prod"}-anterior.json`);
  mkdirSync(join(RAIZ, "backups"), { recursive: true });
  const historial = existsSync(respaldo) ? JSON.parse(readFileSync(respaldo, "utf8")) : [];
  historial.push({ club_id: CLUB_ID, horario_anterior: club.horario, horario_nuevo: HORARIO, en: new Date().toISOString() });
  writeFileSync(respaldo, JSON.stringify(historial, null, 2));

  const upd = await svc.from("clubs").update({ horario: HORARIO }).eq("id", CLUB_ID).select("id");
  if (upd.error) salir(`actualizar: ${upd.error.message}`);
  if ((upd.data ?? []).length !== 1) salir(`se esperaba 1 fila actualizada y fueron ${(upd.data ?? []).length}`);
  const despues = await svc.from("clubs").select("horario").eq("id", CLUB_ID).single();
  if (despues.error || despues.data.horario !== HORARIO) salir("el horario guardado no coincide; revisar a mano (no se reintenta).");
  console.log(`✓ Guardado: «${despues.data.horario}». Anterior guardado en backups/${respaldo.split(/[\\/]/).pop()}.`);
}
