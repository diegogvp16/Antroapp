// Entrada de POST /api/admin/create-staff: valida forma y tipos ANTES de
// tocar Auth. Puro (zod), sin Supabase. La autorización (quién puede crear
// qué rol y en qué club) sigue en la ruta, con datos leídos de la base.
import { z } from "zod";

export const ROLES_CREABLES = ["staff", "gerente", "rp"] as const;
export type RolCreable = (typeof ROLES_CREABLES)[number];

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Mismos mensajes que antes de validar con zod: el formulario los muestra tal cual.
const FALTAN = "Faltan campos requeridos.";
export const ROL_INVALIDO = "El rol debe ser staff, gerente o RP.";
const CLUB_INVALIDO = "El antro indicado no existe.";

const texto = (max: number) => z.string().min(1).max(max);
const esquema = z.object({
  email: texto(254),
  password: texto(200),
  nombre: texto(500),
  role: z.string(),
  club_id: z.string(),
});

export type AltaPersonal = { email: string; password: string; nombre: string; role: RolCreable; club_id: string };

export function leerAltaPersonal(crudo: unknown): { ok: true; datos: AltaPersonal } | { ok: false; error: string } {
  const r = esquema.safeParse(crudo);
  if (!r.success) return { ok: false, error: FALTAN };
  const { role, club_id } = r.data;
  if (!(ROLES_CREABLES as readonly string[]).includes(role)) return { ok: false, error: ROL_INVALIDO };
  if (!UUID.test(club_id)) return { ok: false, error: CLUB_INVALIDO };
  return { ok: true, datos: { ...r.data, role: role as RolCreable } };
}
