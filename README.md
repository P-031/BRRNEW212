# BRR

แอปจัดการไร่อ้อยสำหรับเจ้าหน้าที่ลงพื้นที่และชาวไร่ ใช้วัดพื้นที่แปลง ดูแผนที่แปลง บันทึกกิจกรรม และอนุมัติคำขอแปลง

## โครงสร้าง

```
app/        แอปมือถือ Flutter (MVVM + Provider)
backend/    API Express + TypeScript, Prisma, PostgreSQL/PostGIS, Redis
keycloak/   realm สำหรับ import เข้า Keycloak ตอนพัฒนา
docker-compose.yml   Keycloak สำหรับเครื่องพัฒนา
```

### app

```
lib/
  main.dart, app_di.dart   จุดเริ่มแอป และจุดสร้าง ViewModel ทุกตัว
  core/                    config, network (ApiClient), theme, widget กลาง
  features/<feature>/
    data/        เรียก API / ฐานข้อมูลในเครื่อง
    models/      ข้อมูลล้วน ไม่ import Flutter widget
    viewmodels/  ChangeNotifier ไม่รู้จัก BuildContext
    views/       หน้าจอ
    widgets/     ชิ้นส่วน UI ของ feature
```

View เรียกข้อมูลผ่าน ViewModel เท่านั้น ไม่เรียก service หรือ `ApiClient` ตรง

### backend

```
src/
  index.ts, app.ts   เริ่ม server และประกอบ middleware/route
  config/            อ่าน env
  auth/              ตรวจ token Keycloak และสิทธิ์ farmer/officer
  db/                prisma, redis
  http/              helper ฝั่ง HTTP (upload ฯลฯ)
  plot/              geometry ขอบแปลง, สิทธิ์เข้าถึงแปลง
  routes/            route แต่ละหมวด แยก route / *.service.ts / *.repository.ts
  scripts/           สคริปต์ดูแลระบบ
prisma/              schema และ migration
```

route อ่าน request แล้วส่งคำตอบ, service ทำ logic, repository เป็นที่เดียวที่เรียก Prisma

## เริ่มใช้งาน

1. Keycloak: ที่โฟลเดอร์ราก `docker compose up -d` (พอร์ต 8080, import realm จาก `keycloak/`)
2. Backend: ทำตาม [`backend/RUNNING.md`](backend/RUNNING.md) (คัดลอก `.env.example` เป็น `.env` ก่อน)
3. App: คัดลอก `app/.env.example` เป็น `app/.env` ใส่ IP เครื่องที่รัน backend/Keycloak และ Google Maps API key แล้ว

```bash
cd app
flutter pub get
flutter run
```

## ตรวจโค้ด

```bash
cd app && dart analyze lib test && flutter test
cd backend && npx tsc --noEmit && npm test
```
