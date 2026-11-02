import { Component, OnInit, inject, signal } from '@angular/core';
import { CurrencyPipe } from '@angular/common';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { jsPDF } from 'jspdf';
import QRCode from 'qrcode';
import { ComprobanteCompra } from '../../core/services/compras.service';
import { FechaArgentinaPipe } from '../../shared/pipes/fecha-argentina.pipe';

@Component({
  selector: 'app-ticket',
  standalone: true,
  imports: [RouterLink, CurrencyPipe],
  template: `
    <main class="ticket-page">
      <a routerLink="/" class="volver">← Volver a cartelera</a>
      @if (cargando()) {
        <p class="estado">Preparando tu ticket…</p>
      } @else if (error()) {
        <section class="ticket-card"><h1>No se pudo abrir el ticket</h1><p class="aviso">{{ error() }}</p><a routerLink="/">Volver a cartelera</a></section>
      } @else if (ticket(); as t) {
        <section class="ticket-card" aria-labelledby="titulo-ticket">
          <span class="eyebrow">WILDECINEMAS · COMPROBANTE</span>
          <h1 id="titulo-ticket">Tu ticket</h1>
          <p class="estado-confirmado">Compra confirmada</p>
          <div class="datos">
            @if (t.butacas.length) {
            <div><span>Película</span><strong>{{ t.pelicula }}</strong></div>
            <div><span>Función</span><strong>{{ fecha(t.fechaFuncion) }}</strong></div>
            <div><span>Sala</span><strong>{{ t.sala }} · {{ t.formato }} · {{ t.idioma === 'CASTELLANO' ? 'Castellano' : 'Subtitulada' }}</strong></div>
            <div><span>Butacas</span><strong>{{ t.butacas.join(', ') }}</strong></div>
            } @else { <div><span>Compra</span><strong>Candy Bar</strong></div> }
            @for (item of t.candy ?? []; track $index) {
              <div><span>{{ item.cantidad }} × {{ item.nombre }} @if (item.incluyeEntrada) { <small>(entrada normal incluida)</small> } @if (item.contenido) { <small>{{ item.contenido }}</small> }</span><strong>{{ item.total | currency:'ARS':'symbol':'1.0-2' }}</strong></div>
            }
            <div><span>N.º de orden</span><strong>{{ t.ordenId }}</strong></div>
            <div><span>Subtotal</span><strong>{{ (t.subtotal ?? t.total) | currency:'ARS':'symbol':'1.0-2' }}</strong></div>
            @if ((t.descuento ?? 0) > 0 && t.codigoCupon) {
              <div class="descuento"><span>Cupón {{ t.codigoCupon }} · {{ porcentaje(t) }}% OFF sobre artículos elegibles</span><strong>−{{ t.descuento | currency:'ARS':'symbol':'1.0-2' }}</strong></div>
            }
            <div class="total"><span>Total</span><strong>{{ t.total | currency:'ARS':'symbol':'1.0-2' }}</strong></div>
          </div>
          @if (qr()) { <img class="qr" [src]="qr()" alt="QR de identificación de la orden"> }
          <p class="nota">Tu compra quedó registrada. @if (t.butacas.length) { Las butacas ya están ocupadas. } @if (t.candy?.length) { Presentá este mismo QR para retirar Candy Bar. } Cada tipo de entrega se valida una sola vez. El sitio no procesa pagos en línea.</p>
          <button type="button" class="descargar" [disabled]="!qr()" (click)="descargarPdf()">Descargar ticket en PDF</button>
        </section>
      }
    </main>
  `,
  styleUrl: './ticket.component.css',
})
/**
 * Muestra el comprobante recibido luego de confirmar una compra.
 * Supabase genera el identificador `codigo_qr`; este componente lo convierte
 * en imagen y arma el PDF localmente con jsPDF.
 */
export class TicketComponent implements OnInit {
  private readonly route = inject(ActivatedRoute);
  private readonly formatoFecha = new FechaArgentinaPipe();
  private readonly formatoMoneda = new CurrencyPipe('es-AR');
  readonly ticket = signal<ComprobanteCompra | null>(null);
  readonly qr = signal('');
  readonly cargando = signal(true);
  readonly error = signal('');

  /** Recupera el comprobante desde la navegación o sessionStorage y genera el QR visual. */
  async ngOnInit(): Promise<void> {
    const id = this.route.snapshot.paramMap.get('id');
    const state = (history.state ?? {}) as { comprobante?: ComprobanteCompra };
    let compra = state.comprobante;
    if (!compra || compra.ordenId !== id) {
      try {
        const guardado = id ? sessionStorage.getItem(`ticket:${id}`) : null;
        compra = guardado ? JSON.parse(guardado) as ComprobanteCompra : undefined;
      } catch { compra = undefined; }
    }
    if (!compra || compra.ordenId !== id) {
      this.error.set('No encontramos el comprobante en esta pestaña. Si ya confirmaste la compra, no la repitas: consultá tu historial o al personal del cine.');
      this.cargando.set(false);
      return;
    }
    this.ticket.set(compra);
    try {
      this.qr.set(await QRCode.toDataURL(compra.codigoQr, { errorCorrectionLevel: 'H', margin: 2, width: 280 }));
    } catch {
      this.error.set('No se pudo generar el código QR del ticket.');
    } finally {
      this.cargando.set(false);
    }
  }

  fecha(value: string): string {
    return this.formatoFecha.transform(value, true);
  }

  /** Crea y descarga un PDF A5 con los datos de la orden y el QR. */
  descargarPdf(): void {
    const t = this.ticket();
    const qr = this.qr();
    if (!t || !qr) return;
    const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a5' });
    let y = 20;
    // Los pedidos largos agregan páginas en lugar de recortar productos o tapar el QR.
    const texto = (valor: string): void => {
      const lineas = pdf.splitTextToSize(valor, 116) as string[];
      for (const linea of lineas) {
        if (y > 190) { pdf.addPage(); y = 20; }
        pdf.text(linea, 16, y); y += 6;
      }
      y += 2;
    };
    pdf.setFont('helvetica', 'bold'); pdf.setFontSize(20); texto('WILDECINEMAS');
    pdf.setFontSize(14); texto(t.butacas.length ? 'Ticket de función y compra' : 'Ticket de Candy Bar');
    pdf.setFont('helvetica', 'normal'); pdf.setFontSize(10);
    texto('Estado: COMPRA CONFIRMADA');
    if (t.butacas.length) {
      texto(`Película: ${t.pelicula}`);
      texto(`Función: ${this.fecha(t.fechaFuncion)}`);
      texto(`Sala ${t.sala} · ${t.formato} · ${t.idioma === 'CASTELLANO' ? 'Castellano' : 'Subtitulada'}`);
      texto(`Butacas: ${t.butacas.join(', ')}`);
    }
    for (const item of t.candy ?? []) {
      texto(`${item.cantidad} x ${item.nombre}: ${this.moneda(item.total)}${item.incluyeEntrada ? ' (entrada normal incluida)' : ''}`);
      if (item.contenido) texto(item.contenido);
    }
    texto(`Orden: ${t.ordenId}`);
    texto(`Subtotal: ${this.moneda(t.subtotal ?? t.total)}`);
    if ((t.descuento ?? 0) > 0 && t.codigoCupon) {
      texto(`Cupón ${t.codigoCupon} (${this.porcentaje(t)}% OFF): -${this.moneda(t.descuento ?? 0)}`);
    }
    pdf.setFont('helvetica', 'bold'); pdf.setFontSize(13); texto(`Total: ${this.moneda(t.total)}`);
    if (y + 65 > 195) { pdf.addPage(); y = 20; }
    pdf.addImage(qr, 'PNG', 49, y, 50, 50); y += 55;
    pdf.setFont('helvetica', 'normal'); pdf.setFontSize(8);
    texto('Presentá el QR para validar tus entradas y/o retirar Candy Bar, una vez por tipo de entrega. Este sitio no procesa pagos en línea.');
    pdf.save(`ticket-${t.ordenId.slice(0, 8)}.pdf`);
  }

  porcentaje(ticket: ComprobanteCompra): number {
    return ticket.porcentajeDescuento || Math.round(((ticket.descuento ?? 0) / (ticket.subtotal || ticket.total || 1)) * 10000) / 100;
  }

  private moneda(value: number): string {
    return this.formatoMoneda.transform(value, 'ARS', 'symbol', '1.0-2') ?? '$ 0';
  }
}
