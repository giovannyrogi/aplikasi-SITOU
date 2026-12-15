"use client";

import { useState } from "react";
import { Button, Input } from "antd";
import { Box } from "@mui/material";
import AppModal from "@/app/components/modals/AppModal";
import FileUploadField from "@/app/components/forms/FileUploadField";
import AsyncSelect from "@/app/components/forms/AsyncSelect";
import AppNotice from "@/app/components/data-display/AppNotice";
import AppCollapse from "@/app/components/data-display/AppCollapse";
import RowActionMenu from "@/app/components/actions/RowActionMenu";
import ConfirmDialog from "@/app/components/actions/ConfirmDialog";
import ResponsiveRecordView from "@/app/components/data-display/ResponsiveRecordView";
import { accountClasses, accountImportRow } from "@/lib/finance/accounts/schema.mjs";
import { classOptions, liquidityOptions, postingOptions } from "./FinanceAccountEditor";
import { requestAccounts } from "./accountApi";

export default function FinanceAccountImport({ organizationId, onClose, onSaved, canManage }) {
  const [file, setFile] = useState(null);
  const [rows, setRows] = useState(null);
  const [editing, setEditing] = useState(null);
  const [page, setPage] = useState(1);
  const [failure, setFailure] = useState(null);
  const [busy, setBusy] = useState(false);
  const [discard, setDiscard] = useState(false);
  const close = () => (file || rows ? setDiscard(true) : onClose());
  const [pageSize, setPageSize] = useState(10);

  async function work(commit) {
    if (busy || !canManage) return;
    setFailure(null);
    setBusy(true);
    try {
      if (commit) {
        const invalid = rows.findIndex((row) => !accountImportRow.safeParse(row).success);
        if (invalid >= 0) {
          setPage(Math.floor(invalid / pageSize) + 1);
          setEditing(invalid);
          const issue = accountImportRow.safeParse(rows[invalid]).error.issues[0];
          setFailure({
            message: `Periksa baris Excel ${rows[invalid].sourceRow}. ${issue.message}`,
            fieldErrors: { [`rows.${invalid}.${issue.path[0]}`]: issue.message },
          });
          return;
        }
        const body = await requestAccounts(organizationId, {
          path: "/imports/commit",
          method: "POST",
          payload: { rows },
        });
        onSaved(body.message);
      } else {
        const payload = new FormData();
        payload.set("file", file);
        const body = await requestAccounts(organizationId, {
          path: "/imports",
          method: "POST",
          payload,
        });
        setRows(body.data.rows);
        setPage(1);
      }
    } catch (error) {
      setFailure(error);
      const index = Number(Object.keys(error.fieldErrors || {})[0]?.match(/^rows\.(\d+)\./)?.[1]);
      if (Number.isInteger(index)) {
        setPage(Math.floor(index / pageSize) + 1);
        setEditing(index);
        requestAnimationFrame(() => document.getElementById("finance-import-edit")?.focus());
      }
    } finally {
      setBusy(false);
    }
  }

  const displayed = (rows || []).slice((page - 1) * pageSize, page * pageSize);
  const change = (patch) => {
    setRows((current) =>
      current.map((row, index) => (index === editing ? { ...row, ...patch } : row)),
    );
    setFailure(null);
  };
  const editRow = rows?.[editing];
  const editField = (key, label, render) => {
    const message = failure?.fieldErrors?.[`rows.${editing}.${key}`];
    const title = `${label} baris ${editRow.sourceRow}`;
    return (
      <Box sx={{ display: "grid", gap: 0.5, minWidth: 0 }}>
        <Box component="span" sx={{ fontWeight: 600, fontSize: 13 }}>
          {label}
        </Box>
        {render(title, message ? "error" : undefined)}
        {message && (
          <Box component="span" sx={{ color: "error.main", fontSize: 12 }}>
            {message}
          </Box>
        )}
      </Box>
    );
  };

  function actions(row) {
    const index = rows.indexOf(row);
    return [
      {
        key: "edit",
        label: "Periksa atau ubah",
        disabled: busy || !canManage,
        onClick: () => {
          setEditing(index);
          requestAnimationFrame(() => document.getElementById("finance-import-edit")?.focus());
        },
      },
      {
        key: "exclude",
        label: "Keluarkan dari impor",
        disabled: busy || !canManage,
        onClick: () => {
          setRows(rows.filter((_, position) => index !== position));
          setPage(Math.min(page, Math.max(1, Math.ceil((rows.length - 1) / pageSize))));
          setEditing(null);
          setFailure(null);
        },
      },
    ];
  }
  return (
    <>
      <AppModal
        open
        title={rows ? "Tinjau impor bagan akun" : "Impor bagan akun"}
        icon="navigation:master-data"
        size={rows ? "lg" : "md"}
        onClose={close}
        disableClose={busy}
        footer={
          <>
            <Button onClick={close} disabled={busy}>
              Batal
            </Button>
            {rows && (
              <Button
                disabled={busy}
                onClick={() => {
                  setRows(null);
                  setEditing(null);
                  setFailure(null);
                }}
              >
                Ganti file
              </Button>
            )}
            <Button
              type="primary"
              loading={busy}
              disabled={!canManage || (rows ? !rows.length : !file)}
              onClick={() => work(Boolean(rows))}
            >
              {rows ? "Simpan daftar akun" : "Baca Excel"}
            </Button>
          </>
        }
      >
        <Box sx={{ display: "grid", gap: 2, minWidth: 0 }}>
          {failure && (
            <AppNotice tone="danger" title="Impor belum selesai" description={failure.message} />
          )}
          {!rows ? (
            <FileUploadField
              value={file}
              accept=".xlsx"
              maxSizeBytes={2 * 1024 * 1024}
              disabled={busy || !canManage}
              helpText="Pilih workbook berisi kolom NomorAkun dan NamaAkun. Ukuran maksimal 2 MB."
              onSelect={(value) => {
                setFile(value);
                setFailure(null);
              }}
              onRemove={() => setFile(null)}
              onError={(message) => setFailure({ message })}
            />
          ) : (
            <>
              <AppNotice
                tone="info"
                title={`${rows.length} akun siap ditinjau`}
                description="Periksa akun induk, jenis, dan penggunaan akun. Akun yang sama dilewati. Akun dengan isi berbeda perlu diselesaikan sebelum impor disimpan."
              />
              {editRow && (
                <Box id="finance-import-edit" tabIndex={-1}>
                  <AppCollapse
                    key={editRow.sourceRow}
                    defaultActiveKey={["edit"]}
                    items={[
                      {
                        key: "edit",
                        label: `Periksa baris Excel ${editRow.sourceRow}`,
                        children: (
                          <Box
                            sx={{
                              display: "grid",
                              gap: 1.5,
                              gridTemplateColumns: { xs: "1fr", sm: "repeat(2,minmax(0,1fr))" },
                            }}
                          >
                            {editField("accountNumber", "Nomor akun", (label, status) => (
                              <Input
                                aria-label={label}
                                status={status}
                                maxLength={50}
                                value={editRow.accountNumber}
                                onChange={(event) => change({ accountNumber: event.target.value })}
                                disabled={busy}
                              />
                            ))}
                            {editField("name", "Nama akun", (label, status) => (
                              <Input
                                aria-label={label}
                                status={status}
                                maxLength={250}
                                value={editRow.name}
                                onChange={(event) => change({ name: event.target.value })}
                                disabled={busy}
                              />
                            ))}
                            {editField("parentNumber", "Nomor akun induk", (label, status) => (
                              <Input
                                aria-label={label}
                                status={status}
                                maxLength={50}
                                value={editRow.parentNumber || ""}
                                onChange={(event) =>
                                  change({ parentNumber: event.target.value || null })
                                }
                                disabled={busy}
                              />
                            ))}
                            {editField("accountClass", "Jenis akun", (label, status) => (
                              <AsyncSelect
                                aria-label={label}
                                status={status}
                                options={classOptions}
                                value={editRow.accountClass ?? undefined}
                                onChange={(value) =>
                                  change({ accountClass: value, liquidityKind: null })
                                }
                                disabled={busy}
                              />
                            ))}
                            {editField("isPosting", "Penggunaan akun", (label, status) => (
                              <AsyncSelect
                                aria-label={label}
                                status={status}
                                options={postingOptions}
                                value={editRow.isPosting ? "posting" : "group"}
                                onChange={(value) =>
                                  change({ isPosting: value === "posting", liquidityKind: null })
                                }
                                disabled={busy}
                              />
                            ))}
                            {editRow.isPosting && editRow.accountClass === "asset"
                              ? editField(
                                  "liquidityKind",
                                  "Jenis kas atau bank (opsional)",
                                  (label, status) => (
                                    <AsyncSelect
                                      aria-label={label}
                                      status={status}
                                      options={liquidityOptions}
                                      allowClear
                                      value={editRow.liquidityKind ?? undefined}
                                      onChange={(value) => change({ liquidityKind: value ?? null })}
                                      disabled={busy}
                                    />
                                  ),
                                )
                              : null}
                          </Box>
                        ),
                      },
                    ]}
                  />
                </Box>
              )}
              <ResponsiveRecordView
                rowKey="sourceRow"
                data={displayed}
                scrollX={660}
                rowActions={actions}
                pagination={{ page, pageSize, total: rows.length }}
                onPageChange={(p, size) => {
                  setPageSize(size || pageSize);
                  setPage(p);
                  setEditing(null);
                }}
                columns={[
                  {
                    key: "account",
                    title: "Nomor akun",
                    render: (_, row) =>
                      `${row.accountNumber || "—"} · ${row.name || "Nama belum terisi"}`,
                  },
                  { key: "excel", title: "Baris Excel", dataIndex: "sourceRow", width: 105 },
                  { key: "parent", title: "Induk", dataIndex: "parentNumber", width: 110 },
                  {
                    key: "class",
                    title: "Jenis",
                    width: 140,
                    render: (_, row) => accountClasses[row.accountClass] || "Perlu ditinjau",
                  },
                  {
                    key: "action",
                    title: "Aksi",
                    width: 100,
                    render: (_, row) => (
                      <RowActionMenu
                        items={actions(row)}
                        triggerLabel={`Aksi baris Excel ${row.sourceRow}`}
                      />
                    ),
                  },
                ]}
              />
            </>
          )}
        </Box>
      </AppModal>
      {discard && (
        <ConfirmDialog
          open
          title="Buang pratinjau impor?"
          description="File dan koreksi pada pratinjau akan dilepas."
          confirmText="Buang pratinjau"
          danger
          fullWidthMobile
          onConfirm={onClose}
          onClose={() => setDiscard(false)}
        />
      )}
    </>
  );
}
