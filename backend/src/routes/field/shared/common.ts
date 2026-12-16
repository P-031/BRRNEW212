import { z } from "zod";
import { HttpError } from "../../../http/http";

export function field(source: unknown, key: string): unknown {
  if (!source || typeof source !== "object") return undefined;
  return (source as Record<string, unknown>)[key];
}

export function pathId(value: unknown): string {
  const picked = Array.isArray(value) ? value[0] : value;
  return z.string().trim().min(1).max(64).parse(picked);
}

export function queryText(value: unknown): string | undefined {
  const picked = Array.isArray(value) ? value[0] : value;
  if (typeof picked !== "string" || picked.trim() === "") return undefined;
  return picked.trim();
}

export function parseDate(value: string): Date {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) throw new HttpError(400, "วันที่ต้องเป็น YYYY-MM-DD");
  const date = new Date(`${value}T00:00:00.000Z`);
  if (Number.isNaN(date.getTime()) || date.toISOString().slice(0, 10) !== value) {
    throw new HttpError(400, "วันที่ไม่ถูกต้อง");
  }
  return date;
}

export function coordinate(value: unknown, min: number, max: number) {
  return z.coerce.number().finite().gte(min).lte(max).parse(queryText(value));
}

export function csv(value: unknown): string[] {
  const text = queryText(value);
  if (!text) return [];
  return text.split(",").map((item) => item.trim()).filter((item) => item !== "");
}
