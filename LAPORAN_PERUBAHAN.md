# Laporan Dokumentasi Perubahan Aplikasi Dispatch Tracking

## 1. Pendahuluan

Laporan ini menjelaskan perubahan yang dilakukan pada aplikasi **Dispatch Tracking** untuk mendukung pencatatan detail barang, plat nomor kendaraan pada level tugas, dimensi barang, penyesuaian istilah jenis tugas, tampilan ikon kendaraan, serta pengamanan pembuatan akun driver oleh Admin.

Perubahan mencakup tiga bagian utama:

1. **Basis data dan RPC Supabase** untuk menyimpan data baru dan memvalidasi pembuatan tugas.
2. **Edge Function Supabase** untuk mengamankan pembuatan akun driver.
3. **Aplikasi Flutter** untuk form, validasi, tampilan data, dan ikon kendaraan.

Prinsip utama yang dipertahankan:

- Data dan riwayat lama tetap dapat dibaca.
- Alur status tugas, bukti foto, riwayat tugas, realtime, dan FCM tidak diubah.
- Tidak ada fitur Edit Task baru.
- Tidak ada tabel kendaraan baru.
- Migrasi bersifat aditif dan tidak menghapus data.

## 2. Tujuan Perubahan

Perubahan dilakukan agar:

- Tugas baru memiliki **nama barang** yang jelas.
- Plat nomor kendaraan dicatat **per tugas**, bukan hanya per driver.
- Dimensi barang dapat dicatat secara opsional dan konsisten.
- Istilah lama **Penjemputan** tetap aman di database, tetapi tampil sebagai **Pengambilan**.
- Jenis kendaraan ditampilkan dengan ikon yang konsisten di seluruh aplikasi.
- Pembuatan akun driver hanya dapat dilakukan oleh Admin yang terautentikasi.
- Data lama yang belum memiliki kolom baru tidak menyebabkan error.

## 3. Ringkasan Perubahan

### 3.1 Perubahan pada Tugas

- Menambahkan kolom:
  - `item_name`
  - `license_plate`
  - `item_length_cm`
  - `item_width_cm`
  - `item_height_cm`
- Nama barang wajib diisi pada pembuatan tugas baru.
- Plat nomor wajib diisi pada pembuatan tugas baru dan disimpan dalam huruf kapital.
- Dimensi bersifat opsional, tetapi jika diisi maka panjang, lebar, dan tinggi harus diisi semua.
- Nilai dimensi harus berupa angka lebih dari 0.
- `item_size` tetap menggunakan pilihan `Kecil`, `Sedang`, dan `Besar`.

### 3.2 Perubahan pada Jenis Tugas

- Pilihan pembuatan tugas menggunakan istilah **Pengambilan**.
- Data lama dengan nilai `Penjemputan` tidak diubah di database.
- Saat ditampilkan, nilai `Penjemputan` dinormalisasi menjadi **Pengambilan**.
- Jenis tugas lain tetap dipertahankan: `Pengiriman` dan `Antar-Jemput`.

### 3.3 Perubahan pada Plat Kendaraan

- Plat nomor sekarang menjadi data pada tabel `tasks`.
- Kolom lama `drivers.license_plate` tetap ada, tetapi statusnya **deprecated** dan boleh kosong.
- Form pembuatan driver tidak lagi mewajibkan plat nomor.
- Daftar dan form driver tidak lagi menampilkan atau mengedit plat nomor.
- Data plat driver lama tidak dihapus agar kompatibel.

### 3.4 Perubahan pada Ikon Kendaraan

- Dibuat pemetaan ikon kendaraan terpusat:
  - Motor → `Icons.two_wheeler`
  - Mobil → `Icons.directions_car`
  - Van → `Icons.airport_shuttle`
  - Truk → `Icons.local_shipping`
  - Tidak dikenal/kosong → `Icons.directions_car`
- Ikon digunakan pada:
  - Form dan daftar driver
  - Form pembuatan tugas
  - Daftar tugas Admin
  - Dashboard driver
  - Detail tugas
  - Dashboard Admin
  - Marker dan panel live tracking

### 3.5 Perubahan pada Pembuatan Akun Driver

- Edge Function `create-driver-account` sekarang:
  - Memeriksa JWT pemanggil.
  - Memastikan pemanggil memiliki role `ADMIN`.
  - Menerima `licensePlate` sebagai opsional untuk kompatibilitas.
  - Menyimpan `license_plate` sebagai `null` jika tidak diisi.
- Pembuatan akun driver tetap menggunakan Supabase Auth dan tabel `users`/`drivers`.

## 4. Perubahan Basis Data dan RPC

### 4.1 File SQL

Perubahan utama berada pada:

- `supabase/schema.sql`
- `supabase/patch_task_vehicle_info.sql` (file migrasi baru)

Untuk database yang sudah pernah menggunakan `schema.sql` dan `patch_final.sql`, migrasi yang perlu dijalankan adalah:

```sql
supabase/patch_task_vehicle_info.sql
```

### 4.2 Perubahan Tabel `drivers`

```sql
ALTER TABLE public.drivers
  ALTER COLUMN license_plate DROP NOT NULL;
```

Kolom `license_plate` tetap dipertahankan untuk data lama, tetapi tidak lagi wajib.

### 4.3 Perubahan Tabel `tasks`

Kolom baru:

```sql
item_name TEXT
item_length_cm NUMERIC
item_width_cm NUMERIC
item_height_cm NUMERIC
license_plate TEXT
```

Kolom `item_name` dan `license_plate` dibuat nullable di tabel agar data lama tetap valid. Kewajiban pengisian untuk tugas baru diterapkan oleh UI dan RPC baru.

### 4.4 Constraint Dimensi

Constraint `tasks_item_dimensions_all_or_none` memastikan:

- Ketiga dimensi `NULL`, atau
- Ketiganya terisi dan bernilai lebih dari 0.

### 4.5 RPC `create_task_atomic_v2`

RPC baru:

```sql
public.create_task_atomic_v2(
  p_task_type TEXT,
  p_item_name TEXT,
  p_vehicle_required TEXT,
  p_item_size TEXT,
  p_pickup_location TEXT,
  p_destination_location TEXT,
  p_license_plate TEXT,
  p_assigned_driver_id UUID DEFAULT NULL,
  p_item_length_cm NUMERIC DEFAULT NULL,
  p_item_width_cm NUMERIC DEFAULT NULL,
  p_item_height_cm NUMERIC DEFAULT NULL
)
```

Validasi yang dilakukan:

- `AUTH_REQUIRED`
- `ADMIN_ONLY`
- `ITEM_NAME_REQUIRED`
- `LICENSE_PLATE_REQUIRED`
- `DIMENSIONS_INCOMPLETE`
- `DIMENSIONS_INVALID`

RPC ini:

- Menyimpan tugas.
- Menyimpan riwayat `TASK_CREATED`.
- Menyimpan riwayat `ASSIGNED` jika driver diisi.
- Menjalankan semuanya dalam satu transaksi.
- Menormalisasi plat menjadi huruf kapital dan menghapus spasi di awal/akhir.
- Memberikan hak eksekusi hanya kepada `authenticated`.
- Mencabut akses dari `PUBLIC` dan `anon`.

### 4.6 Kompatibilitas RPC Lama

RPC lama `create_task_atomic` tidak diubah. Tujuannya agar aplikasi versi lama tetap dapat membuat tugas tanpa memanggil RPC baru.

### 4.7 Perbaikan Trigger `handle_new_user`

File baru:

```text
supabase/patch_fix_handle_new_user.sql
```

Masalah yang diperbaiki:

```text
ERROR: type "user_role" does not exist (SQLSTATE 42704)
Database error creating new user
```

Penyebab:

- Fungsi trigger memakai tipe enum `user_role` tanpa nama schema.
- Transaksi Auth dari GoTrue tidak selalu memiliki `public` di `search_path`.

Perbaikan:

- Menambahkan `SET search_path = public, pg_temp`.
- Mengubah cast menjadi `public.user_role`.
- Menjadikan role default pengguna baru `DRIVER`.
- Role `ADMIN` hanya diambil dari `app_metadata`, yang tidak dapat diubah oleh pendaftaran publik.
- Trigger `on_auth_user_created` dibuat ulang dengan aman.

Dengan perbaikan ini, pembuatan akun driver melalui Edge Function dapat berjalan kembali.

## 5. Perubahan Backend Edge Function

File:

```text
supabase/functions/create-driver-account/index.ts
```

Perubahan:

1. Membaca header `Authorization`.
2. Memverifikasi token dengan `supabaseAdmin.auth.getUser(token)`.
3. Mengambil role pemanggil dari tabel `users`.
4. Menolak pemanggil yang bukan `ADMIN`.
5. Menjadikan `licensePlate` opsional.
6. Menyimpan plat driver hanya jika dikirim, dalam huruf kapital.
7. Membersihkan data Auth jika proses pembuatan driver gagal.

Dengan perubahan ini, pembuatan akun driver tidak dapat dilakukan oleh pengguna biasa meskipun memanggil Edge Function secara langsung.

Edge Function juga mencatat pesan error asli ke log server, dan aplikasi menampilkan pesan error dari server agar penyebab kegagalan lebih mudah diketahui, misalnya email sudah terdaftar atau sesi Admin sudah berakhir.

## 6. Perubahan Aplikasi Flutter

### 6.1 Model dan Repository Tugas

- `Task` memiliki field baru:
  - `itemName`
  - `licensePlate`
  - `itemLengthCm`
  - `itemWidthCm`
  - `itemHeightCm`
- Ditambahkan getter tampilan:
  - `displayTaskType`
  - `displayTitle`
  - `displayLicensePlate`
  - `formattedDimensions`
- `TaskRepository.createTask` memanggil `create_task_atomic_v2`.
- Pesan error RPC baru dipetakan ke pesan Indonesia yang lebih jelas.

### 6.2 Form Pembuatan Tugas

Form sekarang memiliki:

- Dropdown jenis tugas dengan pilihan `Pengambilan`.
- Input nama barang wajib.
- Dropdown kendaraan dengan ikon.
- Dropdown ukuran barang.
- Input dimensi opsional `Panjang`, `Lebar`, `Tinggi`.
- Input plat nomor wajib.
- Lokasi pengambilan dan tujuan.
- Pemilihan driver.

Validasi:

- Nama barang tidak boleh kosong.
- Plat nomor tidak boleh kosong.
- Dimensi harus semua terisi atau semua kosong.
- Dimensi harus berupa angka lebih dari 0.
- Nilai `NaN`/`Infinity` ditolak.

### 6.3 Daftar dan Detail Tugas

Tampilan sekarang menampilkan:

- Nama barang sebagai judul tugas.
- Jenis tugas yang sudah dinormalisasi.
- Jenis kendaraan beserta ikon.
- Plat nomor tugas.
- Ukuran barang.
- Dimensi barang jika tersedia.

Data lama yang tidak memiliki nama barang atau plat akan menampilkan fallback `-` dan tidak menyebabkan error.

### 6.4 Dashboard Driver

- Kartu tugas menampilkan nama barang, jenis tugas, jenis kendaraan, plat, ukuran/dimensi, dan ikon kendaraan.
- Alur status dan bukti foto tetap sama.

### 6.5 Live Tracking

- Marker driver menggunakan ikon sesuai jenis kendaraan.
- Jika jenis kendaraan tidak diketahui, marker memakai ikon mobil sebagai fallback.
- Panel driver menampilkan nama dan jenis kendaraan.
- Marker tetap memakai warna hijau/oranye sebagai fallback jika ikon belum tersedia.

### 6.6 Form dan Daftar Driver

- Input plat nomor dihapus dari form driver.
- Daftar driver menampilkan ikon kendaraan.
- Update driver tidak lagi menulis `license_plate`.

### 6.7 Pembatasan Akses Admin pada Pengelolaan Driver

- `DriverListScreen` memeriksa `AuthProvider.isAdmin`.
- `DriverFormScreen` memeriksa `AuthProvider.isAdmin` sebelum menampilkan form.
- Proses simpan juga memeriksa ulang role Admin sebelum memanggil Edge Function.
- Jika bukan Admin, aplikasi menampilkan pesan akses ditolak dan tidak mengirim request.
- Pemeriksaan ini melengkapi pemeriksaan utama di Edge Function; keamanan tetap ditentukan oleh server, bukan hanya UI.

## 7. Kompatibilitas Data Lama

- Tugas lama dengan `item_name = NULL` tetap dapat dimuat.
- Tugas lama dengan `license_plate = NULL` menampilkan `-`.
- Tugas lama dengan `task_type = 'Penjemputan'` tetap tersimpan apa adanya, tetapi tampil sebagai `Pengambilan`.
- Driver lama dengan plat nomor tetap dapat dimuat.
- Driver baru boleh tidak memiliki plat nomor.
- Aplikasi lama masih dapat memakai RPC lama.
- Struktur dan alur FCM tidak diubah.

## 8. Pengujian dan Hasil

Pengujian otomatis yang dilakukan:

```text
flutter test
```

Hasil:

- 62 test lulus.
- 6 test dilewati karena membutuhkan koneksi database live.
- Exit code 0.

Pemeriksaan statis:

```text
flutter analyze
```

Hasil:

- 0 error.
- 3 warning.
- 46 informasi/lint style.
- Warning berasal dari kode logging lama di `driver_repository.dart`, bukan dari fitur baru.

Build aplikasi:

```text
flutter build apk --debug
```

Hasil:

- Build berhasil.
- APK tersedia di:
  `build/app/outputs/flutter-apk/app-debug.apk`

Catatan:

- Pengujian SQL live dan pengujian manual end-to-end pada perangkat tetap perlu dilakukan.
- Pengujian manual mencakup pembuatan driver, pembuatan tugas, alur driver, tracking, dan notifikasi.

## 9. Urutan Penerapan

Urutan yang benar:

1. Backup database.
2. Jalankan `supabase/patch_task_vehicle_info.sql`.
3. Jalankan `supabase/patch_fix_handle_new_user.sql`.
4. Redeploy Edge Function `create-driver-account`.
5. Install APK baru.
6. Lakukan pengujian manual.

Untuk database baru:

1. Jalankan `supabase/schema.sql`.
2. Jalankan `supabase/patch_final.sql`.
3. Jalankan `supabase/patch_task_vehicle_info.sql`.
4. Jalankan `supabase/patch_fix_handle_new_user.sql`.
5. Jalankan patch FCM jika diperlukan.
6. Redeploy Edge Function.
7. Install APK baru.

Urutan ini penting karena aplikasi baru memanggil RPC `create_task_atomic_v2` dan tidak lagi mengirim `licensePlate` saat membuat driver.

## 10. Catatan dan Keterbatasan

- Tidak ada perubahan pada lifecycle status tugas.
- Tidak ada perubahan pada aturan bukti foto pengambilan/pengiriman.
- Tidak ada perubahan pada pipeline FCM.
- Tidak ada fitur Edit Task baru.
- Tidak ada tabel kendaraan baru.
- Kolom `drivers.license_plate` tidak dihapus agar data lama aman.
- Migrasi tidak menggunakan `DROP ... CASCADE`, reset, atau penghapusan data.
- Pengujian live database tidak dijalankan dalam verifikasi otomatis.

## 11. Kesimpulan

Perubahan yang dilakukan menambahkan informasi nama barang, plat nomor level tugas, dimensi opsional, normalisasi istilah jenis tugas, ikon kendaraan yang konsisten, dan pengamanan pembuatan akun driver oleh Admin. Perubahan dirancang aditif agar data lama tetap aman dan alur tugas yang sudah berjalan tidak terganggu.

## Lampiran: Daftar File Utama yang Berubah

### SQL dan Backend

- `supabase/schema.sql`
- `supabase/patch_task_vehicle_info.sql`
- `supabase/patch_fix_handle_new_user.sql`
- `supabase/functions/create-driver-account/index.ts`

### Aplikasi Flutter

- `lib/core/constants/app_constants.dart`
- `lib/core/utils/vehicle_icons.dart`
- `lib/features/auth/data/auth_repository.dart`
- `lib/features/auth/presentation/admin_dashboard_screen.dart`
- `lib/features/auth/presentation/driver_dashboard_screen.dart`
- `lib/features/drivers/data/driver_repository.dart`
- `lib/features/drivers/domain/driver_model.dart`
- `lib/features/drivers/presentation/driver_form_screen.dart`
- `lib/features/drivers/presentation/driver_list_screen.dart`
- `lib/features/tasks/data/task_repository.dart`
- `lib/features/tasks/domain/task_model.dart`
- `lib/features/tasks/presentation/admin_task_list_screen.dart`
- `lib/features/tasks/presentation/create_task_screen.dart`
- `lib/features/tasks/presentation/task_detail_screen.dart`
- `lib/features/tasks/presentation/task_provider.dart`
- `lib/features/tracking/presentation/admin_tracking_screen.dart`
- `lib/features/tracking/presentation/vehicle_marker_icon.dart`

### Pengujian

- `test/security_test.dart`
- `test/task_vehicle_info_test.dart`
- `test/mutation_pipeline_test.mocks.dart`

### Dokumentasi dan UML

- `classdiagram.plantuml`
- `sequencediagram.plantuml`
- `IMPLEMENTATION_VIBES_CODING (1).md`
