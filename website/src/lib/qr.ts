import QRCode from 'qrcode';

/**
 * Inline SVG QR code for an App Store link, generated at build time (no
 * request, no third-party service). Desktop visitors can't install from their
 * computer, so heroes offer it to scan with an iPhone.
 */
export function qrSvgFor(url: string): Promise<string> {
  return QRCode.toString(url, {
    type: 'svg',
    errorCorrectionLevel: 'M',
    margin: 2, // quiet zone; the card's padding adds more
    color: { dark: '#16201f', light: '#ffffff' },
  });
}
