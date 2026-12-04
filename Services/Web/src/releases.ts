// Code Beige's releases: the notarized zips the release script uploads, the Sparkle appcast that
// installed copies read, and the download links the website points at. Kept on disk (a Fly
// volume): each zip beside a .json of what it is, and downloads.json, a count of the zips asked
// for: by release, day and whether the website or an installed copy asked. Nothing about who.
//
//   GET    /appcast.xml               the newest stable release, and a newer beta (channel "beta")
//   GET    /download                  the newest stable release
//   GET    /download/beta             the newest release, beta or stable
//   GET    /downloads/<name>          a release's zip
//   GET    /api/releases              everything kept, and the download counts (Bearer UPLOAD_TOKEN)
//   PUT    /api/releases/<name>?…     upload (Bearer UPLOAD_TOKEN); what it is comes in the query
//   DELETE /api/releases/<name>       remove one (Bearer UPLOAD_TOKEN)

import { timingSafeEqual } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { APP_NAME, publicUrl } from "./brand";

export type Channel = "stable" | "beta";

export interface Release {
  name: string;
  version: string;
  /** The commit count the app was built at: what Sparkle compares. */
  build: number;
  sha: string;
  channel: Channel;
  /** Sparkle's EdDSA signature of the zip. */
  edSignature: string;
  /** The app's LSMinimumSystemVersion, so Sparkle never offers it to a Mac that can't run it. */
  minimumSystemVersion: string;
  notes: string;
  size: number;
  sha256: string;
  publishedAt: string;
}

/** Who asked for a zip: a person at the website, or an installed copy updating itself. */
export type DownloadSource = "site" | "update";
/** Downloads begun, by release name, then day (UTC, YYYY-MM-DD), then source. */
export type Downloads = Record<string, Record<string, Partial<Record<DownloadSource, number>>>>;

/** What a request for a zip counts as, or null when it shouldn't count: a crawler, or a later
 *  piece of a download already counted. */
export function downloadSource(req: Request): DownloadSource | null {
  const range = req.headers.get("range");
  if (range && !/^bytes=0-/.test(range.trim())) return null;
  const agent = req.headers.get("user-agent") ?? "";
  if (/bot|crawl|spider|slurp|preview/i.test(agent)) return null;
  return /sparkle/i.test(agent) ? "update" : "site";
}

/** The largest zip the service takes. */
const MAX_UPLOAD = 512 * 1024 * 1024;
const NAME = /^[A-Za-z0-9][A-Za-z0-9._-]{0,99}\.zip$/;
const CHECKS: Record<string, RegExp> = {
  version: /^\d+\.\d+\.\d+$/,
  build: /^\d{1,9}$/,
  sha: /^[0-9a-f]{7,40}$/,
  channel: /^(stable|beta)$/,
  edsig: /^[A-Za-z0-9+/]{86}==$/,
  minimumSystemVersion: /^\d+(\.\d+){0,2}$/,
};

export class ReleaseStore {
  constructor(readonly dir: string, readonly keep = 10) {
    mkdirSync(dir, { recursive: true });
  }

  /** Every release kept, newest build first. */
  list(): Release[] {
    const releases: Release[] = [];
    for (const file of readdirSync(this.dir)) {
      if (!file.endsWith(".zip.json")) continue;
      try {
        const release = JSON.parse(readFileSync(join(this.dir, file), "utf8")) as Release;
        if (existsSync(join(this.dir, release.name))) releases.push(release);
      } catch {
        // A half-written record: skip it.
      }
    }
    return releases.sort((a, b) => b.build - a.build);
  }

  get(name: string): Release | undefined {
    return NAME.test(name) ? this.list().find((r) => r.name === name) : undefined;
  }

  /** The newest release on any of `channels`. */
  newest(...channels: Channel[]): Release | undefined {
    return this.list().find((r) => channels.includes(r.channel));
  }

  path(name: string): string {
    return join(this.dir, name);
  }

  /** Every count kept, including for releases since pruned. */
  downloads(): Downloads {
    try {
      return JSON.parse(readFileSync(this.path("downloads.json"), "utf8")) as Downloads;
    } catch {
      return {};
    }
  }

  /** One more download of `name` on `day`, written aside first so the file is never half there. */
  count(name: string, source: DownloadSource, day: string): void {
    const all = this.downloads();
    const counts = ((all[name] ??= {})[day] ??= {});
    counts[source] = (counts[source] ?? 0) + 1;
    const part = this.path(".downloads.json.part");
    writeFileSync(part, JSON.stringify(all));
    renameSync(part, this.path("downloads.json"));
  }

  /** Keeps the zip from `body`, written aside first so a broken upload never replaces a good one. */
  async put(name: string, body: Request, facts: Omit<Release, "name" | "size" | "sha256" | "publishedAt">): Promise<Release> {
    const part = join(this.dir, `.${name}.${Date.now()}.part`);
    try {
      await Bun.write(part, body);
      const hasher = new Bun.CryptoHasher("sha256");
      for await (const chunk of Bun.file(part).stream()) hasher.update(chunk);
      const release: Release = {
        ...facts, name, size: Bun.file(part).size, sha256: hasher.digest("hex"), publishedAt: new Date().toISOString(),
      };
      renameSync(part, this.path(name));
      writeFileSync(this.path(`${name}.json`), JSON.stringify(release, null, 2));
      this.prune();
      return release;
    } finally {
      rmSync(part, { force: true });
    }
  }

  remove(name: string): boolean {
    if (!this.get(name)) return false;
    rmSync(this.path(name), { force: true });
    rmSync(this.path(`${name}.json`), { force: true });
    return true;
  }

  /** Keeps the newest `keep` releases, and always the newest stable and newest beta. */
  private prune(): void {
    const releases = this.list();
    const kept = new Set(releases.slice(0, this.keep).map((r) => r.name));
    for (const channel of ["stable", "beta"] as Channel[]) {
      const newest = releases.find((r) => r.channel === channel);
      if (newest) kept.add(newest.name);
    }
    for (const r of releases) if (!kept.has(r.name)) this.remove(r.name);
  }
}

const escape = (text: string) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/** Release notes as HTML: lines starting "- " become a list, the rest paragraphs. Every `<` and
 *  `>` in them is escaped, so "]]>" can never end the CDATA section early. */
export function notesHtml(notes: string): string {
  const out: string[] = [];
  let list: string[] = [];
  const flush = () => { if (list.length) out.push(`<ul>${list.map((i) => `<li>${i}</li>`).join("")}</ul>`); list = []; };
  for (const line of notes.split(/\r?\n/).map((l) => l.trim())) {
    if (line.startsWith("- ")) list.push(escape(line.slice(2)));
    else { flush(); if (line) out.push(`<p>${escape(line)}</p>`); }
  }
  flush();
  return out.join("");
}

function item(r: Release, base: string): string {
  // "0.2.0 beta" in Sparkle's update prompt. Sparkle compares sparkle:version (the build), so the
  // label is display only, and the app itself stays unlabelled: a promoted beta is the same zip.
  const shown = r.channel === "beta" ? `${r.version} beta` : r.version;
  return `    <item>
      <title>${escape(`${APP_NAME} ${shown}`)}</title>
      <pubDate>${new Date(r.publishedAt).toUTCString()}</pubDate>
      <sparkle:version>${r.build}</sparkle:version>
      <sparkle:shortVersionString>${escape(shown)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${escape(r.minimumSystemVersion)}</sparkle:minimumSystemVersion>${r.channel === "beta" ? `
      <sparkle:channel>beta</sparkle:channel>` : ""}
      <description><![CDATA[${notesHtml(r.notes)}]]></description>
      <enclosure url="${base}/downloads/${encodeURIComponent(r.name)}" length="${r.size}" type="application/octet-stream" sparkle:edSignature="${r.edSignature}"/>
    </item>
`;
}

/** What the page says about versions, to go before its other facts: the version Download gives,
 *  and a newer beta as a link to it. Nothing when there's no release yet. */
export function versionFacts(store: ReleaseStore): string {
  const stable = store.newest("stable");
  const beta = store.newest("beta");
  const newer = beta && (!stable || beta.build > stable.build) ? `<a href="/download/beta">${escape(beta.version)} beta</a>` : "";
  if (!stable) return newer ? `Version ${newer} · ` : "";
  return `Version ${escape(stable.version)}${newer ? ` (${newer})` : ""} · `;
}

/** The appcast: the newest stable release (offered to everyone), and the newest beta when it's
 *  newer than that (offered to copies that allow the beta channel). */
export function appcast(store: ReleaseStore, base: string): string {
  const stable = store.newest("stable");
  const beta = store.newest("beta");
  const items = [beta && (!stable || beta.build > stable.build) ? beta : undefined, stable].filter((r): r is Release => !!r);
  return `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>${escape(APP_NAME)}</title>
    <link>${base}</link>
${items.map((r) => item(r, base)).join("")}  </channel>
</rss>
`;
}

function authorized(req: Request, token: string): boolean {
  const given = Buffer.from((req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, ""));
  const wanted = Buffer.from(token);
  return given.length === wanted.length && timingSafeEqual(given, wanted);
}

const json = (body: unknown, status = 200) => Response.json(body, { status });
const notFound = () => new Response("Not found", { status: 404 });

/** Answers the release routes, or null for any other request. */
export async function releaseRoute(req: Request, store: ReleaseStore, env: Record<string, string | undefined>, now = new Date()): Promise<Response | null> {
  const url = new URL(req.url);
  const path = url.pathname.replace(/\/+$/, "") || "/";
  const base = publicUrl(env);
  const noStore = { "Cache-Control": "no-store" };

  if (req.method === "GET" && path === "/appcast.xml") {
    return new Response(appcast(store, base), { headers: { "Content-Type": "application/xml; charset=utf-8", ...noStore } });
  }
  if (req.method === "GET" && (path === "/download" || path === "/download/beta")) {
    const release = path === "/download" ? store.newest("stable") : store.newest("stable", "beta");
    if (!release) return new Response(`There's no ${APP_NAME} download yet.`, { status: 404 });
    return new Response(null, { status: 302, headers: { Location: `${base}/downloads/${encodeURIComponent(release.name)}`, ...noStore } });
  }
  if (req.method === "GET" && path.startsWith("/downloads/")) {
    const release = store.get(decodeURIComponent(path.slice("/downloads/".length)));
    if (!release) return notFound();
    const source = downloadSource(req);
    try {
      if (source) store.count(release.name, source, now.toISOString().slice(0, 10));
    } catch (error) {
      // The download matters more than its count.
      console.error(`downloads: ${(error as Error).message}`);
    }
    return new Response(Bun.file(store.path(release.name)), {
      headers: { "Content-Type": "application/zip", "Content-Disposition": `attachment; filename="${release.name}"` },
    });
  }
  if (path !== "/api/releases" && !path.startsWith("/api/releases/")) return null;

  const token = env.UPLOAD_TOKEN;
  if (!token) return json({ error: "uploads aren't set up (UPLOAD_TOKEN)" }, 503);
  if (!authorized(req, token)) return json({ error: "unauthorized" }, 401);
  if (req.method === "GET" && path === "/api/releases") return json({ releases: store.list(), downloads: store.downloads() });

  const name = decodeURIComponent(path.slice("/api/releases/".length));
  if (req.method === "DELETE") return store.remove(name) ? json({ removed: name }) : notFound();
  if (req.method !== "PUT") return json({ error: "method not allowed" }, 405);

  if (!NAME.test(name)) return json({ error: "the name must be a .zip file name" }, 400);
  const facts: Record<string, string> = {};
  for (const [key, pattern] of Object.entries(CHECKS)) {
    const value = url.searchParams.get(key) ?? "";
    if (!pattern.test(value)) return json({ error: `${key} isn't valid` }, 400);
    facts[key] = value;
  }
  const notes = url.searchParams.get("notes") ?? "";
  if (notes.length > 8000) return json({ error: "notes are too long" }, 400);
  if (Number(req.headers.get("content-length") ?? 0) > MAX_UPLOAD) return json({ error: "too large" }, 413);

  const release = await store.put(name, req, {
    version: facts.version, build: Number(facts.build), sha: facts.sha, channel: facts.channel as Channel,
    edSignature: facts.edsig, minimumSystemVersion: facts.minimumSystemVersion, notes,
  });
  return json(release);
}
