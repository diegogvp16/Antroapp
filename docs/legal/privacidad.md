# Aviso de privacidad integral de AntroApp

**BORRADOR: requiere revisión de un abogado. No es asesoría legal.** Redactado con base en la Ley Federal de Protección de Datos Personales en Posesión de los Particulares; el abogado debe confirmar la versión vigente de la ley, su reglamento y la autoridad competente.

Versión: borrador del 24 de noviembre de 2026, corregido el 28 de noviembre de 2026 para que no afirme nada que la app no haga. Lo marcado «[Pendiente de revisión legal: …]» lo decide el abogado. El borrador completo para el abogado es `docs/legal/aviso-privacidad-borrador.md`. Última actualización: [fecha de publicación].

## 1. Responsable

[Razón social] («AntroApp»), con domicilio en [domicilio], es responsable del tratamiento de tus datos personales. Contacto para temas de privacidad: [correo de privacidad].

## 2. Qué datos recabamos

Según cómo uses la plataforma:

**Si eres cliente:**

- Nombre y teléfono, y correo electrónico y contraseña si creas una cuenta (la contraseña se guarda cifrada; nadie la puede leer).
- Datos de tus reservas: antro, fecha, número de personas, código QR, si llegaste y a qué hora.
- Lo que consumió tu mesa y la forma de pago que registró el antro (efectivo, tarjeta u otro). La app no cobra ni procesa tarjetas: el cobro lo hace el antro con su terminal. Cuando el antro registra un pago con tarjeta, puede anotar una referencia libre, que la pantalla sugiere como «Últimos 4 dígitos o folio». [Pendiente de revisión legal: decidir si ese campo deja de sugerir dígitos de la tarjeta, o si el aviso dice que se pueden guardar los últimos 4.]

**Si eres RP, staff, gerente o dueño:**

- Nombre, teléfono y correo de tu cuenta de trabajo.
- Turnos, asistencia, reservas y consumos que trajiste (RP).
- Comisiones, pagos por día y tarifas personales (RP). Son **datos patrimoniales**.
- Registro de lo que hiciste en la caja y en la puerta (quién registró, anuló o cuadró, y cuándo).
- Si eres dueño: los documentos que subes para verificar tu antro (comprobante fiscal o licencia, foto del local e, opcionalmente, una identificación).

**De cualquier persona que use la app:**

- Datos técnicos para seguridad: dirección IP y correo guardados como huella (hash SHA-256), no en texto claro, al iniciar sesión o registrarte, para limitar intentos; errores de la app con el tipo de navegador. [Pendiente de revisión legal: hoy esa huella no lleva sal, así que se puede revertir probando valores; no se debe decir «irreversible» ni «cifrado» mientras no se active la pimienta (`docs/hashes-con-sal.md`).]
- Si la verificación anti-robots (CAPTCHA) está activa en la plataforma, Cloudflare recibe tu IP y datos de tu navegador para confirmar que eres una persona. Se activa para toda la plataforma, no por antro. [Pendiente de revisión legal: hoy está apagada.]

**No recabamos datos personales sensibles.** Tu ubicación solo se usa en tu teléfono para ordenar los antros por cercanía, si das permiso; no se envía ni se guarda.

## 3. Para qué los usamos

**Finalidades necesarias** (sin ellas no podemos darte el servicio):

1. Crear y administrar tu cuenta.
2. Registrar tu reserva y que el antro te reciba en la puerta.
3. Registrar la caja del antro y calcular comisiones y pagos de su equipo.
4. Seguridad: evitar accesos indebidos, abuso y fraude.
5. Atender tus solicitudes y cumplir obligaciones legales.

**Finalidades secundarias** (puedes negarte sin perder el servicio):

1. Estadísticas generales para mejorar la plataforma, sin identificarte.
2. [Por definir: avisos o promociones. Hoy la app no envía publicidad.]

Para negarte a las finalidades secundarias escribe a [correo de privacidad].

## 4. Con quién compartimos tus datos

- **El antro donde reservas** (su dueño, gerentes y staff): tu nombre, teléfono, reserva y consumo, para recibirte y llevar su caja.
- **El RP que hizo tu reserva**: tu nombre y teléfono (los capturó él al reservar), si llegaste y, según lo decida el antro, el monto de tu mesa, para calcular su comisión. Un RP no ve las reservas de otros RPs ni las que hiciste por tu cuenta.
- **Proveedores que nos dan servicio** y tratan los datos solo por nuestra cuenta: Supabase (base de datos y cuentas), Vercel (alojamiento de la app), Cloudflare (verificación anti-robots, si está activa), Stripe (solo datos de cobro del antro, si está activo) y [proveedor de correo, si se activa]. La base de datos y las cuentas están en Canadá (Supabase, región `ca-central-1`): es una transferencia fuera de México. [Pendiente de revisión legal: confirmar las regiones de Vercel y de los demás, y si la transferencia necesita consentimiento.]
- **Autoridades**, cuando la ley lo exija.

No vendemos tus datos.

## 5. Tus derechos ARCO y cómo ejercerlos

Puedes **Acceder** a tus datos, **Rectificarlos** si están mal, **Cancelarlos** cuando ya no sean necesarios y **Oponerte** a su uso para fines específicos. También puedes revocar tu consentimiento y limitar el uso o divulgación de tus datos.

Para ejercerlos, envía un correo a [correo de privacidad] con:

1. Tu nombre y un medio para responderte.
2. Una copia de tu identificación (o la de tu representante y el documento que lo acredite).
3. Qué derecho quieres ejercer y sobre qué datos.
4. Cualquier dato que nos ayude a encontrarlos (por ejemplo, el correo de tu cuenta o el código de tu reserva).

Te responderemos en un plazo máximo de [20 días hábiles — confirmar con la ley vigente] y, si procede, lo haremos efectivo dentro de los [15 días hábiles] siguientes.

Algunos datos no se pueden borrar de inmediato, por ejemplo los movimientos de caja de un antro (que por diseño no se borran, para evitar fraudes) o lo que el antro deba conservar por obligaciones fiscales. [Pendiente de revisión legal: hoy la app no tiene una función para borrar ni anonimizar los datos de una persona; una solicitud se atiende a mano. Definir el procedimiento y qué se conserva.]

## 6. Cuánto tiempo los guardamos

**Hoy la app no borra automáticamente ningún dato personal**: cuentas, reservas, caja, intentos de inicio de sesión y registro, y registros de errores se conservan mientras no se borren a mano.

[Pendiente de revisión legal: los plazos los definen el abogado y los antros. Propuesta para discutir, que **no** es lo que la app hace hoy:

- Cuenta: mientras esté activa y [12 meses] después de la última vez que la usaste.
- Reservas y caja: [5 años], por las obligaciones fiscales del antro.
- Intentos de inicio de sesión y registro: [30 días].
- Registros técnicos de errores: [90 días].

Este aviso solo podrá dar plazos cuando la app los cumpla de verdad. Hay un mecanismo de borrado por plazos en desarrollo, apagado (`docs/retencion.md`).]

## 7. Cookies y almacenamiento en tu teléfono

Usamos cookies y almacenamiento local **solo para mantener tu sesión iniciada y recordar preferencias de la app**. No usamos cookies de publicidad ni de rastreo de terceros.

## 8. Seguridad

Protegemos tus datos con acceso por roles (cada persona solo ve lo de su antro y su función), conexiones cifradas, contraseñas cifradas y registros de auditoría. Ningún sistema es infalible. [Pendiente de revisión legal: cómo y en qué plazo se avisa de un incidente de seguridad. Hoy no hay un procedimiento escrito.]

## 9. Cambios a este aviso

Si cambiamos este aviso te lo diremos en la app y, cuando sea necesario, te pediremos aceptarlo de nuevo.

## 10. Autoridad

Si crees que tu derecho a la protección de datos fue vulnerado, puedes acudir a [autoridad competente según la ley vigente — confirmar con abogado].
