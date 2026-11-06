// Supporter keys: `base64url(JSON payload).base64url(Ed25519 signature)`.
//
// The app checks them offline against the public key it carries, so a key works on any Mac,
// for good, with no server. The signature covers the payload's bytes exactly as sent, so the
// app never has to rebuild the JSON. Ed25519 signatures are deterministic: the same purchase
// always gives the same key, which is why this service needs no database.

import { createPublicKey, sign, verify, type KeyObject } from "node:crypto";

export interface SupporterPayload {
  version: 1;
  product: "supporter";
  name: string;
  issued: string;
  purchase: string;
}

/** Why a key was refused: "malformed", "signature", "version" or "product". */
export class KeyError extends Error {
  constructor(readonly reason: "malformed" | "signature" | "version" | "product" | string) {
    super(reason);
  }
}

/** The parts of a Stripe Checkout Session a key is made from. */
export interface CheckoutSessionLike {
  id: string;
  created: number;
  customer_details?: { name?: string | null; email?: string | null } | null;
  custom_fields?: Array<{ key: string; text?: { value?: string | null } | null }>;
  metadata?: Record<string, string | null | undefined> | null;
}

/** What this service's Checkouts carry in `metadata.product`. The Stripe account may sell other
 *  things too, so only sessions with it earn a key. */
export const SUPPORTER_PRODUCT = "supporter";

export function isSupporterPurchase(session: CheckoutSessionLike): boolean {
  return session.metadata?.product === SUPPORTER_PRODUCT;
}

const NAME_LIMIT = 60;

/** The Checkout custom field asking for the badge's name. Stripe wants these keys alphanumeric. */
export const BADGE_FIELD = "badgename";

/** The key's payload as JSON, its fields always in the same order. */
function payloadJSON(p: SupporterPayload): string {
  return JSON.stringify({ version: p.version, product: p.product, name: p.name, issued: p.issued, purchase: p.purchase });
}

export function encodeKey(payload: SupporterPayload, privateKey: KeyObject): string {
  const bytes = Buffer.from(payloadJSON(payload), "utf8");
  return `${bytes.toString("base64url")}.${sign(null, bytes, privateKey).toString("base64url")}`;
}

const BASE64URL = /^[A-Za-z0-9_-]+$/;

export function decodeKey(token: string, publicKey: KeyObject): SupporterPayload {
  const parts = token.trim().split(".");
  if (parts.length !== 2 || !parts.every((p) => BASE64URL.test(p))) throw new KeyError("malformed");
  const bytes = Buffer.from(parts[0], "base64url");
  const signature = Buffer.from(parts[1], "base64url");
  if (signature.length !== 64 || !verify(null, bytes, publicKey, signature)) throw new KeyError("signature");
  let json: Record<string, unknown>;
  try {
    json = JSON.parse(bytes.toString("utf8"));
  } catch {
    throw new KeyError("malformed");
  }
  if (json.version !== 1) throw new KeyError("version");
  if (json.product !== "supporter") throw new KeyError("product");
  const { name, issued, purchase } = json;
  if (typeof name !== "string" || typeof issued !== "string" || typeof purchase !== "string") {
    throw new KeyError("malformed");
  }
  return { version: 1, product: "supporter", name, issued, purchase };
}

/** The Ed25519 public key whose 32 raw bytes are `base64` (what the app carries). */
export function publicKeyFromRaw(base64: string): KeyObject {
  const x = Buffer.from(base64, "base64").toString("base64url");
  return createPublicKey({ key: { kty: "OKP", crv: "Ed25519", x }, format: "jwk" });
}

/** The public key's 32 raw bytes, base64: the form the app embeds. */
export function rawPublicKey(key: KeyObject): string {
  const jwk = (key.type === "private" ? createPublicKey(key) : key).export({ format: "jwk" });
  return Buffer.from(String(jwk.x), "base64url").toString("base64");
}

/** The key a paid Checkout Session earns: the name for the badge (else the billing name), the
 *  day it was bought (UTC) and the session's id. */
export function payloadForSession(session: CheckoutSessionLike): SupporterPayload {
  const badge = session.custom_fields?.find((f) => f.key === BADGE_FIELD)?.text?.value?.trim();
  const billing = session.customer_details?.name?.trim();
  const name = Array.from(badge || billing || "Supporter").slice(0, NAME_LIMIT).join("").trim();
  const issued = new Date(session.created * 1000).toISOString().slice(0, 10);
  return { version: 1, product: "supporter", name, issued, purchase: session.id };
}
