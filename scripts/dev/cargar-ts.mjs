// Deja que Node (con su "type stripping") cargue módulos de lib/domain que se
// importan entre sí SIN extensión (`import … from "./lector-csv"`), como los
// escribe Next. Node, a diferencia de Next, exige la extensión: este gancho
// prueba con ".ts" cuando la importación relativa sale de un archivo .ts.
// También resuelve el alias "@/" de tsconfig (la raíz del repo) desde un .ts.
//
// Uso (las importaciones ESTÁTICAS se resuelven antes de que corra el
// gancho, así que los módulos se cargan con import() después):
//
//   import { importarTs } from "./cargar-ts.mjs";
//   const { leerMesasCsv } = await importarTs("../../lib/domain/importar-mesas.ts", import.meta.url);

import { registerHooks } from "node:module";
import { pathToFileURL } from "node:url";
import path from "node:path";
import { fileURLToPath } from "node:url";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
let registrado = false;
function registrar() {
  if (registrado) return;
  registrado = true;
  registerHooks({
    resolve(especificador, contexto, siguiente) {
      const desdeTs = contexto.parentURL?.endsWith(".ts") ?? false;
      if (desdeTs && especificador.startsWith("@/")) {
        const base = pathToFileURL(path.join(RAIZ, especificador.slice(2))).href;
        return siguiente(/\.[cm]?[jt]sx?$/.test(base) ? base : base + ".ts", contexto);
      }
      try {
        return siguiente(especificador, contexto);
      } catch (e) {
        if (desdeTs && /^\.\.?\//.test(especificador) && !/\.[cm]?[jt]s$/.test(especificador)) {
          return siguiente(especificador + ".ts", contexto);
        }
        throw e;
      }
    },
  });
}

export async function importarTs(ruta, base) {
  registrar();
  return import(new URL(ruta, base).href);
}
