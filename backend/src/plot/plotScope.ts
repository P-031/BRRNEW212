import { z } from "zod";

const scopeSchema = z.enum(["mine", "all"]).default("mine");

export type PlotScope = z.infer<typeof scopeSchema>;

/** ?scope=all = เจ้าหน้าที่ดูแปลงทั้งหมดแบบอ่านอย่างเดียว; ไม่ส่งมา = "mine". ชาวไร่ถูกบังคับเป็นของตัวเองใน farmerIdsForScope */
export function plotScope(value: string | undefined): PlotScope {
  return scopeSchema.parse(value);
}

type PublicFarmer = { id: string; username: string; displayName: string };

/** ตัดเบอร์โทร/อีเมลเจ้าของแปลงออก — ใช้กับแปลงที่ผู้ดูไม่มีสิทธิ์แก้ */
export function hideContact<T extends { farmer: PublicFarmer }>(plot: T): Omit<T, "farmer"> & { farmer: PublicFarmer } {
  const { id, username, displayName } = plot.farmer;
  return { ...plot, farmer: { id, username, displayName } };
}
