/** Istilah produk; kode paket dan modul tetap menjadi kontrak internal/API. */
export function featureLabel(code, fallback = code) {
  return (
    {
      inventory: "Fitur Inventaris",
      attendance: "Fitur Absensi",
      attendance_selfie_check: "Fitur Deteksi wajah",
    }[code] || fallback
  );
}
export function accessFeatureLabel(code, fallback = code) {
  return (
    {
      inventory_reader: "Fitur Inventaris — Lihat Saja",
      inventory_manager: "Fitur Inventaris — Pengelola Gudang",
      inventory_opening_corrector: "Fitur Inventaris — Koreksi Stok Awal",
      finance_full_v1: "Akses Penuh Keuangan",
      finance_accounts_reader: "Lihat Data Master Keuangan",
      finance_accounts_manager: "Kelola Data Master Keuangan",
      inventory_master: "Fitur Inventaris — Pengelola Master Inventaris",
    }[code] || fallback
  );
}

/** Menjelaskan tindakan yang tersedia tanpa menjanjikan fitur transaksi yang belum dibangun. */
export function accessFeatureDescription(code) {
  return (
    {
      inventory_opening_corrector:
        "Memperbaiki tanggal dan jumlah stok awal dengan alasan serta riwayat audit. Memerlukan Pengelola Gudang pada gudang yang sama.",
      inventory_reader:
        "Melihat stok, riwayat transaksi, dan laporan distribusi sesuai cakupan gudang. Tidak dapat mengubah data.",
      inventory_manager:
        "Mengelola transaksi, membaca laporan distribusi, dan mengatur batas minimum di gudang yang ditugaskan. Data master dan koreksi stok awal memerlukan izin terpisah.",
      finance_full_v1: "Kelola Bagan Akun. Penambahan menu memerlukan peninjauan izin.",
      finance_accounts_reader: "Melihat bagan akun organisasi.",
      finance_accounts_manager:
        "Menambah, mengubah, mengimpor, dan menonaktifkan akun dalam bagan akun organisasi.",
      inventory_master:
        "Mengelola barang, kategori, satuan, dan gudang organisasi. Akses operasional diatur terpisah.",
    }[code] || ""
  );
}
