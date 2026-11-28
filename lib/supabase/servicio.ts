import "server-only";
// Cliente con la service role key. SOLO para rutas de servidor (app/api):
// nunca importarlo desde un componente "use client" (la llave no lleva
// NEXT_PUBLIC_, así que en el navegador quedaría vacía y fallaría).
import { createClient } from "@supabase/supabase-js";
import { configHuellas, huella, huellas, type ConfigHuellas } from "@/lib/domain/huella";

export function clienteServicio() {
  return createClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.SUPABASE_SERVICE_ROLE_KEY!,
    { auth: { autoRefreshToken: false, persistSession: false } },
  );
}

// Huellas de correos e IPs (docs/hashes-con-sal.md). Sin HASH_PIMIENTA es el
// sha256 de siempre; con ella, HMAC-SHA256 con la pimienta.
let cfgHuellas: { clave: string; cfg: ConfigHuellas } | null = null;
function configActual(): ConfigHuellas {
  const clave = `${process.env.HASH_PIMIENTA ?? ""}\u0000${process.env.HASH_PIMIENTA_ANTERIOR ?? ""}`;
  if (cfgHuellas?.clave !== clave) {
    const cfg = configHuellas(process.env);
    // Solo el aviso, nunca el valor.
    for (const a of cfg.avisos) console.error("huellas:", a);
    cfgHuellas = { clave, cfg };
  }
  return cfgHuellas.cfg;
}

// Huella con la que se guarda un correo o una IP (nunca en claro).
export function hashTexto(texto: string): string {
  return huella(texto, configActual());
}

// Huellas con las que se compara: la actual y, mientras se cambia la
// pimienta (HASH_PIMIENTA_ANTERIOR), también la anterior. Sin ventana de
// cambio es un solo elemento, igual a hashTexto(texto).
export function hashesTexto(texto: string): string[] {
  return huellas(texto, configActual());
}

// IP de quien llama, detrás del proxy de Vercel.
export function ipDe(request: Request): string {
  const reenviada = request.headers.get("x-forwarded-for");
  return (reenviada?.split(",")[0] ?? request.headers.get("x-real-ip") ?? "desconocida").trim();
}
