// Recorrido de los roles en PRODUCCIÓN, de solo lectura (paso 10 del pase 1:
// 49/49 el 24/11/2026). Solo navega y cambia de pestaña: no pulsa botones que
// escriban. Las únicas peticiones que no son GET deben ser el login y RPC de
// lectura. Contraseñas de backups/ (cuentas demo @example.com), nunca se imprimen.
//   PLAYWRIGHT_DESDE=<carpeta con node_modules/playwright> \
//     node scripts/recorrido-produccion.mjs anonimo,rp,cliente,staff,gerente,dueno,gerente_tijuana,admin
// Variables: BASE (URL), CLUB (id de Club Demo), CRED (archivo de cuentas
// demo en backups/), RP_EMAIL y RP_CRED (RP y su archivo de contraseña).
import { mkdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const { chromium } = await import(pathToFileURL(path.join(process.env.PLAYWRIGHT_DESDE, "node_modules", "playwright", "index.mjs")).href);
const BASE = process.env.BASE ?? "https://antroapp.vercel.app";
const CLUB = process.env.CLUB ?? "d2f531df-8116-442e-b967-4a1004fcd02e";
const SHOTS = path.join(RAIZ, process.env.SHOTS ?? "screenshots-recorrido-prod") + path.sep;
mkdirSync(SHOTS, { recursive: true });
const leer = (f) => JSON.parse(readFileSync(path.join(RAIZ, f), "utf8"));
const rpPass = leer(process.env.RP_CRED ?? "backups/2026-11-12-club-demo-credenciales.json").password;
let cuentas = {};
try { cuentas = leer(process.env.CRED ?? "backups/2026-11-24-prod-cuentas-demo.json").cuentas ?? {}; } catch {}
const c = (k) => [cuentas[k]?.email, cuentas[k]?.password];

const CAJA = ["/staff/panel", "/staff/caja", "/staff/nomina"];
// rol → [correo, contraseña, pantallas, destino tras login]
const ROLES = {
  anonimo: [null, null, ["/", "/cliente", `/cliente/${CLUB}`, "/acceso-negocios", "/cliente/login", "/cliente/signup", "/dueno/signup"]],
  rp: [process.env.RP_EMAIL ?? "demo_mariana@example.com", rpPass, ["/rp/panel"], /rp\/panel/],
  cliente: [...c("cliente"), ["/cliente", `/cliente/${CLUB}`, `/cliente/reservar?club=${CLUB}`, "/cliente/perfil"], /\/cliente$/],
  staff: [...c("staff"), CAJA, /staff\/panel/],
  gerente: [...c("gerente"), CAJA, /staff\/panel/],
  gerente_tijuana: [...c("gerente_tijuana"), CAJA, /staff\/panel/],
  dueno: [...c("dueno"), ["/dueno/panel", "/dueno/nomina", "/grupo", "/grupo?tema=claro"], /dueno\/panel|grupo/],
  admin: [...c("admin"), ["/admin"], /admin/],
};
const PESTANAS_RP = ["Perfil", "Reservas", "Turnos", "Nómina"];
// Escrituras esperadas al navegar: login y RPC de lectura (PostgREST usa POST para rpc).
const ESCRITURA_ESPERADA = /\/api\/auth\/login|\/auth\/v1\/token|\/rest\/v1\/rpc\/|\/auth\/v1\/logout/;

const pedidos = (process.argv[2] ?? "anonimo,rp").split(",");
const resultados = [];
const nota = (t, ok, d = "") => { resultados.push(ok); console.log(`${ok ? "OK   " : "FALLA"}  ${t}${d ? "  — " + d : ""}`); };
const nav = await chromium.launch();
try {
  for (const rol of pedidos) {
    const [email, pass, pantallas, destino] = ROLES[rol];
    if (rol !== "anonimo" && (!email || !pass)) { nota(`${rol}: sin cuenta en backups/`, false); continue; }
    const ctx = await nav.newContext({ viewport: { width: 390, height: 844 } });
    const p = await ctx.newPage();
    let errores = [];
    const noGet = [];
    p.on("pageerror", (e) => errores.push(e.message.slice(0, 140)));
    p.on("console", (m) => { if (m.type() === "error" && !/DevTools|favicon/.test(m.text())) errores.push(m.text().slice(0, 140)); });
    p.on("response", (r) => { if (r.status() >= 400 && !/favicon/.test(r.url())) errores.push(`HTTP ${r.status()} ${r.url().slice(0, 90)}`); });
    p.on("request", (r) => { if (!["GET", "HEAD", "OPTIONS"].includes(r.method())) noGet.push(`${r.method()} ${r.url().replace(/\?.*/, "")}`); });

    if (email) {
      await p.goto(BASE + "/cliente/login");
      await p.fill("#email", email);
      await p.fill("#password", pass);
      await p.click("button[type=submit]");
      await p.waitForURL(destino, { timeout: 90000 }).catch(() => {});
      nota(`${rol}: inicia sesión`, destino.test(new URL(p.url()).pathname), new URL(p.url()).pathname);
    }
    const revisar = async (nombre) => {
      await p.waitForLoadState("networkidle", { timeout: 30000 }).catch(() => {});
      await p.waitForTimeout(1500);
      const texto = await p.locator("body").innerText();
      const ancho = await p.evaluate(() => document.documentElement.scrollWidth);
      const caida = /Application error|Algo salió mal|Unhandled Runtime Error/.test(texto);
      const archivo = `${rol}-${nombre.replace(/[^a-z0-9]+/gi, "_").replace(/^_|_$/g, "") || "inicio"}.png`;
      await p.screenshot({ path: SHOTS + archivo, fullPage: true });
      const ok = !caida && ancho <= 390 && errores.length === 0;
      nota(`${rol} ${nombre}`, ok, [caida && "pantalla de error", ancho > 390 && `scroll horizontal ${ancho}px`, ...errores].filter(Boolean).join(" | "));
      errores = [];
      return texto;
    };
    for (const ruta of pantallas) {
      await p.goto(BASE + ruta);
      if (rol === "rp") {
        for (const pestana of PESTANAS_RP) {
          await p.getByRole("tab", { name: pestana }).or(p.getByRole("button", { name: pestana, exact: true })).first().click().catch(() => {});
          await revisar(`${ruta} ${pestana}`);
        }
        continue;
      }
      const texto = await revisar(ruta);
      if (ruta === "/grupo?tema=claro") {
        const claro = await p.evaluate(() => !!document.querySelector(".theme-caja-claro"));
        const oscuro = await p.evaluate(() => !!document.querySelector(".theme-caja"));
        nota("?tema=claro no aplica (sigue oscuro)", !claro && oscuro, `claro=${claro} oscuro=${oscuro}`);
      }
      if (rol === "staff" && ruta === "/staff/nomina") nota("staff no ve la nómina", /Solo el gerente/i.test(texto));
      if (rol === "dueno" && ruta === "/grupo") nota("dueño de grupo ve sus 2 antros en /grupo", /Tijuana/.test(texto) && /Club Demo|Antro Borrador Dev/.test(texto));
      if (rol === "dueno" && ruta === "/dueno/panel") nota("dueño de grupo abre el panel de Tijuana", /Tijuana/.test(texto));
      if (rol === "gerente_tijuana" && ruta === "/staff/panel") nota("gerente de Tijuana ve Tijuana", /Tijuana/.test(texto));
    }
    const inesperadas = noGet.filter((u) => !ESCRITURA_ESPERADA.test(u));
    const rpcs = [...new Set(noGet.filter((u) => /rpc\//.test(u)).map((u) => u.split("/rpc/")[1]))];
    nota(`${rol}: sin escrituras fuera de login y RPC de lectura`, inesperadas.length === 0, inesperadas.slice(0, 5).join(" | "));
    if (rpcs.length) console.log(`       RPC llamadas: ${rpcs.join(", ")}`);
    await ctx.close();
  }
} finally {
  await nav.close();
}
const pasan = resultados.filter(Boolean).length;
console.log(`\nResultado: ${pasan}/${resultados.length}  (capturas en ${SHOTS})`);
process.exit(pasan === resultados.length ? 0 : 1);
