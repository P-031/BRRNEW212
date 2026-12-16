import { prisma } from "../../../db/prisma";

export function listForUser(userId: string) {
  const where = { userId };
  return Promise.all([
    prisma.notification.count({ where: { ...where, readAt: null } }),
    prisma.notification.findMany({
      where,
      orderBy: { createdAt: "desc" },
      take: 50,
    }),
  ]);
}

export function markRead(userId: string) {
  return prisma.notification.updateMany({
    where: { userId, readAt: null },
    data: { readAt: new Date() },
  });
}

export async function notifyUsers(userIds: string[], title: string, body: string, requestId: string) {
  const ids = [...new Set(userIds)];
  if (ids.length === 0) return;
  await prisma.notification.createMany({
    data: ids.map((userId) => ({ userId, title, body, requestId })),
  });
}
