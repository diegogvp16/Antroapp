# Camino al piloto: pases 2, 3 y 4, y lo que falta decidir

> Para Diego. Estado al 28/11/2026. Producción tiene el **pase 1** (y el
> arreglo del perfil); nada más.
> - El paso a paso de cada pase está en su runbook. Este documento solo dice
>   el orden, qué se revisa entre uno y otro, y quién debe qué.
> - Nada de esto se ha ejecutado. Cada pase lo pide Diego de forma explícita.

| Pase | Runbook | Rama a mergear | Pegadas | Tiempo | ¿Hace falta para el piloto? |
|---|---|---|---|---|---|
| 2 | `docs/pase-2.md` | `post-junta-2` | 54 | ≈ 2 h 30 min | **Sí**: cierre de la noche, invitaciones, importar mesas y RPs, baja de personal, topes de reservas sin cuenta y huecos que hoy existen en producción |
| 3 | `docs/pase-3.md` | `post-junta-3` | 13 | ≈ 1 h 20 min | No. Funciones por antro (todo apagado) y el T12b (índices de carga), que conviene para un club grande |
| 4 | `docs/pase-4.md` | `post-junta-6` | 4 | ≈ 50 min | No, salvo que se quiera la caja incremental en el piloto |

Las tres ramas ya están en GitHub y cada una contiene a la anterior
(`post-junta-2` ⊂ `post-junta-3` ⊂ `post-junta-6`). `post-junta-6` también
trae lo de la noche 5 (`post-junta-4`). `docs/pase-2.md` todavía dice que
`post-junta-2` no está en GitHub: ya está (`6daa21b`, el mismo que la rama
local).

## 0. Antes del pase 2

| Qué | Quién | Dónde |
|---|---|---|
| Confirmar en Supabase → Database → Backups el respaldo del día, y qué incluye el plan (PITR, «Restore to new project») | Diego | `docs/recuperacion.md`, «Por confirmar» |
| Primer respaldo propio de la base: `RESPALDO_CLAVE=<frase> node scripts/respaldar-base.mjs --produccion`. Guardar la frase en el gestor de contraseñas | Diego | `docs/recuperacion.md` §7 |
| Primera exportación de Storage: `node scripts/exportar-storage.mjs --env=<llaves de prod> --produccion`. Baja documentos privados a la laptop | Diego | `docs/recuperacion.md` §3 |
| `CRON_SECRET` (Sensitive, solo Production) en Vercel | Diego | `docs/pase-2.md`, «Variables nuevas» |
| Revisar en Supabase Auth: contraseñas filtradas, longitud mínima, límites, Site URL y Redirect URLs | Diego | `docs/pase-2.md`, «Revisar, por si acaso» |
| Fuera de horario de operación del antro | Diego | Q23 (índices) y caja |

## 1. Pase 2

Orden completo: `docs/pase-2.md`. Resumen:

1. P0: respaldo visible y diagnósticos (`22-importar-mesas-diagnostico.sql` debe salir vacío).
2. P1–P12 y Q1–Q24, cada uno con su verificación por catálogo:
   - el **Q10b** (`post-junta-3/02-ip-cliente.sql`) va justo después del Q10;
   - el **Q23** (índices) va una sentencia a la vez.
3. P13: merge de `post-junta-2` a `master`.
4. R1 (`41-rp-visibilidad.sql`), **después** del merge.
5. R2: humo, `/api/salud` y recorrido de roles.

Ensayado en dev: 39/39 (27 y 28/11).

### Qué se verifica antes de pasar al 3

- **Catálogo** (solo lectura): la consulta de verificación del Q10b (dos filas en `false`, huellas `336e7ed6…` y `00ffb63b…`) y las de cada paso.
- **Humo:** `node scripts/humo-produccion.mjs https://antroapp.vercel.app --navegador` sin fallas, y `/api/salud` en verde.
- **Recorrido de los roles** en un teléfono: cliente, RP, staff, gerente, dueño y admin.
- **Al día siguiente:**
  - Vercel → Settings → Cron Jobs muestra `/api/cron/mensualidad`, y corrió;
  - sin errores nuevos en el panel de salud del admin.
- **Al menos una noche de operación** sin problemas antes del pase 3. No es obligatorio, pero así, si algo falla, se sabe de qué pase viene.

## 2. Pase 3

Orden completo: `docs/pase-3.md`. Resumen:

1. Diagnóstico `largos_texto` (`node scripts/db/conteos-prod.mjs`): las cuatro cifras en 0.
2. T1–T12 (sin el T3 si el `02` ya fue como Q10b). **El T11 y el T12 solo si el pase 2 llevó la fase 2 (P11).**
3. **T12b** (índices de carga), en dos pegadas: el bloque de políticas y, aparte, el índice con `CONCURRENTLY`. Fuera de horario.
4. T13: merge de `post-junta-3`.
5. T14: humo, `/api/salud` y recorrido.

Ensayado en dev: 12/12 con el T12b. En la equivalencia, cada sesión vio
lo mismo en cada tabla: 1848/1848.

### Qué se verifica antes de pasar al 4

- **Catálogo:**
  - las verificaciones de cada paso;
  - las del T12b: las 6 políticas con la llamada envuelta y `commissions_created_at` válido.
- **`/admin/funciones`:** todas las funciones apagadas para todos los antros.
- **Humo y recorrido**, como en el pase 2.
- **Desde un teléfono**, con Club Demo: abrir la caja, el panel de la puerta y el admin solo para ver, sin registrar nada. Deben cargar igual o más rápido que antes del T12b.

## 3. Pase 4

Orden completo: `docs/pase-4.md`. Resumen:

1. N1 (caja incremental: columna y triggers), fuera de la noche.
2. N2 (mensualidad), N3 (hashes, **sin activar**) y N4 (retención; después del N3).
3. Su consulta de verificación: 5, 5, 1, 3, 1, 4, 0, 3 y 0.
4. N5: merge de `post-junta-6`.
5. N6: humo, `/api/salud` y recorrido.

Ensayado en dev: 4/4. En la simulación de privilegios de producción, la
cadena completa (55 pasos) no deja nada abierto.

### Después del pase 4 (cada cosa por separado, cuando Diego decida)

- `NEXT_PUBLIC_CAJA_INCREMENTAL=1`, primero en Preview.
- La pimienta de los hashes (`docs/hashes-con-sal.md`), con el aviso ya corregido.
- `NEXT_PUBLIC_BAJA_CLIENTES` y `RETENCION_ACTIVA`, con los plazos ya decididos (`docs/retencion.md`).

## 4. Del pase 2 al día 1 del piloto

Lo que pide el plan del piloto (`docs/piloto-playbook.md`, R1–R7), además
de los pases:

1. Aviso de privacidad revisado y publicado (`NEXT_PUBLIC_LEGALES` y la versión en `versiones_legales`).
2. La prueba en teléfonos reales sin ✘ graves (`docs/prueba-telefonos.md`).
3. El acuerdo escrito con el antro.
4. La exportación de Storage probada.
5. El monitor externo de `/api/salud`.
6. Los datos reales del antro cargados el día −3.

## 5. Decisiones y trámites pendientes

«Antes de» dice cuándo hace falta: **P** = antes del piloto; **C** = antes
de cobrar; **D** = cuando se quiera encender esa función.

### Diego (y el socio, donde se indica)

| Pendiente | Antes de | Dónde está el detalle |
|---|---|---|
| Fecha de cada pase (2, 3 y 4) y autorizar cada merge a `master` | P | Este documento |
| Elegir el antro del piloto y el contacto de cada noche | P | `docs/piloto-playbook.md`, día −7 |
| Criterios del piloto: seguimos, ajustamos o paramos (con el socio) | P | `docs/piloto-playbook.md` §6 |
| Hacer la prueba en teléfonos reales (unas 2 h, Android e iPhone) | P | `docs/prueba-telefonos.md` |
| Monitor externo de `/api/salud` (UptimeRobot o similar) | P | `docs/operacion.md` |
| Dónde va la copia del respaldo fuera de la laptop y cuántas semanas se guardan; programar la tarea semanal | P | `docs/recuperacion.md` §7.3–7.4 |
| Cuentas de prueba en producción (2 de Auth sin perfil, «Landing Test», clientes de prueba): borrar o dejar | P | CLAUDE.md §7 |
| Fotos propias de Club Demo (hoy son de SIX GDL) antes de mostrarlo o de encender `/para-clubes` | D | CLAUDE.md §7, `demo-assets/club-demo/LEEME.md` |
| Panic Room: no publicar sin la autorización del antro | D | CLAUDE.md §7 |
| Encender la caja incremental | D | `docs/caja-incremental.md` |
| Activar la pimienta de los hashes, y si `contacto_intentos` y antifraude pasan también a Vault | D | `docs/hashes-con-sal.md` |
| Precio del primer mes del piloto, precio de grupo (tras el piloto), prueba gratis y días de gracia (con el socio). Plan base ya decidido: $9,450 MXN al mes por club | P / C | `docs/stripe-mensualidad.md`, «Preguntas abiertas» |
| Mensualidad: si una prueba gratis cuenta como «ya pagó»; si el RP ve que el motivo del bloqueo es la mensualidad | C | `docs/stripe-prueba-dev.md` |
| Facturación (CFDI): otro proveedor o factura a mano | C | `docs/lanzamiento-checklist.md`, parte B |
| Quitar las notas internas del material de venta antes de enviarlo | D | `docs/venta/` |

### Abogado (con Diego)

| Pendiente | Antes de | Dónde está el detalle |
|---|---|---|
| Ley, reglamento y autoridad vigentes | P | `docs/legal/aviso-privacidad-borrador.md` §0 |
| AntroApp: ¿responsable o encargado frente a cada antro? Contrato de encargo | P | `docs/privacidad-datos.md` §9 |
| Texto final del aviso de privacidad, con sus 19 decisiones abiertas | P | `docs/legal/aviso-privacidad-borrador.md`, anexo C |
| Transferencia a Canadá (Supabase `ca-central-1`) y a EE. UU.: si pide consentimiento | P | `docs/privacidad-datos.md` §5 |
| Dónde se informa y se pide la aceptación: reserva sin cuenta, boleto, mensaje del RP, dueño, personal | P | Borrador del aviso §0 |
| Plazos de conservación de cada dato (después se ponen en `/admin/retencion`) | P | `docs/retencion.md` y `docs/privacidad-datos.md` §4 |
| Baja de cliente: lista negra (cerrar el bloqueo o conservar el teléfono), cómo se acredita un teléfono sin cuenta, nombre en la cuenta de mesa, constancia de aceptación | P | `docs/retencion.md` |
| Lista negra y bloqueo automático; antifraude | D | `docs/privacidad-datos.md` §7 |
| Campo de referencia del cobro con tarjeta («Últimos 4 dígitos o folio») | P | `docs/legal/privacidad.md` §2 |
| Exportes con teléfonos completos para dueños y gerentes | P | `docs/privacidad-datos.md` §7 |
| Términos de servicio y reglas de reservas y QR | P | `docs/legal/terminos.md`, `reservas-y-qr.md` |
| Acuerdo escrito con el antro del piloto: alcance, duración, quién paga a los RPs y qué pasa con los datos al terminar | P | `docs/legal/contrato-antro.md` (borrador) |
| Aviso de incidentes de seguridad: cómo y en qué plazo | P | `docs/legal/privacidad.md` §8 |

### Proveedores (los configura Diego)

| Proveedor | Pendiente | Antes de | Dónde |
|---|---|---|---|
| **Supabase** | Confirmar el plan, el respaldo diario y si hay PITR; revisar Auth (ver §0) | P | `docs/recuperacion.md` |
| **Vercel** | `CRON_SECRET` (pase 2); confirmar la región; las variables de cada bandera cuando se enciendan | P | `docs/pase-2.md`, `docs/pase-4.md` |
| **Stripe** | Cuenta en modo prueba, producto y precio, llave restringida, webhook con 7 eventos, portal y Smart Retries; prueba de punta a punta con llaves reales; después, modo live | C | `docs/stripe-mensualidad.md`, `docs/stripe-prueba-dev.md` |
| **Cloudflare Turnstile** | Dos widgets (producción y previews) y sus llaves, si se quiere CAPTCHA | D | `docs/captcha.md` |
| **Resend** | Cuenta y dominio verificado para correos reales y alertas | D (C para los avisos de cobro) | `docs/pase-2.md`, `docs/operacion.md` |
| **Antro del piloto** | Mesas, RPs con correo, gerentes y staff, horario y reglas de comisión | P (día −3) | `docs/piloto-playbook.md`, R7 |

## 6. Reglas que no cambian

- Ningún SQL en producción sin haberse ensayado en dev, y siempre con su rollback a la mano.
- Un pase a la vez, fuera del horario del antro, con el respaldo del día visible.
- Cada bandera se enciende sola, primero en Preview y después en un solo antro.
- Si algo falla: los criterios para parar están en `docs/pase-produccion.md`, y el rollback de cada paso en su runbook.
