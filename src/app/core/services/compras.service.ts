import { Injectable } from '@angular/core';
import { AuthService } from './auth.service';
import { ItemCandyCompra, LineaCandyTicket } from '../../models/candybar.model';

/** Datos de la orden que la pantalla del ticket necesita mostrar. */
export interface ComprobanteCompra {
  ordenId: string;
  codigoQr: string;
  subtotal?: number;
  descuento?: number;
  porcentajeDescuento?: number;
  codigoCupon?: string | null;
  total: number;
  fechaCompra: string;
  estado: string;
  pelicula: string;
  fechaFuncion: string;
  sala: number;
  formato: string;
  idioma: string;
  butacas: string[];
  candy?: LineaCandyTicket[];
  totalCandy?: number;
  candyRetirado?: boolean;
}

/**
 * Coordina la creación de una compra y adapta su respuesta al comprobante.
 *
 * La RPC de Supabase valida la operación y registra la orden. Este servicio
 * no calcula precios ni decide si una reserva es válida: esas reglas viven
 * en la base de datos.
 *
 * Se utiliza al confirmar la compra desde la pantalla de selección de butacas.
 */
@Injectable({ providedIn: 'root' })
export class ComprasService {
  constructor(private readonly auth: AuthService) {}

  /**
   * Confirma la compra de las butacas reservadas y devuelve el comprobante.
   * @throws El error de Supabase o un error si la RPC no devuelve comprobante.
   */
  async crearOrden(
    funcionId: string,
    butacaIds: string[],
    token: string,
    fechaNacimiento: string | null,
    asisteAdulto: boolean,
    codigoCupon: string | null = null,
    candy: ItemCandyCompra[] = [],
    solicitud?: string,
  ): Promise<ComprobanteCompra> {
    const parametros = {
      p_funcion_id: funcionId,
      p_butaca_ids: butacaIds,
      p_token: token,
      p_fecha_nacimiento: fechaNacimiento,
      p_asiste_adulto: asisteAdulto,
      p_codigo_cupon: codigoCupon?.trim().toUpperCase() || null,
    };
    // Sin Candy conservamos la RPC original. Con Candy se confirma todo en una transacción.
    const { data, error } = candy.length
      ? await this.auth.client.rpc('comprar_con_candy', { ...parametros, p_items: candy, p_solicitud: solicitud })
      : await this.auth.client.rpc('comprar_orden_con_comprobante', parametros);
    if (error) throw error;

    const row = (Array.isArray(data) ? data[0] : data) as Record<string, unknown> | null;
    if (!row) throw new Error('No se recibió el comprobante de la orden. Volvé a intentarlo.');
    return this.adaptarComprobante(row);
  }

  /** Compra independiente: no necesita película ni reserva de butacas. */
  async comprarCandy(items: ItemCandyCompra[], solicitud: string, codigoCupon = ''): Promise<ComprobanteCompra> {
    const { data, error } = await this.auth.client.rpc('comprar_con_candy', {
      p_items: items, p_solicitud: solicitud,
      p_funcion_id: null, p_butaca_ids: [], p_token: null,
      p_fecha_nacimiento: null, p_asiste_adulto: false, p_codigo_cupon: codigoCupon.trim().toUpperCase() || null,
    });
    if (error) throw error;
    if (!data) throw new Error('No se recibió el comprobante de Candy Bar.');
    return this.adaptarComprobante(data as Record<string, unknown>);
  }

  async obtenerMisPedidosCandy(): Promise<ComprobanteCompra[]> {
    const { data, error } = await this.auth.client.rpc('obtener_mis_pedidos_candy');
    if (error) throw error;
    return (data ?? []).map((row: Record<string, unknown>) => this.adaptarComprobante(row));
  }

  private adaptarComprobante(row: Record<string, unknown>): ComprobanteCompra {
    return {
      ordenId: String(row['orden_id']),
      codigoQr: String(row['codigo_qr']),
      total: Number(row['total']),
      subtotal: Number(row['subtotal'] ?? row['total']),
      descuento: Number(row['descuento'] ?? 0),
      porcentajeDescuento: Number(row['porcentaje_descuento'] ?? 0),
      codigoCupon: row['codigo_cupon'] == null ? null : String(row['codigo_cupon']),
      fechaCompra: String(row['fecha_compra']),
      estado: String(row['estado']),
      pelicula: String(row['pelicula'] ?? ''),
      fechaFuncion: String(row['fecha_funcion'] ?? ''),
      sala: Number(row['sala'] ?? 0),
      formato: String(row['formato'] ?? ''),
      idioma: String(row['idioma'] ?? ''),
      butacas: (row['butacas'] as string[] | null) ?? [],
      candy: (row['candy'] as LineaCandyTicket[] | null) ?? [],
      totalCandy: Number(row['total_candy'] ?? 0),
      candyRetirado: Boolean(row['candy_retirado']),
    };
  }
}
