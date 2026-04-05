export type SessionScope = "web" | "extension";

export interface AuthUser {
  id: string;
  email: string;
  displayName: string;
  organizationId: string;
  isAnonymous: boolean;
  createdAt: string;
}

export interface AuthSessionTokens {
  accessToken: string;
  refreshToken: string;
  expiresAt: string;
  refreshExpiresAt: string;
}

export interface AuthSession extends AuthSessionTokens {
  scope: SessionScope;
  user: AuthUser;
}

export interface RegisterRequest {
  email: string;
  password: string;
  displayName?: string;
  scope?: SessionScope;
}

export interface LoginRequest {
  email: string;
  password: string;
  scope?: SessionScope;
}

export interface ForgotPasswordRequest {
  email: string;
}

export interface ForgotPasswordResponse {
  success: true;
  message: string;
  resetToken?: string;
}

export interface ResetPasswordRequest {
  token: string;
  newPassword: string;
}

export interface ResetPasswordResponse {
  success: true;
  message: string;
}

export interface AuthSuccessResponse {
  session: AuthSession;
}

export interface SessionResponse {
  authenticated: boolean;
  session: AuthSession | null;
}

export interface ApiErrorResponse {
  error: string;
  code: string;
}

export interface SmtpSettings {
  enabled: boolean;
  host: string;
  port: number;
  secure: boolean;
  user: string;
  pass: string;
  from: string;
}

export interface SmtpSettingsResponse {
  settings: SmtpSettings;
}

export interface UpdateSmtpSettingsRequest {
  enabled: boolean;
  host: string;
  port: number;
  secure: boolean;
  user: string;
  pass?: string;
  from: string;
}

export interface SmtpTestResponse {
  success: boolean;
  error?: string;
}

export interface EmployeeListItem {
  id: string;
  email: string;
  displayName: string;
  role: "admin" | "user";
  status: "active" | "invited";
  createdAt: string;
}

export interface EmployeesResponse {
  employees: EmployeeListItem[];
}

export interface InviteEmployeeRequest {
  email: string;
  displayName?: string;
}

export interface AcceptInviteRequest {
  token: string;
  password: string;
  displayName?: string;
}
