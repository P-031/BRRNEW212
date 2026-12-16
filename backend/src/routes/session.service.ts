import { z } from "zod";
import { env } from "../config/env";
import { keycloakToken } from "./session.repository";

const passwordBody = z.object({
  username: z.string().trim().min(1).max(200),
  password: z.string().min(1).max(200),
});

const refreshBody = z.object({
  refreshToken: z.string().min(1).max(8000),
});

export async function login(body: unknown) {
  const { username, password } = passwordBody.parse(body);
  const result = await keycloakToken(
    new URLSearchParams({
      grant_type: "password",
      client_id: env.keycloakClientId,
      username,
      password,
      scope: "openid profile email",
    }),
  );
  return { status: result.status, body: result.json };
}

export async function refresh(body: unknown) {
  const { refreshToken } = refreshBody.parse(body);
  const result = await keycloakToken(
    new URLSearchParams({
      grant_type: "refresh_token",
      client_id: env.keycloakClientId,
      refresh_token: refreshToken,
    }),
  );
  return { status: result.status, body: result.json };
}
