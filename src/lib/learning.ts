export const subjects = ['Português','Matemática','Ciências','História','Geografia','Inglês','Artes'] as const;
export const mathCategories = [
  ['addition','Adição'],['subtraction','Subtração'],['multiplication','Multiplicação'],['division','Divisão'],
  ['comparison','Comparação de números'],['sequences','Sequências numéricas'],['word_problems','Problemas matemáticos'],
  ['logic','Raciocínio lógico'],['geometry','Geometria básica'],['fractions','Frações'],
] as const;

export function validateSixDigitPin(value: string): boolean {
  return /^\d{6}$/.test(value);
}

export function makeStudentPin(): string {
  const range = 900_000;
  const limit = Math.floor(0x1_0000_0000 / range) * range;
  const sample = new Uint32Array(1);
  let value: number;
  do {
    crypto.getRandomValues(sample);
    value = sample[0];
  } while (value >= limit);
  return String(100_000 + (value % range));
}

export function extractYoutubeVideoId(raw: string): string | null {
  try {
    const url = new URL(raw.trim());
    const host = url.hostname.toLowerCase().replace(/^www\./, '');
    let id = '';
    if (host === 'youtu.be') id = url.pathname.split('/').filter(Boolean)[0] || '';
    else if (['youtube.com','m.youtube.com','youtube-nocookie.com'].includes(host)) {
      if (url.pathname === '/watch') id = url.searchParams.get('v') || '';
      else if (/^\/(embed|shorts)\//.test(url.pathname)) id = url.pathname.split('/')[2] || '';
    }
    return /^[A-Za-z0-9_-]{11}$/.test(id) ? id : null;
  } catch {
    return null;
  }
}

export function isHttpsUrl(raw: string): boolean {
  try { return new URL(raw).protocol === 'https:'; } catch { return false; }
}
