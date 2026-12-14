export const INVENTORY_READ_PERMISSIONS = [
  "inventory.stock.read",
  "inventory.transactions.read",
  "inventory.reports.read",
  "inventory.master.read",
  "inventory.catalog.read",
  "inventory.warehouses.read",
];
// Paket penuh diberi versi. Pemetaan izin paket lama tetap saat fitur baru dirilis.
export const FINANCE_ACCESS_PACKAGES = Object.freeze([
  { code: "finance_full_v1", label: "Akses Penuh Keuangan", level: "Kelola" },
  { code: "finance_accounts_manager", label: "Kelola Data Master Keuangan", level: "Kelola" },
  { code: "finance_accounts_reader", label: "Lihat Data Master Keuangan", level: "Lihat saja" },
]);
export const FINANCE_PACKAGE_CODES = FINANCE_ACCESS_PACKAGES.map(({ code }) => code);
export function canDelegateOrganizationPackages(actor, organizationId) {
  if (!organizationId) return false;
  return (
    actor.role_code === "superadmin" ||
    (actor.role_code === "hrd" &&
      String(actor.organization_id) === String(organizationId) &&
      actor.location_scope_mode === "all" &&
      Boolean(actor.hrisContext?.fullAdmin || actor.hrisContext?.canDelegateEmployeeFeatures))
  );
}
export function financeAccessUnavailable(modules) {
  if (!modules.finance.is_enabled)
    return "Fitur Keuangan belum aktif untuk organisasi ini. Hubungi Admin SITOU.";
  if (!modules.finance_accounts.is_enabled)
    return "Fitur No Akun belum aktif untuk organisasi ini. Hubungi Admin SITOU.";
  return null;
}
const INVENTORY_PACKAGE_CODES = new Set([
  "inventory_reader",
  "inventory_manager",
  "inventory_master",
  "inventory_opening_corrector",
]);
export const isInventoryPackage = (code) => INVENTORY_PACKAGE_CODES.has(code);
export const isFinancePackage = (code) => FINANCE_PACKAGE_CODES.includes(code);
export function grantKey(grant) {
  return JSON.stringify([
    grant.packageCode,
    grant.scopeMode,
    [...new Set((grant.warehouseIds || []).map(String))].sort(),
  ]);
}
export function hasScope(scope, warehouseId) {
  return scope === null || scope.includes(String(warehouseId));
}
