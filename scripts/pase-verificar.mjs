// Verificador de pases, SOLO LECTURA. Dice, contra el catálogo de
// producción, qué pasos de los pases 2, 3 y 4 están aplicados, cuáles faltan
// y cuáles están a medias, por bloque consolidado y por paso. Sirve antes y
// después de cada pegada.
//
//   node scripts/pase-verificar.mjs                 # los tres pases, producción
//   node scripts/pase-verificar.mjs --pase=2        # solo el pase 2
//   node scripts/pase-verificar.mjs --detalle       # lista los objetos de cada paso a medias
//   node scripts/pase-verificar.mjs --origen=dev    # contra antroapp-dev (también solo lee)
//
// Cómo decide: compara la huella de cada objeto del catálogo (tablas,
// columnas, restricciones, índices, triggers, políticas, funciones con md5 de
// su definición, permisos de anon y authenticated, buckets…) con las huellas
// esperadas de cada paso (scripts/pases/huellas-esperadas.json, generadas en
// dev con los privilegios por defecto de producción). Un paso está:
//   - APLICADO si todo lo que cambia quedó como lo deja el paso (o como lo
//     deja un paso posterior que lo vuelve a cambiar y está aplicado);
//   - FALTA si todo sigue como estaba antes del paso;
//   - A MEDIAS si hay de las dos cosas, o algo con una huella que no es ni la
//     de antes ni la de después (alguien lo cambió a mano, o se pegó otra versión).
// Además avisa si cambió algo de la base (lo de producción de hoy que ningún
// paso toca) y si hay objetos que ningún paso explica.
// Producción se lee con scripts/db/conexion.mjs (sesión de solo lectura y
// candado de catálogo): nunca lee filas de usuarios.
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarProdLectura, conectarDevEscritura } from "./db/conexion.mjs";
import { PASES, archivoBloque } from "./pases/definicion.mjs";
import { huellasCatalogo } from "./pases/huellas.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
export const ESPERADO = path.join(RAIZ, "scripts/pases/huellas-esperadas.json");

// Evalúa un estado del catálogo (S: {clave: huella}) contra una variante de
// huellas esperadas. Devuelve el estado de cada paso y lo que sobra.
//
// Cada objeto tiene una historia: su huella en la base y la que deja cada
// paso que lo toca. Para el paso i, la huella actual de un objeto que toca:
//   - es de «después» si es la que deja el paso i o uno posterior que lo
//     vuelve a tocar (y ninguna de antes);
//   - es de «antes» si es la de la base o la de un paso anterior (y ninguna
//     de después) — así, si un paso anterior tampoco está, sigue siendo «falta»;
//   - es ambigua si está en las dos listas (un paso que deja lo que había): no cuenta;
//   - es «distinta» si no es ninguna (alguien la cambió a mano u otra versión).
// ignorar: prefijos de clave que no se evalúan (p. ej. en dev, los permisos
// de secuencias, que salen de los privilegios por defecto de cada proyecto).
export function evaluarVariante(S, base, pasos, { ignorar = [] } = {}) {
  const cuenta = (k) => !ignorar.some((p) => k.startsWith(p));
  const historia = new Map(); // clave → [{i, post}]
  pasos.forEach((p, i) => { for (const [k, [, post]] of Object.entries(p.cambios)) { if (!historia.has(k)) historia.set(k, []); historia.get(k).push({ i, post }); } });
  const estados = pasos.map((p, i) => {
    const conteo = { post: 0, pre: 0, distinto: 0, ambiguo: 0 };
    const objetos = [];
    for (const [k, [pre, post]] of Object.entries(p.cambios)) {
      if (!cuenta(k)) continue;
      const actual = S[k] ?? null;
      const h = historia.get(k);
      const despues = new Set(h.filter((x) => x.i >= i).map((x) => x.post));
      const antes = new Set([base[k] ?? null, ...h.filter((x) => x.i < i).map((x) => x.post)]);
      const enD = despues.has(actual), enA = antes.has(actual);
      const como = enD && enA ? "ambiguo" : enD ? "post" : enA ? "pre" : "distinto";
      conteo[como]++;
      if (como === "pre" || como === "distinto") objetos.push({ clave: k, como, actual, esperado: post, antes: pre });
    }
    const total = conteo.post + conteo.pre + conteo.distinto;
    let estado;
    if (!total) estado = "sin_medida";
    else if (conteo.post === total) estado = "aplicado";
    else if (conteo.pre === total) estado = "falta";
    else estado = "a_medias";
    return { pase: p.pase, clave: p.clave, archivo: p.archivo, estado, conteo, total, objetos: estado === "falta" ? [] : objetos };
  });
  // Objetos de la base que ningún paso toca y cambiaron; y objetos nuevos que nadie explica.
  const tocados = new Set(pasos.flatMap((p) => Object.keys(p.cambios)));
  const baseCambiada = Object.keys(base).filter((k) => cuenta(k) && !tocados.has(k) && S[k] !== base[k]);
  const ajenos = Object.keys(S).filter((k) => cuenta(k) && !(k in base) && !tocados.has(k));
  // «Huecos»: un paso que falta con otro posterior aplicado (normal solo si el
  // que falta es opcional y la variante es la otra).
  const huecos = estados.filter((e, i) => e.estado === "falta" && estados.slice(i + 1).some((x) => x.estado === "aplicado")).length;
  const puntaje = estados.filter((e) => e.estado === "a_medias").length * 1000 + huecos * 100
    + estados.reduce((s, e) => s + e.conteo.distinto, 0) + ajenos.length;
  return { estados, baseCambiada, ajenos, huecos, puntaje };
}

// Elige la variante (con o sin fase 2) que mejor explica el catálogo.
export function evaluar(S, esperado, opciones = {}) {
  const r = Object.entries(esperado.variantes).map(([nombre, pasos]) => ({ variante: nombre, ...evaluarVariante(S, esperado.base, pasos, opciones) }));
  r.sort((a, b) => a.puntaje - b.puntaje || (a.variante === "con_fase2" ? -1 : 1));
  return r[0];
}

// Estado de cada bloque consolidado a partir de sus pasos.
export function estadoBloques(resultado, pase) {
  return PASES[pase].bloques.map((b) => {
    const es = b.pasos.map((c) => resultado.estados.find((e) => e.pase === pase && e.clave === c)).filter(Boolean);
    const medibles = es.filter((e) => e.estado !== "sin_medida");
    let estado;
    if (!es.length) estado = "no_va"; // pasos opcionales fuera de la variante elegida
    else if (!medibles.length) estado = "sin_medida"; // nada que medir: no se da por aplicado
    else if (medibles.every((e) => e.estado === "aplicado")) estado = "aplicado";
    else if (medibles.every((e) => e.estado === "falta")) estado = "falta";
    else estado = "a_medias";
    return { ...b, estado, pasosEstado: es };
  });
}

const ETIQUETA = { aplicado: "APLICADO", falta: "FALTA", a_medias: "A MEDIAS", sin_medida: "SIN MEDIDA", no_va: "NO VA" };
const SIMBOLO = { aplicado: "✔", falta: "·", a_medias: "✘", sin_medida: "?", no_va: "-" };

async function main() {
  const args = process.argv.slice(2);
  const origen = args.find((a) => a.startsWith("--origen="))?.slice(9) ?? "prod";
  const pases = (args.find((a) => a.startsWith("--pase="))?.slice(7) ?? "2,3,4").split(",").map(Number);
  const detalle = args.includes("--detalle");
  const esperado = JSON.parse(readFileSync(ESPERADO, "utf8"));
  const db = origen === "dev" ? await conectarDevEscritura() : await conectarProdLectura();
  let S;
  try {
    // En dev también solo lee: una transacción de solo lectura que se deshace.
    if (origen === "dev") await db.q("begin read only");
    S = await huellasCatalogo((s) => db.q(s));
  } finally {
    if (origen === "dev") await db.q("rollback").catch(() => {});
    await db.fin();
  }
  // En dev, los permisos de las secuencias salen de los privilegios por
  // defecto del proyecto (distintos de producción): no cuentan.
  const r = evaluar(S, esperado, { ignorar: origen === "dev" ? ["permiso_secuencia:"] : [] });
  console.log(`Origen: ${origen === "dev" ? "antroapp-dev" : "PRODUCCIÓN (solo lectura)"} · ${Object.keys(S).length} objetos · huellas esperadas del ${esperado.generado.slice(0, 10)} · variante ${r.variante === "con_fase2" ? "con fase 2" : "sin fase 2"}`);
  let siguiente = null;
  let hayMedias = false;
  for (const n of pases) {
    console.log(`\n${PASES[n].nombre}`);
    for (const b of estadoBloques(r, n)) {
      if (b.estado === "a_medias") hayMedias = true;
      const pasosTxt = b.pasosEstado.map((e) => `${SIMBOLO[e.estado]}${e.clave}`).join(" ");
      console.log(`  ${b.id.padEnd(3)} ${b.nombre.padEnd(36)} ${ETIQUETA[b.estado].padEnd(9)} ${pasosTxt}${b.opcional ? `  (opcional: ${b.opcional})` : ""}`);
      if (!siguiente && b.estado === "falta") siguiente = { pase: n, b };
      for (const e of b.pasosEstado.filter((x) => x.estado === "a_medias")) {
        console.log(`       ${e.clave} ${e.archivo}: ${e.conteo.post} como el paso, ${e.conteo.pre} como antes, ${e.conteo.distinto} distintos (de ${e.total})`);
        for (const o of e.objetos.slice(0, detalle ? 50 : 5))
          console.log(`         ${o.como === "pre" ? "sin aplicar" : o.actual === null ? "no existe " : "distinto  "} ${o.clave}`);
      }
    }
  }
  console.log("");
  if (r.baseCambiada.length) {
    console.log(`AVISO: ${r.baseCambiada.length} objeto(s) de la base cambiaron y ningún paso los toca (¿SQL a mano?):`);
    for (const k of r.baseCambiada.slice(0, detalle ? 100 : 10)) console.log(`   ${k}`);
  }
  if (r.ajenos.length) {
    console.log(`AVISO: ${r.ajenos.length} objeto(s) que ningún paso explica:`);
    for (const k of r.ajenos.slice(0, detalle ? 100 : 10)) console.log(`   ${k}`);
  }
  if (hayMedias) console.log("Hay bloques A MEDIAS: no seguir. Ver el rollback con node scripts/pase-reversa.mjs.");
  else if (siguiente) {
    const fase2Nota = siguiente.b.opcional ? " (opcional: si el pase no lleva la fase 2, se salta)" : "";
    console.log(`Siguiente pegada: ${archivoBloque(siguiente.pase, siguiente.b)}${fase2Nota}${siguiente.b.despuesDelMerge ? " — DESPUÉS del merge del código" : ""}`);
  } else console.log("Todos los pases pedidos están aplicados.");
  process.exitCode = hayMedias || r.baseCambiada.length ? 1 : 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main();
