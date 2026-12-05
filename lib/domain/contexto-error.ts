// Contexto de un error de pantalla para app_errores.contexto (jsonb), SIN
// datos personales: solo lo que ayuda a saber dónde y en qué condiciones
// falló. Puro, sin dependencias.
//
// Del navegador (lo manda cualquiera: se valida campo por campo y se tira lo
// demás):
//   en_linea   boolean  navigator.onLine al fallar
//   instalada  boolean  app instalada (display-mode: standalone)
//   ancho      entero   ancho de la ventana en px (100–5000)
// Del servidor (confiable):
//   version    los 7 primeros caracteres del commit desplegado
//   entorno    production | preview | development
//   rol        el rol del perfil de quien estaba (no su id ni su nombre)
//   club_id    el antro de su perfil (no es un dato personal)
//   peticion   el x-vercel-id de la petición del aviso (busca en Vercel → Logs)

export type ContextoError = {
  en_linea?: boolean;
  instalada?: boolean;
  ancho?: number;
  version?: string;
  entorno?: string;
  rol?: string;
  club_id?: string;
  peticion?: string;
};

const ROLES = new Set(["cliente", "rp", "staff", "gerente", "dueno", "admin"]);
const ENTORNOS = new Set(["production", "preview", "development"]);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function contextoDelNavegador(crudo: unknown): ContextoError {
  if (typeof crudo !== "object" || crudo === null || Array.isArray(crudo)) return {};
  const c = crudo as Record<string, unknown>;
  const r: ContextoError = {};
  if (typeof c.en_linea === "boolean") r.en_linea = c.en_linea;
  if (typeof c.instalada === "boolean") r.instalada = c.instalada;
  if (typeof c.ancho === "number" && Number.isInteger(c.ancho) && c.ancho >= 100 && c.ancho <= 5000) r.ancho = c.ancho;
  return r;
}

export function contextoDelServidor(d: {
  commit?: string | null;
  entorno?: string | null;
  rol?: string | null;
  clubId?: string | null;
  peticion?: string | null;
}): ContextoError {
  const r: ContextoError = {};
  if (d.commit && /^[0-9a-f]{7,40}$/i.test(d.commit)) r.version = d.commit.slice(0, 7).toLowerCase();
  if (d.entorno && ENTORNOS.has(d.entorno)) r.entorno = d.entorno;
  if (d.rol && ROLES.has(d.rol)) r.rol = d.rol;
  if (d.clubId && UUID.test(d.clubId)) r.club_id = d.clubId.toLowerCase();
  if (d.peticion && /^[A-Za-z0-9:_-]{1,120}$/.test(d.peticion)) r.peticion = d.peticion;
  return r;
}

// Una línea corta para el panel del admin («rp · abc1234 · sin conexión»).
export function describirContexto(c: ContextoError | null | undefined): string {
  if (!c) return "";
  const partes: string[] = [];
  if (c.rol) partes.push(c.rol === "dueno" ? "dueño" : c.rol);
  if (c.version) partes.push(c.version);
  if (c.entorno && c.entorno !== "production") partes.push(c.entorno);
  if (c.en_linea === false) partes.push("sin conexión");
  if (c.instalada) partes.push("app instalada");
  if (c.ancho) partes.push(`${c.ancho} px`);
  return partes.join(" · ");
}
