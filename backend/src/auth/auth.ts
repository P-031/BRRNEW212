import type { NextFunction, Request, Response } from "express";
import { createRemoteJWKSet, jwtVerify, type JWTPayload } from "jose";
import { roleFromRealmRoles } from "./access";
import { env } from "../config/env";
import { HttpError } from "../http/http";
import { prisma } from "../db/prisma";
import type { AuthUser } from "./types";

const jwks = createRemoteJWKSet(
  new URL(`/realms/${env.keycloakRealm}/protocol/openid-connect/certs`, `${env.keycloakBaseUrl}/`),
);

function textClaim(payload: JWTPayload, key: string): string | undefined {
  const value = payload[key];
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed === "" ? undefined : trimmed;
}

function realmRoles(payload: JWTPayload): string[] {
  const access = payload.realm_access;
  if (!access || typeof access !== "object" || !("roles" in access) || !Array.isArray(access.roles)) {
    return [];
  }
  return access.roles.filter((role): role is string => typeof role === "string");
}

export function currentUser(req: Request): AuthUser {
  if (!req.user) throw new HttpError(401, "ต้องเข้าสู่ระบบ");
  return req.user;
}

export function requireAuth(req: Request, _res: Response, next: NextFunction) {
  authenticate(req).then(() => next(), next);
}

export async function authenticate(req: Request): Promise<void> {
  const header = req.header("authorization");
  if(!header?.startsWith("Bearer ")) throw new HttpError(401, "ต้องเข้าสู่ระบบ");
  const token = header.slice("Bearer ".length).trim();
  if (!token) throw new HttpError(401, "ต้องเข้าสู่ระบบ");

  let payload: JWTPayload;
  try {
    const verified = await jwtVerify(token, jwks, { issuer: env.keycloakIssuers });
    payload = verified.payload;
  } catch {
    throw new HttpError(401, "โทเคนไม่ถูกต้องหรือหมดอายุ");
  }

  if(payload.azp !== env.keycloakClientId) throw new HttpError(401, "โทเคนไม่ใช่ของแอปนี้");
  if (typeof payload.sub !== "string" || payload.sub === "") throw new HttpError(401, "โทเคนไม่มีผู้ใช้");

  const role = roleFromRealmRoles(realmRoles(payload));
  const username = textClaim(payload, "preferred_username")?? payload.sub;
  const displayName = textClaim(payload, "name")?? username;

  const existingByKeycloak = await prisma.user.findUnique({ where: { keycloakId: payload.sub } });
  const user = existingByKeycloak
  ? existingByKeycloak.username === username &&
  existingByKeycloak.role === role &&
  existingByKeycloak.displayName === displayName
  ? existingByKeycloak
  : await prisma.user.update({
    where: { id: existingByKeycloak.id },
    data: { username, role, displayName },
  })
  : await prisma.user
      .create({ data: { keycloakId: payload.sub, username, role, displayName } })
      .catch(async (error: unknown) => {
        if(process.env.ALLOW_USERNAME_REBIND !=="1") throw error;
        if(!error || typeof error !== "object" || !("code" in error) || error.code !== "P2002") throw error;
        const byUsername =await prisma.user.findUnique({ where: { username } });
        if(!byUsername) throw error;
        return prisma.user.update({
          where: { id: byUsername.id },
          data: { keycloakId: payload.sub, role, displayName },
        });
      });

      req.user = {
        id: user.id,
        keycloakId: user.keycloakId,
        username: user.username,
        role: user.role,
        displayName: user.displayName,
        phone: user.phone,
        email: user.email,
        photoUrl: user.photoUrl,
      };
}
