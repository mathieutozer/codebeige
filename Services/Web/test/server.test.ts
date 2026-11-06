import { expect, test } from "bun:test";
import { createHmac, createPrivateKey } from "node:crypto";
import vectors from "../test-vectors.json";
import { encodeKey, payloadForSession } from "../src/key";
import type { Mail } from "../src/mailer";
import { createHandler } from "../src/server";

const priv = createPrivateKey(vectors.testPrivateKeyPem);
const env = { STRIPE_SECRET_KEY: "sk_test_only", STRIPE_PRICE_SUPPORTER: "price_test", STRIPE_WEBHOOK_SECRET: "whsec_test_only" };
type Call = { url: string; method: string; body: URLSearchParams; headers: Headers };

const paid = (id: string, extra: Record<string, unknown> = {}) => ({
  id, created: Date.UTC(2026, 10, 4) / 1000, payment_status: "paid", status: "complete",
  customer_details: { email: "buyer@example.com", name: "Buyer" }, custom_fields: [], metadata: { product: "supporter" }, ...extra,
});
const keyFor = (session: ReturnType<typeof paid>) => encodeKey(payloadForSession(session), priv);

/** A handler whose Stripe answers from `sessions` (by id) and `lists` (by email). */
function setup(opts: {
  env?: Record<string, string | undefined>; sessions?: Record<string, object>; lists?: Record<string, object[]>; now?: () => Date;
  mailer?: { send: (m: Mail) => Promise<void> }; listFails?: () => boolean;
} = {}) {
  const calls: Call[] = [];
  const sent: Mail[] = [];
  const pending: Promise<unknown>[] = [];
  const fetch = async (url: string, init: RequestInit = {}) => {
    calls.push({ url, method: init.method ?? "GET", body: new URLSearchParams(String(init.body ?? "")), headers: new Headers(init.headers) });
    const u = new URL(url);
    if (init.method === "POST" && u.pathname === "/v1/checkout/sessions") {
      return Response.json({ id: "cs_test_1", url: "https://checkout.stripe.com/c/pay/cs_test_1" });
    }
    const one = u.pathname.match(/^\/v1\/checkout\/sessions\/([^/]+)$/);
    if (one) {
      const session = opts.sessions?.[one[1]];
      return session ? Response.json(session) : Response.json({ error: { message: "No such checkout.session" } }, { status: 404 });
    }
    if (u.pathname === "/v1/checkout/sessions") {
      if (opts.listFails?.()) return new Response("stripe is down", { status: 500 });
      return Response.json({ data: opts.lists?.[u.searchParams.get("customer_details[email]") ?? ""] ?? [], has_more: false });
    }
    return new Response("unexpected", { status: 500 });
  };
  const handler = createHandler({
    fetch, mailer: opts.mailer ?? { send: async (m: Mail) => { sent.push(m); } }, privateKey: priv, env: opts.env ?? env, now: opts.now,
    background: (task) => { pending.push(task); },
  });
  const settled = () => Promise.all(pending);
  return { handler, calls, sent, settled };
}

const resend = (handler: (req: Request) => Promise<Response>, email: string) =>
  handler(new Request("https://x/resend", { method: "POST", body: new URLSearchParams({ email }) }));

test("/support starts a one-time Checkout with the badge-name field and redirects", async () => {
  const { handler, calls } = setup();
  const res = await handler(new Request("https://codebeige.mathieutozer.com/support"));
  expect(res.status).toBe(303);
  expect(res.headers.get("location")).toBe("https://checkout.stripe.com/c/pay/cs_test_1");
  const form = calls[0].body;
  expect(form.get("mode")).toBe("payment");
  expect(form.get("line_items[0][price]")).toBe("price_test");
  expect(form.get("managed_payments[enabled]")).toBe("true");
  expect(form.get("custom_fields[0][key]")).toBe("badgename");
  expect(form.get("custom_fields[0][optional]")).toBe("true");
  expect(form.get("metadata[product]")).toBe("supporter");
  expect(form.get("success_url")).toBe("https://codebeige.mathieutozer.com/thanks?session_id={CHECKOUT_SESSION_ID}");
  expect(calls[0].headers.get("stripe-version")).toBe("2026-10-28.endive");
  expect(form.get("integration_identifier")).toMatch(/^codebeige-supporter-[a-z]{8}$/);
  expect(form.get("payment_method_types[0]")).toBeNull();
});

test("/support says payments aren't set up when Stripe isn't configured", async () => {
  const res = await setup({ env: {} }).handler(new Request("https://x/support"));
  expect(res.status).toBe(503);
  expect(await res.text()).toContain("Payments aren't set up yet");
});

test("/thanks shows the key and the open link for a paid session, escaped", async () => {
  const session = paid("cs_test_1", { custom_fields: [{ key: "badgename", text: { value: "<b>Zoë</b>" } }] });
  const res = await setup({ sessions: { cs_test_1: session } }).handler(new Request("https://x/thanks?session_id=cs_test_1"));
  const body = await res.text();
  expect(res.status).toBe(200);
  expect(body).toContain(keyFor(session));
  expect(body).toContain(`codebeige://supporter?key=${keyFor(session)}`);
  expect(body).toContain("Open in Code Beige");
  expect(body).toContain("&lt;b&gt;Zoë&lt;/b&gt;");
  expect(body).not.toContain("<b>Zoë</b>");
});

test("/thanks refuses an unpaid or unknown session", async () => {
  const { handler } = setup({ sessions: { cs_test_open: paid("cs_test_open", { payment_status: "unpaid", status: "open" }) } });
  expect((await handler(new Request("https://x/thanks?session_id=cs_test_open"))).status).toBe(404);
  expect((await handler(new Request("https://x/thanks?session_id=cs_test_nope"))).status).toBe(404);
  expect((await handler(new Request("https://x/thanks"))).status).toBe(404);
});

test("/resend answers the same whether or not the address bought, and mails only buyers", async () => {
  const bought = paid("cs_test_b");
  const unpaid = paid("cs_test_u", { payment_status: "unpaid" });
  const { handler, sent, settled } = setup({ lists: { "buyer@example.com": [bought, unpaid] } });
  const a = await resend(handler, "buyer@example.com");
  const b = await resend(handler, "nobody@example.com");
  await settled();
  expect(a.status).toBe(200);
  expect(b.status).toBe(200);
  expect(await a.text()).toBe(await b.text());
  expect(sent).toHaveLength(1);
  expect(sent[0].to).toBe("buyer@example.com");
  expect(sent[0].text).toContain(keyFor(bought));
  expect(sent[0].text).not.toContain(keyFor(unpaid));
});

test("/thanks and /resend leave out purchases of anything else in the Stripe account", async () => {
  const other = paid("cs_test_other", { metadata: { product: "pro", user_id: "u1" } });
  const mine = paid("cs_test_mine");
  const { handler, sent, settled } = setup({ sessions: { cs_test_other: other }, lists: { "buyer@example.com": [other, mine] } });
  expect((await handler(new Request("https://x/thanks?session_id=cs_test_other"))).status).toBe(404);
  await resend(handler, "buyer@example.com");
  await settled();
  expect(sent).toHaveLength(1);
  expect(sent[0].text).toContain(keyFor(mine));
  expect(sent[0].text).not.toContain(keyFor(other));
});

test("/resend sends at most one mail per address every 10 minutes", async () => {
  let now = Date.UTC(2026, 10, 4, 12, 0);
  const { handler, sent, settled } = setup({ lists: { "buyer@example.com": [paid("cs_test_b")] }, now: () => new Date(now) });
  await resend(handler, "buyer@example.com");
  now += 60_000;
  await resend(handler, " Buyer@Example.com ");
  await settled();
  expect(sent).toHaveLength(1);
  now += 11 * 60_000;
  await resend(handler, "buyer@example.com");
  await settled();
  expect(sent).toHaveLength(2);
});

test("the webhook route refuses a bad signature and accepts a good one", async () => {
  const { handler, sent } = setup();
  const body = JSON.stringify({ id: "evt_1", type: "checkout.session.completed", data: { object: paid("cs_test_w") } });
  const t = Math.floor(Date.now() / 1000);
  const signature = `t=${t},v1=${createHmac("sha256", env.STRIPE_WEBHOOK_SECRET).update(`${t}.${body}`).digest("hex")}`;
  const unsigned = await handler(new Request("https://x/stripe/webhook", { method: "POST", body }));
  expect(unsigned.status).toBe(400);
  const signed = await handler(new Request("https://x/stripe/webhook", { method: "POST", body, headers: { "stripe-signature": signature } }));
  expect(signed.status).toBe(200);
  expect(sent).toHaveLength(1);
  expect(sent[0].text).toContain(keyFor(paid("cs_test_w")));
});

test("/thanks says a payment that's still processing will be emailed, with the resend link", async () => {
  const processing = paid("cs_test_p", { payment_status: "unpaid", status: "complete" });
  const res = await setup({ sessions: { cs_test_p: processing } }).handler(new Request("https://x/thanks?session_id=cs_test_p"));
  const body = await res.text();
  expect(res.status).toBe(200);
  expect(body).toContain("Your payment is processing");
  expect(body).toContain("https://codebeige.mathieutozer.com/resend");
  expect(body).not.toContain(keyFor(processing));
});

test("/resend answers before the lookup and the mail are done", async () => {
  const { handler } = setup({ lists: { "buyer@example.com": [paid("cs_test_b")] }, mailer: { send: () => new Promise<void>(() => {}) } });
  const answer = await Promise.race([resend(handler, "buyer@example.com"), Bun.sleep(200).then(() => "timed out")]);
  expect(answer).not.toBe("timed out");
});

test("/resend ignores an address longer than an address can be", async () => {
  const { handler, calls, settled } = setup();
  const res = await resend(handler, "a".repeat(250) + "@example.com");
  await settled();
  expect(res.status).toBe(200);
  expect(calls).toHaveLength(0);
});

test("/resend finds a purchase made with capitals in the address", async () => {
  const { handler, sent, settled } = setup({ lists: { "Ada@Example.com": [paid("cs_test_ada")] } });
  await resend(handler, " Ada@Example.com ");
  await settled();
  expect(sent).toHaveLength(1);
  expect(sent[0].text).toContain(keyFor(paid("cs_test_ada")));
});

test("/resend tries again straight away when Stripe couldn't be reached", async () => {
  let down = true;
  const { handler, sent, settled } = setup({ lists: { "buyer@example.com": [paid("cs_test_b")] }, listFails: () => down });
  await resend(handler, "buyer@example.com");
  await settled();
  down = false;
  await resend(handler, "buyer@example.com");
  await settled();
  expect(sent).toHaveLength(1);
});
