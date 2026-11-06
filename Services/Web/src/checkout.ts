// The Stripe calls: start a Checkout, fetch one session, list a buyer's sessions.

import { publicUrl } from "./brand";
import { BADGE_FIELD, isSupporterPurchase, SUPPORTER_PRODUCT, type CheckoutSessionLike } from "./key";

/** How the service reaches Stripe: `fetch`, swapped in tests so they never touch the network. */
export type StripeFetch = (url: string, init?: RequestInit) => Promise<Response>;

export const STRIPE_API = "https://api.stripe.com/v1";
/** Pinned. Managed Payments needs basil or later; this is the latest (endive), which also takes
 *  `integration_identifier`. The webhook endpoint is created with the same version. */
export const STRIPE_API_VERSION = "2026-10-28.endive";
/** Labels the service's Checkouts in the Dashboard, to compare checkout flows. */
export const INTEGRATION_IDENTIFIER = "codebeige-supporter-ylpujtve";

/** A Checkout session as the pages and the resend form read it. */
export type Session = CheckoutSessionLike & { payment_status?: string; status?: string };

type Env = Record<string, string | undefined>;

/** Something the service can't do right now; `status` is the HTTP answer. */
export class CheckoutError extends Error {
  constructor(message: string, readonly status: 502 | 503) {
    super(message);
  }
}

function headers(secretKey: string, form = false): Record<string, string> {
  return {
    Authorization: `Bearer ${secretKey}`,
    "Stripe-Version": STRIPE_API_VERSION,
    ...(form ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
  };
}

function secretKey(env: Env): string {
  if (!env.STRIPE_SECRET_KEY) throw new CheckoutError("Payments aren't set up yet", 503);
  return env.STRIPE_SECRET_KEY;
}

/** Starts a one-time Checkout for the supporter price and answers its page's URL. The session
 *  asks for an optional name for the supporter badge. */
export async function createCheckout(fetch: StripeFetch, env: Env): Promise<string> {
  const key = secretKey(env);
  const price = env.STRIPE_PRICE_SUPPORTER;
  if (!price) throw new CheckoutError("Payments aren't set up yet", 503);
  const base = publicUrl(env);
  const form = new URLSearchParams({
    mode: "payment",
    "line_items[0][price]": price,
    "line_items[0][quantity]": "1",
    "custom_fields[0][key]": BADGE_FIELD,
    "custom_fields[0][label][type]": "custom",
    "custom_fields[0][label][custom]": "Name for your supporter badge",
    "custom_fields[0][type]": "text",
    "custom_fields[0][optional]": "true",
    // Marks the session as this service's: the account may sell other things too.
    "metadata[product]": SUPPORTER_PRODUCT,
    integration_identifier: INTEGRATION_IDENTIFIER,
    success_url: `${base}/thanks?session_id={CHECKOUT_SESSION_ID}`,
    cancel_url: `${base}/cancelled`,
  });
  // Stripe Managed Payments: Stripe is the merchant of record (tax, fraud, disputes).
  // STRIPE_MANAGED_PAYMENTS=0 sells as Tozer LLC instead (e.g. live mode before approval).
  if (env.STRIPE_MANAGED_PAYMENTS !== "0") form.set("managed_payments[enabled]", "true");
  const res = await fetch(`${STRIPE_API}/checkout/sessions`, { method: "POST", headers: headers(key, true), body: form.toString() });
  const json = (await res.json().catch(() => null)) as { url?: unknown; error?: { message?: unknown } } | null;
  if (!res.ok || typeof json?.url !== "string") {
    console.error(`stripe checkout: ${res.status}`, json?.error?.message ?? json);
    throw new CheckoutError("Couldn't start checkout. Try again in a moment.", 502);
  }
  return json.url;
}

const SESSION_ID = /^cs_[A-Za-z0-9_]+$/;

/** The Checkout session with this id, or nil when Stripe doesn't know it (or it isn't one). */
export async function retrieveSession(fetch: StripeFetch, env: Env, id: string): Promise<Session | null> {
  if (!SESSION_ID.test(id)) return null;
  const res = await fetch(`${STRIPE_API}/checkout/sessions/${id}`, { headers: headers(secretKey(env)) });
  if (res.status === 404) return null;
  if (!res.ok) throw new CheckoutError("Couldn't reach Stripe. Try again in a moment.", 502);
  return (await res.json()) as Session;
}

/** Every paid supporter Checkout for this address, looked up as typed and in lower case (Stripe
 *  doesn't promise to match the address's case). */
export async function paidSessionsFor(fetch: StripeFetch, env: Env, email: string): Promise<Session[]> {
  const found = new Map<string, Session>();
  for (const address of new Set([email, email.toLowerCase()])) {
    const query = new URLSearchParams({ "customer_details[email]": address, status: "complete", limit: "100" });
    const res = await fetch(`${STRIPE_API}/checkout/sessions?${query}`, { headers: headers(secretKey(env)) });
    if (!res.ok) throw new CheckoutError("Couldn't reach Stripe. Try again in a moment.", 502);
    const json = (await res.json()) as { data?: Session[] };
    for (const session of json.data ?? []) {
      if (session.payment_status === "paid" && isSupporterPurchase(session)) found.set(session.id, session);
    }
  }
  return [...found.values()];
}
