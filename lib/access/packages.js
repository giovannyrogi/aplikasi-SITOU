import {
  ORGANIZATION_MODULES,
  SELFIE_CHECK_MODULE,
  moduleCodeSchema,
} from "./organizationModules.mjs";
import { readActorHris } from "./hrisRepository";
import pool from "@/lib/dbConfig";
import { withTransaction } from "@/lib/dbTransaction";
import { ServiceError } from "@/lib/api/routeHelpers";
import { writeAudit } from "@/lib/audit";
import {
  readModule,
  readOrganizationModules,
  readPackageGrants,
  readDelegateLocations,
  readCapabilityRows,
  readPackageCatalog,
} from "./packageRepository";
import {
  grantKey,
  INVENTORY_READ_PERMISSIONS,
  canDelegateOrganizationPackages,
  financeAccessUnavailable,
} from "./packagePolicy.mjs";
import { accessFeatureLabel } from "./featureLabels.mjs";
import { accountCapabilities } from "./hrisPolicy.mjs";
import { dashboardSectionsFor } from "../dashboard/accessPolicy.mjs";
import { inventoryDashboardSections } from "../dashboard/inventoryPolicy.mjs";
import { actorHasPermission } from "../auth/permissions";
import { readAccessScopeRevision } from "./scopeRevisionRepository";

export async function getAccessSnapshot(actor) {
  const [scopeRevision, hris, personalVisible, rows] = await Promise.all([
    readAccessScopeRevision(actor),
    actor.role_code === "hrd" ? readActorHris(actor) : null,
    ["employee", "hrd", "leader"].includes(actor.role_code) &&
    Boolean(actor.employee_id && !actor.employee_deleted_at)
      ? actorHasPermission(actor, "employees.read_self")
      : false,
    actor.role_code === "superadmin" ? [] : readCapabilityRows(actor),
  ]);
  if (actor.role_code === "superadmin")
    return {
      scopeRevision,
      hris,
      personalVisible: false,
      dashboardDefault: true,
      dashboardSections: dashboardSectionsFor(actor),
      inventoryVisible: true,
      inventoryDashboardSections: ["stock", "transactions", "distribution", "drafts"],
      permissions: INVENTORY_READ_PERMISSIONS,
      writePermissions: [],
      canCreateWarehouse: true,
      ...accountCapabilities(actor),
    };
  const permissions = [
    ...new Set(
      rows
        .map(({ code }) => code)
        .filter((code) =>
          code.startsWith("inventory.")
            ? INVENTORY_READ_PERMISSIONS.includes(code)
            : code.endsWith(".read"),
        ),
    ),
  ];
  return {
    scopeRevision,
    hris,
    personalVisible,
    dashboardDefault: true,
    dashboardSections: dashboardSectionsFor({ ...actor, hrisContext: hris }),
    ...accountCapabilities({ ...actor, hrisContext: hris }),
    inventoryVisible: permissions.some((code) => code.startsWith("inventory.")),
    inventoryDashboardSections: inventoryDashboardSections(rows.map((row) => row.code)),
    permissions,
    writePermissions: [
      ...new Set(rows.map((row) => row.code).filter((code) => !code.endsWith(".read"))),
    ],
    canCreateWarehouse: rows.some(
      (row) => row.code === "inventory.warehouses.create" && row.scope_mode === "all",
    ),
  };
}

export async function getPackageOptions(organizationId, actor, database = pool) {
  const locations = await readDelegateLocations(actor, database);
  const canGrantFinance = canDelegateOrganizationPackages(actor, organizationId);
  const canGrantCorrection =
    actor.role_code === "superadmin" || (await readActorHris(actor, database))?.fullAdmin;
  const [modules, packages, warehouses] = await Promise.all([
    readOrganizationModules(organizationId, database),
    readPackageCatalog(organizationId, database),
    database.query(
      `SELECT warehouse.id::text,warehouse.name,location.name AS location_name FROM inventory_warehouses warehouse
      JOIN locations location ON location.organization_id=warehouse.organization_id AND location.id=warehouse.location_id
      WHERE warehouse.organization_id=$1 AND warehouse.is_active AND location.is_active
      AND location.operational_from<=current_date AND (location.operational_until IS NULL OR location.operational_until>=current_date)
      AND ($2::bigint[] IS NULL OR warehouse.location_id=ANY($2::bigint[])) ORDER BY warehouse.name`,
      [organizationId, locations],
    ),
  ]);
  return {
    inventoryEnabled: modules.inventory.is_enabled,
    financeUnavailable: financeAccessUnavailable(modules),
    canGrantFinance,
    packages: packages
      .filter((row) => row.code !== "inventory_opening_corrector" || canGrantCorrection)
      .map((row) => ({
        ...row,
        name: accessFeatureLabel(row.code, row.name),
        disabled:
          Boolean(row.unavailable_feature) ||
          (row.scope_kind === "organization" && !canGrantFinance),
      })),
    warehouses: warehouses.rows,
    canGrantAll: locations === null,
    canGrantMaster: locations === null,
    canGrantCorrection,
  };
}

/** Input yang dihilangkan mempertahankan grant lama. */
export async function replaceAccountPackages(
  client,
  { organizationId, membershipId, userId, grants, actor, requestId },
) {
  if (grants === undefined) return;
  const before = await readPackageGrants(organizationId, [membershipId], client);
  const same =
    before.length === grants.length &&
    before.every((old) => grants.some((g) => grantKey(old) === grantKey(g)));
  if (same) return;
  if (!accountCapabilities(actor).canDelegateNonHris)
    throw new ServiceError(
      "FEATURE_DELEGATION_FORBIDDEN",
      "Anda hanya dapat mengelola akun Pegawai, bukan mengubah akses fiturnya.",
      403,
      { packageAccess: "Minta admin HRD penuh mengatur akses fitur." },
    );
  if (
    actor.role_code !== "superadmin" &&
    (actor.role_code !== "hrd" ||
      String(actor.organization_id) !== String(organizationId) ||
      String(actor.id) === String(userId))
  )
    throw new ServiceError(
      "PACKAGE_DELEGATION_FORBIDDEN",
      "Anda tidak dapat mengubah akses fitur akun ini.",
      403,
    );
  const delegation = await client.query(
    `SELECT EXISTS(SELECT 1 FROM role_permissions mapping JOIN roles role ON role.id=mapping.role_id JOIN permissions permission ON permission.id=mapping.permission_id WHERE role.code=$1 AND permission.code='access.packages.delegate') AS allowed`,
    [actor.role_code],
  );
  if (!delegation.rows[0].allowed)
    throw new ServiceError(
      "PACKAGE_DELEGATION_FORBIDDEN",
      "Anda tidak memiliki izin memberikan akses fitur.",
      403,
    );
  // Serialize grant/gudang mutations per organisasi; NO KEY UPDATE tetap kompatibel dengan FK.
  await client.query("SELECT id FROM organizations WHERE id=$1 FOR NO KEY UPDATE", [
    organizationId,
  ]);
  const catalog = await readPackageCatalog(organizationId, client);
  const packagesByCode = new Map(catalog.map((item) => [item.code, item]));
  const locationScope = await readDelegateLocations(actor, client);
  const added = grants.filter((grant) => !before.some((old) => grantKey(old) === grantKey(grant)));
  const removed = before.filter(
    (old) => !grants.some((grant) => grantKey(old) === grantKey(grant)),
  );
  if (
    [...added, ...removed].some(
      (grant) => packagesByCode.get(grant.packageCode)?.scope_kind === "organization",
    )
  ) {
    const active =
      actor.role_code === "superadmin" ||
      (
        await client.query(
          `SELECT 1 FROM user_organization_roles m JOIN roles r ON r.id=m.role_id AND r.code='hrd'
       JOIN users u ON u.id=m.user_id AND u.is_active
       WHERE m.organization_id=$1 AND m.id=$2 AND m.user_id=$3 AND m.location_scope_mode='all'
         AND m.active_from<=now() AND (m.active_until IS NULL OR m.active_until>now())`,
          [organizationId, actor.role_assignment_id, actor.id],
        )
      ).rowCount > 0;
    if (!active || !canDelegateOrganizationPackages(actor, organizationId))
      throw new ServiceError(
        "PACKAGE_DELEGATION_FORBIDDEN",
        "Akses seluruh organisasi hanya dapat diubah oleh Admin SITOU atau HRD yang berwenang untuk seluruh lokasi.",
        403,
        { packageAccess: "Anda tidak dapat mengubah izin ini." },
      );
  }
  const selectionGroups = new Set();
  let inventoryCount = 0;
  for (const grant of grants) {
    const entry = packagesByCode.get(grant.packageCode);
    const group = entry?.selection_group;
    if (group && selectionGroups.has(group))
      throw new ServiceError(
        "PACKAGE_SELECTION_INVALID",
        "Pilih satu paket untuk setiap kelompok akses.",
        400,
      );
    if (group) selectionGroups.add(group);
    if (entry?.module_code === "inventory" && ++inventoryCount > 3)
      throw new ServiceError(
        "PACKAGE_SELECTION_INVALID",
        "Pilih maksimal tiga izin Inventaris.",
        400,
      );
  }
  const canGrantCorrection =
    actor.role_code === "superadmin" || (await readActorHris(actor, client))?.fullAdmin;
  const correctionChanges = [...added, ...removed].some(
    (grant) => grant.packageCode === "inventory_opening_corrector",
  );
  if (correctionChanges && !canGrantCorrection)
    throw new ServiceError(
      "CORRECTION_DELEGATION_FORBIDDEN",
      "Hanya Admin SITOU atau admin HRD penuh dapat mengubah izin Koreksi Stok Awal.",
      403,
      { packageAccess: "Minta admin HRD penuh mengatur izin koreksi." },
    );
  for (const correction of grants.filter((g) => g.packageCode === "inventory_opening_corrector")) {
    const manager = grants.find((g) => g.packageCode === "inventory_manager");
    if (
      !manager ||
      (manager.scopeMode !== "all" &&
        (correction.scopeMode === "all" ||
          correction.warehouseIds.some(
            (id) => !manager.warehouseIds.map(String).includes(String(id)),
          )))
    )
      throw new ServiceError(
        "CORRECTION_SCOPE_INVALID",
        "Koreksi Stok Awal memerlukan Pengelola Gudang dengan cakupan yang sama atau lebih luas.",
        400,
        { packageAccess: "Berikan Pengelola Gudang pada semua gudang yang akan dikoreksi." },
      );
  }

  for (const old of removed) {
    if (locationScope !== null) {
      const outside = await client.query(
        `SELECT EXISTS(SELECT 1 FROM user_package_warehouse_scopes scope JOIN inventory_warehouses warehouse ON warehouse.organization_id=scope.organization_id AND warehouse.id=scope.warehouse_id WHERE scope.organization_id=$1 AND scope.grant_id=$2 AND NOT(warehouse.location_id=ANY($3::bigint[]))) AS outside`,
        [organizationId, old.id, locationScope],
      );
      if (old.scopeMode === "all" || outside.rows[0].outside)
        throw new ServiceError(
          "PACKAGE_SCOPE_FORBIDDEN",
          "Akses fitur sebelumnya berada di luar kewenangan Anda. Hubungi Admin SITOU.",
          403,
        );
    }
  }
  for (const [index, grant] of grants.entries()) {
    if (before.some((old) => grantKey(old) === grantKey(grant))) continue;
    const entry = packagesByCode.get(grant.packageCode);
    const fail = (message, field = "packageCode") => {
      throw new ServiceError("PACKAGE_SCOPE_INVALID", message, 400, {
        [`packageAccess.${index}.${field}`]: message,
      });
    };
    if (!entry) fail("Pilihan akses fitur tidak tersedia.");
    if (entry.unavailable_feature)
      fail(
        `Fitur ${entry.unavailable_feature} belum aktif untuk organisasi ini. Hubungi Admin SITOU.`,
      );
    if (
      entry.scope_kind === "organization" &&
      (grant.scopeMode !== "all" || grant.warehouseIds.length)
    )
      fail("Izin ini menggunakan cakupan seluruh organisasi.");
    if (grant.scopeMode === "all" && locationScope !== null)
      fail(
        "Cakupan seluruh gudang hanya dapat diberikan oleh pengelola seluruh lokasi.",
        "warehouseIds",
      );
    if (grant.scopeMode === "selected") {
      const warehouses = await client.query(
        `SELECT warehouse.id FROM inventory_warehouses warehouse JOIN locations location ON location.organization_id=warehouse.organization_id AND location.id=warehouse.location_id
        WHERE warehouse.organization_id=$1 AND warehouse.id=ANY($2::bigint[]) AND warehouse.is_active AND location.is_active
        AND location.operational_from<=current_date AND (location.operational_until IS NULL OR location.operational_until>=current_date)
        AND ($3::bigint[] IS NULL OR warehouse.location_id=ANY($3::bigint[])) FOR SHARE OF warehouse,location`,
        [organizationId, grant.warehouseIds, locationScope],
      );
      if (!grant.warehouseIds.length || warehouses.rowCount !== grant.warehouseIds.length)
        fail("Pilih gudang aktif dalam cakupan kewenangan Anda.", "warehouseIds");
    }
  }
  // Pertahankan grant tak berubah, termasuk gudang nonaktif yang masih direferensikan.
  if (removed.some((old) => old.scopeMode === "all" && old.scope_kind === "warehouse"))
    await client.query(
      "UPDATE inventory_warehouses SET location_locked=true WHERE organization_id=$1",
      [organizationId],
    );
  for (const old of removed)
    await client.query(
      "UPDATE user_access_packages SET is_active=false,updated_at=now() WHERE organization_id=$1 AND id=$2",
      [organizationId, old.id],
    );
  for (const grant of added) {
    const result = await client.query(
      `INSERT INTO user_access_packages(organization_id,membership_id,package_code,scope_mode) VALUES($1,$2,$3,$4)
      ON CONFLICT(organization_id,membership_id,package_code) DO UPDATE SET scope_mode=EXCLUDED.scope_mode,is_active=true,updated_at=now() RETURNING id`,
      [organizationId, membershipId, grant.packageCode, grant.scopeMode],
    );
    const id = result.rows[0].id;
    if (packagesByCode.get(grant.packageCode).scope_kind !== "warehouse") continue;
    await client.query(
      "UPDATE inventory_warehouses SET location_locked=true WHERE organization_id=$1 AND ($2='all' OR id=ANY($3::bigint[]))",
      [organizationId, grant.scopeMode, grant.warehouseIds],
    );
    await client.query(
      "DELETE FROM user_package_warehouse_scopes WHERE organization_id=$1 AND grant_id=$2",
      [organizationId, id],
    );
    if (grant.scopeMode === "selected")
      await client.query(
        "INSERT INTO user_package_warehouse_scopes(organization_id,grant_id,warehouse_id) SELECT $1,$2,unnest($3::bigint[])",
        [organizationId, id, grant.warehouseIds],
      );
  }
  await writeAudit(client, {
    organizationId,
    actorUserId: actor.id,
    action: "access.packages.change",
    entityType: "membership",
    entityId: membershipId,
    beforeData: {
      grants: before.map((g) => ({
        packageCode: g.packageCode,
        scopeMode: g.scopeMode,
        warehouseIds: g.warehouseIds,
      })),
    },
    afterData: { grants },
    requestId,
  });
}

/** Aktivasi beberapa fitur atomik, tanpa mengubah grant akun atau data bisnis. */
export async function updateModules(organizationId, changes, actor, requestId) {
  if (actor.role_code !== "superadmin")
    throw new ServiceError("FORBIDDEN", "Hanya Admin SITOU dapat mengubah fitur organisasi.", 403);
  if (
    !changes.length ||
    changes.length > ORGANIZATION_MODULES.length ||
    new Set(changes.map((row) => row.moduleCode)).size !== changes.length ||
    changes.some((row) => !moduleCodeSchema.safeParse(row.moduleCode).success)
  )
    throw new ServiceError("VALIDATION_ERROR", "Pilih fitur organisasi yang tersedia.", 400);
  return withTransaction(async (client) => {
    const organization = await client.query(
      "SELECT id FROM organizations WHERE id=$1 FOR NO KEY UPDATE",
      [organizationId],
    );
    if (!organization.rowCount)
      throw new ServiceError("ORGANIZATION_INVALID", "Organisasi tidak tersedia.", 404);
    const requested = new Map(changes.map(({ moduleCode, isEnabled }) => [moduleCode, isEnabled]));
    const enabledChildren = ORGANIZATION_MODULES.filter(
      ({ code, parent }) => parent && requested.get(code) === true,
    );
    if (enabledChildren.length) {
      const current = await readOrganizationModules(organizationId, client);
      for (const child of enabledChildren) {
        const parentEnabled = requested.get(child.parent) ?? current[child.parent].is_enabled;
        if (parentEnabled) continue;
        const parent = ORGANIZATION_MODULES.find(({ code }) => code === child.parent);
        throw new ServiceError(
          child.code === SELFIE_CHECK_MODULE ? "ATTENDANCE_REQUIRED" : "MODULE_PARENT_REQUIRED",
          `Aktifkan ${parent.label} untuk menggunakan ${child.label}.`,
          409,
        );
      }
    }
    const results = {};
    for (const input of [...changes].sort((a, b) => a.moduleCode.localeCompare(b.moduleCode))) {
      await client.query(
        "INSERT INTO organization_modules(organization_id,module_code) VALUES($1,$2) ON CONFLICT DO NOTHING",
        [organizationId, input.moduleCode],
      );
      const before = (
        await client.query(
          "SELECT is_enabled,version FROM organization_modules WHERE organization_id=$1 AND module_code=$2 FOR UPDATE",
          [organizationId, input.moduleCode],
        )
      ).rows[0];
      if (
        before.version !== input.version &&
        !(input.version === 0 && before.version === 1 && !before.is_enabled)
      )
        throw new ServiceError(
          "VERSION_CONFLICT",
          "Pengaturan fitur telah berubah. Muat ulang lalu coba kembali.",
          409,
        );
      const row = (
        await client.query(
          "UPDATE organization_modules SET is_enabled=$3,version=version+1,updated_at=now() WHERE organization_id=$1 AND module_code=$2 RETURNING is_enabled,version",
          [organizationId, input.moduleCode, input.isEnabled],
        )
      ).rows[0];
      await writeAudit(client, {
        organizationId,
        actorUserId: actor.id,
        action: "access.module.change",
        entityType: "module",
        entityId: input.moduleCode,
        beforeData: before,
        afterData: row,
        requestId,
      });
      results[input.moduleCode] = row;
    }
    return results;
  });
}
/** Payload lama tetap mengatur Inventaris dan mengembalikan bentuk respons lama. */
export async function updateModule(organizationId, input, actor, requestId) {
  return (
    await updateModules(organizationId, [{ ...input, moduleCode: "inventory" }], actor, requestId)
  ).inventory;
}
