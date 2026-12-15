# Rencana modul Keuangan SITOU

Status **fondasi skema Data Master dan menu Bagan Akun tersedia**. RKA, Rekening Bank, dan transaksi masih dalam tahap rancangan aplikasi.

## Fondasi database Data Master Keuangan

Migration [092](../database/migrations/20261214_092_finance_master_foundation.sql) menyiapkan tiga master di bawah Data Master → Keuangan. Data dan lampiran mengikuti batas organisasi. Pelaku perubahan ditentukan dari sesi server.

| Menu | Struktur |
| --- | --- |
| **Bagan Akun** | `finance_accounts` menyimpan nomor sebagai teks, kategori, kelompok/pencatatan, induk, status, dan pelaku. Nomor unik per organisasi. Struktur bertingkat menolak induk lintas organisasi dan siklus. Akun yang sudah dirujuk dipertahankan melalui penonaktifan. |
| **Rekening Bank** | `finance_bank_accounts` menyimpan rekening fisik dan merujuk akun pencatatan bertipe bank pada organisasi yang sama. Beberapa rekening dapat merujuk akun yang sama. Kelola nomor rekening melalui layanan berizin dan tampilkan versi tersamarkan pada daftar. |
| **RKA** | `finance_rka_revisions`, `finance_rka_positions`, dan `finance_rka_monthly_amounts` menyimpan versi tahunan, pos, dan nominal per bulan dengan tipe desimal. Simpan nilai tahunan sumber untuk pemeriksaan. Total rencana dihitung dari alokasi. Bulan kosong tidak menjadi nol otomatis. |

Untuk organisasi ini, impor master memakai bagan akun lengkap. Impor RKA mencocokkan kode, mempertahankan uraian pos dari RKA, dan meminta konfirmasi untuk perbedaan nama yang bermakna. Subtotal tidak diimpor sebagai pos tambahan. Rekening fisik serta saldo awal memerlukan konfirmasi tersendiri. Kolom Total pada bagan akun tidak diimpor menjadi saldo.

Salin versi aktif ke draf untuk revisi dan pertahankan `position_key` pada pos yang sama. Pos tambahan memperoleh UUID baru. Alasan tersimpan pada revisi dan dapat dirinci per pos. Simpan penerbit dan waktu aktivasi supaya tampilan riwayat dapat menjelaskan penambahan, perubahan, atau pengeluaran pos. Aktivasi menggantikan versi lama dalam transaksi yang sama. Draf boleh dibuang dalam transaksi yang menghapus alokasi, pos, lalu header. Versi yang pernah aktif dan rincian versinya tidak dapat diubah atau dihapus. Sebelum membuka layanan unggah, daftarkan kategori, izin dan retensi bukti sumber privat pada penyimpanan SITOU. Antrean pembacaan, pratinjau impor, rekonsiliasi dan saldo awal mengikuti tahap layanan masing-masing.

### Bagan Akun

Admin SITOU mengatur satu sakelar **Keuangan** melalui Kelola fitur. Saat modul aktif, Admin SITOU dapat mengelola fitur Keuangan yang tersedia pada organisasi yang dipilih tanpa paket akun. Aktivasi modul tidak otomatis memberikan izin kepada akun organisasi. HRD yang memiliki delegasi akses fitur dan cakupan seluruh lokasi menentukan akun Pegawai dan paketnya melalui Akun Organisasi → Tambahkan fitur → Keuangan. Lihat [aturan delegasi paket](rules/api-security.md#penyatuan-fitur-dan-delegasi-akun-pegawai).

Paket **Akses Penuh Keuangan**, **Kelola Data Master Keuangan**, dan **Lihat Data Master Keuangan** memiliki cakupan seluruh organisasi. Saat ini ringkasannya masing-masing **Kelola**, **Kelola**, dan **Lihat saja** untuk Bagan Akun. Kode paket lama tetap berlaku. Paket penuh menyimpan cakupan lewat pemetaan izin eksplisit yang tidak diperluas setelah dirilis. Menu baru mengikuti aktivasi Keuangan dan menyediakan izin API serta paket sesuai cakupannya. Untuk paket penuh dengan cakupan baru, rilis versi baru dan minta HRD meninjau izin akun yang sudah ada. Izin yang dicabut tetap tercatat dalam audit. Modul nonaktif menutup akses efektif dan penambahan izin baru, dengan izin lama tetap dapat dicabut.

Impor menerima satu `.xlsx` maksimal 2 MB dan 300 baris akun. Pembacaan memakai kolom `NomorAkun`, `NamaAkun`, dan kategori jika tersedia. Indentasi nama mengusulkan pohon akun. Konfirmasi dan koreksi sebelum simpan. Kolom `Total`, `Deskripsi`, dan pajak dari ekspor akun tidak menjadi data master karena workbook dapat memuat saldo atau keterangan rekening. Kelompok Kas & Bank tidak otomatis menentukan rekening fisik atau jenis kas/bank pada akun pencatatan. Pratinjau tidak menulis data, file sementara dibersihkan, dan impor disimpan dalam satu transaksi dengan audit per akun.

Impor melewati akun yang identik dan menghentikan seluruh batch bila ada kode dengan isi berbeda, induk tidak valid, atau siklus. Edit akun memakai versi terakhir. Akun yang dirujuk tetap tersedia pada histori dan dapat dinonaktifkan. Penghapusan fisik hanya untuk akun tanpa subakun atau referensi.

## Tujuan dan cakupan

Modul Keuangan memantau Rencana Kerja dan Anggaran (RKA), pengeluaran, penerimaan, serta saldo kas dan bank per organisasi. Divisi menyiapkan memo di luar SITOU. Keuangan memeriksa permintaan terhadap RKA di SITOU sebelum permintaan masuk alur persetujuan. Persetujuan berjenjang dan pembayaran berjalan di luar SITOU. Keuangan baru mencatat pengeluaran setelah persetujuan akhir selesai dan dana benar-benar keluar. SITOU menyimpan hasil pemeriksaan serta mencatat bukti, pembebanan anggaran, dan mutasi kas atau bank.

Rekening atau kas menjelaskan asal atau tujuan uang. Bagan Akun (Chart of Accounts atau COA) mengatur klasifikasi transaksi. Pos RKA menjelaskan anggaran yang dipakai atau target yang direalisasikan. Pemilihan pos RKA mengisi nomor akun terkait.

## RKA tahunan dan alokasi bulanan

Contoh sumber adalah workbook **RKA 2027 per 9 desember 2026.xlsx**, lembar **ANGGARAN LABA RUGI**, dengan nilai dalam IDR. Workbook asli menjadi bahan pemetaan awal dan tidak disalin ke repositori.

| Kolom sumber | Pemakaian |
| --- | --- |
| B — Nomor akun | Kode COA sebagai teks agar format seperti `5-112` tetap utuh. |
| C — Divisi | Pemetaan ke divisi SITOU jika tercantum. Tampilkan pilihan cakupan organisasi jika sesuai dengan isi pos dan dikonfirmasi Keuangan. |
| D — Uraian | Nama akun, rincian pos, atau judul kelompok sesuai jenis baris. |
| E–P — Januari sampai Desember | Alokasi bulanan. Baca isi workbook meskipun kolom disembunyikan. Kolom Divisi juga tersembunyi pada workbook contoh. |
| R — RKA 2027 | Anggaran tahunan untuk pos pengeluaran atau target tahunan untuk pos pendapatan. Pilih kolom berdasarkan tahun yang sedang diimpor. |

Akun dapat berdiri sendiri atau memiliki rincian di baris bawah tanpa kode akun berulang. Misalnya, **5-112 Beban Lembur** menjumlahkan beberapa rincian. Tinjau hubungan induk dan rincian di pratinjau. Jadikan pos langsung atau rincian sebagai pilihan transaksi. Gunakan subtotal dan total untuk pemeriksaan agar anggaran akun induk dan rincian tidak terhitung dua kali. Nilai formula yang sudah tersimpan dapat dibaca dari Excel. Tandai rumus tanpa hasil angka, nilai kosong, dan pembacaan gagal untuk diperiksa. Nilai nol tetap diperlakukan sebagai nol. Variasi penulisan divisi dapat disarankan sebagai pasangan, lalu dikonfirmasi Keuangan.

Workbook memuat alokasi merata, seperti akun 5-217 dengan Rp7,5 juta per bulan dan Rp90 juta setahun, serta alokasi tidak merata, seperti Beban Legal. Simpan dua belas nilai bulanan dan cocokkan jumlahnya dengan angka tahunan dari sumber. Gunakan presisi uang tetap sesuai kebijakan organisasi. Selisih akibat pembulatan atau rumus perlu terlihat dan dikonfirmasi sebelum aktivasi. Tanda garis pada tampilan, sel kosong, dan rumus tanpa hasil perlu diperiksa sebelum dianggap nol. Pada input manual, hitung total tahunan dari alokasi bulan. Perbandingan antartahun menyusul setelah tersedia data tiap tahun.

Revisi RKA menyimpan alasan, waktu, dan pelaku serta mempertahankan versi sebelumnya. Penambahan pos atau perubahan jumlah anggaran pada RKA yang sudah aktif dilakukan melalui revisi. Simpan berkas sumber secara privat.

## Data Master Keuangan

Kelompok **Keuangan** berada di menu **Data Master**. Menu ini mengelola data dan pengaturan organisasi. Pemeriksaan permintaan dan pencatatan transaksi berada di menu operasional Keuangan.

| Submenu | Form dan fungsi |
| --- | --- |
| **Bagan Akun** | Nomor akun, nama akun, kelompok, jenis akun, akun induk jika ada, dan status. Impor daftar lengkap dari Keuangan, lalu tambah atau ubah melalui form. |
| **RKA** | Tahun anggaran, versi, dokumen sumber, dan daftar pos pendapatan atau pengeluaran. Pada tiap pos pilih COA, isi uraian, pilih divisi atau cakupan organisasi, dan isi alokasi bulan. Tinjau total sebelum mengaktifkan. |
| **Rekening Bank** | Label rekening, nama bank, nama pemilik, nomor rekening, akun bank terkait, dan status. Digunakan sebagai pilihan sumber atau tujuan transaksi. |
| **Kas** | Nama kas dan status. Digunakan untuk sumber atau tujuan transaksi tunai. |

## Aturan yang dipakai pada tahap awal

Tahap awal tidak menyediakan menu Pengaturan keuangan tersendiri. Kelola data dan batas peringatan di **Data Master → Keuangan**. Jika nanti ada aturan yang memang harus berbeda antarorganisasi, tinjau kembali kebutuhan menu pengaturan tersendiri.

### Batas peringatan sisa anggaran

Tentukan **Batas peringatan sisa anggaran** dalam rupiah pada pos RKA yang bisa dipilih untuk transaksi. Jika satu COA dipakai oleh beberapa pos atau divisi, masing-masing pos dapat memiliki batas sendiri. Usulan awal adalah menggunakan satu batas untuk setiap pos dan menerapkannya pada sisa periode yang diperiksa. Kolom dikosongkan jika pos tidak memerlukan peringatan dini. Bila kebutuhan berbeda per bulan sudah diketahui, batas bulan tertentu dapat menjadi pengembangan berikutnya.

Tampilkan anggaran, realisasi tercatat, sisa saat ini, nominal transaksi, dan perkiraan sisa setelah transaksi. Pemeriksaan RKA memakai nominal permintaan. Pratinjau Uang keluar memakai nominal aktual. Tampilkan sisa bulanan dan tahunan agar batas yang terkena jelas. Pakai teks bersama warna: **Cukup** (hijau) ketika di atas batas, **Sisa anggaran menipis** (amber) ketika sisa masih positif dan sama dengan atau kurang dari batas, serta **Anggaran habis** atau **Melebihi anggaran** (merah) ketika sisa nol atau kurang dari nol. Nominal peringatan tidak menjadi nominal minimum transaksi atau persetujuan untuk membayar.

### Dokumen transaksi

Untuk pencatatan final, gunakan lampiran wajib pada form transaksi, dengan opsi satu PDF gabungan. Untuk **Uang keluar**, isi memo atau bukti persetujuan, kuitansi atau bukti pembayaran, dan dokumen pendukung yang berlaku. Untuk **Uang masuk**, isi bukti penerimaan dan dokumen pendukung, termasuk kuitansi setelah tersedia. Pada kasus mutasi yang sudah masuk dan identitas atau kuitansinya belum lengkap, catat fakta penerimaan dari mutasi atau bukti bank, lalu tampilkan status **Dokumen belum lengkap** sampai dilengkapi. Nomor memo, nomor bukti, nominal dan tanggal tetap disimpan sebagai field agar dapat dicari dan dilaporkan.

### Form RKA dan draf

Tawarkan tiga cara mengisi dengan alur **Data RKA → Isi atau periksa pos → Tinjau → Aktifkan**.

- **Isi manual.** Mulai dengan satu pos. Pilih COA, isi uraian dan divisi atau cakupan organisasi, lalu pilih bulan dan masukkan nominal. Gunakan **Tambah bulan** untuk alokasi pada pos yang sama dan **Tambah pos** untuk baris baru. Ringkasan pos menampilkan COA, uraian, divisi dan total. Rincian bulan dapat dibuka saat diperlukan. Pada ponsel gunakan kartu pos yang dapat dibuka, dengan daftar bulan vertikal.
- **Impor Excel.** Baca langsung tahun, nomor akun, divisi, uraian, Januari–Desember, serta total tahun berjalan. Pratinjau menampilkan baris sumber, pemetaan COA dan divisi, hubungan induk–rincian, serta perbedaan total. Untuk format berbeda, sediakan pemetaan kolom atau template SITOU. COA yang belum dikenal ditinjau melalui Data Master sebelum aktivasi.
- **Baca PDF.** Ambil teks langsung dari PDF yang memiliki lapisan teks. Gunakan OCR untuk PDF hasil pindai. Hasil masuk sebagai isi draf yang bisa dikoreksi. Tampilkan rujukan halaman dan tandai angka atau kolom yang meragukan, terutama jika tabel lebar atau bulan bergeser. Berkas dengan bulan yang tidak tercetak perlu dilengkapi dari Excel atau dokumen sumber yang menampilkan kolom tersebut. Hasil bacaan memerlukan peninjauan sebelum aktivasi.

Simpan draf di server dengan pola checkpoint seperti [Wizard dan Draft Pegawai](rules/product.md#wizard-dan-draft-pegawai). Simpan saat **Lanjut**, **Kembali**, atau **Simpan draf dan tutup**. Buka kembali dari **Lanjutkan draf** setelah refresh atau login ulang. Simpan hasil pembacaan dan lampiran draf secara privat. Perubahan sejak checkpoint terakhir perlu mendapat kesempatan disimpan sebelum meninggalkan form. Masa simpan draf Keuangan ditentukan saat implementasi.

**Nomor permintaan** dicatat di Pemeriksaan RKA dan Uang keluar. Baris RKA memakai **Nomor akun (COA)**, uraian pos, divisi, tahun, bulan, dan nominal anggaran.

## Menu dan form

| Menu | Tampilan dan tindakan | Data yang diisi |
| --- | --- | --- |
| **Ringkasan keuangan** | Saldo kas dan bank, uang masuk dan keluar, serta penerimaan yang perlu ditindaklanjuti. | Periode dan rekening jika diperlukan. |
| **Pemeriksaan RKA** | Catat permintaan yang diterima. Periksa apakah ada pos yang sesuai dan apakah sisa anggarannya cukup. Pilih permintaan yang dapat diteruskan dan ekspor daftarnya untuk persetujuan di luar SITOU. | Nomor dan tanggal memo, divisi, uraian, nominal permintaan, tahun anggaran, calon akun COA atau pos RKA, dan dokumen pendukung jika diperlukan. Catat hasil dan alasan pemeriksaan. |
| **Uang keluar** | Catat pengeluaran yang sudah disetujui dan dicairkan. Lihat riwayat pencairan dan filter pembebanan RKA. | Nomor memo atau permohonan, divisi, uraian, tanggal dan bukti persetujuan akhir, tanggal pencairan, rekening atau kas sumber, metode, nominal aktual, referensi dan bukti pembayaran, COA, serta pembebanan RKA. Sertakan lampiran PDF saat pencatatan final. |
| **Uang masuk** | Catat penerimaan dan buka tampilan **Perlu ditindaklanjuti**. Lengkapi identitas dan kuitansi pada transaksi yang sama. | Tanggal, rekening atau kas, nominal, referensi, dan uraian mutasi. Jika diketahui, isi pembayar, tujuan, divisi, serta COA. Untuk kuitansi, isi nomor, tanggal kuitansi, tanggal diterima Keuangan, dan lampiran. |
| **Kas dan bank** | Lihat mutasi dan saldo, catat saldo awal dan transfer internal, lalu bandingkan saldo tercatat dengan rekening koran. | Saldo awal memakai rekening, tanggal mulai, nominal dan bukti. Transfer internal memakai rekening asal/tujuan, tanggal, nominal dan referensi. |
| **Laporan keuangan** | Lihat dan ekspor mutasi, saldo, realisasi, dan penerimaan belum lengkap. | Filter periode, rekening, divisi, COA atau status sesuai laporan. |

## Pemeriksaan RKA sebelum persetujuan

Tampilkan anggaran pos, realisasi pengeluaran yang sudah dicatat, sisa anggaran berdasarkan realisasi, nominal permintaan, dan perkiraan sisa jika permintaan dibayar. Gunakan hasil **Sesuai RKA**, **Sisa anggaran tidak cukup**, atau **Pos tidak ada di RKA**. Hasil pemeriksaan mencatat waktu, petugas, pos dan versi RKA yang diperiksa, serta catatan pemeriksa. Pada satu daftar, jumlahkan permintaan yang memakai pos yang sama agar dua permintaan yang masing-masing cukup tidak keliru dianggap cukup jika diajukan bersama.

Usulan awal: daftar untuk persetujuan berisi permintaan **Sesuai RKA**. Permintaan bermasalah dapat diperiksa kembali setelah dibetulkan. Permintaan tanpa pos RKA tetap berstatus **Pos tidak ada di RKA** dan tidak masuk daftar yang siap diteruskan pada tahap awal. Pemeriksaan dan ekspor daftar tidak mengubah saldo kas atau realisasi. Jika diperlukan, pemantauan nominal dari daftar lain yang masih diproses dapat dikembangkan terpisah. Versi awal menunjukkan sisa berdasarkan realisasi yang sudah tercatat.

Pada saat mencatat uang keluar, pilih hasil pemeriksaan yang terkait agar nomor memo, divisi, uraian dan calon pos dapat terisi. Catat nominal dan pembebanan aktual sesuai dokumen final. Jika dari lima permintaan hanya tiga yang disetujui dan cair, hanya tiga yang dicatat di **Uang keluar**. Simpan hubungan dengan pemeriksaan agar perbedaan antara nominal permintaan dan pencairan dapat ditelusuri.

Pilih tahun dan bulan rencana pencairan. Tampilkan sisa bulanan dan tahunan. Peringatan mengikuti batas yang ditetapkan pada pos RKA. Aturan penggunaan sisa bulan sebelumnya atau alokasi bulan mendatang perlu disepakati dengan Keuangan. Jika pencairan bergeser bulan, periksa kembali periode pembebanan yang berlaku dengan tetap menyimpan tanggal pembayaran sebenarnya.

## Alur uang keluar

```mermaid
flowchart TD
    P["Keuangan menerima memo dari divisi"] --> Q["Periksa pos dan sisa anggaran di SITOU"]
    Q --> R["Pilih permintaan dan ekspor daftar untuk persetujuan"]
    R --> A["Persetujuan berjenjang dan pembayaran di luar SITOU"]
    A --> B["Persetujuan akhir selesai dan dana dicairkan"]
    B --> C["Catat nominal aktual, rekening, COA, dan bukti di SITOU"]
    C --> D{"Dasar pembebanan anggaran"}
    D -->|Pos sah| E["Pilih pos dan catat realisasi RKA"]
    E --> H["Saldo rekening berkurang satu kali"]
    H --> I["Divisi menggunakan dana dan menyiapkan SPJ"]
    I --> J["Keuangan menerima dan meninjau SPJ pada pencairan yang sama"]
```

Ekspor **Daftar hasil pemeriksaan** disiapkan sebelum persetujuan. Ekspor **Riwayat pencairan** hanya berisi pencairan aktual yang sudah disetujui dan dicatat.

- **Dibebankan ke RKA.** Pilih pos yang sesuai dengan peruntukan dan dasar pembebanannya. Pos dapat berasal dari revisi atau pergeseran anggaran yang sah. Catat rujukan keputusan dan periksa sisa pos saat menyimpan. Hindari pemilihan pos lain semata untuk menutup selisih. Jika posnya sah dan nominal melebihi anggaran, tampilkan selisih **Melebihi anggaran** agar tetap terlihat.
Alur pengeluaran di luar RKA ditunda sampai Keuangan menentukan kebijakannya. Jangan membebankan transaksi ke pos lain semata untuk melanjutkan pencatatan.

Jika organisasi membayar satu memo bertahap, catat setiap bagian setelah benar-benar dibayar dan kaitkan ke nomor memo yang sama. Untuk pembayaran yang dibagi ke beberapa pos, jumlah rincian pembebanan harus sama dengan nominal aktual yang dicatat. Cegah transaksi ganda dengan memeriksa referensi pembayaran pada rekening sumber.

### Form dan pratinjau pengeluaran

Mulai dari permintaan yang sudah diperiksa bila tersedia. Setelah pengguna memilih COA, tampilkan pos RKA yang terkait dengan tahun, bulan, dan divisi yang relevan. Jika ada beberapa pos, pengguna memilih pos yang tepat. Sebelum menyimpan, tampilkan satu pratinjau:

- **Permintaan dan persetujuan** memuat nomor permintaan, uraian, divisi, pihak yang dibayar bila diperlukan, serta tanggal dan referensi persetujuan akhir.
- **Pencairan** memuat tanggal aktual, metode **Transfer** atau **Tunai**, rekening organisasi atau kas sumber, nominal aktual, nomor bukti atau referensi, serta lampiran.
- **Pembebanan** memuat nomor dan nama akun COA, pos, tahun dan bulan anggaran, nominal per pos, serta sisa anggaran dan indikator peringatan. Tampilkan alasan jika pembebanan dikoreksi.

Gunakan **Kembali** untuk koreksi dan **Simpan pengeluaran** untuk mencatat mutasi. Gunakan **Tambah rincian pembebanan** jika satu pembayaran dibagi ke beberapa pos. Satu nomor permintaan dan total pembayaran tetap terlihat di ringkasan.

### Lengkapi SPJ setelah pencairan

Jika pencairan diberikan kepada divisi atau petugas untuk membeli barang atau jasa, tampilkan tindak lanjut **SPJ belum diterima** pada pencairan itu. Divisi terkait melakukan pembelian dan menyiapkan surat pertanggungjawaban (SPJ) beserta bukti pembelian. Keuangan menerima dan mengunggahnya melalui **Lengkapi SPJ** pada catatan pencairan yang sama. Usulan awal: Keuangan mencatat nomor dan tanggal SPJ, tanggal diterima, pihak yang bertanggung jawab, jumlah pembelian, serta PDF SPJ dan bukti. Tampilkan status **SPJ belum diterima**, **Perlu perbaikan**, atau **SPJ lengkap** sesuai peninjauan Keuangan.

Pelengkapan SPJ tidak membuat pengeluaran kedua atau mengurangi saldo lagi. Jika jumlah SPJ berbeda dari dana yang dicairkan, tampilkan selisih untuk ditinjau. Perlakuan sisa dana, kekurangan biaya, dan kapan SPJ wajib masih perlu disepakati dengan Keuangan sebelum diterapkan.

## Alur uang masuk

```mermaid
flowchart TD
    A["Dana terlihat di rekening atau kas"] --> B["Catat penerimaan dari bukti yang tersedia"]
    B --> C["Saldo rekening bertambah"]
    B --> D{"Pembayar dan tujuan diketahui?"}
    D -->|Belum| E["Masuk daftar perlu ditindaklanjuti"]
    E --> F["Divisi terkait memberi konfirmasi"]
    D -->|Sudah| G["Isi pembayar, tujuan, divisi, dan COA"]
    F --> G
    G --> H{"Kuitansi diterima atau tidak diwajibkan?"}
    H -->|Belum| I["Tindak lanjuti kuitansi"]
    I --> J["Tautkan kuitansi ke penerimaan yang sama"]
    H -->|Ya| K["Penerimaan lengkap"]
    J --> K
```

Gunakan dua status terpisah. Identitas pembayaran **Belum diketahui** atau **Sudah diketahui**. Kuitansi **Belum diterima**, **Sudah diterima** atau **Tidak diperlukan** sesuai kebijakan. Saldo rekening mencakup penerimaan yang sudah terjadi. Laporan per COA dan realisasi target menampilkan uang yang tujuannya belum jelas sebagai **Belum diklasifikasikan** sampai dikonfirmasi. Melengkapi identitas dan dokumen memperbarui penerimaan yang sama. Periksa referensi bank per rekening untuk mencegah pencatatan ganda.

## Laporan

COA menjadi pengelompokan utama untuk laporan RKA, pendapatan, dan pengeluaran. Rincian RKA tetap dibedakan menurut tahun, bulan, divisi, dan pos karena satu COA dapat dipakai beberapa divisi atau pos. Laporan saldo dan mutasi memakai kas atau rekening bank sebagai pengelompokan utama. Penerimaan yang belum diketahui tetap menambah saldo rekening dan tampil sebagai **Belum diklasifikasikan** sampai COA dikonfirmasi.

- **Mutasi kas dan bank** memakai satu baris per transaksi. Tampilkan tanggal, nomor bukti, uraian, rekening atau kas, masuk, keluar dan status dokumen.
- **Ringkasan saldo** memakai satu baris per rekening. Tampilkan saldo awal, masuk, keluar, saldo akhir tercatat, serta saldo rekening koran dan selisih jika ada pembanding pada tanggal yang sama.
- **Realisasi RKA** dapat dikelompokkan per divisi, pos, dan COA. Pengeluaran menampilkan anggaran, realisasi aktual, sisa atau jumlah yang melebihi anggaran. Pendapatan menampilkan target dan realisasi yang sudah diklasifikasikan.
- **Penerimaan yang perlu ditindaklanjuti** menampilkan tanggal, rekening, nominal, keterangan mutasi dan data yang masih kurang.
- **Transfer internal** mengubah kedua saldo rekening. Nilainya tidak dihitung sebagai pemasukan atau pengeluaran organisasi.

## Multi-organisasi dan kontrol pencatatan

Aktifkan modul Keuangan per organisasi. Gunakan referensi divisi dan pengguna SITOU serta konfigurasi rekening, COA, tahun, dan dokumen wajib milik organisasi. Untuk organisasi yang memakai RKA, minta pos pembebanan yang sesuai saat mencatat pengeluaran. Organisasi yang tidak memakai RKA cukup mencatat COA dan mutasi kas atau bank. Hak catat transaksi, kelola RKA, cocokkan mutasi, koreksi pembebanan, dan lihat laporan diberikan secara terpisah. Akses HRD atau ke suatu divisi tidak otomatis memberi akses ke data keuangan.

Daftar COA lengkap akan disediakan Keuangan sebagai sumber awal. Sediakan impor awal dengan pratinjau kode, nama dan duplikasi. Petugas Keuangan yang berwenang dapat menambah atau mengedit COA, rekening bank, dan kas melalui pengaturan organisasi. Usulan pemeliharaan: item tanpa pemakaian dapat dihapus. Untuk item yang sudah dirujuk RKA, saldo, atau transaksi, gunakan **Nonaktifkan** agar riwayat tetap terlacak dan item tidak muncul pada pilihan transaksi baru. Catat perubahan pengaturan dalam audit.

Simpan audit untuk pencatatan, pencairan, klasifikasi, pelengkapan dokumen, revisi, dan koreksi. Gunakan koreksi atau pembatalan yang tercatat agar riwayat laporan dapat ditelusuri. Lampiran memo, kuitansi, dan rekening koran harus mengikuti akses privat per organisasi.

## Urutan pengembangan yang diusulkan

1. **Data Master Keuangan.** Siapkan aktivasi dan hak akses, master COA, rekening dan kas, lalu RKA bulanan dengan draf, input manual dan impor Excel. Validasi pemetaan dengan workbook 2027 sebelum memakai anggaran tersebut. Tambahkan pembacaan PDF/OCR sebagai bagian berikutnya dari Data Master setelah pratinjau dan validasi stabil.
2. **Pemeriksaan dan pencatatan.** Siapkan pemeriksaan permintaan, daftar untuk persetujuan di luar SITOU, pengeluaran setelah persetujuan akhir dan pencairan aktual, pembebanan RKA, uang masuk dan tindak lanjut kuitansi, serta transfer internal.
3. **Ringkasan dan laporan awal.** Siapkan riwayat pencairan, mutasi, saldo dan realisasi RKA. Cocokkan hasilnya dengan contoh rekap Keuangan.
4. **Pengembangan lanjutan.** Pertimbangkan perbandingan RKA antartahun, impor rekening koran, saran pencocokan, kunci periode, dan alur pengeluaran di luar RKA setelah kebijakannya disepakati.

## Keputusan dan konfirmasi dengan Keuangan

| Topik | Keputusan saat ini |
| --- | --- |
| **Kapan permintaan diperiksa dan uang keluar dicatat?** | Permintaan dicek dan dihimpun di **Pemeriksaan RKA** sebelum persetujuan di luar SITOU. **Uang keluar** dicatat setelah persetujuan akhir selesai dan dana benar-benar cair. |
| **Dari mana daftar akun berasal?** | Gunakan bagan akun lengkap dari Keuangan. Setelah impor awal, penambahan dan pemeliharaan dilakukan di **Data Master → Keuangan → Bagan Akun** oleh petugas berwenang. |
| **Bagaimana jika permintaan atau pencairan ada di luar RKA?** | Alur pengecualian ditunda. Keuangan akan mengonfirmasi kapan hal ini diperbolehkan, bagaimana mencatatnya, dan siapa yang berwenang. |

## Referensi pembanding

- [Mekari Talenta — tanggal persetujuan dan pembayaran](https://help-center.talenta.co/hc/en-us/articles/12249712236953-How-to-View-Details-and-Change-Approved-Reimbursement)
- [ERPNext — pemeriksaan anggaran](https://docs.frappe.io/erpnext/budget) dan [Dynamics 365 — kontrol dan hak pengecualian](https://learn.microsoft.com/en-us/dynamics365/finance/budgeting/budget-control-overview-configuration)
- [Mekari Jurnal — pencocokan mutasi](https://help-center.jurnal.id/hc/id/articles/43402941944729-Bagaimana-Cara-Melakukan-Rekonsiliasi-dengan-Rekomendasi-Jurnal-New) dan [Odoo — mutasi yang belum dicocokkan](https://www.odoo.com/documentation/17.0/applications/finance/accounting/bank/reconciliation/use_cases.html)
