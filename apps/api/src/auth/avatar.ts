import { crc32, inflateSync } from 'node:zlib';
import { AuthError } from './input';

export const AVATAR_SIZE = 256;
export const AVATAR_MAX_BYTES = 300 * 1024;
const SIGNATURE = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const invalid = () => new AuthError('INVALID_IMAGE', `Avatar must be a ${AVATAR_SIZE}x${AVATAR_SIZE} PNG`, 422, { avatar: ['Invalid image'] });

/**
 * Rebuilds the picture from the only chunks needed to draw it (IHDR, IDAT, IEND). Everything else (EXIF/GPS, text, trailing data) is dropped,
 * and the pixel data must inflate to exactly the declared size, so nothing but a plain picture can be stored.
 */
export function cleanAvatar(input: unknown): Buffer {
  if (!Buffer.isBuffer(input) || input.length < 60 || input.length > AVATAR_MAX_BYTES || !input.subarray(0, 8).equals(SIGNATURE)) throw invalid();
  const kept: Buffer[] = [SIGNATURE]; const data: Buffer[] = [];
  let at = 8; let channels = 0; let ended = false;
  while (!ended) {
    if (at + 12 > input.length) throw invalid();
    const length = input.readUInt32BE(at); const end = at + 12 + length;
    if (end > input.length || crc32(input.subarray(at + 4, end - 4)) !== input.readUInt32BE(end - 4)) throw invalid();
    const type = input.toString('latin1', at + 4, at + 8); const body = input.subarray(at + 8, end - 4);
    if ((type === 'IHDR') !== (at === 8)) throw invalid();
    if (type === 'IHDR') {
      // 8-bit RGB or RGBA, not interlaced: what the FootLeague apps send.
      channels = length === 13 && body[8] === 8 && body[10] === 0 && body[11] === 0 && body[12] === 0 ? (body[9] === 6 ? 4 : body[9] === 2 ? 3 : 0) : 0;
      if (!channels || body.readUInt32BE(0) !== AVATAR_SIZE || body.readUInt32BE(4) !== AVATAR_SIZE) throw invalid();
    }
    if (type === 'IDAT') data.push(body);
    if (type === 'IHDR' || type === 'IDAT' || type === 'IEND') kept.push(input.subarray(at, end));
    else if (type[0] === type[0].toUpperCase() && type !== 'PLTE') throw invalid(); // unknown critical chunk
    ended = type === 'IEND'; at = end;
  }
  const expected = AVATAR_SIZE * (AVATAR_SIZE * channels + 1);
  try { if (inflateSync(Buffer.concat(data), { maxOutputLength: expected }).length !== expected) throw invalid(); } catch { throw invalid(); }
  return Buffer.concat(kept);
}
