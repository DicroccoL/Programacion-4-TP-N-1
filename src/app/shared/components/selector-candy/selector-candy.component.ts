import { Component, OnInit, computed, inject, input, signal } from '@angular/core';
import { CurrencyPipe } from '@angular/common';
import { CandyService } from '../../../core/services/candy.service';

/** Catálogo reutilizado en la página de Candy y dentro de selección de butacas. */
@Component({
  selector: 'app-selector-candy', standalone: true, imports: [CurrencyPipe],
  templateUrl: './selector-candy.component.html', styleUrl: './selector-candy.component.css',
})
export class SelectorCandyComponent implements OnInit {
  readonly candy = inject(CandyService);
  readonly conEntradas = input(false);
  readonly categoria = signal('');
  readonly productos = computed(() => this.candy.catalogo().productos.filter(p => !this.categoria() || p.categoriaId === this.categoria()));
  readonly combos = computed(() => this.candy.catalogo().combos.filter(c => this.conEntradas() || !c.incluyeEntrada));
  ngOnInit(): void { void this.candy.cargar(); }
}
