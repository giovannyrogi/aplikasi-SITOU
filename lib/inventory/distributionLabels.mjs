export const DISTRIBUTION_STATUS_LABELS = Object.freeze({
  all: "Semua status",
  effective: "Disalurkan",
  cancelled: "Dibatalkan",
});

/** Label jumlah bersama untuk tabel, kartu mobile, dan Excel Distribusi Barang. */
export const DISTRIBUTION_QUANTITY_LABELS = Object.freeze([
  "Jumlah disalurkan",
  "Dikembalikan",
  "Penyaluran bersih",
]);
export const DISTRIBUTION_NET_HELP =
  "Jumlah disalurkan dikurangi pengembalian sampai akhir periode. Angka ini bukan stok gudang atau sisa barang pada penerima.";
/** Deskripsi ringkas header; penjelasan perhitungan lengkap tetap tersedia pada ekspor. */
export const DISTRIBUTION_REPORT_DESCRIPTION =
  "Jumlah penyaluran dan pengembalian hingga akhir periode.";
