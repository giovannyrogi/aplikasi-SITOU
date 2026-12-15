import pool from "@/lib/dbConfig";
import { ServiceError } from "@/lib/api/routeHelpers";
import { resolvePermissionOrganization } from "@/lib/auth/permissions";
import { financeAccessUnavailable } from "@/lib/access/packagePolicy.mjs";
import { readOrganizationModules, readCapabilityRows } from "@/lib/access/packageRepository";

export const FINANCE_READ = "finance.accounts.read";
export const FINANCE_MANAGE = "finance.accounts.manage";

export async function authorizeFinanceAccounts(actor, requested, write = false, db = pool) {
  const organizationId = resolvePermissionOrganization(actor, requested);
  if (write) {
    await db.query("SELECT id FROM organizations WHERE id=$1 FOR NO KEY UPDATE", [organizationId]);
  }
  const { rows } = await db.query("SELECT 1 FROM organizations WHERE id=$1 AND is_active", [
    organizationId,
  ]);
  if (!rows.length)
    throw new ServiceError("FINANCE_DISABLED", "Organisasi tidak tersedia atau nonaktif.", 403);
  const unavailable = financeAccessUnavailable(await readOrganizationModules(organizationId, db));
  if (unavailable) throw new ServiceError("FINANCE_DISABLED", unavailable, 403);
  if (actor.role_code === "superadmin") return { organizationId, canManage: true };
  const permissions = await readCapabilityRows(actor, db);
  const canManage = permissions.some(
    (row) => row.code === FINANCE_MANAGE && row.scope_mode === "all",
  );
  if (
    !permissions.some((row) => row.code === FINANCE_READ && row.scope_mode === "all") ||
    (write && !canManage)
  )
    throw new ServiceError(
      "FINANCE_FORBIDDEN",
      "Anda tidak memiliki izin untuk tindakan ini pada Bagan Akun.",
      403,
    );
  return { organizationId, canManage };
}
