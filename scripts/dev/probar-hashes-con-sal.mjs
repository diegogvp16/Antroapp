// SOLO DEV. Prueba de las huellas con pimienta (docs/hashes-con-sal.md):
// lib/domain/huella.ts, las rutas que la usan y sql/post-junta-6/30-hashes-con-sal.sql.
//
//   node scripts/dev/probar-hashes-con-sal.mjs [--sin-servidor] [--puerto=3071]
//
// Requiere el 30 aplicado en dev y SIN pimienta activa (como queda al
// aplicarlo). Lo de la base corre en transacciones que se deshacen: la
// pimienta de prueba (Vault incluido) nunca queda creada. Lo de las rutas
// levanta la app en el puerto 3071 varias veces, con distintas pimientas de
// prueba (aleatorias, nunca se imprimen), y al final borra sus intentos.
// Marca de los datos: t_n7sal_.
import { spawn, execSync } from "node:child_process";
import { createHash, createHmac, randomBytes, randomUUID } from "node:crypto";
import { readFileSync, writeFileSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarDevEscritura, verificarEnvDev } from "../db/conexion.mjs";
import { importarTs } from "./cargar-ts.mjs";

const env = verificarEnvDev();
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const { createClient } = createRequire(path.join(RAIZ, "package.json"))("@supabase/supabase-js");
const PUBLICADO = "0de70000-0000-4000-8000-000000000001"; // Club Demo Dev
const SIN_SERVIDOR = process.argv.includes("--sin-servidor");
const PUERTO = process.argv.find((a) => a.startsWith("--puerto="))?.slice(9) ?? "3071";
const DIST = `.next-n7-${PUERTO}`;
const MARCA = "t_n7sal_" + randomUUID().slice(0, 8);

const sha = (t) => createHash("sha256").update(t).digest("hex");
const hmac = (p, t) => createHmac("sha256", p).update(sha(t)).digest("hex");

const resultados = [];
const nota = (t, ok, d = "") => { resultados.push(ok); console.log(`${ok ? "OK   " : "FALLA"}  ${t}${d ? "  — " + d : ""}`); };

// ---------------------------------------------------------------------------
// A. Lógica pura (lib/domain/huella.ts)
// ---------------------------------------------------------------------------
const H = await importarTs("../../lib/domain/huella.ts", import.meta.url);
{
  const P1 = randomBytes(32).toString("hex");
  const P2 = randomBytes(32).toString("hex");
  const sin = H.configHuellas({});
  nota("A1 sin HASH_PIMIENTA: huella = sha256 de hoy", H.huella("ana@example.com", sin) === sha("ana@example.com") && sin.actual === null);
  nota("A2 sin HASH_PIMIENTA: un solo valor para comparar", H.huellas("1.2.3.4", sin).length === 1 && H.huellas("1.2.3.4", sin)[0] === sha("1.2.3.4"));
  nota("A3 sin HASH_PIMIENTA la anterior se ignora", H.configHuellas({ HASH_PIMIENTA_ANTERIOR: P1 }).anteriores.length === 0);
  const c1 = H.configHuellas({ HASH_PIMIENTA: P1 });
  nota("A4 misma pimienta, mismo valor → misma huella", H.huella("x@y.mx", c1) === H.huella("x@y.mx", H.configHuellas({ HASH_PIMIENTA: P1 })));
  nota("A5 con pimienta = HMAC(pimienta, sha256)", H.huella("x@y.mx", c1) === hmac(P1, "x@y.mx") && H.huella("x@y.mx", c1) !== sha("x@y.mx"));
  nota("A6 distinta pimienta → distinta huella", H.huella("x@y.mx", c1) !== H.huella("x@y.mx", H.configHuellas({ HASH_PIMIENTA: P2 })));
  nota("A7 huella de 64 caracteres hex (cabe en los check de las tablas)", /^[0-9a-f]{64}$/.test(H.huella("x", c1)));
  const ventana = H.configHuellas({ HASH_PIMIENTA: P1, HASH_PIMIENTA_ANTERIOR: "sin-sal" });
  nota("A8 ventana inicial: escribe con P1, compara con P1 y sha256",
    H.huella("a", ventana) === hmac(P1, "a") && JSON.stringify(H.huellas("a", ventana)) === JSON.stringify([hmac(P1, "a"), sha("a")]));
  const rot = H.configHuellas({ HASH_PIMIENTA: P2, HASH_PIMIENTA_ANTERIOR: P1 });
  nota("A9 rotación: escribe con P2, compara con P2 y P1", JSON.stringify(H.huellas("a", rot)) === JSON.stringify([hmac(P2, "a"), hmac(P1, "a")]));
  const corta = H.configHuellas({ HASH_PIMIENTA: "corta" });
  nota("A10 pimienta corta: se ignora (como hoy) y avisa sin mostrar el valor",
    corta.actual === null && corta.avisos.length === 1 && !corta.avisos[0].includes("corta"));
  nota("A11 anterior igual a la actual: se ignora", H.configHuellas({ HASH_PIMIENTA: P1, HASH_PIMIENTA_ANTERIOR: P1 }).anteriores.length === 0);
}

// ---------------------------------------------------------------------------
// B. Catálogo y permisos
// ---------------------------------------------------------------------------
const db = await conectarDevEscritura();
const [{ instalado }] = await db.q(`select to_regclass('public.hash_pimientas') is not null as instalado`);
if (!instalado) {
  console.log("El 30 no está aplicado en dev: node scripts/db/aplicar-dev.mjs sql/post-junta-6/30-hashes-con-sal.sql");
  await db.fin();
  process.exit(1);
}
const [{ n: pimientasAlInicio }] = await db.q(`select count(*)::int as n from public.hash_pimientas`);
nota("B1 dev sin pimienta activa (el 30 aplicado no cambia nada)", pimientasAlInicio === 0, `${pimientasAlInicio} filas`);
const FUNCS = ["public.hash_huellas(text)", "public.hash_pimienta_activar()", "public.hash_pimienta_rotar()",
  "public.hash_pimienta_retirar(boolean)", "public.hash_pimienta_estado()", "public.hash_pimienta_nueva_(integer)"];
{
  const filas = await db.q(
    `select f, r, has_function_privilege(r, f, 'EXECUTE') as x
       from unnest($1::text[]) f, unnest(array['anon','authenticated','service_role']) r`, [FUNCS]);
  const abiertas = filas.filter((x) => x.x && (x.r !== "service_role" || !/hash_huellas|hash_pimienta_estado/.test(x.f)));
  nota("B2 anon y authenticated no ejecutan ninguna; service_role solo hash_huellas y hash_pimienta_estado",
    abiertas.length === 0, abiertas.map((x) => `${x.r}:${x.f}`).join(", "));
  const [t] = await db.q(`select
      bool_or(has_table_privilege(r, 'public.hash_pimientas', p)) filter (where r in ('anon','authenticated')) as api,
      bool_or(has_table_privilege('service_role', 'public.hash_pimientas', p)) filter (where p <> 'SELECT') as svc_escribe,
      has_table_privilege('service_role', 'public.hash_pimientas', 'SELECT') as svc_lee
    from unnest(array['anon','authenticated']) r, unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE']) p`);
  nota("B3 hash_pimientas: nada para anon/authenticated; service_role solo lee", !t.api && !t.svc_escribe && t.svc_lee);
  const [v] = await db.q(`select has_schema_privilege('anon','vault','USAGE') a, has_schema_privilege('authenticated','vault','USAGE') u`);
  nota("B4 el esquema vault no es accesible para anon ni authenticated", !v.a && !v.u);
}

// ---------------------------------------------------------------------------
// C. Base: topes antes, durante y después de activar y de rotar
// ---------------------------------------------------------------------------
const [{ hoy }] = await db.q(`select public.club_fecha_operacion($1)::text as hoy`, [PUBLICADO]).catch(async () =>
  db.q(`select ((now() at time zone c.zona_horaria) - interval '8 hours')::date::text as hoy from public.clubs c where c.id = $1`, [PUBLICADO]));
let sp = 0;
// Una reserva como anon de la API con la IP dada, dentro de la transacción en curso.
async function reservar(ip, tel) {
  const s = `s${++sp}`;
  await db.q(`savepoint ${s}`);
  try {
    await db.q(`select set_config('request.jwt.claims', '{"role":"anon"}', true)`);
    await db.q(`select set_config('request.headers', $1, true)`, [JSON.stringify(ip ? { "cf-connecting-ip": ip } : {})]);
    await db.q("set local role anon");
    await db.q(
      `insert into public.reservations (club_id, cliente_nombre, cliente_telefono, fecha, personas, status, source, qr_code)
       values ($1, $2, $3, $4, 2, 'pendiente', 'organica', 'antro-' || gen_random_uuid())`, [PUBLICADO, MARCA, tel, hoy]);
    await db.q("reset role");
    await db.q(`release savepoint ${s}`);
    return { ok: true };
  } catch (e) {
    await db.q(`rollback to savepoint ${s}`);
    await db.q("reset role");
    return { ok: false, mensaje: e.message, codigo: e.code };
  }
}
async function variasVeces(n, ip, tel) {
  for (let i = 1; i <= n; i++) {
    const r = await reservar(ip, typeof tel === "function" ? tel(i) : tel);
    if (!r.ok) return { ...r, en: i };
  }
  return { ok: true, en: n };
}
// El error de una sentencia (con savepoint, para seguir en la transacción), o null.
async function error(sql) {
  const s = `s${++sp}`;
  await db.q(`savepoint ${s}`);
  try { await db.q(sql); await db.q(`release savepoint ${s}`); return null; } catch (e) { await db.q(`rollback to savepoint ${s}`); return e; }
}
async function enTx(fn) {
  await db.q("begin");
  try { await fn(); } finally { await db.q("rollback"); }
}
const huellasDb = async (t) => (await db.q(`select public.hash_huellas($1) as h`, [t]))[0].h;
const filasTel = async (tel) => (await db.q(
  `select telefono_hash from public.reserva_intentos where club_id = $1 and fecha = $2 and telefono_hash = any($3::text[])`,
  [PUBLICADO, hoy, await huellasDb(tel.slice(-10))])).map((r) => r.telefono_hash);
const secretoActual = async () => (await db.q(
  `select s.decrypted_secret as k from public.hash_pimientas p join vault.decrypted_secrets s on s.id = p.vault_id where p.papel = 'actual'`))[0]?.k;
const tel = (n) => `33${String(70000000 + n + Math.floor(Math.random() * 900000))}`.slice(0, 10);
const ipPrueba = () => `198.51.100.${10 + Math.floor(Math.random() * 200)}`;

try {
  // C1-C2: sin pimienta, idéntico a hoy.
  await enTx(async () => {
    const T = tel(1), IP = ipPrueba();
    const r = await reservar(IP, T);
    const [f] = await db.q(`select telefono_hash, ip_hash from public.reserva_intentos where club_id = $1 and fecha = $2 order by id desc limit 1`, [PUBLICADO, hoy]);
    nota("C1 sin pimienta: teléfono e IP con el sha256 de hoy", r.ok && f?.telefono_hash === sha(T) && f?.ip_hash === sha("reserva:" + IP), r.mensaje ?? "");
    const r4 = await variasVeces(3, ipPrueba(), T);
    nota("C2 sin pimienta: 4ª reserva del mismo teléfono rechazada", !r4.ok && r4.en === 3 && /este teléfono/.test(r4.mensaje ?? ""), `en ${r4.en}: ${r4.mensaje ?? "pasó"}`);
    const IP2 = ipPrueba();
    const r21 = await variasVeces(21, IP2, (i) => tel(100 + i * 3));
    nota("C3 sin pimienta: la 21ª desde la misma IP rechazada", !r21.ok && r21.en === 21 && /conexión/.test(r21.mensaje ?? ""), `en ${r21.en}: ${r21.mensaje ?? "pasó"}`);
  });

  // C4-C10: activación con filas viejas (migración en el sitio).
  await enTx(async () => {
    const T = tel(2), IP = ipPrueba();
    await variasVeces(2, IP, T);                          // 2 del teléfono, sin sal
    await variasVeces(17, IP, (i) => tel(200 + i * 3));   // 19 desde la IP, sin sal
    const [{ a }] = await db.q(`select public.hash_pimienta_activar() as a`);
    nota("C4 activar: convierte las filas viejas", a.version === 1 && a.filas_convertidas >= 19, JSON.stringify(a));
    const k = await secretoActual();
    const h = await huellasDb(T);
    nota("C5 con pimienta: un solo valor, = HMAC(pimienta, sha256) igual que en Node", h.length === 1 && h[0] === hmac(k, T) && h[0] !== sha(T));
    nota("C6 mismo valor, misma pimienta → misma huella", JSON.stringify(await huellasDb(T)) === JSON.stringify(h));
    const [{ sinSal }] = await db.q(`select count(*)::int as "sinSal" from public.reserva_intentos where telefono_hash = $1 or ip_hash = $2`, [sha(T), sha("reserva:" + IP)]);
    nota("C7 después de activar no queda ninguna huella sin sal de esos datos", sinSal === 0, `${sinSal}`);
    const t3 = await reservar(IP, T);
    const t4 = await reservar(ipPrueba(), T);
    nota("C8 tope por teléfono cruza la migración: 3ª pasa, 4ª rechazada", t3.ok && !t4.ok && /este teléfono/.test(t4.mensaje ?? ""), `${t3.mensaje ?? ""} / ${t4.mensaje ?? "pasó"}`);
    const i21 = await reservar(IP, tel(300));
    nota("C9 tope por IP cruza la migración: la 21ª rechazada", !i21.ok && /conexión/.test(i21.mensaje ?? ""), i21.mensaje ?? "pasó");
    const [f] = await db.q(`select telefono_hash from public.reserva_intentos where club_id = $1 and fecha = $2 order by id desc limit 1`, [PUBLICADO, hoy]);
    nota("C10 las filas nuevas se guardan con HMAC", f.telefono_hash === hmac(k, T));
    const dos = await error(`select public.hash_pimienta_activar()`);
    nota("C11 activar dos veces: rechazado", dos?.code === "P0001", dos?.message ?? "pasó");
  });

  // C12-C20: rotación, ventana y retiro.
  await enTx(async () => {
    await db.q(`select public.hash_pimienta_activar()`);
    const T = tel(3);
    await variasVeces(2, ipPrueba(), T);
    const k1 = await secretoActual();
    const [{ r }] = await db.q(`select public.hash_pimienta_rotar() as r`);
    const k2 = await secretoActual();
    const h = await huellasDb(T);
    nota("C12 rotar: [actual, anterior], distintas, y con la fórmula de Node", r.version === 2 && h.length === 2 && h[0] === hmac(k2, T) && h[1] === hmac(k1, T) && h[0] !== h[1]);
    const t3 = await reservar(ipPrueba(), T);
    const t4 = await reservar(ipPrueba(), T);
    nota("C13 durante la ventana el tope cuenta las dos pimientas: 3ª pasa, 4ª rechazada", t3.ok && !t4.ok, `${t3.mensaje ?? ""} / ${t4.mensaje ?? "pasó"}`);
    const filas = await filasTel(T);
    nota("C14 la fila nueva va con la pimienta actual", filas.filter((x) => x === h[0]).length === 1 && filas.filter((x) => x === h[1]).length === 2);
    const otra = await error(`select public.hash_pimienta_rotar()`);
    nota("C15 rotar otra vez sin retirar: rechazado", otra?.code === "P0001", otra?.message ?? "pasó");
    const antes = await error(`select public.hash_pimienta_retirar()`);
    nota("C16 retirar antes de 7 días: rechazado", antes?.code === "P0001" && /ventana/i.test(antes.message), antes?.message ?? "pasó");
    // Simula que pasaron 8 días y que las 2 filas viejas son de antes de rotar.
    await db.q(`update public.hash_pimientas set papel_desde = now() - interval '8 days' where papel = 'anterior'`);
    await db.q(`update public.reserva_intentos set creado_en = now() - interval '9 days' where telefono_hash = $1`, [h[1]]);
    const [{ x }] = await db.q(`select public.hash_pimienta_retirar() as x`);
    const [{ v }] = await db.q(`select count(*)::int as v from vault.secrets where name like 'antroapp_hash_pimienta_v1_%'`);
    nota("C17 retirar después de la ventana: borra las filas viejas y el secreto de Vault", x.retirada === 1 && x.filas_borradas >= 2 && v === 0, JSON.stringify(x));
    const h2 = await huellasDb(T);
    nota("C18 después de retirar: un solo valor, el de la actual", h2.length === 1 && h2[0] === h[0]);
    const d = await variasVeces(3, ipPrueba(), T);
    nota("C19 después de retirar el tope sigue: 1 + 2 pasan, la siguiente rechazada", !d.ok && d.en === 3, `en ${d.en}: ${d.mensaje ?? "pasó"}`);
  });
  await enTx(async () => {
    await db.q(`select public.hash_pimienta_activar()`);
    await db.q(`select public.hash_pimienta_rotar()`);
    const [{ x }] = await db.q(`select public.hash_pimienta_retirar(true) as x`);
    const [{ e }] = await db.q(`select public.hash_pimienta_estado() as e`);
    nota("C20 retirar forzado (pimienta filtrada) y estado sin secretos", x.retirada === 1 && e.activa === true && e.version_actual === 2 && e.version_anterior === null && e.secretos_en_vault === 1
      && !JSON.stringify(e).match(/[0-9a-f]{64}/), JSON.stringify(e));
  });
  // C21: si alguien borra el secreto de Vault, se detiene (no vuelve a sin sal).
  await enTx(async () => {
    await db.q(`select public.hash_pimienta_activar()`);
    await db.q(`delete from vault.secrets s using public.hash_pimientas p where s.id = p.vault_id`);
    const r = await reservar(ipPrueba(), tel(4));
    nota("C21 sin el secreto en Vault: la reserva sin cuenta se detiene con error genérico (no P0001)", !r.ok && r.codigo === "XX000", `${r.codigo} ${r.mensaje ?? ""}`);
  });
  const [{ n: pimientasAlFinal }] = await db.q(`select count(*)::int as n from public.hash_pimientas`);
  const [{ v: secretosSueltos }] = await db.q(`select count(*)::int as v from vault.secrets where name like 'antroapp_hash_pimienta_%'`);
  nota("C22 al terminar: sin pimienta ni secretos en dev (todo se deshizo)", pimientasAlFinal === 0 && secretosSueltos === 0);
} catch (e) {
  nota("C error inesperado", false, e.message);
}

// ---------------------------------------------------------------------------
// D. API real (PostgREST): nada de la pimienta visible
// ---------------------------------------------------------------------------
const svc = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
const anon = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
const correoUsuario = `${MARCA}@example.com`;
const clave = "Prueba-" + randomUUID();
let usuarioId = null;
try {
  const creado = await svc.auth.admin.createUser({ email: correoUsuario, password: clave, email_confirm: true });
  usuarioId = creado.data.user?.id ?? null;
  const sesion = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
  const entro = await sesion.auth.signInWithPassword({ email: correoUsuario, password: clave });
  if (entro.error) throw new Error("no se pudo entrar con el usuario de prueba: " + entro.error.message);
  for (const [nombre, c] of [["anon", anon], ["authenticated (sin perfil)", sesion]]) {
    const llamadas = [
      await c.rpc("hash_huellas", { p_texto: "3300000000" }),
      await c.rpc("hash_pimienta_activar"),
      await c.rpc("hash_pimienta_rotar"),
      await c.rpc("hash_pimienta_retirar", { p_forzar: true }),
      await c.rpc("hash_pimienta_estado"),
    ];
    nota(`D1 ${nombre}: ninguna función de huellas se ejecuta por la API`, llamadas.every((x) => x.error), llamadas.map((x) => x.error?.code ?? "PASÓ").join(","));
    const t = await c.from("hash_pimientas").select("*");
    nota(`D2 ${nombre}: hash_pimientas no se lee`, !!t.error || (t.data ?? []).length === 0, t.error?.code ?? `${t.data?.length} filas`);
    const v = await c.schema("vault").from("decrypted_secrets").select("*");
    nota(`D3 ${nombre}: vault.decrypted_secrets no se lee`, !!v.error, v.error?.code ?? "PASÓ");
    const ri = await c.from("reserva_intentos").select("*");
    nota(`D4 ${nombre}: reserva_intentos no se lee`, !!ri.error || (ri.data ?? []).length === 0, ri.error?.code ?? `${ri.data?.length} filas`);
  }
  const s1 = await svc.rpc("hash_pimienta_activar");
  const s2 = await svc.rpc("hash_pimienta_rotar");
  nota("D5 service_role tampoco activa ni rota", !!s1.error && !!s2.error, `${s1.error?.code} ${s2.error?.code}`);
  const e = await svc.rpc("hash_pimienta_estado");
  nota("D6 service_role ve el estado (sin secretos): inactiva", !e.error && e.data?.activa === false, e.error?.message ?? JSON.stringify(e.data));
  const [{ n }] = await db.q(`select count(*)::int as n from public.hash_pimientas`);
  nota("D7 después de las llamadas por la API sigue sin pimienta", n === 0);
  // Reserva sin cuenta de verdad, con el 30 aplicado y sin pimienta: igual que hoy.
  const T = tel(5);
  const ins = await anon.from("reservations").insert({ club_id: PUBLICADO, cliente_nombre: MARCA, cliente_telefono: T, fecha: hoy, personas: 2, status: "pendiente", source: "organica", qr_code: "antro-" + randomUUID() });
  const [f] = await db.q(`select (ip_hash is not null) as con_ip from public.reserva_intentos where club_id = $1 and fecha = $2 and telefono_hash = $3`, [PUBLICADO, hoy, sha(T)]);
  nota("D8 por la API: la reserva sin cuenta entra y guarda el sha256 de hoy (con IP)", !ins.error && f?.con_ip === true, ins.error?.message ?? (f ? "" : "sin intento"));
  await db.q(`delete from public.reservations where cliente_nombre = $1`, [MARCA]);
  await db.q(`delete from public.reserva_intentos where telefono_hash = $1`, [sha(T)]);
} catch (e) {
  nota("D error inesperado", false, e.message);
} finally {
  if (usuarioId) await svc.auth.admin.deleteUser(usuarioId);
}

// ---------------------------------------------------------------------------
// E. Rutas de la app (login y avisos de error) con la app levantada en fases
// ---------------------------------------------------------------------------
const BASE = `http://localhost:${PUERTO}`;
const TSCONFIG = path.join(RAIZ, "tsconfig.json");
let servidor = null;

function detener() {
  if (!servidor) return;
  try {
    if (process.platform === "win32") execSync(`taskkill /pid ${servidor.pid} /T /F`, { stdio: "ignore" });
    else servidor.kill("SIGTERM");
  } catch { /* ya no estaba */ }
  servidor = null;
}
// next dev agrega DIST a tsconfig.json (y puede reordenar la lista). Al
// terminar: si, sin lo nuestro, queda lo mismo que al empezar, se deja el
// archivo de antes tal cual; si otro carril agregó algo mientras tanto, solo
// se quitan nuestras líneas.
const TSCONFIG_ANTES = readFileSync(TSCONFIG, "utf8");
function limpiarTsconfig() {
  const actual = readFileSync(TSCONFIG, "utf8");
  const despues = actual.split("\n").filter((l) => !l.includes(`"${DIST}/`)).join("\n").replace(/,(\s*)\n(\s*)\]/g, "$1\n$2]");
  try {
    const conjunto = (t) => { const o = JSON.parse(t); return JSON.stringify({ ...o, include: [...(o.include ?? [])].sort() }); };
    if (conjunto(despues) === conjunto(TSCONFIG_ANTES)) { if (actual !== TSCONFIG_ANTES) writeFileSync(TSCONFIG, TSCONFIG_ANTES); return; }
  } catch { /* no es JSON simple: solo se quitan las líneas */ }
  if (despues !== actual) writeFileSync(TSCONFIG, despues);
}
async function levantar(extra) {
  detener();
  servidor = spawn("npx", ["next", "dev", "--turbopack", "-p", PUERTO], {
    cwd: RAIZ, stdio: "ignore", shell: process.platform === "win32",
    env: {
      ...Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("HASH_PIMIENTA"))),
      NEXT_PUBLIC_SUPABASE_URL: env.NEXT_PUBLIC_SUPABASE_URL,
      NEXT_PUBLIC_SUPABASE_ANON_KEY: env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
      SUPABASE_SERVICE_ROLE_KEY: env.SUPABASE_SERVICE_ROLE_KEY,
      NEXT_DIST_DIR: DIST,
      ...extra,
    },
  });
  for (let i = 0; i < 120; i++) {
    try {
      const r = await fetch(BASE + "/api/auth/login", { method: "POST", headers: { "content-type": "application/json" }, body: "{}" });
      if (r.status === 400) return;
    } catch { /* todavía no */ }
    await new Promise((ok) => setTimeout(ok, 1000));
  }
  throw new Error("la app no levantó en el puerto " + PUERTO);
}
async function login(email, ip) {
  const r = await fetch(BASE + "/api/auth/login", {
    method: "POST", headers: { "content-type": "application/json", "x-forwarded-for": ip },
    body: JSON.stringify({ email, password: "incorrecta-" + MARCA }),
  });
  return r.status;
}
async function aviso(ip) {
  const r = await fetch(BASE + "/api/errores", {
    method: "POST", headers: { "content-type": "application/json", "x-forwarded-for": ip },
    body: JSON.stringify({ mensaje: `prueba ${MARCA}`, ruta: "/prueba" }),
  });
  return r.status;
}
const veces = async (n, fn) => { const s = []; for (let i = 0; i < n; i++) s.push(await fn()); return s; };

if (!SIN_SERVIDOR) {
  const P1 = randomBytes(32).toString("hex");
  const P2 = randomBytes(32).toString("hex");
  const C = `${MARCA}_c@example.com`, D = `${MARCA}_d@example.com`, F = `${MARCA}_f@example.com`;
  const IPA = ipPrueba(), IPE = `192.0.2.${10 + Math.floor(Math.random() * 200)}`;
  const variantes = (t) => [sha(t), hmac(P1, t), hmac(P2, t)];
  try {
    // F0: sin variable → exactamente como hoy.
    await levantar({});
    const f0 = await veces(3, () => login(C, IPA));
    const [{ n: n0 }] = await db.q(`select count(*)::int as n from public.login_intentos where email_hash = $1 and ip_hash = $2`, [sha(C), sha(IPA)]);
    nota("E1 sin HASH_PIMIENTA: login guarda el sha256 de hoy", f0.every((s) => s === 401) && n0 === 3, `${f0} / ${n0} filas`);
    const a0 = await veces(15, () => aviso(IPE));
    const [{ n: e0 }] = await db.q(`select count(*)::int as n from public.app_errores where ip_hash = $1`, [sha(IPE)]);
    nota("E2 sin HASH_PIMIENTA: /api/errores guarda el sha256 de hoy", a0.every((s) => s === 200) && e0 === 15, `${[...new Set(a0)]} / ${e0}`);

    // F1: primera pimienta con ventana (anterior = sin-sal).
    await levantar({ HASH_PIMIENTA: P1, HASH_PIMIENTA_ANTERIOR: "sin-sal" });
    const f1 = await veces(3, () => login(C, IPA));
    const [{ n: n1 }] = await db.q(`select count(*)::int as n from public.login_intentos where email_hash = $1 and ip_hash = $2`, [hmac(P1, C), hmac(P1, IPA)]);
    nota("E3 ventana: 3 viejos + 2 nuevos = 5 fallos → el 6º intento bloqueado (429)", JSON.stringify(f1) === "[401,401,429]" && n1 === 2, `${f1} / ${n1} filas con P1`);
    const a1 = await veces(6, () => aviso(IPE));
    nota("E4 ventana: /api/errores cuenta los 15 viejos: 5 más pasan y el 21º es 429", JSON.stringify(a1) === "[200,200,200,200,200,429]", `${a1}`);

    // F2: solo P1 (ventana terminada).
    await levantar({ HASH_PIMIENTA: P1 });
    const f2 = await veces(1, () => login(C, IPA));
    nota("E5 sin ventana, los viejos ya no cuentan (por eso se purgan después): 401", f2[0] === 401, `${f2}`);
    const d2 = await veces(6, () => login(D, IPA));
    nota("E6 con P1: 5 fallos y el 6º bloqueado", JSON.stringify(d2) === "[401,401,401,401,401,429]", `${d2}`);

    // F3: rotación (P2 actual, P1 anterior).
    await levantar({ HASH_PIMIENTA: P2, HASH_PIMIENTA_ANTERIOR: P1 });
    const d3 = await login(D, IPA);
    const f3 = await login(F, IPA);
    const [{ n: n3 }] = await db.q(`select count(*)::int as n from public.login_intentos where email_hash = $1`, [hmac(P2, F)]);
    nota("E7 rotación: el bloqueo hecho con P1 sigue (429) y lo nuevo se guarda con P2", d3 === 429 && f3 === 401 && n3 === 1, `${d3} ${f3} ${n3}`);

    // F4: solo P2.
    await levantar({ HASH_PIMIENTA: P2 });
    const d4 = await login(D, IPA);
    const g4 = await veces(5, () => login(F, IPA));
    nota("E8 después de la rotación: lo de P1 ya no cuenta y el tope sigue con P2", d4 === 401 && JSON.stringify(g4) === "[401,401,401,401,429]", `${d4} / ${g4}`);

    // F5: pimienta inválida → como hoy.
    await levantar({ HASH_PIMIENTA: "corta" });
    await login(`${MARCA}_g@example.com`, IPA);
    const [{ n: n5 }] = await db.q(`select count(*)::int as n from public.login_intentos where email_hash = $1`, [sha(`${MARCA}_g@example.com`)]);
    nota("E9 pimienta inválida (corta): se ignora y queda como hoy", n5 === 1);
  } catch (e) {
    nota("E error inesperado", false, e.message);
  } finally {
    detener();
    limpiarTsconfig();
    try { rmSync(path.join(RAIZ, DIST), { recursive: true, force: true }); } catch { /* lo deja */ }
    const correos = [C, D, F, `${MARCA}_g@example.com`];
    await db.q(`delete from public.login_intentos where email_hash = any($1::text[])`, [correos.flatMap(variantes)]);
    await db.q(`delete from public.app_errores where ip_hash = any($1::text[])`, [variantes(IPE)]);
    const [{ q }] = await db.q(`select count(*)::int as q from public.login_intentos where ip_hash = any($1::text[])`, [variantes(IPA)]);
    nota("E10 limpieza: no quedan intentos de la prueba", q === 0, `${q}`);
  }
}

await db.fin();
const pasan = resultados.filter(Boolean).length;
console.log(`\nResultado: ${pasan}/${resultados.length}`);
process.exit(pasan === resultados.length ? 0 : 1);
