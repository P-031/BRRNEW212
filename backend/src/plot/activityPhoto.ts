import { HttpError } from "../http/http";

export const maxActivityPhotos = 3;

/** ถ้ากิจกรรมมีรูปครบแล้ว ก่อนจะเขียนไฟล์ลงดิสก์  */
export function assertPhotoSlot(currentCount: number): void {
    if (currentCount >= maxActivityPhotos) {
        throw new HttpError(400, `กิจกรรมหนึ่งมีรูปได้ไม่เกิน ${maxActivityPhotos} รูป`);
    }
}

export function activityPhotoJson(row: {id: string; url: string; createdAt: Date }) {
    return { id: row.id, url: row.url, createdAt: row.createdAt.toISOString()};
}