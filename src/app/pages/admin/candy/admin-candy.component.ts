import { Component, OnInit, inject, signal } from '@angular/core';
import { CurrencyPipe } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { CandyService } from '../../../core/services/candy.service';
import { CatalogoCandy, Combo, ProductoCandy } from '../../../models/candybar.model';

/** Administra el catálogo que consumen la página de Candy y la selección de butacas. */
@Component({
  selector: 'app-admin-candy', standalone: true, imports: [FormsModule, CurrencyPipe],
  templateUrl: './admin-candy.component.html', styleUrl: './admin-candy.component.css',
})
export class AdminCandyComponent implements OnInit {
  readonly candy = inject(CandyService);
  readonly catalogo = signal<CatalogoCandy>({ categorias: [], productos: [], combos: [] });
  readonly ocupado = signal(false);
  readonly error = signal('');
  readonly mensaje = signal('');
  categoriaNombre = '';
  producto: ProductoCandy = this.productoVacio();
  combo: Combo = this.comboVacio();
  cantidades: Record<string, number> = {};

  ngOnInit(): void { void this.cargar(); }

  async cargar(): Promise<void> {
    this.ocupado.set(true); this.error.set('');
    try { this.catalogo.set(await this.candy.obtenerCatalogo(true)); }
    catch (error) { this.error.set(this.candy.mensajeError(error, 'No se pudo cargar el catálogo.')); }
    finally { this.ocupado.set(false); }
  }

  /** Guarda por RPC: permisos, importes y relaciones se verifican nuevamente en SQL. */
  async guardar(tipo: 'CATEGORIA' | 'PRODUCTO' | 'COMBO'): Promise<void> {
    if (this.ocupado()) return;
    this.ocupado.set(true); this.error.set(''); this.mensaje.set('');
    try {
      const datos = tipo === 'CATEGORIA' ? { nombre: this.categoriaNombre.trim() }
        : tipo === 'PRODUCTO' ? { ...this.producto, nombre: this.producto.nombre.trim() }
        : { ...this.combo, nombre: this.combo.nombre.trim(), productosIncluidos: Object.entries(this.cantidades).filter(([, cantidad]) => cantidad > 0).map(([productoId, cantidad]) => ({ productoId, cantidad })) };
      await this.candy.guardar(tipo, datos);
      this.categoriaNombre = '';
      if (tipo === 'PRODUCTO') this.producto = this.productoVacio();
      if (tipo === 'COMBO') { this.combo = this.comboVacio(); this.cantidades = {}; }
      this.catalogo.set(await this.candy.obtenerCatalogo(true));
      await this.candy.cargar();
      this.mensaje.set('Catálogo guardado. Los cambios ya están disponibles para comprar.');
    } catch (error) { this.error.set(this.candy.mensajeError(error, 'No se pudo guardar el catálogo.')); }
    finally { this.ocupado.set(false); }
  }

  editarProducto(producto: ProductoCandy): void { this.producto = { ...producto }; }
  editarCombo(combo: Combo): void {
    this.combo = { ...combo };
    this.cantidades = Object.fromEntries((combo.productosIncluidos ?? []).map(item => [item.productoId, item.cantidad]));
  }
  nuevoProducto(): void { this.producto = this.productoVacio(); }
  nuevoCombo(): void { this.combo = this.comboVacio(); this.cantidades = {}; }
  private productoVacio(): ProductoCandy { return { id: '', categoriaId: '', nombre: '', precio: 0, activo: true }; }
  private comboVacio(): Combo { return { id: '', nombre: '', precioFijo: 0, incluyeEntrada: false, destacado: true, activo: true }; }
}
