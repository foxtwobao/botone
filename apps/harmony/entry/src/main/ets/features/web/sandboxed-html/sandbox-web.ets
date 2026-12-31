import { webview } from '@kit.ArkWeb';

let cookieHolders = 0;
let previousThirdPartyCookies = true;

export function holdCookieIsolation(): void {
  if (cookieHolders++ === 0) {
    previousThirdPartyCookies = webview.WebCookieManager.isThirdPartyCookieAllowed();
    webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(false);
  }
}

export function releaseCookieIsolation(): void {
  cookieHolders = Math.max(0, cookieHolders - 1);
  if (cookieHolders === 0) {
    webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(previousThirdPartyCookies);
  }
}

export function htmlResponse(html: string): WebResourceResponse {
  const response = new WebResourceResponse();
  response.setResponseCode(200);
  response.setReasonMessage('OK');
  response.setResponseMimeType('text/html');
  response.setResponseEncoding('utf-8');
  response.setResponseData(html);
  return response;
}

export function blockedResponse(): WebResourceResponse {
  const response = new WebResourceResponse();
  response.setResponseCode(403);
  response.setReasonMessage('Blocked by sandbox');
  response.setResponseMimeType('text/plain');
  response.setResponseEncoding('utf-8');
  response.setResponseData('');
  return response;
}
