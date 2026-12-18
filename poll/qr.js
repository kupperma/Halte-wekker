// QR code as an SVG string (vendored qrcode-generator, auto size, level M, black on white).
import qrcode from "./qrcode.mjs";

export function qrSvg(text) {
  const qr = qrcode(0, "M");
  qr.addData(text);
  qr.make();
  return qr.createSvgTag({ cellSize: 8, margin: 4, scalable: true });
}
