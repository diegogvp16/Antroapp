// Piezas comunes del respaldo cifrado de la base (scripts/respaldar-base.mjs,
// scripts/respaldo-a-sql.mjs y scripts/dev/restaurar-respaldo-prueba.mjs).
//
// FORMATO DEL ARCHIVO .antroresp (todo binario):
//   cabecera, 64 bytes (va como AAD: si se toca un byte, falla la autenticación)
//     0   8  "ANTRRSP1"            identificador del formato
//     8   1  versión (1)
//     9   1  log2(N) de scrypt     (17 → N = 131072)
//    10   1  r de scrypt           (8)
//    11   1  p de scrypt           (1)
//    12  16  sal de scrypt         (aleatoria por archivo)
//    28  12  IV de AES-GCM         (aleatorio por archivo)
//    40  16  verificador de la frase = sha256("antroapp-verificador" ‖ llave)[0..16]
//    56   8  largo del cifrado (uint64 big endian)
//   cifrado: AES-256-GCM de gzip(JSON del paquete)
//   etiqueta: 16 bytes de autenticación GCM al final
//
// El verificador solo sirve para distinguir "frase incorrecta" de "archivo
// alterado"; no da más información que la etiqueta GCM y probar cada frase
// cuesta un scrypt completo (≈ 128 MB de memoria).
//
// PAQUETE (JSON): { manifiesto, esquema_sql, tablas: [{ esquema, tabla,
// columnas: [{ nombre, tipo, identidad }], filas: [[texto|null, …]] }],
// secuencias: [{ esquema, nombre, ultimo }] }.
// Cada valor va en la REPRESENTACIÓN DE TEXTO de Postgres (la misma de COPY):
// al restaurar entra por la función de entrada de su tipo, así que numeric,
// timestamptz, jsonb, arreglos, bytea, inet y enums vuelven exactos. La sesión
// del respaldo y la de la restauración fijan TimeZone=UTC, DateStyle=ISO,YMD,
// IntervalStyle=postgres y bytea_output=hex para que el texto sea el mismo.

import { createCipheriv, createDecipheriv, createHash, randomBytes, scryptSync, timingSafeEqual } from "node:crypto";
import { gunzipSync, gzipSync } from "node:zlib";

export const EXTENSION = ".antroresp";
const MAGIA = Buffer.from("ANTRRSP1", "ascii");
const VERSION = 1;
const LARGO_CABECERA = 64;
const LARGO_ETIQUETA = 16;
const SCRYPT = { logN: 17, r: 8, p: 1 };
export const LARGO_MINIMO_FRASE = 20;

// Ajustes de sesión que fijan la representación de texto (respaldo y restauración).
export const AJUSTES_SESION = Object.freeze([
  "set local timezone = 'UTC'",
  "set local datestyle = 'ISO, YMD'",
  "set local intervalstyle = 'postgres'",
  "set local bytea_output = 'hex'",
  "set local extra_float_digits = 1",
  "set local standard_conforming_strings = on",
  "set local search_path = ''",
]);

// Qué se respalda fuera de public (lista cerrada).
export const TABLAS_AUTH = Object.freeze(["users", "identities", "mfa_factors"]);
export const TABLAS_STORAGE = Object.freeze(["buckets", "objects"]);
export const EXCLUIDAS = Object.freeze({
  auth: "sesiones, refresh tokens, códigos de un solo uso, flow_state, auditoría y SSO/SAML/OAuth: son efímeros o no se usan; un proyecto nuevo firma con otras llaves y todos vuelven a entrar",
  storage: "los archivos (scripts/exportar-storage.mjs) y las tablas internas de Storage (migraciones, multipart, analytics, vectores)",
});

export class ErrorRespaldo extends Error {
  constructor(codigo, mensaje) {
    super(mensaje);
    this.codigo = codigo;
  }
}

export function leerFrase(variable = "RESPALDO_CLAVE") {
  const frase = process.env[variable];
  // Se quita del entorno para que ningún proceso hijo la herede.
  delete process.env[variable];
  if (!frase) throw new ErrorRespaldo("FRASE", `Falta la frase: define ${variable} (mínimo ${LARGO_MINIMO_FRASE} caracteres). Ver docs/recuperacion.md.`);
  const caracteres = [...frase];
  if (caracteres.length < LARGO_MINIMO_FRASE)
    throw new ErrorRespaldo("FRASE", `La frase de ${variable} es muy corta (${caracteres.length} caracteres; mínimo ${LARGO_MINIMO_FRASE}).`);
  if (new Set(caracteres).size < 6) throw new ErrorRespaldo("FRASE", `La frase de ${variable} repite casi siempre los mismos caracteres.`);
  return frase;
}

function derivar(frase, sal, { logN, r, p }) {
  const N = 2 ** logN;
  return scryptSync(Buffer.from(frase.normalize("NFC"), "utf8"), sal, 32, { N, r, p, maxmem: 256 * N * r + 1024 * 1024 });
}
const verificadorDe = (llave) => createHash("sha256").update("antroapp-verificador").update(llave).digest().subarray(0, 16);

export function cifrar(plano, frase) {
  const sal = randomBytes(16);
  const iv = randomBytes(12);
  const llave = derivar(frase, sal, SCRYPT);
  const cab = Buffer.alloc(LARGO_CABECERA);
  MAGIA.copy(cab, 0);
  cab.writeUInt8(VERSION, 8);
  cab.writeUInt8(SCRYPT.logN, 9);
  cab.writeUInt8(SCRYPT.r, 10);
  cab.writeUInt8(SCRYPT.p, 11);
  sal.copy(cab, 12);
  iv.copy(cab, 28);
  verificadorDe(llave).copy(cab, 40);
  cab.writeBigUInt64BE(BigInt(plano.length + 0), 56); // GCM no cambia el largo
  const c = createCipheriv("aes-256-gcm", llave, iv);
  c.setAAD(cab);
  const cuerpo = Buffer.concat([c.update(plano), c.final()]);
  return Buffer.concat([cab, cuerpo, c.getAuthTag()]);
}

export function descifrar(archivo, frase) {
  if (archivo.length < LARGO_CABECERA + LARGO_ETIQUETA)
    throw new ErrorRespaldo("TRUNCADO", `Archivo truncado: ${archivo.length} bytes, ni siquiera trae cabecera y etiqueta.`);
  const cab = archivo.subarray(0, LARGO_CABECERA);
  if (!cab.subarray(0, 8).equals(MAGIA)) throw new ErrorRespaldo("FORMATO", "No es un respaldo de AntroApp (.antroresp).");
  if (cab.readUInt8(8) !== VERSION) throw new ErrorRespaldo("FORMATO", `Versión de formato desconocida: ${cab.readUInt8(8)}.`);
  const params = { logN: cab.readUInt8(9), r: cab.readUInt8(10), p: cab.readUInt8(11) };
  if (params.logN < 14 || params.logN > 20 || params.r < 1 || params.r > 32 || params.p < 1 || params.p > 4)
    throw new ErrorRespaldo("FORMATO", "Parámetros de scrypt fuera de rango: cabecera dañada.");
  const esperado = Number(cab.readBigUInt64BE(56));
  const real = archivo.length - LARGO_CABECERA - LARGO_ETIQUETA;
  if (real !== esperado)
    throw new ErrorRespaldo("TRUNCADO", `Archivo ${real < esperado ? "truncado" : "con bytes de más"}: la cabecera dice ${esperado} bytes de contenido y hay ${real}.`);
  const llave = derivar(frase, cab.subarray(12, 28), params);
  if (!timingSafeEqual(verificadorDe(llave), cab.subarray(40, 56)))
    throw new ErrorRespaldo("FRASE", "La frase no corresponde a este respaldo (o su cabecera está dañada).");
  const d = createDecipheriv("aes-256-gcm", llave, cab.subarray(28, 40));
  d.setAAD(cab);
  d.setAuthTag(archivo.subarray(archivo.length - LARGO_ETIQUETA));
  try {
    return Buffer.concat([d.update(archivo.subarray(LARGO_CABECERA, archivo.length - LARGO_ETIQUETA)), d.final()]);
  } catch {
    throw new ErrorRespaldo("AUTENTICACION", "Falló la autenticación (AES-GCM): el archivo fue alterado o está dañado. No se usa nada de su contenido.");
  }
}

export const empaquetar = (paquete) => gzipSync(Buffer.from(JSON.stringify(paquete), "utf8"), { level: 9 });
export const desempaquetar = (plano) => JSON.parse(gunzipSync(plano).toString("utf8"));
export const sha256 = (buf) => createHash("sha256").update(buf).digest("hex");

// Huella de una tabla: nombres de columna + filas ordenadas (independiente del
// orden en que las devuelva Postgres y de la intercalación del servidor).
export function huellaTabla(columnas, filas) {
  const h = createHash("sha256");
  h.update(JSON.stringify(columnas.map((c) => c.nombre)));
  const lineas = filas.map((f) => JSON.stringify(f)).sort();
  for (const l of lineas) h.update("\n").update(l);
  return h.digest("hex");
}

// ---------- SQL ----------
export const ident = (s) => `"${String(s).replace(/"/g, '""')}"`;
export const calificado = (esquema, tabla) => `${ident(esquema)}.${ident(tabla)}`;
export function literal(v) {
  if (v === null) return "null";
  if (String(v).includes("\0")) throw new Error("valor con NUL: no es texto de Postgres");
  return `'${String(v).replace(/'/g, "''")}'`;
}

// Consulta que devuelve cada fila como arreglo JSON de textos (orden de columnas fijo).
export const consultaFilas = (esquema, tabla, columnas) =>
  `select to_json(array[${columnas.map((c) => `${ident(c.nombre)}::text`).join(", ")}]::text[])::text as f from ${calificado(esquema, tabla)}`;

// Columnas de una tabla (sin generadas, que se recalculan solas), con tipo calificado.
export const consultaColumnas = `select a.attname::text as nombre, pg_catalog.format_type(a.atttypid, a.atttypmod) as tipo,
    a.attidentity::text as identidad, a.attgenerated::text as generada
  from pg_catalog.pg_attribute a
  join pg_catalog.pg_class c on c.oid = a.attrelid
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = $1 and c.relname = $2 and a.attnum > 0 and not a.attisdropped
  order by a.attnum`;

// Sentencias de INSERT de un grupo de tablas. `destino(esquema, tabla)` da el
// nombre calificado donde se inserta (en un proyecto nuevo: el mismo).
// `sinChoque`: tablas ("esquema.tabla") cuyas filas ya existentes se dejan
// (on conflict do nothing), p. ej. storage.buckets, que también crea el esquema.
export function sentenciasDatos(tablas, { destino = calificado, porLote = 500, sinChoque = [] } = {}) {
  const out = [];
  for (const t of tablas) {
    if (!t.filas.length) continue;
    const cols = t.columnas.map((c) => ident(c.nombre)).join(", ");
    const choque = sinChoque.includes(`${t.esquema}.${t.tabla}`) ? "\non conflict do nothing" : "";
    for (let i = 0; i < t.filas.length; i += porLote) {
      const valores = t.filas.slice(i, i + porLote).map((f) => `(${f.map(literal).join(", ")})`);
      out.push(`insert into ${destino(t.esquema, t.tabla)} (${cols}) overriding system value values\n${valores.join(",\n")}${choque}`);
    }
  }
  return out;
}

export function sentenciasSecuencias(secuencias, { destino = calificado } = {}) {
  return secuencias.filter((s) => s.ultimo !== null).map((s) => `select pg_catalog.setval('${destino(s.esquema, s.nombre).replace(/'/g, "''")}', ${BigInt(s.ultimo)}, true)`);
}

// Archivo .sql autosuficiente (una transacción, sin triggers ni revisión de
// llaves foráneas mientras carga: los datos quedan exactamente como en el respaldo).
export function archivoSql(titulo, sentencias) {
  return [
    `-- ${titulo}`,
    "-- Generado por scripts/respaldo-a-sql.mjs desde un respaldo cifrado. CONTIENE DATOS PERSONALES:",
    "-- nunca a Git, a Drive ni a WhatsApp; bórralo al terminar de restaurar.",
    "begin;",
    "set local session_replication_role = replica;",
    ...AJUSTES_SESION.map((a) => a + ";"),
    ...sentencias.map((s) => s + ";"),
    "commit;",
    "",
  ].join("\n");
}

// Recalcula y compara las huellas del paquete con su manifiesto.
export function verificarPaquete(paquete) {
  const m = paquete.manifiesto;
  const problemas = [];
  if (m?.formato !== "antroapp-respaldo-base") problemas.push("manifiesto sin formato reconocido");
  const porNombre = new Map(paquete.tablas.map((t) => [`${t.esquema}.${t.tabla}`, t]));
  for (const e of m.tablas) {
    const t = porNombre.get(`${e.esquema}.${e.tabla}`);
    if (!t) {
      problemas.push(`${e.esquema}.${e.tabla}: falta en el paquete`);
      continue;
    }
    if (t.filas.length !== e.filas) problemas.push(`${e.esquema}.${e.tabla}: ${t.filas.length} filas, el manifiesto dice ${e.filas}`);
    if (huellaTabla(t.columnas, t.filas) !== e.sha256) problemas.push(`${e.esquema}.${e.tabla}: la huella no coincide`);
  }
  if (porNombre.size !== m.tablas.length) problemas.push("el paquete trae tablas que no están en el manifiesto");
  if (sha256(Buffer.from(paquete.esquema_sql, "utf8")) !== m.esquema.sha256) problemas.push("esquema.sql: la huella no coincide");
  return problemas;
}
