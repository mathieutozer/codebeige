// Writes test-vectors.json: tokens both the service's tests and the app's tests check against.
// The key pair in it is for tests only and never signs a real key. It's made once and reused,
// so the tokens stay the same from run to run.
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { createPrivateKey, createPublicKey, generateKeyPairSync, sign, type KeyObject } from "node:crypto";
import { encodeKey, rawPublicKey, type SupporterPayload } from "../src/key";

const path = new URL("../test-vectors.json", import.meta.url);
const existing = existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : null;
const privatePem: string = existing?.testPrivateKeyPem
  ?? generateKeyPairSync("ed25519").privateKey.export({ type: "pkcs8", format: "pem" }).toString();
const privateKey = createPrivateKey(privatePem);
const publicKey = createPublicKey(privateKey);

const payload = (name: string, issued: string, purchase: string): SupporterPayload =>
  ({ version: 1, product: "supporter", name, issued, purchase });
const ada = payload("Ada Lovelace", "2026-11-04", "cs_test_ada");
const zoe = payload("Zoë 🎮 <b>", "2026-11-05", "cs_test_zoe");
const adaToken = encodeKey(ada, privateKey);

const b64url = (bytes: Buffer | Uint8Array) => Buffer.from(bytes).toString("base64url");
/** Signs any JSON as-is: for payloads encodeKey won't make (another version or product). */
const signAnything = (json: object, key: KeyObject) => {
  const bytes = Buffer.from(JSON.stringify(json), "utf8");
  return `${b64url(bytes)}.${b64url(sign(null, bytes, key))}`;
};
const [, adaSignature] = adaToken.split(".");
const flipped = adaSignature.slice(0, 10) + (adaSignature[10] === "A" ? "B" : "A") + adaSignature.slice(11);

const vectors = {
  note: "TEST KEY ONLY. Never use in production.",
  testPrivateKeyPem: privatePem,
  publicKey: rawPublicKey(publicKey),
  valid: [ada, zoe].map((p) => ({ token: encodeKey(p, privateKey), payload: p })),
  invalid: [
    { token: `${b64url(Buffer.from(JSON.stringify({ ...ada, name: "Mallory" }), "utf8"))}.${adaSignature}`, reason: "signature" },
    { token: `${adaToken.split(".")[0]}.${flipped}`, reason: "signature" },
    { token: "not-a-key", reason: "malformed" },
    { token: "abc.d!f", reason: "malformed" },
    { token: signAnything({ ...ada, version: 2 }, privateKey), reason: "version" },
    { token: signAnything({ ...ada, product: "pro" }, privateKey), reason: "product" },
  ],
};
writeFileSync(path, JSON.stringify(vectors, null, 2) + "\n");
console.log(`Wrote ${vectors.valid.length} valid and ${vectors.invalid.length} invalid vectors.`);
