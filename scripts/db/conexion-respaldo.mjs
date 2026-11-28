// Conexión EXCLUSIVA de scripts/respaldar-base.mjs. Es el único camino que lee
// filas de las tablas de datos de producción, y por eso vive aparte de
// conexion.mjs: los candados de conexion.mjs (solo catálogo en producción)
// siguen iguales para todos los demás scripts. No importes esto desde otro
// script.
//
// Candados (en dev y en producción, iguales):
//  1. Producción solo si quien llama pasa { produccion: true } (bandera
//     --produccion de respaldar-base, que corre Diego). Dev: la URL debe ser la
//     de dev y no la de producción.
//  2. Sesión con default_transaction_read_only = on, comprobado con SHOW.
//  3. La foto se abre con una sentencia FIJA: begin isolation level repeatable
//     read READ ONLY, más los ajustes de texto (set local) de respaldo-comun.
//     Dentro, transaction_read_only debe decir "on".
//  4. Cada consulta pasa por validarLecturaRespaldo: una sola sentencia
//     SELECT/WITH, sin palabras de escritura, de control de sesión ni funciones
//     de archivo/red; de auth y storage solo las tablas de la lista cerrada de
//     respaldo-comun (TABLAS_AUTH, TABLAS_STORAGE).
//  5. Al terminar, ROLLBACK (nunca commit).

import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { REF_DEV, REF_PROD, leerEnv } from "./conexion.mjs";
import { AJUSTES_SESION, TABLAS_AUTH, TABLAS_STORAGE } from "../respaldo-comun.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const { Client } = createRequire(path.join(RAIZ, "package.json"))("pg");

const PROHIBIDAS =
  /\b(insert|update|delete|merge|truncate|drop|alter|create|grant|revoke|copy|call|do|execute|vacuum|analyze|cluster|reindex|lock|listen|notify|set|reset|comment|security|refresh|import|prepare|deallocate|discard|savepoint|release|begin|start|commit|rollback|end|abort|declare|fetch|move|close|into|for\s+update|for\s+share)\b/i;
const FUNCIONES_PROHIBIDAS =
  /\b(set_config|pg_read_\w*|pg_ls_\w*|pg_stat_file|lo_\w+|dblink\w*|pg_terminate_backend|pg_cancel_backend|pg_reload_conf|pg_rotate_logfile|pg_sleep\w*|pg_advisory\w*|pg_try_advisory\w*|pg_notify|nextval|setval|txid_current|pg_current_xact_id|pg_export_snapshot|pg_switch_wal|pg_create_\w+|pg_drop_\w+|http\w*|net\.\w+)\b/i;

export function validarLecturaRespaldo(sql) {
  // Los nombres de tabla entre comillas se revisan primero contra la lista cerrada.
  for (const [, esq, tabla] of sql.matchAll(/"(auth|storage)"\s*\.\s*"([^"]+)"/gi)) {
    const lista = esq.toLowerCase() === "auth" ? TABLAS_AUTH : TABLAS_STORAGE;
    if (!lista.includes(tabla)) throw new Error(`RESPALDO: ${esq}.${tabla} no está en la lista de tablas que se respaldan`);
  }
  const limpio = sql
    .replace(/--.*$/gm, "")
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/'(?:[^']|'')*'/g, "''")
    .replace(/"(?:[^"]|"")*"/g, '""')
    .trim();
  if (!/^(select|with)\b/i.test(limpio)) throw new Error("RESPALDO: solo se permite SELECT/WITH");
  if (limpio.includes(";")) throw new Error("RESPALDO: una sola sentencia por consulta");
  if (PROHIBIDAS.test(limpio)) throw new Error("RESPALDO: palabra prohibida en una consulta de lectura");
  if (FUNCIONES_PROHIBIDAS.test(limpio)) throw new Error("RESPALDO: función prohibida en una consulta de lectura");
  // auth.* / storage.* sin comillas: solo se admite el catálogo (pg_catalog, information_schema).
  if (/\b(auth|storage)\s*\./i.test(limpio)) throw new Error("RESPALDO: auth/storage solo con nombre entre comillas y de la lista cerrada");
}

// Revisa (sin conectarse) que la URL del archivo corresponda al origen pedido.
export function urlRespaldo({ archivoEnv = ".env.dev", produccion = false } = {}) {
  const env = leerEnv(archivoEnv);
  const url = produccion ? env.DATABASE_URL_PROD : env.DATABASE_URL_DEV;
  if (produccion && (!url?.includes(REF_PROD) || url.includes(REF_DEV))) throw new Error(`ABORTO: DATABASE_URL_PROD de ${archivoEnv} no apunta a producción; no se usa`);
  if (!produccion && (!url?.includes(REF_DEV) || url.includes(REF_PROD))) throw new Error(`ABORTO: DATABASE_URL_DEV de ${archivoEnv} no es la de dev`);
  return url;
}

export async function conectarRespaldo({ archivoEnv = ".env.dev", produccion = false } = {}) {
  const url = urlRespaldo({ archivoEnv, produccion });
  const ref = produccion ? REF_PROD : REF_DEV;
  const cliente = new Client({ connectionString: url, ssl: { rejectUnauthorized: false }, application_name: "antroapp-respaldo-base" });
  await cliente.connect();
  let enFoto = false;
  try {
    await cliente.query("set session characteristics as transaction read only");
    await cliente.query("set default_transaction_read_only = on");
    const { rows } = await cliente.query("show default_transaction_read_only");
    if (rows[0].default_transaction_read_only !== "on") throw new Error("RESPALDO: no se pudo poner la sesión en solo lectura");
  } catch (e) {
    await cliente.end();
    throw e;
  }
  return {
    ref,
    origen: produccion ? "prod" : "dev",
    async iniciarFoto() {
      await cliente.query("begin transaction isolation level repeatable read read only");
      enFoto = true;
      for (const a of AJUSTES_SESION) await cliente.query(a);
      await cliente.query("set local statement_timeout = '10min'");
      const { rows } = await cliente.query("show transaction_read_only");
      if (rows[0].transaction_read_only !== "on") throw new Error("RESPALDO: la transacción no quedó en solo lectura");
    },
    async q(sql, params = []) {
      validarLecturaRespaldo(sql);
      return (await cliente.query(sql, params)).rows;
    },
    async fin() {
      try {
        if (enFoto) await cliente.query("rollback");
      } finally {
        await cliente.end();
      }
    },
  };
}
