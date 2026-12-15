"use client";

import { useDeferredValue, useEffect, useMemo, useState } from "react";
import { Button } from "antd";
import {
  DownOutlined,
  FileExcelOutlined,
  PlusOutlined,
  RightOutlined,
  EditOutlined,
  DeleteOutlined,
} from "@ant-design/icons";
import { Box, Stack } from "@mui/material";
import PageHeader from "@/app/components/layout/PageHeader";
import OperationalFilterSection from "@/app/components/filters/OperationalFilterSection";
import DataPanel from "@/app/components/data-display/DataPanel";
import ResponsiveRecordView from "@/app/components/data-display/ResponsiveRecordView";
import RowActionMenu from "@/app/components/actions/RowActionMenu";
import ConfirmDialog from "@/app/components/actions/ConfirmDialog";
import FontStyle from "@/app/components/font-style/FontStyle";
import AsyncSelect from "@/app/components/forms/AsyncSelect";
import CompactInfoChip from "@/app/components/chips/CompactInfoChip";
import AppNotice from "@/app/components/data-display/AppNotice";
import { useAuthenticatedUser } from "@/app/components/auth/AuthenticatedUserProvider";
import { accountClasses } from "@/lib/finance/accounts/schema.mjs";
import FinanceAccountEditor, { classOptions } from "./FinanceAccountEditor";
import FinanceAccountImport from "./FinanceAccountImport";
import { requestAccounts } from "./accountApi";

function makeTree(accounts, matchingIds, expanded, filtering) {
  const byId = new Map(accounts.map((account) => [account.id, account]));
  const allowed = new Set(matchingIds);
  if (filtering) {
    for (const id of matchingIds) {
      let parent = byId.get(id)?.parent_account_id;
      while (parent && !allowed.has(parent)) {
        allowed.add(parent);
        parent = byId.get(parent)?.parent_account_id;
      }
    }
  }
  const branches = new Map();
  for (const account of accounts) {
    if (!allowed.has(account.id)) continue;
    const key = account.parent_account_id;
    if (!branches.has(key)) branches.set(key, []);
    branches.get(key).push(account);
  }
  const rows = [];
  const seen = new Set();
  const walk = (parentId, depth) => {
    for (const row of branches.get(parentId) || []) {
      if (seen.has(row.id)) continue;
      seen.add(row.id);
      const childCount = branches.get(row.id)?.length || 0;
      const open = filtering || expanded.has(row.id);
      rows.push({ ...row, depth, childCount, open, parent: byId.get(parentId) });
      if (open) walk(row.id, depth + 1);
    }
  };
  walk(null, 0);
  return rows;
}

export default function FinanceAccountsPage({ platform, organizations }) {
  const user = useAuthenticatedUser();
  const [selected, setSelected] = useState(null);
  const organizationId = platform
    ? (organizations.find(({ value }) => value === selected)?.value ??
      (organizations.length === 1 ? organizations[0].value : null))
    : user.organization_id;
  const organizationFilter = platform && {
    key: "organization",
    label: "Organisasi",
    control: (
      <AsyncSelect
        aria-label="Organisasi"
        placeholder="Pilih organisasi"
        value={organizationId ?? undefined}
        options={organizations}
        disabled={!organizations.length}
        allowClear={false}
        onChange={setSelected}
      />
    ),
  };
  return (
    <FinanceAccountsContent
      key={organizationId}
      organizationId={organizationId}
      organizationFilter={organizationFilter}
      hasOrganizations={organizations.length > 0}
      allowedOnRefresh={
        platform || user.access?.writePermissions?.includes("finance.accounts.manage")
      }
    />
  );
}

function FinanceAccountsContent({
  organizationId,
  organizationFilter,
  hasOrganizations,
  allowedOnRefresh,
}) {
  const [search, setSearch] = useState("");
  const deferredSearch = useDeferredValue(search);
  const [status, setStatus] = useState("all");
  const [accountClass, setAccountClass] = useState("all");
  const [expanded, setExpanded] = useState(new Set());
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(10);
  const [loaded, setLoaded] = useState(null);
  const [revision, refresh] = useState(0);
  const [editor, setEditor] = useState(null);
  const [importing, setImporting] = useState(false);
  const [removing, setRemoving] = useState(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState(null);
  const key = JSON.stringify([organizationId, deferredSearch, status, accountClass, revision]);
  const data = loaded?.key === key ? loaded.data : null;
  const error = loaded?.key === key ? loaded.error : null;
  const canManage = Boolean(data?.canManage && allowedOnRefresh);

  useEffect(() => {
    if (!organizationId) return;
    const controller = new AbortController();
    requestAccounts(organizationId, {
      signal: controller.signal,
      filters: { search: deferredSearch, status, accountClass },
    })
      .then((response) => {
        if (!controller.signal.aborted) setLoaded({ key, data: response.data });
      })
      .catch((failure) => {
        if (!controller.signal.aborted) setLoaded({ key, error: failure.message });
      });
    return () => controller.abort();
  }, [key, organizationId, deferredSearch, status, accountClass]);

  const filtering = Boolean(deferredSearch.trim() || status !== "all" || accountClass !== "all");
  const rows = useMemo(
    () => makeTree(data?.accounts || [], data?.matchingIds || [], expanded, filtering),
    [data, expanded, filtering],
  );
  const currentPage = Math.min(page, Math.max(1, Math.ceil(rows.length / pageSize)));
  const setFilter = (setter) => (value) => {
    setter(value);
    setPage(1);
  };
  const reload = () => refresh((value) => value + 1);
  const reset = () => {
    setSearch("");
    setStatus("all");
    setAccountClass("all");
    setPage(1);
  };
  const completed = (message) => {
    setEditor(null);
    setImporting(false);
    setRemoving(null);
    setNotice({ tone: "success", message });
    reload();
  };
  async function deleteAccount() {
    if (!removing || busy || !canManage) return;
    setBusy(true);
    try {
      const body = await requestAccounts(organizationId, {
        path: `/${removing.id}`,
        method: "DELETE",
        payload: { version: removing.version },
      });
      completed(body.message);
    } catch (failure) {
      setRemoving(null);
      setNotice({ tone: "danger", message: failure.message });
    } finally {
      setBusy(false);
    }
  }
  const actions = (row) =>
    canManage
      ? [
          {
            key: "edit",
            label: "Ubah akun",
            icon: <EditOutlined />,
            onClick: () => setEditor({ row }),
          },
          ...(!row.is_posting && row.is_active
            ? [
                {
                  key: "child",
                  label: "Tambah subakun",
                  icon: <PlusOutlined />,
                  onClick: () => {
                    setExpanded((current) => new Set([...current, row.id]));
                    setEditor({ parent: row });
                  },
                },
              ]
            : []),
          {
            key: "delete",
            label: "Hapus akun",
            icon: <DeleteOutlined />,
            danger: true,
            onClick: () => setRemoving(row),
          },
        ]
      : [];
  const columns = [
    {
      title: "Nomor dan nama akun",
      key: "name",
      render: (_, row) => (
        <Box
          sx={{
            display: "flex",
            alignItems: "center",
            gap: 1,
            ml: { xs: 0, md: Math.min(row.depth, 3) * 2 },
            minWidth: 0,
          }}
        >
          {row.childCount > 0 && !filtering ? (
            <Button
              icon={row.open ? <DownOutlined /> : <RightOutlined />}
              aria-label={`${row.open ? "Tutup" : "Buka"} subakun ${row.account_number}`}
              aria-expanded={row.open}
              onClick={() =>
                setExpanded((prior) => {
                  const next = new Set(prior);
                  if (next.has(row.id)) next.delete(row.id);
                  else next.add(row.id);
                  return next;
                })
              }
            />
          ) : null}
          <Box sx={{ minWidth: 0, overflowWrap: "anywhere" }}>
            <FontStyle component="div" fontWeight={700}>
              {row.name}
            </FontStyle>
            <FontStyle component="div" fontSize={12} color="text.secondary">
              {row.account_number}
            </FontStyle>
          </Box>
        </Box>
      ),
    },
    {
      title: "Akun induk",
      key: "parent",
      width: 205,
      render: (_, row) => (row.parent ? `${row.parent.account_number} · ${row.parent.name}` : "—"),
    },
    {
      title: "Jenis akun",
      key: "class",
      width: 125,
      render: (_, row) => accountClasses[row.account_class],
    },
    {
      title: "Penggunaan",
      key: "usage",
      width: 140,
      render: (_, row) =>
        !row.is_posting
          ? "Kelompok"
          : row.liquidity_kind === "bank"
            ? "Pencatatan bank"
            : row.liquidity_kind === "cash"
              ? "Pencatatan kas"
              : "Pencatatan",
    },
    {
      title: "Status",
      key: "status",
      width: 110,
      render: (_, row) => <CompactInfoChip status={row.is_active ? "active" : "inactive"} />,
    },
    ...(canManage
      ? [
          {
            title: "Aksi",
            key: "action",
            width: 78,
            render: (_, row) => (
              <RowActionMenu items={actions(row)} triggerLabel={`Aksi ${row.account_number}`} />
            ),
          },
        ]
      : []),
  ];
  return (
    <Stack spacing={{ xs: 2, sm: 3 }}>
      <PageHeader
        title="Bagan Akun"
        description="Kelola daftar akun dan hubungan antara akun induk dan subakun."
        action={
          canManage && (
            <Stack direction={{ xs: "column", sm: "row" }} spacing={1.5}>
              <Button
                icon={<FileExcelOutlined aria-hidden="true" />}
                onClick={() => setImporting(true)}
              >
                Impor Excel
              </Button>
              <Button
                type="primary"
                icon={<PlusOutlined aria-hidden="true" />}
                onClick={() => setEditor({})}
              >
                Tambah akun
              </Button>
            </Stack>
          )
        }
      />
      {notice && <AppNotice tone={notice.tone} description={notice.message} />}
      <OperationalFilterSection
        title="Filter bagan akun"
        wideColumns={3}
        search={search}
        onSearchChange={setFilter(setSearch)}
        searchLabel="Cari akun"
        searchPlaceholder="Nomor atau nama akun"
        status={status}
        onStatusChange={setFilter(setStatus)}
        onReset={reset}
        items={[
          ...(organizationFilter ? [organizationFilter] : []),
          {
            key: "class",
            label: "Jenis akun",
            control: (
              <AsyncSelect
                aria-label="Jenis akun"
                value={accountClass}
                options={[{ value: "all", label: "Semua jenis" }, ...classOptions]}
                onChange={setFilter(setAccountClass)}
              />
            ),
          },
        ]}
      />
      <DataPanel
        title="Daftar akun"
        description="Buka akun kelompok untuk melihat subakunnya."
        action={organizationId ? <Button onClick={reload}>Muat ulang</Button> : undefined}
      >
        <ResponsiveRecordView
          data={rows.slice((currentPage - 1) * pageSize, currentPage * pageSize)}
          columns={columns}
          rowActions={actions}
          scrollX={880}
          showCardRowNumber={false}
          loading={Boolean(organizationId && !data && !error)}
          error={error}
          onRetry={reload}
          emptyDescription={
            organizationId
              ? "Tidak ada akun yang sesuai."
              : hasOrganizations
                ? "Pilih organisasi untuk melihat bagan akun."
                : "Belum ada organisasi dengan modul Keuangan aktif."
          }
          pagination={{ page: currentPage, pageSize, total: rows.length }}
          onPageChange={(nextPage, nextSize) => {
            setPage(nextPage);
            setPageSize(nextSize || pageSize);
          }}
        />
      </DataPanel>
      {editor && (
        <FinanceAccountEditor
          {...editor}
          organizationId={organizationId}
          accounts={data?.accounts || []}
          canManage={Boolean(allowedOnRefresh)}
          onClose={() => setEditor(null)}
          onSaved={completed}
        />
      )}
      {importing && (
        <FinanceAccountImport
          organizationId={organizationId}
          canManage={Boolean(allowedOnRefresh)}
          onClose={() => setImporting(false)}
          onSaved={completed}
        />
      )}
      {removing && (
        <ConfirmDialog
          open
          title="Hapus akun?"
          description={`${removing.account_number} · ${removing.name}. Akun yang sudah dipakai dapat dinonaktifkan melalui Ubah akun.`}
          onClose={() => setRemoving(null)}
          onConfirm={deleteAccount}
          confirmText="Hapus akun"
          danger
          loading={busy}
          fullWidthMobile
        />
      )}
    </Stack>
  );
}
