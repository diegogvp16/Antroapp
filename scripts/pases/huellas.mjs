// Huellas del catálogo: un mapa «objeto → huella» de todo lo que el SQL de
// los pases crea, cambia o quita (tablas, columnas, restricciones, índices,
// triggers, políticas de public y storage, funciones con md5 de su
// definición, permisos de anon y authenticated, vistas, tipos, buckets,
// event triggers y publicaciones de realtime).
//
// Solo lee el catálogo: cada consulta es UN select sobre pg_catalog /
// pg_policies / storage.buckets, y pasa el candado de solo lectura de
// producción (scripts/db/conexion.mjs, validarLecturaCatalogo). Nunca lee
// filas de tablas de usuarios.
//
// Los permisos de service_role y de los dueños (postgres, supabase_admin) no
// cuentan por defecto: vienen de los privilegios por defecto de cada proyecto
// y no los cambia ningún archivo de los pases. Con {conServiceRole: true}
// sí cuentan (para comparar dev contra dev).
import { createHash } from "node:crypto";

const md5 = (s) => createHash("md5").update(s).digest("hex");
const ROLES = ["anon", "authenticated"];

const CONSULTAS = {
  relaciones: `select c.relname as nombre, c.relkind::text as tipo, c.relrowsecurity as rls, c.relforcerowsecurity as forzar,
      coalesce(array_to_string(c.reloptions, ','), '') as opciones,
      case when c.relkind in ('v', 'm') then md5(pg_catalog.pg_get_viewdef(c.oid, true)) else '' end as vista
    from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm', 'S', 'f')`,
  columnas: `select c.relname as tabla, a.attname as columna, pg_catalog.format_type(a.atttypid, a.atttypmod) as tipo, a.attnotnull as nn,
      coalesce(pg_catalog.pg_get_expr(d.adbin, d.adrelid), '') as def, a.attidentity::text as ident, a.attgenerated::text as gen,
      coalesce(array_to_string(a.attacl, ','), '') as acl
    from pg_catalog.pg_attribute a join pg_catalog.pg_class c on c.oid = a.attrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    left join pg_catalog.pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
    where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm', 'f') and a.attnum > 0 and not a.attisdropped`,
  restricciones: `select c.relname as tabla, k.conname as nombre, pg_catalog.pg_get_constraintdef(k.oid) as def, k.convalidated as validada
    from pg_catalog.pg_constraint k join pg_catalog.pg_class c on c.oid = k.conrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public'`,
  indices: `select c.relname as tabla, ic.relname as nombre, pg_catalog.pg_get_indexdef(i.indexrelid) as def, i.indisvalid as valido
    from pg_catalog.pg_index i join pg_catalog.pg_class ic on ic.oid = i.indexrelid
    join pg_catalog.pg_class c on c.oid = i.indrelid join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'`,
  triggers: `select n.nspname as esquema, c.relname as tabla, t.tgname as nombre, pg_catalog.pg_get_triggerdef(t.oid) as def, t.tgenabled::text as activo
    from pg_catalog.pg_trigger t join pg_catalog.pg_class c on c.oid = t.tgrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    join pg_catalog.pg_proc f on f.oid = t.tgfoid join pg_catalog.pg_namespace fn on fn.oid = f.pronamespace
    where not t.tgisinternal and (n.nspname = 'public' or fn.nspname = 'public')`,
  politicas: `select schemaname as esquema, tablename as tabla, policyname as nombre, permissive as tipo, array_to_string(roles, ',') as roles,
      cmd as orden, coalesce(qual, '') as usando, coalesce(with_check, '') as revisa
    from pg_catalog.pg_policies where schemaname in ('public', 'storage')`,
  funciones: `select p.oid::regprocedure::text as firma, md5(replace(pg_catalog.pg_get_functiondef(p.oid), chr(13), '')) as def,
      has_function_privilege('anon', p.oid, 'EXECUTE') as anon,
      has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated,
      array_to_string(coalesce(p.proacl, acldefault('f', p.proowner)), ',') as acl
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind in ('f', 'p')
      and not exists (select 1 from pg_catalog.pg_depend d where d.objid = p.oid and d.deptype = 'e')`,
  permisos_tablas: `select c.relname as nombre, r.rolname as rol,
      array_to_string(array_remove(array[
        case when has_table_privilege(r.oid, c.oid, 'SELECT') then 'SELECT' end,
        case when has_table_privilege(r.oid, c.oid, 'INSERT') then 'INSERT' end,
        case when has_table_privilege(r.oid, c.oid, 'UPDATE') then 'UPDATE' end,
        case when has_table_privilege(r.oid, c.oid, 'DELETE') then 'DELETE' end,
        case when has_table_privilege(r.oid, c.oid, 'TRUNCATE') then 'TRUNCATE' end,
        case when has_table_privilege(r.oid, c.oid, 'REFERENCES') then 'REFERENCES' end,
        case when has_table_privilege(r.oid, c.oid, 'TRIGGER') then 'TRIGGER' end], null), ',') as privilegios
    from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    cross join pg_catalog.pg_roles r
    where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm', 'f') and r.rolname in ('anon', 'authenticated', 'service_role')`,
  permisos_secuencias: `select c.relname as nombre, r.rolname as rol,
      array_to_string(array_remove(array[
        case when has_sequence_privilege(r.oid, c.oid, 'USAGE') then 'USAGE' end,
        case when has_sequence_privilege(r.oid, c.oid, 'SELECT') then 'SELECT' end,
        case when has_sequence_privilege(r.oid, c.oid, 'UPDATE') then 'UPDATE' end], null), ',') as privilegios
    from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    cross join pg_catalog.pg_roles r
    where n.nspname = 'public' and c.relkind = 'S' and r.rolname in ('anon', 'authenticated', 'service_role')`,
  tipos: `select t.typname as nombre, t.typtype::text as clase,
      coalesce((select string_agg(e.enumlabel::text, ',' order by e.enumsortorder) from pg_catalog.pg_enum e where e.enumtypid = t.oid), '') as valores,
      coalesce(pg_catalog.format_type(t.typbasetype, t.typtypmod), '') as base
    from pg_catalog.pg_type t join pg_catalog.pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typtype in ('e', 'd')`,
  buckets: `select id, public as publico, coalesce(file_size_limit::text, '') as limite,
      coalesce(array_to_string(allowed_mime_types, ','), '') as tipos from storage.buckets`,
  eventos: `select e.evtname as nombre, e.evtevent as evento, f.proname as funcion, coalesce(array_to_string(e.evttags, ','), '') as etiquetas, e.evtenabled::text as activo
    from pg_catalog.pg_event_trigger e join pg_catalog.pg_proc f on f.oid = e.evtfoid`,
  publicaciones: `select p.pubname as pub, c.relname as tabla
    from pg_catalog.pg_publication p join pg_catalog.pg_publication_rel pr on pr.prpubid = p.oid
    join pg_catalog.pg_class c on c.oid = pr.prrelid join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'`,
};

// Una función con ACL nula (permiso por defecto: PUBLIC ejecuta) y una con el
// mismo permiso explícito («grant … to public», como lo dejan varios
// rollbacks) son lo mismo: por eso la consulta usa acldefault() si es nula.
//
// Quita de un ACL de texto ({a=b/c,...}) las entradas de roles que no cuentan.
function aclFiltrada(acl, conServiceRole) {
  if (!acl) return "";
  const cuentan = conServiceRole ? [...ROLES, "service_role", ""] : [...ROLES, ""];
  return acl.split(",").filter((e) => cuentan.includes(e.split("=")[0])).map((e) => e.replace(/\/.*$/, "")).sort().join(",");
}

// q: función (sql) => filas. Devuelve un objeto { clave: huella }.
export async function huellasCatalogo(q, { conServiceRole = false } = {}) {
  const h = {};
  const poner = (clave, valor) => { h[clave] = md5(valor); };
  const r = {};
  for (const [nombre, sql] of Object.entries(CONSULTAS)) r[nombre] = await q(sql);
  for (const x of r.relaciones) poner(`relacion:${x.nombre}`, [x.tipo, x.rls, x.forzar, x.opciones, x.vista].join("|"));
  for (const x of r.columnas) poner(`columna:${x.tabla}.${x.columna}`, [x.tipo, x.nn, x.def, x.ident, x.gen, aclFiltrada(x.acl, conServiceRole)].join("|"));
  for (const x of r.restricciones) poner(`restriccion:${x.tabla}.${x.nombre}`, [x.def, x.validada].join("|"));
  for (const x of r.indices) poner(`indice:${x.tabla}.${x.nombre}`, [x.def, x.valido].join("|"));
  for (const x of r.triggers) poner(`trigger:${x.esquema}.${x.tabla}.${x.nombre}`, [x.def, x.activo].join("|"));
  for (const x of r.politicas) poner(`politica:${x.esquema}.${x.tabla}.${x.nombre}`, [x.tipo, x.roles, x.orden, x.usando, x.revisa].join("|"));
  for (const x of r.funciones) {
    // md5 de pg_get_functiondef SIN retornos de carro: en producción 56
    // funciones del pase 1 se pegaron con CRLF y su cuerpo guarda el \r (es el
    // mismo código). Sin normalizar, ninguna coincidiría con dev.
    h[`funcion:${x.firma}`] = x.def;
    poner(`permiso_funcion:${x.firma}`, [x.anon, x.authenticated, conServiceRole ? aclFiltrada(x.acl, true) : ""].join("|"));
  }
  for (const [prefijo, filas] of [["permiso", r.permisos_tablas], ["permiso_secuencia", r.permisos_secuencias]])
    for (const x of filas) {
      if (x.rol === "service_role" && !conServiceRole) continue;
      poner(`${prefijo}:${x.nombre}:${x.rol}`, x.privilegios);
    }
  for (const x of r.tipos) poner(`tipo:${x.nombre}`, [x.clase, x.valores, x.base].join("|"));
  for (const x of r.buckets) poner(`bucket:${x.id}`, [x.publico, x.limite, x.tipos].join("|"));
  for (const x of r.eventos) poner(`evento:${x.nombre}`, [x.evento, x.funcion, x.etiquetas, x.activo].join("|"));
  for (const x of r.publicaciones) poner(`publicacion:${x.pub}.${x.tabla}`, "si");
  return h;
}

// Diferencias entre dos mapas de huellas: [{clave, antes, despues}] (null = no existe).
export function diferencias(a, b) {
  const claves = new Set([...Object.keys(a), ...Object.keys(b)]);
  const d = [];
  for (const k of [...claves].sort()) if (a[k] !== b[k]) d.push({ clave: k, antes: a[k] ?? null, despues: b[k] ?? null });
  return d;
}
