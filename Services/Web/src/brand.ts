// The names people see, in one place, so the app can be renamed without hunting for them.
// They match AppBrand in the app (Package/BeigeKit/Sources/BeigeKit/AppBrand.swift).

/** The app's name in pages, emails and the Stripe product. */
export const APP_NAME = "Code Beige";
/** The app's URL scheme: `<scheme>://supporter?key=…` enters a key. */
export const URL_SCHEME = "codebeige";

/** This service's public address (`PUBLIC_URL` overrides it, e.g. for local testing). */
export function publicUrl(env: Record<string, string | undefined> = process.env): string {
  return (env.PUBLIC_URL || "https://codebeige.mathieutozer.com").replace(/\/+$/, "");
}
