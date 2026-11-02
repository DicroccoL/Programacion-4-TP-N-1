# Candy Bar: compra e integración

## Accesos

- **Menú principal / Inicio → Candy Bar:** permite comprar productos y combos sin entrada, sin elegir una película.
- **Elegir butacas → Sumar Candy Bar:** abre el mismo catálogo dentro de la selección. Agregar Candy es opcional y no cambia de pantalla ni libera las reservas.
- **Administración → Candy Bar:** permite crear categorías, crear/editar productos y configurar combos y precios fijos. Los artículos se desactivan para conservar las referencias de compras anteriores.
- **Candy Bar → Mis pedidos:** permite a cuentas autenticadas recuperar hasta 50 comprobantes de compras que incluyeron Candy, junto con el estado de retiro.

## Activación del backend

El código Angular requiere aplicar [candy-compras.sql](../supabase/sql/candy-compras.sql) completo en SQL Editor de Supabase. La compilación del frontend no instala este script.

Requisitos: tablas existentes de categorías, productos, combos, composición, órdenes y pedidos; tablas de perfiles, auditoría y entradas; configuración de descuentos; y la RPC de compra de entradas con seis argumentos. La integración se preparó a partir de las columnas, restricciones y funciones exportadas desde el proyecto.

El script:

1. Agrega estado activo a productos y combos, y datos históricos a las líneas de pedidos.
2. Crea las RPC de catálogo, edición administrativa, compra e historial.
3. Conserva la RPC de compra de entradas y la invoca para compras mixtas.
4. Amplía la validación de QR para informar los productos entregados.
5. Rechaza cancelar órdenes cuyo Candy o entradas ya se utilizaron, conservando la condición de más de dos horas antes de la función.
6. Crea un registro privado de solicitudes para recuperar el resultado de reintentos idénticos.

No inserta categorías, productos, combos ni precios de ejemplo. Una vez aplicado, el administrador configura el catálogo. El despliegue remoto y una compra real requieren comprobarse en el proyecto Supabase; no se deducen de una compilación local.

## Flujo y archivos

```text
CandyComponent / ButacasComponent
  → SelectorCandyComponent
  → CandyService: catálogo y selección compartida
  → ComprasService
  → comprar_con_candy en PostgreSQL
  → orden + entradas opcionales + orden_candy
  → comprobante con un QR
  → TicketComponent: pantalla y PDF
```

| Archivo | Responsabilidad |
| --- | --- |
| `core/services/candy.service.ts` | Carga del catálogo, selección y cantidades, total estimado, identificación de reintentos y edición del catálogo. |
| `shared/components/selector-candy` | Catálogo reutilizable con categorías, combos y controles de cantidad. |
| `pages/candy` | Compra independiente e historial autenticado. |
| `pages/admin/candy` | Administración de categorías, productos y combos. |
| `core/services/compras.service.ts` | Envío de compras y adaptación del comprobante. |
| `pages/butacas` | Integra Candy después de seleccionar asientos y calcula el total estimado conjunto. |
| `pages/ticket` | Presenta entradas y/o Candy, el QR y el PDF. |
| `supabase/sql/candy-compras.sql` | Validación, precios, transacción, auditoría, historial y permisos del backend. |

## Reglas de compra

- Se admiten visitantes y usuarios autenticados. Los visitantes conservan el comprobante en la pestaña; las cuentas también tienen historial recuperable.
- Se envían identificadores y cantidades. Los precios se consultan en PostgreSQL; el total mostrado antes de confirmar es estimado.
- El servidor admite de 1 a 20 artículos distintos, de 1 a 10 unidades por artículo, sin duplicados.
- Productos inactivos y combos vacíos o con productos inactivos no están disponibles para comprar.
- Entradas y Candy se confirman en una sola transacción: si una validación falla, se revierte el conjunto.
- Los cupones y primera compra aplican el mayor beneficio elegible a productos individuales y entradas fuera de combos. Los combos conservan su precio fijo; no acumulan cupones.
- Un combo con entrada requiere una butaca por unidad. Cubre una entrada normal; una VIP conserva la diferencia. Se asignan primero butacas normales y luego VIP.
- En la contabilidad, el precio fijo del combo se registra en `orden_candy`; la entrada incluida registra cero o la diferencia VIP descontada cuando corresponde. La entrada sigue contando como vendida.
- Los puntos se calculan sobre el total definitivo, una vez por compra. Una compra de Candy también cuenta para determinar si ya se usó la primera compra.
- No se procesa un pago externo: la orden queda confirmada como en el flujo anterior de entradas.

## Reintentos

El cliente conserva un UUID de solicitud para un intento idéntico. El servidor serializa ese UUID, valida la identidad y los parámetros y devuelve el comprobante ya creado si la primera respuesta se perdió. No vuelve a crear la orden ni a sumar puntos.

Un cambio en el pedido genera otro intento. El respaldo en `sessionStorage` permite recuperar el identificador en la misma pestaña; después de una compra exitosa se elimina para permitir otra compra igual.

## QR, retiro y cancelación

Se utiliza `ordenes.codigo_qr`. La validación ENTRADAS y la validación CANDY mantienen indicadores independientes. No se puede retirar dos veces el mismo pedido; el empleado recibe nombres, cantidades y composición histórica de los combos al validar Candy.

La cancelación de una compra con entradas conserva el plazo anterior. Si ya se utilizó alguna parte de la orden, se rechaza el reintegro completo. La compra independiente de Candy no incorpora una cancelación automática, ya que no tiene horario de función para aplicar esa regla.

## Reportes y alcance

Las compras usan `ordenes` y `orden_candy`, por lo que las consultas existentes de facturación y productos vendidos las incluyen. El reporte de Candy cuenta productos y combos como líneas vendidas; no descompone cada combo en sus ingredientes.

El ticket conserva los nombres, la composición y los precios de la compra. Su PDF agrega páginas para pedidos largos. El canje de puntos, el uso de crédito como medio de pago y la gestión de stock no forman parte de esta integración.
