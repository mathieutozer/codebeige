import { expect, test } from "bun:test";
import { createPrivateKey } from "node:crypto";
import vectors from "../test-vectors.json";
import { decodeKey, encodeKey, KeyError, payloadForSession, publicKeyFromRaw, type SupporterPayload } from "../src/key";

const priv = createPrivateKey(vectors.testPrivateKeyPem);
const pub = publicKeyFromRaw(vectors.publicKey);

test("signing is deterministic and matches the shared vectors", () => {
  for (const v of vectors.valid) expect(encodeKey(v.payload as SupporterPayload, priv)).toBe(v.token);
});

test("valid vectors decode to their payloads", () => {
  for (const v of vectors.valid) expect(decodeKey(v.token, pub)).toEqual(v.payload as SupporterPayload);
});

test("each invalid vector is refused for its reason", () => {
  for (const v of vectors.invalid) expect(() => decodeKey(v.token, pub)).toThrow(new KeyError(v.reason));
});

test("the badge name wins, then the billing name, trimmed and capped, dated in UTC", () => {
  const created = Date.UTC(2026, 10, 4, 23, 30) / 1000;
  const session = (badge: string | null, billing: string | null) => ({
    id: "cs_test_1", created, customer_details: { name: billing }, custom_fields: [{ key: "badgename", text: { value: badge } }],
  });
  expect(payloadForSession(session("  Zoë 🎮  ", "Billing Name")))
    .toEqual({ version: 1, product: "supporter", name: "Zoë 🎮", issued: "2026-11-04", purchase: "cs_test_1" });
  expect(payloadForSession(session("", "Billing Name")).name).toBe("Billing Name");
  expect(payloadForSession(session(null, null)).name).toBe("Supporter");
  expect(Array.from(payloadForSession(session("🎮".repeat(80), null)).name)).toHaveLength(60);
});
