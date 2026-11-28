"use client";

import { useCallback, useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { mensajeParaUsuario } from "@/lib/errores-base";
import { CONTEOS_BAJA, PLAZO_MAX_DIAS, PLAZO_MIN_DIAS, TIPOS_RETENCION } from "@/lib/retencion";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

// Admin: baja de un cliente (POST /api/admin/baja-cliente → cliente_baja) y
// plazos de conservación (retencion_plazos, retencion_plazo_fijar,
// retencion_purgar en vista previa). sql/post-junta-6/40-retencion.sql.

type Conteos = Record<string, number | boolean | string | null>;
interface Plazo {
  tipo: string;
  dias: number | null;
  accion: "borrar" | "anonimizar";
  descripcion: string;
}
interface Baja {
  id: string;
  hecho_en: string;
  referencia: string | null;
  por_cuenta: boolean;
  por_telefono: boolean;
  cuenta_borrada: boolean;
  resultado: Conteos;
}

const fecha = new Intl.DateTimeFormat("es-MX", { dateStyle: "medium", timeStyle: "short", timeZone: "America/Mexico_City" });

function TablaConteos({ datos }: { datos: Conteos }) {
  return (
    <dl className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1 text-sm">
      {CONTEOS_BAJA.map((c) => (
        <div key={c.clave} className="contents">
          <dt className="text-muted-foreground">{c.etiqueta}</dt>
          <dd className="text-right tabular-nums">{String(datos[c.clave] ?? 0)}</dd>
        </div>
      ))}
    </dl>
  );
}

function BajaCliente({ onHecha }: { onHecha: () => void }) {
  const [correo, setCorreo] = useState("");
  const [telefono, setTelefono] = useState("");
  const [referencia, setReferencia] = useState("");
  const [conservar, setConservar] = useState(false);
  const [vista, setVista] = useState<Conteos | null>(null);
  const [confirmar, setConfirmar] = useState("");
  const [resultado, setResultado] = useState<Conteos | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);

  async function llamar(simular: boolean): Promise<Conteos | null> {
    setOcupado(true);
    setError(null);
    try {
      const r = await fetch("/api/admin/baja-cliente", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ correo, telefono, referencia, simular, conservar_bloqueos: conservar }),
      });
      const j = (await r.json().catch(() => ({}))) as { resultado?: Conteos; error?: string };
      if (!r.ok || !j.resultado) {
        setError(j.error ?? "No se pudo completar. Intenta de nuevo.");
        return null;
      }
      return j.resultado;
    } catch {
      setError("No hubo conexión con el servidor. Revisa la señal e intenta de nuevo.");
      return null;
    } finally {
      setOcupado(false);
    }
  }

  async function revisar() {
    setResultado(null);
    setConfirmar("");
    setVista(await llamar(true));
  }

  async function darDeBaja() {
    const r = await llamar(false);
    if (!r) return;
    setResultado(r);
    setVista(null);
    setConfirmar("");
    onHecha();
  }

  // Cambiar algo después de la vista previa obliga a revisar de nuevo.
  function cambio<T>(fijar: (v: T) => void) {
    return (v: T) => {
      fijar(v);
      setVista(null);
      setConfirmar("");
    };
  }

  return (
    <Card>
      <CardContent className="flex flex-col gap-4">
        <div className="flex flex-col gap-1">
          <h2 className="text-lg font-semibold">Dar de baja a un cliente</h2>
          <p className="text-sm text-muted-foreground">
            Antes, confirma que quien lo pide es el titular de la cuenta o del teléfono. El teléfono abarca las reservas
            hechas sin cuenta con ese número.
          </p>
        </div>
        <div className="grid gap-3 sm:grid-cols-2">
          <div className="flex flex-col gap-1.5">
            <Label htmlFor="baja-correo">Correo de su cuenta</Label>
            <Input id="baja-correo" type="email" autoComplete="off" className="h-10" value={correo}
              onChange={(e) => cambio(setCorreo)(e.target.value)} />
          </div>
          <div className="flex flex-col gap-1.5">
            <Label htmlFor="baja-telefono">Teléfono (reservas sin cuenta, lista negra)</Label>
            <Input id="baja-telefono" inputMode="tel" autoComplete="off" className="h-10" value={telefono}
              onChange={(e) => cambio(setTelefono)(e.target.value)} />
          </div>
          <div className="flex flex-col gap-1.5 sm:col-span-2">
            <Label htmlFor="baja-folio">Folio de la solicitud (opcional, sin datos de la persona)</Label>
            <Input id="baja-folio" autoComplete="off" maxLength={80} className="h-10" value={referencia}
              onChange={(e) => cambio(setReferencia)(e.target.value)} />
          </div>
        </div>
        <label className="flex min-h-10 items-start gap-2 text-sm">
          <input type="checkbox" className="mt-1 size-4" checked={conservar}
            onChange={(e) => cambio(setConservar)(e.target.checked)} />
          <span>
            Conservar sus bloqueos abiertos de lista negra (solo el teléfono, sin nombre ni motivo). Sin marcar, los
            bloqueos se cierran y se anonimizan.
          </span>
        </label>
        <Button className="h-10 self-start" disabled={ocupado || (!correo.trim() && !telefono.trim())} onClick={revisar}>
          {ocupado && !vista ? "Revisando…" : "Revisar qué se borra"}
        </Button>

        {error && (
          <p role="alert" className="text-sm text-status-err">
            {error}
          </p>
        )}

        {vista && (
          <div className="flex flex-col gap-3 rounded-lg border border-border p-3">
            {typeof vista.telefono_perfil === "string" && vista.telefono_perfil_incluido !== true && (
              <p className="text-sm text-status-warn">
                Su perfil tiene el teléfono {vista.telefono_perfil}. Si también es suyo, escríbelo arriba para incluir sus
                reservas sin cuenta y su lista negra.
              </p>
            )}
            <p className="text-sm">
              {vista.cuenta ? (
                <>
                  Cuenta encontrada{vista.nombre ? <>: <strong>{String(vista.nombre)}</strong></> : null}. Se borrará.
                </>
              ) : (
                "No hay cuenta con ese correo."
              )}
            </p>
            <TablaConteos datos={vista} />
            {Number(vista.mesa_cuentas) > 0 && (
              <p className="text-sm text-status-warn">
                El nombre en {String(vista.mesa_cuentas)} cuenta(s) de mesa no se puede quitar: la caja no se modifica.
                Queda como pendiente.
              </p>
            )}
            {Number(vista.reservas_futuras) > 0 && (
              <p className="text-sm text-status-warn">
                Tiene reservas de hoy en adelante: su boleto dejará de servir.
              </p>
            )}
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="baja-confirmar">Escribe BAJA para confirmar</Label>
              <Input id="baja-confirmar" autoComplete="off" className="h-10 sm:w-48" value={confirmar}
                onChange={(e) => setConfirmar(e.target.value)} />
            </div>
            <Button variant="destructive" className="h-10 self-start" disabled={ocupado || confirmar.trim() !== "BAJA"}
              onClick={darDeBaja}>
              {ocupado ? "Dando de baja…" : "Dar de baja"}
            </Button>
          </div>
        )}

        {resultado && (
          <div role="status" className="flex flex-col gap-2 rounded-lg border border-border p-3">
            <p className="text-sm font-medium">
              {resultado.sin_datos
                ? "No quedaba nada de esa persona: no se cambió nada."
                : resultado.cuenta_borrada
                  ? "Listo: datos anonimizados y cuenta borrada."
                  : "Listo: datos anonimizados."}
            </p>
            {typeof resultado.cuenta_motivo === "string" && <p className="text-sm text-status-warn">{resultado.cuenta_motivo}</p>}
            {Number(resultado.mesa_cuentas_pendientes) > 0 && (
              <p className="text-sm text-status-warn">
                Quedan {String(resultado.mesa_cuentas_pendientes)} cuenta(s) de mesa con su nombre (candado de caja).
              </p>
            )}
            <TablaConteos datos={resultado} />
          </div>
        )}
      </CardContent>
    </Card>
  );
}

function Plazos() {
  const [plazos, setPlazos] = useState<Plazo[] | null>(null);
  const [borrador, setBorrador] = useState<Record<string, string>>({});
  const [vista, setVista] = useState<Record<string, { filas: number; tope: boolean }> | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState<string | null>(null);

  const cargar = useCallback(async () => {
    const { data, error: e } = await createClient().from("retencion_plazos").select("tipo, dias, accion, descripcion").order("tipo");
    if (e) {
      setError(mensajeParaUsuario(e));
      setPlazos([]);
      return;
    }
    const filas = (data ?? []) as Plazo[];
    setPlazos(filas);
    setBorrador(Object.fromEntries(filas.map((p) => [p.tipo, p.dias == null ? "" : String(p.dias)])));
  }, []);

  useEffect(() => {
    void cargar();
  }, [cargar]);

  async function guardar(p: Plazo) {
    const texto = (borrador[p.tipo] ?? "").trim();
    const dias = texto === "" ? null : Number(texto);
    if (dias !== null && (!Number.isInteger(dias) || dias < PLAZO_MIN_DIAS || dias > PLAZO_MAX_DIAS)) {
      setError(`El plazo va de ${PLAZO_MIN_DIAS} a ${PLAZO_MAX_DIAS} días, o vacío para no borrar.`);
      return;
    }
    setOcupado(p.tipo);
    setError(null);
    setAviso(null);
    const { error: e } = await createClient().rpc("retencion_plazo_fijar", { p_tipo: p.tipo, p_dias: dias });
    setOcupado(null);
    if (e) return setError(mensajeParaUsuario(e));
    setVista(null);
    setAviso(`${TIPOS_RETENCION[p.tipo] ?? p.tipo}: ${dias == null ? "sin plazo (no se borra)" : `${dias} días`}.`);
    await cargar();
  }

  async function vistaPrevia() {
    setOcupado("vista");
    setError(null);
    const { data, error: e } = await createClient().rpc("retencion_purgar", { p_simular: true });
    setOcupado(null);
    if (e) return setError(mensajeParaUsuario(e));
    setVista(((data as { tipos?: Record<string, { filas: number; tope: boolean }> } | null)?.tipos) ?? {});
  }

  return (
    <Card>
      <CardContent className="flex flex-col gap-4">
        <div className="flex flex-col gap-1">
          <h2 className="text-lg font-semibold">Plazos de conservación</h2>
          <p className="text-sm text-muted-foreground">
            Vacío = no se borra nunca (así vienen todos). La tarea diaria solo corre con RETENCION_ACTIVA encendida en
            el servidor. Los plazos reales los decide Diego con el abogado.
          </p>
        </div>
        {error && (
          <p role="alert" className="text-sm text-status-err">
            {error}
          </p>
        )}
        {aviso && (
          <p role="status" className="text-sm text-muted-foreground">
            {aviso}
          </p>
        )}
        {plazos === null ? (
          <p className="text-sm text-muted-foreground">Cargando…</p>
        ) : (
          <ul className="flex flex-col gap-3">
            {plazos.map((p) => (
              <li key={p.tipo} className="flex flex-col gap-2 border-b border-border pb-3 last:border-0 sm:flex-row sm:items-end">
                <div className="flex flex-1 flex-col gap-0.5">
                  <Label htmlFor={`plazo-${p.tipo}`}>{TIPOS_RETENCION[p.tipo] ?? p.tipo}</Label>
                  <p className="text-xs text-muted-foreground">
                    {p.descripcion} ({p.accion === "borrar" ? "se borra" : "se anonimiza"})
                  </p>
                  {vista && p.tipo in vista && (
                    <p className="text-xs">
                      Hoy se {p.accion === "borrar" ? "borrarían" : "anonimizarían"} {vista[p.tipo].filas}
                      {vista[p.tipo].tope ? " (o más: hay tope por corrida)" : ""}.
                    </p>
                  )}
                </div>
                <div className="flex items-center gap-2">
                  <Input id={`plazo-${p.tipo}`} inputMode="numeric" placeholder="Sin plazo" className="h-10 w-28"
                    value={borrador[p.tipo] ?? ""}
                    onChange={(e) => setBorrador((b) => ({ ...b, [p.tipo]: e.target.value }))} />
                  <span className="text-sm text-muted-foreground">días</span>
                  <Button variant="outline" className="h-10" disabled={ocupado !== null} onClick={() => guardar(p)}>
                    {ocupado === p.tipo ? "Guardando…" : "Guardar"}
                  </Button>
                </div>
              </li>
            ))}
          </ul>
        )}
        <Button variant="outline" className="h-10 self-start" disabled={ocupado !== null} onClick={vistaPrevia}>
          {ocupado === "vista" ? "Calculando…" : "Vista previa de la purga"}
        </Button>
        {vista && Object.keys(vista).length === 0 && (
          <p className="text-sm text-muted-foreground">Ningún tipo tiene plazo: la purga no tocaría nada.</p>
        )}
      </CardContent>
    </Card>
  );
}

function UltimasBajas({ version }: { version: number }) {
  const [filas, setFilas] = useState<Baja[] | null>(null);

  useEffect(() => {
    void (async () => {
      const { data } = await createClient()
        .from("cliente_bajas")
        .select("id, hecho_en, referencia, por_cuenta, por_telefono, cuenta_borrada, resultado")
        .order("hecho_en", { ascending: false })
        .limit(20);
      setFilas((data ?? []) as Baja[]);
    })();
  }, [version]);

  if (!filas || filas.length === 0) return null;
  return (
    <Card>
      <CardContent className="flex flex-col gap-3">
        <h2 className="text-lg font-semibold">Últimas bajas</h2>
        <ul className="flex flex-col gap-2 text-sm">
          {filas.map((b) => (
            <li key={b.id} className="flex flex-col border-b border-border pb-2 last:border-0">
              <span>
                {fecha.format(new Date(b.hecho_en))}
                {b.referencia ? ` · folio ${b.referencia}` : ""}
              </span>
              <span className="text-muted-foreground">
                {[b.por_cuenta && "por cuenta", b.por_telefono && "por teléfono"].filter(Boolean).join(" y ")} ·{" "}
                {String(b.resultado.reservas ?? 0)} reservas · {b.cuenta_borrada ? "cuenta borrada" : "sin cuenta borrada"}
              </span>
            </li>
          ))}
        </ul>
      </CardContent>
    </Card>
  );
}

export function RetencionAdmin() {
  const [version, setVersion] = useState(0);
  return (
    <div className="flex flex-col gap-6">
      <BajaCliente onHecha={() => setVersion((v) => v + 1)} />
      <UltimasBajas version={version} />
      <Plazos />
    </div>
  );
}
