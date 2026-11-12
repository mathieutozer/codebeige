// In-app feedback (Help ▸ Send Feedback… in Code Beige). The app posts a report here, and this
// files it as a page in the Notion Feedback database that Merrimo and Trips use too, with
// App = "Code Beige". The Notion key stays on this server, never in the app.
//
//   POST /api/feedback   JSON: type, title, description, app version, Mac and macOS, an email if
//                        they want to hear back, and up to four screenshots (base64 PNG or JPEG).
//
// Only the owner (Bearer UPLOAD_TOKEN, which only the owner's Mac has) files with a Status other
// than New; anyone else's report is New, whatever it asks for. Others are limited to five reports
// per ten minutes from one address.

import { timingSafeEqual } from "node:crypto";

export const FEEDBACK_DATABASE = "459ae6ba-8f03-49a3-96a1-f204df12e50c";
const TYPES = ["Bug", "Feature Request", "Suggestion", "Question", "Polish", "Performance", "Other"];
/** The Feedback database's Statuses a ticket can be filed with (Merrimo's FeedbackStatus). */
const STATUSES = ["New", "Needs Input", "Needs Design", "Investigating", "Future"];
const MAX_TITLE = 200;
const MAX_DESCRIPTION = 20_000;
const MAX_SCREENSHOTS = 4;
const MAX_SCREENSHOT_BYTES = 5 * 1024 * 1024;
const MAX_BODY = 30 * 1024 * 1024;
const PER_ADDRESS = 5;
const WINDOW_MS = 10 * 60 * 1000;
/** Pages with a database parent, as Merrimo files them; file uploads as Notion documents them. */
const PAGES_VERSION = "2022-06-28";
const UPLOADS_VERSION = "2026-03-11";

type Fetch = (url: string, init?: RequestInit) => Promise<Response>;

interface Screenshot { filename: string; contentType: string; bytes: Buffer }
interface Report {
  type: string; title: string; description: string; app: string; appVersion: string; gitSHA: string;
  osVersion: string; device: string; email?: string; wantsNotification: boolean; status: string; screenshots: Screenshot[];
}

class Refused extends Error {}

/** At most `limit` reports per address in any `windowMs`. Old entries go as new ones come. */
export class WindowLimiter {
  private readonly times = new Map<string, number[]>();
  constructor(private readonly limit: number, private readonly windowMs: number) {}

  allow(key: string, now: number): boolean {
    for (const [address, list] of this.times) {
      const recent = list.filter((t) => now - t < this.windowMs);
      if (recent.length) this.times.set(address, recent); else this.times.delete(address);
    }
    const recent = this.times.get(key) ?? [];
    if (recent.length >= this.limit) return false;
    this.times.set(key, [...recent, now]);
    return true;
  }
}

const json = (body: unknown, status: number) => Response.json(body, { status });

function owner(req: Request, token: string | undefined): boolean | "wrong" {
  const header = req.headers.get("authorization");
  if (!header) return false;
  if (!token) return "wrong";
  const given = Buffer.from(header.replace(/^Bearer\s+/i, ""));
  const wanted = Buffer.from(token);
  return given.length === wanted.length && timingSafeEqual(given, wanted) ? true : "wrong";
}

function text(value: unknown, name: string, max: number, required = true): string {
  const result = typeof value === "string" ? value.trim() : "";
  if (required && !result) throw new Refused(`${name} is missing`);
  if (result.length > max) throw new Refused(`${name} is longer than ${max} characters`);
  return result;
}

function screenshot(value: any): Screenshot {
  const contentType = value?.contentType;
  if (contentType !== "image/png" && contentType !== "image/jpeg") throw new Refused("screenshots are PNG or JPEG");
  const bytes = Buffer.from(typeof value?.data === "string" ? value.data : "", "base64");
  const png = bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]));
  const jpeg = bytes.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff]));
  if (!(contentType === "image/png" ? png : jpeg)) throw new Refused("a screenshot isn't the image it says it is");
  if (bytes.length > MAX_SCREENSHOT_BYTES) throw new Refused("a screenshot is larger than 5 MB");
  const filename = text(value?.filename, "a screenshot's filename", 200, false).replace(/[\/\\]/g, "-") || "Screenshot";
  return { filename, contentType, bytes };
}

function parse(body: any, isOwner: boolean): Report {
  if (!body || typeof body !== "object") throw new Refused("the report isn't JSON");
  const type = body.type;
  if (!TYPES.includes(type)) throw new Refused(`type is one of ${TYPES.join(", ")}`);
  const status = body.status ?? "New";
  if (!STATUSES.includes(status)) throw new Refused(`status is one of ${STATUSES.join(", ")}`);
  const wantsNotification = body.wantsNotification === true;
  const email = wantsNotification ? text(body.email, "email", 254, false) : "";
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Refused("that email address doesn't look right");
  const screenshots = Array.isArray(body.screenshots) ? body.screenshots : [];
  if (screenshots.length > MAX_SCREENSHOTS) throw new Refused(`at most ${MAX_SCREENSHOTS} screenshots`);
  return {
    type, status: isOwner ? status : "New", wantsNotification, email: email || undefined,
    title: text(body.title, "title", MAX_TITLE),
    description: text(body.description, "description", MAX_DESCRIPTION, false),
    app: text(body.app, "app", 100, false) || "Code Beige",
    appVersion: text(body.appVersion, "appVersion", 100, false),
    gitSHA: text(body.gitSHA, "gitSHA", 100, false),
    osVersion: text(body.osVersion, "osVersion", 200, false),
    device: text(body.device, "device", 100, false),
    screenshots: screenshots.map(screenshot),
  };
}

function chunks(value: string, size = 1999): string[] {
  const out: string[] = [];
  for (let i = 0; i < value.length; i += size) out.push(value.slice(i, i + size));
  return out;
}

const richText = (content: string) => ({ rich_text: [{ text: { content } }] });

async function notion(fetch: Fetch, key: string, version: string, url: string, body: BodyInit, contentType?: string): Promise<any> {
  const headers: Record<string, string> = { Authorization: `Bearer ${key}`, "Notion-Version": version };
  if (contentType) headers["Content-Type"] = contentType;
  const response = await fetch(url, { method: "POST", headers, body });
  if (!response.ok) throw new Error(`Notion ${response.status} for ${url}: ${(await response.text()).slice(0, 300)}`);
  return response.json();
}

async function upload(fetch: Fetch, key: string, shot: Screenshot): Promise<string> {
  const created = await notion(fetch, key, UPLOADS_VERSION, "https://api.notion.com/v1/file_uploads",
    JSON.stringify({ mode: "single_part", filename: shot.filename, content_type: shot.contentType }), "application/json");
  const form = new FormData();
  form.append("file", new File([new Uint8Array(shot.bytes)], shot.filename, { type: shot.contentType }));
  await notion(fetch, key, UPLOADS_VERSION, created.upload_url ?? `https://api.notion.com/v1/file_uploads/${created.id}/send`, form);
  return created.id;
}

function pageBody(report: Report, uploads: string[]) {
  const properties: Record<string, unknown> = {
    Title: { title: [{ text: { content: report.title } }] },
    Type: { select: { name: report.type } },
    Status: { select: { name: report.status } },
    App: { select: { name: report.app } },
    Platform: { multi_select: [{ name: "macOS" }] },
    Device: richText(report.device),
    "OS Version": richText(report.osVersion),
    "App Version": richText(report.appVersion),
    "Git SHA": richText(report.gitSHA),
  };
  if (report.email) properties.Email = { email: report.email };
  if (report.wantsNotification) properties["Notify on Fix"] = { checkbox: true };
  if (report.type === "Bug") properties.Priority = { select: { name: "Medium" } };
  const children = [
    ...chunks(report.description).map((content) => ({
      object: "block", type: "paragraph", paragraph: { rich_text: [{ type: "text", text: { content } }] },
    })),
    ...uploads.map((id) => ({ object: "block", type: "image", image: { type: "file_upload", file_upload: { id } } })),
  ];
  return { parent: { database_id: FEEDBACK_DATABASE }, properties, ...(children.length ? { children } : {}) };
}

/** Answers POST /api/feedback, or null for any other request. */
export async function feedbackRoute(req: Request, fetch: Fetch, env: Record<string, string | undefined>,
  limiter: WindowLimiter, now: number): Promise<Response | null> {
  if (new URL(req.url).pathname.replace(/\/+$/, "") !== "/api/feedback") return null;
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  const isOwner = owner(req, env.UPLOAD_TOKEN);
  if (isOwner === "wrong") return json({ error: "unauthorized" }, 401);
  if (Number(req.headers.get("content-length") ?? 0) > MAX_BODY) return json({ error: "the report is too large" }, 413);
  let report: Report;
  try {
    const raw = await req.text();
    if (raw.length > MAX_BODY) return json({ error: "the report is too large" }, 413);
    let body: unknown;
    try { body = JSON.parse(raw); } catch { throw new Refused("the report isn't JSON"); }
    report = parse(body, isOwner);
  } catch (error) {
    if (error instanceof Refused) return json({ error: error.message }, 400);
    throw error;
  }
  const key = env.NOTION_API_KEY;
  if (!key) return json({ error: "feedback isn't set up yet (NOTION_API_KEY)" }, 503);
  const address = req.headers.get("fly-client-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "local";
  if (!isOwner && !limiter.allow(address, now)) return json({ error: "too many reports; try again in a few minutes" }, 429);
  try {
    const uploads: string[] = [];
    for (const shot of report.screenshots) uploads.push(await upload(fetch, key, shot));
    const page = await notion(fetch, key, PAGES_VERSION, "https://api.notion.com/v1/pages", JSON.stringify(pageBody(report, uploads)), "application/json");
    console.info(`feedback: ${report.type} "${report.title}" → ${page.url ?? page.id}`);
    return json({ url: page.url ?? null }, 201);
  } catch (error) {
    console.error(`feedback: ${(error as Error).message}`);
    return json({ error: "couldn't reach Notion; try again later" }, 502);
  }
}
