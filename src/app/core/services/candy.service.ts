import { Injectable, computed, inject, signal } from '@angular/core';
import { AuthService } from './auth.service';
import { CatalogoCandy, Combo, ItemCandyCompra } from '../../models/candybar.model';

/** Comparte el catálogo y la selección entre Candy Bar y la compra de entradas. */
@Injectable({ providedIn: 'root' })
export class CandyService {
  private readonly auth = inject(AuthService);
  readonly catalogo = signal<CatalogoCandy>({ categorias: [], productos: [], combos: [] });
  readonly seleccion = signal<ItemCandyCompra[]>([]);
  readonly cargando = signal(false);
  readonly error = signal('');
  readonly bloqueado = signal(false);
  private pendiente?: Promise<void>;
  private firmaSolicitud = '';
  private solicitud = '';

  readonly lineas = computed(() => this.seleccion().map(item => {
    const producto = item.tipo === 'PRODUCTO' ? this.catalogo().productos.find(p => p.id === item.id) : null;
    const combo = item.tipo === 'COMBO' ? this.catalogo().combos.find(c => c.id === item.id) : null;
    return {
      ...item, nombre: producto?.nombre ?? combo?.nombre ?? 'Artículo no disponible',
      precio: producto?.precio ?? combo?.precioFijo ?? 0,
      incluyeEntrada: combo?.incluyeEntrada ?? false,
      disponible: !!(producto || combo),
    };
  }));
  readonly total = computed(() => this.lineas().reduce((total, item) => total + item.precio * item.cantidad, 0));
  readonly entradasIncluidas = computed(() => this.lineas().reduce((total, item) => total + (item.incluyeEntrada ? item.cantidad : 0), 0));
  readonly seleccionValida = computed(() => this.lineas().every(item => item.disponible));

  /** Evita consultas duplicadas si más de un componente pide el catálogo a la vez. */
  cargar(): Promise<void> {
    if (this.pendiente) return this.pendiente;
    this.pendiente = this.consultar().finally(() => { this.pendiente = undefined; });
    return this.pendiente;
  }

  private async consultar(): Promise<void> {
    this.cargando.set(true);
    this.error.set('');
    try {
      await this.auth.whenReady();
      this.catalogo.set(await this.obtenerCatalogo());
    } catch (error) {
      this.error.set(this.mensajeError(error, 'No se pudo cargar Candy Bar.'));
    } finally { this.cargando.set(false); }
  }

  async obtenerCatalogo(admin = false): Promise<CatalogoCandy> {
    const { data, error } = await this.auth.client.rpc('obtener_catalogo_candy', { p_admin: admin });
    if (error) throw error;
    return data as CatalogoCandy;
  }

  cantidad(tipo: ItemCandyCompra['tipo'], id: string): number {
    return this.seleccion().find(item => item.tipo === tipo && item.id === id)?.cantidad ?? 0;
  }

  /** Limita cada artículo a diez unidades; el servidor vuelve a validar el pedido. */
  cambiar(tipo: ItemCandyCompra['tipo'], id: string, cantidad: number): void {
    if (this.bloqueado() || !Number.isInteger(cantidad) || cantidad < 0 || cantidad > 10) return;
    this.seleccion.update(actual => {
      const otras = actual.filter(item => item.tipo !== tipo || item.id !== id);
      return cantidad ? [...otras, { tipo, id, cantidad }] : otras;
    });
  }

  limpiar(): void {
    this.seleccion.set([]); this.firmaSolicitud = ''; this.solicitud = '';
    try { sessionStorage.removeItem('candy:intento'); } catch { /* Respaldo opcional. */ }
  }

  /** Un reintento idéntico conserva la solicitud para no duplicar compras por fallos de red. */
  solicitudPara(datos: unknown): string {
    const firma = JSON.stringify([this.auth.currentUser()?.id ?? null, datos]);
    // Conserva el intento en la pestaña si una respuesta se pierde y se recarga la página.
    if (!this.firmaSolicitud) {
      try {
        const anterior = JSON.parse(sessionStorage.getItem('candy:intento') ?? 'null') as { firma?: string; solicitud?: string } | null;
        if (anterior?.firma === firma && typeof anterior.solicitud === 'string') {
          this.firmaSolicitud = firma; this.solicitud = anterior.solicitud;
        }
      } catch { /* Sin almacenamiento, el intento se conserva en memoria. */ }
    }
    if (firma !== this.firmaSolicitud) {
      this.firmaSolicitud = firma;
      this.solicitud = crypto.randomUUID();
      try { sessionStorage.setItem('candy:intento', JSON.stringify({ firma, solicitud: this.solicitud })); } catch { /* Respaldo opcional. */ }
    }
    return this.solicitud;
  }

  contenido(combo: Combo): string {
    return (combo.productosIncluidos ?? []).map(item => `${item.cantidad} × ${item.producto?.nombre ?? 'Producto'}`).join(' · ');
  }

  /** El backend comprueba rol admin y guarda también los componentes de un combo. */
  async guardar(tipo: 'CATEGORIA' | 'PRODUCTO' | 'COMBO', datos: unknown): Promise<void> {
    const { error } = await this.auth.client.rpc('guardar_catalogo_candy', { p_tipo: tipo, p_datos: datos });
    if (error) throw error;
  }

  mensajeError(error: unknown, respaldo: string): string {
    const dato = error as { message?: string; code?: string } | null;
    if (dato?.code === 'PGRST202') return 'Candy Bar todavía no está habilitado en el servidor. Intentá nuevamente más tarde.';
    return dato?.message || respaldo;
  }
}
