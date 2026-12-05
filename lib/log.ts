// Registro de errores en el servidor SIN datos personales: solo etiqueta,
// código y tipo. El mensaje de un error de la base o de Auth puede traer
// valores (por ejemplo "Key (email)=(…) already exists"), así que no se
// imprime. Los logs de Vercel los ve cualquiera con acceso al proyecto.
//
// Identificador de petición: las rutas de app/api se envuelven con
// conPeticion(); todo lo que se registre mientras atienden esa petición
// (también desde lib/, p. ej. los correos) sale con el mismo `peticion`. Es el
// x-vercel-id de la petición, el mismo que muestra Vercel → Logs, así que
// buscarlo ahí encuentra la petición completa (docs/operacion.md).
import "server-only";
import { AsyncLocalStorage } from "node:async_hooks";

const peticionActual = new AsyncLocalStorage<string>();

// x-vercel-id solo si tiene forma de id (lo pone Vercel, pero en local lo
// podría mandar cualquiera); si no, uno corto al azar.
export function idPeticion(request: Request): string {
  const v = request.headers.get("x-vercel-id");
  return v && /^[A-Za-z0-9:_-]{1,120}$/.test(v) ? v : `local-${crypto.randomUUID().slice(0, 8)}`;
}

// Envuelve una ruta (GET, POST…) para que sus registros lleven el id.
export function conPeticion<C extends unknown[], R>(manejar: (request: Request, ...resto: C) => Promise<R>) {
  return (request: Request, ...resto: C): Promise<R> => peticionActual.run(idPeticion(request), () => manejar(request, ...resto));
}

type Dato = string | number | boolean | null;

// Error de la base, de Auth o inesperado: solo código, estado y tipo.
export function registrarError(etiqueta: string, error: unknown): void {
  const e = (typeof error === "object" && error !== null ? error : {}) as { code?: unknown; status?: unknown; name?: unknown };
  console.error(etiqueta, {
    peticion: peticionActual.getStore() ?? null,
    codigo: typeof e.code === "string" || typeof e.code === "number" ? e.code : null,
    estado: typeof e.status === "number" ? e.status : null,
    tipo: typeof e.name === "string" ? e.name : typeof error,
  });
}

// Aviso con datos que ya se revisaron (ids internos, conteos, códigos): nada
// que venga escrito por una persona.
export function registrarAviso(etiqueta: string, datos: Record<string, Dato> = {}): void {
  console.error(etiqueta, { peticion: peticionActual.getStore() ?? null, ...datos });
}

// Id de la petición en curso (el mismo que sale en los registros), o null
// fuera de una ruta envuelta con conPeticion().
export function peticionEnCurso(): string | null {
  return peticionActual.getStore() ?? null;
}
