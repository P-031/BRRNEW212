import { z } from "zod";
import type { AppRole } from "../auth/access";
import { checkPassword, setPassword } from "../auth/keycloakAdmin";
import { emptyToNull, passwordBody, profileBody } from "../auth/profile";
import { HttpError } from "../http/http";
import { savePhoto } from "../http/upload";
import { publicProfile } from "../plot/serialize";
import type { AuthUser } from "../auth/types";
import {
  createLink,
  deleteLink,
  findFarmerById,
  findFarmerByUsername,
  findLink,
  listFarmerLinks,
  listOfficers,
  setPhoto,
  updateProfile,
} from "./account.repository";
import { created, noContent, ok } from "./field/shared/reply";

const linkBody = z
  .object({
    farmerId: z.string().trim().min(1).max(64).optional(),
    username: z.string().trim().min(1).max(120).optional(),
  })
  .refine((value) => value.farmerId !== undefined || value.username !== undefined, {
    message: "ต้องระบุ farmerId หรือ username",
  });

function accountJson(user: {
  id: string;
  username: string;
  role: AppRole;
  displayName: string;
  keycloakId: string;
  phone: string | null;
  email: string | null;
  photoUrl: string | null;
}) {
  return {
    ...publicProfile(user),
    keycloakId: user.keycloakId,
    phone: user.phone,
    email: user.email,
    photoUrl: user.photoUrl,
  };
}

function requireOfficer(user: AuthUser) {
  if (user.role !== "OFFICER") throw new HttpError(403, "เฉพาะนักส่งเสริม");
}

export function currentAccount(user: AuthUser) {
  return ok(accountJson(user));
}

export async function updateAccount(user: AuthUser, body: unknown) {
  const input = profileBody.parse(body);
  const updated = await updateProfile(user.id, {
    phone: emptyToNull(input.phone),
    email: emptyToNull(input.email),
  });
  return ok(accountJson(updated));
}

export async function saveAccountPhoto(user: AuthUser, file: Express.Multer.File | undefined) {
  const photoUrl = await savePhoto("profiles", file);
  await setPhoto(user.id, photoUrl);
  return ok({ photoUrl });
}

export async function changePassword(user: AuthUser, body: unknown) {
  const parsed = passwordBody.safeParse(body);
  if (!parsed.success) throw new HttpError(400, parsed.error.issues[0]?.message ?? "ข้อมูลไม่ถูกต้อง");
  const { currentPassword, newPassword } = parsed.data;
  if (!(await checkPassword(user.username, currentPassword))) {
    throw new HttpError(400, "รหัสผ่านเดิมไม่ถูกต้อง");
  }
  await setPassword(user.keycloakId, newPassword);
  return noContent();
}

export async function officerList() {
  const officers = await listOfficers();
  return ok({ items: officers.map(publicProfile) });
}

export async function farmerList(user: AuthUser) {
  requireOfficer(user);
  const links = await listFarmerLinks(user.id);
  return ok({
    items: links.map((link) => ({
      ...publicProfile(link.farmer),
      since: link.createdAt.toISOString(),
    })),
  });
}

export async function linkFarmer(user: AuthUser, body: unknown) {
  requireOfficer(user);
  const input = linkBody.parse(body);
  const farmer = input.farmerId
    ? await findFarmerById(input.farmerId)
    : await findFarmerByUsername(input.username!);
  if (!farmer || farmer.role !== "FARMER") throw new HttpError(404, "ไม่พบชาวไร่");

  const existing = await findLink(user.id, farmer.id);
  const link = existing ?? (await createLink(user.id, farmer.id));
  const payload = { ...publicProfile(farmer), since: link.createdAt.toISOString() };
  return existing ? ok(payload) : created(payload);
}

export async function unlinkFarmer(user: AuthUser, farmerId: unknown) {
  requireOfficer(user);
  const id = z.string().min(1).parse(farmerId);
  const removed = await deleteLink(user.id, id);
  if (removed.count === 0) throw new HttpError(404, "ไม่พบชาวไร่ในความดูแล");
  return noContent();
}
