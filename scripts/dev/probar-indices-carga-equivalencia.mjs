// SOLO DEV. ¿El paso de índices de carga del pase 3
// (sql/post-junta-4/10-indices-carga*.sql) cambia lo que ve alguien?
//
//   node scripts/dev/probar-indices-carga-equivalencia.mjs [--con=sql/post-junta-4/10-indices-carga.sql]
//
// En UNA transacción REPEATABLE READ que al final se deshace (dev no cambia):
//   1. Si dev ya trae el cambio (pase 3 completo), primero aplica su rollback
//      dentro de la transacción, para partir del «antes».
//   2. Agrega datos para que las seis políticas se pongan a prueba: reservas
//      propias de un cliente y consumos viejos (consumption_entries) en dos
//      antros, solo dentro de la transacción.
//   3. Foto «antes»: para cada sesión y cada tabla o vista de public, cuántas
//      filas ve y una huella md5 de esas filas completas (todas las columnas),
//      o el código de error si no puede leerla.
//   4. Aplica el cambio y saca la foto «después» con las mismas sesiones.
//   5. Compara sesión × tabla. Sale con 0 solo si todo es idéntico.
// Sesiones: TODOS los perfiles de dev (cada rol y cada antro), una cuenta de
// Auth sin perfil, una con contraseña temporal (debe_cambiar), los perfiles
// dados de baja (activo = false) que haya y anon.
// Ojo: mientras corre, el cambio de política toma un candado sobre
// reservations, commissions y consumption_entries hasta el rollback (unos
// segundos): no correrlo a la vez que otra prueba que use esas tablas.
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarDevEscritura } from "../db/conexion.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const arg = (n, def) => process.argv.find((a) => a.startsWith(`--${n}=`))?.split("=").slice(1).join("=") ?? def;
const CON = arg("con", "sql/post-junta-4/10-indices-carga.sql");
const ROLLBACK = CON.replace(/\.sql$/, "-rollback.sql");
const leer = (f) => readFileSync(path.resolve(RAIZ, f), "utf8").replace(/\r/g, "").replace(/^\s*(begin|commit);\s*$/gim, "");
const POLITICAS = ["reservations_select_admin", "reservations_select_club_staff", "reservations_select_cliente_own",
  "commissions_select_club_staff", "commissions_select_rp_own", "consumption_entries_select_club_staff"];

const db = await conectarDevEscritura();
let salida = 1;
try {
  await db.q("begin isolation level repeatable read");
  await db.q("set local statement_timeout = 0");
  const estado = async () => (await db.q(
    `select count(*)::int n from pg_policies where schemaname = 'public' and policyname = any($1) and qual like '%SELECT current_role_name()%' or (policyname = any($1) and qual like '%SELECT auth.uid()%')`,
    [POLITICAS])).at(0).n;
  const yaAplicado = (await estado()) > 0;
  if (yaAplicado) {
    console.log("Dev ya trae el cambio: se aplica su rollback dentro de la transacción para partir del «antes».");
    await db.q(leer(ROLLBACK));
  }

  // Sesiones.
  const perfiles = await db.q(`select p.id, p.role, coalesce(p.activo, true) activo, coalesce(c.nombre, '-') club
                                 from public.profiles p join auth.users u on u.id = p.id left join public.clubs c on c.id = p.club_id
                                order by p.role, c.nombre nulls first, p.id`);
  const sesiones = perfiles.map((p, i) => [`${p.role}${p.activo ? "" : " (baja)"} #${i + 1} · ${p.club}`, { sub: p.id, role: "authenticated" }]);
  sesiones.push(["sin perfil", { sub: randomUUID(), role: "authenticated" }]);
  const gerente = perfiles.find((p) => p.role === "gerente" && p.activo);
  if (gerente) sesiones.push(["gerente con contraseña temporal", { sub: gerente.id, role: "authenticated", app_metadata: { debe_cambiar: true } }]);
  sesiones.push(["anon", { role: "anon" }]);

  // Datos para ejercitar las políticas (solo dentro de la transacción).
  const [cli] = await db.q(`select p.id from public.profiles p where p.role = 'cliente' order by p.id limit 1`);
  const clubs = (await db.q(`select id from public.clubs order by id limit 2`)).map((r) => r.id);
  const hoy = (await db.q(`select (now() at time zone 'America/Mexico_City')::date::text d`))[0].d;
  if (cli && clubs.length) {
    await db.q(`insert into public.reservations (cliente_nombre, cliente_telefono, personas, status, source, club_id, fecha, qr_code, cliente_id)
                select 'Cliente equivalencia', '5594000001', 2, 'confirmada', 'organica', $1, $2::date + g, 'antro-' || gen_random_uuid(), $3
                  from generate_series(1, 3) g`, [clubs[0], hoy, cli.id]);
  }
  for (const club of clubs) {
    await db.q(`insert into public.consumption_entries (reservation_id, monto)
                select id, 100 from public.reservations where club_id = $1 order by id limit 30`, [club]);
  }

  const tablas = (await db.q(`select c.relname t from pg_class c join pg_namespace n on n.oid = c.relnamespace
                               where n.nspname = 'public' and c.relkind in ('r', 'v', 'p') order by 1`)).map((r) => r.t);
  const foto = async () => {
    const r = {};
    for (const [nombre, claims] of sesiones) {
      await db.q(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify(claims)]);
      await db.q(`set local role ${claims.role}`);
      for (const t of tablas) {
        await db.q("savepoint s");
        try {
          const [h] = await db.q(`select count(*)::int n, coalesce(md5(string_agg(x::text, '|' order by x::text)), '-') h from public."${t}" x`);
          r[`${nombre} · ${t}`] = `${h.n}:${h.h}`;
          await db.q("release savepoint s");
        } catch (e) {
          await db.q("rollback to savepoint s");
          r[`${nombre} · ${t}`] = `error ${e.code ?? "?"}`;
        }
      }
      await db.q("reset role");
    }
    return r;
  };

  const t0 = performance.now();
  const antes = await foto();
  await db.q(leer(CON));
  const aplicadas = await estado();
  const despues = await foto();
  let iguales = 0;
  const distintas = [];
  for (const [k, v] of Object.entries(antes)) {
    if (despues[k] === v) iguales++;
    else distintas.push(`${k}: ${v.split(":")[0]} → ${String(despues[k]).split(":")[0]}`);
  }
  const conFilas = Object.values(antes).filter((v) => !v.startsWith("error") && !v.startsWith("0:")).length;
  const conError = Object.values(antes).filter((v) => v.startsWith("error")).length;
  console.log(`Cambio: ${CON} (${aplicadas}/6 políticas con la llamada envuelta después de aplicarlo).`);
  console.log(`Sesiones: ${sesiones.length} (${perfiles.length} perfiles de dev, sin perfil, contraseña temporal, anon). Tablas y vistas: ${tablas.length}.`);
  console.log(`Combinaciones sesión × tabla: ${iguales + distintas.length} (con filas visibles: ${conFilas}; sin permiso de lectura: ${conError}).`);
  for (const t of ["reservations", "commissions", "consumption_entries"]) {
    const filas = Object.entries(antes).filter(([k]) => k.endsWith(` · ${t}`)).map(([, v]) => Number(v.split(":")[0]) || 0);
    console.log(`  ${t.padEnd(20)} sesiones que ven filas: ${filas.filter((n) => n > 0).length}/${filas.length} · máximo ${Math.max(...filas)}`);
  }
  console.log(`\n${iguales}/${iguales + distintas.length} combinaciones ven exactamente las mismas filas (mismas columnas) antes y después. ${((performance.now() - t0) / 1000).toFixed(1)} s.`);
  if (distintas.length) console.log("DISTINTAS:\n  " + distintas.slice(0, 40).join("\n  "));
  if (aplicadas !== 6) console.log(`REVISAR: después de aplicar, ${aplicadas}/6 políticas tienen la llamada envuelta.`);
  salida = !distintas.length && aplicadas === 6 ? 0 : 1;
} finally {
  await db.q("rollback").catch(() => {});
  await db.fin();
}
process.exit(salida);
