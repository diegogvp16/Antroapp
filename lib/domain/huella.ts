// Huellas (hashes) de correos e IPs para los topes anti-abuso: login,
// registro, invitaciones y avisos de error. Solo para código de servidor.
// Diseño completo: docs/hashes-con-sal.md.
//
// Sin pimienta:  huella = sha256(texto) en hex, exactamente como hasta hoy.
// Con pimienta:  huella = HMAC-SHA256(pimienta, sha256(texto) en hex), en hex.
//   Se calcula sobre el sha256 viejo a propósito: así una fila vieja se puede
//   convertir sin conocer el texto original (hmac(pimienta, huella_vieja)).
//
// La pimienta es un secreto global de la app (HASH_PIMIENTA, tipo Secret en
// Vercel). Mientras se cambia (de "sin sal" a la primera pimienta, o de una
// pimienta a otra) se define también HASH_PIMIENTA_ANTERIOR: se escribe solo
// con la actual, pero se compara contra las dos, para no perder los bloqueos
// en curso. HASH_PIMIENTA_ANTERIOR=sin-sal quiere decir "el sha256 de antes".
import { createHash, createHmac } from "node:crypto";

export const PIMIENTA_MIN_CARACTERES = 32;
export const ANTERIOR_SIN_SAL = "sin-sal";

export interface ConfigHuellas {
  // null = sin pimienta (sha256 como hasta hoy).
  actual: string | null;
  // Con qué más se compara durante una ventana de cambio (null = sin sal).
  anteriores: (string | null)[];
  // Problemas de configuración (nunca incluyen el valor de la pimienta).
  avisos: string[];
}

function sha256Hex(texto: string): string {
  return createHash("sha256").update(texto).digest("hex");
}

function conPimienta(pimienta: string | null, texto: string): string {
  const base = sha256Hex(texto);
  return pimienta === null ? base : createHmac("sha256", pimienta).update(base).digest("hex");
}

// Lee la configuración de un objeto de variables (process.env en la app).
// Sin HASH_PIMIENTA (o con un valor inválido) todo queda como hoy y la
// anterior se ignora.
export function configHuellas(env: Record<string, string | undefined>): ConfigHuellas {
  const avisos: string[] = [];
  const crudo = env.HASH_PIMIENTA?.trim() ?? "";
  if (!crudo) return { actual: null, anteriores: [], avisos };
  if (crudo.length < PIMIENTA_MIN_CARACTERES) {
    avisos.push(`HASH_PIMIENTA tiene menos de ${PIMIENTA_MIN_CARACTERES} caracteres: se ignora (huellas sin sal).`);
    return { actual: null, anteriores: [], avisos };
  }
  const anteriores: (string | null)[] = [];
  const anterior = env.HASH_PIMIENTA_ANTERIOR?.trim() ?? "";
  if (anterior === ANTERIOR_SIN_SAL) {
    anteriores.push(null);
  } else if (anterior) {
    if (anterior.length < PIMIENTA_MIN_CARACTERES) {
      avisos.push(`HASH_PIMIENTA_ANTERIOR tiene menos de ${PIMIENTA_MIN_CARACTERES} caracteres y no es "${ANTERIOR_SIN_SAL}": se ignora.`);
    } else if (anterior === crudo) {
      avisos.push("HASH_PIMIENTA_ANTERIOR es igual a HASH_PIMIENTA: se ignora.");
    } else {
      anteriores.push(anterior);
    }
  }
  return { actual: crudo, anteriores, avisos };
}

// La huella con la que se ESCRIBE.
export function huella(texto: string, cfg: ConfigHuellas): string {
  return conPimienta(cfg.actual, texto);
}

// Las huellas con las que se COMPARA: la actual primero y, durante una
// ventana de cambio, también la anterior. Sin ventana es un solo elemento.
export function huellas(texto: string, cfg: ConfigHuellas): string[] {
  const todas = [conPimienta(cfg.actual, texto), ...cfg.anteriores.map((p) => conPimienta(p, texto))];
  return [...new Set(todas)];
}
