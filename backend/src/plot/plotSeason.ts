/**
 * แอปส่งปีการผลิตมาได้ 2 ชื่อ คือ season หรือ productionYear
 * ถ้ามี season ให้ใช้ season ก่อน ถ้าไม่มีค่อยใช้ productionYear
 */
export function pickSeason(
    season: string | undefined,
    productionYear: string | undefined,
): string |undefined {
    if (season !== undefined) return season;
    if (productionYear !== undefined) return productionYear;
    return undefined;
}