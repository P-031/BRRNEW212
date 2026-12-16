import { env } from "../config/env";
import { HttpError } from "../http/http";

const tokenUrl = `${env.keycloakIssuer}/protocol/openid-connect/token`;

async function send(url: string, init: RequestInit): Promise<Response> {
  try {
    return await fetch(url, init);
  } catch {
    throw new HttpError(503, "ติดต่อระบบเข้าสู่ระบบไม่ได้");
  }
}

function form(values: Record<string, string>): RequestInit {
  return {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(values),
  };
}

/** ลองล็อกอินด้วยรหัสเดิม ถ้าผ่านแปลว่ารหัสถูก */
export async function checkPassword(username: string, password: string): Promise<boolean> {
  const res = await send(
    tokenUrl,
    form({ grant_type: "password", client_id: env.keycloakClientId, username, password, scope: "openid" }),
  );
  if (res.ok) return true;
  if (res.status === 400 || res.status === 401) return false;
  throw new HttpError(502, "ระบบเข้าสู่ระบบตอบกลับผิดปกติ");
}

/** ขอ token ของ brr-backend ที่มีสิทธิ์ manage-users */
async function adminToken(): Promise<string> {
  if (!env.keycloakAdminClientId || !env.keycloakAdminClientSecret) {
    throw new HttpError(503, "ยังไม่ได้ตั้งค่าระบบเปลี่ยนรหัสผ่าน");
  }
  const res = await send(
    tokenUrl,
    form({
      grant_type: "client_credentials",
      client_id: env.keycloakAdminClientId,
      client_secret: env.keycloakAdminClientSecret,
    }),
  );
  const json = (await res.json().catch(() => ({}))) as { access_token?: unknown };
  if (!res.ok || typeof json.access_token !== "string") {
    throw new HttpError(502, "ขอสิทธิ์จัดการผู้ใช้จาก Keycloak ไม่ได้");
  }
  return json.access_token;
}

export async function setPassword(keycloakId: string, password: string): Promise<void> {
  const token = await adminToken();
  const url = `${env.keycloakBaseUrl}/admin/realms/${env.keycloakRealm}/users/${encodeURIComponent(keycloakId)}/reset-password`;
  const res = await send(url, {
    method: "PUT",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({ type: "password", value: password, temporary: false }),
  });
  if (res.status === 204) return;
  if (res.status === 400) throw new HttpError(400, "รหัสผ่านใหม่ไม่ผ่านเงื่อนไขของระบบ");
  throw new HttpError(502, "เปลี่ยนรหัสผ่านใน Keycloak ไม่สำเร็จ");
}
