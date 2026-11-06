import { expect, test } from "bun:test";
import { createHmac, createPrivateKey } from "node:crypto";
import vectors from "../test-vectors.json";
import { encodeKey, payloadForSession } from "../src/key";
import type { Mail } from "../src/mailer";
import { handleEvent, StripeSignatureError, verifyStripeEvent } from "../src/stripe";

const priv = createPrivateKey(vectors.testPrivateKeyPem);
const secret = "whsec_test_only";
const sign = (body: string, t = Math.floor(Date.now() / 1000), key = secret) =>
  `t=${t},v1=${createHmac("sha256", key).update(`${t}.${body}`).digest("hex")}`;
const session = {
  id: "cs_test_1", created: Date.UTC(2026, 10, 4) / 1000, payment_status: "paid",
  customer_details: { email: "zoe@example.com", name: "Zoë" }, custom_fields: [], metadata: { product: "supporter" },
};
const event = (object: Record<string, unknown>, type = "checkout.session.completed") => ({ id: "evt_1", type, data: { object } });
const capture = () => { const sent: Mail[] = []; return { sent, mailer: { send: async (m: Mail) => { sent.push(m); } } }; };

test("accepts Stripe's signature", () => {
  const body = JSON.stringify(event(session));
  expect(verifyStripeEvent(body, sign(body), secret).id).toBe("evt_1");
});

test("refuses a wrong secret, an old timestamp and a malformed header", () => {
  const body = JSON.stringify(event(session));
  expect(() => verifyStripeEvent(body, sign(body, undefined, "whsec_other"), secret)).toThrow(StripeSignatureError);
  expect(() => verifyStripeEvent(body, sign(body, Math.floor(Date.now() / 1000) - 3600), secret)).toThrow(StripeSignatureError);
  expect(() => verifyStripeEvent(body, "nonsense", secret)).toThrow(StripeSignatureError);
});

test("a paid checkout for something else in the same Stripe account is ignored", async () => {
  const { sent, mailer } = capture();
  const other = { ...session, metadata: { product: "pro", user_id: "u1" } };
  const untagged = { ...session, metadata: {} };
  expect(await handleEvent(event(other), { mailer, privateKey: priv })).toBe("ignored: not a supporter purchase");
  expect(await handleEvent(event(untagged), { mailer, privateKey: priv })).toBe("ignored: not a supporter purchase");
  expect(sent).toHaveLength(0);
});

test("a paid checkout mails the buyer their key, the same on every retry", async () => {
  const { sent, mailer } = capture();
  const token = encodeKey(payloadForSession(session), priv);
  expect(await handleEvent(event(session), { mailer, privateKey: priv })).toBe("applied");
  expect(await handleEvent(event(session), { mailer, privateKey: priv })).toBe("applied");
  expect(sent).toHaveLength(2);
  expect(sent[0].to).toBe("zoe@example.com");
  expect(sent[0].text).toContain(`codebeige://supporter?key=${token}`);
  expect(sent[1].text).toBe(sent[0].text);
});

test("unpaid sessions, other events and sessions without an email send nothing", async () => {
  const { sent, mailer } = capture();
  expect(await handleEvent(event({ ...session, payment_status: "unpaid" }), { mailer, privateKey: priv })).toStartWith("ignored:");
  expect(await handleEvent(event(session, "invoice.paid"), { mailer, privateKey: priv })).toStartWith("ignored:");
  expect(await handleEvent(event({ ...session, customer_details: { name: "Zoë" } }), { mailer, privateKey: priv })).toStartWith("ignored:");
  expect(sent).toHaveLength(0);
});

test("a delayed payment that clears mails the key", async () => {
  const { sent, mailer } = capture();
  expect(await handleEvent(event(session, "checkout.session.async_payment_succeeded"), { mailer, privateKey: priv })).toBe("applied");
  expect(sent).toHaveLength(1);
  expect(sent[0].text).toContain(encodeKey(payloadForSession(session), priv));
});
