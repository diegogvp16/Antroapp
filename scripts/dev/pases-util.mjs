// SOLO DEV. Utilidades compartidas de los ensayos de pases consolidados
// (scripts/dev/ensayo-consolidado.mjs, scripts/dev/ensayo-reversa.mjs y
// scripts/dev/probar-pase-verificar.mjs). Toda escritura va a antroapp-dev
// por conectarDevEscritura, que se niega si la conexión es de producción.
import { spawnSync } from "node:child_process";
import { readFileSync, mkdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarDevEscritura } from "../db/conexion.mjs";
import { huellasCatalogo } from "../pases/huellas.mjs";

export const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
export const leer = (rel) => readFileSync(path.join(RAIZ, rel), "utf8").replace(/\r\n/g, "\n");
export const leerSql = (rel) => leer(path.join("sql", rel + ".sql"));
export const seg = (t0) => (performance.now() - t0) / 1000;

// Sentencias sueltas de un archivo sin transacción (los de CONCURRENTLY), una
// a la vez, como se pegarían en el SQL Editor.
export const sentencias = (texto) => texto.split("\n").filter((l) => !/^\s*--/.test(l)).join("\n")
  .split(";").map((s) => s.trim()).filter(Boolean);
export const porSentencias = (rel) => /(70-indices-prod|10-indices-carga-prod)(-rollback)?$/.test(rel);

// Aplica en dev un texto SQL tal como lo haría el SQL Editor: TODO en una sola
// consulta (si trae begin/commit propios, esos mandan; si no, Postgres lo
// corre como una transacción implícita). Si falla, rollback y error.
export async function aplicarTexto(texto, { db: dbExterno } = {}) {
  const db = dbExterno ?? (await conectarDevEscritura());
  const t0 = performance.now();
  try {
    await db.q(texto);
    return seg(t0);
  } catch (e) {
    await db.q("rollback").catch(() => {});
    const pos = Number(e.position) || 0;
    throw new Error(`${e.message}${pos ? ` (línea ${texto.slice(0, pos).split("\n").length})` : ""}`);
  } finally {
    if (!dbExterno) await db.fin();
  }
}
// Un archivo de sql/ (sin .sql). Los de CONCURRENTLY, sentencia por sentencia.
export async function aplicarArchivo(rel) {
  const texto = leerSql(rel);
  if (!porSentencias(rel)) return aplicarTexto(texto);
  const db = await conectarDevEscritura();
  const t0 = performance.now();
  try { for (const s of sentencias(texto)) await db.q(s); } finally { await db.fin(); }
  return seg(t0);
}
// Un archivo cualquiera del repo (los bloques consolidados).
export const aplicarRuta = (ruta) => aplicarTexto(leer(ruta));

// Foto del esquema con scripts/db/extraer-esquema.mjs (sin las líneas de fecha).
export function fotoEsquema(nombre, dir, origen = "dev") {
  mkdirSync(dir, { recursive: true });
  const salida = path.join(dir, `esquema-${nombre}.sql`);
  const r = spawnSync(process.execPath, [path.join(RAIZ, "scripts/db/extraer-esquema.mjs"), `--origen=${origen}`, `--salida=${salida}`], { encoding: "utf8", cwd: RAIZ });
  if (r.status !== 0) throw new Error("extraer-esquema: " + (r.stdout + r.stderr).slice(-300));
  return readFileSync(salida, "utf8").replace(/\r/g, "").split("\n").filter((l) => !/^-- (Esquema de AntroApp|Extraído|Fecha|Origen|Generado)/i.test(l));
}
export async function huellasDev(opciones = { conServiceRole: true }) {
  const db = await conectarDevEscritura();
  try { return await huellasCatalogo((s) => db.q(s), opciones); } finally { await db.fin(); }
}
export const igual = (a, b) => a.length === b.length && a.every((l, i) => l === b[i]);
export function dif(a, b, n = 6) {
  const sa = new Set(a), sb = new Set(b);
  return [...a.filter((l) => !sb.has(l)).slice(0, n).map((l) => "- " + l), ...b.filter((l) => !sa.has(l)).slice(0, n).map((l) => "+ " + l)].map((l) => l.slice(0, 160));
}
