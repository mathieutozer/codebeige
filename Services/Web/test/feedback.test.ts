import { expect, test } from "bun:test";
import { FEEDBACK_DATABASE } from "../src/feedback";
import { createHandler } from "../src/server";

const OWNER = "owner-token-for-tests";
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(32)]).toString("base64");

type Call = { url: string; init: RequestInit };

function setup(env: Record<string, string | undefined> = { NOTION_API_KEY: "notion-key-for-tests", UPLOAD_TOKEN: OWNER },
  notion: (url: string, init: RequestInit) => Response | undefined = () => undefined) {
  const calls: Call[] = [];
  let uploads = 0;
  const fetch = async (input: string | URL | Request, init: RequestInit = {}) => {
    const url = String(input);
    calls.push({ url, init });
    const answer = notion(url, init);
    if (answer) return answer;
    if (url === "https://api.notion.com/v1/file_uploads") {
      uploads += 1;
      return Response.json({ id: `upload-${uploads}`, upload_url: `https://api.notion.com/v1/file_uploads/upload-${uploads}/send` });
    }
    if (url.endsWith("/send")) return Response.json({ status: "uploaded" });
    if (url === "https://api.notion.com/v1/pages") return Response.json({ url: "https://www.notion.so/Crash-on-Run-1" });
    return new Response("unexpected", { status: 500 });
  };
  const handler = createHandler({ fetch, mailer: { send: async () => {} }, privateKey: null, env });
  return { handler, calls };
}

const report = (overrides: Record<string, unknown> = {}) => ({
  type: "Bug", title: "Crash on Run", description: "It crashed when I pressed Run.", app: "Code Beige",
  appVersion: "0.1.1 (17)", gitSHA: "0f6caa76a", osVersion: "macOS 26.1", device: "Mac16,10", wantsNotification: false,
  ...overrides,
});

function post(handler: (r: Request) => Promise<Response>, body: unknown, options: { token?: string; ip?: string } = {}) {
  const headers: Record<string, string> = { "content-type": "application/json", "fly-client-ip": options.ip ?? "1.2.3.4" };
  if (options.token) headers.authorization = `Bearer ${options.token}`;
  return handler(new Request("https://codebeige.mathieutozer.com/api/feedback", {
    method: "POST", headers, body: typeof body === "string" ? body : JSON.stringify(body),
  }));
}

const page = (calls: Call[]) => JSON.parse(String(calls.find((c) => c.url === "https://api.notion.com/v1/pages")!.init.body));

test("a report is filed in the shared Feedback database as Code Beige, with the key kept here", async () => {
  const { handler, calls } = setup();
  const response = await post(handler, report());
  expect(response.status).toBe(201);
  expect(await response.json()).toEqual({ url: "https://www.notion.so/Crash-on-Run-1" });
  const body = page(calls);
  expect(body.parent).toEqual({ database_id: FEEDBACK_DATABASE });
  expect(body.properties.Title.title[0].text.content).toBe("Crash on Run");
  expect(body.properties.Type.select.name).toBe("Bug");
  expect(body.properties.Status.select.name).toBe("New");
  expect(body.properties.App.select.name).toBe("Code Beige");
  expect(body.properties.Platform.multi_select).toEqual([{ name: "macOS" }]);
  expect(body.properties["App Version"].rich_text[0].text.content).toBe("0.1.1 (17)");
  expect(body.properties["Git SHA"].rich_text[0].text.content).toBe("0f6caa76a");
  expect(body.properties.Device.rich_text[0].text.content).toBe("Mac16,10");
  expect(body.properties["OS Version"].rich_text[0].text.content).toBe("macOS 26.1");
  expect(body.properties.Priority.select.name).toBe("Medium");
  expect(body.properties.Email).toBeUndefined();
  expect(body.children[0].paragraph.rich_text[0].text.content).toBe("It crashed when I pressed Run.");
  const headers = new Headers(calls[0].init.headers);
  expect(headers.get("authorization")).toBe("Bearer notion-key-for-tests");
  expect(headers.get("notion-version")).toBe("2022-06-28");
});

test("only the owner files with a Status other than New", async () => {
  const anyone = setup();
  expect((await post(anyone.handler, report({ status: "Investigating" }))).status).toBe(201);
  expect(page(anyone.calls).properties.Status.select.name).toBe("New");

  const owner = setup();
  expect((await post(owner.handler, report({ status: "Investigating" }), { token: OWNER })).status).toBe(201);
  expect(page(owner.calls).properties.Status.select.name).toBe("Investigating");

  const pretender = setup();
  expect((await post(pretender.handler, report({ status: "Investigating" }), { token: "guess" })).status).toBe(401);
  expect(pretender.calls).toHaveLength(0);
  expect((await post(owner.handler, report({ status: "Done" }), { token: OWNER })).status).toBe(400);
});

test("screenshots go into Notion and show in the page", async () => {
  const { handler, calls } = setup();
  const screenshots = [{ filename: "Window.png", contentType: "image/png", data: PNG }];
  expect((await post(handler, report({ screenshots }))).status).toBe(201);
  const create = calls.find((c) => c.url === "https://api.notion.com/v1/file_uploads")!;
  expect(JSON.parse(String(create.init.body))).toEqual({ mode: "single_part", filename: "Window.png", content_type: "image/png" });
  const send = calls.find((c) => c.url.endsWith("/upload-1/send"))!;
  const file = (send.init.body as FormData).get("file") as File;
  expect(file.type).toBe("image/png");
  expect(Buffer.from(await file.arrayBuffer()).toString("base64")).toBe(PNG);
  expect(page(calls).children.at(-1)).toEqual({ object: "block", type: "image", image: { type: "file_upload", file_upload: { id: "upload-1" } } });
});

test("someone who wants to hear back leaves an email", async () => {
  const { handler, calls } = setup();
  expect((await post(handler, report({ wantsNotification: true, email: "pat@example.com" }))).status).toBe(201);
  expect(page(calls).properties.Email).toEqual({ email: "pat@example.com" });
  expect(page(calls).properties["Notify on Fix"]).toEqual({ checkbox: true });
  expect((await post(handler, report({ wantsNotification: true, email: "not an address" }))).status).toBe(400);
});

test("long descriptions are split into Notion's 2,000-character paragraphs", async () => {
  const { handler, calls } = setup();
  expect((await post(handler, report({ description: "a".repeat(4500) }))).status).toBe(201);
  expect(page(calls).children.map((b: any) => b.paragraph.rich_text[0].text.content.length)).toEqual([1999, 1999, 502]);
});

test("reports that don't make sense are refused, and nothing is sent to Notion", async () => {
  const { handler, calls } = setup();
  for (const body of [
    "not json", report({ title: "  " }), report({ title: "x".repeat(201) }), report({ type: "Rant" }),
    report({ description: "x".repeat(20001) }), report({ screenshots: [{ filename: "a.png", contentType: "image/png", data: "bm90IGFuIGltYWdl" }] }),
    report({ screenshots: Array(5).fill({ filename: "a.png", contentType: "image/png", data: PNG }) }),
  ]) {
    expect((await post(handler, body)).status).toBe(400);
  }
  expect(calls).toHaveLength(0);
  const get = await handler(new Request("https://codebeige.mathieutozer.com/api/feedback"));
  expect(get.status).toBe(405);
});

test("five reports per ten minutes from one address; the owner isn't limited", async () => {
  const { handler } = setup();
  for (let i = 0; i < 5; i++) expect((await post(handler, report(), { ip: "9.9.9.9" })).status).toBe(201);
  expect((await post(handler, report(), { ip: "9.9.9.9" })).status).toBe(429);
  expect((await post(handler, report(), { ip: "8.8.8.8" })).status).toBe(201);
  expect((await post(handler, report(), { ip: "9.9.9.9", token: OWNER })).status).toBe(201);
});

test("without a Notion key, or when Notion fails, the app is told to try again later", async () => {
  expect((await post(setup({ UPLOAD_TOKEN: OWNER }).handler, report())).status).toBe(503);
  const down = setup(undefined, (url) => url.endsWith("/v1/pages") ? new Response("{\"message\":\"busy\"}", { status: 502 }) : undefined);
  expect((await post(down.handler, report())).status).toBe(502);
});
