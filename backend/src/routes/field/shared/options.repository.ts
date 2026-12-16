import { prisma } from "../../../db/prisma";

export function findOption(group: string, label: string) {
  return prisma.fromOption.findUnique({
    where: { group_label: { group, label } },
  });
}
