import { afterEach, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ReleaseStore } from "../src/releases";
import { createHandler } from "../src/server";

const dirs: string[] = [];
afterEach(() => { for (const d of dirs.splice(0)) rmSync(d, { recursive: true, force: true }); });

function setup() {
  const site = mkdtempSync(join(tmpdir(), "site-"));
  dirs.push(site);
  mkdirSync(join(site, "img"));
  writeFileSync(join(site, "index.html"), "<h1>Code Beige</h1>");
  writeFileSync(join(site, "privacy.html"), "<h1>Privacy</h1>");
  writeFileSync(join(site, "style.css"), "body{}");
  writeFileSync(join(site, "img", "designer.png"), "png bytes");
  writeFileSync(join(site, ".env"), "SECRET=1");
  const handler = createHandler({
    fetch: async () => new Response("no stripe here", { status: 500 }),
    mailer: { send: async () => {} }, privateKey: null, env: {}, site,
  });
  return (path: string, method = "GET") => handler(new Request(`https://codebeige.mathieutozer.com${path}`, { method }));
}

test("the page is at /", async () => {
  const res = await setup()("/");
  expect(res.status).toBe(200);
  expect(res.headers.get("content-type")).toBe("text/html; charset=utf-8");
  expect(await res.text()).toBe("<h1>Code Beige</h1>");
});

test("the page says which version Download gives, and links a newer beta", async () => {
  const site = mkdtempSync(join(tmpdir(), "site-"));
  const releases = mkdtempSync(join(tmpdir(), "releases-"));
  dirs.push(site, releases);
  writeFileSync(join(site, "index.html"), "<p><!--version-->Free</p>");
  const handler = createHandler({
    fetch: async () => new Response("no stripe here", { status: 500 }),
    mailer: { send: async () => {} }, privateKey: null, env: { UPLOAD_TOKEN: "t" }, site, releases: new ReleaseStore(releases),
  });
  const page = async () => (await handler(new Request("https://codebeige.mathieutozer.com/"))).text();
  const publish = (name: string, version: string, build: number, channel: string) => handler(new Request(
    `https://x/api/releases/${name}?${new URLSearchParams({ version, build: String(build), sha: "893caac", channel, edsig: "A".repeat(86) + "==", minimumSystemVersion: "26.0" })}`,
    { method: "PUT", body: "zip", headers: { authorization: "Bearer t" } }));

  expect(await page()).toBe("<p>Free</p>");
  expect((await publish("CodeBeige-0.1.1-17.zip", "0.1.1", 17, "beta")).status).toBe(200);
  expect(await page()).toBe('<p>Version <a href="/download/beta">0.1.1 beta</a> · Free</p>');
  await publish("CodeBeige-0.1.0-9.zip", "0.1.0", 9, "stable");
  expect(await page()).toBe('<p>Version 0.1.0 (<a href="/download/beta">0.1.1 beta</a>) · Free</p>');
  await publish("CodeBeige-0.1.1-17.zip", "0.1.1", 17, "stable");
  expect(await page()).toBe("<p>Version 0.1.1 · Free</p>");
});

test("pages work without .html, and assets get their types", async () => {
  const get = setup();
  expect(await (await get("/privacy")).text()).toBe("<h1>Privacy</h1>");
  expect(await (await get("/privacy.html")).text()).toBe("<h1>Privacy</h1>");
  expect((await get("/style.css")).headers.get("content-type")).toBe("text/css; charset=utf-8");
  const image = await get("/img/designer.png");
  expect(image.headers.get("content-type")).toBe("image/png");
  expect(image.headers.get("cache-control")).toContain("max-age");
});

test("nothing outside the site, and no hidden files", async () => {
  const get = setup();
  for (const path of ["/.env", "/..%2Fpackage.json", "/img/..%2F..%2Fetc%2Fpasswd", "/missing.html", "/img/"]) {
    expect((await get(path)).status).toBe(404);
  }
});

test("only GET and HEAD read the site", async () => {
  const get = setup();
  expect((await get("/", "HEAD")).status).toBe(200);
  expect((await get("/", "POST")).status).toBe(404);
});

test("the service's own routes still win", async () => {
  const get = setup();
  expect((await get("/cancelled")).status).toBe(200);
  expect(await (await get("/cancelled")).text()).toContain("Nothing was charged");
});

test("the real home page offers Support… and Download", async () => {
  const page = await Bun.file(join(import.meta.dir, "../site/index.html")).text();
  expect(page).toContain('<a class="button" href="/support">Support…</a>');
  expect(page).toContain('<a class="button default" href="/download">Download</a>');
});
