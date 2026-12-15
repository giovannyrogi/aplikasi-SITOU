# Migration Database SITOU

Migration `096` menjadikan Keuangan satu-satunya sakelar aktivasi untuk Bagan Akun. Jalankan [file SQL](20261214_096_finance_module_activation.sql) dalam satu transaksi setelah 095 dan sebelum merilis kode baru. Konfigurasi lama, paket akun, dan riwayat audit tetap tersimpan.

Migration `095` menambah metadata cakupan, kelompok pilihan paket, dan syarat aktivasi per izin. [File SQL](20261214_095_access_package_catalog.sql) dijalankan dalam satu transaksi setelah 094 dan sebelum merilis kode baru. Grant akun yang sudah tersimpan dipertahankan.

Migration `094` menambah aktivasi No Akun dan katalog **Akses Penuh Keuangan** versi pertama. Terapkan setelah 093 sebelum merilis alur delegasi Keuangan. Organisasi dengan Keuangan aktif memperoleh aktivasi awal No Akun. Paket akun lama tetap tersimpan. Jalankan [file SQL](20261214_094_finance_feature_delegation.sql) dalam satu transaksi.

Migration `093` menambahkan katalog modul Keuangan serta paket **Lihat No Akun** dan **Kelola No Akun**. Terapkan setelah 092, sebelum deploy halaman dan API No Akun. Migration tidak mengaktifkan organisasi, memberikan paket, atau mengimpor data. Di VPS jalankan file `20261214_093_finance_account_access.sql` melalui `psql` dalam satu transaksi.

Migration `092` menyiapkan master No Akun, Rekening Bank, dan RKA tanpa mengisi data organisasi. Terapkan setelah 091. Gunakan `npm run db:migrate -- database/migrations/20261214_092_finance_master_foundation.sql` untuk development. Pada VPS, setelah backup, jalankan file yang sama dalam satu transaksi dengan `psql -X --single-transaction --set=ON_ERROR_STOP=1 --file=database/migrations/20261214_092_finance_master_foundation.sql` memakai koneksi database produksi yang sudah diverifikasi. Jangan jalankan ulang bila skema sudah tersedia. Lihat [model data](../../docs/finance-plan.md#fondasi-database-data-master-keuangan).

Migration `090` menambah workflow cuti mobile pada tabel cuti existing, metadata dokumen/template, snapshot, perbaikan, versi lampiran dan receipt. `091` mengikat template historis melalui FK agar terlindung pemeliharaan file. Terapkan berurutan pada development dengan `npm run db:migrate -- database/migrations/20261123_090_mobile_leave_workflow.sql` lalu `npm run db:migrate -- database/migrations/20261123_091_leave_template_history_reference.sql`. Jalankan `npm run db:verify-bootstrap`. Urutan rilis adalah migration, backend/dashboard, lalu APK baru; deployment VPS terpisah. Kontrak dan peta data berada di docs/mobile-api.md dan docs/rules/data.md.

Migration `089` menerima checkpoint Jadwal kerja (`current_step=4`) pada draft onboarding Pegawai. Terapkan sebelum menjalankan wizard lima langkah. Payload dan checkpoint draft lama tetap dipertahankan. Jalankan melalui runner dalam transaksi seperti migration lainnya.

Migration `088` memperluas tabel pengajuan koreksi existing untuk masuk, pulang atau keduanya, termasuk tanpa event. Snapshot dasar, hash payload, dan kunci sesi melindungi histori, perubahan paralel dan retry. Jalankan setelah `087` melalui runner sebelum API/Flutter baru. Migration tidak mengubah event atau rekap. [Kontrak koreksi mobile](../../docs/mobile-api.md#riwayat-dan-koreksi-absensi).

Migration `087` menambah `attendance_correction_requests` untuk permohonan koreksi absen pulang. Gunakan runner migration pada database existing sebelum merilis API dan Flutter. Migration tidak menyalin atau mengubah event maupun rekap.

Migration `086` menghapus kolom `organizations.code`. Terapkan bersama aplikasi yang memakai ID organisasi pada ekspor inventaris. Backup database sebelum migrasi dan jalankan dalam satu transaksi.

Migration `084` menghapus kolom `code` dari Jenis Unit Organisasi, Divisi & Unit, Jabatan, Jenis Kepegawaian, Kategori Barang, dan Gudang. Sesuai keputusan terbaru, file 084 disederhanakan menjadi penghapusan enam kolom saja. Impor memakai template versi 4 berbasis ID. Backup lebih dulu, hentikan aplikasi versi lama saat migrasi, lalu jalankan versi API yang membaca skema baru. Item inventaris, penempatan, kontrak, histori stok, dan audit mempertahankan referensi yang sudah tersimpan.

Migration `085` membersihkan tabel pemetaan impor dari versi awal 084 pada database yang sudah menerapkannya. Pada database yang menggunakan 084 sederhana, 085 aman dijalankan tanpa perubahan tambahan. Jalankan file migrasi dengan transaksi, misalnya `psql --single-transaction --set=ON_ERROR_STOP=1 --file=database/migrations/NAMA_FILE.sql`.

Migration `060` menambahkan sasaran jenis kelamin pada master cuti/izin. Semua aturan lama tetap berlaku untuk semua pegawai (`all`). Terapkan sebelum deploy API dan UI yang menyaring jenis cuti berdasarkan profil; migration ini tidak mengubah riwayat atau saldo.

Migration `058` mendaftarkan menu **Rekap Cuti & Izin** (`leave-summary-report`) sebagai laporan read-only. Tidak menambah grant HRD terdelegasi secara otomatis; atur melalui Akun & Akses. Bootstrap baru sudah memuat menu ini.

Migration `083` mendaftarkan menu baca saja **Rekap Absensi** (`attendance-summary-report`). Atur grant HRD terdelegasi melalui Akun & Akses. Bootstrap baru memuat definisi yang sama.

Migration `054` menambahkan transaksi stok multi-barang, draft, saldo awal per barang–gudang, riwayat stok append-only, saldo turunan, referensi pengembalian/pembatalan, dan permission mutasi untuk Pengelola Gudang. Terapkan setelah migration `053`, lalu deploy API dan UI transaksi dalam satu rilis. Backup database development/produksi sesuai prosedur sebelum upgrade; jangan menjalankan migration ini dua kali. Kartu Stok tetap tahap berikutnya dan membaca riwayat yang sama.
Migration `055` menambah kategori lampiran privat transaksi dan trigger database yang menolak edit/hapus transaksi terposting serta riwayat stok. Terapkan sesudah `054` sebelum memakai upload bukti transaksi.

Folder ini menyimpan perubahan schema secara berurutan untuk database SITOU yang sudah pernah dibuat. Migration berfungsi membawa schema lama ke versi baru tanpa membuat ulang seluruh database.

## Kapan dijalankan

- Database kosong baru: gunakan `sitou_schema_v3.sql` sebagai schema lengkap terkini. Jangan lanjut menjalankan seluruh migration historis di folder ini.
- Database lama: jalankan hanya migration yang belum pernah diterapkan, sesuai urutan nomor nama file.
- Status database lokal harus diperiksa pada setiap device; jangan menggunakan nomor migration dari dokumentasi sebagai bukti bahwa migration sudah diterapkan. Bila belum ada tabel pencatatan migration, cocokkan tabel, kolom, constraint, trigger, serta seed permission dengan SQL migration dan schema bootstrap sebelum menjalankan file yang belum diterapkan.

Jangan menjalankan semua file secara acak atau mengulang migration tanpa pemeriksaan. Sebagian migration mengubah atau menghapus kolom lama dan sengaja berhenti ketika kondisi data tidak aman.

Setelah membuat database kosong atau menyelesaikan upgrade, jalankan `npm run db:check`.
Database belum boleh dipakai aplikasi jika hasil pemeriksaan menunjukkan `ready: false`.
Jalankan juga `npm run db:verify-bootstrap` untuk menguji schema kosong pada database sementara dan membandingkan struktur upgrade yang diperiksa. Pembanding constraint mempertahankan operator dan nilai aturan, tetapi menyamakan cast array literal varchar ke text yang dapat dicetak berbeda oleh PostgreSQL. Perintah ini tidak menjalankan migration pada database aplikasi.

## Cara menjalankan migration baru

1. Backup database dan pastikan target adalah database development yang benar.
2. Baca SQL, preflight, serta dampak datanya.
3. Jalankan migration berikutnya melalui skrip proyek:

```powershell
npm run db:migrate -- database/migrations/NAMA_FILE.sql
```

4. Verifikasi schema, constraint, index, data, API terkait, dan production build.
5. Sinkronkan [skema bootstrap](../../sitou_schema_v3.sql) agar database baru memakai struktur akhir. Perbarui [aturan data](../../docs/rules/data.md) bila kontrak atau ketentuan model data berubah.

Migration yang telah diterapkan tidak boleh diedit. Koreksi dibuat sebagai migration bernomor berikutnya.

Migration `018` memperbaiki database yang belum memiliki relasi permission
`accounts.read` dan `accounts.manage` untuk role Superadmin serta HRD. Migration
ini idempotent dan hanya menyentuh permission modul Akun Organisasi. Terapkan pada
environment yang mengembalikan HTTP 403 ketika Superadmin atau HRD mengelola akun.

Migration `011` menambahkan version timestamp dan metadata pembatalan logis pada `employment_contracts`. Migration ini memungkinkan koreksi salah input dan pembatalan kontrak tanpa menghapus histori maupun dokumen terkait.

Migration `012` menghubungkan identitas administratif pegawai dengan file privat melalui `document_file_id`, menambahkan label untuk jenis identitas fleksibel, serta menambahkan jenis Kartu Keluarga. KTP tetap memakai `employees.national_id` sebagai sumber nilai NIK; identitas lain dipakai untuk BPJS, NPWP, KK, dan kebutuhan organisasi lainnya.

Migration `014` menambahkan profil platform, view identitas terpusat, dan versi kredensial. Migration `015` mengarsipkan identitas legacy ke `user_identity_legacy_backups`, memverifikasi kelengkapan backup, lalu menghapus kolom identitas dari `users`. Arsip migration bukan sumber identitas aplikasi dan wajib mengikuti kebijakan akses serta retention data pribadi.

Migration `019` mewajibkan NIK 16 digit pada seluruh pegawai, menormalkan dan membatasi status perkawinan ke kode resmi, serta memperbaiki constraint checkpoint wizard agar menerima step Penempatan (`current_step=3`). Migration berhenti dengan pesan preflight bila masih ada pegawai tanpa NIK atau nilai status lama yang belum dapat dipetakan.

Migration `020` menambahkan `updated_at` dan trigger versi pada `employee_assignments`. Kolom ini digunakan untuk koreksi salah input penempatan dengan optimistic concurrency dan audit tanpa menghapus histori.

Migration `021` menghapus default tanggal server pada `organization_unit_locations.active_from` dan menambahkan constraint anti-overlap. Aplikasi wajib mengirim tanggal efektif eksplisit untuk setiap lokasi Divisi & Unit.

Migration `022` memisahkan cuti dari `employees.employment_status`, menormalkan status lama menjadi aktif dengan audit, menambahkan permission modul, lifecycle pembatalan, kategori lampiran privat, entitlement tahunan, dan ledger saldo cuti. Jalankan migration ini sebelum membuka menu Cuti & Izin.

Migration `023` mengeraskan kompatibilitas data cuti lama dan mengizinkan keputusan oleh Superadmin berizin tanpa mengubah kewenangan Pimpinan. Migration ini idempotent terhadap constraint keputusan hasil migration `022`.

Migration `024` mengubah jatah tahunan, durasi pencatatan, dan transaksi saldo cuti/izin menjadi bilangan bulat. Migration berhenti bila menemukan data pecahan agar saldo tidak dibulatkan secara diam-diam.

Migration `025` menambahkan metadata penonaktifan dan purge byte pada `stored_files`, antrean `file_cleanup_runs`, hasil per file `file_cleanup_items`, serta permission `storage_maintenance.manage` khusus Superadmin. Jalankan worker terpisah dengan `npm run worker:file-cleanup`; satu organisasi hanya dapat memiliki satu pemeriksaan atau pembersihan aktif.

Migration `026` menambahkan partial index audit untuk filter **Ditambahkan oleh** pada Daftar Data Pegawai. Filter memakai audit `employee.create` agar pencatat awal tidak dapat berubah ketika profil pegawai diedit.

Migration `030` mengganti hubungan keluarga ambigu dengan kode eksplisit untuk Istri, Suami, Ayah, Ibu, Kakek, Nenek, dan hubungan lain. Data `spouse` dikonversi memakai bukti kontak darurat lebih dahulu lalu gender pegawai; data `parent` dikonversi dari kode hari lahir NIK. Migration berhenti dan rollback bila menemukan bukti konflik atau data yang tidak dapat dipetakan. Jalankan migration ini sebelum deploy aplikasi yang memakai pilihan hubungan baru.

Migration `029` mengganti enum tindakan disiplin dengan master sanksi per organisasi, melakukan
backfill snapshot kebijakan pada seluruh tindakan lama, menambah status `superseded`, dan menambah
permission Pengaturan Sanksi. Terapkan migration ini sebelum membuka menu Pengaturan Organisasi →
Pengaturan Sanksi. Jadwalkan `npm run disciplinary-actions:expire` minimal sekali sehari; query tetap
memeriksa tanggal akhir sehingga keterlambatan worker tidak membuat tindakan kedaluwarsa dihitung aktif.

# Kebijakan pensiun organisasi — 027

Jalankan `npm run db:migrate -- database/migrations/20260914_027_organization_retirement_policy.sql` pada database yang sudah berjalan sebelum deploy aplikasi. Migration menambah pengaturan per organisasi dan permission baca/kelola, serta backfill usia 58 tahun untuk organisasi lama. Database baru memakai snapshot `sitou_schema_v3.sql`. Perubahan usia berikutnya hanya melalui Pengaturan Organisasi → Kebijakan Pensiun, dengan alasan dan audit.

Migration `031` memusatkan lifecycle file dengan status `draft|active|deleted|purged`, slot draft unik, versi dokumen kontrak/penempatan, dan dukungan scanner untuk byte tanpa metadata. Jalankan setelah memastikan backup database/direktori upload dan `UPLOAD_ROOT` aplikasi-worker sama. Rekonsiliasi awal wajib mode laporan; jangan aktifkan cleanup bila masih ada metadata aktif dengan byte hilang. Terapkan dengan `npm run db:migrate -- database/migrations/20260921_031_centralized_file_lifecycle.sql` sebelum deploy endpoint multipart baru.

Migration `032` menambahkan status antivirus, antrean purge byte pascacommit, dan rate limit PostgreSQL. Backup database dan `UPLOAD_ROOT`, pastikan migration `031` sudah tercatat, lalu jalankan `npm run db:migrate -- database/migrations/20260922_032_production_security_hardening.sql`. Deploy aplikasi dan worker baru dalam satu maintenance window setelah ClamAV tersedia.

Migration `033` menambahkan permission `employees.export_sensitive` hanya untuk Superadmin dan HRD. Jalankan `npm run db:migrate -- database/migrations/20260924_033_employee_sensitive_export.sql` sebelum mengaktifkan tombol Export pada menu Data Pegawai.

Migration `034` memindahkan seluruh nomor pada anggota keluarga ke kontak darurat. Kontak darurat yang cocok berdasarkan nama atau nomor selalu dipertahankan, kontak baru hanya dibuat bila belum ada kecocokan, dan kontak tunggal tanpa pilihan utama otomatis menjadi kontak utama. Migration berhenti dan rollback bila satu nomor atau nama sumber menunjuk beberapa data yang ambigu. Jalankan sebelum deploy aplikasi yang memusatkan nomor pada bagian Kontak Darurat.

Migration `035` mengulangi sinkronisasi dan preflight migration `034`, lalu menghapus kolom `employee_dependents.phone` serta `employee_dependents.is_emergency_contact`. Jalankan dalam maintenance singkat setelah aplikasi baru terverifikasi dan tidak lagi menulis kedua kolom tersebut.

Migration `036` memisahkan arsip resmi dan karantina dari file terhapus, menambahkan
karantina tujuh hari untuk byte tanpa metadata atau file berbahaya, membatalkan purge
dokumen histori resmi, dan menyimpan hasil antivirus pada pemeriksaan penyimpanan.
Jalankan setelah backup PostgreSQL serta `UPLOAD_ROOT`, lalu deploy web dan worker dalam
maintenance window yang sama.

Migration `037` menambahkan aturan kondisional pendidikan **Tidak/Belum Pernah Sekolah**
dan **Tidak/Belum Tamat SD**. Kedua pilihan tidak memakai institusi, jurusan, tahun
kelulusan, atau ijazah dan otomatis menjadi pendidikan tertinggi. Constraint dibuat
`NOT VALID` agar tidak mengubah data lama, tetapi langsung melindungi insert serta update
baru. Terapkan sebelum deploy form dan validasi pendidikan baru.

Migration `040` menambahkan status backup `ready_with_warnings`, jumlah temuan, dan tabel
`system_backup_file_issues`. Terapkan setelah `038` dan `039`, sebelum deploy web dan
worker backup yang mengizinkan paket dengan file hilang/berbeda. Temuan tetap tersedia
setelah paket terenkripsi dihapus manual atau kedaluwarsa pada versi lama.

Migration `041` menambahkan `system_backup_artifacts` untuk ZIP database dan ZIP semua
file yang berasal dari snapshot backup yang sama. Terapkan setelah `040` sebelum deploy
web dan worker backup. ZIP gagal dapat dicoba ulang dengan kata sandi paket utama.

Migration `042` mengubah retensi backup siap menjadi manual. `expires_at` dibersihkan
untuk backup yang masih siap, sedangkan riwayat yang sudah `expired` tidak dibangkitkan
kembali. Status `deleted` dan identitas Superadmin penghapus disimpan; audit dan temuan
tetap ada. Terapkan sebelum deploy web, worker backup, dan worker pemeliharaan versi baru.

Migration `043` menambahkan progres tahap dan jumlah terproses pada pekerjaan backup
serta kedua ZIP tambahan. Terapkan setelah `042` sebelum deploy web dan worker backup
yang menampilkan progres; metadata ini tidak berisi nama atau path file privat.

Migration `044` menambahkan snapshot `system_backup_jobs.time_zone`. Pekerjaan lama tetap UTC; permintaan baru menyimpan `BACKUP_TIME_ZONE` (default Asia/Makassar). Terapkan sebelum deploy web dan worker zona waktu backup.

Migration `045` menyediakan modul/paket akses per membership organisasi dan gudang
minimal Inventaris. Terapkan satu kali setelah `044`, sebelum deploy web baru,
melalui prosedur migration environment terkait. Tidak mengaktifkan modul atau
memberi paket kepada akun lama. Schema bootstrap telah menyertakan tabel dan seed.
Setelah penerapan, Superadmin memakai aksi Modul organisasi untuk aktivasi,
menyiapkan gudang, lalu HRD memberikan paket pada akun Pegawai uji. Uji migration
upgrade serta bootstrap penuh dijalankan oleh `npm run test:inventory:http` di
database terpisah; jangan menjalankan SQL schema bootstrap untuk memperbarui VPS.

Migration `046` mempertahankan penanda kunci lokasi gudang setelah pernah digunakan
dalam scope paket, termasuk jika cakupan kemudian diubah atau dicabut. Terapkan
setelah `045` sebelum deploy web; tidak mengubah saldo atau membentuk transaksi stok.

Migration 047–048 melengkapi katalog organisasi: kategori, satuan dasar, barang,
foto privat opsional, serta konfigurasi barang/minimum per gudang. Terapkan setelah
046 sebelum web baru. Tidak menambah saldo atau transaksi stok. Permission baru
masuk ke akses Pembaca/Pengelola sesuai tindakan; katalog bersama hanya ditulis
oleh pengelola all. Uji upgrade/bootstrap dan HTTP dengan test:inventory:http.

## 049 — Tingkat akses Inventaris

Jalankan 20261009_049_inventory_access_levels.sql setelah 048 sebelum deploy web.
Migration mengubah label katalog akses Lihat Saja dan mencabut master.read dari
paket reader; grant tetap tersimpan. Bootstrap sitou_schema_v3.sql sudah memuat
perubahan yang sama. Pengelola selected kini dapat mengelola katalog bersama;
pembuatan gudang tetap all. Uji script test:inventory:http pada database terpisah.

## 050 — Master Inventaris terpisah

Terapkan 20261009_050_inventory_master_access.sql setelah 049 dan sebelum web baru.
Migration menambah inventory_master serta CHECK cakupan organisasi, memindahkan
permission master dari inventory_manager tanpa memberikan grant baru otomatis.
Akun manager lama menjadi Pengelola Gudang dan kehilangan menu/aksi master sampai
master diberikan secara eksplisit. Bootstrap sitou_schema_v3.sql mencerminkan ini.
Uji upgrade/bootstrap, tiga kombinasi akses, scope, delegasi HRD, dan pencabutan
melalui npm run test:inventory:http pada database sementara sebelum penerapan.

## 051 — Hak akses menu HRIS

Terapkan 20261009_051_hris_menu_access.sql setelah 050 sebelum web baru. Tambahan
policy admin tunggal, katalog 14 submenu, grant read/manage dan penanda review
menggunakan composite FK organisasi/membership. Schema bootstrap memuat perubahan
sama. Tidak mengaktifkan konfigurasi atau mengubah hak akun lama melalui migration.
Superadmin menetapkan admin penuh melalui form akun, lalu admin meninjau grant lama.
Uji upgrade/bootstrap, delegasi, version/rollback, session aktif dan lifecycle guard
melalui test:inventory:http pada database terpisah. Lihat docs/rules/api-security.md.

## 052 — Delegasi akun Pegawai dan fitur

20261009_052_hris_account_delegation.sql diterapkan setelah 051 sebelum web baru.
Menambah dua flag default false pada user_hris_access_settings dan CHECK delegasi
memerlukan pengelolaan akun. Tidak memberikan akses otomatis atau mengubah rollout
legacy. Schema bootstrap memuat ALTER yang sama. API hrisAccountAccess memakai
none/manage/manage_and_delegate; omission mempertahankan. Uji upgrade/bootstrap,
CRUD vs delegasi, scope, rollback/audit/session aktif melalui test:inventory:http
pada database terpisah. npm run db:migrate adalah runner khusus development;
produksi memakai prosedur migration lingkungan yang berlaku.

## 053 — Hak HRD lama menjadi pilihan eksplisit

Terapkan `20261010_053_hris_explicit_legacy_access.sql` setelah 052, sebelum deploy
web baru. Migration ini memberi semua 14 grant HRIS dan kedua kewenangan Akun &
Akses kepada akun HRD lama yang sebelumnya masih memakai fallback penuh. Akun yang
sudah mempunyai `user_hris_access_settings` tidak diubah. Setelah upgrade, edit
hak tiap akun melalui dashboard untuk mengurangi akses; kode baru tidak membaca
fallback lama. Jalankan saat layanan SITOU berhenti agar perubahan akun tidak
bertabrakan dengan backfill, lalu jalankan `npm run db:check`.

## 056 — Draft Transaksi Barang

Jalankan setelah 054 dan 055. Migration menambahkan langkah dan masa berlaku draft
Transaksi Barang, penanda draft yang dibuang, serta referensi lampiran privat draft.
Draft Pegawai tidak berubah. Setelah migrasi, deploy API dan UI dalam satu rilis;
uji melanjutkan draft, unggah/hapus lampiran, posting, dan pembersihan draft
kedaluwarsa. Jalankan `npm run inventory-drafts:expire` secara terjadwal seperti
`employee-drafts:expire`. Draft tidak mengubah saldo stok.

Migration `059` menambahkan dua permission baca pribadi dashboard Pegawai: cuti/izin/saldo dan ringkasan sanksi resmi. Hanya role employee menerima grant, tidak ada grant administrasi/approval/file. Seed idempotent dan bootstrap sudah memuat kondisi akhir. Diuji pada database kosong serta diterapkan pada development dalam perubahan ini.

## 060 — Aturan cuti berdasarkan jenis kelamin

Terapkan `20261018_060_leave_type_gender_eligibility.sql` sebelum memakai kode
aturan cuti terbaru. Kolom `leave_types.eligible_gender` menerima `all`, `male`,
atau `female`; aturan lama otomatis bernilai `all`. Pemeriksaan berlaku pada
pilihan dan penyimpanan cuti/izin baru serta saldo aktif, tanpa mengubah histori.
Migration ini tidak boleh diulang jika kolom tersebut sudah tersedia.

## 061 — Admin HRD penuh opsional

Terapkan `20261018_061_optional_full_hris_admin.sql` pada database berjalan
sebelum kode pencabutan tanpa pengganti digunakan. Constraint yang mewajibkan
`primary_membership_id` ketika kebijakan HRIS aktif dihapus. Nilai NULL berarti
belum ada admin penuh, bukan HRIS nonaktif; grant HRIS eksplisit tetap berlaku.
Bootstrap `sitou_schema_v3.sql` mencerminkan constraint akhir.

## 062 — Ringkasan Pribadi HRD dan Pimpinan

Terapkan `20261018_062_dashboard_personal_access.sql` sebelum submenu Ringkasan Pribadi digunakan HRD/Pimpinan. Migration idempotent ini memberi enam grant baca `*_self` kepada kedua role tanpa menambah tabel/kolom atau izin administrasi. Service tetap mengunci organisasi dan pemilik profil dari sesi.

### Pemeriksaan setelah pull pada development

Runner `apply-development-migration.mjs` menjalankan satu file dalam transaksi,
tetapi belum menyimpan tabel riwayat migration. Periksa kondisi schema/grant
sebelum menjalankan file; jangan mengulang semua migration secara membabi buta.
Untuk 060 periksa kolom dan constraint `eligible_gender`, untuk 061 pastikan
constraint `organization_hris_access_policies_check` sudah tidak ada, dan untuk
062 periksa enam grant pribadi pada masing-masing role HRD/Pimpinan.
Jalankan `npm run db:check` dan `npm run db:verify-bootstrap` setelah upgrade.

- 063: hubungan penggantian sanksi untuk pemulihan terkonfirmasi dan penghapusan logis kasus tanpa tindakan. Backfill hanya dari audit yang terbukti; pencabutan lama tidak diperbaiki otomatis. Lihat docs/rules/product.md.

- 064: counter atomik nomor kasus per organisasi/tahun pencatatan, backfill dari
  nomor tertinggi termasuk kasus terhapus, serta index urutan histori pegawai.
  Jalankan setelah 063; tidak mengubah nomor lama atau status sanksi.

## 065 — Sesi SITOU Mobile

`20261027_065_mobile_auth_sessions.sql` menambah tabel sesi bearer opaque terpisah dari cookie web, dengan hash token, expiry maksimal tujuh hari dan FK organisasi/profil/membership. Jalankan pada database existing setelah migration sebelumnya; tidak mengganti akun atau password. Bootstrap final sudah memuat struktur yang sama. Verifikasi `npm run db:verify-bootstrap`; pemeliharaan `npm run auth:mobile-sessions:prune`. Kontrak/rollout: `docs/mobile-api.md`. Tidak diterapkan otomatis ke VPS.

## 066 — Jadwal fleksibel

20261028_066_work_schedule_foundation.sql sesudah 065 menghapus code hanya pada shift/pola; menambah revisi, kalender, detail sesi, exception, version/idempotency dan tiga menu HRIS. Preflight nama/periode/dependency wajib; tanpa CASCADE atau grant delegasi otomatis. Bootstrap disinkronkan. Runner development tidak mencatat ledger: cek work_schedule_sessions dan jangan ulang migration. Panduan rollback/rollout: docs/work-schedules.md. Tidak diterapkan ke VPS otomatis.

## 067 — Kelompok pilihan shift

20261029_067_work_schedule_shift_groups.sql sesudah 066 menambahkan work_schedule_groups dan work_schedule_group_items untuk kelompok bernama serta pilihan shift yang masing-masing memakai pola/shift existing. Tidak mengubah penetapan, tidak menyimpulkan kelompok dari nama, tidak memberi grant dan tidak mengonversi jadwal lama. Bootstrap final memuat DDL yang sama.

Periksa kedua tabel sebelum menjalankan. Runner development belum memiliki ledger. Jika keduanya belum ada dan fondasi 066 lengkap, jalankan npm run db:migrate -- database/migrations/20261029_067_work_schedule_shift_groups.sql lalu npm run db:verify-bootstrap. Jangan mengulang 063–066. Kondisi hanya satu tabel tersedia harus diperiksa sebagai upgrade belum lengkap. Urutan rollout, risiko histori dan rollback ada di docs/work-schedules.md. Penerapan development lokal dicatat di changelog, bukan bukti penerapan VPS.

## 068 — Aktivasi Fitur Absensi organisasi

20261030_068_attendance_organization_module.sql hanya menambahkan katalog attendance / Absensi pada access_modules. Tidak menambah tabel/kolom, menyalin paket Inventaris, memberi grant atau mengaktifkan organisasi. Tidak mengubah jadwal dan histori. Bootstrap final memuat seed yang sama. Keberadaan struktur 067 tetap diperiksa sebelum rollout kode jadwal.

Pada database existing lengkap 067, periksa katalog attendance. Jika belum ada, jalankan npm run db:migrate -- database/migrations/20261030_068_attendance_organization_module.sql, lalu npm run db:check dan npm run db:verify-bootstrap. Jangan ulang 063–067. Runner belum memiliki ledger. Seed migration ini aman terhadap konflik kode tetapi bukan alasan menjalankan ulang migration lain. Sesudahnya Superadmin menentukan aktivasi melalui Organisasi → Fitur organisasi, organisasi lama juga default nonaktif. Tidak dijalankan otomatis ke VPS. Uji upgrade tanpa perubahan grant/histori dan bootstrap baru harus menghasilkan katalog yang sama. Rollback aplikasi tidak menghapus data jadwal atau grant, penonaktifan fitur cukup memakai kontrol resmi sebelum tindakan pemulihan berizin.

Migration 070 menambah kepemilikan file platform terbatas untuk PDF SKB, antrean holiday_pdf_imports, referensi/peninjauan PDF pada revisi katalog, dukungan temuan backup platform serta penyelarasan index cleanup. Terapkan setelah 069 sebelum memakai upload PDF. Instalasi executable/worker dan prosedur VPS: scripts/README.md.

- 20261102_071_safe_holiday_deletion.sql: bukti penggunaan permanen, receipt penghapusan, antrean pembersihan PDF dan trigger pengaman.
- 20261102_072_holiday_usage_audit_backfill.sql: koreksi backfill versi audit kalender legacy (hasil save hanya id, versi sebelumnya pada input). Jalankan setelah 071. Keduanya diterapkan pada development; upgrade existing memakai migration berurutan, bukan bootstrap ulang.

### 073 — Revisi definisi jadwal

20261103_073_work_schedule_definition_revisions.sql menambah versi definisi append-only dengan FK organisasi/pola/kalender, index unik pola–tanggal dan trigger pemakaian kalender. Tidak mengubah data operasional existing; baseline dibuat saat revisi pertama. Terapkan setelah 072, sinkron dengan bootstrap. Development: npm run db:migrate -- database/migrations/20261103_073_work_schedule_definition_revisions.sql. Tidak untuk mengulang bootstrap pada database berisi data.

### 074 — Acuan revisi katalog hari libur

`20261104_074_holiday_catalog_revision_base.sql` menambahkan kolom nullable `revision_of_id` tanpa mengubah katalog atau kalender lama. Terapkan sesudah 073 dan sebelum kode yang membaca kolom baru. Gunakan `npm run db:migrate -- database/migrations/20261104_074_holiday_catalog_revision_base.sql` untuk database development yang belum memiliki kolom tersebut. Jangan mengulang migration atau bootstrap pada database existing.


## 075 — Akses Titik Absensi

Jalankan 20261104_075_attendance_point_access.sql sesudah 074. Menambah revoked_at nullable dan katalog menu HRIS. Bootstrap telah disinkronkan. Panduan ada di docs/work-schedules.md.

### Migration 078 — Penyedia peta absensi

Tambahkan pilihan peta pada organisasi dengan default OpenStreetMap. Terapkan setelah 077 sebelum rilis dashboard dan API baru.

### Migration 077 — Absensi mobile per sesi

Terapkan setelah 076. Menautkan event ke sesi kerja dan menambah catatan serta hash receipt. Event lama tetap bisa dibaca. Rilis API bersama skema baru. Lihat `docs/mobile-api.md`.

### Migration 076 — Lokasi tanpa kode

Menghapus `locations.code` setelah migration 075. ID dan relasi lokasi tetap. Terapkan bersama rilis web yang sudah memakai ID. Template impor Pegawai baru memakai versi 3. Hentikan penulisan saat pergantian rilis dan siapkan backup sebelum migration karena nilai kode lama dihapus.

### 079 — bukti dan rekap absensi

20261105_079_attendance_reporting_foundation.sql menambah metrik waktu terstruktur, snapshot titik/zona waktu, constraint komposit serta metrik rekap sesi. Jalankan melalui runner existing setelah 078. Tidak mengubah event lama dan tidak membuat bukti historis perkiraan. Rekap ulang opsional melalui scripts/rebuild-attendance-summaries.mjs; baca docs/mobile-api.md untuk dry-run, batas batch dan pemilihan ENV_FILE. Jalur upgrade dan bootstrap dibandingkan oleh db:verify-bootstrap.
### 080 — Absen pada hari libur

Jalankan `npm run db:migrate -- database/migrations/20261105_080_holiday_attendance.sql` pada database development yang sudah menerapkan 079. Migration menambah kebijakan per jadwal, bukti bekerja saat libur, serta metrik rekap yang membedakan nilai nol dari penilaian yang tidak berlaku. Lihat [kontrak absensi mobile](../../docs/mobile-api.md#absensi-mobile-sitou).

Migration 081 menambah nomor pasangan untuk sesi tambahan, context bukti di luar jadwal dan constraint alasan pada attendance_events. Jalankan npm run db:migrate -- database/migrations/20261110_081_outside_schedule_attendance.sql pada development sesudah 080, lalu npm run db:verify-bootstrap. Urutan penerapan adalah migration, backend, kemudian APK dengan header versi 3. [Kontrak absensi](../../docs/mobile-api.md#absen-di-luar-jadwal).

Migration 082 menambahkan entri katalog Pemeriksaan selfie. Terapkan setelah 081 melalui `npm run db:migrate -- database/migrations/20261111_082_attendance_selfie_check.sql` pada development, lalu jalankan `npm run db:verify-bootstrap`. Urutan rilis adalah migration, backend, aplikasi v4, lalu pengaktifan per organisasi setelah verifikasi perangkat.
