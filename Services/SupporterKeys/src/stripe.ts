// Stripe's webhook: a paid Checkout earns a supporter key, mailed to the buyer.

import { createHmac, timingSafeEqual, type KeyObject } from "node:crypto";
import { APP_NAME, publicUrl, URL_SCHEME } from "./brand";
import { encodeKey, payloadForSession, type CheckoutSessionLike, isSupporterPurchase } from "./key";
import type { Mailer } from "./mailer";

/** A webhook body that isn't from Stripe, or is too old to trust. */
export class StripeSignatureError extends Error {}

/** The parts of a Stripe event this service reads. */
export interface StripeEvent {
  id: string;
  type: string;
  data: { object: Record<string, unknown> };
}

/** How far a webhook's timestamp may be from now: Stripe's own libraries default to 5 minutes. */
const TOLERANCE_SECONDS = 300;

/** Checks a `Stripe-Signature` header (`t=<unix>,v1=<hex>[,v1=…]`) against the raw body and
 *  returns the parsed event. The signature is HMAC-SHA256 of `"<t>.<body>"` keyed with the
 *  endpoint's signing secret. */
export function verifyStripeEvent(
  rawBody: string, header: string | undefined | null, secret: string, now: Date = new Date(),
): StripeEvent {
  if (!header) throw new StripeSignatureError("Missing Stripe-Signature header");
  let timestamp: number | undefined;
  const signatures: string[] = [];
  for (const part of header.split(",")) {
    const [key, value] = part.split("=", 2).map((s) => s.trim());
    if (key === "t") timestamp = Number(value);
    else if (key === "v1" && value) signatures.push(value);
  }
  if (timestamp === undefined || !Number.isFinite(timestamp) || signatures.length === 0) {
    throw new StripeSignatureError("Malformed Stripe-Signature header");
  }
  if (Math.abs(now.getTime() / 1000 - timestamp) > TOLERANCE_SECONDS) {
    throw new StripeSignatureError("Stripe-Signature timestamp is outside the tolerance");
  }
  const expected = createHmac("sha256", secret).update(`${timestamp}.${rawBody}`, "utf8").digest();
  const matches = signatures.some((hex) => {
    const given = Buffer.from(hex, "hex");
    return given.length === expected.length && timingSafeEqual(given, expected);
  });
  if (!matches) throw new StripeSignatureError("No matching Stripe signature");
  return JSON.parse(rawBody) as StripeEvent;
}

/** The key's email: the key, the one-click link, and where to get it again. */
export function keyMail(to: string, tokens: string[], env?: Record<string, string | undefined>) {
  const keys = tokens.map((token) => `${token}\n\nOr open it in ${APP_NAME} in one click:\n${URL_SCHEME}://supporter?key=${token}`);
  return {
    to,
    subject: `Your ${APP_NAME} supporter key`,
    text: `Thank you for supporting ${APP_NAME}!\n\n`
      + `Your supporter key:\n\n${keys.join("\n\n---\n\n")}\n\n`
      + `In ${APP_NAME}, choose Enter Supporter Key and paste it. It works on all your Macs.\n\n`
      + `Lost it? Get it sent again at ${publicUrl(env)}/resend\n`,
  };
}

/** Handles one verified event. Only a paid `checkout.session.completed` with an email does
 *  anything: it mails the buyer their key. The key is the same every time, so a retried
 *  event just sends the same mail again; there's nothing to record. */
export async function handleEvent(
  event: StripeEvent, deps: { mailer: Mailer; privateKey: KeyObject; env?: Record<string, string | undefined> },
): Promise<"applied" | `ignored: ${string}`> {
  // A delayed payment method completes the session unpaid, then sends async_payment_succeeded.
  if (event.type !== "checkout.session.completed" && event.type !== "checkout.session.async_payment_succeeded") {
    return `ignored: ${event.type} not handled`;
  }
  const session = event.data.object as unknown as CheckoutSessionLike & { payment_status?: string };
  if (!isSupporterPurchase(session)) return "ignored: not a supporter purchase";
  if (session.payment_status !== "paid") return `ignored: payment_status ${session.payment_status ?? "missing"}`;
  const email = session.customer_details?.email?.trim();
  if (!email) return "ignored: no customer email";
  const token = encodeKey(payloadForSession(session), deps.privateKey);
  await deps.mailer.send(keyMail(email, [token], deps.env));
  return "applied";
}
