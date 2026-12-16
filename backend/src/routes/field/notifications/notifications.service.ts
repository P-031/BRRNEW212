import type { AuthUser } from "../../../auth/types";
import { listForUser, markRead } from "./notifications.repository";
import { ok } from "../shared/reply";

export async function listNotifications(user: AuthUser) {
  const [unread, rows] = await listForUser(user.id);
  return ok({
    unread,
    items: rows.map((row) => ({
      id: row.id,
      title: row.title,
      body: row.body,
      requestId: row.requestId,
      createdAt: row.createdAt.toISOString(),
      read: row.readAt !== null,
    })),
  });
}

export async function markNotificationsRead(user: AuthUser) {
  await markRead(user.id);
  return ok({ unread: 0 });
}
