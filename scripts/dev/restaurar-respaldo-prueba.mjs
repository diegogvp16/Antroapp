// Prueba de punta a punta de un respaldo de scripts/respaldar-base.mjs, en dev
// y SIN tocar las tablas reales:
//
//   RESPALDO_CLAVE=<frase> node scripts/dev/restaurar-respaldo-prueba.mjs backups/base-<…>-dev.antroresp [--sin-fallas]
//
//  1. Descifra, descomprime y recalcula la huella de cada tabla contra el manifiesto.
//  2. En UNA transacción de dev que termina en ROLLBACK (nada queda escrito):
//     crea un esquema temporal tmp_restauracion_<hora>, una tabla por cada tabla
//     del respaldo (mismas columnas y tipos) y una secuencia por secuencia;
//     ejecuta ahí el MISMO texto SQL que escribe scripts/respaldo-a-sql.mjs
//     (con los nombres cambiados al esquema temporal), lee de vuelta y compara
//     filas y huellas tabla por tabla, y el valor de cada secuencia.
//  3. Compara (solo informativo) contra dev en este momento: dev se mueve.
//  4. Comprueba que el esquema temporal ya no existe.
//  5. Salvo --sin-fallas, prueba que el descifrado FALLA como debe: frase
//     incorrecta, un byte cambiado (cuerpo, etiqueta, IV, sal), truncado,
//     truncado con el largo de la cabecera corregido, bytes de más y un
//     archivo que no es respaldo.
// Solo acepta respaldos de dev (no se meten datos de producción en dev); un
// respaldo de producción se verifica sin base con scripts/respaldo-a-sql.mjs.
// No imprime datos: solo conteos, huellas abreviadas y tiempos.

import { readFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarDevEscritura } from "../db/conexion.mjs";
import {
  AJUSTES_SESION,
  ErrorRespaldo,
  archivoSql,
  consultaFilas,
  descifrar,
  desempaquetar,
  huellaTabla,
  ident,
  leerFrase,
  sentenciasDatos,
  sentenciasSecuencias,
  verificarPaquete,
} from "../respaldo-comun.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const archivo = process.argv.slice(2).find((a) => !a.startsWith("--"));
const conFallas = !process.argv.includes("--sin-fallas");
if (!archivo) {
  console.log("Uso: RESPALDO_CLAVE=<frase> node scripts/dev/restaurar-respaldo-prueba.mjs <archivo.antroresp> [--sin-fallas]");
  process.exit(1);
}
const ms = (t) => `${Math.round(performance.now() - t)} ms`;
let fallas = 0;
const revisar = (ok, texto) => {
  if (!ok) fallas++;
  console.log(`  ${ok ? "OK   " : "FALLA"} ${texto}`);
};

let frase;
try {
  frase = leerFrase();
} catch (e) {
  console.log(e.message);
  process.exit(1);
}
const bruto = readFileSync(path.resolve(RAIZ, archivo));

// ---------- 1. Descifrar y verificar ----------
console.log(`1. Descifrar y verificar (${(bruto.length / 1024).toFixed(0)} KB cifrados)`);
let t = performance.now();
const plano = descifrar(bruto, frase);
const paquete = desempaquetar(plano);
const m = paquete.manifiesto;
const problemas = verificarPaquete(paquete);
revisar(!problemas.length, `huellas del paquete contra el manifiesto: ${m.tablas.length - problemas.length}/${m.tablas.length} (${ms(t)})${problemas.length ? ": " + problemas.slice(0, 3).join("; ") : ""}`);
if (m.origen !== "dev") {
  console.log(`ABORTO: el respaldo es de ${m.origen}; aquí solo se restauran respaldos de dev. Verifícalo con scripts/respaldo-a-sql.mjs.`);
  process.exit(1);
}

// ---------- 2. Restaurar en un esquema temporal (transacción con rollback) ----------
const tmp = `tmp_restauracion_${new Date().toISOString().replace(/\D/g, "").slice(0, 14)}`;
const destino = (esquema, tabla) => `${ident(tmp)}.${ident(`${esquema}__${tabla}`)}`;
const destinoSeq = (esquema, nombre) => `${ident(tmp)}.${ident(`seq__${nombre}`)}`;
const sinTransaccion = (texto) =>
  texto
    .split("\n")
    .filter((l) => l !== "begin;" && l !== "commit;")
    .join("\n");
const db = await conectarDevEscritura();
let enTransaccion = false;
try {
  console.log(`2. Restaurar en el esquema temporal ${tmp} (transacción que termina en ROLLBACK)`);
  t = performance.now();
  await db.q("begin");
  enTransaccion = true;
  await db.q(`create schema ${ident(tmp)}`);
  // Si la tabla de dev tiene hoy exactamente las mismas columnas (nombre y
  // tipo) que el respaldo, la temporal se crea con LIKE … INCLUDING ALL: así
  // la carga pasa por los mismos NOT NULL, CHECK, únicos, llaves primarias e
  // identidades (no triggers ni llaves foráneas). Si no, solo con las columnas.
  await db.q("set local search_path = ''");
  const actuales = new Map();
  for (const r of await db.q(
    `select n.nspname::text || '.' || c.relname::text as t, string_agg(a.attname::text || ' ' || pg_catalog.format_type(a.atttypid, a.atttypmod), ', ' order by a.attnum) as cols
     from pg_catalog.pg_attribute a join pg_catalog.pg_class c on c.oid = a.attrelid join pg_catalog.pg_namespace n on n.oid = c.relnamespace
     where n.nspname in ('public', 'auth', 'storage') and c.relkind in ('r', 'p') and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''
     group by 1`,
  ))
    actuales.set(r.t, r.cols);
  let conRestricciones = 0;
  for (const tb of paquete.tablas) {
    const mismas = actuales.get(`${tb.esquema}.${tb.tabla}`) === tb.columnas.map((c) => `${c.nombre} ${c.tipo}`).join(", ");
    if (mismas) {
      await db.q(`create table ${destino(tb.esquema, tb.tabla)} (like ${ident(tb.esquema)}.${ident(tb.tabla)} including all)`);
      conRestricciones++;
    } else await db.q(`create table ${destino(tb.esquema, tb.tabla)} (${tb.columnas.map((c) => `${ident(c.nombre)} ${c.tipo}`).join(", ")})`);
  }
  for (const s of paquete.secuencias) await db.q(`create sequence ${destinoSeq(s.esquema, s.nombre)}`);
  const tCrear = `${ms(t)}; ${conRestricciones} con las restricciones de dev, ${paquete.tablas.length - conRestricciones} solo con columnas`;
  t = performance.now();
  const grupos = [
    ["auth", sentenciasDatos(paquete.tablas.filter((x) => x.esquema === "auth"), { destino })],
    [
      "public",
      [
        ...sentenciasDatos(paquete.tablas.filter((x) => x.esquema === "public"), { destino }),
        ...sentenciasSecuencias(paquete.secuencias, { destino: destinoSeq }),
      ],
    ],
    ["storage", sentenciasDatos(paquete.tablas.filter((x) => x.esquema === "storage"), { destino, sinChoque: ["storage.buckets", "storage.objects"] })],
  ];
  let bytesSql = 0;
  for (const [nombre, sentencias] of grupos) {
    const texto = archivoSql(`prueba ${nombre}`, sentencias);
    bytesSql += Buffer.byteLength(texto);
    await db.q(sinTransaccion(texto));
  }
  revisar(true, `${paquete.tablas.length} tablas y ${paquete.secuencias.length} secuencias creadas (${tCrear}); SQL de restauración ejecutado: ${(bytesSql / 1024).toFixed(0)} KB en ${ms(t)}`);

  t = performance.now();
  for (const a of AJUSTES_SESION) await db.q(a);
  let iguales = 0;
  const distintas = [];
  for (const tb of paquete.tablas) {
    const filas = (await db.q(consultaFilas(tmp, `${tb.esquema}__${tb.tabla}`, tb.columnas))).map((r) => JSON.parse(r.f));
    const e = m.tablas.find((x) => x.esquema === tb.esquema && x.tabla === tb.tabla);
    if (filas.length === e.filas && huellaTabla(tb.columnas, filas) === e.sha256) iguales++;
    else distintas.push(`${tb.esquema}.${tb.tabla} (${filas.length}/${e.filas})`);
  }
  const filasRest = m.tablas.reduce((a, x) => a + x.filas, 0);
  revisar(!distintas.length, `restaurado = original: ${iguales}/${paquete.tablas.length} tablas, ${filasRest} filas, misma huella (${ms(t)})${distintas.length ? ": " + distintas.slice(0, 5).join(", ") : ""}`);
  let seqOk = 0;
  const conValor = paquete.secuencias.filter((s) => s.ultimo !== null);
  for (const s of conValor) {
    const [r] = await db.q(`select last_value::text v from ${destinoSeq(s.esquema, s.nombre)}`);
    if (r.v === s.ultimo) seqOk++;
  }
  revisar(seqOk === conValor.length, `secuencias con valor: ${seqOk}/${conValor.length} iguales (${paquete.secuencias.length - conValor.length} sin usar)`);
  const [{ session_replication_role: rr }] = await db.q("show session_replication_role");
  revisar(rr === "replica", `session_replication_role = replica se pudo poner como usuario postgres (lo exige la restauración real)`);

  // Control negativo: la comparación tiene que notar un solo valor cambiado.
  const conFilas = paquete.tablas.find((x) => x.filas.length && x.columnas.some((c) => c.tipo === "text" || c.tipo.startsWith("character varying")));
  if (conFilas) {
    const col = conFilas.columnas.find((c) => c.tipo === "text" || c.tipo.startsWith("character varying"));
    await db.q(`update ${destino(conFilas.esquema, conFilas.tabla)} set ${ident(col.nombre)} = coalesce(${ident(col.nombre)}, '') || 'x' where ctid = (select min(ctid) from ${destino(conFilas.esquema, conFilas.tabla)})`);
    const filas = (await db.q(consultaFilas(tmp, `${conFilas.esquema}__${conFilas.tabla}`, conFilas.columnas))).map((r) => JSON.parse(r.f));
    const e = m.tablas.find((x) => x.esquema === conFilas.esquema && x.tabla === conFilas.tabla);
    revisar(huellaTabla(conFilas.columnas, filas) !== e.sha256, `control negativo: un valor cambiado en ${conFilas.esquema}.${conFilas.tabla} cambia la huella`);
  }

  // Casos difíciles: ida y vuelta por el mismo camino (texto → SQL → tabla) y
  // comparación por IGUALDAD NATIVA de cada columna, no solo por texto.
  t = performance.now();
  const difTipos = [
    ["k", "integer"], ["t", "text"], ["v", "character varying(5)"], ["n", "numeric"], ["n2", "numeric(12,3)"],
    ["ts", "timestamp with time zone"], ["tl", "timestamp without time zone"], ["d", "date"], ["h", "time without time zone"],
    ["iv", "interval"], ["jb", "jsonb"], ["j", "json"], ["ta", "text[]"], ["ia", "integer[]"], ["ua", "uuid[]"], ["da", "date[]"],
    ["b", "bytea"], ["ip", "inet"], ["bo", "boolean"], ["bi", "bigint"], ["f", "double precision"], ["en", "auth.aal_level"], ["u", "uuid"],
  ];
  await db.q(`create table ${ident(tmp)}.dif_origen (${difTipos.map(([c, ty]) => `${ident(c)} ${ty}`).join(", ")})`);
  await db.q(`create table ${ident(tmp)}.dif_copia (${difTipos.map(([c, ty]) => `${ident(c)} ${ty}`).join(", ")})`);
  await db.q(`insert into ${ident(tmp)}.dif_origen values
    (1, E'comilla '' barra \\\\ salto\\nTAB\\t emoji 🍸 ñ', 'abc', 12345678901234567890.123456789012345, 1234567.891,
     '2026-11-28 23:59:59.123456-06', '2028-02-29 00:00:00.000001', '2026-11-28', '07:59:59.999999',
     '1 year 2 mons 3 days 04:05:06.789', '{"a": [1, 2.50, null], "ñ": "\\u00e9 🍸", "z": {"q": "\\"x\\""}}', '{ "espacios" :  1 }',
     array['con "comillas"', 'con,coma', null, '{llaves}', 'NULL', '', E'barra\\\\'], array[1, null, -3], array[gen_random_uuid(), null], array['2026-01-01'::date, null],
     '\\x00ff10'::bytea, '2001:db8::1/64', true, 9223372036854775807, 0.1, 'aal2', gen_random_uuid()),
    (2, null, null, null, null, null, null, null, null, null, null, null, array[]::text[], null, null, null, '\\x'::bytea, null, false, -9223372036854775808, -1.5e-300, null, null),
    (3, '', '', -0.0, 0, 'infinity', '-infinity', 'infinity', '00:00', '-1 day', '[]', 'null', array[null]::text[], array[]::int[], null, null, null, '10.0.0.1', null, 0, 'NaN', 'aal1', null)`);
  const difCols = difTipos.map(([nombre, tipo]) => ({ nombre, tipo }));
  const difFilas = (await db.q(consultaFilas(tmp, "dif_origen", difCols))).map((r) => JSON.parse(r.f));
  const difSql = archivoSql("casos difíciles", sentenciasDatos([{ esquema: tmp, tabla: "dif_copia", columnas: difCols, filas: difFilas }]));
  await db.q(sinTransaccion(difSql));
  const comparar = difTipos
    .map(([c, ty]) => (ty === "json" ? `o.${ident(c)}::text is distinct from c.${ident(c)}::text` : `o.${ident(c)} is distinct from c.${ident(c)}`))
    .join(" or ");
  const [{ distintas: difDistintas, total }] = await db.q(
    `select count(*) filter (where c.k is null or ${comparar})::int as distintas, count(*)::int as total
     from ${ident(tmp)}.dif_origen o left join ${ident(tmp)}.dif_copia c on c.k = o.k`,
  );
  const difCopia = (await db.q(consultaFilas(tmp, "dif_copia", difCols))).map((r) => JSON.parse(r.f));
  revisar(
    difDistintas === 0 && total === 3 && huellaTabla(difCols, difCopia) === huellaTabla(difCols, difFilas),
    `casos difíciles (${difTipos.length} tipos, 3 filas: comillas, barras, emoji, numeric de 35 dígitos, microsegundos, infinity, NaN, -0, arreglos con NULL y comillas, bytea con 00, IPv6, enum): ${total - difDistintas}/${total} filas iguales por igualdad nativa y misma huella (${ms(t)})`,
  );
  await db.q("rollback");
  enTransaccion = false;

  // ---------- 3. Contra dev ahora (informativo) ----------
  console.log("3. Comparación con dev en este momento (informativa: otros trabajos lo modifican)");
  t = performance.now();
  await db.q("begin transaction isolation level repeatable read read only");
  enTransaccion = true;
  for (const a of AJUSTES_SESION) await db.q(a);
  let igualAhora = 0;
  const cambiadas = [];
  for (const tb of paquete.tablas) {
    await db.q("savepoint s");
    try {
      const filas = (await db.q(consultaFilas(tb.esquema, tb.tabla, tb.columnas))).map((r) => JSON.parse(r.f));
      if (huellaTabla(tb.columnas, filas) === m.tablas.find((x) => x.esquema === tb.esquema && x.tabla === tb.tabla).sha256) igualAhora++;
      else cambiadas.push(`${tb.esquema}.${tb.tabla}`);
      await db.q("release savepoint s");
    } catch {
      await db.q("rollback to savepoint s");
      cambiadas.push(`${tb.esquema}.${tb.tabla} (estructura distinta)`);
    }
  }
  await db.q("rollback");
  enTransaccion = false;
  console.log(`  INFO  iguales a dev ahora: ${igualAhora}/${paquete.tablas.length}; cambiaron desde el respaldo: ${cambiadas.length ? cambiadas.join(", ") : "ninguna"} (${ms(t)})`);

  // ---------- 4. Limpieza ----------
  const [{ n }] = await db.q("select count(*)::int n from pg_namespace where nspname = $1", [tmp]);
  const [{ sobrantes }] = await db.q("select count(*)::int sobrantes from pg_namespace where nspname like 'tmp\\_restauracion\\_%'");
  revisar(n === 0 && sobrantes === 0, `el esquema temporal no quedó en dev (esquemas tmp_restauracion_* en dev: ${sobrantes})`);
} finally {
  if (enTransaccion) await db.q("rollback").catch(() => {});
  await db.fin();
}

// ---------- 5. Fallas esperadas ----------
if (conFallas) {
  console.log("5. Descifrado que debe fallar");
  const esperar = (nombre, buf, f, codigo) => {
    const t1 = performance.now();
    try {
      descifrar(buf, f);
      revisar(false, `${nombre}: ¡se descifró!`);
    } catch (e) {
      const ok = e instanceof ErrorRespaldo && e.codigo === codigo;
      revisar(ok, `${nombre} → ${e.codigo ?? "?"}: «${e.message}» (${ms(t1)})`);
    }
  };
  const cambiar = (pos) => {
    const b = Buffer.from(bruto);
    b[pos] ^= 0x01;
    return b;
  };
  esperar("frase incorrecta", bruto, randomBytes(24).toString("base64url"), "FRASE");
  esperar("un byte cambiado a mitad del cifrado", cambiar(64 + Math.floor((bruto.length - 80) / 2)), frase, "AUTENTICACION");
  esperar("un byte cambiado en el primer byte cifrado", cambiar(64), frase, "AUTENTICACION");
  esperar("un byte cambiado en la etiqueta GCM", cambiar(bruto.length - 1), frase, "AUTENTICACION");
  esperar("un byte cambiado en el IV (cabecera)", cambiar(30), frase, "AUTENTICACION");
  esperar("un byte cambiado en la sal (cabecera)", cambiar(14), frase, "FRASE");
  esperar("truncado (faltan 100 bytes)", bruto.subarray(0, bruto.length - 100), frase, "TRUNCADO");
  esperar("truncado a 40 bytes", bruto.subarray(0, 40), frase, "TRUNCADO");
  const corto = Buffer.from(bruto.subarray(0, bruto.length - 100));
  corto.writeBigUInt64BE(BigInt(corto.length - 80), 56);
  esperar("truncado y con el largo de la cabecera corregido", corto, frase, "AUTENTICACION");
  esperar("un byte de más al final", Buffer.concat([bruto, Buffer.from([0])]), frase, "TRUNCADO");
  esperar("archivo que no es respaldo", randomBytes(4096), frase, "FORMATO");
}

console.log(fallas ? `\nFALLA: ${fallas} revisión(es) no pasaron.` : "\nOK: respaldo verificado, restaurado en temporal idéntico al original, y las alteraciones se rechazan.");
process.exit(fallas ? 1 : 0);
