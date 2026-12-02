import { describe, expect, it } from 'vitest';
import { ticketsHtml, type PrintableTicket, type TripInfo } from './ticketPrint';

const ticket: PrintableTicket = {
  qr_code: 'test-qr',
  seat_label: '12',
  price: 4500,
  passenger_name: 'Ana Pasajera',
  passenger_dni: '12345678',
  from: 'Terminal Norte',
  to: 'Terminal Sur',
  receiptNumber: 24,
  salesChannel: 'Ventanilla',
  paymentMethod: 'Efectivo',
  issueDate: '02/12/2026 10:30'
};

const trip: TripInfo = {
  company: 'Empresa del Sur',
  service: '104',
  route: 'Norte - Sur',
  origin: 'Ciudad Norte',
  destination: 'Ciudad Sur',
  date: '02/12/2026',
  departure: '11:00'
};

describe('ticketsHtml', () => {
  it.each([
    ['a4', 'size: A4'],
    ['ticket', 'size: 80mm auto']
  ] as const)('brands the %s ticket and retains the company name', async (format, pageSize) => {
    const html = await ticketsHtml([ticket], trip, format);

    expect(html).toContain(pageSize);
    expect(html).toContain('brand-mark');
    expect(html).toContain('pasajeros');
    expect(html).toContain('Empresa del Sur');
  });
});
