// Baja de clientes y purga por plazos (sql/post-junta-6/40-retencion.sql,
// docs/retencion.md). Dos banderas, APAGADAS por defecto:
//
//   NEXT_PUBLIC_BAJA_CLIENTES=1  → pantalla /admin/retencion y la ruta
//                                  POST /api/admin/baja-cliente.
//   RETENCION_ACTIVA=1           → (solo servidor) la tarea diaria
//                                  /api/cron/retencion corre la purga.
//
// Con las dos apagadas nada cambia. Con RETENCION_ACTIVA encendida pero los
// plazos en su valor por defecto (todos vacíos) la purga tampoco toca nada.

export function bajaClientesActiva(): boolean {
  return process.env.NEXT_PUBLIC_BAJA_CLIENTES === "1";
}

export function retencionActiva(): boolean {
  return process.env.RETENCION_ACTIVA === "1";
}

export const PLAZO_MIN_DIAS = 7;
export const PLAZO_MAX_DIAS = 3650;

// Nombres para la pantalla; las claves son las de retencion_plazos.tipo.
export const TIPOS_RETENCION: Record<string, string> = {
  reservas_contacto: "Nombre y teléfono de reservas pasadas",
  login_intentos: "Intentos de inicio de sesión",
  registro_intentos: "Intentos de registro",
  reserva_intentos: "Topes de reservas sin cuenta",
  invitacion_intentos: "Intentos en la página de invitación",
  contacto_intentos: "Envíos del formulario de /para-clubes",
  app_errores: "Errores de la app",
  invitaciones_cerradas: "Datos de invitaciones cerradas",
  contactos_clubes: "Contactos de /para-clubes",
};

// Conteos que regresa cliente_baja() (vista previa y resultado).
export const CONTEOS_BAJA: { clave: string; etiqueta: string }[] = [
  { clave: "reservas", etiqueta: "Reservas" },
  { clave: "reservas_futuras", etiqueta: "…de hoy en adelante" },
  { clave: "antros", etiqueta: "Antros" },
  { clave: "mesa_cuentas", etiqueta: "Cuentas de mesa con su nombre" },
  { clave: "bloqueos", etiqueta: "Bloqueos de lista negra" },
  { clave: "bloqueos_abiertos", etiqueta: "…abiertos" },
  { clave: "lista_negra_eventos", etiqueta: "Renglones de la bitácora de lista negra" },
  { clave: "alertas_fraude", etiqueta: "Alertas antifraude" },
  { clave: "reserva_intentos", etiqueta: "Topes de reserva (huella del teléfono)" },
  { clave: "login_intentos", etiqueta: "Intentos de inicio de sesión" },
  { clave: "app_errores", etiqueta: "Errores de la app" },
  { clave: "aceptaciones_legales", etiqueta: "Aceptaciones del aviso y términos" },
  { clave: "correos_salida", etiqueta: "Correos en la bandeja" },
  { clave: "contactos_clubes", etiqueta: "Contactos de /para-clubes" },
];

export interface SolicitudBaja {
  correo: string | null;
  telefono: string | null;
  referencia: string | null;
  simular: boolean;
  conservarBloqueos: boolean;
}

// Lee y valida el cuerpo de la ruta. Regresa la solicitud o un mensaje.
// La base vuelve a validar todo (cliente_baja).
export function leerSolicitudBaja(cuerpo: unknown): SolicitudBaja | string {
  if (!cuerpo || typeof cuerpo !== "object") return "Solicitud inválida.";
  const c = cuerpo as Record<string, unknown>;
  const texto = (v: unknown) => (typeof v === "string" && v.trim() !== "" ? v.trim() : null);
  const correo = texto(c.correo)?.toLowerCase() ?? null;
  const telefono = texto(c.telefono);
  const referencia = texto(c.referencia);
  if (!correo && !telefono) return "Indica el correo de la cuenta o el teléfono.";
  if (correo && (correo.length > 254 || !/^[^@\s]+@[^@\s]+$/.test(correo))) return "Ese correo no es válido.";
  if (telefono) {
    const digitos = telefono.replace(/\D/g, "");
    if (digitos.length < 8 || digitos.length > 15 || telefono.length > 30) return "Ese teléfono no es válido.";
  }
  if (referencia && (referencia.length < 3 || referencia.length > 80)) {
    return "El folio va de 3 a 80 caracteres (sin datos de la persona).";
  }
  return {
    correo,
    telefono,
    referencia,
    simular: c.simular !== false,
    conservarBloqueos: c.conservar_bloqueos === true,
  };
}
