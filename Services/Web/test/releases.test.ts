import { afterEach, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ReleaseStore } from "../src/releases";
import { createHandler } from "../src/server";

const TOKEN = "upload-token-for-tests";
const SIG = "A".repeat(86) + "==";
const dirs: string[] = [];
afterEach(() => { for (const d of dirs.splice(0)) rmSync(d, { recursive: true, force: true }); });

function setup(env: Record<string, string | undefined> = { UPLOAD_TOKEN: TOKEN, PUBLIC_URL: "https://codebeige.mathieutozer.com" }, keep?: number) {
  const dir = mkdtempSync(join(tmpdir(), "releases-"));
  dirs.push(dir);
  const store = new ReleaseStore(dir, keep);
  const handler = createHandler({
    fetch: async () => new Response("no stripe here", { status: 500 }),
    mailer: { send: async () => {} }, privateKey: null, env, releases: store,
  });
  return { dir, store, handler };
}

type Meta = Partial<Record<"version" | "build" | "sha" | "channel" | "edsig" | "minimumSystemVersion" | "notes", string>>;
function upload(handler: (r: Request) => Promise<Response>, name: string, body: string, meta: Meta = {}, token: string | null = TOKEN) {
  const params = new URLSearchParams({
    version: "0.1.0", build: "2", sha: "893caac2fc1a51e3e5d954033fa578d976a2810a", channel: "stable",
    edsig: SIG, minimumSystemVersion: "26.0", notes: "First release.", ...meta,
  });
  const headers: Record<string, string> = token ? { authorization: `Bearer ${token}` } : {};
  return handler(new Request(`https://x/api/releases/${encodeURIComponent(name)}?${params}`, { method: "PUT", body, headers }));
}
const get = (handler: (r: Request) => Promise<Response>, path: string) => handler(new Request(`https://codebeige.mathieutozer.com${path}`));

test("downloads are counted by release, day and who asked, and listed with the releases", async () => {
  const { handler, dir } = setup();
  await upload(handler, "CodeBeige-0.1.0-2.zip", "zip");
  const ask = (headers: Record<string, string> = {}) =>
    handler(new Request("https://codebeige.mathieutozer.com/downloads/CodeBeige-0.1.0-2.zip", { headers }));
  expect(await (await ask({ "user-agent": "Mozilla/5.0 Safari" })).text()).toBe("zip");
  await ask();
  await ask({ "user-agent": "Code Beige/0.1.0 Sparkle/2.8.0" });
  await ask({ "user-agent": "Mozilla/5.0 Safari", range: "bytes=0-" });
  // Not counted: a crawler, a later piece of a download, and a zip that isn't there.
  await ask({ "user-agent": "Googlebot/2.1" });
  await ask({ "user-agent": "Mozilla/5.0 Safari", range: "bytes=1048576-" });
  expect((await get(handler, "/downloads/CodeBeige-9.9.9-9.zip")).status).toBe(404);

  const listed = await handler(new Request("https://x/api/releases", { headers: { authorization: `Bearer ${TOKEN}` } }));
  const today = new Date().toISOString().slice(0, 10);
  expect((await listed.json()).downloads).toEqual({ "CodeBeige-0.1.0-2.zip": { [today]: { site: 3, update: 1 } } });
  // The count sits beside the zips without being taken for a release.
  expect(readdirSync(dir).sort()).toEqual(["CodeBeige-0.1.0-2.zip", "CodeBeige-0.1.0-2.zip.json", "downloads.json"]);
});

test("uploads need the upload token, and the service needs one set", async () => {
  expect((await upload(setup().handler, "CodeBeige-0.1.0-2.zip", "zip", {}, null)).status).toBe(401);
  expect((await upload(setup().handler, "CodeBeige-0.1.0-2.zip", "zip", {}, "wrong")).status).toBe(401);
  expect((await upload(setup({}).handler, "CodeBeige-0.1.0-2.zip", "zip")).status).toBe(503);
});

test("an upload's name and facts are checked before anything is kept", async () => {
  const { handler, dir } = setup();
  for (const [name, meta] of [
    ["../escape.zip", {}], ["CodeBeige.dmg", {}], ["CodeBeige-0.1.0-2.zip", { version: "0.1" }],
    ["CodeBeige-0.1.0-2.zip", { build: "two" }], ["CodeBeige-0.1.0-2.zip", { channel: "nightly" }],
    ["CodeBeige-0.1.0-2.zip", { edsig: "short" }], ["CodeBeige-0.1.0-2.zip", { sha: "nothex" }],
    ["CodeBeige-0.1.0-2.zip", { minimumSystemVersion: "soon" }],
  ] as [string, Meta][]) {
    expect((await upload(handler, name, "zip", meta)).status).toBe(400);
  }
  expect(readdirSync(dir)).toEqual([]);
});

test("an upload is kept with its checksum, and replaces one of the same name", async () => {
  const { handler, store } = setup();
  const res = await upload(handler, "CodeBeige-0.1.0-2.zip", "first");
  expect(res.status).toBe(200);
  expect(await res.json()).toMatchObject({ name: "CodeBeige-0.1.0-2.zip", size: 5, sha256: createHash("sha256").update("first").digest("hex") });
  await upload(handler, "CodeBeige-0.1.0-2.zip", "second", { notes: "Again." });
  expect(store.list().map((r) => [r.name, r.size, r.notes])).toEqual([["CodeBeige-0.1.0-2.zip", 6, "Again."]]);
});

test("the appcast has no items before the first release", async () => {
  const res = await get(setup().handler, "/appcast.xml");
  expect(res.status).toBe(200);
  expect(res.headers.get("content-type")).toContain("xml");
  const xml = await res.text();
  expect(xml).toContain("<rss");
  expect(xml).not.toContain("<item>");
});

test("the appcast offers the newest stable release, and a newer beta on the beta channel", async () => {
  const { handler } = setup();
  await upload(handler, "CodeBeige-0.1.0-2.zip", "old stable", { build: "2" });
  await upload(handler, "CodeBeige-0.1.0-5.zip", "stable", { build: "5", notes: "Fixes <b> & ]]> things\n- one\n- two" });
  await upload(handler, "CodeBeige-0.2.0-3.zip", "old beta", { version: "0.2.0", build: "3", channel: "beta" });
  await upload(handler, "CodeBeige-0.2.0-9.zip", "beta", { version: "0.2.0", build: "9", channel: "beta" });
  const xml = await (await get(handler, "/appcast.xml")).text();
  const items = xml.split("<item>").slice(1);
  expect(items).toHaveLength(2);
  const [beta, stable] = items;
  expect(beta).toContain("<sparkle:channel>beta</sparkle:channel>");
  expect(beta).toContain("<sparkle:version>9</sparkle:version>");
  expect(stable).not.toContain("sparkle:channel");
  expect(stable).toContain("<sparkle:version>5</sparkle:version>");
  expect(stable).toContain("<sparkle:shortVersionString>0.1.0</sparkle:shortVersionString>");
  expect(stable).toContain("<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>");
  expect(stable).toContain(`url="https://codebeige.mathieutozer.com/downloads/CodeBeige-0.1.0-5.zip"`);
  expect(stable).toContain(`length="6"`);
  expect(stable).toContain(`sparkle:edSignature="${SIG}"`);
  expect(stable).toContain("&lt;b&gt; &amp;");
  expect(stable).toContain("<li>one</li>");
  expect(xml.match(/\]\]>/g)).toHaveLength(2);  // only the two CDATA ends
});

test("a beta is labelled beta where Sparkle shows its version, and a stable release isn't", async () => {
  const { handler } = setup();
  await upload(handler, "CodeBeige-0.1.0-5.zip", "stable", { build: "5" });
  await upload(handler, "CodeBeige-0.2.0-9.zip", "beta", { version: "0.2.0", build: "9", channel: "beta" });
  const [beta, stable] = (await (await get(handler, "/appcast.xml")).text()).split("<item>").slice(1);
  expect(beta).toContain("<title>Code Beige 0.2.0 beta</title>");
  expect(beta).toContain("<sparkle:shortVersionString>0.2.0 beta</sparkle:shortVersionString>");
  expect(stable).toContain("<title>Code Beige 0.1.0</title>");
  expect(stable).toContain("<sparkle:shortVersionString>0.1.0</sparkle:shortVersionString>");
});

test("a beta older than the newest stable release isn't offered", async () => {
  const { handler } = setup();
  await upload(handler, "CodeBeige-0.2.0-3.zip", "beta", { version: "0.2.0", build: "3", channel: "beta" });
  await upload(handler, "CodeBeige-0.2.0-4.zip", "stable", { version: "0.2.0", build: "4" });
  const xml = await (await get(handler, "/appcast.xml")).text();
  expect(xml.split("<item>")).toHaveLength(2);
  expect(xml).not.toContain("sparkle:channel");
});

test("/download is the newest stable release, /download/beta the newest of either", async () => {
  const { handler } = setup();
  expect((await get(handler, "/download")).status).toBe(404);
  await upload(handler, "CodeBeige-0.1.0-5.zip", "stable", { build: "5" });
  await upload(handler, "CodeBeige-0.2.0-9.zip", "beta", { version: "0.2.0", build: "9", channel: "beta" });
  const stable = await get(handler, "/download");
  expect(stable.status).toBe(302);
  expect(stable.headers.get("location")).toBe("https://codebeige.mathieutozer.com/downloads/CodeBeige-0.1.0-5.zip");
  expect((await get(handler, "/download/beta")).headers.get("location")).toBe("https://codebeige.mathieutozer.com/downloads/CodeBeige-0.2.0-9.zip");
});

test("a release downloads as a file; anything else is not found", async () => {
  const { handler } = setup();
  await upload(handler, "CodeBeige-0.1.0-5.zip", "the zip", { build: "5" });
  const res = await get(handler, "/downloads/CodeBeige-0.1.0-5.zip");
  expect(res.status).toBe(200);
  expect(res.headers.get("content-type")).toBe("application/zip");
  expect(res.headers.get("content-disposition")).toBe(`attachment; filename="CodeBeige-0.1.0-5.zip"`);
  expect(await res.text()).toBe("the zip");
  expect((await get(handler, "/downloads/CodeBeige-0.1.0-5.zip.json")).status).toBe(404);
  expect((await get(handler, "/downloads/missing.zip")).status).toBe(404);
  expect((await get(handler, "/downloads/..%2Fsecrets.zip")).status).toBe(404);
});

test("the release list is for the upload token only, and a release can be removed", async () => {
  const { handler } = setup();
  await upload(handler, "CodeBeige-0.1.0-5.zip", "zip", { build: "5" });
  expect((await get(handler, "/api/releases")).status).toBe(401);
  const listed = await handler(new Request("https://x/api/releases", { headers: { authorization: `Bearer ${TOKEN}` } }));
  expect((await listed.json()).releases.map((r: { name: string }) => r.name)).toEqual(["CodeBeige-0.1.0-5.zip"]);
  const removed = await handler(new Request("https://x/api/releases/CodeBeige-0.1.0-5.zip", { method: "DELETE", headers: { authorization: `Bearer ${TOKEN}` } }));
  expect(removed.status).toBe(200);
  expect((await get(handler, "/download")).status).toBe(404);
});

test("old releases are pruned, but never the newest stable or beta", async () => {
  const { handler, store } = setup(undefined, 2);
  await upload(handler, "CodeBeige-0.1.0-5.zip", "stable", { build: "5" });
  for (const build of ["6", "7", "8"]) {
    await upload(handler, `CodeBeige-0.2.0-${build}.zip`, "beta", { version: "0.2.0", build, channel: "beta" });
  }
  // The two newest (both betas), and the newest stable one; beta 6 goes.
  expect(store.list().map((r) => r.name)).toEqual(["CodeBeige-0.2.0-8.zip", "CodeBeige-0.2.0-7.zip", "CodeBeige-0.1.0-5.zip"]);
});
