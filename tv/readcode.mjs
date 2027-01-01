// Reads the sign-in code a TV is showing, from a screenshot: decodes the QR code (exact, unlike reading letters)
// and prints the `user_code` of the address in it. Exit 1 when the picture has no sign-in QR code.
//   node readcode.mjs <screenshot.png>
import { readFileSync } from 'node:fs';
import jsQRModule from 'jsqr';
import { PNG } from 'pngjs';

const jsQR = typeof jsQRModule === 'function' ? jsQRModule : jsQRModule.default;
const png = PNG.sync.read(readFileSync(process.argv[2]));
const tryRegion = (x0, y0, w, h) => {
  const out = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    const from = ((y0 + y) * png.width + x0) * 4;
    out.set(png.data.subarray(from, from + w * 4), y * w * 4);
  }
  return jsQR(out, w, h)?.data ?? null;
};
const W = png.width;
const H = png.height;
const half = Math.floor(W / 2);
const found =
  tryRegion(0, 0, W, H) ?? tryRegion(half, 0, W - half, H) ?? tryRegion(0, 0, half, H) ?? null;
if (!found) {
  console.error('no QR code in the picture');
  process.exit(1);
}
let url;
try {
  url = new URL(found);
} catch {
  console.error('the QR code is not an address');
  process.exit(1);
}
const code = url.searchParams.get('user_code');
if (url.pathname !== '/device' || !code) {
  console.error(`a QR code for ${url.origin}${url.pathname}, not a sign-in code`);
  process.exit(1);
}
// The size of one module on screen, for the "large enough to scan" judgement, goes to stderr.
console.error(`sign-in QR code found (${W}x${H} picture, address ${url.origin}${url.pathname})`);
console.log(code);
