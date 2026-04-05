import nodemailer from "nodemailer";
import type { Transporter } from "nodemailer";

interface SmtpConfig {
  enabled: boolean;
  host: string;
  port: number;
  secure: boolean;
  user: string;
  pass: string;
  from: string;
}

let cachedTransport: Transporter | null = null;
let cachedConfigHash = "";

function configHash(config: SmtpConfig): string {
  return `${config.host}:${config.port}:${config.user}:${config.pass}:${config.secure}`;
}

function getTransport(config: SmtpConfig): Transporter | null {
  if (!config.enabled || !config.host || !config.user) return null;

  const hash = configHash(config);
  if (cachedTransport && cachedConfigHash === hash) return cachedTransport;

  cachedTransport = nodemailer.createTransport({
    host: config.host,
    port: config.port,
    secure: config.secure,
    auth: { user: config.user, pass: config.pass },
  });
  cachedConfigHash = hash;
  return cachedTransport;
}

export async function sendInviteEmail(
  config: SmtpConfig,
  to: string,
  inviteToken: string,
  appUrl: string,
  productName: string
): Promise<void> {
  const transport = getTransport(config);
  if (!transport) {
    console.log(`[email] SMTP not configured. Invite token for ${to}: ${inviteToken}`);
    return;
  }

  const link = `${appUrl}/auth/accept-invite?token=${inviteToken}`;
  await transport.sendMail({
    from: config.from,
    to,
    subject: `${productName} — вас пригласили`,
    html: `
      <div style="font-family: -apple-system, sans-serif; max-width: 480px; margin: 0 auto; padding: 32px 0;">
        <h2 style="margin: 0 0 16px;">${productName}</h2>
        <p>Вас пригласили присоединиться к команде.</p>
        <p><a href="${link}" style="display: inline-block; padding: 12px 24px; background: #1a2b4b; color: #fff; text-decoration: none; border-radius: 8px;">Принять приглашение</a></p>
        <p style="color: #666; font-size: 13px; margin-top: 24px;">Ссылка действительна 7 дней.</p>
      </div>
    `,
  });
}

export async function sendPasswordResetEmail(
  config: SmtpConfig,
  to: string,
  resetToken: string,
  appUrl: string,
  productName: string
): Promise<void> {
  const transport = getTransport(config);
  if (!transport) {
    console.log(`[email] SMTP not configured. Reset token for ${to}: ${resetToken}`);
    return;
  }

  const link = `${appUrl}/auth?reset=${resetToken}`;
  await transport.sendMail({
    from: config.from,
    to,
    subject: `${productName} — сброс пароля`,
    html: `
      <div style="font-family: -apple-system, sans-serif; max-width: 480px; margin: 0 auto; padding: 32px 0;">
        <h2 style="margin: 0 0 16px;">${productName}</h2>
        <p>Вы запросили сброс пароля.</p>
        <p><a href="${link}" style="display: inline-block; padding: 12px 24px; background: #1a2b4b; color: #fff; text-decoration: none; border-radius: 8px;">Сбросить пароль</a></p>
        <p style="color: #666; font-size: 13px; margin-top: 24px;">Ссылка действительна 30 минут. Если вы не запрашивали сброс — проигнорируйте это письмо.</p>
      </div>
    `,
  });
}

export async function testSmtpConnection(config: SmtpConfig): Promise<{ success: boolean; error?: string }> {
  const transport = getTransport(config);
  if (!transport) return { success: false, error: "SMTP not configured" };

  try {
    await transport.verify();
    return { success: true };
  } catch (err) {
    return { success: false, error: err instanceof Error ? err.message : "Connection failed" };
  }
}
