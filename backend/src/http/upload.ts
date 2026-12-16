import { randomUUID } from "node:crypto";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import type { NextFunction, Request, Response } from "express";
import multer from "multer";
import { HttpError } from "./http";

/** โฟลเดอร์  backend/uploads  */
export const uploadDir = path.resolve("uploads");

const extensions: Record<string, string> = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/webp": ".webp",
};

/** นามสกุลไฟล์จากชนิดรูป ถ้าไม่ใช่รูปที่รับคืน null  */
export function imageExtension(mimetype: string): string | null {
    return extensions[mimetype] ?? null;
}

const photoUpload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: 5 * 1024 * 1024, files: 1},
    fileFilter: (_req, file, done) => {
        if (imageExtension(file.mimetype)) return done(null, true);
        done(new HttpError(400, "รองรับเฉพาะ JPG PNG หรือ WEBP"));
    },
});

/** อ่านรูปเดียวจากช่อง photo แล้วแแปลง error ของ multer เป็นข้อความภาษาไทย  */
export async function savePhoto(folder: string, file: Express.Multer.File | undefined): Promise<string> {
    if (!file) throw new HttpError(400, "ต้องแนบรูปในช่อง photo");
    const extension = imageExtension(file.mimetype);
    if (!extension) throw new HttpError(400, "รองรับเฉพาะ JPG PNG หรือ WEBP");
    const name = `${randomUUID()}${extension}`;
    await mkdir(path.join(uploadDir, folder), { recursive: true});
    await writeFile(path.join(uploadDir, folder, name), file.buffer);
    return `/uploads/${folder}/${name}`;
}

export function singlePhoto(req: Request, res: Response, next: NextFunction): void {
    photoUpload.single("photo")(req, res, (error: unknown) => {
        if (error instanceof multer.MulterError && error.code === "LIMIT_FILE_SIZE") {
            return next(new HttpError(413, "รูปใหญ่เกิน 5 MB"));
        }
        if (error instanceof multer.MulterError) {
            return next(new HttpError(400, "ต้องแนบรูปเดียวในช่อง photo"));
        } 
        next(error);
    });
}