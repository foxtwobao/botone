/** Hide every submitted form of a known secret in an error message, including JSON escaping. */
export function hideKnownKey(text: string, apiKey: string): string {
  const key = apiKey.trim();
  if (key.length < 4) return text;
  let result = hideForm(text, key);
  const escaped = JSON.stringify(key).slice(1, -1);
  if (escaped !== key) result = hideForm(result, escaped);
  return result;
}

function hideForm(text: string, form: string): string {
  const foldedForm = form.toLowerCase();
  const foldedText = text.toLowerCase();
  let result = '';
  let index = 0;
  for (;;) {
    const at = foldedText.indexOf(foldedForm, index);
    if (at < 0) return result + text.slice(index);
    result += `${text.slice(index, at)}•••`;
    index = at + foldedForm.length;
  }
}
