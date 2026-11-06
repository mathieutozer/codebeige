import { expect, test } from "bun:test";
import { ResendLimiter } from "../src/limits";
import { smtpOptionsFromEnv } from "../src/mailer";

test("the resend limiter allows an address once per interval, and forgets old entries", () => {
  const limiter = new ResendLimiter(10 * 60_000);
  const t = Date.UTC(2026, 10, 4, 12, 0);
  expect(limiter.allow("a@example.com", t)).toBe(true);
  expect(limiter.allow("a@example.com", t + 60_000)).toBe(false);
  expect(limiter.allow("b@example.com", t + 60_000)).toBe(true);
  expect(limiter.size).toBe(2);
  expect(limiter.allow("c@example.com", t + 11 * 60_000)).toBe(true);
  expect(limiter.size).toBe(1);
  limiter.forget("c@example.com");
  expect(limiter.allow("c@example.com", t + 11 * 60_000)).toBe(true);
});

test("mail login never falls back to plaintext", () => {
  expect(smtpOptionsFromEnv({ SMTP_HOST: "smtp.example.com" }).requireTLS).toBe(true);
});
