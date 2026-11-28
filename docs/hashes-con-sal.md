# Huellas con pimienta (hashes con sal secreta)

> **Diseño de la noche 7 (28/11/2026), rama `post-junta-6`. NADA aplicado en
> producción.** En dev el SQL quedó **aplicado y sin pimienta**. En ese estado
> se comporta igual que hoy (ver «Estado en dev»).
> Archivos:
> - `lib/domain/huella.ts`, `lib/supabase/servicio.ts` y las cuatro rutas
>   (`/api/auth/login`, `/api/auth/registro`, `/api/invitacion`, `/api/errores`);
> - `sql/post-junta-6/30-hashes-con-sal.sql` y su rollback;
> - prueba: `scripts/dev/probar-hashes-con-sal.mjs`.

## 1. El problema

Correos, IPs y teléfonos se guardan como SHA-256 **sin sal** para los topes
anti-abuso (`docs/privacidad-datos.md`, §1 y riesgo 4). Un teléfono de 10
dígitos tiene 10¹⁰ valores posibles y una IPv4 unos 4×10⁹. Quien tenga una
copia de la tabla recupera el valor original en minutos, probándolos todos.
No es «irreversible».

| Huella | Dónde se calcula | Tabla | Ventana que usa el tope | En prod |
|---|---|---|---|---|
| Correo e IP del login | Next (`hashTexto`) | `login_intentos` | 15 min | Sí (pase 1) |
| IP de los avisos de error | Next | `app_errores.ip_hash` | 10 min | Sí (pase 1) |
| IP del registro | Next | `registro_intentos` | 1 h | Pase 2 |
| IP de la página de invitación | Next | `invitacion_intentos` | 1 h | Pase 2 |
| Teléfono e IP de la reserva sin cuenta | **Postgres** (trigger `reservations_antiabuso_anon`) | `reserva_intentos` | Teléfono: la noche (las filas duran 7 días). IP: 1 h | Pase 2 |

**Fuera de este cambio** (revisados con `grep -rn "sha256\|digest(" sql lib app`):
- `invitaciones.token_hash`, `qr_sha256` (escáner sin señal), la huella de
  ventas del POS y la de archivos: son hashes de valores **aleatorios** de
  128 bits o más. No se pueden adivinar, así que no necesitan sal.
- `contacto_intentos`: ya usa una sal secreta (`contacto_sal`).
- Antifraude: ya usa HMAC con clave (`fraude_secreto`).
- Las dos guardan su secreto en una tabla de `public`. Funciona, pero el
  secreto viaja en cualquier respaldo de datos de `public`, junto con las
  huellas (ver §3, opción D). No se cambiaron: queda como mejora futura,
  pasarlas a `hash_huellas`.

## 2. La fórmula

```
sin pimienta:  huella = hex(sha256(texto))                      ← exactamente lo de hoy
con pimienta:  huella = hex(HMAC-SHA256(pimienta, hex(sha256(texto))))
```

El texto es el mismo de hoy: el correo en minúsculas, la IP tal cual, el
teléfono (los últimos 10 dígitos) y `reserva:<ip>`.

**El HMAC se calcula sobre el sha256 viejo a propósito.** Así una fila vieja
se convierte sin conocer el dato original: `nueva = hmac(pimienta, vieja)`.
La conversión deja cada huella vieja igual a la que se calcula hoy para el
mismo dato, así que los topes en curso siguen funcionando. Además el
resultado sigue siendo de 64 caracteres hex: caben los `check
(char_length(ip_hash) = 64)` de `registro_intentos` e `invitacion_intentos`.

## 3. Dónde vive la pimienta: opciones evaluadas

Hay que resolver lo que se calcula **dentro de Postgres**. El trigger de la
reserva sin cuenta corre cuando el anónimo inserta directo por la API, y ahí
no existen las variables de entorno de Vercel.

| Opción | Cómo | Por qué sí / por qué no |
|---|---|---|
| **A. Calcular en Next y pasar la huella** | Una ruta de servidor calcula el HMAC y se lo pasa a la base | Sirve para login, registro, invitación y errores, que ya pasan por una ruta: **se usa ahí**. Para la reserva sin cuenta **no sirve**. Hoy el navegador inserta directo con la anon key (política INSERT `anon`). Mandarla por una ruta obliga a rehacer `/cliente/reservar` y a quitar el INSERT anónimo. Y si queda abierto, quien llame directo a la API se salta la ruta y su tope. |
| **B. Supabase Vault** | `vault.create_secret`; se lee en `vault.decrypted_secrets` | Ya está instalado en prod (0.3.1) y en dev (0.3.2). En los dos, `postgres` puede ejecutar `vault.create_secret` (catálogo de prod, solo lectura). El secreto se guarda **cifrado** y la llave vive fuera de la base, así que un volcado de tablas trae solo texto cifrado. Lo leen solo `postgres` y `service_role`; el esquema `vault` no se expone por la API (anon y authenticated no tienen `USAGE`). Probado en dev: `postgres` crea, renombra y borra secretos, y una función `SECURITY DEFINER` de `postgres` lo lee aunque la llame anon. **Se elige para la base.** |
| C. Ajuste de la base (`alter database … set app.pimienta`) | Parámetro personalizado | **No**: cualquier rol conectado lo lee con `current_setting()`, sale en `pg_db_role_setting` y en los volcados de esquema, y queda en el historial del SQL Editor. |
| D. Tabla privada sin GRANT (como `contacto_sal` y `fraude_secreto`) | Fila con el secreto en `public`, sin permisos para la API | Funciona y es el patrón que ya existe. Pero el secreto queda **en claro** en la base. Cualquier respaldo de datos de `public` (`respaldar-dev`, el respaldo externo que se está diseñando, un volcado manual) se lleva el secreto junto con las huellas, y eso anula la pimienta. Se usa solo para la **referencia** (`hash_pimientas` guarda el id del secreto de Vault, nunca el secreto). |

**Decisión: dos pimientas independientes.**
- **Next**: variable de entorno `HASH_PIMIENTA`, tipo Secret o sensible en
  Vercel. No vive en la base, así que un volcado de la base no la expone.
- **Postgres**: un secreto en Vault creado por la propia base
  (`gen_random_bytes(32)`). Nadie lo ve, ni Diego.

No hace falta que sean iguales: ninguna huella de Next se compara con una de
la base. Ser independientes es una ventaja: si se filtra una, la otra sigue
valiendo.

## 4. Migración de lo que ya existe

No se tienen los valores en claro, así que **no se pueden re-hashear desde el
original**. Las opciones son: doble verificación durante una ventana, purgar,
o convertir en el sitio con `hmac(pimienta, huella_vieja)`. Esta última
**sí es posible** gracias a la fórmula de §2.

### Base (`reserva_intentos`): conversión en el sitio

`select public.hash_pimienta_activar();` hace todo en una sola transacción:

1. Toma un candado exclusivo. El trigger toma el mismo compartido, así que
   ninguna reserva calcula con una pimienta y guarda con otra.
2. Crea la pimienta en Vault.
3. Convierte **todas** las filas: `hmac(huella, pimienta)`.

Efectos:
- Los topes en curso (3 por teléfono y noche, 20 por IP y hora) siguen
  contando. Probado: C8 y C9.
- Desde ese momento no queda ninguna huella sin sal. Probado: C7.
- No hay ventana ni purga.

**Por qué así:** la base tiene a la vez la pimienta y las huellas viejas. La
conversión es exacta, no pierde nada y no deja huellas sin sal ni un minuto.

### Next (login, registro, invitación, errores): ventana corta y purga

La base no tiene la pimienta de Next. Para convertir en el sitio habría que
llevarla a la base, por ejemplo pegándola en el SQL Editor, y ahí queda en
el historial. Pero aquí los topes miran **10 min a 1 h** hacia atrás, así que
una ventana corta basta:

1. Se publica con `HASH_PIMIENTA=<nueva>` y `HASH_PIMIENTA_ANTERIOR=sin-sal`.
   - Se **escribe** solo con la pimienta.
   - Se **compara** contra las dos: el HMAC y el sha256 de antes
     (`hashesTexto`, consulta `in`).
   - Un bloqueo que empezó antes del cambio sigue. Probado: E3 y E4.
2. Pasada la ventana (mínimo 1 h; se recomienda al día siguiente), se quita
   `HASH_PIMIENTA_ANTERIOR`.
3. Se **purgan** las filas de antes del cambio (§6, paso 7). Ya no cuentan
   para ningún tope y son las que se pueden revertir.

Sin `HASH_PIMIENTA_ANTERIOR`, las consultas son exactamente las de hoy (`eq`
con un solo valor). Con la ventana abierta pasan a `in` con dos valores.

## 5. Bandera: sin variable, todo igual que hoy

- **Next**: con `HASH_PIMIENTA` sin definir, `hashTexto` es el
  `createHash("sha256")` de siempre y las consultas son las mismas (`eq`).
  - Una pimienta de menos de 32 caracteres se ignora: queda como hoy y sale
    un aviso en el log, sin el valor.
  - `HASH_PIMIENTA_ANTERIOR` sin `HASH_PIMIENTA` también se ignora.
  - Probado: A1–A3, A10, E1, E2 y E9.
- **Base**: aplicar el `30` **no crea ninguna pimienta**. Sin filas en
  `hash_pimientas`, `hash_huellas` devuelve `[sha256]` y el trigger guarda
  y compara lo mismo que el `02`. Probado: B1, C1–C3 y D8, y las pruebas de
  siempre (§8). El cambio real llega solo con `hash_pimienta_activar()`.

## 6. En qué pase y pasos para producción (para Diego; no ejecutados)

**Pase:** el de `post-junta-6`, después del pase 3.
- El `30` necesita el pase 2 completo, **incluido el Q10b** (el `02`, porque
  redefine `reservations_antiabuso_anon` partiendo de esa versión).
- La parte de Next solo necesita lo que ya está en producción.
- El SQL es compatible con el código de antes y con el nuevo: **primero el
  SQL, después el merge**. Activar va aparte, cuando Diego decida, y no
  depende del merge.

1. **Aplicar el 30** en el SQL Editor (archivo completo, un bloque).
   Verificar:
   ```sql
   select public.hash_pimienta_estado();
   -- {"activa": false, "version_actual": null, "secretos_en_vault": 0, …}
   ```
   Desde aquí: `node scripts/db/extraer-esquema.mjs --origen=prod …` debe
   mostrar `hash_pimientas`, las 6 funciones y la nueva
   `reservations_antiabuso_anon`.
2. **Merge** del código (sin variable: nada cambia).
3. **Pimienta de Next**: generarla en la computadora de Diego y pegarla
   directo en Vercel, sin guardarla en ningún archivo:
   ```bash
   node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
   ```
   - Vercel → Settings → Environment Variables → **Production**:
     - `HASH_PIMIENTA` = el valor, marcada como **Sensitive**;
     - `HASH_PIMIENTA_ANTERIOR` = `sin-sal`.
   - Para Preview: otro valor o ninguno. **Nunca el de producción.** Las
     pruebas de dev que comparan con sha256 —`probar-login`,
     `probar-invitaciones`, `probar-captcha`— suponen que no hay pimienta.
   - **Redeploy** (las variables no se aplican sin él).
4. Anotar **T0** = la hora en que el deploy quedó *Ready*. Más tarde es más
   seguro que más temprano.
5. **Pimienta de la base**, cuando se quiera, en el SQL Editor:
   ```sql
   select public.hash_pimienta_activar();   -- {"version": 1, "filas_convertidas": N}
   select public.hash_pimienta_estado();    -- activa: true, secretos_en_vault: 1
   ```
6. Al día siguiente (mínimo 1 h después de T0): quitar
   `HASH_PIMIENTA_ANTERIOR` y hacer **Redeploy**.
7. **Purga** de lo de antes de T0, en el SQL Editor. Las dos tablas de en
   medio solo existen después del pase 2.
   ```sql
   begin;
   delete from public.login_intentos      where creado_en < 'T0';
   delete from public.registro_intentos   where creado_en < 'T0';
   delete from public.invitacion_intentos where creado_en < 'T0';
   update public.app_errores set ip_hash = null where creado_en < 'T0' and ip_hash is not null;
   commit;
   ```
   Los errores no se borran: solo pierden la huella de la IP, que servía
   para el tope de 10 minutos.
8. Después, actualizar los textos de privacidad (§11).

## 7. Rotación (cambiar la pimienta sin perder bloqueos)

### Next
1. `HASH_PIMIENTA_ANTERIOR` = la pimienta actual y `HASH_PIMIENTA` = una
   nueva. Redeploy y anotar **T1**.
   - Se escribe con la nueva y se compara con las dos: los bloqueos siguen.
   - Probado: E7.
2. Mínimo 1 h después: quitar `HASH_PIMIENTA_ANTERIOR` y hacer Redeploy.
   Probado: E8.
3. Si la rotación fue porque **se filtró**: purgar lo de antes de T1 en
   seguida, con el SQL del paso 7 de §6 y `'T1'`. Si fue rutina, la purga es
   opcional: esas filas ya no cuentan, y la retención las borra con sus
   plazos (otro carril, `sql/post-junta-6/40-retencion.sql`).

### Base
1. `select public.hash_pimienta_rotar();`
   - La actual pasa a «anterior» y se crea una nueva.
   - El trigger compara contra las dos y guarda con la nueva. Probado: C12–C14.
   - Rotar otra vez sin retirar se rechaza. Probado: C15.
2. Desde 7 días después (lo que dura una fila en `reserva_intentos`):
   `select public.hash_pimienta_retirar();`
   - Borra de Vault la anterior y las filas guardadas con ella.
   - Antes de 7 días se niega. Probado: C16 y C17.
3. **Si se filtró**: `select public.hash_pimienta_retirar(true);` justo
   después de rotar. Se pierden esos topes (a lo más una semana de
   «3 por teléfono y noche») a cambio de que no quede nada con la pimienta
   filtrada. Probado: C20.

Las dos rotaciones son independientes: rotar una no obliga a rotar la otra.

## 8. Pruebas en dev (28/11/2026)

`node scripts/dev/probar-hashes-con-sal.mjs`: **59/59**. Con
`--sin-servidor` son 49: sin las 10 de las rutas.
- **A (11)**: lógica pura.
  - Sin variable, la huella es el sha256.
  - Misma pimienta, misma huella; distinta pimienta, distinta huella.
  - Ventana inicial (`sin-sal`) y rotación.
  - Valores inválidos.
- **B (4)**: catálogo.
  - Dev sin pimienta.
  - anon y authenticated no ejecutan ninguna función ni leen
    `hash_pimientas`.
  - `service_role` solo ejecuta `hash_huellas` y `hash_pimienta_estado` y
    solo lee `hash_pimientas`.
  - Sin `USAGE` en `vault` para la API.
- **C (22)**: en la base, en transacciones que se deshacen; Vault incluido.
  - Topes por teléfono y por IP antes de activar, a través de la conversión,
    durante la ventana de rotación y después de retirar.
  - La fórmula de la base es igual a la de Node.
  - Sin el secreto en Vault, la reserva sin cuenta se detiene con un error
    genérico (`XX000`) y **no** vuelve en silencio a sin sal.
  - Al final, sin pimienta ni secretos.
- **D (13)**: por la API real.
  - anon y authenticated: las 5 funciones, `hash_pimientas`,
    `vault.decrypted_secrets` y `reserva_intentos` responden 42501 o
    PGRST106. La cuenta authenticated es una cuenta de Auth **sin perfil**.
  - `service_role` no activa ni rota.
  - Una reserva sin cuenta real entra y guarda el sha256 de hoy.
- **E (10)**: rutas, con la app levantada 6 veces en el puerto 3071:
  - sin variable;
  - ventana `sin-sal`;
  - solo P1;
  - rotación P2/P1;
  - solo P2;
  - pimienta inválida.

  Revisa el bloqueo de login (5 fallos, luego 429) y el tope de
  `/api/errores` (20 en 10 min). Al final borra todo.

Ciclo en dev, con `md5(pg_get_functiondef(reservations_antiabuso_anon))`:

| Paso | Resultado |
|---|---|
| Antes | `00ffb63b…` |
| Aplicar | `bcb55b85…` |
| Rollback | `00ffb63b…` (idéntico) |
| Aplicar y **activar** de verdad (1 fila sin sal convertida) | — |
| Rollback | `00ffb63b…`, 0 filas, 0 secretos en Vault |
| Reaplicar | `bcb55b85…` |

Pruebas que ya existían, con el 30 aplicado:

| Prueba | Resultado | Nota |
|---|---|---|
| `probar-reservas-antiabuso` | 14/14 | |
| `probar-ip-cliente` | 10/10 | |
| `probar-invitaciones --base=…3071` | 140/140 | |
| `probar-login --base=…3071` | 14/15 | Falla «RP activo ve su reserva»: es un `select` directo a `reservations` como RP. En dev no hay ninguna política SELECT para el RP en esa tabla (el RP lee por `rp_mis_reservas`), así que la revisión está desactualizada respecto a la base, no tiene que ver con las huellas. Las 11 revisiones del login (bloqueo, otra IP, RP dado de baja) pasan. |

`/api/auth/registro` no se probó de punta a punta: necesita la bandera del
CAPTCHA en un segundo servidor. Usa el mismo patrón que `/api/invitacion`,
que sí se probó, y pasa `tsc` y `eslint`.

### Estado en dev

Queda **aplicado y sin pimienta**: `hash_pimientas` vacía y ningún secreto
en Vault. Así se comporta igual que hoy y las pruebas de siempre, que buscan
las filas por sha256, siguen pasando. No activar la pimienta en dev sin
avisar: esas pruebas dejarían de encontrar sus filas.

## 9. Pendiente con el carril de retención (`sql/post-junta-6/40-retencion.sql`)

La baja de cliente (otro carril, misma noche) busca y borra las huellas de
la persona. Hoy las calcula como sha256 sin sal y con un solo valor.

1. En el 40, la búsqueda en `reserva_intentos` usa
   `encode(sha256(convert_to(right(t, 10), 'UTF8')), 'hex')`.
   - Con la pimienta de la base activa, esa huella ya no coincide y la baja
     no borra esos intentos.
   - Arreglo: con el 30 aplicado antes, usar `unnest(public.hash_huellas(right(t, 10)))`,
     que da todas las huellas vigentes: actual y, durante una rotación, la
     anterior.
2. `app/api/admin/baja-cliente/route.ts` manda `p_correo_hash: hashTexto(correo)`,
   un solo valor.
   - Durante una ventana de Next no borra las filas del formato anterior.
   - Arreglo: aceptar un arreglo (`hashesTexto(correo)`) o llamar una vez
     por cada huella.
   - Fuera de la ventana está bien, si la purga del §6, paso 7, se hizo.

## 10. Rollback

- **Next**: quitar `HASH_PIMIENTA` (y la anterior) y hacer Redeploy.
  - Se vuelve al sha256.
  - Lo guardado con HMAC deja de contar: se pierden a lo más 1 h de topes.
  - Esas filas son inofensivas y se pueden borrar con el SQL del paso 7 de
    §6, con `creado_en >= 'T0'`.
- **Base**: `sql/post-junta-6/30-hashes-con-sal-rollback.sql`. Hace todo con
  el mismo candado exclusivo:
  - regresa el trigger **exacto** del `02`;
  - si la pimienta llegó a activarse, **borra todo `reserva_intentos`**
    (son HMAC y no se pueden volver a sha256) y borra los secretos de Vault;
  - después borra las funciones y la tabla.

  Se pierden los topes de reservas sin cuenta de la última semana. No hay
  otro dato en esa tabla.

### Problemas comunes

- **Restaurar un respaldo en otro proyecto de Supabase** (por ejemplo, prod
  en dev): el secreto de Vault no se descifra en otro proyecto.
  - `hash_huellas` falla con `XX000` y las reservas sin cuenta se detienen.
  - Es a propósito: fallar es mejor que volver en silencio a sin sal.
  - Arreglo, en el proyecto restaurado:
    ```sql
    begin;
    delete from public.reserva_intentos;
    delete from public.hash_pimientas;
    commit;
    select public.hash_pimienta_activar();
    ```
- **Alguien borró el secreto en Vault a mano**: mismo síntoma y mismo
  arreglo.
- **La salud** (`/admin/salud`, `sql/post-junta-2/32-salud.sql`): durante
  la ventana de Next cuenta dos veces los correos e IPs distintos (sha256 y
  HMAC), a lo más por 1 h.

## 11. Textos que cambian (aviso de privacidad y documentos)

Mientras no se active en producción, los textos deben seguir diciendo
«**sin sal**». Cuando se active la pimienta (§6, pasos 3 y 5) y se purgue
lo viejo (paso 7):

- **`docs/legal/aviso-privacidad-borrador.md`**:
  - §2.7: la huella pasa a ser «**con clave secreta (HMAC-SHA256)**».
  - Cambia la nota para el abogado de §2.7: ya no es «sin sal».
  - §8, nota «lo que no se debe afirmar»: sigue sin poder decir «anónimo».
    - Con la clave, quien también tenga la base podría probar valores, así
      que son **datos seudonimizados**.
    - Sí puede decir que sin la clave no se pueden revertir en la práctica.
  - Fila de evidencias «Huellas SHA-256 sin sal…».
- **`docs/legal/privacidad.md`** y **`lib/legal/textos.ts`**
  (`TEXTO_PRIVACIDAD`, el que muestra la app con `NEXT_PUBLIC_LEGALES`):
  dicen «cifrados de forma irreversible».
  - Hay que quitarlo **ya**: hoy es falso.
  - Con la pimienta, decir «guardados como huella con clave secreta, no en
    claro».
  - No es cifrado: no se puede descifrar.
- **`docs/legal/inventario-datos.md`**:
  - Filas de `login_intentos` y `registro_intentos`: «con hash» pasa a «con
    HMAC y clave secreta».
  - Faltan `reserva_intentos` e `invitacion_intentos`: ya estaba anotado en
    `docs/privacidad-datos.md` §10.
- **`docs/privacidad-datos.md`**:
  - §1, «Los hashes no son irreversibles»;
  - las filas de `reserva_intentos`, `login_intentos`, `registro_intentos`,
    `invitacion_intentos` y `app_errores` en §2 (inventario);
  - §7, riesgo 4;
  - §8, punto 4 («Quitar "cifrados de forma irreversible"»);
  - §9, decisión 6 (este documento la responde: no invalida el historial de
    topes);
  - §10, punto 2.

Este carril no editó esos archivos: son compartidos.
