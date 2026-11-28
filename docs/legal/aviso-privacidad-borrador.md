# Aviso de privacidad integral de AntroApp — borrador base

> ## ⚠ BORRADOR PARA REVISIÓN DE UN ABOGADO. NO PUBLICAR.
>
> - No es asesoría legal ni un texto aprobado. Es un punto de partida
>   escrito a partir de **lo que la app hace de verdad** (código de `master`,
>   catálogo de producción y `docs/privacidad-datos.md`).
> - Redactado el 28/11/2026 en la rama `post-junta-6`. No sustituye todavía
>   a `docs/legal/privacidad.md`, que es el archivo que
>   `scripts/legal-a-paginas.mjs` convierte en la página `/privacidad`
>   (detrás de `NEXT_PUBLIC_LEGALES`, que llega con el pase 2). Cuando el
>   abogado apruebe este texto, se copia a `privacidad.md` y se sigue el
>   procedimiento de `docs/legal/README.md` (versión nueva en
>   `lib/legal/version.ts` y en `versiones_legales`).
> - Los datos entre corchetes `[así]` faltan o los decide Diego con el
>   abogado. **Nunca** se pusieron aquí nombres, correos ni teléfonos reales.

## Cómo leer este borrador

| Marca | Significa |
|---|---|
| Texto normal | Propuesta de texto del aviso, dirigida al titular («tú») |
| `> Nota para el abogado:` | Explicación interna. **Se borra antes de publicar** |
| **[prod]** | Funciona en producción hoy (pase 1, `master`) |
| **[pase 2]** | Ensayado en dev, **no** está en producción. Si el aviso se publica antes del pase 2, esa parte se quita |
| **[pase 3]** | Igual, para el pase 3 |
| **[bandera X]** | Además, solo funciona con esa bandera encendida (todas apagadas por defecto) |
| **[pendiente]** | Trabajo que se está diseñando en dev y **no existe**. No se describe como existente: solo se avisa al abogado |
| `[plazo a definir]` | Decisión abierta; la sugerencia técnica va entre corchetes a un lado |

> Nota para el abogado: la versión que se publique debe describir **solo**
> lo que esté en producción ese día. Las partes [pase 2] y [pase 3] se
> dejan escritas para no rehacer el aviso en cada pase, pero se quitan (o
> se activan) según lo que esté publicado. Hoy **no hay ningún aviso de
> privacidad en producción**, aunque producción ya guarda nombres,
> teléfonos, correos e identificaciones (`docs/privacidad-datos.md` §1 y
> riesgo 1).

---

## 0. Notas previas para el abogado (no se publican)

1. **Marco legal.** El borrador sigue la estructura de un aviso integral
   de la Ley Federal de Protección de Datos Personales en Posesión de los
   Particulares (LFPDPPP). En marzo de 2025 se publicó una ley nueva con
   el mismo nombre y desapareció el INAI (`docs/legal/README.md`, pregunta
   1). **Confirmar** qué ley, reglamento, lineamientos y autoridad están
   vigentes, y ajustar plazos, requisitos ARCO, reglas de transferencias y
   la sección de autoridad.
2. **¿Responsable o encargado?** Es la decisión que más cambia el texto.
   Propuesta técnica para discutir (`docs/privacidad-datos.md` §8.2 y
   §9.2):
   - **AntroApp como responsable**: cuentas y acceso, seguridad (intentos,
     errores), catálogo público, verificación de dueños, contacto
     comercial, mensualidad.
   - **AntroApp como encargado de cada antro**: reservas de ese antro,
     puerta, caja, nómina y comisiones de sus RPs, turnos y asistencia.
   - Si se adopta, cada antro necesita su propio aviso (o uno compartido)
     y un contrato de encargo (`docs/legal/contrato-antro.md`), y hay que
     decir quién atiende las solicitudes ARCO de las reservas.
   - Este borrador está escrito como si AntroApp fuera **responsable de
     todo** y marca con «[R/E]» los puntos que cambian si es encargado.
3. **Dónde pedir la aceptación.** Hoy no se pide en ningún lado [prod].
   Con el pase 2 y `NEXT_PUBLIC_LEGALES`, solo en el registro del cliente y
   en la primera entrada del RP. Faltaría en: la reserva sin cuenta, el
   boleto `/r/`, el registro de dueño, el alta de staff y gerentes, y quien
   recibe una reserva hecha por un RP (`docs/privacidad-datos.md`, riesgo
   1). Decidir el mecanismo para cada uno (aviso simplificado + liga al
   integral, casilla, etc.).
4. **Consentimiento expreso.** Revisar si hace falta consentimiento
   expreso (y por escrito) para: datos patrimoniales de los RPs
   (comisiones y pagos), la identificación oficial del dueño y la
   transferencia internacional (Canadá y EE. UU.).

---

## 1. Identidad y domicilio del responsable

**[Razón social del responsable]** (en adelante, «AntroApp»), con domicilio
en **[domicilio completo]**, es responsable del tratamiento de tus datos
personales en los términos de este aviso.

Para cualquier tema de privacidad, incluido el ejercicio de tus derechos,
escríbenos a **[correo de privacidad]**. [Opcional: departamento o persona
encargada de datos personales: [nombre del cargo, no de una persona].]

> Nota para el abogado [R/E]: si AntroApp es encargado para los datos de
> reservas, caja y nómina, aquí se debe decir que, para esos datos, el
> responsable es **el antro** donde reservas o trabajas, con su razón
> social y su propio medio de contacto, y que AntroApp los trata por su
> cuenta. Hoy la base guarda el nombre comercial, la dirección y el
> horario de cada antro, pero **no** su razón social ni un contacto de
> privacidad: habría que pedirlos en el alta del antro.

---

## 2. Qué datos personales recabamos

Recabamos datos según cómo uses AntroApp. Los obtenemos **directamente de
ti** cuando los escribes, **de otras personas** cuando reservan o te dan de
alta a tu nombre (ver 2.6), y **de forma automática** cuando usas la app
(ver 2.7).

### 2.1 Si eres cliente y tienes cuenta [prod]

- **Identificación y contacto:** nombre, teléfono (opcional al registrarte)
  y correo electrónico.
- **Acceso:** tu contraseña. No la guardamos en claro: la guarda nuestro
  proveedor de cuentas (Supabase Auth) como un valor cifrado que nadie
  puede leer.
- **Tus reservas:** antro, fecha, número de personas, código QR, estado
  (pendiente, confirmada, usada), si llegaste, a qué hora, si llegaste
  tarde, si te retiraste sin consumir y la mesa asignada.
- **Consumo:** lo que se registró en la cuenta de tu mesa, cuánto se pagó
  y la forma de pago (efectivo, tarjeta u otra). Ver la nota de la
  tarjeta en 2.9.

### 2.2 Si reservas sin cuenta [prod]

- **Nombre y teléfono** que escribes al reservar, y los datos de la
  reserva y del consumo descritos en 2.1.
- No te pedimos correo ni contraseña. Tu reserva no queda ligada a una
  cuenta: la única forma de verla es con su código (ver 2.8 y 4.1).

### 2.3 Si eres RP (promotor) [prod]

- **Cuenta de trabajo:** nombre, correo, teléfono, el antro al que
  perteneces y si tu cuenta está activa o dada de baja.
- **Trabajo:** turnos asignados, asistencias registradas (hora, si fue por
  QR o a mano y quién la marcó) y las reservas que creaste a nombre de tus
  clientes, con su resultado.
- **Datos patrimoniales:** tus comisiones, pagos por día y, si las tienes,
  tus tarifas personalizadas. Los calcula la app para que tú y el antro
  tengan el mismo número; **quien te paga es el antro**, no AntroApp.

### 2.4 Si eres staff o gerente [prod]

- **Cuenta de trabajo:** nombre, correo, rol, antro y si está activa.
- **Registro de tu actividad:** quién registró, anuló, cobró, cerró o
  cuadró cada movimiento de caja y de la puerta, cuándo, y los motivos o
  notas que escribiste (por ejemplo, al anular un consumo).

### 2.5 Si eres dueño de un antro [prod]

- **Cuenta:** nombre y correo.
- **Datos de tu antro:** nombre, dirección, horario, ubicación, fotos y
  configuración (mesas, reglas de pago a RPs, depósito informativo).
- **Documentos de verificación:** comprobante fiscal o licencia de
  funcionamiento, foto del local y, de forma **opcional**, una
  identificación del dueño.
- **Registro de tu actividad** en la caja y en la configuración, igual que
  en 2.4.

> Nota para el abogado: una identificación oficial (por ejemplo, la INE)
> trae CURP, fecha de nacimiento, domicilio, fotografía y firma. Hoy,
> **si el antro se aprueba, la identificación se queda guardada sin
> plazo**; solo se borra si se rechaza la verificación
> (`app/api/admin/rechazar-verificacion/route.ts`). Ver 2.9 y 6.

### 2.6 Datos de otras personas (terceros)

- **[prod] Personas a cuyo nombre se reserva.** Un RP crea reservas con el
  nombre y teléfono de su cliente, y cualquier persona puede reservar sin
  cuenta con el teléfono de otra. Esa persona no ve este aviso en el
  momento en que se capturan sus datos.
- **[prod] Clientes sin reserva** (llegan a la puerta): el staff puede
  anotar su nombre en la cuenta de la mesa.
- **[pase 2] Personas invitadas a trabajar en un antro:** nombre, correo y,
  si se importa una lista, teléfono, escritos por quien invita.
- **[pase 3] [bandera `para_clubes`] Contacto comercial de `/para-clubes`:**
  nombre, antro, ciudad, correo, teléfono (opcional) y mensaje de quien se
  interesa por AntroApp.
- **[pase 3] [bandera `pos_ventas`] Nombre del mesero** que viene en el
  archivo de ventas que el antro importa de su sistema de punto de venta.

> Nota para el abogado: decidir cómo se le informa a quien no es usuario
> (aviso en el mensaje del RP, en el boleto, en la invitación) y qué
> obligación tiene quien da datos ajenos. Los Términos ya prohíben
> reservar a nombre de otro sin su permiso (`docs/legal/terminos.md` §4).

### 2.7 Datos técnicos de cualquier persona que use la app

- **[prod] Intentos de inicio de sesión:** guardamos una **huella**
  (hash SHA-256) de tu correo y de tu dirección IP, no el valor en claro,
  para bloquear 15 minutos el acceso tras varios intentos fallidos.
- **[prod] Errores de la app:** cuando una pantalla falla guardamos el
  mensaje de error, la pantalla, el tipo de navegador, la cuenta (si
  había sesión) y la huella de la IP.
- **[prod] Registros de nuestros proveedores:** el proveedor de cuentas
  (Supabase) guarda la IP y el navegador de cada sesión y una bitácora de
  accesos; el proveedor de alojamiento (Vercel) guarda la IP, la dirección
  de la página pedida y el navegador de cada petición.
- **[pase 2] Intentos de registro y de reserva sin cuenta:** huellas de la
  IP y del teléfono, para limitar abusos.
- **[pase 2] [bandera `NEXT_PUBLIC_CAPTCHA_TURNSTILE`] Verificación
  anti-robots:** Cloudflare recibe tu IP y señales de tu navegador.

> Nota para el abogado: las huellas son SHA-256 **sin sal** (`hashTexto`
> en `lib/supabase/servicio.ts`). Una IP o un teléfono de 10 dígitos se
> pueden recuperar probando todos los valores posibles, así que **no son
> irreversibles** y deben tratarse como datos personales seudonimizados,
> no como datos anónimos. El borrador anterior (`privacidad.md`) dice
> «cifrados de forma irreversible»: **no repetirlo**.
> [pendiente] Esta noche se diseña en dev agregar una sal secreta a esas
> huellas; no existe todavía.
>
> Ojo también: en producción el mensaje de error se guarda **sin limpiar**
> (podría traer un correo o un teléfono si la pantalla lo mostraba); la
> limpieza (`sinDatosPersonales`) llega con el pase 2.

### 2.8 Lo que se guarda en tu teléfono

Ver la sección 8 (cookies y almacenamiento local).

### 2.9 Datos sensibles, patrimoniales y de pago

- **Datos sensibles.** No te pedimos datos sensibles (origen, salud,
  creencias, preferencia sexual, etc.).
  - Sin embargo, algunos campos son **texto libre** que escribe el
    personal del antro (motivos de anulación, notas de cuadre, [pase 2]
    motivos de baja, [pase 3] motivos de bloqueo). Pedimos que solo se
    escriba lo necesario, pero la app no puede impedir que alguien anote un
    dato sensible.
- **Identificación del dueño** (opcional): ver 2.5.
- **Datos patrimoniales del RP:** comisiones, pagos por día y tarifas.
- **Tarjetas.** AntroApp **no cobra nada al cliente** y no guarda el
  número completo de ninguna tarjeta. Al registrar un pago, el staff puede
  escribir una **referencia** libre; la pantalla sugiere «últimos 4
  dígitos o folio» (`components/caja/hojas-mesa.tsx`).
- **Ubicación.** Si das permiso, tu teléfono usa tu ubicación para ordenar
  los antros por cercanía. **No se envía ni se guarda** (se queda en el
  navegador, `app/cliente/page.tsx`).

> Nota para el abogado: decidir si la identificación (y la posible foto y
> firma que trae) se trata como sensible, y si se pide consentimiento
> expreso. Decidir si el campo «referencia» se deja así (y se avisa) o se
> cambia a «folio de la terminal», sin dígitos de la tarjeta
> (`docs/privacidad-datos.md` §9.12). No escribir «no guardamos ningún dato
> de tarjetas» mientras el campo pida los últimos 4 dígitos.

### 2.10 Datos que llegan con los pases 2 y 3 (no existen en producción)

Se describen aquí para que el abogado los revise antes del pase; **no se
publican** hasta que estén en producción:

- **[pase 2]** Constancia de qué versión de términos y aviso aceptaste y
  cuándo (`aceptaciones_legales`, bandera `NEXT_PUBLIC_LEGALES`).
- **[pase 2]** Bandeja de correos enviados (destinatario, asunto y
  cuerpo), solo para el admin.
- **[pase 2]** Exportes CSV de reservas, consumos y comisiones con
  **teléfonos completos** para dueño y gerente.
- **[pase 2] [bandera `NEXT_PUBLIC_MENSUALIDAD`]** Datos de la mensualidad
  del antro en Stripe (ver 4.3).
- **[pase 3] [bandera `lista_negra`]** Lista de clientes bloqueados por un
  antro, con teléfono, nombre, **motivo escrito a mano** y, si el antro lo
  enciende, **bloqueo automático** por no llegar varias veces (no-show).
- **[pase 3] [bandera `antifraude`]** Revisión automática de patrones de
  reservas y consumo de los RPs.
- **[pase 3] [bandera `propinas`]** Reparto de propinas por persona.
- **[pase 3] [bandera `reportes_pdf`]** Reportes PDF.

> Nota para el abogado: la lista negra con bloqueo automático y la
> revisión antifraude son las partes de más riesgo (decisión automatizada,
> perfilado, el titular no se entera). Ver §9 y
> `docs/privacidad-datos.md` §7, riesgos 3 y 10.

---

## 3. Para qué usamos tus datos

### 3.1 Finalidades necesarias

Son las que dan origen a la relación contigo; sin ellas no podemos darte
el servicio:

1. Crear, administrar y proteger tu cuenta, y dejarte entrar según tu rol.
2. Registrar tu reserva, generar su código QR y permitir que el antro te
   encuentre y te reciba en la puerta. **El QR no garantiza la entrada**:
   el antro conserva su derecho de admisión (`docs/legal/reservas-y-qr.md`).
3. Llevar la caja del antro por mesa (consumos, pagos, cierres y cuadres)
   y dejar constancia de quién hizo cada movimiento.
4. Calcular y registrar las comisiones, pagos por día, turnos y
   asistencia de los RPs, para que el antro les pague en su nómina.
5. Verificar que un antro existe antes de publicarlo en el catálogo.
6. Seguridad: limitar intentos de acceso, detectar y corregir fallas,
   evitar abusos.
7. Atender tus solicitudes (incluidos tus derechos ARCO) y cumplir
   obligaciones legales o requerimientos de autoridad.

### 3.2 Finalidades secundarias

**Hoy AntroApp no usa tus datos para ninguna finalidad secundaria**: no
envía publicidad, no hace mercadotecnia, no vende ni renta datos, y no usa
herramientas de analítica o rastreo de terceros (no hay ninguna en
`package.json`).

[Por definir con Diego: si en el futuro se quieren usar datos para
promociones o estadísticas, se agregan aquí antes de empezar, con el
mecanismo para negarse.]

> Nota para el abogado: el admin de AntroApp ve un tablero que compara, por
> antro, las reservas con consumo traídas por RP contra las orgánicas,
> para detectar sub-reporte («Alertas de reporte», `app/admin/page.tsx`).
> Son cifras por antro, no por persona. Decidir si basta con la finalidad
> necesaria 6 o hace falta mencionarlo.

### 3.3 Cómo negarte a las finalidades secundarias

Mientras no existan finalidades secundarias no hay nada a qué negarse. Si
se agregan, podrás negarte escribiendo a **[correo de privacidad]**, y
negarte no afectará el servicio.

---

## 4. Con quién compartimos tus datos

### 4.1 Dentro del antro y de AntroApp [prod]

- **El antro donde reservas** (su dueño, gerentes y staff): tu nombre,
  teléfono, reserva, entrada y consumo, para recibirte y llevar su caja.
- **El RP que hizo tu reserva:** tu nombre y teléfono (los capturó él), si
  llegaste y, según la regla del antro (hoy: estado y monto), cuánto
  consumió tu mesa, para calcular su comisión. Un RP no ve las reservas de
  otros RPs ni las que hiciste por tu cuenta.
- **El dueño de un grupo de antros**, si el antro pertenece a uno: ve la
  caja y los números de los antros de su grupo.
- **El personal de AntroApp (administración):** puede ver los datos de
  todos los antros para dar soporte, verificar antros y mantener la
  plataforma.
- **Quien tenga el enlace de tu boleto** (`/r/<código>`): ve tu **nombre
  completo**, el antro, la fecha, el número de personas y el estado. No ve
  tu teléfono ni tu consumo. Si reenvías el enlace, quien lo reciba lo
  verá.
- **Si eres RP o personal:** el dueño, los gerentes y el staff de tu antro
  ven tu nombre y teléfono; **solo el gerente, el dueño y AntroApp** ven
  tus comisiones y pagos (el staff no).
- Ningún antro ve datos de otro antro (salvo el dueño de un grupo, sobre
  los antros de su grupo).

> Nota para el abogado [R/E]: si AntroApp es encargado, el antro no es un
> «tercero con quien se comparte», sino el responsable. Revisar también si
> la consulta del dueño del grupo es una **remisión** o una
> **transferencia** entre responsables distintos. El borrador anterior no
> menciona al dueño del grupo ni al admin (`docs/privacidad-datos.md`
> §3, notas).

### 4.2 Proveedores que tratan datos por cuenta de AntroApp

| Proveedor | Qué hace | Qué datos | Dónde | Estado |
|---|---|---|---|---|
| **Supabase** | Base de datos, cuentas y archivos | Todos los de la sección 2 | **Canadá** (AWS `ca-central-1`) | [prod] |
| **Vercel** | Alojamiento de la app | Los datos pasan por sus servidores; guarda IP, página y navegador | [región por confirmar en el panel de Vercel] | [prod] |
| **Cloudflare** | Red frente a Supabase | Tráfico hacia la base (de ahí se lee la IP) | [por confirmar] | [prod] (infraestructura de Supabase) [por confirmar] |
| **Cloudflare Turnstile** | Verificación anti-robots | IP y señales del navegador | Fuera de México | [pase 2] [bandera] |
| **Stripe** | Cobro de la mensualidad **del antro** | Nombre del antro y correo de quien abre el pago; la tarjeta la captura Stripe directamente | Fuera de México | [pase 2] [bandera] |
| **Resend** | Envío de correos de la app (invitaciones, alertas) | Destinatario, asunto y cuerpo | Fuera de México | [pase 2], solo con `CORREO_MODO=enviar` (por defecto no envía) |

Los correos de confirmación de cuenta y de recuperación de contraseña los
envía el proveedor de cuentas (Supabase Auth). [Por confirmar con Diego:
si usa el servidor de correo de Supabase o uno propio.]

> Nota para el abogado: confirmar con cada proveedor su contrato de
> tratamiento de datos (DPA) y región. Las fuentes usadas por la app
> (`next/font`) se descargan al compilar y se sirven desde Vercel; no hay
> peticiones a Google en tiempo de uso.

### 4.3 WhatsApp (Meta) [prod]

La app **no usa la API de WhatsApp ni envía mensajes por su cuenta**.
Cuando tú, tu RP o el antro tocan «Compartir por WhatsApp», el teléfono
abre WhatsApp con un mensaje ya escrito (con el enlace a tu boleto y, si
lo manda el RP, dirigido a tu número). El mensaje solo sale si esa persona
decide enviarlo, y a partir de ahí lo trata Meta según sus propias
políticas.

[pase 3] [bandera `whatsapp`] El antro podrá tener plantillas propias para
escribirte (confirmación, recordatorio, no llegada), con el mismo
mecanismo de enlace.

### 4.4 Autoridades

Compartimos datos con autoridades competentes cuando una ley o una orden
de autoridad lo exija.

### 4.5 Transferencias internacionales

Tus datos se guardan en **Canadá** (Supabase) y pasan por servidores de
proveedores en **[Estados Unidos / región de Vercel por confirmar]**. Al
usar AntroApp, tus datos salen de México.

> Nota para el abogado: decidir si basta con informar estas
> transferencias o si hace falta consentimiento expreso, y si conviene
> mover el proyecto de Supabase a otra región (`docs/privacidad-datos.md`
> §9.3). Ningún aviso lo dice hoy (riesgo 2).

**No vendemos ni rentamos tus datos personales.**

---

## 5. Dónde se guardan y cómo los protegemos

Los datos se guardan en la base de datos y el almacenamiento de archivos
de Supabase (Canadá). Medidas que aplicamos hoy [prod]:

- **Acceso por rol y por antro**, aplicado en la propia base de datos
  (reglas de seguridad por fila), no solo en las pantallas: cada persona
  solo ve lo de su antro y su función.
- **Candados en la base** para que nadie cambie su propio rol o antro,
  para que la caja no se pueda borrar (los movimientos se anulan con
  motivo y quedan registrados) y para que los cálculos de comisiones se
  hagan dentro de la base.
- **Conexiones cifradas** (HTTPS) y cabeceras de seguridad en la app.
- **Contraseñas** guardadas por el proveedor de cuentas como valores
  cifrados; nadie, ni AntroApp, las puede leer.
- **Límite de intentos** de inicio de sesión (bloqueo de 15 minutos).
- **Documentos de verificación** en un almacenamiento **privado**; solo el
  dueño de ese antro y AntroApp los ven, con enlaces temporales de pocos
  minutos.
- La app instalable **no guarda en caché páginas ni datos** (solo una
  página de «Sin conexión»).

Ningún sistema es infalible. Si detectamos una vulneración de seguridad
que afecte de forma significativa tus derechos, te lo informaremos
[medio y plazo a definir con el abogado, según la ley vigente].

> Nota para el abogado — lo que **no** se debe afirmar o hay que matizar:
> - Las huellas de correo, IP y teléfono son SHA-256 **sin sal**: no decir
>   «irreversible» ni «anónimo» (ver 2.7).
> - Las **fotos del antro** son públicas: quien tenga la dirección exacta
>   de una foto la puede ver, y en producción el listado del almacenamiento
>   de fotos es público (se cierra en el pase 2). Si una foto muestra
>   personas reconocibles, son públicas [por confirmar con Diego].
> - El personal de AntroApp con acceso de administración, y quien tenga
>   las llaves del proyecto, ve **todos** los datos.
> - Hay **respaldos de producción en una computadora**, en archivos sin
>   cifrar y sin plazo de borrado (`docs/privacidad-datos.md` §2.8).
>   [pendiente] Esta noche se trabaja en dev un respaldo externo cifrado;
>   no existe todavía. Decidir dónde se guardan, cifrado y plazo antes de
>   publicar algo como «respaldos cifrados».
> - No hay «registros de auditoría» de **lectura** de datos: se registra
>   quién **hizo** cada movimiento de caja y puerta, no quién **vio** una
>   reserva.

---

## 6. Cuánto tiempo guardamos tus datos

**Hoy, en producción, casi nada se borra de forma automática.** Los datos
se conservan mientras la cuenta o el antro estén activos y, por ahora, sin
fecha de borrado. Lo único que se borra hoy es:

- Los documentos de verificación de un antro **rechazado** (al
  rechazarse).
- Los datos que AntroApp borre a mano al atender una solicitud tuya (ver
  sección 7).

Plazos propuestos (decisión de Diego y el abogado):

| Dato | Hoy [prod] | Plazo | Sugerencia técnica |
|---|---|---|---|
| Cuenta (cliente, RP, personal, dueño) | Sin borrado | [plazo a definir] | [Mientras esté activa y 12 meses después del último uso] |
| Reservas: nombre y teléfono | Sin borrado | [plazo a definir] | [Anonimizar nombre y teléfono a los N meses de la noche; la puerta y la comisión ya no los necesitan] |
| Caja (consumos, pagos, cuadres) | Sin borrado (no se puede borrar, por diseño) | [plazo a definir] | [Lo que exija la ley fiscal al antro (¿5 años?), conservando montos y anonimizando nombres] |
| Nómina del RP (comisiones, pagos, tarifas) | Sin borrado | [plazo a definir] | [El plazo laboral o fiscal que indique el abogado] |
| Turnos y asistencia | Sin borrado | [plazo a definir] | [Igual que la nómina] |
| Documentos de verificación aprobados (incluye la identificación) | Para siempre | [plazo a definir] | [Borrar la identificación al aprobar, o a los N meses] |
| Intentos de inicio de sesión (huellas) | **Sin borrado** | [plazo a definir] | [30 días, automático] |
| Errores de la app | **Sin borrado** | [plazo a definir] | [90 días, automático] |
| Registros de Supabase y Vercel | Los define cada proveedor | [por confirmar con cada proveedor] | — |

> Nota para el abogado: el borrador anterior promete «30 días» para los
> intentos y «90 días» para los errores; **hoy ninguno se cumple** (no
> existe la función ni la tarea en producción). Con el pase 2 llega
> `antiabuso_limpiar()` para los intentos, pero **se corre a mano** cada
> semana (`docs/operacion.md`), y se borran solos a los 30 días la bandeja
> de correos y a los 7 días algunos intentos (`docs/privacidad-datos.md`
> §4). Lista negra, antifraude, invitaciones y bitácoras no tienen plazo
> ni en los pases 2 y 3.
> [pendiente] Esta noche se diseña en dev una purga por plazos detrás de
> una bandera; no existe todavía. Hasta que esté en producción, el aviso
> no debe prometer plazos automáticos.

---

## 7. Tus derechos ARCO y cómo revocar tu consentimiento

Tienes derecho a **Acceder** a tus datos, **Rectificarlos** si están mal o
incompletos, **Cancelarlos** cuando consideres que no se usan
adecuadamente, y **Oponerte** a su uso para fines específicos. También
puedes **revocar tu consentimiento** y pedir que **limitemos el uso o la
divulgación** de tus datos.

### 7.1 Lo que puedes hacer tú mismo en la app hoy [prod]

- **Cliente con cuenta:** ver tu perfil y tus reservas con su consumo en
  «Mi perfil» (`/cliente/perfil`), y cambiar tu contraseña.
- **RP:** ver tus reservas, turnos y nómina en tu panel.
- **Dueño:** ver y corregir los datos de tu antro en tu panel.

No hay todavía un botón para descargar tus datos, corregir tu nombre o
teléfono, ni borrar tu cuenta. Todo eso se pide por correo.

### 7.2 Cómo presentar una solicitud

Escribe a **[correo de privacidad]** con:

1. Tu nombre y un medio para responderte.
2. Un documento que acredite tu identidad (o la de tu representante, con
   el documento que lo acredite). [El abogado define qué se acepta y cómo
   se protege esa copia.]
3. Qué derecho quieres ejercer y sobre qué datos.
4. Lo que nos ayude a encontrarlos: el correo de tu cuenta o, si
   reservaste sin cuenta, **el código de tu reserva** y el teléfono que
   usaste.

Te responderemos en un plazo máximo de **[20 días hábiles — confirmar con
la ley vigente]** y, si procede, lo haremos efectivo dentro de los
**[15 días hábiles — confirmar]** siguientes. Las solicitudes las atiende
a mano el personal de AntroApp.

### 7.3 Límites que debes conocer

- **Movimientos de caja:** por diseño no se borran (evita fraudes en el
  antro), y el antro puede estar obligado a conservarlos. En esos casos,
  **anonimizamos** tus datos (quitamos tu nombre y teléfono) en lugar de
  borrar el movimiento.
- **Reservas sin cuenta:** como no están ligadas a una cuenta, necesitamos
  confirmar que el teléfono o la reserva son tuyos antes de entregarte o
  borrar sus datos. [Mecanismo a definir con el abogado.]
- **Nómina del RP:** puede tener que conservarse por obligaciones del
  antro.

> Nota para el abogado: lo que existe hoy para atender ARCO es solo
> manual (SQL o la llave de servicio, por el admin). Borrar una cuenta con
> reservas, comisiones o pagos **falla** por llaves foráneas, y la caja no
> se puede borrar; lo único posible es **anonimizar**, y **no hay
> procedimiento escrito** (qué columnas, qué valor, quién lo corre, con
> qué bitácora; `docs/privacidad-datos.md` §6 y §9.7).
> [pendiente] Esta noche se trabaja en dev una baja de cliente detrás de
> una bandera; no existe todavía. **No prometer** una función de «borrar
> mi cuenta» ni un plazo de borrado automático hasta que esté en
> producción.
>
> [R/E] Si AntroApp es encargado para las reservas, decir aquí que la
> solicitud se puede presentar ante el antro o ante AntroApp, y que
> AntroApp la canaliza al antro.

### 7.4 Revocar tu consentimiento

Puedes revocar tu consentimiento con el mismo procedimiento de 7.2. Si la
revocación afecta una finalidad necesaria (por ejemplo, tu cuenta o una
reserva vigente), ya no podremos darte ese servicio. La revocación no
alcanza los datos que debamos conservar por ley.

### 7.5 Limitar el uso o divulgación

[Por definir con el abogado: medio para pedirlo. Hoy no hay finalidades
secundarias ni envíos de publicidad que limitar; la vía es el correo de
7.2.]

---

## 8. Cookies y almacenamiento en tu teléfono

**No usamos cookies de publicidad ni de rastreo, ni herramientas de
analítica de terceros.** Lo que se guarda en tu navegador o teléfono es:

| Qué | Para qué | Cuándo se borra | Estado |
|---|---|---|---|
| Cookies de sesión del proveedor de cuentas (Supabase) | Mantener tu sesión iniciada | Al cerrar sesión o al vencer | [prod] |
| Caché de la app instalable (service worker) | Mostrar una página de «Sin conexión»; **no guarda datos ni páginas con datos** | Con cada versión de la app | [prod] |
| Ubicación (solo si das permiso) | Ordenar antros por cercanía; no sale del teléfono ni se guarda | No se guarda | [prod] |
| Boletos de reservas sin cuenta (`localStorage`) | Que puedas volver a ver tu QR esa noche: código, antro, zona, fecha y personas, sin nombre ni teléfono | Al terminar la noche (08:00) o al cerrar sesión | [pase 2] |
| Cola de caja sin conexión (IndexedDB, teléfono del personal) | Guardar movimientos de caja hasta que haya señal: montos, concepto y la referencia del pago | Al enviarse; si no se envían, se marcan vencidos | [pase 2] |
| Copia de la noche para la puerta (IndexedDB, teléfono del personal) | Recibir clientes sin señal: nombre del cliente y de su RP, personas y una huella del QR, sin teléfono | A las 08:00, al cerrar sesión o si entra otra cuenta | [pase 3] [bandera `escaner_respaldo`] |
| Funciones activas del antro (`localStorage`) | Saber qué pantallas mostrar | Se reemplaza | [pase 3] |

> Nota para el abogado: los **archivos CSV y PDF** que descargan el dueño
> y el gerente [pase 2/pase 3] traen nombres y teléfonos completos; desde
> que se descargan quedan fuera del control de AntroApp. Decidir si el
> aviso lo dice y si la responsabilidad pasa al antro.

---

## 9. Decisiones automatizadas

**[prod]** Hoy AntroApp no toma decisiones automatizadas sobre ti con
efectos en tus derechos. La comisión del RP se calcula con reglas fijas
que configura el antro.

> Nota para el abogado [pase 3]: con la bandera `lista_negra`, un antro
> podrá **bloquear automáticamente** las reservas de un teléfono que no
> llegó varias veces, sin que el cliente lo sepa ni tenga un medio de
> impugnación. Con la bandera `antifraude`, se revisan automáticamente los
> patrones de los RPs (perfilado) sin que el RP lo sepa. Antes de encender
> cualquiera de las dos hay que decidir: si se permite, qué aviso
> específico lleva, plazo máximo, medio para pedir revisión humana y si el
> motivo libre se cambia por categorías fijas (`docs/privacidad-datos.md`
> §9.5 y §9.10).

---

## 10. Menores de edad

AntroApp es solo para **personas mayores de 18 años**
(`docs/legal/terminos.md` §2). La app **no pide edad ni identificación al
cliente**; la edad mínima la revisa cada antro en la puerta. Si sabemos que
recabamos datos de un menor, los borraremos [procedimiento a definir].

> Nota para el abogado: confirmar si basta con declararlo
> (`docs/legal/README.md`, pregunta 3).

---

## 11. Cambios a este aviso

Podemos cambiar este aviso por cambios en la ley, en nuestros servicios o
en nuestros proveedores. Publicaremos la versión vigente en
**[dirección de la página: /privacidad]** con su fecha de última
actualización, y si el cambio es importante te lo avisaremos en la app y,
cuando haga falta, te pediremos aceptarlo de nuevo.

> Nota para el abogado: hoy no hay página `/privacidad` en producción ni
> mecanismo para pedir que se acepte otra vez. Con el pase 2 y
> `NEXT_PUBLIC_LEGALES` existen ambos: cada versión se registra en
> `versiones_legales` y a quien aceptó una anterior se le pide aceptar de
> nuevo (`docs/legal/README.md`), pero solo en el registro del cliente y en
> la primera entrada del RP.

---

## 12. Autoridad

Si consideras que tu derecho a la protección de datos personales fue
vulnerado, puedes acudir a **[autoridad competente según la ley vigente —
confirmar con el abogado; el INAI desapareció en 2025]**.

---

## 13. Fecha de última actualización

Versión **[número de versión, igual a `VERSION_LEGAL`]**. Última
actualización: **[fecha de publicación]**.

(Borrador base del 28/11/2026, no publicado.)

---

## Anexo A. Fuente en el código o en las docs, por afirmación

Para verificar cada afirmación importante antes de publicar. «master» =
producción.

| Afirmación | Sección | Fuente |
|---|---|---|
| No hay aviso de privacidad en producción | Intro, 0.3 | `git grep -i privacidad master -- app components lib` (sin resultados); `docs/privacidad-datos.md` §1 |
| El cliente da nombre, teléfono (opcional) y correo al registrarse | 2.1 | `master:app/cliente/signup/page.tsx` (insert en `profiles`) |
| La reserva sin cuenta pide nombre y teléfono, nace orgánica y pendiente | 2.2 | `master:app/cliente/reservar/page.tsx` (insert en `reservations`); CLAUDE.md §5 |
| Datos de puerta y mesa de la reserva | 2.1 | `docs/privacidad-datos.md` §2.1 |
| El RP crea reservas con nombre y teléfono del cliente | 2.3, 2.6 | `master:app/rp/panel/page.tsx`; CLAUDE.md §3 |
| Nómina del RP: comisiones, pagos por día, tarifas personalizadas; el staff no las ve | 2.3, 4.1 | `docs/privacidad-datos.md` §2.2 y §3; CLAUDE.md §3 y §5 |
| Registro de quién hizo cada movimiento y motivos libres | 2.4 | `docs/privacidad-datos.md` §2.3; triggers `caja_sin_borrar` (`master:sql/2026-11-20-caja-por-mesa.sql`) |
| El dueño da nombre y correo; el antro nace con nombre, dirección y horario | 2.5 | `master:app/dueno/signup/page.tsx` |
| Documentos: comprobante, foto del local, identificación opcional | 2.5 | `master:lib/verificacion.ts` |
| La identificación solo se borra al rechazar | 2.5, 6 | `master:app/api/admin/rechazar-verificacion/route.ts` |
| Walk-ins con nombre en la cuenta de mesa | 2.6 | `master:components/caja/hojas-mesa.tsx` («Nombre del cliente») |
| Invitaciones, `/para-clubes`, POS | 2.6 | `docs/privacidad-datos.md` §2.2–§2.4 (todo [pase 2]/[pase 3]) |
| Huellas SHA-256 sin sal de correo e IP | 2.7, 5 | `master:lib/supabase/servicio.ts` (`hashTexto`); `master:app/api/auth/login/route.ts` |
| Bloqueo de 15 minutos por intentos | 2.7, 5 | `master:lib/domain/login.ts` (`VENTANA_MINUTOS`, `MAX_FALLOS_*`) |
| Errores: mensaje, ruta, navegador, cuenta, huella de IP; sin limpiar en prod | 2.7 | `master:app/api/errores/route.ts`; `docs/privacidad-datos.md` §7 riesgo 6 |
| IP y navegador en sesiones de Supabase Auth | 2.7 | `docs/privacidad-datos.md` §2.1 (columnas de `auth.sessions` en el catálogo de prod) |
| Referencia de pago «Últimos 4 dígitos o folio» | 2.9 | `master:components/caja/hojas-mesa.tsx` (línea 289 en `master`, 399 en la rama) |
| La ubicación no sale del teléfono | 2.9, 8 | `master:app/cliente/page.tsx` (`navigator.geolocation`) |
| Sin analítica ni rastreo de terceros | 3.2, 8 | `master:package.json` (dependencias); `docs/privacidad-datos.md` §5 |
| Lo que ve cada rol, dueño del grupo y admin | 4.1 | `docs/privacidad-datos.md` §3; `docs/auditoria-rls.md` |
| Boleto público con nombre completo, sin teléfono | 4.1 | `obtener_reserva_por_qr` (`master:sql/2026-09-22-fugas-criticas.sql`); `master:app/r/[codigo]/page.tsx` |
| Supabase en Canadá (`ca-central-1`) | 4.2, 4.5, 5 | Host del pooler de `DATABASE_URL_PROD` en `.env.dev` (confirmado el 28/11/2026, solo el host) |
| Región de Vercel | 4.2, 4.5 | **Sin confirmar** (panel de Vercel); `vercel.json` no está en `master` |
| Turnstile, Stripe, Resend solo con pase 2 y bandera | 4.2 | `docs/privacidad-datos.md` §5; `master:package.json` no trae ninguno |
| WhatsApp solo por enlace `wa.me`, sin API | 4.3 | `master:lib/domain/compartir.ts`, `master:lib/domain/rp-reservas.ts` |
| Fuentes servidas sin petición a Google en tiempo de uso | 4.2 | `master:app/layout.tsx` (`next/font/google`, se descargan al compilar) |
| Cabeceras de seguridad | 5 | `master:next.config.ts` (`CABECERAS`) |
| La app instalable solo guarda `/offline.html` | 5, 8 | `master:public/sw.js` |
| Documentos en bucket privado con URL firmada | 5 | CLAUDE.md §6; restrictiva `verificacion_docs_restrictiva` |
| Fotos públicas y listado del bucket abierto en prod | 5 | `docs/auditoria-rls.md`, hallazgo 9; `docs/privacidad-datos.md` §2.7 |
| Respaldos locales sin cifrar | 5 | `docs/privacidad-datos.md` §2.8 |
| En prod nada se borra solo | 6 | `docs/privacidad-datos.md` §4 (catálogo de prod) |
| `antiabuso_limpiar()` es manual y solo desde el pase 2 | 6 | `docs/operacion.md` («Cada semana»); `docs/privacidad-datos.md` §4 |
| ARCO solo a mano; borrar falla por llaves foráneas | 7 | `docs/privacidad-datos.md` §6 |
| En prod no se usa `localStorage` ni IndexedDB | 8 | `git grep -E "localStorage|sessionStorage|indexedDB" master -- app components lib` (sin resultados) |
| Almacenamiento local de los pases 2 y 3 | 8 | `lib/boletos-guardados.ts`, `lib/caja-cola.ts`, `lib/puerta-respaldo.ts`, `lib/funciones.ts` (rama, no `master`) |
| Lista negra y antifraude | 2.10, 9 | `sql/post-junta-3/40-lista-negra.sql`, `sql/post-junta-3/30-antifraude-rps.sql` |
| Mayores de 18 | 10 | `docs/legal/terminos.md` §2 |
| Mecanismo de versiones y reaceptación | 11 | `docs/legal/README.md`; `sql/post-junta/05-legales.sql` |

## Anexo B. Lo que el aviso NO debe prometer hasta que exista

1. Que las huellas de correo, IP o teléfono son «irreversibles» o
   «anónimas» (hoy SHA-256 sin sal; la sal es [pendiente]).
2. Plazos de borrado automático (30 días, 90 días o cualquier otro):
   en producción no hay ninguno; la purga por plazos es [pendiente].
3. Un botón o función para descargar, corregir o borrar tu cuenta: la baja
   de cliente es [pendiente]; hoy todo es manual por correo.
4. Que «no guardamos ningún dato de tarjetas», mientras el campo de
   referencia pida los últimos 4 dígitos.
5. Que los respaldos están cifrados (hoy hay respaldos locales en claro;
   el respaldo externo cifrado es [pendiente]).
6. Que existen «registros de auditoría» de quién **ve** tus datos (solo se
   registra quién hace movimientos de caja y puerta).
7. Que las fotos del antro son privadas o que el listado de archivos está
   cerrado (se cierra en el pase 2).
8. Que se pide tu aceptación en cada punto donde se recaban datos (hoy en
   ninguno; con el pase 2, solo en el registro del cliente y la primera
   entrada del RP).
9. Que el antro o AntroApp te avisarán si te bloquean, o que puedes
   impugnar un bloqueo (la lista negra [pase 3] no tiene ese medio).
10. Que los datos se guardan en México.
11. Que el CAPTCHA, Stripe, Resend, los exportes, la lista negra, el
    antifraude, las propinas, el POS o el almacenamiento local de boletos,
    caja y puerta están activos, mientras no se haga el pase y no se
    encienda la bandera correspondiente.
12. Que la caja incremental u otros cambios de esta noche cambian algo del
    tratamiento: son [pendiente] y no cambian este aviso mientras no
    estén en producción.

## Anexo C. Decisiones abiertas marcadas en el borrador

| # | Decisión | Sección |
|---|---|---|
| 1 | Ley, reglamento y autoridad vigentes (¿aplica la ley de 2025?) | 0.1, 7.2, 12 |
| 2 | AntroApp responsable o encargado, por tipo de dato [R/E]; contrato con cada antro | 0.2, 1, 4.1, 7.3 |
| 3 | Dónde y cómo se informa y se pide la aceptación (reserva sin cuenta, boleto, mensaje del RP, dueño, personal, invitados) | 0.3, 2.6 |
| 4 | Consentimiento expreso: datos patrimoniales del RP, identificación, transferencia internacional | 0.4, 2.9, 4.5 |
| 5 | Razón social, domicilio, correo de privacidad, cargo responsable | 1, 7.2 |
| 6 | Si se pide la razón social y un contacto de privacidad a cada antro | 1 |
| 7 | Tratamiento y plazo de la identificación del dueño | 2.5, 2.9, 6 |
| 8 | Campo «referencia» del pago con tarjeta | 2.9 |
| 9 | Plazos de conservación de cada dato | 6 |
| 10 | Procedimiento de anonimización y de acreditación de un teléfono sin cuenta | 7.2, 7.3 |
| 11 | Si el dueño del grupo es remisión o transferencia | 4.1 |
| 12 | Región de Vercel, papel de Cloudflare frente a Supabase, SMTP de Supabase Auth; mover o no la región de Supabase | 4.2, 4.5 |
| 13 | Medio y plazo para avisar de una vulneración | 5 |
| 14 | Respaldos locales: dónde, cifrado y plazo | 5 |
| 15 | Personas reconocibles en las fotos públicas | 5 |
| 16 | Lista negra con bloqueo automático y antifraude: si se permiten y con qué garantías | 2.10, 9 |
| 17 | Exportes con teléfono completo y responsabilidad de la copia | 8 |
| 18 | Menores de edad | 10 |
| 19 | Finalidades secundarias futuras | 3.2 |

---

> ## ⚠ BORRADOR PARA REVISIÓN DE UN ABOGADO. NO PUBLICAR.
>
> Borrador base del 28/11/2026 (rama `post-junta-6`). Describe lo que la
> app hace en producción ese día y marca lo que llega con los pases 2 y 3.
> Antes de publicarlo: revisión legal, datos entre corchetes completos,
> notas para el abogado borradas y partes [pase 2]/[pase 3] ajustadas a lo
> que esté en producción.
