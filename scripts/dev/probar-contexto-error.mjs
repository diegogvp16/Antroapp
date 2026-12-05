// Prueba del contexto de errores (lib/domain/contexto-error.ts), sin base.
//   node scripts/dev/probar-contexto-error.mjs
import { contextoDelNavegador, contextoDelServidor, describirContexto } from "../../lib/domain/contexto-error.ts";

let ok = 0, total = 0;
const igual = (nombre, a, b) => {
  total++;
  const bien = JSON.stringify(a) === JSON.stringify(b);
  if (bien) ok++;
  console.log(`${bien ? "OK   " : "FALLA"}  ${nombre}${bien ? "" : `  — obtuvo ${JSON.stringify(a)}, esperado ${JSON.stringify(b)}`}`);
};

igual("navegador: campos válidos", contextoDelNavegador({ en_linea: false, instalada: true, ancho: 390 }), { en_linea: false, instalada: true, ancho: 390 });
igual("navegador: tira lo que no está en la lista", contextoDelNavegador({ ancho: 360, correo: "a@b.mx", telefono: "3312345678", rol: "admin" }), { ancho: 360 });
igual("navegador: tipos equivocados", contextoDelNavegador({ en_linea: "no", instalada: 1, ancho: "390" }), {});
igual("navegador: ancho fuera de rango o con decimales", [contextoDelNavegador({ ancho: 50 }), contextoDelNavegador({ ancho: 9999 }), contextoDelNavegador({ ancho: 390.5 })], [{}, {}, {}]);
igual("navegador: no objeto", [contextoDelNavegador(null), contextoDelNavegador("x"), contextoDelNavegador([1])], [{}, {}, {}]);
igual("servidor: todo válido", contextoDelServidor({ commit: "B392DF6AA1", entorno: "production", rol: "rp", clubId: "D2F531DF-8116-442E-B967-4A1004FCD02E", peticion: "iad1::abc12-1700000000000-0123456789ab" }),
  { version: "b392df6", entorno: "production", rol: "rp", club_id: "d2f531df-8116-442e-b967-4a1004fcd02e", peticion: "iad1::abc12-1700000000000-0123456789ab" });
igual("servidor: valores raros se tiran", contextoDelServidor({ commit: "main; drop", entorno: "prod", rol: "superadmin", clubId: "abc", peticion: "a b" }), {});
igual("servidor: nulos", contextoDelServidor({ commit: null, entorno: null, rol: null, clubId: null, peticion: null }), {});
igual("descripción", describirContexto({ rol: "dueno", version: "b392df6", entorno: "preview", en_linea: false, instalada: true, ancho: 360 }), "dueño · b392df6 · preview · sin conexión · app instalada · 360 px");
igual("descripción en producción y en línea", describirContexto({ rol: "staff", entorno: "production", en_linea: true }), "staff");
igual("descripción vacía", [describirContexto(null), describirContexto({})], ["", ""]);

console.log(`\nResultado: ${ok}/${total}`);
process.exit(ok === total ? 0 : 1);
