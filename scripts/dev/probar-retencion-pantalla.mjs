// SOLO DEV. Rutas y pantalla de la baja de clientes y la purga
// (docs/retencion.md). No da de baja a nadie: solo vistas previas y una
// purga con los plazos por defecto (que no toca nada).
//
//   Servidor con las banderas encendidas, p. ej.:
//     NEXT_DIST_DIR=.next-n7ret NEXT_PUBLIC_BAJA_CLIENTES=1 RETENCION_ACTIVA=1 \
//       CRON_SECRET=<algo> PUERTO=3061 node scripts/dev/servidor-dev.mjs
//   y luego:
//     CRON_SECRET=<lo mismo> PLAYWRIGHT_DESDE=<carpeta con node_modules/playwright> \
//       node scripts/dev/probar-retencion-pantalla.mjs http://localhost:3061
//
// Revisa: la ruta de baja sin sesión (401) y con un cliente (403); la tarea
// diaria sin secreto (401) y con él (purga 0 filas con plazos vacíos); la
// pantalla /admin/retencion a 390 y 360 px (sin scroll horizontal, botones de
// 40 px, vista previa de un correo que no existe, vista previa de la purga).
// Capturas en screenshots-n7-retencion/ (ignorada por Git).
import { mkdirSync, readFileSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { conectarDevEscritura, verificarEnvDev } from "../db/conexion.mjs";

verificarEnvDev();
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const req = createRequire(path.join(RAIZ, "package.json"));
async function cargarPlaywright() {
  try {
    return req("playwright");
  } catch {
    if (process.env.PLAYWRIGHT_DESDE) return import(pathToFileURL(path.join(process.env.PLAYWRIGHT_DESDE, "node_modules", "playwright", "index.mjs")).href);
    console.log("Falta Playwright: define PLAYWRIGHT_DESDE (carpeta con node_modules/playwright).");
    process.exit(1);
  }
}
const { chromium } = await cargarPlaywright();
const BASE = process.argv.slice(2).find((a) => !a.startsWith("--")) ?? "http://localhost:3061";
const SHOTS = path.join(RAIZ, "screenshots-n7-retencion") + path.sep;
mkdirSync(SHOTS, { recursive: true });
const cred = JSON.parse(readFileSync(path.join(RAIZ, "backups/dev-credenciales.json"), "utf8"));
const CRON = process.env.CRON_SECRET ?? "";

let pasan = 0, fallan = 0;
function nota(texto, ok, detalle = "") {
  if (ok) pasan++; else fallan++;
  console.log(`${ok ? "OK   " : "FALLA"}  ${texto}${!ok && detalle ? "  — " + detalle : ""}`);
}

// La purga de verdad solo se corre si los plazos de dev siguen vacíos.
const db = await conectarDevEscritura();
const [{ n: conPlazo }] = await db.q(`select count(*)::int as n from public.retencion_plazos where dias is not null`);
const [{ n: bajasAntes }] = await db.q(`select count(*)::int as n from public.cliente_bajas`);
const [{ n: ejecAntes }] = await db.q(`select count(*)::int as n from public.retencion_ejecuciones`);

const navegador = await chromium.launch();
async function sesion(email, destino, viewport = { width: 390, height: 844 }) {
  const ctx = await navegador.newContext({ viewport });
  const p = await ctx.newPage();
  const errores = [];
  p.on("pageerror", (e) => errores.push(e.message.slice(0, 140)));
  p.on("console", (m) => { if (m.type() === "error" && !/DevTools|favicon|Download the React/.test(m.text())) errores.push(m.text().slice(0, 140)); });
  await p.goto(BASE + "/cliente/login");
  await p.fill("#email", email);
  await p.fill("#password", cred.password);
  await p.click("button[type=submit]");
  await p.waitForURL(destino, { timeout: 90000 }).catch(() => {});
  return { ctx, p, errores };
}
async function medidas(p, etiqueta) {
  const m = await p.evaluate(() => {
    const ancho = document.documentElement.scrollWidth - document.documentElement.clientWidth;
    const chicos = [...document.querySelectorAll("button, a[href], input:not([type=checkbox])")]
      .filter((e) => e.offsetParent !== null)
      .map((e) => ({ t: (e.textContent || e.id || "").trim().slice(0, 30), h: e.getBoundingClientRect().height }))
      .filter((x) => x.h < 40);
    return { ancho, chicos };
  });
  nota(`${etiqueta}: sin scroll horizontal`, m.ancho <= 0, `${m.ancho}px de más`);
  nota(`${etiqueta}: controles de al menos 40 px`, m.chicos.length === 0, JSON.stringify(m.chicos));
}
const postBaja = (p, cuerpo) => p.evaluate(async (c) => {
  const r = await fetch("/api/admin/baja-cliente", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(c) });
  return { status: r.status, j: await r.json().catch(() => null) };
}, cuerpo);

try {
  // ---------- Rutas sin sesión ----------
  const r1 = await fetch(BASE + "/api/admin/baja-cliente", { method: "POST", headers: { "content-type": "application/json" }, body: "{}" });
  nota("baja sin sesión: 401", r1.status === 401, `${r1.status}`);
  const r2 = await fetch(BASE + "/api/cron/retencion");
  nota("tarea diaria sin secreto: 401", r2.status === 401, `${r2.status}`);
  if (!CRON) nota("CRON_SECRET para probar la tarea diaria", false, "falta en el entorno");
  else if (conPlazo !== 0) nota("plazos de dev vacíos (si no, no se corre la purga de verdad)", false, `${conPlazo} con plazo`);
  else {
    const r3 = await fetch(BASE + "/api/cron/retencion", { headers: { authorization: `Bearer ${CRON}` } });
    const j3 = await r3.json().catch(() => ({}));
    nota("tarea diaria con secreto: corre y con plazos vacíos no toca nada", r3.status === 200 && j3.resultado?.filas === 0 && j3.resultado?.configurados === 0,
      `${r3.status} ${JSON.stringify(j3).slice(0, 160)}`);
  }

  // ---------- Cliente: la ruta lo rechaza ----------
  {
    const { ctx, p } = await sesion(cred.usuarios.cliente, /\/cliente(?!\/login)/);
    const r = await postBaja(p, { correo: "t_n7ret_noexiste@example.com", simular: true });
    nota("baja con sesión de cliente: 403", r.status === 403, `${r.status}`);
    await ctx.close();
  }

  // ---------- Admin: la pantalla ----------
  for (const viewport of [{ width: 390, height: 844 }, { width: 360, height: 740 }]) {
    const { ctx, p, errores } = await sesion(cred.usuarios.admin, /\/admin$/, viewport);
    await p.goto(BASE + "/admin/retencion");
    const titulo = p.getByRole("heading", { name: "Baja de clientes y plazos" });
    await titulo.waitFor({ timeout: 90000 }).catch(() => {});
    nota(`admin ${viewport.width}: abre /admin/retencion`, await titulo.isVisible().catch(() => false));
    await p.getByText("Errores de la app").first().waitFor({ timeout: 30000 }).catch(() => {});
    await medidas(p, `admin ${viewport.width}`);
    await p.screenshot({ path: `${SHOTS}retencion-${viewport.width}.png`, fullPage: true });

    await p.fill("#baja-correo", "t_n7ret_noexiste@example.com");
    await p.getByRole("button", { name: "Revisar qué se borra" }).click();
    const sinCuenta = p.getByText("No hay cuenta con ese correo.");
    await sinCuenta.waitFor({ timeout: 30000 }).catch(() => {});
    nota(`admin ${viewport.width}: vista previa de un correo que no existe`, await sinCuenta.isVisible().catch(() => false));
    const boton = p.getByRole("button", { name: "Dar de baja" });
    nota(`admin ${viewport.width}: «Dar de baja» apagado hasta escribir BAJA`, await boton.isDisabled().catch(() => false));
    await medidas(p, `admin ${viewport.width} con vista previa`);
    await p.screenshot({ path: `${SHOTS}retencion-vista-${viewport.width}.png`, fullPage: true });

    await p.getByRole("button", { name: "Vista previa de la purga" }).click();
    const nada = p.getByText("Ningún tipo tiene plazo: la purga no tocaría nada.");
    await nada.waitFor({ timeout: 30000 }).catch(() => {});
    nota(`admin ${viewport.width}: vista previa de la purga con plazos vacíos`, await nada.isVisible().catch(() => false));

    nota(`admin ${viewport.width}: sin errores en la consola`, errores.length === 0, errores.join(" | "));
    const malo = await postBaja(p, { telefono: "12", simular: true });
    nota(`admin ${viewport.width}: la ruta rechaza un teléfono inválido (400)`, malo.status === 400, `${malo.status} ${JSON.stringify(malo.j)}`);
    await ctx.close();
  }
} catch (e) {
  nota("la prueba terminó sin errores inesperados", false, e.message);
} finally {
  await navegador.close();
  const [{ n: bajasDespues }] = await db.q(`select count(*)::int as n from public.cliente_bajas`);
  const [{ n: ejecDespues }] = await db.q(`select count(*)::int as n from public.retencion_ejecuciones`);
  nota("no se dio de baja a nadie ni quedó bitácora de purga", bajasDespues === bajasAntes && ejecDespues === ejecAntes,
    `${bajasAntes}→${bajasDespues}, ${ejecAntes}→${ejecDespues}`);
  await db.fin();
}
console.log(`\n${pasan}/${pasan + fallan} en verde`);
process.exit(fallan ? 1 : 0);
