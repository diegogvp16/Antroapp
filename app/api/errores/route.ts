import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { clienteServicio, hashTexto, hashesTexto, ipDe } from "@/lib/supabase/servicio";
import { conPeticion, idPeticion, peticionEnCurso, registrarError } from "@/lib/log";
import { revisarPicoErrores } from "@/lib/alertas";
import { rutaSinParametros, sinDatosPersonales } from "@/lib/domain/sanitizar";
import { contextoDelNavegador, contextoDelServidor } from "@/lib/domain/contexto-error";

// Aviso de errores de la app: las pantallas de error (app/error.tsx y
// app/global-error.tsx) mandan aquí lo que falló. Se guarda recortado en
// app_errores (solo el admin lo lee). Límite: 20 avisos por IP cada 10
// minutos, para que nadie llene la tabla.

const MAX_POR_IP = 20;
const VENTANA_MS = 10 * 60_000;
const texto = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);

export const POST = conPeticion(async function post(request: Request) {
  let cuerpo: Record<string, unknown> = {};
  try {
    const crudo = await request.text();
    if (crudo.length > 4000) return NextResponse.json({ ok: false }, { status: 413 });
    const json: unknown = JSON.parse(crudo);
    if (typeof json === "object" && json !== null) cuerpo = json as Record<string, unknown>;
  } catch {
    return NextResponse.json({ ok: false }, { status: 400 });
  }
  // Sin correos, teléfonos ni tokens: se guardan para depurar, no para identificar.
  const crudoMensaje = texto(cuerpo.mensaje, 1000);
  const mensaje = crudoMensaje ? sinDatosPersonales(crudoMensaje) : null;
  if (!mensaje) return NextResponse.json({ ok: false }, { status: 400 });

  const admin = clienteServicio();
  // Huella actual al guardar; también la anterior al contar mientras se
  // cambia la pimienta (docs/hashes-con-sal.md). Sin ventana, un solo valor.
  const ipHash = hashTexto(ipDe(request));
  const ipHashes = hashesTexto(ipDe(request));
  const qCuenta = admin.from("app_errores").select("id", { count: "exact", head: true });
  const { count } = await (ipHashes.length === 1 ? qCuenta.eq("ip_hash", ipHash) : qCuenta.in("ip_hash", ipHashes))
    .gte("creado_en", new Date(Date.now() - VENTANA_MS).toISOString());
  if ((count ?? 0) >= MAX_POR_IP) return NextResponse.json({ ok: false }, { status: 429 });

  // Quién estaba (si hay sesión), para poder ayudarle.
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();

  // Contexto sin datos personales (lib/domain/contexto-error.ts): del
  // navegador solo los campos de la lista; del servidor, versión, rol y antro.
  const perfil = user
    ? (await admin.from("profiles").select("role, club_id").eq("id", user.id).maybeSingle()).data
    : null;
  const contexto = {
    ...contextoDelNavegador(cuerpo.contexto),
    ...contextoDelServidor({
      commit: process.env.VERCEL_GIT_COMMIT_SHA ?? null,
      entorno: process.env.VERCEL_ENV ?? null,
      rol: perfil?.role ?? null,
      clubId: perfil?.club_id ?? null,
      peticion: peticionEnCurso() ?? idPeticion(request),
    }),
  };

  const fila = {
    mensaje,
    ruta: (() => {
      const r = texto(cuerpo.ruta, 300);
      return r ? sinDatosPersonales(rutaSinParametros(r)) : null;
    })(),
    // El digest de Next es un identificador corto; lo manda un cliente sin sesión,
    // así que solo se aceptan letras, números y guiones.
    digest: (() => {
      const d = texto(cuerpo.digest, 100);
      return d && /^[A-Za-z0-9_-]+$/.test(d) ? d : null;
    })(),
    navegador: (request.headers.get("user-agent") ?? "").slice(0, 300),
    usuario_id: user?.id ?? null,
    ip_hash: ipHash,
  };
  let { error } = await admin.from("app_errores").insert({ ...fila, contexto });
  // Sin la columna (sql/post-junta-7/10 aún no aplicado): se guarda como antes.
  if (error && (error.code === "PGRST204" || error.code === "42703")) ({ error } = await admin.from("app_errores").insert(fila));
  if (error) {
    registrarError("errores: guardar", error);
    return NextResponse.json({ ok: false }, { status: 500 });
  }
  // Con la bandera de alertas: correo al admin si hay un pico (una vez por hora).
  await revisarPicoErrores(admin);
  return NextResponse.json({ ok: true });
});
