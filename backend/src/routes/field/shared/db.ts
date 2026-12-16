import type { Prisma } from "@prisma/client";
import { prisma } from "../../../db/prisma";

export type Tx = Prisma.TransactionClient;

export function transaction<T>(
  fn: (tx: Tx) => Promise<T>,
  options?: { maxWait?: number; timeout?: number },
): Promise<T> {
  return prisma.$transaction(fn, options);
}
