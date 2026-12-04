// The website: the static files in site/ (the page at /, its pictures, style and font, and the
// privacy and terms pages). Pages work with or without ".html". Nothing outside the folder, and
// no hidden files, is ever served. A page's <!--version--> is where the current version goes.

import { existsSync, readFileSync, realpathSync, statSync } from "node:fs";
import { extname, join, sep } from "node:path";

const TYPES: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".webp": "image/webp",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".ttf": "font/ttf",
  ".txt": "text/plain; charset=utf-8",
};

/** The file for a request path, if it's one of the site's own. */
function resolve(dir: string, pathname: string): string | null {
  let path: string;
  try {
    path = decodeURIComponent(pathname);
  } catch {
    return null;
  }
  if (path === "/") path = "/index.html";
  const parts = path.split("/").filter(Boolean);
  if (!parts.length || parts.some((p) => p.startsWith(".") || p.includes("\\"))) return null;
  const root = realpathSync(dir);
  for (const candidate of [join(root, ...parts), extname(path) ? null : join(root, ...parts) + ".html"]) {
    if (!candidate || !existsSync(candidate)) continue;
    const real = realpathSync(candidate);
    if (!real.startsWith(root + sep) || !statSync(real).isFile() || !TYPES[extname(real)]) continue;
    return real;
  }
  return null;
}

const VERSION_MARK = "<!--version-->";

/** Answers a GET or HEAD for one of the site's files, or null. `version` is what a page's
 *  <!--version--> becomes (nothing without it). */
export function siteRoute(req: Request, dir: string, version?: () => string): Response | null {
  if (req.method !== "GET" && req.method !== "HEAD") return null;
  const file = resolve(dir, new URL(req.url).pathname);
  if (!file) return null;
  const type = TYPES[extname(file)];
  const page = type.startsWith("text/html");
  // Pages and the style are checked each time, so a deploy shows at once; pictures and fonts are cached.
  const headers = { "Content-Type": type, "Cache-Control": page || type.startsWith("text/css") ? "no-cache" : "public, max-age=3600" };
  if (req.method === "HEAD") return new Response(null, { headers });
  if (!page) return new Response(Bun.file(file), { headers });
  return new Response(readFileSync(file, "utf8").replaceAll(VERSION_MARK, version?.() ?? ""), { headers });
}
