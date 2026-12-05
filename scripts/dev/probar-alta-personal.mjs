// Prueba de la validación de entrada de /api/admin/create-staff
// (lib/domain/alta-personal.ts), sin base.
//   node scripts/dev/probar-alta-personal.mjs
import { leerAltaPersonal } from "../../lib/domain/alta-personal.ts";

const CLUB = "d2f531df-8116-442e-b967-4a1004fcd02e";
const base = { email: "rp.prueba@example.com", password: "Secreta123", nombre: "RP Prueba", role: "rp", club_id: CLUB };
let ok = 0, total = 0;
const caso = (nombre, entrada, esperado) => {
  total++;
  const r = leerAltaPersonal(entrada);
  const obtenido = r.ok ? "ok" : r.error;
  const bien = obtenido === esperado;
  if (bien) ok++;
  console.log(`${bien ? "OK   " : "FALLA"}  ${nombre}${bien ? "" : ` — obtuvo «${obtenido}»`}`);
};
const FALTAN = "Faltan campos requeridos.";
caso("válido (rp)", base, "ok");
caso("válido (gerente)", { ...base, role: "gerente" }, "ok");
caso("sin cuerpo (JSON inválido)", null, FALTAN);
caso("falta el correo", { ...base, email: undefined }, FALTAN);
caso("correo vacío", { ...base, email: "" }, FALTAN);
caso("contraseña no es texto", { ...base, password: 12345678 }, FALTAN);
caso("nombre como objeto", { ...base, nombre: { a: 1 } }, FALTAN);
caso("club_id como número", { ...base, club_id: 7 }, FALTAN);
caso("rol dueño", { ...base, role: "dueno" }, "El rol debe ser staff, gerente o RP.");
caso("rol admin", { ...base, role: "admin" }, "El rol debe ser staff, gerente o RP.");
caso("club_id sin forma de uuid", { ...base, club_id: "x' or 1=1" }, "El antro indicado no existe.");
const LARGO = "Algún dato es demasiado largo: revisa el correo, la contraseña y el nombre.";
caso("correo de 300 caracteres", { ...base, email: "a".repeat(290) + "@example.com" }, LARGO);
caso("nombre de 600 caracteres", { ...base, nombre: "n".repeat(600) }, LARGO);
caso("vacío y largo a la vez: primero lo que falta", { ...base, email: "", nombre: "n".repeat(600) }, FALTAN);
caso("campos de más se ignoran", { ...base, activo: false, extra: 1 }, "ok");
const r = leerAltaPersonal({ ...base, activo: false });
total++;
if (r.ok && !("activo" in r.datos)) { ok++; console.log("OK     no pasa campos que no están en el esquema"); }
else console.log("FALLA  pasó un campo que no está en el esquema");
console.log(`\nResultado: ${ok}/${total}`);
process.exit(ok === total ? 0 : 1);
