# Code Beige's website and service

Code Beige's website and the small service behind it, at `codebeige.mathieutozer.com`:

- **The site** (`site/`, served by `src/site.ts`): the page at `/` and its pictures, style and
  font, and the privacy and terms pages. Plain HTML and CSS, styled as a System 7 desktop, light and dark.
  `scripts/screenshots-vm.sh` retakes the screenshots in `site/img` (light and dark) from the newest
  release, in a Tart VM; `scripts/screenshots.py` does it on this Mac from a fresh build.
- **Supporter keys**, behind "Support Code Beige…": a one-time Stripe purchase that gives a
  supporter key, which the app checks offline on every Mac the supporter uses. It has no database
  and no accounts. Stripe holds the purchases, and a purchase's key is the same every time it's
  made (Ed25519 signatures are deterministic), so the service can always make it again.
- **Releases** (`src/releases.ts`): the website's download link and the Sparkle feed installed
  copies update from. `scripts/release.sh` in the repository uploads each notarized build; they're
  kept on a Fly volume.

## Routes

| Route | What it does |
|---|---|
| `GET /support` | Starts a Stripe Checkout for the supporter price (one-time, Managed Payments, an optional "Name for your supporter badge") and redirects to it. |
| `GET /thanks?session_id=…` | After paying: the key, Copy Key, and Open in Code Beige (`codebeige://supporter?key=…`). A payment still processing gets "we'll email it". |
| `GET /cancelled` | Checkout was cancelled; nothing was charged. |
| `GET` and `POST /resend` | "Send my key again": mails the keys bought with an address, at most every 10 minutes, and answers everyone the same way. |
| `POST /stripe/webhook` | Stripe's `checkout.session.completed` and `checkout.session.async_payment_succeeded` (a delayed payment that cleared): mails the buyer their key. |
| `GET /appcast.xml` | The Sparkle feed: the newest stable release, and the newest beta (`<sparkle:channel>beta`) when it's newer. Copies that turned on Settings › Updates › "Get beta versions" are offered betas. |
| `GET /download` | Redirects to the newest stable release's zip: the website's download button. |
| `GET /download/beta` | Redirects to the newest release, beta or stable. |
| `GET /downloads/<name>` | A release's zip. Each one asked for is counted (`downloads.json` beside the zips): by release, day (UTC) and whether the website or an installed copy updating itself asked. Crawlers and later pieces of a ranged download aren't counted, and nothing about who asked is kept. |
| `GET`, `PUT`, `DELETE /api/releases[/<name>]` | List (with the download counts: `scripts/release.sh downloads` prints them), upload or remove releases (`Authorization: Bearer $UPLOAD_TOKEN`); an upload's version, build, commit, channel, Sparkle signature, minimum macOS and notes come in the query. |
| `POST /api/feedback` | Help ▸ Send Feedback… in the app: files the report (and up to four screenshots) as a page in a Notion Feedback database, with App = Code Beige. Only the owner (`Authorization: Bearer $UPLOAD_TOKEN`) can file with a Status other than New; others get five reports per ten minutes per address. |

## Keys

A key is `base64url(JSON payload).base64url(Ed25519 signature)`. The payload is
`{ version, product, name, issued, purchase }`; there's no email in it. The app carries the
public key (`AppBrand.supporterPublicKey`). `test-vectors.json` has a TEST-ONLY key pair and
tokens that both this service's tests and the app's tests check against
(`bun scripts/make-test-vectors.ts` remakes them from the same key).

## Running it

```sh
bun install
bun test
bun src/server.ts        # :8080; with no secrets it says payments aren't set up
```

Without `SMTP_HOST`, mail is logged instead of sent (locally only; on Fly a send fails instead).

## Secrets (fly secrets set …)

| Secret | What it is |
|---|---|
| `STRIPE_SECRET_KEY` | A **restricted** key (`rk_…`) for the Code Beige account with only **Checkout Sessions: Write** (the service creates, reads and lists Checkout Sessions, nothing else). Not the account's `sk_` secret key. |
| `STRIPE_PRICE_SUPPORTER` | The supporter product's price id (`price_…`). |
| `STRIPE_WEBHOOK_SECRET` | The webhook endpoint's signing secret (`whsec_…`); step 4 pipes it straight into Fly. |
| `SUPPORTER_SIGNING_KEY` | The private key from `scripts/make-keys.ts`: `fly secrets set SUPPORTER_SIGNING_KEY="$(cat <path>)"`. |
| `SMTP_HOST`, `SMTP_USER`, `SMTP_PASS` | Outbound mail (Resend: `smtp.resend.com`, `resend`, and a sending-only API key restricted to the `codebeige.mathieutozer.com` domain). |
| `MAIL_FROM` | Who the key email is from (fly.toml sets a default). |
| `UPLOAD_TOKEN` | What `scripts/release.sh` sends to upload a release (a long random string; the release Mac keeps the same value in `~/.config/codebeige/upload-token`). |
| `NOTION_API_KEY` | The Notion integration key that can write to the Feedback database (`FEEDBACK_DATABASE` in `src/feedback.ts`). Without it, /api/feedback answers 503 and the app keeps reports to send later. |
| `STRIPE_MANAGED_PAYMENTS=0` | Optional: sell as Tozer LLC instead of through Managed Payments, e.g. before approval. |

## Setting it up (the maintainer)

1. **Signing key:** `bun scripts/make-keys.ts ~/.config/codebeige/supporter-signing.key`. Put the
   printed public key in `AppBrand.supporterPublicKey`, and keep the file: a new key would
   invalidate every key sold.
2. **Fly:** `fly apps create <name>` (and set `app` in fly.toml), `fly secrets set …` (above),
   `fly deploy`.
3. **Address:** `fly certs add codebeige.mathieutozer.com`, then the DNS record Fly asks for.
   **Mail:** `codebeige.mathieutozer.com` is a Resend sending domain (its DKIM, SPF and return-path
   records are on subdomains in Route 53), so key emails come from `keys@codebeige.mathieutozer.com`.
4. **Stripe:** the **Tozer LLC** account, which also sells Merrimo Pro, approved for Managed
   Payments. The service only acts on Checkouts it started (`metadata.product=supporter`), so
   other products' sales in the same account pass it by.
   - The product **Code Beige Supporter**: $20 one-time, tax code `txcd_10202000` (Downloadable
     Software - personal use), `metadata.product=supporter`. In live mode it's
     `prod_Vjkgk6lu5rDNT0`, price `price_1UiHAuFmf1yD0qVjTs4jsRRb` (tax-exclusive); the Code Beige
     sandbox has `prod_VZzYsu44aQaQhv`, price `price_1UYpZhCPLGS8IGrUsxrlQ7b4`.
   - A restricted key with Checkout Sessions: Write, set as `STRIPE_SECRET_KEY`.
   - The webhook, created so its signing secret goes straight into Fly without being shown:
     ```bash
     stripe webhook_endpoints create \
       --url https://codebeige.mathieutozer.com/stripe/webhook \
       -d "enabled_events[]=checkout.session.completed" \
       -d "enabled_events[]=checkout.session.async_payment_succeeded" \
       -d api_version=2026-10-28.endive \
       | sed -n '/^{/,$p' | jq -r '"STRIPE_WEBHOOK_SECRET=" + .secret' | fly secrets import
     ```
     Its `api_version` matches `STRIPE_API_VERSION` in `src/checkout.ts`.
5. **Try it** in the sandbox first. Locally: `stripe listen --forward-to localhost:8080/stripe/webhook`
   (it prints a local signing secret for `STRIPE_WEBHOOK_SECRET`), `bun src/server.ts`, then
   /support, pay with card 4242 4242 4242 4242, check /thanks and the email, and open the link
   in the app. Then the same against the deployed service.
