import { env } from "../config/env";
import { HttpError } from "../http/http";

/** Browser pages cannot POST to Keycloak's port. The API calls it instead. */
export async function keycloakToken(body: URLSearchParams): Promise<{ status: number; json: unknown }> {
  let response: Response;
  try {
    response = await fetch(`${env.keycloakIssuer}/protocol/openid-connect/token`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body,
    });
  } catch {
    throw new HttpError(503, "ติดต่อระบบเข้าสู่ระบบไม่ได้");
  }
  const json = await response.json().catch(() => ({ error: "invalid_response" }));
  return { status: response.status, json };
}
