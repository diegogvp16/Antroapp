// Caja incremental (bandera NEXT_PUBLIC_CAJA_INCREMENTAL, docs/caja-incremental.md).
//
// Reglas puras, sin React ni Supabase (se prueban también desde Node:
// scripts/dev/probar-caja-incremental.mjs las importa tal cual). Solo
// importa tipos.
//
// La base (caja_cambios_noche, sql/post-junta-6/10-caja-incremental.sql)
// entrega las filas de caja que cambiaron después de la marca que pide el
// teléfono, una marca nueva y un control (filas y suma de versiones por
// tabla, y los montos vigentes), todo de la misma foto. La marca es esa
// foto (pg_snapshot), no una hora: no depende del reloj del teléfono ni del
// orden en que terminan las transacciones. El teléfono:
//   1. reemplaza por id lo que llegó (un UPDATE —anular, cerrar, reabrir,
//      cuadrar— llega como la fila completa con su versión nueva);
//   2. vuelve a ordenar igual que la descarga completa;
//   3. compara su propio control con el de la base. Si algo no cuadra
//      (una fila de menos, una versión vieja, un centavo) baja todo otra vez.
import type { CajaNoche, DatosCaja } from "./caja";

// Apagada (o sin la variable) = la caja revisa como siempre (firma + todo).
export const CAJA_INCREMENTAL = process.env.NEXT_PUBLIC_CAJA_INCREMENTAL === "1";

// Además del control, una descarga completa de respaldo cada tanto (con la
// pantalla a la vista): cubre lo que el control no ve, como el nombre de un
// RP que se cambió. Ver docs/caja-incremental.md.
export const COMPLETA_CADA_MS = 30 * 60_000;

export const TABLAS_CAJA = ["sesiones", "cuentas", "consumos", "pagos", "cuadres"] as const;
export type TablaCaja = (typeof TABLAS_CAJA)[number];

// version_tx de cada fila por id (0 = fila anterior al SQL, sin versión).
export type Versiones = Record<TablaCaja, Map<string, number>>;
export type ColumnasCaja = Record<TablaCaja, string[]>;
type Fila = Record<string, unknown> & { id: string };

export interface ControlCaja {
  sesiones: [number, number];
  cuentas: [number, number];
  consumos: [number, number];
  pagos: [number, number];
  cuadres: [number, number];
  consumo_vigente: number;
  cobrado_vigente: number;
}

export interface CambiosNoche {
  // Foto de la base (texto de pg_snapshot): se devuelve tal cual en la siguiente.
  marca: string;
  fecha: string;
  noche: CajaNoche | null;
  firma_mesas: string;
  firma_reservas: string;
  firma_productos: string | null;
  control?: ControlCaja;
  sesiones?: Fila[];
  cuentas?: Fila[];
  consumos?: Fila[];
  pagos?: Fila[];
  cuadres?: Fila[];
}

export const versionesVacias = (): Versiones => ({
  sesiones: new Map(),
  cuentas: new Map(),
  consumos: new Map(),
  pagos: new Map(),
  cuadres: new Map(),
});

// "a, b, c" (las columnas del select) → ["a", "b", "c"].
export const listaColumnas = (columnas: string): string[] =>
  columnas
    .split(",")
    .map((c) => c.trim())
    .filter(Boolean);

const aNumero = (v: unknown): number => (v === null || v === undefined ? 0 : Number(v));

// Quita version_tx de las filas (la pantalla no la usa) y la guarda aparte.
export function separarVersiones<T extends { id: string }>(filas: (T & { version_tx?: unknown })[]): {
  filas: T[];
  versiones: Map<string, number>;
} {
  const versiones = new Map<string, number>();
  const limpias = filas.map((f) => {
    const copia = { ...f };
    versiones.set(f.id, aNumero(copia.version_tx));
    delete copia.version_tx;
    return copia as T;
  });
  return { filas: limpias, versiones };
}

// Mismo orden que la descarga completa (PostgREST: .order(...).order("id")).
// Las fechas vienen en ISO con el mismo desfase (+00:00): compararlas como
// texto da el orden cronológico, y el uuid como texto es el orden de Postgres.
const cmp = (a: unknown, b: unknown) => {
  const x = String(a ?? "");
  const y = String(b ?? "");
  return x < y ? -1 : x > y ? 1 : 0;
};
const ORDEN: Record<TablaCaja, string | null> = {
  sesiones: "abierta_en",
  cuentas: "creada_en",
  consumos: "registrado_en",
  pagos: "registrado_en",
  cuadres: null,
};
function ordenar<T extends { id: string }>(tabla: TablaCaja, filas: T[]): T[] {
  const campo = ORDEN[tabla];
  return filas.sort((a, b) => {
    if (campo) {
      const c = cmp((a as Record<string, unknown>)[campo], (b as Record<string, unknown>)[campo]);
      if (c !== 0) return c;
    }
    return cmp(a.id, b.id);
  });
}

function elegir(fila: Fila, columnas: string[]): Fila {
  const out: Record<string, unknown> = {};
  for (const c of columnas) out[c] = c in fila ? fila[c] : null;
  return out as Fila;
}

// Aplica las filas que llegaron. No modifica lo que recibe: devuelve copias.
export function aplicarCambios(
  datos: DatosCaja,
  versiones: Versiones,
  cambios: CambiosNoche,
  columnas: ColumnasCaja,
): { datos: DatosCaja; versiones: Versiones; filas: number } {
  const nuevo: DatosCaja = { ...datos, noche: cambios.noche };
  const nuevas = versionesVacias();
  let filas = 0;
  for (const t of TABLAS_CAJA) {
    const llegaron = cambios[t] ?? [];
    nuevas[t] = new Map(versiones[t]);
    if (!llegaron.length) continue;
    filas += llegaron.length;
    const porId = new Map<string, Fila>((datos[t] as unknown as Fila[]).map((f) => [f.id, f]));
    for (const f of llegaron) {
      porId.set(f.id, elegir(f, columnas[t]));
      nuevas[t].set(f.id, aNumero(f.version_tx));
    }
    (nuevo as unknown as Record<TablaCaja, Fila[]>)[t] = ordenar(t, Array.from(porId.values()));
  }
  return { datos: nuevo, versiones: nuevas, filas };
}

// El control que el teléfono arma con lo que tiene (mismo cálculo que la base).
export function controlDe(datos: DatosCaja, versiones: Versiones): ControlCaja {
  const par = (t: TablaCaja): [number, number] => {
    let suma = 0;
    for (const f of datos[t] as { id: string }[]) suma += versiones[t].get(f.id) ?? 0;
    return [datos[t].length, suma];
  };
  return {
    sesiones: par("sesiones"),
    cuentas: par("cuentas"),
    consumos: par("consumos"),
    pagos: par("pagos"),
    cuadres: par("cuadres"),
    consumo_vigente: datos.consumos.reduce((s, c) => s + (c.anulado ? 0 : Number(c.monto_centavos)), 0),
    cobrado_vigente: datos.pagos.reduce((s, p) => s + (p.anulado ? 0 : Number(p.monto_centavos)), 0),
  };
}

// Lista de lo que no cuadra (vacía si todo cuadra).
export function diferenciasControl(telefono: ControlCaja, base: ControlCaja): string[] {
  const out: string[] = [];
  for (const t of TABLAS_CAJA) {
    const [n, v] = telefono[t];
    const [bn, bv] = base[t].map(Number);
    if (n !== bn) out.push(`${t}: ${n} filas en el teléfono, ${bn} en la base`);
    else if (v !== bv) out.push(`${t}: versiones distintas`);
  }
  if (telefono.consumo_vigente !== Number(base.consumo_vigente)) out.push("consumo vigente distinto");
  if (telefono.cobrado_vigente !== Number(base.cobrado_vigente)) out.push("cobrado vigente distinto");
  return out;
}

// Ids de personas que la caja nombra (mismo criterio que la descarga
// completa) y que todavía no tienen nombre.
export function idsSinNombre(datos: DatosCaja, yaPedidos: Set<string>): string[] {
  const ids = new Set<string>();
  const agregar = (id: string | null | undefined) => {
    if (id && !(id in datos.nombres) && !yaPedidos.has(id)) ids.add(id);
  };
  datos.cuentas.forEach((c) => agregar(c.rp_id));
  datos.reservasSentables.forEach((r) => agregar(r.rp_id));
  datos.sesiones.forEach((s) => {
    agregar(s.abierta_por);
    agregar(s.cuadrada_por);
  });
  [...datos.consumos, ...datos.pagos].forEach((k) => {
    agregar(k.registrado_por);
    agregar(k.anulado_por);
  });
  datos.cuadres.forEach((c) => agregar(c.hecho_por));
  return Array.from(ids);
}

// Corre una sincronización a la vez. Si piden otra mientras corre, se junta
// en UNA siguiente (completa si alguna lo pidió) y todos esperan esa: así
// "volver a leer después de guardar" siempre ve lo guardado.
export function crearSerie<R>(correr: (completa: boolean) => Promise<R>) {
  let enCurso: Promise<R> | null = null;
  let siguiente: { completa: boolean; promesa: Promise<R> } | null = null;
  const lanzar = (completa: boolean): Promise<R> => {
    const p = correr(completa).finally(() => {
      if (enCurso === p) enCurso = null;
    });
    enCurso = p;
    return p;
  };
  return {
    get ocupada() {
      return enCurso !== null;
    },
    pedir(completa: boolean): Promise<R> {
      if (!enCurso) return lanzar(completa);
      if (siguiente) {
        siguiente.completa ||= completa;
        return siguiente.promesa;
      }
      const s: { completa: boolean; promesa: Promise<R> } = { completa, promesa: Promise.resolve() as unknown as Promise<R> };
      s.promesa = enCurso
        .catch(() => undefined)
        .then(() => {
          siguiente = null;
          return lanzar(s.completa);
        });
      siguiente = s;
      return s.promesa;
    },
  };
}
