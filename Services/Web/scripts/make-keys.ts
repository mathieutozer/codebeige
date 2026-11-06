// Makes the production signing key: bun scripts/make-keys.ts <private-key-path>
//
// Writes the Ed25519 private key (PKCS8 PEM) to the path, readable only by you, and prints
// only the public key, for AppBrand.supporterPublicKey in the app. The private key never goes
// in the repo; it goes to Fly as a secret:
//   fly secrets set SUPPORTER_SIGNING_KEY="$(cat <private-key-path>)"
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { generateKeyPairSync } from "node:crypto";
import { rawPublicKey } from "../src/key";

const target = process.argv[2];
if (!target) {
  console.error("Usage: bun scripts/make-keys.ts <private-key-path>");
  process.exit(2);
}
const path = resolve(target.replace(/^~(?=$|\/)/, process.env.HOME ?? "~"));
if (existsSync(path)) {
  console.error(`${path} already exists; not replacing it. Keys already handed out are signed with it.`);
  process.exit(1);
}
const { privateKey, publicKey } = generateKeyPairSync("ed25519");
mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
writeFileSync(path, privateKey.export({ type: "pkcs8", format: "pem" }), { mode: 0o600, flag: "wx" });
console.log(`Private key written to ${path} (mode 600). Keep it safe: a new key would invalidate every key sold.`);
console.log(`\nPublic key, for AppBrand.supporterPublicKey:\n${rawPublicKey(publicKey)}`);
console.log(`\nNext: fly secrets set SUPPORTER_SIGNING_KEY="$(cat ${path})"`);
