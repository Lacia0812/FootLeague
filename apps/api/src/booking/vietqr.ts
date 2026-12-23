/** P23.05: VietQR (NAPAS 247, EMVCo merchant-presented QR) payload. Pure functions: built locally, so account numbers and amounts never go to a third party. */
export const BANKS: { bin: string; name: string }[] = [
  ['970436', 'Vietcombank'], ['970415', 'VietinBank'], ['970418', 'BIDV'], ['970405', 'Agribank'], ['970422', 'MB Bank'], ['970407', 'Techcombank'], ['970416', 'ACB'],
  ['970432', 'VPBank'], ['970423', 'TPBank'], ['970403', 'Sacombank'], ['970441', 'VIB'], ['970437', 'HDBank'], ['970443', 'SHB'], ['970448', 'OCB'], ['970426', 'MSB'],
  ['970440', 'SeABank'], ['970431', 'Eximbank'], ['970449', 'LPBank'], ['970428', 'Nam A Bank'], ['970409', 'Bac A Bank'], ['970425', 'ABBANK'], ['970412', 'PVcomBank'],
  ['970429', 'SCB'], ['970427', 'VietABank'], ['970454', 'BVBank'], ['970452', 'KienlongBank'], ['970419', 'NCB'],
].map(([bin, name]) => ({ bin, name }));
export const bankName = (bin: string) => BANKS.find(b => b.bin === bin)?.name ?? bin;

/** CRC-16/CCITT-FALSE over the whole payload including the "6304" tag. */
export function crc16(text: string): string {
  let crc = 0xffff;
  for (const byte of Buffer.from(text, 'ascii')) {
    crc ^= byte << 8;
    for (let i = 0; i < 8; i++) crc = (crc & 0x8000 ? (crc << 1) ^ 0x1021 : crc << 1) & 0xffff;
  }
  return crc.toString(16).toUpperCase().padStart(4, '0');
}
const tlv = (id: string, value: string) => id + String(value.length).padStart(2, '0') + value;

/** Transfer description: letters and digits only (banks strip the rest), so the venue can match it with the booking code. */
export const transferContent = (bookingCode: string) => bookingCode.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 25);

export function vietQrPayload(q: { bin: string; accountNumber: string; amount: number; content: string }): string {
  if (!Number.isSafeInteger(q.amount) || q.amount <= 0) throw new Error('VietQR amount must be a positive integer');
  const account = tlv('00', 'A000000727') + tlv('01', tlv('00', q.bin) + tlv('01', q.accountNumber)) + tlv('02', 'QRIBFTTA');
  const body = tlv('00', '01') + tlv('01', '12') + tlv('38', account) + tlv('53', '704') + tlv('54', String(q.amount)) + tlv('58', 'VN') + tlv('62', tlv('08', q.content)) + '6304';
  return body + crc16(body);
}
