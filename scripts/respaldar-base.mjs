// Respaldo lógico COMPLETO y CIFRADO de la base (esquema + datos), sin pg_dump.
//
//   RESPALDO_CLAVE=<frase> node scripts/respaldar-base.mjs                 # dev (.env.dev)
//   RESPALDO_CLAVE=<frase> node scripts/respaldar-base.mjs --produccion    # producción: SOLO Diego
//   … [--env=<archivo>] [--retener=<semanas>]
//
// Qué guarda, en UNA transacción REPEATABLE READ de solo lectura (una foto
// consistente aunque la base se esté usando):
//   - todas las tablas de public, con todas sus filas;
//   - auth.users, auth.identities y auth.mfa_factors (con los hashes de
//     contraseña: así se restauran las cuentas tal cual);
//   - storage.buckets y storage.objects (los registros; los ARCHIVOS los
//     respalda scripts/exportar-storage.mjs);
//   - el último valor de las secuencias de public;
//   - el esquema (scripts/db/extraer-esquema.mjs, del catálogo, justo antes).
// Formato y cifrado: ver scripts/respaldo-comun.mjs. El archivo queda en
// backups/base-<AAAA-MM-DD-HH-MM>-<dev|prod>.antroresp (fecha UTC) con un
// resumen sin datos al lado (.antroresp.json: conteos y sha256 del archivo
// cifrado, para revisar una copia sin la frase).
//
// La frase sale de RESPALDO_CLAVE (mínimo 20 caracteres) y nunca se imprime;
// se quita del entorno antes de lanzar procesos hijos. Sin frase, no corre.
// Al terminar descifra el archivo recién escrito y revisa todas las huellas.
//
// Producción: solo con --produccion. Usa scripts/db/conexion-respaldo.mjs (el
// único camino que lee filas de producción: solo lectura en la sesión y en la
// transacción, solo SELECT validado, lista cerrada de tablas de auth/storage,
// rollback al final). Claude Code NO lo corre contra producción.
//
// --retener=<N>: después de un respaldo bueno, borra de backups/ los
// base-*-<mismo origen>.antroresp de más de N semanas (siempre deja los 2 más
// recientes). Sin la bandera no borra nada.
//
// Restaurar: scripts/respaldo-a-sql.mjs (proyecto nuevo) y
// scripts/dev/restaurar-respaldo-prueba.mjs (prueba en dev). Guía completa:
// docs/recuperacion.md, sección 7.

import { existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarRespaldo, urlRespaldo } from "./db/conexion-respaldo.mjs";
import {
  AJUSTES_SESION,
  EXCLUIDAS,
  EXTENSION,
  ErrorRespaldo,
  TABLAS_AUTH,
  TABLAS_STORAGE,
  cifrar,
  consultaColumnas,
  consultaFilas,
  descifrar,
  desempaquetar,
  empaquetar,
  huellaTabla,
  leerFrase,
  sha256,
  verificarPaquete,
} from "./respaldo-comun.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const DIR_BACKUPS = path.join(RAIZ, "backups");
const args = process.argv.slice(2);
const opcion = (n) => args.find((a) => a.startsWith(`--${n}=`))?.slice(n.length + 3);
const produccion = args.includes("--produccion");
const archivoEnv = opcion("env") ?? ".env.dev";
const retener = opcion("retener");
const desconocidas = args.filter((a) => !/^--(produccion|env=.+|retener=\d+)$/.test(a));
if (desconocidas.length || (retener !== undefined && !(Number(retener) >= 1))) {
  console.log("Uso: RESPALDO_CLAVE=<frase> node scripts/respaldar-base.mjs [--produccion] [--env=<archivo>] [--retener=<semanas ≥ 1>]");
  process.exit(1);
}
const origen = produccion ? "prod" : "dev";
const mb = (n) => (n / 1024 / 1024).toFixed(2) + " MB";
const t0 = performance.now();
const tiempos = {};
const marca = (k, desde) => (tiempos[k] = Math.round(performance.now() - desde));

let frase;
try {
  frase = leerFrase();
  // Antes de conectarse a nada: la URL de datos (--env) y la que usa
  // extraer-esquema (.env.dev) tienen que ser del origen pedido.
  urlRespaldo({ archivoEnv, produccion });
  if (archivoEnv !== ".env.dev") urlRespaldo({ archivoEnv: ".env.dev", produccion });
} catch (e) {
  console.log(e.message);
  process.exit(1);
}
if (produccion)
  console.log(
    "PRODUCCIÓN: este respaldo trae TODOS los datos personales y los hashes de contraseña.\n" +
      "Queda cifrado en backups/; la copia fuera de la laptop va a un disco cifrado, nunca a Git, Drive ni WhatsApp.",
  );

// ---------- 1. Esquema (catálogo, conexión aparte) ----------
let t = performance.now();
mkdirSync(DIR_BACKUPS, { recursive: true });
const tmpEsquema = path.join(DIR_BACKUPS, `.esquema-respaldo-${process.pid}.sql`);
const esq = spawnSync(process.execPath, [path.join(RAIZ, "scripts/db/extraer-esquema.mjs"), `--origen=${origen}`, `--salida=${tmpEsquema}`], {
  encoding: "utf8",
});
if (esq.status !== 0 || !existsSync(tmpEsquema)) {
  console.log("No se pudo extraer el esquema:", (esq.stderr || esq.stdout).slice(0, 300));
  process.exit(1);
}
const esquemaSql = readFileSync(tmpEsquema, "utf8");
rmSync(tmpEsquema, { force: true });
marca("esquema_ms", t);

// ---------- 2. Datos, en una sola foto ----------
t = performance.now();
const db = await conectarRespaldo({ archivoEnv, produccion });
const tablas = [];
let secuencias, info, catalogo;
try {
  await db.iniciarFoto();
  [info] = await db.q(
    `select pg_catalog.version() as version, pg_catalog.current_database()::text as base, pg_catalog.now()::text as instante,
      pg_catalog.current_setting('server_version_num') as version_num`,
  );
  const lista = await db.q(
    `select n.nspname::text as esquema, c.relname::text as tabla
     from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
     where c.relkind in ('r', 'p') and not c.relispartition
       and ((n.nspname = 'public') or (n.nspname = 'auth' and c.relname = any ($1)) or (n.nspname = 'storage' and c.relname = any ($2)))
     order by 1, 2`,
    [TABLAS_AUTH, TABLAS_STORAGE],
  );
  for (const { esquema, tabla } of lista) {
    const columnas = (await db.q(consultaColumnas, [esquema, tabla]))
      .filter((c) => c.generada === "")
      .map((c) => ({ nombre: c.nombre, tipo: c.tipo, identidad: c.identidad }));
    const filas = (await db.q(consultaFilas(esquema, tabla, columnas))).map((r) => JSON.parse(r.f));
    tablas.push({ esquema, tabla, columnas, filas });
  }
  secuencias = await db.q(
    `select schemaname::text as esquema, sequencename::text as nombre, last_value::text as ultimo
     from pg_catalog.pg_sequences where schemaname = 'public' order by 2`,
  );
  [catalogo] = await db.q(
    `select (select count(*) from pg_catalog.pg_tables where schemaname = 'public')::int as tablas_public,
      (select count(*) from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public')::int as funciones_public,
      (select count(*) from pg_catalog.pg_policies)::int as politicas,
      (select count(*) from pg_catalog.pg_trigger where not tgisinternal)::int as triggers`,
  );
} finally {
  await db.fin();
}
marca("datos_ms", t);
const faltan = [...TABLAS_AUTH.map((x) => `auth.${x}`), ...TABLAS_STORAGE.map((x) => `storage.${x}`)].filter(
  (n) => !tablas.some((tb) => `${tb.esquema}.${tb.tabla}` === n),
);
if (faltan.some((n) => n === "auth.users" || n === "auth.identities")) {
  console.log("ABORTO: no se encontraron las tablas de usuarios de auth:", faltan.join(", "));
  process.exit(1);
}

// ---------- 3. Manifiesto, paquete y cifrado ----------
t = performance.now();
const ahora = new Date();
const sello = ahora.toISOString().replace(/[:T]/g, "-").slice(0, 16);
let nombre = `base-${sello}-${origen}${EXTENSION}`;
for (let i = 2; existsSync(path.join(DIR_BACKUPS, nombre)); i++) nombre = `base-${sello}-${origen}-${i}${EXTENSION}`;
const manifiesto = {
  formato: "antroapp-respaldo-base",
  version: 1,
  fecha: ahora.toISOString(),
  instante_foto: info.instante,
  origen,
  ref: db.ref,
  servidor: info.version,
  version_num: info.version_num,
  aislamiento: "repeatable read, read only (una sola foto)",
  sesion: AJUSTES_SESION,
  esquema: { sha256: sha256(Buffer.from(esquemaSql, "utf8")), bytes: Buffer.byteLength(esquemaSql), ...catalogo, nota: "extraído del catálogo en una conexión aparte, justo antes de la foto de datos" },
  tablas: tablas.map((tb) => ({ esquema: tb.esquema, tabla: tb.tabla, columnas: tb.columnas.length, filas: tb.filas.length, sha256: huellaTabla(tb.columnas, tb.filas) })),
  secuencias: secuencias.length,
  no_incluye: { ...EXCLUIDAS, ausentes: faltan },
  totales: { tablas: tablas.length, filas: tablas.reduce((a, tb) => a + tb.filas.length, 0) },
};
const paquete = { manifiesto, esquema_sql: esquemaSql, tablas, secuencias };
const plano = Buffer.from(JSON.stringify(paquete), "utf8");
const comprimido = empaquetar(paquete);
const cifrado = cifrar(comprimido, frase);
const destino = path.join(DIR_BACKUPS, nombre);
writeFileSync(destino + ".parcial", cifrado);
renameSync(destino + ".parcial", destino);
marca("cifrado_ms", t);

// ---------- 4. Autoverificación: descifrar lo escrito y revisar huellas ----------
t = performance.now();
try {
  const releido = desempaquetar(descifrar(readFileSync(destino), frase));
  const problemas = verificarPaquete(releido);
  if (problemas.length) throw new ErrorRespaldo("VERIFICACION", problemas.slice(0, 5).join("; "));
} catch (e) {
  console.log(`FALLA: el archivo escrito no pasó la verificación (${e.message}). Se borra.`);
  rmSync(destino, { force: true });
  process.exit(1);
}
marca("verificacion_ms", t);
const resumen = {
  formato: "antroapp-respaldo-base (resumen sin datos)",
  archivo: nombre,
  fecha: manifiesto.fecha,
  origen,
  bytes: cifrado.length,
  sha256_archivo: sha256(cifrado),
  tablas: manifiesto.totales.tablas,
  filas: manifiesto.totales.filas,
  esquema_sha256: manifiesto.esquema.sha256,
};
writeFileSync(destino + ".json", JSON.stringify(resumen, null, 2) + "\n");

const porEsquema = {};
for (const tb of manifiesto.tablas) {
  porEsquema[tb.esquema] ??= { tablas: 0, filas: 0 };
  porEsquema[tb.esquema].tablas++;
  porEsquema[tb.esquema].filas += tb.filas;
}
console.log(`Respaldo ${origen} → backups/${nombre}`);
for (const [e, v] of Object.entries(porEsquema)) console.log(`  ${e}: ${v.tablas} tablas, ${v.filas} filas`);
console.log(`  secuencias: ${secuencias.length} · esquema: ${mb(manifiesto.esquema.bytes)} (sha256 ${manifiesto.esquema.sha256.slice(0, 12)}…)`);
console.log(`  tamaño: JSON ${mb(plano.length)} → gzip ${mb(comprimido.length)} → cifrado ${mb(cifrado.length)}`);
console.log(`  tiempos: esquema ${tiempos.esquema_ms} ms, datos ${tiempos.datos_ms} ms, cifrado ${tiempos.cifrado_ms} ms, verificación ${tiempos.verificacion_ms} ms, total ${Math.round(performance.now() - t0)} ms`);
console.log(`  sha256 del archivo cifrado: ${resumen.sha256_archivo}`);
console.log("OK: respaldo escrito, descifrado de vuelta y con todas las huellas iguales.");

// ---------- 5. Retención ----------
if (retener !== undefined) {
  const patron = new RegExp(`^base-(\\d{4}-\\d{2}-\\d{2})-\\d{2}-\\d{2}-${origen}(-\\d+)?\\${EXTENSION}$`);
  const todos = readdirSync(DIR_BACKUPS).filter((f) => patron.test(f)).sort();
  const limite = Date.now() - Number(retener) * 7 * 24 * 3600 * 1000;
  const candidatos = todos.slice(0, Math.max(0, todos.length - 2)).filter((f) => Date.parse(f.match(patron)[1] + "T00:00:00Z") < limite);
  for (const f of candidatos) {
    rmSync(path.join(DIR_BACKUPS, f), { force: true });
    rmSync(path.join(DIR_BACKUPS, f + ".json"), { force: true });
  }
  console.log(`Retención (${retener} semanas): ${candidatos.length} respaldo(s) ${origen} viejo(s) borrado(s); quedan ${todos.length - candidatos.length}.`);
}
