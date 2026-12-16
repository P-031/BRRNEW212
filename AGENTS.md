# BRR — สรุปโปรเจกต์และงานทั้งหมด (สำหรับ session ต่อไป)

> **Backend handoff**: สัญญาอยู่ที่ไฟล์นี้กับ
> `app/lib/core/config/api_endpoints.dart` — แก้ endpoint แล้ว sync
> ทั้งสองจุด. `POST /plots/:id/requests` มีแล้ว ไม่ใช่ 404.

> เอกสารนี้รวมทุกอย่างที่ทำ/ตกลงกันมา — อ่านก่อนเริ่มงานเสมอ
> **สำคัญ: ผู้ใช้ขอไว้ว่าแก้โค้ดเสร็จให้บอกเฉยๆ ไม่ต้อง build/install APK ให้ — เขาทำเอง**

## 1. ภาพรวมโปรเจกต์

แอปพลิเคชันจัดการไร่อ้อย BRR สำหรับพนักงาน/เจ้าหน้าที่ลงพื้นที่วัดแปลงอ้อย — ความแม่นยำพิกัดสำคัญที่สุด ต้องรองรับเครื่องสเปกต่ำ สัญญาณเน็ต/GPS ไม่ดี และข้อมูลหลักหมื่นแปลง

```
D:\BRR\brr\
├── app/      Flutter — MVVM + Provider (ChangeNotifier)
│             features/<feature>/{data,models,viewmodels,views,widgets}
└── backend/  Express/TypeScript + Prisma + PostgreSQL/PostGIS + Redis + Keycloak
```

`backend/src` แยกโฟลเดอร์แล้ว: `config` (env), `db` (prisma/redis), `auth`, `http`, `plot` (พื้นที่/ขอบแปลง/สิทธิ์แปลง), `routes`, `scripts` — จุดเริ่มยังเป็น `index.ts` กับ `app.ts`

- **Auth**: Keycloak — app ส่ง bearer access token กับทุก request (`ApiClient`), แยกสิทธิ์ farmer / officer (officer เลือก farmer แล้วบันทึกแปลงให้ได้)
- **Boundary**: PostGIS polygon — เก็บ geometry จริง ห้ามแทนด้วยค่าประมาณ; `backend/src/plot/boundary.ts` มี helper raw-query `ST_AsGeoJSON`
- **ผู้ใช้ตอบภาษาไทย** — UI label ไทยทั้งหมด, ตอบสั้นกระชับ, iterate UI ทีละนิดตาม feedback

## 2. คำสั่งที่ใช้บ่อย

```bash
cd D:\BRR\brr\app
dart analyze lib/features/<feature>          # verify ฝั่งแอป
flutter build apk --release                  # → app/build/app/outputs/flutter-apk/app-release.apk
flutter run -d emulator-5554

cd D:\BRR\brr\backend && npx tsc --noEmit    # verify ฝั่ง backend

# emulator/adb (adb ไม่อยู่ใน PATH ต้องเรียก path เต็ม)
"C:\Users\theao\AppData\Local\Android\sdk\emulator\emulator.exe" -avd Pixel_7_API35
"C:\Users\theao\AppData\Local\Android\sdk\platform-tools\adb.exe" -s emulator-5554 install -r <apk>
"C:\Users\theao\AppData\Local\Android\sdk\platform-tools\adb.exe" -s emulator-5554 shell am start -n com.brr.brr/.MainActivity
# AVD=Pixel_7_API35, device=emulator-5554, package=com.brr.brr
# เปิด AVD ซ้ำตอนรันอยู่ → error "multiple emulators with same AVD" (ให้ใช้ตัวที่เปิดอยู่)

# docker containers: brr-redis, brr-keycloak, backend-db-1 (psql อยู่ใน backend-db-1)
```

## 3. Backend API ที่ทำไว้

> route นอกแปลงก็แยกชั้นแล้ว: `account`, `sync`, `meta`, `session` (แต่ละตัวมี `*.service.ts` + `*.repository.ts`) — route ฝั่งแปลงอยู่ `backend/src/routes/field/` แยกโฟลเดอร์ตามหมวด (`plots`=อ่าน, `plotEdits`=สร้าง/แก้/ลบ/รูป, `plotRequests`, `activities`, `yields`, `tasks`, `plotForms`=จุดเสี่ยง/โครงการ/ยืนยัน/ตัด, `notifications`) แต่ละโฟลเดอร์มี route + `*.service.ts` + `*.repository.ts`; helper ร่วมอยู่ใน `field/shared/` (`common.ts`, `db.ts`, `reply.ts`, `plotHelpers.ts`, `options.repository.ts`) รวมใน `field/index.ts` — **`plotsRouter` ต้อง mount ก่อนเสมอ** (`/plots/years|map|changes` ต้องมาก่อน `/plots/:plotId`). service รับ `user` เป็นพารามิเตอร์ ห้ามเห็น `req`/`res`; repository เป็นที่เดียวที่เรียก `prisma` — route เหลืออ่าน request แล้ว `send()` คำตอบจาก service

| Endpoint | รายละเอียด |
|---|---|
| `GET /plots` | list แปลง — `limit/cursor` (30/เพจ), `years` (comma + `nullYear`), `zone`, `caneType`, `planted` (0/1), `groupKind` (harvest/maintain), `search` (ชื่อ/เลขแปลง/รูท/รหัส/ชื่อชาวไร่ ilike) — หลายค่า = comma = OR; response มี `total` (count ตาม filter) + `outline` GeoJSON ต่อแปลงสำหรับ thumbnail |
| `GET /plots/map` | lightweight สำหรับวาดบนแผนที่ + boundary เต็ม + `meta` (เขต/ประเภทอ้อย/กลุ่ม/หมู่บ้าน/เลขรูท) |
| `GET /plots/outline` | รูปสรุปในกรอบจอ `{count, parts:[{type, rings}]}` — รวมแปลงสีเดียวกันที่อยู่ใกล้กัน (type ว่าง = ม่วง ไม่เสียหาย) ต้องส่ง west/south/east/north แปลงในกรอบเกิน 4000 ไม่รวม แคช 10 นาที |
| `GET /plots/changes` | ซิงก์ทั้งปีลง SQLite (`season`, `since`/`afterId`, `limit`≤2000) — แอปส่ง `pack=1`: item = `{id, updatedAt, box:[w,s,e,n], json}` โดย `json` เป็นข้อความที่เก็บลงเครื่องได้ทันที ขอบแปลงเป็น encoded polyline 1e6 (ตรงกับ GeoJSON 6 ตำแหน่งทุกบิต) ตัด meta null/`area`; หน้าแรกแนบ `bounds` ทั้งปีให้แอปเริ่มเก็บรูปสรุปคู่กัน — ไม่ส่ง `pack` ได้รูปแบบเดิม |
| `GET /plots/:id` | รายละเอียดแปลงเดียว (info sheet ใช้) |
| `GET /plots/years` | รายการปีการผลิตสำหรับตัวเลือก |
| `GET /meta/options` | zones/caneTypes/caneGroups/จังหวัด-อำเภอ-ตำบล-หมู่บ้าน cascading + `plotStatuses`/`plotRequestTypes` (คำขอ1/2) + `parcelStatuses` (tab หน้าสถานะแปลง) + `riskLevels` (จุดเสี่ยง) |
| `PATCH /plots/:id` | แก้ meta แปลง (ใช้ตอนนี้: rootNo/sequenceNo — หน้าแก้ไขรูท) |
| `POST /plots` | บันทึกแปลง (officer เลือกชาวไร่ได้และขึ้นแผนที่ทันที; ชาวไร่ส่งเองได้แต่ `published=false` + คำขอ kind `measure` สถานะรออนุมัติ โชว์ในแท็บสถานะแปลง จนกว่าเจ้าหน้าที่จะอนุมัติ) |

สมมติฐาน filter ที่ตกลงกัน: **ปลูกแล้ว** = มี `caneType`; **กลุ่มตัด/บำรุง** = `caneGroup` มีคำ "ตัด"/"บำรุง"

## 4. ฟีเจอร์แผนที่ (`features/map`)

- `map_view.dart` — จอเดียวใช้ 2 โหมด: **วัดพื้นที่** (`parcelBrowser:false`, วาดจุดตาม walk/manual + form บันทึก + พื้นที่สูญเสียหลายชิ้น + cascading จังหวัด→อำเภอ→ตำบล→หมู่บ้าน + เลือกปีการผลิต) vs **แผนที่แปลง** (`parcelBrowser:true` แตะ polygon เด้ง info sheet)
- `autoPromptDownload:false` = ไม่เด้งหน้าเลือกปี/ดาวน์โหลดเอง (ใช้ตอนเข้าจากกิจกรรมแปลง)
- `focusParcel` (ใหม่ล่าสุด) — เปิดแผนที่มุ่งแปลงเดียว: initialCamera กลางแปลง + fit bounds + auto `_showParcelInfo` (`_focusInitialParcel`/`_focusCenter`)
- info sheet แปลง → `widgets/parcel_info_sheet.dart` (`showParcelInfoSheet`) — ดีไซน์ตาม ref แอปจริง: header Land No + อายุ badge + chip เกรด + ตารางสลับสี + เมนู grid 7 ปุ่ม + กิจกรรม (บันทึก/ประวัติ/นำส่ง/อัปเดตแปลงตัด/โครงการ/ยืนยันแปลง/จุดเสี่ยง) — **ปุ่มเมนู wire ครบแล้วทุกตัว** (`_menuAction`): นำทาง = `google.navigation:`/`maps/dir` ไปกลางแปลง, เบอร์โทร = `tel:` จาก `farmer.phone`/`meta.phone` (**field phone ยังไม่มีใน schema — แสดง snackbar "ไม่มีเบอร์" จนกว่า backend เพิ่ม**), บ้านชาวไร่ = dialog หมู่บ้าน/ตำบล/อำเภอ/จังหวัดจาก meta, ที่เหลือ push หน้าแก้ไข/คำขอจริง; วันปลูก fallback `createdAt` (meta.plantedAt ยังไม่มีใน schema); sheet ลากขึ้นเต็มจอได้ (max 1.0, snap) — extent>=0.99 ยิง `onCovered` → map unmount GoogleMap พักไว้เหมือน `_formOpen`
- `เพิ่มเติม` ใน sheet → push `views/parcel_detail_view.dart` (หน้าเต็ม section cards: ข้อมูลแปลง/การปลูก/ชาวไร่/นักส่งเสริม/สถานที่/รูท&ลำดับ/ข้อมูลกลุ่ม 2 ใบ บำรุง+ตัด) — ระหว่างเปิดก็พักแผนที่ผ่าน `onCovered`; ช่องรูปแรกรอ `photoUrl`/`imageUrl` จาก backend (ยังไม่มีใน schema → placeholder)
- `views/parcel_edit_views.dart` — 3 หน้าเมนู: `EditRouteSeqView` (แก้ รูท&ลำดับ → **PATCH /plots/:id จริง** ผ่าน `ParcelService.updateParcelMeta`) + `StatusRequestView`/`EditRequestView` (คำขอแปลง1/2 — dropdown จาก `/meta/options` `plotStatuses`/`plotRequestTypes`; **submit ยัง stub** รอ endpoint คำขอ) — เปิดได้ทั้งจาก ⋮ ในหน้ารายละเอียดและ tile ใน sheet
- **MVVM ตรง flow ข้อมูลแปลง (สำคัญ ห้าม revert)**: view ห้ามเห็น `ParcelService` — `viewmodels/parcel_detail_viewmodel.dart` (`ParcelDetailViewModel`) ครอบ service: `detail` (cache future `/plots/:id` แชร์ทั้ง flow) / `loadOptions()` / `updateRouteSeq()` (PATCH แล้ว refetch+notify ให้ sheet/detail เห็นค่าใหม่) — `MapViewModel.detailVmFor(user, p)` สร้างต่อแปลง (view หยิบ user ผ่าน `sessionUser(context)`); `map_view.dart` ผ่าน vm เข้า `showParcelInfoSheet` เท่านั้น; `PlotDownloadView` รับ `PlotDownloadViewModel` จาก `vm.createDownloadVm()`; `MapViewModel` **ไม่มี** getter `parcelService` แล้ว — ถ้าจะเพิ่มหน้าใหม่ใต้ flow นี้ให้สร้าง method บน VM ห้ามส่ง service ลง view
- `features/parcel_status/` — มี `ParcelStatusViewModel` แล้ว: tab สถานะจาก `/meta/options → parcelStatuses` (ไม่ hardcode); รายการแปลงต่อ tab ยังไม่มี endpoint (`parcels` ว่าง); `MainView` ส่ง `api` จาก `AuthViewModel` เข้า `ParcelStatusView(api:)`
- `UserProfile.zone` — custom claim `zone` ของ token; badge Zone ใน menu_view แสดงเฉพาะตอนมีจริง
- `widgets/parcel_outline.dart` (`ParcelOutline`) — painter polygon thumbnail แชร์ใช้ทั้งหน้ารายละเอียด + การ์ดกิจกรรมแปลง (ย้ายมาจาก `_RingPainter` เดิม)
- viewport fetch — โหลดแปลงตามกรอบที่เลื่อนดู + gzip + parse ใน isolate + local cache + ข้ามแปลงซ้ำ + cull polygon นอกจอ (optimize หลักหมื่นแปลง)
- walk measure — เพิ่มพิกัดกดมือได้ ปุ่ม "เพิ่มพิกัด" (accuracy gate เข้มงวด), panel ล่างลากได้โชว์พิกัด GPS จริง + copy + accuracy
- ปุ่มลอยขวา: เข็มทิศ (ขึ้นตอน bearing≠0)/ประเภทแผนที่/GPS/ดาวน์โหลด — widget ใน `features/map/widgets/map_widgets.dart` (`MapButton`, `CompassButton`, `MapTypeThumb`)
- `MapViewModel`: `initialParcels` (seed), `yearAllowlist` (กรองปี), `applyDownload`, `canDrawManually`

## 5. ฟีเจอร์ "กิจกรรมแปลง" (`features/plot_activities`) — งานล่าสุด

เมนู Home → หน้า list แปลง ไฟล์:
- `views/plot_activities_view.dart` — UI ทั้งหมด (ยาว ~1000 บรรทัด)
- `viewmodels/plot_activities_viewmodel.dart` — items/filters/search/selectedId/pagination
- `models/plot_list_item.dart` — parse `GET /plots` (**ตัด ` #เลข` ท้ายชื่อออกแล้ว**)
- `features/map/data/parcel_service.dart` → `fetchPlots()` ส่ง filter เป็น comma list

### Layout ล่าสุด (ตามหน้าค้นหาของแอปเดิม)

```
[AppBar ขาว "ค้นหา" + ปุ่มดาวน์โหลดขวา]
[ตัวกรอง 2 คอลัมน์: ปีการผลิต / เขต / ประเภทปลูก / สถานะปลูก / กลุ่มตัด / กลุ่มบำรุง]
[checkbox แสดงรูท N]
[ช่องค้นหา ไอคอนแว่นขวา]
[แถบเขียวเต็มกว้าง "แสดงผลบนแผนที่ จำนวน [N] รายการ" → เปิดแผนที่เต็ม]
[แผนที่ย่อ ~120px ดาวเทียม ใต้แถบเขียว — เลื่อน/ซูมได้ ไม่มีปุ่มลอย]
[การ์ดแปลง ×30 + "โหลดเพิ่ม"]
```

**การ์ด**: `ParcelOutline` 92×92 ซ้าย (พื้น `0xFF173F2A`) / ชื่อแปลงหนา / พื้นที่ทศนิยมไร่เขียว (`areaSqm/1600`) / รูทเมื่อติ๊กแสดงรูท / รหัสชาวไร่ / ชื่อชาวไร่ / ปุ่ม `เลือก` เขียวขวา — **ไม่มี animation**

**ปุ่มเลือก** → `vm.select` + push `MapView(parcelBrowser, autoPromptDownload:false, focusParcel)` — แปลง seed เป็น `initialParcels` ให้เห็น polygon ทันที

### ฟิลเตอร์ — multi-select ทุกตัว (Set ใน VM) กดช่องแล้วเด้ง popup

ปีการผลิต/เขต/ประเภทปลูก/สถานะปลูก apply ทันทีตอนปิด popup; กลุ่มตัด = `groupKinds` มี `harvest`, กลุ่มบำรุง = `maintain` (เลือกอันหนึ่งไม่ลบอีกอัน); ปีที่เลือกแล้วกรอบน้ำเงิน; ตัวเลือกดึง backend (`/plots/years` + `/meta/options`) **ไม่ hardcode**; `showRoots` แค่สลับข้อความบนการ์ด ไม่ยิงโหลดใหม่. รายการหน้านี้ไม่ส่ง `scope=all` — ชาวไร่เห็นแค่แปลงตัวเอง (backend บังคับใน `farmerIdsForScope` แม้ขอ all), เจ้าหน้าที่เห็นแปลงของชาวไร่ในความดูแล

## 6. Home

`home_view.dart` — เมนู launcher ในการ์ดเทา: tile เป็น **ภาพ PNG** (`assets/icons/emoji_u*.png` Twemoji, ขนาด tile 80px) วางใน `Row`/`Expanded`; ตอนนี้จัดเป็น **list ไหลแถวละ 2 ช่อง** ผ่าน `_menuRows([...])` — เพิ่มเมนู=เพิ่ม tile ใน list บรรทัดเดียว; ลำดับ officer: [อนุมัติคำขอแปลง, วัดพื้นที่, แผนที่แปลงทั้งหมด], farmer ไม่มีใบอนุมัติ; tile แยกเป็น method `_approvalTile`/`_measureTile`/`_mapTile`; ใต้การ์ดเทาเป็น `_MenuCard` ภาพใหญ่ (กิจกรรมแปลง)
- กระดิ่งแจ้งเตือน header: badge แสดงเลข unread + จุดแดงเมื่อมี failed edits (`FailedEditsViewModel.countListenable`)
- `brrAppBar` (`core/widgets/brr_app_bar.dart`) — AppBar กลางทั้งแอปมี **พื้นหลังรูป** (`assets/images/appbar_new_18780840.jpg` โดรนมุมสูง) + blur sigma 2.2 + overlay ดำ 0.28; header ที่สร้างเอง (เช่นหน้าสถานะแปลง) ใช้ helper `brrHeaderBackdrop` ชุดเดียวกัน

## 6.5 ฟีเจอร์ "อนุมัติคำขอแปลง" (`features/parcel_status`) — officer only

- `views/request_approval_view.dart` — หน้าตัดสินคำขอ "รออนุมัติ": การ์ดเทา `grey.shade200` + ขอบ `grey.shade400` 1.5; แสดง ชื่อแปลง#code/ปีการผลิต/ชาวไร่/พื้นที่(ไร่-งาน-ตร.วา ผ่าน `Parcel.formatThaiArea`)/โดย/วันที่ + **detailRows ทุกฟิลด์** (model `plot_request.dart` getter `detailRows` คืน (label,value) — label หลักเปลี่ยนตาม kind: status→'สถานะที่ขอ', edit→'สิ่งที่ขอแก้ไข'); ปุ่ม ไม่อนุมัติ=แดงเต็ม `red.shade700` ฟอนต์ขาว + อนุมัติ=เขียว (ไอคอน Material `Icons.cancel`/`check_circle` ทึบ size 28); confirm dialog "ตัดสินแล้วเปลี่ยนไม่ได้" → PATCH → การ์ดหาย + snackbar; busy disable ต่อใบ
- `ParcelStatusViewModel`: `pending` getter + `decideRequest(id,status)`; `ParcelService.updateRequestStatus` → `PATCH /plot-requests/:id`
- backend: GET `/plot-requests` แบ่งหน้าละไม่เกิน 500 ส่ง `nextCursor` (แอปไล่จนหมด) แนบ `farmerName`+`areaSqm`; PATCH officer-only ครั้งเดียว (409 ถ้าตัดสินแล้ว)
- ทางเข้า: tile หน้า Home (officer) + เมนู "อนุมัติคำขอแปลง" รายการแรกใน `menu_view.dart` — gate `user?.isOfficer` (role จาก `realm_access.roles` ใน access token เท่านั้น — **id_token ไม่มี realm_access**)
- toolbar เหนือ list ทั้งสองหน้า (สถานะแปลง+อนุมัติ): `[≡ ใหม่สุด/เก่าสุด]` TextButton Iconsax.sort + `Icons.autorenew` refresh — sort `_newestFirst` ใน view state
- **บัญชี test**: officer1=OFFICER, farmer1=FARMER (role ใน DB + Keycloak realm role 'officer'/'farmer'); เช็ก session จริงผ่าน Keycloak admin API `/admin/realms/brr/clients/{id}/user-sessions` (admin/admin)

## 7. ข้อมูล seed

สคริปต์ชุด 30k แปลงไม่อยู่ใน repo แล้ว ข้อมูลอยู่ใน DB. สคริปต์ที่เหลือคือ `backend/src/scripts/seed-sample-plots.ts` (ตัวอย่างไม่กี่แปลง). ชื่อแปลงมี ` #เลข` ต่อท้าย (แอปตัดออกตอนแสดงแล้ว)

## 8. สิ่งที่เคยแก้/รู้จักมาแล้ว (อย่าซ้ำผิดพลาดเดิม)

- Emulator เดิม Gboard ไม่เสถียร → เปลี่ยนเป็น **Pixel_7_API35 + OpenBoard** แล้ว
- ช่องตัวเลข: ต้องรองรับคีย์บอร์ดไทย/อังกฤษ (เคยกดเลขไทยไม่ได้)
- Google Maps API key อยู่ `app/android/local.properties` — **ห้ามเปิดเผย/reproduce**
- `401` ตอนโหลดแปลง = token หมดอายุ → logout/login ใหม่
- analyzer มี info `material.dart deprecated → material_ui` — ของ toolchain ใหม่ ไม่ใช่ bug ไม่ต้องแก้
- Emulator เปิด `flutter emulators --launch` อาจ exit 1 ถ้ามี AVD เดิมรันอยู่ — เช็ก `adb devices` ก่อน ใช้ตัวเดิมได้เลย
- Google Maps บน emulator มี log Play services เยอะ — เป็น environmental ไม่ใช่บั๊กแอป
- หมุดบนแผนที่ย่อทับกันหนาแน่นตอนซูมออก — เคยลองทำ clustering แล้ว **ผู้ใช้ reject** (ใช้ยากสำหรับคนทั่วไป) revert เป็นแสดงทุกหมุดเดี่ยวเหมือนเดิม — ห้ามเพิ่ม clustering กลับเว้นแต่สั่งใหม่
- **ตัวอักษรล่องหนในสตริงไทย** — ใส่ word joiner `\u2060` กลางคำ (เช่น 'วัน\u2060ที่') กัน Flutter ตัดบรรทัดกลางคำ + NBSP `\u00A0` ล็อกคำกับตัวเลข; เขียนด้วย escape ในโค้ด ห้ามวางตัวล่องหนดิบ (grep/sed match ไม่เจอ ต้องแก้ผ่าน python ตามเลขบรรทัด)
- **asset ใหม่ต้อง restart แอป** — hot reload ไม่โหลดไฟล์ใน assets/ ที่เพิ่งเพิ่มใน pubspec
- มีสอง working tree: `D:\BRR\brr` (ทำงานจริง — user build จากนี่) vs `D:\brr\brr-merge` (เก่า/stale — อย่าแก้ที่นั่น)
- Twemoji PNG: `cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/{codepoint}.png` (GitHub raw เข้าไม่ได้ ใช้ jsdelivr); SVG brand icon ผ่าน Iconify API + `flutter_svg`
- Keycloak: id_token **ไม่มี** realm_access — role ต้องอ่านจาก access token เท่านั้น; session restore offline ที่ profile มาจาก id_token อย่างเดียวจะ role หาย
- ไอคอน Flaticon `assets/icons/tape_*.png` ถูกลบแล้ว เพราะไม่มีหน้าจอเรียกใช้ ถ้าเอาชุดนี้กลับมาต้องใส่เครดิตตาม license
- **web: DOM event ทะลุ Flutter UI ลง platform view** — canvas pixels ไม่ใช่ element จริง → ลาก sheet/แตะ dialog/ปุ่มลอย แล้วแผนที่เลื่อนตาม/tap โดน polygon ข้างล่าง; แก้ชุดใหญ่: `appRouteObserver` (`core/services/app_route_observer.dart` + `navigatorObservers` ใน main.dart) + `RouteAware.didPushNext/didPopNext` → `setMapPointerEvents(false)` (`pointer-events:none` บนทุก `flt-platform-view` ใน `web_map_kick_web.dart`, stub no-op บน mobile) ตอนมี route ทับ + `PointerInterceptor`+timestamp guard (`_guardTap`/`_uiTapRecent`) บนปุ่มลอย + re-apply ใน `onMapCreated` ตอน `_routeCovered`; **platform view ต้อง hot restart `R` เท่านั้น ไม่ใช่ reload `r`** — ถ้าอาการกลับมาเช็กว่า restart จริงไหมก่อน
- **web: แผนที่กระพริบ/วาปขณะลาก** — ต้นตอคือ `_pumpWebFrames`/`kickMapsResize` ยิงตอนลาก (resize กลางลากทำ SDK re-center) + `animateCamera` auto มาช้าแย่งกล้อง; แก้ด้วย `onCameraMoveStarted`→`_stopPump`, `_animate()` stamp หน้าต่าง programmatic 1.2s → `_userMovedCamera` กัน auto-locate/fit แย่งกล้องหลังผู้ใช้ลาก (resize-kick ก็ข้ามถ้าเพิ่งขยับ <500ms)
- **web: polygon/tile ไม่ขึ้นจนขยับเมาส์** — 2 ชั้น: (1) `renderableParcels` cull ด้วย `_viewBox` ที่อัปเดตแค่ตอน camera idle → sync `_viewBox` เองทุกครั้งที่สั่งกล้อง (`_fitPoints`/`_fitNearUser`/`_locate` ผ่าน `_syncViewBox`/`loadViewport` ตรงๆ) (2) repaint stall → `_pumpWebFrames()` (250ms×8: setState + `kickMapsResize` ที่ยิง resize+pointermove จำลอง) ตอน mount และทุกครั้ง `vm.parcels` เปลี่ยน identity
- ซูมหน้าแผนที่ทั้งหมด (parcelBrowser): ปุ่มโฟกัส/เข้าด้วยกิจกรรมแปลง = **z17**, auto-locate ตอนเข้าหน้า = **z11** (อำเภอ), หลังดาวน์โหลด fit เฉพาะกลุ่มแปลงในรัศมี ~15 กม. (`_fitNearUser`, r=0.15°); โหมดวัดพื้นที่ใช้ z17/fit เดิม

## 9. ข้อตกลงกับผู้ใช้

- **พูกตรงๆ ไม่อ้อมค้อม (สั่งโดยตรง ห้ามลืม)** — มีปัญหาบอกมี ไม่มีบอกไม่มี ผิดพลาดตรงไหนบอกตรงจุด ห้ามอ้อม/ปริปาก/เกรงใจ ถ้าไม่แน่ใจให้บอกว่าไม่แน่ใจแทนที่จะเดา
- ตอบไทย สั้นกระชับ — สรุปเป็น bullet/ตารางได้
- เปลี่ยนแปลงทีละนิดตาม feedback รูปภาพ (เขา annotate รูปส่งมาบ่อย)
- **หลังแก้โค้ด: แจ้งเฉยๆ ไม่ build/install ให้** — เขาทำเอง (`flutter build apk --release` + adb install)
- **MVVM เคร่งครัดทุกงาน (สั่งโดยตรง ห้ามลืม)** — view ห้ามเห็น/เรียก service, store, ApiClient ตรงเด็ดขาด (เข้าถึงผ่าน VM method เท่านั้น); state ทุกชนิดอยู่ใน viewmodel/หรือ data layer — ห้ามประกาศ global notifier/state ในไฟล์ view; **VM ห้ามเห็น BuildContext/provider/flutter widgets เด็ดขาด — import ได้แค่ `flutter/foundation` (ChangeNotifier) รับ dep เป็น typed params เท่านั้น**; VM ใหม่สร้างผ่าน helper `createXxxViewModel(context)` ใน `app/lib/app_di.dart` (DI glue จุดเดียวของแอปที่อ่าน Provider root — เพิ่ม VM ใหม่ต้องเพิ่ม helper ในไฟล์นี้ด้วย; `forContext` ถูกลบทิ้งแล้ว ห้ามสร้างใหม่); session user หยิบผ่าน `sessionUser(context)` ในไฟล์เดียวกัน; model เป็น pure data (ห้าม import material/widgets); feature ใหม่ทำโครง `data/models/viewmodels/views` ให้ครบ. **เช็กตัวเองก่อนบอกเสร็จเสมอ**: grep `BuildContext` ใน `**/viewmodels/` ต้องว่าง + grep `_service|_store|api_client` ใน `**/views/` `**/widgets/` ต้องว่าง + `dart analyze lib` สะอาด
- ข้อมูลตัวเลือก/ฟิลเตอร์ต้องมาจาก backend เสมอ ห้าม hardcode
- **อ่านง่ายบนจอกลางแจ้ง (สั่งโดยตรง)** — ใช้ฟอนต์ใหญ่พอ (body ≥15-16) + สีเข้ม (black87/black) ไม่ใช้เทาจาง black45/black54 กับข้อความสำคัญ; ปุ่ม/ไอคอนต้องดูเป็น action ชัดเจน
- **สีการ์ดต้องต่างจากพื้นหลังชัดเจน (สั่งโดยตรง)** — scaffold ขาว การ์ดอย่าใช้ขาวล้วน ใช้เทาอ่อน (เช่น grey.shade200 ตามการ์ดเมนูหลัก) หรือโทนที่ตัดกับพื้นเสมอ
- preserve geometry fidelity, cursor pagination (ห้ามโหลดหลักหมื่นเข้า RAM), สิทธิ์ farmer/officer

## 10. ลูกเล่นเปิดหน้าที่พักไว้ (ยังไม่ใส่ในแอป)

ผู้ใช้สั่งพัก 14 ธ.ค. 2026 อยากใช้เมื่อไรให้สั่งด้วยชื่อด้านล่าง ใส่เฉพาะปุ่มใหญ่หน้าแรก: วัดพื้นที่, แผนที่แปลงทั้งหมด, กิจกรรมแปลง (และอนุมัติคำขอแปลงถ้าทำชุดเดียวกัน) สี ไอคอน โครงหน้าไม่เปลี่ยน การ์ดรายการกิจกรรมแปลงยังนิ่ง

หน้าแรกมีเอฟเฟกต์กดอยู่แล้ว: หด ~96% แล้วเด้งกลับ พร้อมสั่นสั้น ๆ (`_Pressable` ใน `home_view.dart`)

| ชื่อที่ให้ผู้ใช้สั่ง | การเคลื่อนไหว | เครื่องเก่า |
|---|---|---|
| ขยายจากปุ่ม | ปุ่มที่กดขยายจนเต็มจอ หน้าเดิมย่อค้างด้านหลัง กดกลับแล้วหุบคืนที่ปุ่ม | เบากว่า ใช้ตัวนี้ถ้ากังวลเครื่องเก่า |
| เปิดเป็นวง | หน้าใหม่เปิดเป็นวงกลมจากจุดที่กด เนื้อหาเด้งขึ้นตาม กดกลับแล้ววงหุบคืน | อาจกระตุกประมาณครึ่งวินาทีตอนเปิด ไม่ได้ค้างทั้งแอป |
| เลื่อนจากขวา | หน้าถัดไปเลื่อนเข้าจากขวา | แอปทำแบบนี้อยู่แล้ว ผู้ใช้บอกว่าไม่เจ๋ง |

ไม่เอาภาพสามมิติขยับเองแบบคลิปตัวอย่าง (เหรียญหมุน เครื่องบินกระดาษ) เพราะเครื่องเก่าต้องวาดต่อเนื่อง

ตัวอย่างดูอย่างเดียว ไม่อยู่ในแอป: `home-button-expand.html` (ขยายจากปุ่ม), `home-circle-open.html` (เปิดเป็นวง), `home-page-slide.html` (เลื่อนจากขวา)
