import { afterEach, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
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
