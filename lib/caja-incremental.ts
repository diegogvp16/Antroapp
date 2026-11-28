// Sincronización incremental de /staff/caja (bandera
// NEXT_PUBLIC_CAJA_INCREMENTAL, docs/caja-incremental.md). Reglas puras en
// lib/domain/caja-incremental.ts.
//
// Una revisión = UNA llamada a caja_cambios_noche con la marca de la
// anterior: trae solo lo que cambió y el control para comprobar. Baja todo
// otra vez (descarga completa de siempre, por PostgREST) si:
//   - es la primera vez o lo pidió el staff (botón Actualizar);
//   - cambió la noche operativa o apareció/cambió la noche de caja;
//   - el control no cuadra con lo que armó el teléfono;
//   - pasaron COMPLETA_CADA_MS desde la última completa (reloj monótono del
//     teléfono, solo para espaciar; las marcas son de la base).
// Si falla la red a media revisión no se aplica nada: la siguiente repite
// desde la misma marca (pedir de nuevo lo mismo no duplica: se reemplaza por id).
// Si la base no tiene la función (PGRST202), queda `noDisponible` y la caja
// vuelve a la revisión de siempre.
//
// El cliente de Supabase y el orden de las mesas se le pasan (no se importan):
// así la prueba (scripts/dev/probar-caja-incremental.mjs) corre este mismo
// archivo desde Node, con sesiones reales.

import type { SupabaseClient } from "@supabase/supabase-js";
import type { DatosCaja, MesaCaja, Producto, ReservaSentable } from "./domain/caja";
import {
  COMPLETA_CADA_MS,
  aplicarCambios,
  controlDe,
  crearSerie,
  diferenciasControl,
  idsSinNombre,
  type CambiosNoche,
  type ColumnasCaja,
  type Versiones,
} from "./domain/caja-incremental";

export interface CargaCompleta {
  fecha: string;
  datos: DatosCaja;
  versiones: Versiones;
}

export interface ResultadoSincronizacion {
  fecha: string;
  datos: DatosCaja;
  // false: nada cambió (la pantalla no se vuelve a pintar).
  cambio: boolean;
}

export interface EstadisticasCaja {
  revisiones: number;
  completas: number;
  incrementales: number;
  filas: number;
  desajustes: number;
  errores: number;
  // Últimos motivos de descarga completa (para pruebas y diagnóstico).
  motivos: string[];
}

export class SinRespuestaCaja extends Error {}

export interface OpcionesSincronizador {
  clubId: string;
  cliente: () => SupabaseClient;
  // La descarga completa de siempre, con versiones (cargarCaja de la página).
  cargarCompleta: (clubId: string) => Promise<CargaCompleta>;
  columnas: ColumnasCaja;
  ordenarMesas: (mesas: MesaCaja[]) => MesaCaja[];
  // Fase 2: catálogo (solo con la bandera) y sus columnas.
  conProductos: boolean;
  columnasProducto: string;
}

export class SincronizadorCaja {
  noDisponible = false;
  readonly estadisticas: EstadisticasCaja = { revisiones: 0, completas: 0, incrementales: 0, filas: 0, desajustes: 0, errores: 0, motivos: [] };
  private estado: {
    fecha: string;
    datos: DatosCaja;
    versiones: Versiones;
    marca: string;
    firmas: { mesas: string; reservas: string; productos: string | null };
    completaEn: number;
  } | null = null;
  private nombresPedidos = new Set<string>();
  private serie = crearSerie((completa: boolean) => this.correr(completa));
  private readonly clubId: string;
  private readonly o: OpcionesSincronizador;

  // Sin "parameter properties": Node (que corre la prueba) solo quita tipos.
  constructor(o: OpcionesSincronizador) {
    this.o = o;
    this.clubId = o.clubId;
  }

  get ocupado(): boolean {
    return this.serie.ocupada;
  }

  // Lo que la caja tiene armado (null antes de la primera carga).
  get datos(): DatosCaja | null {
    return this.estado?.datos ?? null;
  }

  sincronizar(completa: boolean): Promise<ResultadoSincronizacion> {
    return this.serie.pedir(completa);
  }

  private motivo(m: string) {
    this.estadisticas.motivos = [...this.estadisticas.motivos.slice(-9), m];
  }

  private async pedirCambios(desde: string | null): Promise<CambiosNoche> {
    const r = await this.o.cliente().rpc("caja_cambios_noche", { p_club_id: this.clubId, p_desde: desde });
    if (r.error) {
      if (r.error.code === "PGRST202") this.noDisponible = true;
      throw new Error(`Cambios: ${r.error.message}`);
    }
    if (!r.data || typeof r.data !== "object") throw new SinRespuestaCaja("Cambios: sin permiso de caja");
    return r.data as CambiosNoche;
  }

  private async correr(completa: boolean): Promise<ResultadoSincronizacion> {
    this.estadisticas.revisiones++;
    try {
      const e = this.estado;
      if (!e) return await this.completa("primera carga");
      if (completa) return await this.completa("pedida");
      if (performance.now() - e.completaEn > COMPLETA_CADA_MS) return await this.completa("respaldo periódico");

      const c = await this.pedirCambios(e.marca);
      if (c.fecha !== e.fecha) return await this.completa("cambio de noche operativa");
      if ((c.noche?.id ?? null) !== (e.datos.noche?.id ?? null)) return await this.completa("cambio de noche de caja");

      const aplicado = aplicarCambios(e.datos, e.versiones, c, this.o.columnas);
      let datos = aplicado.datos;
      if (c.control) {
        const diferencias = diferenciasControl(controlDe(datos, aplicado.versiones), c.control);
        if (diferencias.length) {
          this.estadisticas.desajustes++;
          return await this.completa(`control: ${diferencias.join("; ")}`);
        }
      }

      // Mesas, reservas por sentar y catálogo: se leen (con RLS) solo si su
      // firma cambió. Si una de estas lecturas falla, no se aplica nada.
      const supabase = this.o.cliente();
      const [mesas, reservas, productos] = await Promise.all([
        c.firma_mesas !== e.firmas.mesas ? this.leerMesas() : null,
        c.firma_reservas !== e.firmas.reservas ? this.leerReservas(c.fecha) : null,
        this.o.conProductos && c.firma_productos !== e.firmas.productos ? this.leerProductos() : null,
      ]);
      if (mesas) datos = { ...datos, mesas };
      if (reservas) datos = { ...datos, reservasSentables: reservas };
      if (productos) datos = { ...datos, productos };

      const faltan = idsSinNombre(datos, this.nombresPedidos);
      if (faltan.length) {
        const r = await supabase.from("profiles").select("id, nombre").in("id", faltan);
        if (r.error) throw new Error(`Nombres: ${r.error.message}`);
        const nombres = { ...datos.nombres };
        for (const p of (r.data ?? []) as { id: string; nombre: string }[]) nombres[p.id] = p.nombre;
        datos = { ...datos, nombres };
        // Los que no se pueden leer no se vuelven a pedir en cada revisión.
        faltan.forEach((id) => this.nombresPedidos.add(id));
      }

      const cambio =
        aplicado.filas > 0 ||
        !!mesas ||
        !!reservas ||
        !!productos ||
        faltan.length > 0 ||
        JSON.stringify(c.noche) !== JSON.stringify(e.datos.noche);
      this.estado = {
        ...e,
        datos: cambio ? datos : e.datos,
        versiones: aplicado.versiones,
        marca: c.marca,
        firmas: { mesas: c.firma_mesas, reservas: c.firma_reservas, productos: c.firma_productos },
      };
      this.estadisticas.incrementales++;
      this.estadisticas.filas += aplicado.filas;
      return { fecha: e.fecha, datos: this.estado.datos, cambio };
    } catch (err) {
      this.estadisticas.errores++;
      throw err;
    }
  }

  // La marca se toma ANTES de la descarga: lo que cambie mientras se baja
  // no era visible en esa foto y llega en la siguiente revisión.
  private async completa(motivo: string): Promise<ResultadoSincronizacion> {
    this.motivo(motivo);
    const c = await this.pedirCambios(null);
    const carga = await this.o.cargarCompleta(this.clubId);
    this.estado = {
      fecha: carga.fecha,
      datos: carga.datos,
      versiones: carga.versiones,
      marca: c.marca,
      firmas: { mesas: c.firma_mesas, reservas: c.firma_reservas, productos: c.firma_productos },
      completaEn: performance.now(),
    };
    this.nombresPedidos = new Set();
    this.estadisticas.completas++;
    return { fecha: carga.fecha, datos: carga.datos, cambio: true };
  }

  private async leerMesas(): Promise<MesaCaja[]> {
    const r = await this.o.cliente().from("club_tables").select("id, numero, capacidad").eq("club_id", this.clubId);
    if (r.error) throw new Error(`Mesas: ${r.error.message}`);
    return this.o.ordenarMesas((r.data ?? []) as MesaCaja[]);
  }

  // Solo las reservas con entrada que aún no tienen cuenta (anti-join en la
  // base): son pocas, no las ~500 de la noche.
  private async leerReservas(fecha: string): Promise<ReservaSentable[]> {
    const r = await this.o.cliente()
      .from("reservations")
      .select("id, cliente_nombre, personas, source, rp_id, mesa_cuentas(id)")
      .eq("club_id", this.clubId)
      .eq("fecha", fecha)
      .or("status.eq.usada,puerta_estado.eq.entro")
      .is("mesa_cuentas", null)
      .order("cliente_nombre", { ascending: true })
      .order("id");
    if (r.error) throw new Error(`Reservas: ${r.error.message}`);
    return ((r.data ?? []) as (ReservaSentable & { mesa_cuentas?: unknown })[]).map((x) => {
      const copia = { ...x };
      delete copia.mesa_cuentas;
      return copia;
    });
  }

  private async leerProductos(): Promise<Producto[]> {
    const r = await this.o.cliente()
      .from("productos")
      .select(this.o.columnasProducto)
      .eq("club_id", this.clubId)
      .eq("activo", true)
      .order("nombre");
    if (r.error) throw new Error(`Productos: ${r.error.message}`);
    return (r.data ?? []) as unknown as Producto[];
  }
}
