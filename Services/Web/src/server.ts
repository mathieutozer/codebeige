// Code Beige's website and service at codebeige.mathieutozer.com. The site: the page and its files
// (site.ts). Releases: downloads and the update feed (releases.ts). Supporter keys: start a
// Checkout, show the key after paying, send it again, and take Stripe's webhook (no database:
// Stripe holds the purchases, and a purchase's key is the same every time it's made). Feedback
// from the app, filed in Notion (feedback.ts).

import { createPrivateKey, type KeyObject } from "node:crypto";
import { publicUrl } from "./brand";
import { CheckoutError, createCheckout, paidSessionsFor, retrieveSession, type StripeFetch } from "./checkout";
import { encodeKey, isSupporterPurchase, payloadForSession } from "./key";
import { createMailer, type Mailer } from "./mailer";
import { ResendLimiter } from "./limits";
import { feedbackRoute, WindowLimiter } from "./feedback";
import { releaseRoute, ReleaseStore, versionFacts } from "./releases";
import { siteRoute } from "./site";
import { cancelledPage, errorPage, processingPage, resendDone, resendForm, thanksPage } from "./pages";
import { handleEvent, keyMail, StripeSignatureError, verifyStripeEvent } from "./stripe";

/** How long after sending keys to an address before sending them there again. */
const RESEND_INTERVAL_MS = 10 * 60 * 1000;
/** The longest an email address can be. */
const MAX_ADDRESS = 254;

export interface HandlerDeps {
  fetch: StripeFetch;
  mailer: Mailer;
  /** Nil when SUPPORTER_SIGNING_KEY isn't set: the pages that need it say so. */
  privateKey: KeyObject | null;
  env: Record<string, string | undefined>;
  now?: () => Date;
  /** Runs work the response doesn't wait for (the resend lookup and mail). Tests collect it. */
  background?: (task: Promise<unknown>) => void;
  /** Where releases are kept; without it the release routes aren't there. */
  releases?: ReleaseStore;
  /** The website's folder; without it there's no site. */
  site?: string;
}

const html = (body: string, status = 200) =>
  new Response(body, { status, headers: { "Content-Type": "text/html; charset=utf-8" } });

const notSetUp = () => html(errorPage("Not set up yet", "Payments aren't set up yet. Please try again later."), 503);

export function createHandler(deps: HandlerDeps): (req: Request) => Promise<Response> {
  const { fetch, mailer, privateKey, env } = deps;
  const now = deps.now ?? (() => new Date());
  const background = deps.background ?? ((task) => { task.catch((e) => console.error(`background: ${(e as Error).message}`)); });
  const limiter = new ResendLimiter(RESEND_INTERVAL_MS);
  const feedbackLimiter = new WindowLimiter(5, 10 * 60 * 1000);

  async function support(): Promise<Response> {
    try {
      return Response.redirect(await createCheckout(fetch, env), 303);
    } catch (error) {
      if (error instanceof CheckoutError && error.status === 503) return notSetUp();
      return html(errorPage("Something went wrong", (error as Error).message), 502);
    }
  }

  async function thanks(url: URL): Promise<Response> {
    if (!privateKey) return notSetUp();
    const notFound = () => html(errorPage("No purchase here", "This page is for a purchase that hasn't gone through."), 404);
    const id = url.searchParams.get("session_id") ?? "";
    try {
      const session = await retrieveSession(fetch, env, id);
      if (session && !isSupporterPurchase(session)) return notFound();
      if (session?.status === "complete" && session.payment_status === "unpaid") {
        return html(processingPage(`${publicUrl(env)}/resend`));
      }
      if (!session || session.payment_status !== "paid") return notFound();
      const payload = payloadForSession(session);
      return html(thanksPage(payload.name, encodeKey(payload, privateKey), `${publicUrl(env)}/resend`));
    } catch (error) {
      if (error instanceof CheckoutError && error.status === 503) return notSetUp();
      return html(errorPage("Something went wrong", (error as Error).message), 502);
    }
  }

  async function sendAgain(req: Request): Promise<Response> {
    const form = new URLSearchParams(await req.text());
    const email = (form.get("email") ?? "").trim();
    const limitKey = email.toLowerCase();
    if (!privateKey) console.warn("resend: SUPPORTER_SIGNING_KEY isn't set; nothing sent");
    else if (email.length <= MAX_ADDRESS && email.includes("@") && limiter.allow(limitKey, now().getTime())) {
      // Done after answering, so how long the answer takes says nothing about the address.
      background((async () => {
        try {
          const sessions = await paidSessionsFor(fetch, env, email);
          if (sessions.length) {
            await mailer.send(keyMail(email, sessions.map((s) => encodeKey(payloadForSession(s), privateKey)), env));
          }
        } catch (error) {
          limiter.forget(limitKey);
          console.error(`resend: ${(error as Error).message}`);
        }
      })());
    }
    // The same answer whatever happened, so nobody can tell who has bought.
    return html(resendDone());
  }

  async function webhook(req: Request): Promise<Response> {
    const secret = env.STRIPE_WEBHOOK_SECRET;
    if (!secret || !privateKey) return new Response("not set up", { status: 503 });
    const raw = await req.text();
    let event;
    try {
      event = verifyStripeEvent(raw, req.headers.get("stripe-signature"), secret, now());
    } catch (error) {
      if (error instanceof StripeSignatureError) return new Response(error.message, { status: 400 });
      throw error;
    }
    try {
      const result = await handleEvent(event, { mailer, privateKey, env });
      if (result !== "applied") console.info(`stripe ${event.type} ${event.id}: ${result}`);
      return new Response(result, { status: 200 });
    } catch (error) {
      // Stripe retries a 5xx, and the retry makes the same key.
      console.error(`stripe ${event.type} ${event.id}: ${(error as Error).message}`);
      return new Response("failed", { status: 500 });
    }
  }

  return async (req) => {
    const feedback = await feedbackRoute(req, fetch, env, feedbackLimiter, now().getTime());
    if (feedback) return feedback;
    if (deps.releases) {
      const response = await releaseRoute(req, deps.releases, env, now());
      if (response) return response;
    }
    const url = new URL(req.url);
    const route = `${req.method} ${url.pathname.replace(/\/+$/, "") || "/"}`;
    switch (route) {
      case "GET /support": return support();
      case "GET /thanks": return thanks(url);
      case "GET /cancelled": return html(cancelledPage());
      case "GET /resend": return html(resendForm());
      case "POST /resend": return sendAgain(req);
      case "POST /stripe/webhook": return webhook(req);
      default:
        return (deps.site && siteRoute(req, deps.site, deps.releases && (() => versionFacts(deps.releases!))))
          || html(errorPage("Not found", "There's nothing here."), 404);
    }
  };
}

if (import.meta.main) {
  const signing = process.env.SUPPORTER_SIGNING_KEY;
  const handler = createHandler({
    fetch: (url, init) => fetch(url, init),
    mailer: createMailer(),
    privateKey: signing ? createPrivateKey(signing) : null,
    env: process.env,
    releases: new ReleaseStore(process.env.RELEASES_DIR || "./data/releases", Number(process.env.KEEP_RELEASES || 10)),
    site: process.env.SITE_DIR || new URL("../site", import.meta.url).pathname,
  });
  const server = Bun.serve({ port: Number(process.env.PORT || 8080), fetch: handler });
  console.info(`Code Beige's service on :${server.port}`);
}
