// Definición única de los pases 2, 3 y 4: sus pasos (la versión «por pasos»,
// un archivo por pegada) y sus bloques consolidados (varios archivos en una
// sola transacción por pegada). La usan:
//   - scripts/pases/consolidar.mjs     (genera sql/pase-N-consolidado/)
//   - scripts/pases/generar-huellas.mjs (huellas esperadas de cada paso)
//   - scripts/pase-verificar.mjs       (qué está aplicado en producción)
//   - scripts/pase-reversa.mjs         (orden de rollbacks desde un fallo)
//   - scripts/dev/ensayo-consolidado.mjs
// El orden y las dependencias salen de docs/pase-2.md, docs/pase-3.md y
// docs/pase-4.md. Si cambian allá, cambian aquí (y se regeneran los bloques).

// ---- Marcas: expresiones booleanas de catálogo para las guardas ----
// (van dentro de un DO al inicio de cada bloque y en 00-estado.sql)
const funcion = (nombre) =>
  `exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = '${nombre}')`;
const tabla = (nombre) => `to_regclass('public.${nombre}') is not null`;
const sinPolitica = (tablaNombre, politica) =>
  `not exists (select 1 from pg_catalog.pg_policies where schemaname = 'public' and tablename = '${tablaNombre}' and policyname = '${politica}')`;

// Un paso: { clave, archivo (sin .sql, relativo a sql/), opcional?, nota? }.
// archivoProd: variante para pegar a mano en producción por pasos (índices
// CONCURRENTLY, una sentencia a la vez). En los bloques consolidados va la
// versión transaccional (`archivo`), que deja el mismo catálogo.
export const PASES = {
  2: {
    nombre: "Pase 2",
    doc: "docs/pase-2.md",
    pasos: [
      { clave: "P1", archivo: "post-junta/01-alta-club" },
      { clave: "P2", archivo: "post-junta/02-baja-personal" },
      { clave: "P3", archivo: "post-junta/03-actividad" },
      { clave: "P4", archivo: "post-junta/04-antiabuso" },
      { clave: "P5", archivo: "post-junta/05-legales" },
      { clave: "P6", archivo: "post-junta/06-mensualidad" },
      { clave: "P7", archivo: "post-junta/07-config-rp" },
      { clave: "P8", archivo: "post-junta/08-revision-seguridad" },
      { clave: "P9", archivo: "post-junta/10-autorizacion-sin-nulos" },
      { clave: "P10", archivo: "post-junta/11-alertas" },
      { clave: "P11a", archivo: "fase2/2026-11-21-inventario-propinas", opcional: "fase2" },
      { clave: "P11b", archivo: "post-junta/09-catalogo-csv", opcional: "fase2" },
      { clave: "P12", archivo: "post-junta/12-higiene-permisos" },
      { clave: "Q1", archivo: "post-junta-2/60-autorizacion-nulos-c" },
      { clave: "Q2", archivo: "post-junta-2/61-sesion-sin-acceso" },
      { clave: "Q3", archivo: "post-junta-2/62-clubs-dueno-valido" },
      { clave: "Q4", archivo: "post-junta-2/63-bucket-fotos-limites" },
      { clave: "Q5", archivo: "post-junta-2/64-rp-del-club" },
      { clave: "Q6", archivo: "post-junta-2/65-concurrencia-puerta-cobro" },
      { clave: "Q7", archivo: "post-junta-2/67-club-photos-listar" },
      { clave: "Q8", archivo: "post-junta-2/68-un-antro-por-dueno-candado" },
      { clave: "Q9", archivo: "post-junta-2/72-reservas-antiabuso" },
      { clave: "Q10", archivo: "post-junta-2/66-reservas-antiabuso-concurrencia" },
      { clave: "Q10b", archivo: "post-junta-3/02-ip-cliente" },
      { clave: "Q11", archivo: "post-junta-2/10-alta-club-reglas" },
      { clave: "Q12", archivo: "post-junta-2/11-clonar-club" },
      { clave: "Q13", archivo: "post-junta-2/12-config-grupo" },
      { clave: "Q14", archivo: "post-junta-2/20-correos-salida" },
      { clave: "Q15", archivo: "post-junta-2/21-invitaciones" },
      { clave: "Q16", archivo: "post-junta-2/22-importar-mesas", diagnostico: "post-junta-2/22-importar-mesas-diagnostico" },
      { clave: "Q17", archivo: "post-junta-2/23-importar-personal" },
      { clave: "Q18", archivo: "post-junta-2/24-invitaciones-cupos" },
      { clave: "Q19", archivo: "post-junta-2/30-cierre-noche" },
      { clave: "Q20", archivo: "post-junta-2/31-exportes" },
      { clave: "Q21", archivo: "post-junta-2/32-salud" },
      { clave: "Q22", archivo: "post-junta-2/40-boleto-estado" },
      { clave: "Q23", archivo: "post-junta-2/70-indices", archivoProd: "post-junta-2/70-indices-prod" },
      { clave: "Q24", archivo: "post-junta-2/71-caja-politicas-rapidas" },
      { clave: "R1", archivo: "post-junta-2/41-rp-visibilidad", despuesDelMerge: true },
    ],
    bloques: [
      {
        id: "B1", nombre: "alta-baja-actividad-legales", pasos: ["P1", "P2", "P3", "P4", "P5"],
        requiere: [[tabla("login_intentos"), "el pase 1 (tabla login_intentos)"]],
        marca: tabla("aceptaciones_legales"),
      },
      {
        id: "B2", nombre: "mensualidad-reglas-seguridad", pasos: ["P6", "P7", "P8", "P9", "P10"],
        requiere: [[tabla("aceptaciones_legales"), "el bloque B1"]],
        marca: tabla("alertas_enviadas"),
      },
      {
        id: "B3", nombre: "fase2-inventario-catalogo", pasos: ["P11a", "P11b"], opcional: "fase2",
        requiere: [[tabla("alertas_enviadas"), "el bloque B2"]],
        // La fase 2 redefine caja_registrar_pago: después del B5 (Q6, 65)
        // dejaría la versión vieja. Por eso solo va antes del B5.
        prohibe: [[funcion("ip_cliente"), "el bloque B5 ya está aplicado: la fase 2 tenía que ir antes (redefine caja_registrar_pago)"]],
        marca: funcion("producto_importar"),
      },
      {
        id: "B4", nombre: "permisos-sesion-dueno-fotos-rp", pasos: ["P12", "Q1", "Q2", "Q3", "Q4", "Q5"],
        requiere: [[tabla("alertas_enviadas"), "el bloque B2"]],
        marca: funcion("rp_es_del_club"),
      },
      {
        id: "B5", nombre: "concurrencia-antiabuso-ip", pasos: ["Q6", "Q7", "Q8", "Q9", "Q10", "Q10b"],
        requiere: [[funcion("rp_es_del_club"), "el bloque B4"]],
        marca: funcion("ip_cliente"),
      },
      {
        id: "B6", nombre: "alta-reglas-clonar-grupo", pasos: ["Q11", "Q12", "Q13"],
        requiere: [[funcion("ip_cliente"), "el bloque B5"]],
        marca: funcion("_config_normalizar"),
      },
      {
        id: "B7", nombre: "correos-invitaciones-importar", pasos: ["Q14", "Q15", "Q16", "Q17", "Q18"],
        requiere: [[funcion("_config_normalizar"), "el bloque B6"]],
        marca: funcion("invitacion_revisar_cupo"),
      },
      {
        id: "B8", nombre: "cierre-exportes-salud-indices-caja", pasos: ["Q19", "Q20", "Q21", "Q22", "Q23", "Q24"],
        requiere: [[funcion("invitacion_revisar_cupo"), "el bloque B7"]],
        marca: funcion("caja_clubs_visibles"),
      },
      {
        id: "B9", nombre: "rp-visibilidad", pasos: ["R1"], despuesDelMerge: true,
        requiere: [[funcion("caja_clubs_visibles"), "el bloque B8"]],
        marca: sinPolitica("reservations", "reservations_select_rp_own"),
      },
    ],
  },
  3: {
    nombre: "Pase 3",
    doc: "docs/pase-3.md",
    pasos: [
      { clave: "T1", archivo: "post-junta-3/00-funciones-club" },
      { clave: "T2", archivo: "post-junta-3/01-largos-texto", diagnosticoNota: "node scripts/db/conteos-prod.mjs (consulta largos_texto): las cuatro cifras en 0" },
      // T3 (02-ip-cliente) ya va en el pase 2 como Q10b.
      { clave: "T4", archivo: "post-junta-3/10-pos-ventas" },
      { clave: "T5", archivo: "post-junta-3/20-escaner-respaldo" },
      { clave: "T6", archivo: "post-junta-3/30-antifraude-rps" },
      { clave: "T7", archivo: "post-junta-3/40-lista-negra" },
      { clave: "T8", archivo: "post-junta-3/50-para-clubes" },
      { clave: "T9", archivo: "post-junta-3/60-whatsapp-plantillas" },
      { clave: "T10", archivo: "post-junta-3/70-reportes-pdf" },
      { clave: "T11", archivo: "post-junta-3/80-inventario", opcional: "fase2" },
      { clave: "T12", archivo: "post-junta-3/81-propinas", opcional: "fase2" },
      { clave: "T12b", archivo: "post-junta-4/10-indices-carga", archivoProd: "post-junta-4/10-indices-carga-prod" },
    ],
    bloques: [
      {
        id: "C1", nombre: "banderas-largos-texto", pasos: ["T1", "T2"],
        requiere: [[sinPolitica("reservations", "reservations_select_rp_own"), "el pase 2 completo (bloque B9)"]],
        marca: tabla("club_funciones"),
      },
      {
        id: "C2", nombre: "pos-escaner-antifraude", pasos: ["T4", "T5", "T6"],
        requiere: [[tabla("club_funciones"), "el bloque C1"]],
        marca: tabla("fraude_reglas"),
      },
      {
        id: "C3", nombre: "lista-negra-contacto-whatsapp-pdf", pasos: ["T7", "T8", "T9", "T10"],
        requiere: [[tabla("fraude_reglas"), "el bloque C2"]],
        marca: funcion("reporte_pdf_noche"),
      },
      {
        id: "C4", nombre: "inventario-propinas", pasos: ["T11", "T12"], opcional: "fase2",
        requiere: [[funcion("reporte_pdf_noche"), "el bloque C3"], [tabla("productos"), "la fase 2 base (bloque B3 del pase 2)"]],
        marca: tabla("caja_propinas"),
      },
      {
        id: "C5", nombre: "indices-de-carga", pasos: ["T12b"],
        requiere: [[funcion("reporte_pdf_noche"), "el bloque C3"]],
        marca: tabla("commissions_created_at"),
      },
    ],
  },
  4: {
    nombre: "Pase 4",
    doc: "docs/pase-4.md",
    pasos: [
      { clave: "N1", archivo: "post-junta-6/10-caja-incremental" },
      { clave: "N2", archivo: "post-junta-6/20-mensualidad-hallazgos" },
      { clave: "N3", archivo: "post-junta-6/30-hashes-con-sal" },
      { clave: "N4", archivo: "post-junta-6/40-retencion" },
    ],
    bloques: [
      {
        id: "D1", nombre: "caja-incremental", pasos: ["N1"],
        requiere: [[tabla("commissions_created_at"), "el pase 3 completo (bloque C5)"]],
        marca: funcion("caja_cambios_noche"),
      },
      {
        id: "D2", nombre: "mensualidad-hashes-retencion", pasos: ["N2", "N3", "N4"],
        requiere: [[funcion("caja_cambios_noche"), "el bloque D1"]],
        marca: funcion("retencion_purgar"),
      },
    ],
  },
};

// Pasos de un pase, sin los opcionales que no van.
export function pasosDe(pase, { fase2 = true } = {}) {
  return PASES[pase].pasos.filter((p) => fase2 || p.opcional !== "fase2");
}
export function bloquesDe(pase, { fase2 = true } = {}) {
  return PASES[pase].bloques.filter((b) => fase2 || b.opcional !== "fase2");
}
export function paso(pase, clave) {
  const p = PASES[pase].pasos.find((x) => x.clave === clave);
  if (!p) throw new Error(`paso desconocido: ${pase}/${clave}`);
  return p;
}
export const dirConsolidado = (pase) => `sql/pase-${pase}-consolidado`;
export const archivoBloque = (pase, b, rollback = false) =>
  `${dirConsolidado(pase)}/${b.id}-${b.nombre}${rollback ? "-rollback" : ""}.sql`;
// Todos los pasos de los tres pases, en orden de aplicación.
export function cadenaCompleta({ fase2 = true } = {}) {
  return [2, 3, 4].flatMap((n) => pasosDe(n, { fase2 }).map((p) => ({ pase: n, ...p })));
}
