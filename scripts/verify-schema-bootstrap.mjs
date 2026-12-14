import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import dotenv from "dotenv";
import pg from "pg";

dotenv.config({ path: process.env.ENV_FILE || ".env.development", quiet: true });

const databaseName = `sitou_bootstrap_${randomUUID().replaceAll("-", "").slice(0, 16)}`;
if (!/^sitou_bootstrap_[a-f0-9]{16}$/.test(databaseName))
  throw new Error("Nama database sementara tidak aman.");

const connection = {
  user: process.env.PGUSER,
  password: process.env.PGPASSWORD,
  host: process.env.PGHOST,
  port: Number(process.env.PGPORT || 5432),
};
const admin = new pg.Client({
  ...connection,
  database: process.env.PGADMIN_DATABASE || "postgres",
});
let bootstrap;
let adminConnected = false;

function constraintSignature(rows) {
  return JSON.stringify(
    rows.map((row) => ({
      ...row,
      // PostgreSQL dapat mencetak cast array varchar ke text per elemen atau
      // pada seluruh array. Normalisasi hanya array literal varchar tersebut;
      // operator, pengelompokan kondisi, dan nilai constraint tetap diperiksa.
      definition: row.definition
        .replace(/\('([^']*)'::character varying\)::text/g, "'$1'::character varying")
        .replace(/ARRAY\[([^\]]*)\](?:::text\[\])?/g, (array, values) => {
          const literal = "'(?:[^']|'')*'::character varying(?:::text)?";
          if (!new RegExp(`^${literal}(?:, ${literal})*$`).test(values)) return array;
          return `ARRAY[${values.replaceAll("::character varying::text", "::character varying")}]::text[]`;
        })
        .replace(/\((ARRAY\[[^\]]+\]::text\[\])\)/g, "$1"),
    })),
  );
}

try {
  await admin.connect();
  adminConnected = true;
  await admin.query(`CREATE DATABASE "${databaseName}"`);
  bootstrap = new pg.Client({ ...connection, database: databaseName });
  await bootstrap.connect();
  await bootstrap.query(await readFile(new URL("../sitou_schema_v3.sql", import.meta.url), "utf8"));
  const result = await bootstrap.query(
    `SELECT
      to_regclass('public.file_cleanup_runs') IS NOT NULL AS has_runs,
      to_regclass('public.file_cleanup_items') IS NOT NULL AS has_items,
      to_regclass('public.system_backup_jobs') IS NOT NULL AS has_backup_jobs,
      EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema='public' AND table_name='system_backup_jobs'
          AND column_name='heartbeat_at'
      ) AS has_backup_heartbeat,
      EXISTS (
        SELECT 1 FROM permissions permission
        JOIN role_permissions mapping ON mapping.permission_id=permission.id
        JOIN roles role ON role.id=mapping.role_id
        WHERE permission.code='system_backup.manage' AND role.code='superadmin'
      ) AS has_backup_permission,
      EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema='public' AND table_name='stored_files'
          AND column_name='content_purged_at'
      ) AS has_purged_at,
      EXISTS (
        SELECT 1 FROM permissions permission
        JOIN role_permissions mapping ON mapping.permission_id=permission.id
        JOIN roles role ON role.id=mapping.role_id
        WHERE permission.code='storage_maintenance.manage' AND role.code='superadmin'
      ) AS has_permission,
      to_regclass('public.organization_retirement_policies') IS NOT NULL AS has_retirement_policy,
      EXISTS(SELECT 1 FROM permissions p JOIN role_permissions rp ON rp.permission_id=p.id JOIN roles r ON r.id=rp.role_id WHERE p.code='retirement_policy.manage' AND r.code='hrd') AS has_retirement_manage,
      to_regclass('public.disciplinary_action_types') IS NOT NULL AS has_disciplinary_action_types,
      (SELECT count(*)=5 FROM information_schema.columns
        WHERE table_schema='public' AND table_name='disciplinary_actions'
          AND column_name IN ('action_type_id','action_name_snapshot','duration_value_snapshot',
            'duration_unit_snapshot','requires_document_snapshot')) AS has_disciplinary_action_snapshots,
      (SELECT count(DISTINCT r.code)=2 FROM permissions p
        JOIN role_permissions rp ON rp.permission_id=p.id JOIN roles r ON r.id=rp.role_id
        WHERE p.code='discipline_settings.manage' AND r.code IN ('superadmin','hrd'))
        AS has_discipline_settings_manage,
      (SELECT array_agg(r.code::text ORDER BY r.code)=ARRAY['hrd','superadmin']::text[]
        FROM permissions p JOIN role_permissions rp ON rp.permission_id=p.id
        JOIN roles r ON r.id=rp.role_id WHERE p.code='employees.export_sensitive')
        AS has_employee_sensitive_export,
      (SELECT count(*)=12 FROM role_permissions rp
        JOIN roles r ON r.id=rp.role_id JOIN permissions p ON p.id=rp.permission_id
        WHERE r.code IN ('hrd','leader') AND p.code IN (
          'employees.read_self','assignments.read_self','contracts.read_self',
          'leave_requests.read_self','disciplinary_actions.read_self','private_files.read_self'
        )) AS has_dashboard_personal_grants,
      NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema='public' AND table_name='employee_dependents'
          AND column_name IN ('phone','is_emergency_contact')
      ) AS has_centralized_emergency_contact_phone`,
  );
  const checks = result.rows[0];
  // Bandingkan struktur kebijakan hasil upgrade lokal dengan bootstrap kosong.
  const upgraded = new pg.Client({ ...connection, database: process.env.PGDATABASE });
  try {
    await upgraded.connect();
    const moduleCatalogSql =
      "SELECT code,name FROM access_modules WHERE code IN ('inventory','attendance','attendance_selfie_check','finance','finance_accounts') ORDER BY code";
    const [freshModules, existingModules] = await Promise.all([
      bootstrap.query(moduleCatalogSql),
      upgraded.query(moduleCatalogSql),
    ]);
    checks.organization_modules_catalog_matches_upgrade =
      freshModules.rows.length === 5 &&
      JSON.stringify(freshModules.rows) === JSON.stringify(existingModules.rows);
    const accessPackageCatalogSql = `SELECT package.code,package.module_code,package.scope_kind,
      package.selection_group,permission.code AS permission_code,mapping.required_module_code
      FROM access_packages package
      JOIN access_package_permissions mapping ON mapping.package_code=package.code
      JOIN permissions permission ON permission.id=mapping.permission_id
      ORDER BY package.code,permission.code`;
    const [freshPackages, existingPackages] = await Promise.all([
      bootstrap.query(accessPackageCatalogSql),
      upgraded.query(accessPackageCatalogSql),
    ]);
    checks.access_package_catalog_matches_upgrade =
      freshPackages.rowCount > 0 &&
      JSON.stringify(freshPackages.rows) === JSON.stringify(existingPackages.rows);
    const pointMenuSql = "SELECT * FROM hris_menu_definitions WHERE code='attendance-point-access'";
    const [freshPointMenu, existingPointMenu] = await Promise.all([
      bootstrap.query(pointMenuSql),
      upgraded.query(pointMenuSql),
    ]);
    checks.attendance_point_menu_matches_upgrade =
      freshPointMenu.rowCount === 1 &&
      JSON.stringify(freshPointMenu.rows) === JSON.stringify(existingPointMenu.rows);
    const signatureSql = `SELECT conname,pg_get_constraintdef(oid,true) AS definition FROM pg_constraint WHERE conrelid='public.organization_retirement_policies'::regclass ORDER BY conname`;
    const [fresh, existing] = await Promise.all([
      bootstrap.query(signatureSql),
      upgraded.query(signatureSql),
    ]);
    checks.retirement_constraints_match_upgrade =
      constraintSignature(fresh.rows) === constraintSignature(existing.rows);
    const columnsSql = `SELECT column_name,data_type,is_nullable,column_default FROM information_schema.columns WHERE table_schema='public' AND table_name='organization_retirement_policies' ORDER BY ordinal_position`;
    const [freshColumns, existingColumns] = await Promise.all([
      bootstrap.query(columnsSql),
      upgraded.query(columnsSql),
    ]);
    checks.retirement_columns_match_upgrade =
      JSON.stringify(freshColumns.rows) === JSON.stringify(existingColumns.rows);

    for (const table of [
      "organizations",
      "organization_unit_types",
      "organization_units",
      "positions",
      "employment_types",
      "inventory_categories",
      "inventory_warehouses",
      "finance_accounts",
      "finance_bank_accounts",
      "finance_rka_revisions",
      "finance_rka_positions",
      "finance_rka_monthly_amounts",

      "disciplinary_action_types",
      "disciplinary_actions",
      "mobile_auth_sessions",
      "leave_types",
      "leave_requests",
      "leave_request_attachments",
      "leave_request_operations",
      "attendance_events",
      "attendance_daily_summaries",
      "work_shifts",
      "shift_patterns",
      "shift_pattern_days",
      "shift_assignments",
      "employee_daily_schedules",
      "work_shift_revisions",
      "work_calendars",
      "work_calendar_days",
      "holiday_catalogs",
      "holiday_catalog_days",
      "holiday_catalog_requests",
      "holiday_pdf_imports",
      "holiday_catalog_usage",
      "work_calendar_usage",
      "holiday_deletions",
      "holiday_pdf_purge_jobs",
      "stored_files",
      "attendance_point_assignments",
      "work_schedule_exceptions",
      "work_schedule_exception_sessions",
      "work_schedule_sessions",
      "work_schedule_requests",
      "work_schedule_groups",
      "work_schedule_definition_revisions",
      "work_schedule_group_items",
    ]) {
      const constraintSql = `SELECT conname,pg_get_constraintdef(oid,true) AS definition FROM pg_constraint WHERE conrelid='public.${table}'::regclass ORDER BY conname`;
      const [freshConstraints, existingConstraints] = await Promise.all([
        bootstrap.query(constraintSql),
        upgraded.query(constraintSql),
      ]);
      checks[`${table}_constraints_match_upgrade`] =
        constraintSignature(freshConstraints.rows) ===
        constraintSignature(existingConstraints.rows);
      const indexSql = `SELECT c.relname AS indexname,pg_get_indexdef(i.indexrelid,0,true) AS indexdef FROM pg_index i JOIN pg_class c ON c.oid=i.indexrelid WHERE i.indrelid='public.${table}'::regclass ORDER BY c.relname`;
      const [freshIndexes, existingIndexes] = await Promise.all([
        bootstrap.query(indexSql),
        upgraded.query(indexSql),
      ]);
      checks[`${table}_indexes_match_upgrade`] =
        constraintSignature(
          freshIndexes.rows.map((r) => ({ name: r.indexname, definition: r.indexdef })),
        ) ===
        constraintSignature(
          existingIndexes.rows.map((r) => ({ name: r.indexname, definition: r.indexdef })),
        );
      // Migration dapat menambahkan kolom snapshot di akhir tabel, sedangkan bootstrap
      // menempatkannya dekat kolom jenis. Urutan fisik tidak mengubah kontrak schema.
      const tableColumnsSql = `SELECT column_name,data_type,is_nullable,column_default FROM information_schema.columns WHERE table_schema='public' AND table_name='${table}' ORDER BY column_name`;
      const [freshTableColumns, existingTableColumns] = await Promise.all([
        bootstrap.query(tableColumnsSql),
        upgraded.query(tableColumnsSql),
      ]);
      checks[`${table}_columns_match_upgrade`] =
        JSON.stringify(freshTableColumns.rows) === JSON.stringify(existingTableColumns.rows);
    }
  } finally {
    await upgraded.end();
  }
  if (Object.values(checks).some((value) => value !== true))
    throw new Error(`Bootstrap tidak lengkap: ${JSON.stringify(checks)}`);
  console.log(JSON.stringify({ ready: true, checks }, null, 2));
} finally {
  await bootstrap?.end().catch(() => {});
  if (adminConnected) {
    await admin.query(
      "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname=$1 AND pid<>pg_backend_pid()",
      [databaseName],
    );
    await admin.query(`DROP DATABASE IF EXISTS "${databaseName}"`);
    await admin.end();
  }
}
