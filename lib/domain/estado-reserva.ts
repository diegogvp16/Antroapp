// Texto de cada estado de una reserva (reservations.status), igual en todas
// las pantallas. Puro, sin imports.

export type EstadoReserva = "pendiente" | "confirmada" | "usada";

export const ETIQUETA_ESTADO_RESERVA: Record<EstadoReserva, string> = {
  pendiente: "Pendiente",
  confirmada: "Confirmada",
  usada: "Usada",
};
