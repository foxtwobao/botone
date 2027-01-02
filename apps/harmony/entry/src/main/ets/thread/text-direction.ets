// B10: the reading direction of a text's letters (chat-ui text-direction.ts): a table follows its
// header's first letter, so an Arabic or Hebrew table lists its first column on the right.
// Pure data: no ArkUI, no kits.

/** A letter: ASCII or Latin-1 letters, and any code point from the alphabetic blocks on. */
function isLetter(code: number): boolean {
  if ((code >= 65 && code <= 90) || (code >= 97 && code <= 122) || (code >= 0xc0 && code <= 0x24f)) {
    return true;
  }
  return code >= 0x370 && !(code >= 0x2000 && code <= 0x2bff) && !(code >= 0x3000 && code <= 0x303f)
    && !(code >= 0xff00 && code <= 0xff20) && !(code >= 0x20000 && code <= 0x2fa1f);
}

/** Hebrew, Arabic and the scripts that follow them, as far as the supplemental planes. */
function isRtlLetterCode(code: number): boolean {
  return (code >= 0x590 && code <= 0x8ff) || (code >= 0xfb1d && code <= 0xfdff)
    || (code >= 0xfe70 && code <= 0xfeff) || (code >= 0x10800 && code <= 0x10fff)
    || (code >= 0x1e800 && code <= 0x1efff);
}

function firstLetterCode(text: string): number {
  for (let index = 0; index < text.length; index += 1) {
    const code: number = text.codePointAt(index) ?? 0;
    if (code > 0xffff) {
      index += 1;
    }
    if (isLetter(code)) {
      return code;
    }
  }
  return 0;
}

/** True when the first letter in `text` belongs to a right-to-left script. */
export function isRtlText(text: string): boolean {
  return isRtlLetterCode(firstLetterCode(text));
}

/** rtl | ltr: the header row's first letter, else the first body row that has a letter. */
export function tableTextDirection(headers: string[], rows: string[][]): string {
  const headerText: string = headers.join(' ');
  if (firstLetterCode(headerText) !== 0) {
    return isRtlText(headerText) ? 'rtl' : 'ltr';
  }
  for (const row of rows) {
    const rowText: string = row.join(' ');
    if (firstLetterCode(rowText) !== 0) {
      return isRtlText(rowText) ? 'rtl' : 'ltr';
    }
  }
  return 'ltr';
}
