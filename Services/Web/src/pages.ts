// The service's pages: plain HTML (system font, light and dark, centred). Every value from outside is escaped.

import { APP_NAME, URL_SCHEME } from "./brand";

/** Escapes text for element content and double-quoted attributes (the only kind these pages use). */
export function escapeHTML(text: string): string {
  return text.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);
}

function page(title: string, body: string): string {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHTML(APP_NAME)}: ${escapeHTML(title)}</title>
<style>
  :root { color-scheme: light dark; }
  body { font: 17px -apple-system, system-ui, sans-serif; margin: 0; min-height: 100vh;
         display: grid; place-items: center; padding: 0 16px; }
  main { max-width: 34rem; text-align: center; }
  h1 { font-size: 1.6rem; }
  .key { font: 13px ui-monospace, Menlo, monospace; word-break: break-all; text-align: left;
         padding: 12px; border: 1px solid #8884; border-radius: 8px; user-select: all; }
  .actions { display: flex; gap: 12px; justify-content: center; margin: 16px 0; flex-wrap: wrap; }
  button, .button { font: inherit; padding: 8px 16px; border-radius: 8px; border: 1px solid #8886;
         background: none; color: inherit; text-decoration: none; cursor: pointer; }
  input { font: inherit; padding: 8px; border-radius: 8px; border: 1px solid #8886; width: 16rem; max-width: 100%; }
  .quiet { opacity: 0.7; font-size: 15px; }
</style></head>
<body><main><h1>${escapeHTML(title)}</h1>${body}</main></body></html>`;
}

export function thanksPage(name: string, token: string, resendUrl: string): string {
  const link = `${URL_SCHEME}://supporter?key=${token}`;
  return page(`Thank you, ${name}!`, `
<p>Your supporter key:</p>
<div class="key" id="key">${escapeHTML(token)}</div>
<div class="actions">
  <a class="button" href="${escapeHTML(link)}">Open in ${escapeHTML(APP_NAME)}</a>
  <button type="button" onclick="navigator.clipboard.writeText(document.getElementById('key').textContent).then(() => { this.textContent = 'Copied' })">Copy Key</button>
</div>
<p>It works on all your Macs. We've emailed it to you too.</p>
<p class="quiet">Lost it later? <a href="${escapeHTML(resendUrl)}">Get it sent again</a>.</p>`);
}

export function processingPage(resendUrl: string): string {
  return page("Thank you!", `
<p>Your payment is processing. We'll email your supporter key as soon as it clears.</p>
<p class="quiet">Nothing yet after a while? <a href="${escapeHTML(resendUrl)}">Get it sent again</a>.</p>`);
}

export function cancelledPage(): string {
  return page("Checkout cancelled", `<p>Nothing was charged. Thanks for thinking of it!</p>`);
}

export function resendForm(): string {
  return page("Send my key again", `
<p>Enter the email address you bought with, and we'll send your supporter key there.</p>
<form method="post" action="/resend" class="actions">
  <input type="email" name="email" required placeholder="you@example.com" autocomplete="email">
  <button type="submit">Send</button>
</form>`);
}

export function resendDone(): string {
  return page("Check your email", `<p>If that address bought a key, it's on its way.</p>`);
}

export function errorPage(title: string, message: string): string {
  return page(title, `<p>${escapeHTML(message)}</p>`);
}
