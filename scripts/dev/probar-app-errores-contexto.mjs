// SOLO DEV. Prueba de sql/post-junta-7/10-app-errores-contexto.sql y su
// rollback, en UNA transacción que al final se deshace: dev no cambia (si se
// dejara aplicado, la base de dev dejaría de ser igual a producción y los
// ensayos de pases fallarían).
//   node scripts/dev/probar-app-errores-contexto.mjs
import { conectarDevEscritura } from "../db/conexion.mjs";
import { sinTransaccion } from "../pases/consolidar.mjs";
import { leerSql } from "./pases-util.mjs";

let ok = 0, total = 0;
const revisar = (cond, texto) => { total++; if (cond) ok++; console.log(`${cond ? "OK   " : "FALLA"}  ${texto}`); };
const db = await conectarDevEscritura();
const intento = async (sql) => {
  await db.q("savepoint intento");
  try { await db.q(sql); await db.q("release savepoint intento"); return null; } catch (e) { await db.q("rollback to savepoint intento"); return e.code ?? e.message; }
};
const permisos = async () => (await db.q(`select grantee, string_agg(privilege_type, ',' order by privilege_type) p
  from information_schema.role_table_grants where table_schema = 'public' and table_name = 'app_errores'
  and grantee in ('anon', 'authenticated') group by grantee order by grantee`)).map((r) => `${r.grantee}:${r.p}`).join(" ");
const politicas = async () => (await db.q(`select string_agg(policyname || '/' || cmd, ',' order by policyname) p from pg_policies where tablename = 'app_errores'`))[0].p;
try {
  await db.q("begin");
  const antes = { permisos: await permisos(), politicas: await politicas() };
  revisar((await db.q(`select 1 from information_schema.columns where table_name = 'app_errores' and column_name = 'contexto'`)).length === 0, "antes: app_errores no tiene contexto (igual que producción)");
  await db.q(sinTransaccion(leerSql("post-junta-7/10-app-errores-contexto"), "post-junta-7/10-app-errores-contexto"));
  revisar((await db.q(`select data_type from information_schema.columns where table_name = 'app_errores' and column_name = 'contexto'`))[0]?.data_type === "jsonb", "aplicado: columna contexto jsonb");
  const fila = `insert into public.app_errores (mensaje, ruta, contexto) values ('t_prueba_contexto', '/prueba', `;
  revisar(await intento(fila + `'{"rol":"rp","version":"b392df6","en_linea":false,"ancho":360}')`) === null, "acepta un objeto con contexto");
  revisar(await intento(fila + `null)`) === null, "acepta sin contexto (como el código de hoy)");
  revisar(await intento(`insert into public.app_errores (mensaje) values ('t_prueba_contexto')`) === null, "acepta el insert de hoy sin la columna (como el del 20-mensualidad)");
  revisar(await intento(fila + `'[1,2,3]')`) === "23514", "rechaza un arreglo (23514)");
  revisar(await intento(fila + `'"texto"')`) === "23514", "rechaza un texto suelto (23514)");
  revisar(await intento(fila + `jsonb_build_object('x', repeat('a', 2000)))`) === "23514", "rechaza más de 1 KB (23514)");
  const despues = { permisos: await permisos(), politicas: await politicas() };
  revisar(JSON.stringify(antes) === JSON.stringify(despues), `permisos y políticas sin cambio (${despues.permisos || "anon/authenticated sin GRANT de tabla"} · ${despues.politicas})`);
  await db.q("set local role authenticated");
  await db.q(`select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000000","role":"authenticated"}', true)`);
  const visibles = await db.q(`select count(*)::int n from public.app_errores where mensaje = 't_prueba_contexto'`);
  revisar(visibles[0].n === 0, "una sesión cualquiera (sin perfil) no ve los errores");
  await db.q("reset role");
  await db.q(sinTransaccion(leerSql("post-junta-7/10-app-errores-contexto-rollback"), "post-junta-7/10-app-errores-contexto-rollback"));
  revisar((await db.q(`select 1 from information_schema.columns where table_name = 'app_errores' and column_name = 'contexto'`)).length === 0, "rollback: la columna ya no está");
  revisar((await db.q(`select 1 from pg_constraint where conname = 'app_errores_contexto_objeto'`)).length === 0, "rollback: sin la restricción");
} finally {
  await db.q("rollback").catch(() => {});
  await db.fin();
}
console.log(`\nResultado: ${ok}/${total} (todo se deshizo: dev no cambió)`);
process.exitCode = ok === total ? 0 : 1;
