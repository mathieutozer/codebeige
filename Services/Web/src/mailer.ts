// Outbound email.
// Configured entirely from the environment, so the provider is a deployment detail: Resend
// today (`SMTP_HOST=smtp.resend.com`, `SMTP_USER=resend`, the API key as `SMTP_PASS`), any
// other SMTP host tomorrow.

import { createTransport } from "nodemailer";
import { APP_NAME } from "./brand";

/** One outbound message, plain text. */
export interface Mail {
  to: string;
  subject: string;
  text: string;
}

/** Sends a `Mail`. The live one goes over SMTP; tests swap in one that captures. */
export interface Mailer {
  send(mail: Mail): Promise<void>;
}

/** The one method used from a nodemailer transport, so tests can stand in. */
export interface TransportLike {
  sendMail(opts: { from: string; to: string; subject: string; text: string }): Promise<unknown>;
}

/** Who the mail is from when `MAIL_FROM` is unset (local dev). */
export const DEFAULT_MAIL_FROM = `${APP_NAME} <noreply@localhost>`;

/** The nodemailer options the environment implies: port 587 with STARTTLS, since Fly blocks
 *  outbound port 25. */
export function smtpOptionsFromEnv(env: Record<string, string | undefined> = process.env) {
  return {
    host: env.SMTP_HOST,
    // `||`, not `??`: docker-compose passes an unset variable as "".
    port: Number(env.SMTP_PORT || 587),
    secure: false,
    requireTLS: true,
    auth: { user: env.SMTP_USER ?? "", pass: env.SMTP_PASS ?? "" },
  };
}

/**
 * The service's mailer. With `SMTP_HOST` unset locally, nothing is sent and the message is
 * logged instead, so the flow can be followed with no account. On Fly (`FLY_APP_NAME` set)
 * without `SMTP_HOST`, every send throws instead, so a key never lands in production logs.
 */
export function createMailer(transport?: TransportLike, env: Record<string, string | undefined> = process.env): Mailer {
  const host = env.SMTP_HOST;
  const from = env.MAIL_FROM || DEFAULT_MAIL_FROM;
  if (!host && !transport && env.FLY_APP_NAME) {
    return {
      async send() {
        throw new Error("SMTP_HOST is not set on Fly; refusing to log mail in production");
      },
    };
  }
  if (!host && !transport) {
    return {
      async send(mail) {
        console.info(`[mailer] SMTP not configured, not sending. to=${mail.to} subject=${mail.subject}\n${mail.text}`);
      },
    };
  }
  const tx: TransportLike = transport ?? createTransport(smtpOptionsFromEnv(env));
  return {
    async send(mail) {
      await tx.sendMail({ from, to: mail.to, subject: mail.subject, text: mail.text });
    },
  };
}
