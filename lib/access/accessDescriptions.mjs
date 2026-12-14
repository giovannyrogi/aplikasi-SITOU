/** Teks bantuan akses dipakai bersama pada form dan rincian, tanpa janji fitur mendatang. */
export const ACCESS_LEVEL_DESCRIPTIONS = {
  read: "Dapat melihat data. Tidak dapat menambah, mengubah, atau menonaktifkan data.",
  manage: "Dapat melihat dan mengelola data pada menu ini sesuai cakupan akses.",
};
export const ACCOUNT_ACCESS_OPTIONS = [
  { value: "none", label: "Tidak diberikan", description: "Tidak membuka menu Akun Organisasi." },
  {
    value: "manage",
    label: "Kelola akun Pegawai",
    description:
      "Membuat dan mengelola akun Pegawai, termasuk status, profil tertaut, dan reset password. Tidak mengubah akses fitur.",
  },
  {
    value: "manage_and_delegate",
    label: "Kelola akun Pegawai & akses fitur",
    description:
      "Mengelola akun Pegawai serta memberikan atau mencabut fitur selain HRIS sesuai kewenangan Anda.",
  },
];
export const HRIS_MENU_DESCRIPTIONS = {
  "work-shifts":
    "Membuat dan mengatur jadwal jam kerja tetap serta pilihan shift dengan nama, hari kerja, dan jam yang ditentukan HRD.",
  "attendance-point-access": "Atur titik absensi tambahan untuk Pegawai dan masa berlakunya.",
  "work-calendars": "Kalender serta tanggal libur organisasi.",
  "work-schedules":
    "Penetapan, jadwal khusus dan susunan sesi kerja Pegawai sesuai cakupan lokasi.",
  dashboard:
    "Mengaktifkan ringkasan dan indikator organisasi. Jika tidak dicentang, login tetap menuju Dashboard tanpa statistik.",
  "master-locations": "Daftar lokasi organisasi untuk penempatan dan cakupan akses Pegawai.",
  "master-organization-unit-types": "Klasifikasi struktur, seperti divisi dan unit organisasi.",
  "master-organization-units": "Divisi, unit, hierarki, dan keterkaitannya dengan lokasi.",
  "master-positions": "Daftar jabatan yang digunakan pada penempatan Pegawai.",
  "master-employment-types": "Jenis kepegawaian dan aturan penggunaan tanggal akhir kontrak.",
  employees:
    "Mencakup profil, KTP, KK, rekening, kontrak, penempatan, dan disiplin. Cuti serta akun diatur terpisah.",
  "leave-requests":
    "Melihat atau mengelola cuti, izin, keputusan, dan sisa jatah sesuai hak akses.",
  "leave-summary-report":
    "Melihat dan mengekspor rekap tahunan per pegawai, jenis, bulan, serta saldo cuti dari transaksi resmi. Tidak membuka alasan pribadi atau lampiran.",
  "attendance-summary-report":
    "Melihat dan mengekspor rekap absensi serta membuka bukti foto sesuai izin.",
  "expiring-contracts-report":
    "Melihat dan mengekspor laporan kontrak yang akan atau sudah berakhir.",
  "retirement-report": "Melihat dan mengekspor proyeksi pensiun berdasarkan kebijakan organisasi.",
  "disciplinary-actions-report":
    "Melihat dan mengekspor laporan sanksi serta membuka histori dan surat berizin.",
  "leave-settings": "Jenis cuti dan izin, dokumen wajib, serta aturan penggunaannya.",
  "disciplinary-action-settings": "Jenis sanksi, masa berlaku, dan persyaratan surat.",
  "retirement-policy":
    "Usia pensiun organisasi dan riwayat perubahannya. Tidak otomatis mengakhiri hubungan kerja.",
};
export const FEATURE_DESCRIPTIONS = {
  hris: "Atur akses administrasi Pegawai melalui pilihan menu di bawah.",
  inventory:
    "Pilih izin Inventaris dan cakupan gudangnya. Pengelolaan data master, transaksi, dan koreksi stok awal diatur terpisah.",
};
/** Satu uraian ringkas menyatukan fungsi menu dan batas level, tanpa mengulang kalimat umum. */
export function hrisMenuAccessDescription(key, level) {
  const read = level === "read";
  if (key === "employees")
    return `${read ? "Melihat" : "Mengelola"} profil, KTP, KK, rekening, kontrak, penempatan, dan disiplin${read ? " tanpa mengubah data" : " sesuai cakupan lokasi"}. Cuti serta akun diatur terpisah.`;
  if (key === "leave-requests")
    return read
      ? "Melihat cuti, izin, keputusan, dan sisa jatah tanpa mengubah data."
      : "Mengelola cuti, izin, keputusan, dan sisa jatah sesuai hak akses organisasi.";
  if (key === "retirement-policy")
    return `${read ? "Melihat" : "Mengatur"} usia pensiun dan riwayat perubahannya. Tidak otomatis mengakhiri hubungan kerja.`;
  const description = HRIS_MENU_DESCRIPTIONS[key];
  if (!description) return ACCESS_LEVEL_DESCRIPTIONS[level];
  if (key.endsWith("-report")) return description;
  return `${read ? "Melihat" : "Mengelola"} ${description[0].toLowerCase()}${description.slice(1).replace(/\.$/, "")}${read ? " tanpa mengubah data" : ""}.`;
}
export const SCOPE_DESCRIPTIONS = {
  selected: "Akses hanya untuk gudang yang dipilih.",
  all: "Mencakup semua gudang sekarang dan gudang baru berikutnya.",
  master: "Data master digunakan bersama dalam organisasi. Akses operasional diberikan terpisah.",
};
/** Ringkasan dihitung per fitur, bukan jumlah submenu atau grant gudang. */
export function accountFeatureGroups(account) {
  const groups = [];
  if (
    account.hrisAccess?.fullAdmin ||
    account.hrisAccess?.grants?.some((grant) => grant.key !== "dashboard") ||
    (account.hrisAccess?.accountAccess && account.hrisAccess.accountAccess !== "none")
  )
    groups.push({ key: "hris", label: "HRIS", icon: "navigation:employees" });
  if (account.packageAccess?.some((grant) => isInventoryPackage(grant.packageCode)))
    groups.push({ key: "inventory", label: "Inventaris", icon: "navigation:inventory" });
  if (account.packageAccess?.some((grant) => isFinancePackage(grant.packageCode)))
    groups.push({ key: "finance", label: "Keuangan", icon: "navigation:master-data" });
  return groups;
}
/** Ringkasan cakupan berasal dari DTO berizin, bukan path file privat. */
export function accessScopeSummary(grant) {
  if (isFinancePackage(grant.packageCode)) return "Seluruh organisasi";
  return grant.packageCode === "inventory_master"
    ? "Master bersama organisasi"
    : grant.scopeMode === "all"
      ? "Seluruh gudang organisasi"
      : (grant.warehouses || [])
          .map(
            (warehouse) =>
              `${warehouse.name}${warehouse.location_name ? ` · ${warehouse.location_name}` : ""}`,
          )
          .join(", ") || "Gudang terpilih belum tersedia";
}
import { isFinancePackage, isInventoryPackage } from "./packagePolicy.mjs";
