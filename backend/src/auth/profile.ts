import { z } from "zod";

/** ส่งมาแค่ช่องที่จะแก้ ส่ง "" มาเพื่อลบค่าเดิม  */
export const profileBody = z.object({
    phone: z
    .string()
    .trim()
    .max(20)
    .regex(/^[0-9+\- ]*$/, "เบอร์โทรใช้ได้เฉพาะตัวเลข + - และช่องว่าง")
    .optional(),
    email: z.union([z.literal(""), z.email("อีเมลไม่ถูกต้อง")]).optional(),
});

/**
 * undefined = ไม่ได้ส่งมาให้ Prisma ไม่แตะช่องนั้น
 * "" = ตั้งใจลบ เก็บเป็น null
 */
export function emptyToNull(value: string | undefined): string | undefined | null {
    if (value === undefined) return undefined;
    return value === "" ? null : value;
}

export const passwordBody = z
    .object({
        currentPassword: z.string().min(1, "กรอกรหัสผ่านเดิน").max(200),
        newPassword: z.string().min(8, "กรอกรหัสผ่านใหม่อย่างน้อย 8 ตัวอักษร").max(200),
    })
    .refine((v) => v.currentPassword !== v.newPassword, {
        message: "รหัสผ่านใหม่ต้องไม่ซ้ำรหัสเดิม",
        path: ["newPassword"],
    });