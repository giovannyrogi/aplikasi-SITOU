import pool from "@/lib/dbConfig";
import { withTransaction } from "@/lib/dbTransaction";
import { writeAudit } from "@/lib/audit";
import { ServiceError } from "@/lib/api/routeHelpers";
import { accountKey } from "./schema.mjs";
import { authorizeFinanceAccounts } from "./policy";

const projection = `id::text, parent_account_id::text, account_number, name, description,
 category_code, category_name, account_class, is_posting, liquidity_kind, is_active,
 to_char(updated_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS version`;
const writeFields = (value) => [
  value.parentAccountId,
  value.accountNumber,
  value.name,
  value.description,
  value.categoryCode,
  value.categoryName,
  value.accountClass,
  value.isPosting,
  value.liquidityKind,
  value.isActive,
];

async function readAccounts(db, organizationId) {
  return (
    await db.query(
      `SELECT ${projection} FROM finance_accounts WHERE organization_id=$1 ORDER BY account_number,id`,
      [organizationId],
    )
  ).rows;
}

export async function listFinanceAccounts(actor, requested, filters) {
  const { organizationId, canManage } = await authorizeFinanceAccounts(actor, requested);
  const accounts = await readAccounts(pool, organizationId);
  const search = filters.search.toLowerCase();
  const matchingIds = accounts
    .filter(
      (account) =>
        (!search ||
          [account.account_number, account.name].some((value) =>
            value.toLowerCase().includes(search),
          )) &&
        (filters.status === "all" || account.is_active === (filters.status === "active")) &&
        (filters.accountClass === "all" || filters.accountClass === account.account_class),
    )
    .map((account) => account.id);
  return { accounts, matchingIds, canManage };
}

async function insertAccount(client, organizationId, actor, input) {
  const { rows } = await client.query(
    `INSERT INTO finance_accounts(organization_id,parent_account_id,account_number,name,description,
      category_code,category_name,account_class,is_posting,liquidity_kind,is_active,created_by_user_id,updated_by_user_id)
      VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$12) RETURNING ${projection}`,
    [organizationId, ...writeFields(input), actor.id],
  );
  return rows[0];
}

async function validateAccount(client, organizationId, input, before) {
  if (input.parentAccountId) {
    const { rows } = await client.query(
      `WITH RECURSIVE parents AS (
        SELECT id,parent_account_id,is_posting,is_active FROM finance_accounts WHERE organization_id=$1 AND id=$2
        UNION
        SELECT a.id,a.parent_account_id,a.is_posting,a.is_active FROM finance_accounts a
        JOIN parents p ON p.parent_account_id=a.id WHERE a.organization_id=$1
      ) SELECT id::text, is_posting,is_active FROM parents`,
      [organizationId, input.parentAccountId],
    );
    const parent = rows.find((row) => row.id === input.parentAccountId);
    if (
      !parent ||
      parent.is_posting ||
      (!parent.is_active && before?.parent_account_id !== parent.id) ||
      rows.some((row) => row.id === before?.id)
    ) {
      const message = "Pilih akun kelompok aktif yang berada di luar cabang akun ini.";
      throw new ServiceError("INVALID_ACCOUNT_PARENT", message, 400, { parentAccountId: message });
    }
  }
  if (before && input.isPosting && !before.is_posting) {
    const { rowCount } = await client.query(
      "SELECT 1 FROM finance_accounts WHERE organization_id=$1 AND parent_account_id=$2 LIMIT 1",
      [organizationId, before.id],
    );
    if (rowCount) {
      const message = "Pindahkan subakun sebelum mengubah kelompok menjadi akun pencatatan.";
      throw new ServiceError("ACCOUNT_HAS_CHILDREN", message, 409, { isPosting: message });
    }
  }
}

async function mutate(actor, requested, callback) {
  try {
    return await withTransaction(async (client) => {
      const { organizationId } = await authorizeFinanceAccounts(actor, requested, true, client);
      return callback(client, organizationId);
    });
  } catch (error) {
    if (error.code === "23505" && error.constraint === "uq_finance_account_number")
      throw new ServiceError("ACCOUNT_NUMBER_EXISTS", "Nomor akun sudah digunakan.", 409, {
        accountNumber: "Gunakan nomor yang berbeda.",
      });
    if (error.code === "23503")
      throw new ServiceError(
        "ACCOUNT_IN_USE",
        "Akun masih digunakan. Pindahkan subakun atau nonaktifkan akun untuk mempertahankan riwayat.",
        409,
      );
    throw error;
  }
}

export async function saveFinanceAccount({ actor, requested, id, version, input, requestId }) {
  return mutate(actor, requested, async (client, organizationId) => {
    let before = null;
    if (id) {
      const { rows } = await client.query(
        `SELECT ${projection} FROM finance_accounts WHERE organization_id=$1 AND id=$2 FOR UPDATE`,
        [organizationId, id],
      );
      before = rows[0];
      if (!before) throw new ServiceError("ACCOUNT_NOT_FOUND", "Akun tidak ditemukan.", 404);
      if (before.version !== version)
        throw new ServiceError(
          "ACCOUNT_CHANGED",
          "Akun sudah berubah. Muat ulang data sebelum menyimpan.",
          409,
        );
    }
    let after;
    if (input) {
      await validateAccount(client, organizationId, input, before);
      if (before) {
        const result = await client.query(
          `UPDATE finance_accounts SET parent_account_id=$3,account_number=$4,name=$5,description=$6,
            category_code=$7,category_name=$8,account_class=$9,is_posting=$10,liquidity_kind=$11,
            is_active=$12,updated_by_user_id=$13
            WHERE organization_id=$1 AND id=$2 RETURNING ${projection}`,
          [organizationId, id, ...writeFields(input), actor.id],
        );
        after = result.rows[0];
      } else {
        after = await insertAccount(client, organizationId, actor, input);
      }
    } else {
      await client.query("DELETE FROM finance_accounts WHERE organization_id=$1 AND id=$2", [
        organizationId,
        id,
      ]);
    }
    await writeAudit(client, {
      organizationId,
      actorUserId: actor.id,
      action: `finance.account.${input ? (before ? "update" : "create") : "delete"}`,
      entityType: "finance_account",
      entityId: id ?? after.id,
      beforeData: before,
      afterData: after,
      requestId,
    });
    return after ?? { id };
  });
}

function sameAccount(before, row, parentId) {
  return (
    before.parent_account_id === parentId &&
    before.name === row.name &&
    before.account_class === row.accountClass &&
    before.is_posting === row.isPosting &&
    before.category_code === row.categoryCode &&
    before.category_name === row.categoryName &&
    before.liquidity_kind === row.liquidityKind
  );
}

export async function importFinanceAccounts({ actor, requested, rows, requestId }) {
  return mutate(actor, requested, async (client, organizationId) => {
    const accounts = await readAccounts(client, organizationId);
    const existing = new Map(
      accounts.map((account) => [accountKey(account.account_number), account]),
    );
    const pending = new Map();
    const issue = (row, index, message, field = "accountNumber") =>
      new ServiceError("ACCOUNT_IMPORT_CONFLICT", `Baris Excel ${row.sourceRow}. ${message}`, 409, {
        [`rows.${index}.${field}`]: message,
      });
    rows.forEach((row, index) => {
      const key = accountKey(row.accountNumber);
      if (pending.has(key)) throw issue(row, index, "Nomor akun berulang di daftar impor.");
      pending.set(key, { row, index });
    });
    let added = 0;
    let skipped = 0;
    while (pending.size) {
      let advanced = false;
      for (const [key, { row, index }] of pending) {
        const parentKey = row.parentNumber ? accountKey(row.parentNumber) : null;
        if (parentKey && pending.has(parentKey)) continue;
        const parent = parentKey ? existing.get(parentKey) : null;
        if (parentKey && (!parent || parent.is_posting))
          throw issue(
            row,
            index,
            "Akun induk tidak ditemukan atau bukan akun kelompok.",
            "parentNumber",
          );
        const before = existing.get(key);
        if (before) {
          if (!sameAccount(before, row, parent?.id ?? null))
            throw issue(
              row,
              index,
              "Nomor akun sudah terdaftar dengan isi berbeda. Ubah melalui menu Bagan Akun atau keluarkan baris ini dari impor.",
            );
          skipped += 1;
        } else {
          if (parent && !parent.is_active)
            throw issue(row, index, "Pilih akun induk yang aktif.", "parentNumber");
          const account = await insertAccount(client, organizationId, actor, {
            ...row,
            parentAccountId: parent?.id ?? null,
            isActive: true,
            description: null,
          });
          existing.set(key, account);
          await writeAudit(client, {
            organizationId,
            actorUserId: actor.id,
            action: "finance.account.import",
            entityType: "finance_account",
            entityId: account.id,
            afterData: { ...account, sourceRow: row.sourceRow },
            requestId,
          });
          added += 1;
        }
        pending.delete(key);
        advanced = true;
      }
      if (!advanced) {
        const { row, index } = pending.values().next().value;
        throw issue(
          row,
          index,
          "Hubungan induk membentuk siklus. Periksa pilihan akun induk.",
          "parentNumber",
        );
      }
    }
    return { added, skipped };
  });
}
