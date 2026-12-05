import { NextResponse } from "next/server";
import { timingSafeEqual } from "node:crypto";
import { clienteServicio } from "@/lib/supabase/servicio";
import { registrarError, conPeticion } from "@/lib/log";
import { retencionActiva } from "@/lib/retencion";

// Tarea diaria de retención (Vercel Cron; la entrada va en vercel.json).
// Vercel manda "Authorization: Bearer <CRON_SECRET>", igual que en
// /api/cron/mensualidad. Con RETENCION_ACTIVA apagada no hace nada. Con la
// bandera encendida corre retencion_purgar(false) con la service role: borra
// o anonimiza SOLO los tipos que tengan plazo en retencion_plazos (por
// defecto ninguno). La respuesta trae solo conteos.

function autorizado(request: Request): boolean {
  const secreto = process.env.CRON_SECRET;
  const recibido = request.headers.get("authorization") ?? "";
  if (!secreto) return false;
  const esperado = Buffer.from(`Bearer ${secreto}`);
  const dado = Buffer.from(recibido);
  return esperado.length === dado.length && timingSafeEqual(esperado, dado);
}

export const GET = conPeticion(async function get(request: Request) {
  if (!autorizado(request)) return NextResponse.json({ error: "No autorizado." }, { status: 401 });
  if (!retencionActiva()) return NextResponse.json({ omitido: "retención apagada" });
  const { data, error } = await clienteServicio().rpc("retencion_purgar", { p_simular: false });
  if (error) {
    registrarError("cron-retencion: retencion_purgar", error);
    return NextResponse.json({ error: "Falló la purga." }, { status: 500 });
  }
  return NextResponse.json({ ok: true, resultado: data });
});
