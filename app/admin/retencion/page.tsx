"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { bajaClientesActiva } from "@/lib/retencion";
import { RetencionAdmin } from "@/components/admin/retencion-admin";

// Admin: baja de clientes y plazos de conservación (docs/retencion.md).
// Detrás de NEXT_PUBLIC_BAJA_CLIENTES. La base exige que sea admin
// (cliente_baja, retencion_plazo_fijar, retencion_purgar); esta revisión de
// rol solo evita mostrarle la pantalla a otro.
export default function RetencionAdminPage() {
  const router = useRouter();
  const [listo, setListo] = useState(false);
  const activa = bajaClientesActiva();

  useEffect(() => {
    if (!activa) return;
    const supabase = createClient();
    (async () => {
      const {
        data: { user },
      } = await supabase.auth.getUser();
      if (!user) return router.replace("/admin/login");
      const { data: perfil } = await supabase.from("profiles").select("role").eq("id", user.id).maybeSingle();
      if (perfil?.role !== "admin") return router.replace("/admin/login");
      setListo(true);
    })();
  }, [activa, router]);

  if (!activa) {
    return (
      <div className="flex flex-1 items-center justify-center px-4 py-10">
        <p className="text-sm text-muted-foreground">Esta función está apagada.</p>
      </div>
    );
  }
  if (!listo) {
    return (
      <div className="flex flex-1 items-center justify-center px-4 py-10">
        <p className="text-sm text-muted-foreground">Cargando…</p>
      </div>
    );
  }

  return (
    <div className="flex flex-1 flex-col items-center px-4 py-8 sm:px-6">
      <div className="flex w-full max-w-3xl flex-col gap-6">
        <Link href="/admin" className="inline-flex min-h-10 w-fit items-center text-sm text-muted-foreground underline-offset-4 hover:underline">
          ← Panel admin
        </Link>
        <div className="flex flex-col gap-1">
          <h1 className="text-2xl font-semibold tracking-tight">Baja de clientes y plazos</h1>
          <p className="text-sm text-muted-foreground">
            Cuando un cliente pide que se borren sus datos: se quitan su nombre, teléfono y cuenta de todas partes. Los
            montos de caja, cuadres, comisiones y nómina se quedan para que todo siga cuadrando.
          </p>
        </div>
        <RetencionAdmin />
      </div>
    </div>
  );
}
