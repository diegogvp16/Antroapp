# Avance de la noche 8 (04/12/2026) — rama `post-junta-7`

Rama `post-junta-7`, sale de `post-junta-6` (`b392df6`). Producción: **solo
lectura** (catálogo y GET). Sin merge ni push a `master`. No se tocan
`docs/junta-2026-12-07.md`, `demo-datos`, `demo-respaldo`, `demo-horario`
ni el flujo del lunes.

Leyenda: ✔ hecho y probado · ⚠ hecho con pendiente · ✘ no se pudo · … en curso

## Cola

| # | Bloque | Estado | Nota |
|---|---|---|---|
| 1 | Pase 2 consolidado | ✔ | 54 → 9 pegadas (8 sin fase 2). Idéntico a la versión por pasos (esquema y huellas). `docs/pase-2-consolidado.md` |
| 2 | Pases 3 y 4 consolidados | ✔ | 13 → 5 (4 sin fase 2) y 4 → 2. Idénticos. `docs/pases-3-y-4-consolidados.md` |
| 3 | Verificador de pases | ✔ | `scripts/pase-verificar.mjs`; producción: todo FALTA, siguiente B1. Prueba con esquemas parciales 24/24 |
| 4 | Rollback de emergencia | ✔ | `scripts/pase-reversa.mjs`; ensayo con 7 puntos de falla 36/36, vuelve exacto |
| 5 | Pruebas de reglas de comisión | ✔ | `scripts/dev/probar-comisiones.mjs` 63/63 contra dev; 5 notas de regla para Diego (abajo), sin cambiar la regla |
| 6 | Cuadre y cierre de noche | ✔ | `scripts/dev/probar-cuadre-centavos.mjs` 44/44: cierra al centavo en todos los casos; `verificar-cuadre` sin diferencias |
| 7 | Refactor por fases | ✔ | zod en create-staff y una sola función de alta de cuentas (`79ec77f`); etiquetas de estado y formateador duplicados (`742a4b4`) |
| 8 | Accesibilidad y móvil | ✔ | `f617948`; C4 112/112 y recorrido de 6 roles 35/35 a 360×740 y a 390×844 (sin scroll horizontal ni errores) |
| 9 | Copy en español | ✔ | `1a28ca7`; C4 112/112; pruebas viejas al día con los textos nuevos (`090f539`) |
| 10 | Observabilidad | ✔ | `19f566b`; SQL `post-junta-7/10` probado en dev dentro de una transacción que se deshace (12/12) |
| 11 | Revisión propia y ensayo final | ✔ | 6 hallazgos de la revisión independiente corregidos; ensayo final: consolidado sin fallas (2, 3 y 4 IDÉNTICOS), reversa 36/36, verificador 30/30, `--comprobar` al día |

## Siguiente paso exacto

Cola vacía. Lo que sigue es decisión de Diego (ver el reporte final y las
notas de comisiones): revisar la rama `post-junta-7` y, si sirve, integrarla
a `post-junta` antes del pase 2.

Si la sesión se cortó a la mitad de un ensayo de pases, dev puede quedar a
medias: `node scripts/pase-verificar.mjs --origen=dev` dice qué bloques hay,
y `node scripts/pase-reversa.mjs --origen=dev --pase=N` cómo volver.

## Bitácora

- Definición única de los pases (`scripts/pases/definicion.mjs`), generador
  de bloques (`scripts/pases/consolidar.mjs`, `--comprobar`) y huellas de
  catálogo (`scripts/pases/huellas.mjs`, pasan el candado de solo lectura de
  producción: 838 objetos en 1.3 s).
- Bloques generados: pase 2 en 9 (8 sin fase 2), pase 3 en 5 (4 sin fase 2),
  pase 4 en 2. Los encabezados avisan del diagnóstico previo (B7, C1) y de
  los índices sin `CONCURRENTLY` (B8, C5).
- **Ensayo consolidado** (`scripts/dev/ensayo-consolidado.mjs`, 7.8 min): 85
  comprobaciones en verde. Por pase, consolidado vs por pasos **IDÉNTICO**:
  - pase 2: 24.1 s por pasos contra 1.6 s consolidado;
  - pase 3: 8.1 s contra 1.0 s;
  - pase 4: 2.3 s contra 0.3 s.

  Cada bloque: rollback exacto, reaplicado igual y guardas probadas. Dev al
  final igual que al empezar. Una falla, del ensayo y no de los pases: la
  comparación de texto de la base contra producción marcó dos GRANT.
  `clubs_candado_zona_horaria` tiene en producción `execute` explícito para
  anon y authenticated, y en dev solo para PUBLIC. Es el mismo efecto, por
  los privilegios por defecto de cada proyecto, y las huellas salen iguales.
  Ya se corrigió la comparación; se confirma en la corrida final.
- **Verificador**:
  - las huellas esperadas se regeneraron: 55 pasos con fase 2, 51 sin ella;
  - contra producción: todo FALTA, siguiente pegada B1;
  - contra dev: todo APLICADO;
  - `probar-pase-verificar` 24/24 (base, hasta el Q5, B5 a medias, política
    borrada, función cambiada, permiso de la base cambiado, sin fase 2, C1 a
    medias y todo).
- **Reversa**: `ensayo-reversa` 36/36. Falla a propósito en B2, B5, B7 y B9
  (consolidado), en el Q8 por pasos, con el Q23 cortado en 8 de 16
  sentencias y en el C3 del pase 3. Plan detectado = plan de `--fallo`, y
  el esquema vuelve exacto.
- Commits: `fcb4620` (consolidados), `85ee668` (verificador), `6b9983f` (reversa).
- **Observabilidad** (sin commit todavía):
  - `lib/log.ts`: `conPeticion()` envuelve las 18 rutas de `app/api` con
    `request`, y todo lo que registran sale con `peticion` (el x-vercel-id);
  - los `console.error` de esas rutas pasan por `registrarError` /
    `registrarAviso`;
  - `app_errores.contexto` (`sql/post-junta-7/10`, con rollback) guarda
    versión, entorno, rol, antro, petición, sin conexión, app instalada y
    ancho, sin datos personales (`lib/domain/contexto-error.ts`, prueba
    11/11). `/api/errores` y el panel del admin funcionan con y sin la
    columna;
  - `docs/operacion.md`: «Qué mirar cuando algo falla en una noche».
- **Accesibilidad** (auditoría estática, 43 hallazgos; aplicados los que no
  cambian comportamiento):
  - contraste de las insignias de estado (tokens en `.theme-control`);
  - bordes de campos a 3:1 y anillo de foco de oro sólido en el tema noche;
  - 44 px en enlaces y botones hechos a mano;
  - días del turno fijo en rejilla de 7;
  - márgenes del panel de staff a 360 px y filas que se parten;
  - `role=status` y `role=alert`, `aria-pressed`;
  - «Cargando…» en vez de pantalla en blanco y «Reintentar» en el listado.
- **Copy** (30 hallazgos):
  - cinco lugares que podían mostrar errores en inglés o internos ahora
    pasan por `mensajeDeFallo` / `mensajeParaUsuario`;
  - «Correo» en vez de «Email», «enlace» en vez de «link», «Contraseña
    temporal»;
  - sin variables de entorno ni nombres propios en pantallas del admin;
  - «Directa» en vez de «Orgánica» para el cliente.
- Commits: `19f566b` (observabilidad), `f617948` (accesibilidad), `1a28ca7`
  (copy), `79ec77f` (refactor de create-staff).
- **Comisiones** (`9327f89`, 63/63). Lo que hace hoy la regla, sin cambiarla
  (decisión de Diego):
  - si se cambia el RP de una cuenta después de sentarla, cobra el RP original;
  - anular la semana reinicia la cuota;
  - el cuadre liquida las cuentas sin ORDER BY: con cuota, cuál cuenta de la
    misma mesa cae en la cuota depende del orden físico;
  - la regla propia de un RP vale de inmediato, la del antro desde el lunes
    siguiente;
  - «cuota N»: `rp_progreso_cuota` dice que paga desde la N+1 y
    `regla_comision_descripcion` habla de N.
- **Cuadre al centavo** (`04b33b0`, 44/44). Centavos sueltos, consumo anulado,
  pagos parciales en efectivo, tarjeta y otro con el saldo visto, cobro
  repetido con la misma clave, pago por cuenta, tres grupos en una mesa
  (uno sin consumo), monto de $1,000,000, pago anulado, mesa reabierta,
  propinas al cobrar y sueltas (anuladas, con y sin mesa), cierre con
  faltante de 50 centavos y reparto con residuo de un centavo. Cuadre
  guardado = modelo = navegador (`lib/domain/caja.ts`) = base, y el
  reporte de cierre, el de propinas y `verificar-cuadre` coinciden. Sin
  inconsistencias. Nota: una mesa solo se cierra con saldo 0, así que el
  «saldo sin cobrar» del cuadre de mesa siempre es 0.
- **Refactor** (`742a4b4`): `lib/domain/estado-reserva.ts` (antes, 3 copias)
  y el resumen de alta usa `pesos` de `config-grupo`. `textoPersonas` del
  panel de staff y el de `whatsapp.ts` difieren con 0 personas: se dejaron
  así (unirlos cambia un texto).
- **Revisión independiente del diff** (un agente aparte, solo lectura). Corregido:
  - `pase-reversa --fallo=… --sin-fase2` omitía el paso del código (el índice
    del merge se corría uno sin el B3) y `--fallo` sin decir la variante
    revertía un B3 que no se pegó. Ahora el merge se busca por id, los bloques
    de fase 2 que no van quedan «no_va» y `--fallo` exige `--con-fase2` o
    `--sin-fase2` (`cf25e08`, 6 planes nuevos en `probar-pase-verificar`,
    30/30);
  - `pase-verificar`: un bloque sin nada medible sale SIN MEDIDA, no APLICADO;
  - `/api/errores` guarda el mismo id de petición que los logs; los mensajes
    de Stripe se limpian antes de recortarse; el panel de errores del admin
    ya no hace una consulta que da 400 mientras no exista la columna
    `contexto` (lo encontró el recorrido a 360 px) (`fb00213`);
  - create-staff: un dato demasiado largo ya no dice «Faltan campos
    requeridos.» (`38e597c`, 16/16);
  - tres pruebas viejas esperaban los textos de antes: login 16/16, baja de
    personal 39/39, POS 363/363 (`090f539`).
  Sin secretos, correos reales, `backups/` ni capturas en el diff.
- **Incidente en dev (resuelto)**. El primer ensayo final se cortó mientras
  revertía la cadena: salió con 127 justo cuando se detuvo el servidor de dev
  en segundo plano, y lo más probable es que eso lo haya matado. Ningún paso
  quedó a medias, porque cada rollback es una transacción. Pero
  `ensayo-reversa`, encadenado detrás, empezó a revertir sobre ese estado.
  El rollback del N4 trae su propio `begin … commit`, así que se confirmó
  aunque el siguiente falló, y volvió a crear `lista_negra_sin_borrar`.
  Se quitó esa función, se reaplicaron por pasos Q18 … N4 y dev quedó
  **idéntico** a la foto inicial del ensayo. Ahora los dos ensayos se niegan
  a empezar si dev no tiene la cadena completa (`exigirCadenaCompleta` en
  `scripts/dev/pases-util.mjs`). Los datos de las tablas nuevas de dev se
  pierden igual que en cualquier ensayo.
- **Ensayo final** (repetido después del incidente): consolidado en 7.8 min sin
  fallas. Pase 2 en 39 pasos → 9 bloques (24.1 s → 1.6 s), pase 3 en 12 → 5
  (8.1 s → 1.1 s) y pase 4 en 4 → 2 (2.5 s → 0.3 s), todos con final IDÉNTICO.
  Dev queda igual al terminar que al empezar. Reversa 36/36 en 3.3 min.
  `tsc`, `eslint .` y `next build` en verde.
