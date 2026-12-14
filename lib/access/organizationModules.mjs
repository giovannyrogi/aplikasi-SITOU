import { z } from "zod";

export const FINANCE_ACCOUNTS_MODULE = "finance_accounts";
export const FINANCE_DESCRIPTION = "Mengatur ketersediaan fitur Keuangan untuk organisasi.";
export const SELFIE_CHECK_MODULE = "attendance_selfie_check";

export const ORGANIZATION_MODULES = Object.freeze([
  {
    code: "inventory",
    label: "Inventaris",
    description: "Gudang, barang persediaan, transaksi dan laporan Inventaris.",
  },
  {
    code: "attendance",
    label: "Absensi",
    description: "Jadwal Kerja, Kalender Libur, Jadwal Pegawai, dan akses titik absensi.",
  },
  { code: SELFIE_CHECK_MODULE, label: "Deteksi wajah", parent: "attendance" },
  { code: "finance", label: "Keuangan", description: FINANCE_DESCRIPTION },
  { code: FINANCE_ACCOUNTS_MODULE, label: "No Akun", parent: "finance" },
]);
const moduleCodes = ORGANIZATION_MODULES.map((item) => item.code);
export const ATTENDANCE_MENU_KEYS = Object.freeze([
  "work-shifts",
  "work-calendars",
  "work-schedules",
  "attendance-point-access",
  "attendance-summary-report",
]);
export const moduleCodeSchema = z.enum(moduleCodes);
export const ATTENDANCE_UNAVAILABLE_MESSAGE = "Fitur Absensi belum aktif. Hubungi Admin SITOU.";

/** Hak lama boleh disimpan kembali, tetapi tidak diubah saat modul nonaktif. */
export function changesUnavailableAttendanceGrants(assigned, requested, attendanceEnabled) {
  return (
    !attendanceEnabled &&
    requested.some(
      (grant) =>
        ATTENDANCE_MENU_KEYS.includes(grant.key) &&
        !assigned.some((existing) => existing.key === grant.key && existing.level === grant.level),
    )
  );
}
const change = z
  .object({
    moduleCode: moduleCodeSchema,
    isEnabled: z.boolean(),
    version: z.number().int().nonnegative(),
  })
  .strict();
export const moduleBatchSchema = z
  .object({
    organizationId: z.coerce.number().int().positive(),
    changes: z
      .array(change)
      .min(1)
      .max(moduleCodes.length)
      .refine(
        (rows) => new Set(rows.map((row) => row.moduleCode)).size === rows.length,
        "Fitur tidak boleh berulang.",
      ),
  })
  .strict();
