import { Component, OnInit, inject, signal } from '@angular/core';
import { CurrencyPipe } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { Router, RouterLink } from '@angular/router';
import { CandyService } from '../../core/services/candy.service';
import { ComprobanteCompra, ComprasService } from '../../core/services/compras.service';
import { AuthService } from '../../core/services/auth.service';
import { SelectorCandyComponent } from '../../shared/components/selector-candy/selector-candy.component';
import { FechaArgentinaPipe } from '../../shared/pipes/fecha-argentina.pipe';

@Component({
  selector: 'app-candy', standalone: true, imports: [CurrencyPipe, RouterLink, SelectorCandyComponent, FormsModule, FechaArgentinaPipe],
  templateUrl: './candy.component.html', styleUrl: './candy.component.css',
})
export class CandyComponent implements OnInit {
  readonly candy = inject(CandyService);
  private readonly compras = inject(ComprasService);
  readonly auth = inject(AuthService);
  private readonly router = inject(Router);
  readonly comprando = signal(false);
  readonly error = signal('');
  readonly pedidos = signal<ComprobanteCompra[]>([]);
  readonly errorHistorial = signal('');
  codigoCupon = '';

  ngOnInit(): void { void this.cargarPedidos(); }

  async cargarPedidos(): Promise<void> {
    this.errorHistorial.set('');
    try {
      await this.auth.whenReady();
      if (!this.auth.isLoggedIn()) { this.pedidos.set([]); return; }
      this.pedidos.set(await this.compras.obtenerMisPedidosCandy());
    } catch (error) { this.errorHistorial.set(this.candy.mensajeError(error, 'No se pudo cargar el historial.')); }
  }

  async verPedido(comprobante: ComprobanteCompra): Promise<void> {
    if (comprobante.estado !== 'PAGADA') return;
    try { sessionStorage.setItem(`ticket:${comprobante.ordenId}`, JSON.stringify(comprobante)); } catch { /* También se entrega por navegación. */ }
    await this.router.navigate(['/ticket', comprobante.ordenId], { state: { comprobante } });
  }

  /** Guarda el comprobante antes de limpiar la selección para permitir actualizar Ticket. */
  async comprar(): Promise<void> {
    if (this.comprando() || !this.candy.seleccion().length || !this.candy.seleccionValida()) return;
    if (this.candy.entradasIncluidas()) { this.error.set('Para usar un combo con entrada, elegí primero una función y sus butacas.'); return; }
    this.comprando.set(true);
    this.candy.bloqueado.set(true);
    this.error.set('');
    try {
      await this.auth.whenReady();
      const items = this.candy.seleccion();
      const cupon = this.auth.isLoggedIn() ? this.codigoCupon : '';
      const comprobante = await this.compras.comprarCandy(items, this.candy.solicitudPara({ items, cupon }), cupon);
      try { sessionStorage.setItem(`ticket:${comprobante.ordenId}`, JSON.stringify(comprobante)); } catch { /* La navegación también entrega el comprobante. */ }
      this.candy.limpiar();
      try { await this.auth.refreshCurrentProfile(); } catch { /* No interrumpir una compra ya confirmada. */ }
      await this.router.navigate(['/ticket', comprobante.ordenId], { state: { comprobante } });
    } catch (error) { this.error.set(this.candy.mensajeError(error, 'No se pudo confirmar la compra.')); }
    finally { this.comprando.set(false); this.candy.bloqueado.set(false); }
  }
}
