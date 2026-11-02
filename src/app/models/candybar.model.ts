export interface CategoriaCandy {
  id: string;
  nombre: string;
}

export interface ProductoCandy {
  id: string;
  categoriaId: string;
  nombre: string;
  precio: number;
  puntosNecesarios?: number;
  activo?: boolean;
}

export interface Combo {
  id: string;
  nombre: string;
  precioFijo: number;
  incluyeEntrada: boolean;
  destacado: boolean;
  activo?: boolean;
  
  // Relación con los productos específicos que incluye
  productosIncluidos?: { productoId: string; cantidad: number; producto?: ProductoCandy }[];
}

/** La compra envía identificadores y cantidades; el servidor determina los precios. */
export interface ItemCandyCompra {
  tipo: 'PRODUCTO' | 'COMBO';
  id: string;
  cantidad: number;
}

export interface LineaCandyTicket {
  nombre: string;
  cantidad: number;
  precioUnitario: number;
  total: number;
  incluyeEntrada: boolean;
  contenido?: string;
}

export interface CatalogoCandy {
  categorias: CategoriaCandy[];
  productos: ProductoCandy[];
  combos: Combo[];
}
