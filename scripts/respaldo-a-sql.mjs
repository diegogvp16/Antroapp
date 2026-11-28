// Descifra un respaldo de scripts/respaldar-base.mjs, revisa sus huellas y,
// si se pide, lo convierte en archivos .sql para restaurar en un proyecto de
// Supabase NUEVO (docs/recuperacion.md, sección 7). No se conecta a ninguna base.
//
//   RESPALDO_CLAVE=<frase> node scripts/respaldo-a-sql.mjs backups/base-<…>.antroresp              # solo verifica
//   RESPALDO_CLAVE=<frase> node scripts/respaldo-a-sql.mjs backups/base-<…>.antroresp --sql        # + archivos .sql
//
// Con --sql escribe en backups/restaurar-<nombre del respaldo>/ (o --salida=,
// que debe quedar dentro de backups/):
//   0-esquema.sql            estructura, funciones, RLS, triggers, buckets (extraer-esquema)
//   1-auth.sql               auth.users, auth.identities, auth.mfa_factors
//   2-public.sql             todas las tablas de public y sus secuencias
//   3-storage-registros.sql  storage.buckets y storage.objects (ver la guía: normalmente NO se aplica)
//   manifiesto.json          conteos y huellas, sin datos
// Cada archivo de datos es una sola transacción con session_replication_role =
// replica (sin triggers ni revisión de llaves mientras carga) y los mismos
// ajustes de texto del respaldo. LOS .sql VAN EN CLARO: traen datos personales
// y hashes de contraseña. Se borran al terminar de restaurar.

import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { archivoSql, descifrar, desempaquetar, leerFrase, sentenciasDatos, sentenciasSecuencias, verificarPaquete } from "./respaldo-comun.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const archivo = args.find((a) => !a.startsWith("--"));
const conSql = args.includes("--sql");
const salidaArg = args.find((a) => a.startsWith("--salida="))?.slice(9);
if (!archivo) {
  console.log("Uso: RESPALDO_CLAVE=<frase> node scripts/respaldo-a-sql.mjs <archivo.antroresp> [--sql [--salida=backups/<carpeta>]]");
  process.exit(1);
}

let paquete;
try {
  const frase = leerFrase();
  const t = performance.now();
  paquete = desempaquetar(descifrar(readFileSync(path.resolve(RAIZ, archivo)), frase));
  const problemas = verificarPaquete(paquete);
  if (problemas.length) {
    console.log(`FALLA: ${problemas.length} problema(s) de huellas:\n  ${problemas.slice(0, 10).join("\n  ")}`);
    process.exit(1);
  }
  const m = paquete.manifiesto;
  console.log(`Respaldo ${m.origen} (${m.ref}) del ${m.fecha}: ${m.totales.tablas} tablas, ${m.totales.filas} filas, ${m.secuencias} secuencias.`);
  console.log(`Huellas: ${m.tablas.length}/${m.tablas.length} tablas y el esquema coinciden con el manifiesto (${Math.round(performance.now() - t)} ms).`);
} catch (e) {
  console.log(`FALLA: ${e.message}`);
  process.exit(1);
}
if (!conSql) process.exit(0);

const DIR_BACKUPS = path.join(RAIZ, "backups");
const salida = path.resolve(RAIZ, salidaArg ?? path.join("backups", "restaurar-" + path.basename(archivo).replace(/\.antroresp$/, "")));
if (path.relative(DIR_BACKUPS, salida).startsWith("..") || path.relative(DIR_BACKUPS, salida) === "") {
  console.log("ABORTO: la salida tiene que quedar dentro de backups/ (ignorada por Git).");
  process.exit(1);
}
if (existsSync(salida) && readdirSync(salida).length) {
  console.log(`ABORTO: ${path.relative(RAIZ, salida)} ya existe y no está vacía.`);
  process.exit(1);
}
mkdirSync(salida, { recursive: true });
const de = (esq) => paquete.tablas.filter((t) => t.esquema === esq);
const m = paquete.manifiesto;
const titulo = (que) => `${que} · respaldo ${m.origen} del ${m.fecha}`;
writeFileSync(path.join(salida, "0-esquema.sql"), paquete.esquema_sql);
writeFileSync(path.join(salida, "1-auth.sql"), archivoSql(titulo("Cuentas (auth)"), sentenciasDatos(de("auth"))));
writeFileSync(
  path.join(salida, "2-public.sql"),
  archivoSql(titulo("Datos de public y secuencias"), [...sentenciasDatos(de("public")), ...sentenciasSecuencias(paquete.secuencias)]),
);
writeFileSync(
  path.join(salida, "3-storage-registros.sql"),
  archivoSql(titulo("Registros de Storage (sin archivos)"), sentenciasDatos(de("storage"), { sinChoque: ["storage.buckets", "storage.objects"] })),
);
writeFileSync(path.join(salida, "manifiesto.json"), JSON.stringify(m, null, 2) + "\n");
console.log(`Archivos .sql en ${path.relative(RAIZ, salida)}/ (EN CLARO: datos personales; bórralos al terminar).`);
for (const f of readdirSync(salida).sort()) console.log(`  ${f}: ${(readFileSync(path.join(salida, f)).length / 1024).toFixed(0)} KB`);
