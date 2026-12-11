// Nómina: cálculo de un renglón (igual que nomina_calcular() en la base), billetes del sobre y textos.
import { fmt } from './ui.js';

const r0 = (v) => Math.round(Number(v) || 0);
const n = (v) => Number(v) || 0;

export function calcular(r, global) {
  const d = n(r.salario_semanal) / 7;
  const percepciones = Math.round((n(r.salario_semanal) + r0(n(r.dias_extra) * d) + n(r.domingos) * n(r.tarifa_domingo) + n(r.cargadas) * n(r.tarifa_cargada)
    + n(r.encerradas) * n(r.tarifa_encerrada) + n(r.otros_extras)) * 100) / 100;
  const faltas = r0(n(r.faltas) * d);
  const abono = r.gracia === true || r.gracia === 'true' ? 0 : n(r.abono_prestamo);
  const deducciones = faltas + abono + n(r.infonavit) + n(r.otros_descuentos);
  const neto = percepciones - deducciones + n(r.prestamo_nuevo);   // el préstamo nuevo se entrega con la nómina (no es costo)
  const manual = r.tarjeta_manual === '' || r.tarjeta_manual == null ? null : n(r.tarjeta_manual);
  const tarjeta = manual ?? (r.fiscal_modo === 'monto' ? n(r.fiscal_monto)
    : r.fiscal_modo === 'pct' ? r0(percepciones * n(r.fiscal_pct) / 100)
      : r.fiscal_modo === 'global' ? r0(percepciones * n(global) / 100) : 0);
  return { percepciones, faltasImporte: faltas, abono, deducciones, neto, tarjeta, efectivo: r0(neto - tarjeta), costo: percepciones - faltas,
    extras: percepciones - n(r.salario_semanal) };
}

// Billetes y monedas para un sobre (de mayor a menor).
export function billetes(monto, denominaciones = [200, 100, 50, 20, 10, 5, 1]) {
  let resto = Math.max(0, r0(monto));
  return denominaciones.map((d) => { const c = Math.floor(resto / d); resto -= c * d; return [d, c]; });
}

export const textoFiscal = (e, global) => (e.fiscal_modo === 'monto' ? `Fijo ${fmt.dinero(e.fiscal_monto)}`
  : e.fiscal_modo === 'pct' ? `${n(e.fiscal_pct)} % propio` : e.fiscal_modo === 'global' ? (global == null ? '% global' : `${n(global)} % global`) : 'Todo efectivo');

export const MODOS_FISCAL = [['global', '% global de la semana'], ['pct', '% propio'], ['monto', 'Monto fijo a tarjeta'], ['nada', 'Todo en efectivo']];
export const DESTINOS = [['granja', 'Granja y área'], ['actividad', 'Actividad completa (se reparte)'], ['planta', 'Planta de alimentos'], ['general', 'General de la empresa']];

// Lunes de la semana de una fecha (AAAA-MM-DD) y suma de días.
export const lunesDe = (iso) => { const d = new Date(`${iso}T12:00:00`); d.setDate(d.getDate() - ((d.getDay() + 6) % 7)); return d.toISOString().slice(0, 10); };
export const masDias = (iso, k) => { const d = new Date(`${iso}T12:00:00`); d.setDate(d.getDate() + k); return d.toISOString().slice(0, 10); };
export function semanaIso(iso) {
  const d = new Date(`${iso}T12:00:00`); d.setDate(d.getDate() + 3 - ((d.getDay() + 6) % 7));
  const enero4 = new Date(d.getFullYear(), 0, 4, 12);
  return 1 + Math.round(((d - enero4) / 86400000 - 3 + ((enero4.getDay() + 6) % 7)) / 7);
}
