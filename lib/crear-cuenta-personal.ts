// Alta de una cuenta de staff, gerente o RP desde un panel (admin, dueño o
// staff): una sola llamada a POST /api/admin/create-staff para los tres. Si
// falla, lanza ErrorDelServidor con el texto de la ruta (ya en español) o
// el error de red tal cual; el panel lo muestra con mensajeDeFallo().
import { ErrorDelServidor } from "@/lib/errores-base";

export type DatosCuentaPersonal = {
  email: string;
  password: string;
  nombre: string;
  role: "staff" | "gerente" | "rp";
  club_id: string;
};
export type CuentaPersonalCreada = { id: string; nombre: string; role: string; club_id: string };

const GENERICO = "No pudimos crear la cuenta.";

export async function crearCuentaPersonal(datos: DatosCuentaPersonal): Promise<CuentaPersonalCreada> {
  const res = await fetch("/api/admin/create-staff", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(datos),
  });
  const result: { error?: unknown; profile?: CuentaPersonalCreada } = await res.json().catch(() => ({}));
  if (!res.ok || result.error || !result.profile) {
    throw new ErrorDelServidor(typeof result.error === "string" && result.error ? result.error : GENERICO);
  }
  return result.profile;
}
