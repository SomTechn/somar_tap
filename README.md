# Somar Tap

Catálogo digital y sistema de pedidos para comercios de Honduras, de cualquier rubro (comida, ropa, zapatos, accesorios, servicios). Empieza gratis como catálogo con pedido por WhatsApp y crece hasta un sistema completo con ticket y seguimiento.

Parte de **Somar Labs**. Plan del producto y modelo de monetización: ver el documento "Somar Tap — Plan del producto y modelo de monetización".

## Stack

- HTML, CSS y JavaScript puro (sin frameworks ni build)
- Supabase: Auth (correo y contraseña), Postgres con RLS, Storage
- Vercel con despliegue automático desde GitHub

## Estructura

```
index.html        Página de inicio con planes
registro.html     Crear cuenta + negocio (14 días de prueba del plan Negocio)
ingresar.html     Iniciar sesión y recuperar contraseña
panel.html        Panel del comercio: números, QR para imprimir, abierto/cerrado, plan, pagos, datos
productos.html    Productos, categorías, tallas/colores/extras y "Agregar varios"
pedidos.html      Pedidos con estados y aviso al cliente (plan Emprendedor o más)
tienda.html       Catálogo público: somartap.com/<slug> (Vercel lo reescribe aquí)
ticket.html       Ticket digital del pedido: /ticket?c=<código>
admin.html        Super-admin de Somar: aprobar pagos, comercios, planes
assets/config.js  ÚNICA conexión a Supabase + cuentas de pago de Somar
assets/lib.js     Utilidades compartidas
assets/app.css    Estilos
assets/vendor/    qrcode (MIT) empaquetado, para no depender de servicios externos
supabase/migrations/  Esquema de base de datos en orden (correr 0001 y luego 0002)
```

## Planes

| Plan | Mensual | Anual |
| --- | --- | --- |
| Gratis | L0 | — |
| Emprendedor | L199 | L1,990 |
| Negocio | L449 (fundador L349) | L4,490 |
| Pro | L899 | L8,990 |

Los planes viven en la tabla `plans`. La función `plan_allows(business_id, feature)` decide qué módulos están activos; úsala también en las reglas RLS de las tablas nuevas para que el límite no se pueda saltar desde el navegador.

## Cómo funciona el cobro

1. El comercio paga por transferencia, depósito o Tigo Money y sube el comprobante desde su panel.
2. El monto lo calcula el servidor (`submit_payment`), no el navegador.
3. El super-admin aprueba en `admin.html` (`approve_payment`): el plan se activa y el período se extiende desde la fecha mayor entre hoy y el vencimiento actual.
4. Si el plan vence, hay 5 días de gracia y luego el comercio baja al plan Gratis sin perder datos.

## Cómo funciona un pedido

1. El cliente abre `somartap.com/<slug>`, arma su carrito y llena sus datos.
2. `place_order` revisa productos, opciones y precios en el servidor, guarda el pedido con su número y devuelve el código del ticket.
3. Se abre WhatsApp con el pedido ya escrito para el número del negocio, con el link del ticket.
4. El comercio ve el pedido en `pedidos.html` (si su plan incluye `pedidos_panel`) y le cambia el estado.

En el plan Gratis el pedido también se guarda (para el número y el ticket) y cuenta en las estadísticas del panel, pero la lista de pedidos se muestra solo desde Emprendedor.

## Hacer super-admin a un usuario

Después de registrarte, en el SQL Editor de Supabase:

```sql
insert into public.platform_admins (user_id)
select id from auth.users where email = 'tu@correo.com';
```

## Configuración

Edita `assets/config.js`:

- `SUPABASE_URL` y `SUPABASE_KEY` (publishable key del proyecto)
- `PAYMENT_ACCOUNTS` con tus cuentas reales de cobro
- `supportWhatsapp`

En Supabase → Authentication → URL Configuration, agrega tu dominio (por ejemplo `https://somartap.com`) en Site URL y en Redirect URLs.

## Hoja de ruta

- [x] Fase 0 · Base: registro, login, planes, pagos, super-admin
- [x] Fase 1 · Catálogo: productos, catálogo público por slug con QR, pedido por WhatsApp
- [x] Fase 2 · Emprendedor: variantes, pedidos con estados, ticket digital
- [ ] Fase 3 · Negocio: seguimiento en vivo, ticket térmico, roles, clientes y puntos, envíos, reportes
- [ ] Fase 4 · Pro: pantalla de cocina, modo tótem, inventario, sucursales
