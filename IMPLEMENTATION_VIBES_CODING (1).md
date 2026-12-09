# IMPLEMENTATION VIBES CODING — Aplikasi Dispatch & Tracking

> **Status:** Source of Truth Implementasi
>
> **Target:** Flutter + Firebase
>
> **Execution style:** AI-agent / vibes coding end-to-end
>
> **Primary agent:** Agent Antigravity
>
> **Primary model:** Claude Opus 4.6 Thinking
>
> **Goal:** Mengimplementasikan aplikasi Dispatch & Tracking sampai runnable, terintegrasi, tested, dan siap untuk human verification.

---

## 0. ATURAN EKSEKUSI UTAMA

Dokumen ini adalah **single source of truth implementasi** untuk aplikasi.

Agent WAJIB:

1. Membaca dan memahami seluruh repository sebelum mengubah kode.
2. Mengikuti struktur, convention, dependency, dan pola yang sudah ada bila repository sudah memiliki fondasi.
3. Tidak melakukan rewrite besar tanpa alasan teknis yang jelas.
4. Tidak mengubah business flow yang didefinisikan dokumen ini.
5. Tidak membuat entity, status, role, atau alur alternatif yang tidak diperlukan.
6. Tidak berhenti setelah membuat UI. Semua flow harus terhubung sampai Firebase/backend.
7. Tidak menganggap fitur selesai hanya karena aplikasi berhasil build.
8. Setelah implementasi, jalankan test dan static analysis yang tersedia.
9. Perbaiki error akibat implementasi sendiri sampai clean.
10. Gunakan placeholder hanya jika memang dependency eksternal belum tersedia; tandai dengan jelas.
11. Jangan meminta user mengambil keputusan yang sebenarnya dapat diputuskan dari dokumen ini. Gunakan keputusan paling sederhana, aman, konsisten, dan dokumentasikan bila ada ambiguity.
12. Jangan menghapus data produksi, credential, atau konfigurasi sensitif.
13. Jangan commit secret, service account key, API key privat, atau file credential ke repository.
14. Pertahankan kompatibilitas dengan environment yang sudah ada.
15. Setelah setiap fase besar, validasi build/test sebelum lanjut.

### Prinsip implementasi

- **Simple first.** Jangan over-engineer.
- **Reusable.** UI, model, repository, service, dan state management harus reusable.
- **Single responsibility.** Pisahkan UI, state, domain logic, dan data access.
- **Fail safely.** Error harus ditangani dan ditampilkan secara manusiawi.
- **Observable.** Log error teknis secukupnya, jangan bocorkan data sensitif.
- **Mobile-first.** Utamakan penggunaan pada Android, tetapi jangan merusak platform Flutter lain yang sudah didukung project.
- **Offline-aware.** Jangan mengasumsikan koneksi selalu stabil.

---

# 1. KONSEP PRODUK

Aplikasi ini adalah sistem **Dispatch & Tracking** berbasis Flutter dengan Firebase sebagai backend.

Sistem memiliki dua aktor:

- **Admin** — membuat dan mengelola tugas, driver, kendaraan, pergantian driver, monitoring tracking, dan seluruh riwayat.
- **Driver** — menerima/menolak tugas, menyarankan pengganti, memperbarui status tugas, mengirim lokasi background, dan melihat riwayat pribadinya.

### Alur utama

1. Admin login.
2. Admin membuat task dan memilih driver.
3. Task disimpan sebagai `PENDING`.
4. Driver menerima notifikasi.
5. Driver membuka task.
6. Driver dapat:
   - menerima task; atau
   - menolak task dengan alasan dan saran driver pengganti.
7. Bila ditolak, penolakan dicatat di `TaskHistory` dan Admin menerima notifikasi.
8. Admin dapat menyetujui driver yang disarankan atau menentukan driver lain.
9. `assignedDriverId` diubah ke driver baru dan task kembali/ tetap `PENDING` sampai driver baru menerima.
10. Setelah driver menerima, status menjadi `ACCEPTED`.
11. Driver menjalankan task dan memperbarui status:
    - `ON_THE_WAY`
    - `PICKED_UP`
    - `COMPLETED`
12. Selama task aktif, driver mengirim lokasi secara background.
13. Admin melihat posisi driver secara realtime.
14. Semua perubahan penting dicatat ke `TaskHistory`.
15. Admin dapat melihat seluruh history; Driver hanya dapat melihat history/task miliknya sendiri sesuai authorization.

---

# 2. SOURCE OF TRUTH ARSITEKTUR

## 2.1 Actors

```text
Admin
Driver
```

## 2.2 Domain objects

```text
User
Admin
Driver
Task
TaskHistory
DriverLocation
```

## 2.3 Service

```text
LocationService
```

`LocationService` adalah service/logic, **bukan** data entity.

## 2.4 Firebase services

```text
Firebase Authentication
Cloud Firestore
Firebase Realtime Database
Cloud Functions
Firebase Cloud Messaging (FCM)
```

---

# 3. STATUS TASK — WAJIB KONSISTEN

Gunakan hanya status utama berikut:

```text
PENDING
ACCEPTED
ON_THE_WAY
PICKED_UP
COMPLETED
```

### Arti status

| Status | Arti |
|---|---|
| PENDING | Task menunggu driver yang ditugaskan menerima |
| ACCEPTED | Driver menerima task |
| ON_THE_WAY | Driver sedang menuju lokasi / menjalankan perjalanan |
| PICKED_UP | Barang/objek task sudah diambil |
| COMPLETED | Task selesai |

### Catatan penting

**Jangan menggunakan `PENDING_D1`, `PENDING_D2`, atau variasi status berdasarkan driver.**

Identitas driver yang sedang ditugaskan ditentukan oleh:

```text
assignedDriverId
```

Penolakan bukan status akhir task. Penolakan dicatat sebagai history/event.

---

# 4. TASK HISTORY — WAJIB DIGUNAKAN

Gunakan `TaskHistory` untuk audit trail.

Contoh action:

```text
TASK_CREATED
ASSIGNED
TASK_REJECTED
REPLACEMENT_SUGGESTED
TASK_REASSIGNED
TASK_ACCEPTED
STATUS_UPDATED
TASK_COMPLETED
```

Agent boleh menyederhanakan action menjadi subset yang paling relevan, tetapi jangan membuat duplikasi status dengan action.

### Prinsip

```text
Task.status = kondisi task saat ini
TaskHistory = kejadian/perubahan yang terjadi sepanjang lifecycle task
```

Contoh:

```text
Task.status = PENDING

TaskHistory:
- TASK_CREATED
- ASSIGNED
- TASK_REJECTED
- TASK_REASSIGNED
```

---

# 5. DATA MODEL LOGICAL

## 5.1 Users

```text
users/{userId}

id
name
email
phone
role
createdAt
updatedAt
```

`role` hanya:

```text
ADMIN
DRIVER
```

> Jika project sudah menggunakan pola Firebase Auth + profile collection, pertahankan pola tersebut.

---

## 5.2 Drivers

Secara logical, Driver adalah profile turunan dari User.

```text
drivers/{driverId}

id
vehicleType
licensePlate   # legacy/deprecated, nullable, tidak wajib
isOnline
currentLat
currentLng
createdAt
updatedAt
```

Plat kendaraan untuk tugas baru dicatat pada `tasks.licensePlate`, bukan
diwajibkan pada profil Driver. Data `licensePlate` lama tetap dipertahankan
agar driver lama masih dapat dimuat.

`driverId` harus mereferensikan user Driver yang valid.

---

## 5.3 Tasks

```text
tasks/{taskId}

 taskId
 adminId
 assignedDriverId
 suggestedDriverId
 taskType
 itemName
 vehicleRequired
 itemSize
 itemLengthCm
 itemWidthCm
 itemHeightCm
 licensePlate
 pickupLocation
 destinationLocation
 status
 rejectionReason
 createdAt
 completedAt
 updatedAt
```

### Aturan field

- `adminId` = Admin yang membuat task.
- `assignedDriverId` = Driver yang saat ini ditugaskan.
- `suggestedDriverId` = kandidat pengganti ketika driver menolak.
- `rejectionReason` = alasan penolakan terbaru; history tetap menyimpan event sebelumnya.
- `completedAt` hanya diisi ketika status menjadi `COMPLETED`.
- `itemName` = nama barang free text, wajib untuk task baru.
- `itemSize` = kategori `Kecil/Sedang/Besar`; nilai lama tetap kompatibel.
- `itemLengthCm`, `itemWidthCm`, `itemHeightCm` = dimensi opsional. Jika salah
  satu diisi, ketiganya wajib diisi dan harus berupa angka > 0.
- `licensePlate` = plat kendaraan untuk task tersebut, wajib untuk task baru,
  di-`trim` dan di-uppercase oleh server. Tidak diikat permanen ke profil Driver.
- `taskType` baru memakai `Pengambilan`; data lama `Penjemputan` tetap disimpan
  dan ditampilkan sebagai `Pengambilan`.

### 5.3.1 SQL migration

Perubahan kolom task dan RPC v2 berada di:

```text
supabase/patch_task_vehicle_info.sql
```

Urutan apply: `schema.sql` → `patch_final.sql` →
`patch_task_vehicle_info.sql`. Migration bersifat additive/idempotent dan tidak
menghapus data. Jangan reset database remote. Sebelum apply ke project remote,
verifikasi project `sqfzcotvgcuyfohfepjx` dan pastikan backup aman tersedia.

---

## 5.4 Task History

```text
taskHistory/{historyId}

auto-generated historyId
taskId
actorId
action
fromStatus
toStatus
reason
relatedDriverId
createdAt
```

`relatedDriverId` bersifat nullable.

---

## 5.5 Driver Location

Gunakan Firebase Realtime Database untuk realtime location.

Rekomendasi logical path:

```text
live_locations/{driverId}

latitude
longitude
timestamp
isTracking
```

Jika aplikasi membutuhkan histori titik lokasi, gunakan struktur terpisah hanya jika memang diperlukan. Jangan menyimpan setiap titik live tracking ke Firestore karena kebutuhan utamanya adalah realtime update.

---

# 6. AUTHENTICATION & AUTHORIZATION

## Authentication

Gunakan Firebase Authentication.

Minimal flow:

```text
Login
  ↓
Firebase Auth
  ↓
Ambil profile users/{uid}
  ↓
Validasi role
  ↓
Masuk ke area Admin / Driver
```

## Authorization

### Admin

Dapat:

- login
- melihat dan mengelola driver
- mengelola informasi kendaraan driver
- membuat task
- assign task
- melihat seluruh task
- approve/reject pergantian driver
- reassignment manual
- melihat live tracking
- melihat seluruh history

### Driver

Dapat:

- login
- melihat task yang ditugaskan kepada dirinya
- menerima task
- menolak task
- menyarankan driver pengganti
- memperbarui status task yang menjadi tanggung jawabnya
- mengirim lokasi saat tracking aktif
- melihat task/history miliknya sendiri

Driver **tidak boleh**:

- membaca seluruh task driver lain
- membaca seluruh history sistem
- mengubah task yang bukan tanggung jawabnya
- mengubah role user
- mengubah data admin

---

# 7. BUSINESS RULES

## 7.1 Create Task

Admin dapat membuat task dengan minimal:

```text
taskType
itemName
vehicleRequired
itemSize
pickupLocation
destinationLocation
licensePlate
assignedDriverId
```

Dimensi barang (`itemLengthCm`, `itemWidthCm`, `itemHeightCm`) opsional,
tetapi harus diisi ketiganya bila salah satu diisi. Pembuatan task memakai
RPC `create_task_atomic_v2` agar validasi, insert task, dan history berjalan
atomik. RPC lama `create_task_atomic` tetap dipertahankan untuk kompatibilitas
client lama.

Saat task dibuat:

```text
status = PENDING
```

Kemudian:

1. Simpan task.
2. Buat `TaskHistory: TASK_CREATED`.
3. Buat `TaskHistory: ASSIGNED`.
4. Trigger notifikasi ke driver.

---

## 7.2 Driver Accept

Syarat:

- user terautentikasi sebagai DRIVER;
- `assignedDriverId == currentUser.uid`;
- status task masih `PENDING`.

Hasil:

```text
status = ACCEPTED
```

Buat history:

```text
TASK_ACCEPTED
```

---

## 7.3 Driver Reject

Syarat:

- user adalah Driver;
- task memang ditugaskan kepada user;
- task belum `COMPLETED`.

Driver wajib memasukkan:

```text
rejectionReason
suggestedDriverId (opsional tetapi direkomendasikan)
```

Hasil:

- jangan mengubah task menjadi `COMPLETED`;
- status tetap `PENDING` sampai re-assignment selesai;
- simpan alasan penolakan;
- simpan `suggestedDriverId` bila ada;
- buat `TaskHistory: TASK_REJECTED`;
- buat `TaskHistory: REPLACEMENT_SUGGESTED` bila ada saran;
- kirim notifikasi ke Admin.

---

## 7.4 Approve Replacement

Admin melihat:

```text
rejectionReason
suggestedDriverId
```

Jika approve:

```text
assignedDriverId = suggestedDriverId
suggestedDriverId = null
status = PENDING
```

Buat:

```text
TaskHistory: TASK_REASSIGNED
```

Kemudian kirim notifikasi ke driver baru.

---

## 7.5 Reject Replacement

Jika admin menolak saran:

- Admin memilih driver lain secara manual.
- `assignedDriverId` diganti.
- status tetap `PENDING`.
- history `TASK_REASSIGNED` dibuat.
- notifikasi dikirim ke driver baru.

---

## 7.6 Update Status

Transition yang diizinkan:

```text
PENDING      -> ACCEPTED
ACCEPTED     -> ON_THE_WAY
ON_THE_WAY   -> PICKED_UP
PICKED_UP    -> COMPLETED
```

Jangan mengizinkan loncat status tanpa alasan.

Contoh invalid:

```text
PENDING -> COMPLETED
PENDING -> PICKED_UP
COMPLETED -> ACCEPTED
```

Jika business requirement berikutnya membutuhkan cancellation/reopen, tambahkan sebagai perubahan spesifikasi, bukan improvisasi diam-diam.

---

# 8. LIVE TRACKING

Live tracking dimulai ketika task sudah:

```text
ACCEPTED
```

atau ketika project existing convention menetapkan tracking dimulai pada `ON_THE_WAY`. Pilih satu perilaku dan gunakan konsisten di UI, service, dan documentation. Default implementasi: **tracking aktif saat `ACCEPTED` dan dapat dikontrol oleh lifecycle task**.

### Behavior

Driver app:

```text
LocationService.startBackgroundTracking()
        ↓
GPS
        ↓
Realtime Database
        ↓
Admin listener
        ↓
Update marker map
```

Interval default berdasarkan source of truth:

```text
10 detik
```

Agent harus mengutamakan battery/network safety dan mengikuti lifecycle aplikasi/platform.

### Data live location

```json
{
  "latitude": -6.2,
  "longitude": 106.8,
  "timestamp": 0,
  "isTracking": true
}
```

Nilai contoh di atas hanya ilustrasi, bukan data hard-coded.

### Stop tracking

Tracking dihentikan saat task selesai (`COMPLETED`) atau saat lifecycle business rule menyatakan tracking tidak lagi dibutuhkan.

---

# 9. NOTIFICATION ARCHITECTURE

Gunakan:

```text
Firestore event
    ↓
Cloud Functions
    ↓
FCM
    ↓
Device
```

### Notification minimum

1. Task baru ke Driver.
2. Task ditolak → Admin.
3. Replacement disetujui / task di-assign ke Driver baru.
4. Status task penting berubah → Admin.
5. Task selesai → Admin.

### Token

Simpan FCM token berdasarkan user/device dengan pola yang aman dan dapat mendukung lebih dari satu device bila diperlukan.

Jangan hard-code FCM token.

---

# 10. APP STRUCTURE

Jika project belum memiliki struktur yang kuat, gunakan struktur modular yang mudah dipelihara.

Contoh:

```text
lib/
├── core/
│   ├── constants/
│   ├── errors/
│   ├── utils/
│   └── services/
│
├── features/
│   ├── auth/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   │
│   ├── users/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   │
│   ├── drivers/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   │
│   ├── tasks/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   │
│   ├── history/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   │
│   └── tracking/
│       ├── data/
│       ├── domain/
│       └── presentation/
│
├── app/
│   ├── router/
│   └── theme/
│
└── main.dart
```

**Catatan:** bila repository sudah memiliki architecture sendiri, jangan memaksakan struktur di atas. Ikuti architecture existing selama tidak melanggar source of truth business/domain.

---

# 11. SCREEN MINIMUM

## Shared

- Splash / Auth Gate
- Login

## Admin

- Admin Dashboard
- Driver List
- Driver Detail / Create / Edit
- Task List
- Create Task
- Task Detail
- Replacement Approval
- Live Tracking Map
- All Task History

## Driver

- Driver Dashboard
- New Task / Incoming Task
- Task Detail
- Reject Task Dialog / Screen
- Suggest Replacement
- Active Task / Tracking
- Personal Task History
- Profile / Online Status

Agent boleh menggabungkan screen jika UX menjadi lebih sederhana, selama semua use case tetap tersedia.

---

# 12. UI / UX RULES

- Loading state harus ada.
- Empty state harus ada.
- Error state harus ada.
- Confirmation harus ada untuk action destruktif atau irreversible.
- Rejection wajib meminta alasan.
- Assignment ulang harus memberikan feedback sukses/gagal.
- Status task harus mudah dibaca.
- Live tracking harus menunjukkan driver dan last update.
- Jangan menampilkan data yang user tidak punya izin untuk lihat.
- Button harus disabled ketika operasi sedang berjalan untuk menghindari double-submit.
- Gunakan optimistic UI hanya bila aman; untuk mutation penting, prioritaskan source dari server.

---

# 13. FIREBASE SECURITY RULES

Agent WAJIB menyediakan security rules yang sesuai dengan authorization.

## Firestore concept rules

### Users

- user dapat membaca profile sendiri;
- Admin dapat membaca/mengelola profile sesuai kebutuhan;
- hanya Admin yang dapat mengubah role.

### Drivers

- Admin dapat CRUD driver profile;
- Driver dapat membaca profile dirinya;
- Driver tidak boleh mengubah privilege/role.

### Tasks

- Admin dapat CRUD task;
- Driver hanya dapat membaca task yang `assignedDriverId == request.auth.uid`;
- Driver hanya dapat melakukan mutation yang sesuai lifecycle task miliknya;
- Driver tidak boleh mengubah `adminId` atau memanipulasi assignment secara bebas.

### Task History

- Admin dapat membaca history global;
- Driver hanya dapat membaca history task yang berkaitan dengannya.
- History idealnya append-only untuk user biasa.

## Realtime Database

Driver hanya boleh menulis location miliknya sendiri.

Admin boleh membaca live locations sesuai kebutuhan monitoring.

Jangan membuka database secara publik.

> Rules aktual harus disesuaikan dengan schema dan Firebase project existing setelah inspeksi repository.

---

# 14. SERVER-SIDE VALIDATION

Business rule kritikal jangan hanya divalidasi di UI.

Minimal validasi backend:

- authenticated user wajib tersedia;
- role sesuai;
- task exists;
- assigned driver benar;
- transition status valid;
- hanya Admin yang boleh reassign;
- hanya Driver yang ditugaskan yang boleh accept/reject/update status;
- tidak boleh update task completed secara sembarangan;
- history tidak boleh dimanipulasi oleh client untuk mengganti actor secara palsu.

Gunakan Cloud Functions / transaksi Firestore / mekanisme atomic yang sesuai ketika perlu menjaga konsistensi update.

---

# 15. CONCURRENCY & RACE CONDITION

Kasus yang harus ditangani:

### Kasus A
Driver A dan Admin melakukan update task hampir bersamaan.

### Kasus B
Driver A reject pada saat Admin sedang reassign.

### Kasus C
Driver menerima task yang sudah dipindahkan ke Driver lain.

### Kasus D
Double tap Accept.

### Kasus E
Dua Admin melakukan reassignment.

Gunakan transaction/conditional update/server validation agar data final konsisten.

---

# 16. ERROR HANDLING

Error user-facing harus manusiawi.

Contoh:

```text
Gagal menyimpan tugas. Periksa koneksi dan coba lagi.
```

Jangan tampilkan:

```text
FirebaseException: [cloud_firestore/permission-denied]...
```

Error teknis boleh tetap dicatat ke log internal/debug.

---

# 17. OFFLINE / NETWORK

Minimum behavior:

- tampilkan indikator ketika offline jika diperlukan;
- mutation penting jangan dianggap sukses sebelum ada konfirmasi yang benar;
- task/status tidak boleh duplicated karena retry;
- location update dapat retry sesuai platform dan lifecycle;
- ketika network kembali, state harus disinkronkan dari server.

---

# 18. TESTING STRATEGY

Agent harus menjalankan sebanyak yang tersedia:

```text
flutter analyze
flutter test
```

Jika ada integration test:

```text
flutter test integration_test
```

Jika ada Cloud Functions:

- unit test functions;
- lint/test project functions;
- emulator test jika environment mendukung.

### Test minimum yang harus tersedia

#### Unit

- Task status transition.
- Rejection validation.
- Replacement validation.
- Role authorization logic.
- History creation.

#### Widget

- Login state.
- Task list.
- Create task validation.
- Accept task.
- Reject task dialog.
- Replacement approval.
- Status update.

#### Integration / E2E

- Admin create task → Driver receives.
- Driver reject → Admin receives alert.
- Admin approve replacement → Driver 2 receives.
- Driver 2 accept → task becomes `ACCEPTED`.
- Driver status update sampai `COMPLETED`.
- Live location Driver → Admin.

---

# 19. HUMAN TESTING CHECKLIST

Setelah automated testing selesai, manusia harus melakukan verifikasi nyata terutama karena background location, permission, push notification, dan device lifecycle sulit diverifikasi hanya dari unit test.

## A. Authentication

- [ ] Login Admin berhasil.
- [ ] Login Driver berhasil.
- [ ] Password/email salah menampilkan error yang benar.
- [ ] Logout bekerja.
- [ ] User tidak dapat masuk ke area role lain.

## B. Driver Management

- [ ] Admin dapat menambah driver.
- [ ] Admin dapat edit data driver.
- [ ] Admin dapat melihat vehicle type dan license plate.
- [ ] Driver hanya dapat melihat data yang diizinkan.

## C. Create Task

- [ ] Admin dapat membuat task.
- [ ] Validasi field berjalan.
- [ ] Task tersimpan sebagai `PENDING`.
- [ ] Task history `TASK_CREATED` tercatat.
- [ ] Task history `ASSIGNED` tercatat.
- [ ] Driver menerima push notification.

## D. Accept Flow

- [ ] Driver membuka task.
- [ ] Driver dapat accept.
- [ ] Status menjadi `ACCEPTED`.
- [ ] History acceptance tercatat.
- [ ] Admin melihat status terbaru.

## E. Reject & Replacement Flow

- [ ] Driver dapat menolak task.
- [ ] Alasan penolakan wajib diisi.
- [ ] Driver dapat memilih driver pengganti.
- [ ] History rejection tersimpan.
- [ ] Admin menerima notifikasi.
- [ ] Admin dapat melihat alasan.
- [ ] Admin dapat approve pengganti.
- [ ] Task berpindah ke driver baru.
- [ ] Status kembali/ tetap `PENDING`.
- [ ] Driver baru menerima notifikasi.
- [ ] Driver baru dapat accept.

## F. Manual Reassignment

- [ ] Admin menolak saran driver.
- [ ] Admin memilih driver lain.
- [ ] Task berpindah ke driver baru.
- [ ] History reassignment tersimpan.

## G. Task Progress

- [ ] `ACCEPTED` → `ON_THE_WAY`.
- [ ] `ON_THE_WAY` → `PICKED_UP`.
- [ ] `PICKED_UP` → `COMPLETED`.
- [ ] Invalid transition ditolak.
- [ ] Admin melihat status realtime/near-realtime.
- [ ] `completedAt` terisi saat selesai.

## H. Live Tracking

- [ ] Driver memberikan permission lokasi.
- [ ] Location service dapat start.
- [ ] Lokasi dikirim berkala.
- [ ] Admin melihat marker driver.
- [ ] Marker berubah mengikuti lokasi.
- [ ] Timestamp last update terlihat bila UI menyediakan.
- [ ] Tracking tetap masuk akal ketika app diminimize/background sesuai kemampuan platform dan permission.
- [ ] Tracking berhenti ketika lifecycle task selesai sesuai business rule.
- [ ] Tidak ada location write milik driver lain.

## I. History

- [ ] Admin dapat melihat seluruh history.
- [ ] Driver hanya melihat history miliknya.
- [ ] Urutan history benar berdasarkan waktu.
- [ ] Tidak ada event duplicate akibat double tap/retry.

## J. Security

- [ ] Driver tidak dapat mengakses task driver lain lewat UI.
- [ ] Driver tidak dapat mengubah assignment.
- [ ] Driver tidak dapat mengubah role.
- [ ] User tanpa login tidak dapat mengakses protected data.
- [ ] Realtime location tidak public.

## K. Device / UX

- [ ] Loading state jelas.
- [ ] Error state jelas.
- [ ] Empty state jelas.
- [ ] Tidak ada overflow UI.
- [ ] Tidak ada crash ketika network diputus sementara.
- [ ] Tidak ada double submit.
- [ ] Push notification bekerja saat app foreground/background sesuai konfigurasi.

---

# 20. DEFINITION OF DONE

Fitur dianggap selesai hanya jika semua kondisi berikut terpenuhi:

- [ ] Source code terintegrasi dengan repository existing.
- [ ] Semua use case inti tersedia.
- [ ] Firestore dan Realtime Database benar-benar terhubung.
- [ ] Authentication bekerja.
- [ ] Authorization bekerja.
- [ ] Push notification bekerja.
- [ ] Task lifecycle bekerja.
- [ ] Replacement workflow bekerja.
- [ ] Task history bekerja.
- [ ] Live tracking bekerja.
- [ ] Security rules terpasang.
- [ ] Business rule kritikal tervalidasi di server/backend.
- [ ] Automated tests berhasil.
- [ ] `flutter analyze` bersih dari error yang introduced by implementation.
- [ ] Build aplikasi berhasil.
- [ ] Human testing checklist dapat dijalankan.
- [ ] Tidak ada TODO kritikal yang tersisa.
- [ ] Tidak ada fake/mock flow yang masih menjadi jalur utama production.
- [ ] Dokumentasi setup diperbarui.

---

# 21. OUTPUT YANG WAJIB DIBERIKAN AGENT

Setelah coding selesai, agent harus memberikan ringkasan:

```text
1. Files changed
2. New files
3. Firebase services/config changed
4. Firestore schema
5. Realtime Database schema
6. Security rules changed
7. Cloud Functions changed
8. Tests executed
9. Test results
10. Build result
11. Known limitations
12. Manual human testing checklist
```

Jangan hanya mengatakan "implemented".

---

# 22. EXECUTION PHASES

## Phase 0 — Repository Reconnaissance

- Inspect repository tree.
- Inspect `pubspec.yaml`.
- Inspect Firebase configuration.
- Inspect existing routing.
- Inspect architecture.
- Inspect current auth.
- Inspect Firestore/Realtime usage.
- Inspect Cloud Functions if any.
- Inspect Android location/notification configuration.
- Inspect existing tests.

**Output:** technical map, not code changes unless necessary for broken setup.

## Phase 1 — Foundation

- Models.
- Enums.
- Firebase repositories/services.
- Auth/role guard.
- Error/result handling.
- Shared utilities.

## Phase 2 — Driver Management

- Driver CRUD.
- Driver profile.
- Vehicle data.
- Online state.

## Phase 3 — Task Management

- Create task.
- Task list/detail.
- Assignment.
- Task lifecycle.

## Phase 4 — Rejection & Replacement

- Reject task.
- Reason.
- Suggested driver.
- Admin approval/rejection.
- Manual reassignment.
- History.

## Phase 5 — Notification

- FCM token management.
- Cloud Functions/triggers.
- Push flows.

## Phase 6 — Live Tracking

- Background location.
- Realtime DB.
- Admin map/listener.
- Start/stop tracking lifecycle.

## Phase 7 — History & Reporting Views

- Admin all-history.
- Driver personal history.
- Filtering/sorting if already required by UX.

## Phase 8 — Hardening

- Security rules.
- Server-side validation.
- Transaction/concurrency handling.
- Empty/loading/error states.
- Offline/network edge cases.

## Phase 9 — Testing & Verification

- Unit tests.
- Widget tests.
- Integration/E2E where available.
- Static analysis.
- Build.
- Human testing checklist.

## Phase 10 — Finalization

- Remove dead code.
- Remove debug-only production behavior.
- Ensure no secrets committed.
- Update README/setup docs.
- Final implementation report.

---

# 23. IMPORTANT IMPLEMENTATION DECISIONS

### Decision 1 — No driver-specific task status

Jangan membuat:

```text
PENDING_D1
PENDING_D2
```

Gunakan:

```text
PENDING + assignedDriverId
```

### Decision 2 — Rejection is history/event

`REJECTED` bukan status utama lifecycle.

Gunakan:

```text
TaskHistory.action = TASK_REJECTED
```

### Decision 3 — Live location is realtime data

Gunakan Realtime Database untuk live coordinates.

### Decision 4 — History is audit trail

Jangan overwrite event lama hanya karena task mengalami reassignment.

### Decision 5 — Notification is event-driven

Gunakan Cloud Functions → FCM.

### Decision 6 — UI is not the security boundary

Semua permission penting harus dijaga oleh Firebase rules / backend validation.

---

# 24. ACCEPTANCE CRITERIA UTAMA

Implementasi dianggap memenuhi spesifikasi apabila skenario berikut berhasil tanpa manipulasi manual database:

```text
ADMIN
  ↓
Create Task
  ↓
PENDING
  ↓
Driver A receives notification
  ↓
Driver A Rejects
  ↓
TaskHistory records rejection
  ↓
Admin receives notification
  ↓
Admin approves Driver B
  ↓
assignedDriverId = Driver B
  ↓
Driver B receives notification
  ↓
Driver B Accepts
  ↓
ACCEPTED
  ↓
Live Tracking
  ↓
ON_THE_WAY
  ↓
PICKED_UP
  ↓
COMPLETED
  ↓
TaskHistory contains complete lifecycle
```

Skenario kedua:

```text
Admin
  ↓
Create Task
  ↓
Driver A accepts
  ↓
ACCEPTED
  ↓
ON_THE_WAY
  ↓
PICKED_UP
  ↓
COMPLETED
```

Skenario ketiga:

```text
Driver A rejects
  ↓
Admin rejects suggested replacement
  ↓
Admin manually selects Driver C
  ↓
Task reassigned to Driver C
  ↓
Driver C accepts
  ↓
Normal lifecycle continues
```

---

# 25. FINAL RULE FOR THE AI AGENT

Jangan mengejar jumlah file atau jumlah fitur. Kejar **working end-to-end flow**.

Target akhir:

```text
UI
 ↓
State / Domain
 ↓
Repository / Service
 ↓
Firebase
 ↓
Security / Backend Validation
 ↓
Realtime / Notification
 ↓
UI Update
```

Jika satu flow belum benar-benar melewati rantai tersebut, fitur tersebut belum selesai.
