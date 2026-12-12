import QRCode from 'qrcode';
import logoMaleta from '../assets/logo-maleta.png';
import figtreeFont from '../assets/fonts/figtree.woff2';
import bricolageFont from '../assets/fonts/bricolage-grotesque.woff2';

// Mantener el diseño A4 alineado con Compra-de-pasajes/src/ticketPrint.js.

export interface PrintableTicket {
  qr_code: string; seat_label: string | null; price: number | string;
  passenger_name: string; passenger_dni: string; from: string; to: string;
  receiptNumber: number | string;
  salesChannel: string;
  paymentMethod: string;
  issueDate: string;
  ticket_type?: string;
}
export interface TripInfo { company: string; service: string; route: string; origin: string; destination: string; date: string; departure: string }
export type PrintFormat = 'ticket' | 'a4';

const esc = (v: string) => v.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c] as string));
const money = (n: number | string) => `$ ${Number(n).toLocaleString('es-AR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const CONDITIONS = `DATOS OBLIGATORIOS: RESOLUCIÓN 47/2005. PRESENTARSE CON DNI FÍSICO. CONDICIONES GENERALES: 1. DEVOLUCIÓN DE PASAJES: (Res. 1317/53). Dentro de las 24 hs previas: 70%. Entre 48 hs y 24 hs: 80%. Más de 48 hs: 90%. Únicamente al titular con DNI. 2. CANJE: No se admiten cambios de fecha/hora, solo devolución bajo condiciones vigentes. 3. TARJETAS: Boletos con crédito/débito no tienen devolución en efectivo. 4. EQUIPAJE: Hasta 15 kg sin cargo (Res. 47/95). 5. EQUIPAJE DE MANO: Sin responsabilidad por pérdida. 6. VALIDEZ: Solo válido con comprobante de control y en fecha/hora indicada. 7. MENORES: Menores de 5 años no pagan (sin asiento). Mayores de 5 abonarán pasaje completo. Res. SGT 43/2018. 8. ACEPTACIÓN: La compra implica aceptación de normas vigentes. 9. SEGURO: Responsabilidad Civil contratada. 10. ASIENTO: Sujeto a cambio por unidad. 11. CONTROL: Presentar al guarda/inspector si se requiere. 12. DNI: Obligatorio en servicios nacionales (Res. 76-E/2016).`;
export const receipt = (n: number | string) => String(n).padStart(8, '0');

/** A4 uses the institutional layout; ticket uses the compact 80 mm layout. */
export async function ticketsHtml(tickets: PrintableTicket[], info: TripInfo, format: PrintFormat): Promise<string> {
  const qrs = await Promise.all(tickets.map((t) => QRCode.toDataURL(t.qr_code, { errorCorrectionLevel: 'M', margin: 1, width: 240 })));
  const a4 = format === 'a4';
  const pages = tickets.map((t, i) => a4 ? `
    <section class="sheet a4">
      <header class="brand-header">
        <div class="brand-lockup">
          <img class="brand-mark" src="${logoMaleta}" alt="">
          <div class="brand-copy">
            <div class="platform-name">pasajeros<span>.ar</span></div>
            <h1>${esc(info.company)}</h1>
            <span class="company-service">TRANSPORTE DE PASAJEROS</span>
          </div>
        </div>
        <div class="document-label"><b>PASAJE ELECTRÓNICO</b><span>EMITIDO</span></div>
      </header>
      <div class="route-block">
        <div><span class="label">LOCALIDAD DE ORIGEN</span><strong>${esc(info.origin)}</strong></div>
        <span class="route-arrow">→</span>
        <div><span class="label">LOCALIDAD DE DESTINO</span><strong>${esc(info.destination)}</strong></div>
      </div>
      <div class="boarding-block"><div><span class="label">PARADA DE ASCENSO</span><b>${esc(t.from)}</b></div><div><span class="label">PARADA DE DESCENSO</span><b>${esc(t.to)}</b></div></div>
      <div class="trip-grid">
        <div><span class="label">FECHA DEL VIAJE</span><b>${esc(info.date)}</b></div>
        <div><span class="label">HORA DE SALIDA</span><b>${esc(info.departure)}</b></div>
        <div><span class="label">SERVICIO</span><b>${esc(info.service)}</b></div>
        <div><span class="label">ASIENTO</span><b>${esc(t.seat_label ?? 'Sin asignar')}</b></div>
      </div>
      <section class="detail-section">
        <h2>DATOS DEL PASAJERO</h2>
        <div class="passenger-grid"><div><span class="label">NOMBRE Y APELLIDO</span><b>${esc(t.passenger_name)}</b></div><div><span class="label">DOCUMENTO</span><b>DNI ${esc(t.passenger_dni)}</b></div></div>
        ${t.ticket_type ? `<div class="ticket-kind">${esc(t.ticket_type)}</div>` : ''}
      </section>
      <section class="detail-section purchase-section">
        <h2>DATOS DE LA COMPRA</h2>
        <div class="purchase-grid">
          <div class="receipt-number"><span class="label">N.º DE COMPROBANTE</span><b>${receipt(t.receiptNumber)}</b></div>
          <div><span class="label">PUNTO DE VENTA</span><b>${esc(t.salesChannel)}</b></div>
          <div><span class="label">FECHA DE EMISIÓN</span><b>${esc(t.issueDate)}</b></div>
          <div><span class="label">MEDIO DE PAGO</span><b>${esc(t.paymentMethod)}</b></div>
        </div>
      </section>
      <div class="validation-block">
        <div class="validation-copy"><b>VALIDACIÓN AL ABORDAR</b><span>Escaneá este código con el lector de la empresa.</span><div class="amount-label">IMPORTE ABONADO</div><strong class="amount">${money(t.price)}</strong></div>
        <img class="qr" src="${qrs[i]}" alt="Código QR del pasaje">
      </div>

      <footer class="passenger-info"><b>INFORMACIÓN PARA EL PASAJERO</b>
      <p>Presentate con anticipación al horario indicado. Llevá DNI para acreditar tu identidad. El pasaje debe presentarse en formato digital o impreso al abordar.</p><p class="conditions">${CONDITIONS}</p></footer>
    </section>` : `


    <section class="sheet compact">
      <header class="c-head">
        <div class="c-brand"><img src="${logoMaleta}" alt=""><span>pasajeros<i>.ar</i></span></div>
        <h1>${esc(info.company)}</h1>
        <div class="c-doc">PASAJE ELECTRÓNICO · N.º ${receipt(t.receiptNumber)}</div>
      </header>
      <div class="c-route">
        <div><span>ORIGEN</span><strong>${esc(info.origin)}</strong></div>
        <div class="c-down">↓</div>
        <div><span>DESTINO</span><strong>${esc(info.destination)}</strong></div>
      </div>
      <div class="c-when"><b>${esc(info.date)}</b><b>${esc(info.departure)} hs</b></div>
      <div class="c-boxes">
        <div class="c-seat"><span>ASIENTO</span><b>${esc(t.seat_label ?? '—')}</b></div>
        <div><span>SERVICIO</span><b>${esc(info.service)}</b></div>
      </div>
      <div class="c-stops"><div><span>SUBE EN</span><b>${esc(t.from)}</b></div><div><span>BAJA EN</span><b>${esc(t.to)}</b></div></div>
      <div class="c-pax"><span>PASAJERO</span><b>${esc(t.passenger_name)}</b><em>DNI ${esc(t.passenger_dni)}</em>${t.ticket_type ? `<u>${esc(t.ticket_type)}</u>` : ''}</div>
      <div class="c-qr"><img class="qr" src="${qrs[i]}" alt="Código QR del pasaje"><small>Escaneá este código al abordar</small></div>
      <div class="c-amount"><span>IMPORTE ABONADO</span><b>${money(t.price)}</b></div>
      <div class="c-sale"><span>${esc(t.salesChannel)} · ${esc(t.paymentMethod)}</span><span>Emitido ${esc(t.issueDate)}</span></div>
      <footer class="passenger-info-compact"><b>INFORMACIÓN PARA EL PASAJERO</b><p>Presentate con anticipación al horario indicado. Llevá DNI para acreditar tu identidad. El pasaje debe presentarse en formato digital o impreso al abordar.</p><p>${CONDITIONS}</p></footer>
    </section>`).join('').replace(/<br><br>/g, ' ');


  const pageStyle = a4
    ? '@page { size: A4; margin: 12mm } body { font-size: 12px } .sheet { width: 100%; max-width: 186mm; min-height: 260mm; margin: 0 auto }'
    : '@page { size: 80mm auto; margin: 3mm } body { width: 74mm; font-size: 11px } .sheet { width: 74mm }';
  return `<!doctype html><html lang="es"><head><meta charset="utf-8"><title>Pasajes</title><style>
    ${pageStyle}
    @font-face { font-family: Figtree; src: url("${figtreeFont}") format("woff2"); font-weight: 300 900 }
    @font-face { font-family: Bricolage; src: url("${bricolageFont}") format("woff2"); font-weight: 200 800 }
    :root { --wine: #750e21; --wine-soft: #f7eaed; --lime: #bed754; --lime-soft: #f4f7e5; --orange: #e3651d; --ink: #191919; --muted: #6f6d67; --line: #bed754; --paper: #f8f7f3 }
    * { box-sizing: border-box; -webkit-print-color-adjust: exact; print-color-adjust: exact }
    body { font-family: Figtree, Arial, sans-serif; color: var(--ink); margin: 0; line-height: 1.35 }
    .sheet { page-break-after: always; break-after: page; background: #fff }
    .sheet:last-child { page-break-after: auto; break-after: auto }
    .label, .eyebrow { display: block; color: var(--muted); font-size: 9px; letter-spacing: .06em; margin-bottom: 5px }
    h1, h2, .route-block strong { font-family: Bricolage, Figtree, Arial, sans-serif }
    .brand-header { min-height: 82px; padding: 10px 18px; display: flex; justify-content: space-between; align-items: center; gap: 12px; background: var(--ink); color: #fff; border-radius: 8px 8px 0 0 }
    .brand-lockup { min-width: 0; display: flex; align-items: center; gap: 10px }
    .brand-mark { width: auto; height: 48px }
    .brand-copy { min-width: 0 }
    .platform-name { color: #fff; font-family: Bricolage, Figtree, Arial, sans-serif; font-size: 14px; font-weight: 750; line-height: 1 }
    .platform-name span { color: var(--lime) }
    .brand-copy h1 { margin: 4px 0 1px; font-size: 17px; line-height: 1.1; overflow-wrap: anywhere }
    .company-service { color: var(--orange); font-size: 8px; font-weight: 700; letter-spacing: .08em }
    .document-label { flex: 0 0 auto; display: grid; gap: 5px; text-align: right; font-size: 10px }
    .document-label span { color: var(--lime); font-size: 9px; font-weight: 700; letter-spacing: .08em }
    .route-block { display: grid; grid-template-columns: 1fr 28px 1fr; align-items: center; gap: 12px; padding: 20px; background: var(--lime-soft); border-bottom: 1px solid var(--line) }
    .route-block strong { display: block; font-size: 22px; overflow-wrap: anywhere }
    .route-arrow { text-align: center; font-size: 22px; color: var(--wine) }
    .boarding-block { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; padding: 10px 20px; border-bottom: 1px solid var(--line); background: var(--paper) }
    .boarding-block b { display: block; font-size: 12px }
    .trip-grid { display: grid; grid-template-columns: repeat(4, 1fr); border: 1px solid var(--line); margin: 16px 0; background: var(--paper) }
    .trip-grid > div, .purchase-grid > div { padding: 10px 12px; border-right: 1px solid var(--line) }
    .trip-grid > div:last-child, .purchase-grid > div:last-child { border-right: 0 }
    .trip-grid b, .purchase-grid b { display: block; font-size: 12px }
    .detail-section { margin: 14px 0 }
    .detail-section h2 { color: var(--wine); font-size: 10px; letter-spacing: .08em; margin: 0 0 8px; border-left: 3px solid var(--orange); padding-left: 6px }
    .passenger-grid { display: grid; grid-template-columns: 1fr 1fr; border-bottom: 1px solid var(--line); padding: 5px 0 12px }
    .passenger-grid b { display: block; font-size: 13px }
    .ticket-kind { display: inline-block; margin-top: 8px; padding: 4px 8px; color: var(--wine); background: var(--wine-soft); border-radius: 4px; font-size: 10px }
    .purchase-grid { display: grid; grid-template-columns: 1fr 1fr; border: 1px solid var(--line); background: var(--paper) }
    .purchase-grid > div { border-bottom: 1px solid var(--line) }
    .purchase-grid > div:nth-child(2n) { border-right: 0 }
    .purchase-grid > div:nth-last-child(-n+2) { border-bottom: 0 }
    .receipt-number b { color: var(--wine); font-size: 17px }
    .validation-block { display: flex; align-items: center; justify-content: space-between; gap: 14px; margin-top: 18px; padding: 14px 16px; border: 1px solid var(--line); background: var(--lime-soft) }
    .validation-copy { display: grid; gap: 5px }
    .validation-copy > b { color: var(--wine); font-size: 12px }
    .validation-copy > span, .passenger-info p { color: var(--muted); font-size: 10px; line-height: 1.45 }
    .amount-label { margin-top: 8px; font-size: 9px; color: var(--muted) }
    .amount { color: var(--wine); font-size: 23px }
    .qr { display: block; width: 42mm; height: 42mm; object-fit: contain }
    .passenger-info { margin-top: 16px; padding-top: 10px; border-top: 1px solid var(--line); font-size: 9px }
    .passenger-info > b { color: var(--wine); letter-spacing: .03em }
    .passenger-info p { margin: 6px 0 0; letter-spacing: .03em }
    .passenger-info .conditions { display: block; font-size: inherit; color: var(--ink); line-height: 1.15; margin-top: 3px }

    /* 80 mm térmica: solo negro y blanco (la lima imprime casi invisible) */
    .compact { color: #000 }
    .compact span, .compact small, .compact em { color: #000 }
    .c-head { padding: 9px 8px 10px; background: #000; color: #fff; text-align: left; border-radius: 6px 6px 0 0 }
    .c-brand { display: flex; align-items: center; gap: 5px; font-family: Bricolage, Figtree, Arial, sans-serif; font-size: 11px; font-weight: 750 }
    .c-brand img { height: 24px; width: auto }
    .compact .c-brand span { color: #fff; font-size: 13px }
    .c-brand i { font-style: normal }
    .c-head h1 { margin: 7px 0 5px; font-size: 19px; line-height: 1.05; color: #fff; overflow-wrap: anywhere }
    .c-doc { font-size: 8px; font-weight: 700; letter-spacing: .06em; color: #fff }
    .c-route { padding: 10px 2px 6px; display: grid; gap: 1px }
    .c-route span { display: block; font-size: 8px; font-weight: 700; letter-spacing: .08em }
    .c-route strong { display: block; font-family: Bricolage, Figtree, Arial, sans-serif; font-size: 23px; line-height: 1.05; font-weight: 800; overflow-wrap: anywhere }
    .c-down { font-size: 16px; line-height: 1; padding: 1px 0 3px }
    .c-when { display: flex; justify-content: space-between; align-items: baseline; padding: 6px 2px; border-top: 2px solid #000; border-bottom: 2px solid #000; font-family: Bricolage, Figtree, Arial, sans-serif; font-size: 14px }
    .c-boxes { display: grid; grid-template-columns: 1fr 1.6fr; gap: 6px; margin: 8px 0 }
    .c-boxes > div { padding: 5px 7px; border: 2px solid #000; border-radius: 5px }
    .c-boxes span, .c-stops span, .c-pax span { display: block; font-size: 8px; font-weight: 700; letter-spacing: .08em }
    .c-boxes b { display: block; font-family: Bricolage, Figtree, Arial, sans-serif; font-size: 13px; overflow-wrap: anywhere }
    .c-boxes .c-seat b { font-size: 26px; line-height: 1 }
    .c-stops { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; padding: 4px 2px 8px; font-size: 11px }
    .c-stops b { display: block; overflow-wrap: anywhere }
    .c-pax { padding: 7px 2px; border-top: 1px dashed #000 }
    .c-pax b { display: block; font-size: 14px; line-height: 1.15; overflow-wrap: anywhere }
    .c-pax em { display: block; font-style: normal; font-size: 12px }
    .c-pax u { display: inline-block; margin-top: 4px; padding: 1px 6px; border: 1.5px solid #000; border-radius: 99px; text-decoration: none; font-size: 9px; font-weight: 700 }
    .c-qr { margin: 4px 0 8px; padding: 8px 0 5px; border: 2px solid #000; border-radius: 8px; text-align: center }
    .c-qr .qr { width: 40mm; height: 40mm; margin: 0 auto }
    .c-qr small { display: block; margin-top: 3px; font-size: 8px; font-weight: 700 }
    .c-amount { display: flex; justify-content: space-between; align-items: center; padding: 7px 8px; background: #000; color: #fff; border-radius: 5px }
    .c-amount span { font-size: 8px; font-weight: 700; letter-spacing: .08em; color: #fff }
    .c-amount b { font-family: Bricolage, Figtree, Arial, sans-serif; font-size: 18px }
    .c-sale { display: grid; gap: 2px; padding: 6px 2px 8px; border-bottom: 1px dashed #000; font-size: 9px }
    .passenger-info-compact { margin-top: 7px; font-size: 7.5px; line-height: 1.2 }
    .passenger-info-compact > b { font-size: 8px; letter-spacing: .04em }
    .passenger-info-compact p { margin: 4px 0 0 }
    @media print { .sheet { margin: 0 auto } }
  </style></head><body>${pages}</body></html>`;
}

/** Prints without opening a new window (which browsers may block), using a hidden iframe. */
export async function printTickets(tickets: PrintableTicket[], info: TripInfo, format: PrintFormat): Promise<void> {
  const html = await ticketsHtml(tickets, info, format);
  const frame = document.createElement('iframe');
  frame.setAttribute('aria-hidden', 'true');
  frame.style.cssText = 'position:fixed;right:0;bottom:0;width:0;height:0;border:0';
  document.body.appendChild(frame);
  const doc = frame.contentDocument;
  if (!doc || !frame.contentWindow) { frame.remove(); throw new Error('No se pudo preparar la impresión.'); }
  doc.open(); doc.write(html); doc.close();
  try {
    await Promise.all([doc.fonts.ready, ...Array.from(doc.images, (image) => image.decode())]);
  } catch (error) {
    frame.remove();
    throw error;
  }
  frame.contentWindow.focus();
  frame.contentWindow.print();
  window.setTimeout(() => frame.remove(), 60_000);
}
