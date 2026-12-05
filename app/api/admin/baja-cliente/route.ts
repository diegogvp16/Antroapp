import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { clienteServicio, hashesTexto } from "@/lib/supabase/servicio";
import { registrarError, conPeticion } from "@/lib/log";
import { tieneContrasenaTemporal } from "@/lib/contrasena-temporal";
import { bajaClientesActiva, leerSolicitudBaja } from "@/lib/retencion";

// Baja de un cliente (derecho de cancelación u oposición), detrás de
// NEXT_PUBLIC_BAJA_CLIENTES. Con la bandera apagada responde 404.
//
// Quién: solo el admin. Se revisa aquí (sesión por cookie y rol leído en el
// servidor) y otra vez en la base: cliente_baja() se llama CON LA SESIÓN DEL
// ADMIN, no con la service role, así que la autorización real es la de la
// función (sql/post-junta-6/40-retencion.sql). La función anonimiza al
// cliente, borra su cuenta de Auth y deja registro sin sus datos.
//
// La ruta además calcula las huellas del correo con la MISMA función que el
// login (hashesTexto: la actual y, en un cambio de pimienta, la anterior)
// para borrar sus intentos de inicio de sesión.
//
// Cuerpo: { correo?, telefono?, referencia?, simular (por defecto true),
//           conservar_bloqueos? }

export const POST = conPeticion(async function post(request: Request) {
  if (!bajaClientesActiva()) return NextResponse.json({ error: "No disponible." }, { status: 404 });
  try {
    const supabase = await createClient();
    const {
      data: { user },
    } = await supabase.auth.getUser();
    if (!user) return NextResponse.json({ error: "Necesitas iniciar sesión." }, { status: 401 });

    const { data: quienLlama, error: errorPerfil } = await clienteServicio()
      .from("profiles")
      .select("role, activo")
      .eq("id", user.id)
      .maybeSingle();
    if (errorPerfil || !quienLlama || quienLlama.role !== "admin" || quienLlama.activo === false || tieneContrasenaTemporal(user)) {
      return NextResponse.json({ error: "Solo AntroApp puede dar de baja a un cliente." }, { status: 403 });
    }

    const solicitud = leerSolicitudBaja(await request.json().catch(() => null));
    if (typeof solicitud === "string") return NextResponse.json({ error: solicitud }, { status: 400 });

    const { data, error } = await supabase.rpc("cliente_baja", {
      p_correo: solicitud.correo,
      p_telefono: solicitud.telefono,
      p_correo_hashes: solicitud.correo ? hashesTexto(solicitud.correo) : null,
      p_referencia: solicitud.referencia,
      p_simular: solicitud.simular,
      p_conservar_bloqueos: solicitud.conservarBloqueos,
    });
    if (error) {
      // Avisos de la función (P0001): se muestran tal cual. Lo demás, genérico.
      if (error.code === "P0001") return NextResponse.json({ error: error.message }, { status: 400 });
      if (error.code === "PGRST202") {
        return NextResponse.json({ error: "La baja de clientes todavía no está disponible." }, { status: 503 });
      }
      registrarError("baja-cliente: rpc", error);
      return NextResponse.json({ error: "No se pudo completar la baja." }, { status: 500 });
    }
    return NextResponse.json({ resultado: data });
  } catch (err) {
    registrarError("baja-cliente: inesperado", err);
    return NextResponse.json({ error: "Error inesperado del servidor." }, { status: 500 });
  }
});
