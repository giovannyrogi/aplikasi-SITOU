import { redirect } from "next/navigation";
import { getAuthenticatedUser } from "@/app/utils/auth";
import pool from "@/lib/dbConfig";
import FinanceAccountsPage from "@/app/components/finance/FinanceAccountsPage";

export default async function Page() {
  const user = await getAuthenticatedUser();
  if (!user) redirect("/login");
  const platform = user.role_code === "superadmin";
  const organizations = platform
    ? (
        await pool.query(
          `SELECT o.id::text AS value,o.name AS label FROM organizations o
     JOIN organization_modules module ON module.organization_id=o.id AND module.module_code='finance' AND module.is_enabled
     JOIN organization_modules feature ON feature.organization_id=o.id AND feature.module_code='finance_accounts' AND feature.is_enabled
     WHERE o.is_active ORDER BY o.name,o.id`,
        )
      ).rows
    : [];
  return <FinanceAccountsPage platform={platform} organizations={organizations} />;
}
