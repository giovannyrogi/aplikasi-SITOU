"use client";

import { useState } from "react";
import { Button, Form, Input } from "antd";
import { Box } from "@mui/material";
import ConfirmDialog from "@/app/components/actions/ConfirmDialog";
import AppModal from "@/app/components/modals/AppModal";
import AsyncSelect from "@/app/components/forms/AsyncSelect";
import FormSettingSwitch from "@/app/components/forms/FormSettingSwitch";
import AppNotice from "@/app/components/data-display/AppNotice";
import useFormModalClose from "@/app/hooks/useFormModalClose";
import { applyApiFieldErrors } from "@/lib/api/clientError";
import { accountClasses } from "@/lib/finance/accounts/schema.mjs";
import { requestAccounts } from "./accountApi";

export const classOptions = Object.entries(accountClasses).map(([value, label]) => ({
  value,
  label,
}));
export const postingOptions = [
  { value: "group", label: "Akun kelompok" },
  { value: "posting", label: "Akun pencatatan" },
];
export const liquidityOptions = [
  { value: "cash", label: "Kas" },
  { value: "bank", label: "Bank" },
];

export default function FinanceAccountEditor({
  row,
  parent,
  accounts,
  organizationId,
  onClose,
  onSaved,
  canManage,
}) {
  const [form] = Form.useForm();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const close = useFormModalClose(form, onClose);
  const posting = Form.useWatch("posting", form);
  const category = Form.useWatch("accountClass", form);
  const excluded = new Set(row ? [row.id] : []);
  for (const account of accounts) {
    let ancestor = account.parent_account_id;
    const visited = new Set();
    while (ancestor && !visited.has(ancestor)) {
      if (ancestor === row?.id) {
        excluded.add(account.id);
        break;
      }
      visited.add(ancestor);
      ancestor = accounts.find((candidate) => candidate.id === ancestor)?.parent_account_id;
    }
  }
  const parents = accounts.filter(
    (account) =>
      !excluded.has(account.id) &&
      !account.is_posting &&
      (account.is_active || row?.parent_account_id === account.id),
  );
  async function submit(values) {
    if (pending || !canManage) return;
    setPending(true);
    setError("");
    const { posting, ...rest } = values;
    const input = {
      ...rest,
      name: rest.name.trim(),
      accountNumber: rest.accountNumber.trim(),
      isPosting: posting === "posting",
      parentAccountId: rest.parentAccountId ?? null,
      liquidityKind:
        posting === "posting" && rest.accountClass === "asset"
          ? (rest.liquidityKind ?? null)
          : null,
      description: rest.description?.trim() || null,
      categoryCode: rest.categoryCode?.trim() || null,
      categoryName: rest.categoryName?.trim() || null,
    };
    try {
      const body = await requestAccounts(organizationId, {
        path: row ? `/${row.id}` : "",
        method: row ? "PATCH" : "POST",
        payload: row ? { input, version: row.version } : input,
      });
      onSaved(body.message);
    } catch (failure) {
      setError(failure.message);
      applyApiFieldErrors(form, failure, {
        aliases: Object.fromEntries(
          Object.keys(failure.fieldErrors || {}).map((key) => [
            key,
            key.replace(/^input\./, "").replace(/^isPosting$/, "posting"),
          ]),
        ),
      });
    } finally {
      setPending(false);
    }
  }
  return (
    <>
      <AppModal
        open
        title={row ? "Ubah No Akun" : parent ? "Tambah subakun" : "Tambah No Akun"}
        icon="navigation:master-data"
        size="md"
        disableClose={pending}
        onClose={close.requestClose}
        footer={
          <>
            <Button onClick={close.requestClose} disabled={pending}>
              Batal
            </Button>
            <Button
              type="primary"
              loading={pending}
              disabled={!canManage}
              onClick={() => form.submit()}
            >
              Simpan akun
            </Button>
          </>
        }
      >
        {error && <AppNotice tone="danger" title="No Akun belum tersimpan" description={error} />}
        <Form
          form={form}
          layout="vertical"
          disabled={pending || !canManage}
          onFinish={submit}
          initialValues={{
            accountNumber: row?.account_number,
            name: row?.name,
            accountClass: row?.account_class ?? parent?.account_class,
            posting: row && !row.is_posting ? "group" : "posting",
            parentAccountId: row?.parent_account_id ?? parent?.id,
            categoryCode: row?.category_code ?? parent?.category_code,
            categoryName: row?.category_name ?? parent?.category_name,
            liquidityKind: row?.liquidity_kind ?? undefined,
            isActive: row?.is_active ?? true,
            description: row?.description,
          }}
        >
          <Box
            sx={{
              display: "grid",
              gridTemplateColumns: { xs: "1fr", sm: "minmax(0,1fr) minmax(0,2fr)" },
              columnGap: 2,
            }}
          >
            <Form.Item
              name="accountNumber"
              label="No Akun"
              rules={[{ required: true, whitespace: true, message: "Isi No Akun." }]}
            >
              <Input maxLength={50} />
            </Form.Item>
            <Form.Item
              name="name"
              label="Nama akun"
              rules={[{ required: true, whitespace: true, message: "Isi nama akun." }]}
            >
              <Input maxLength={250} />
            </Form.Item>
          </Box>
          <Box
            sx={{
              display: "grid",
              gridTemplateColumns: { xs: "1fr", sm: "repeat(2,minmax(0,1fr))" },
              columnGap: 2,
            }}
          >
            <Form.Item
              name="accountClass"
              label="Jenis akun"
              rules={[{ required: true, message: "Pilih jenis akun." }]}
            >
              <AsyncSelect options={classOptions} />
            </Form.Item>
            <Form.Item name="posting" label="Penggunaan akun" rules={[{ required: true }]}>
              <AsyncSelect options={postingOptions} />
            </Form.Item>
            <Form.Item name="categoryCode" label="Nomor kategori (opsional)">
              <Input maxLength={50} />
            </Form.Item>
            <Form.Item name="categoryName" label="Nama kategori (opsional)">
              <Input maxLength={150} />
            </Form.Item>
          </Box>
          <Form.Item name="parentAccountId" label="Akun induk (opsional)">
            <AsyncSelect
              allowClear
              options={parents.map((account) => ({
                value: account.id,
                label: `${account.account_number} · ${account.name}`,
              }))}
              placeholder="Tanpa akun induk"
            />
          </Form.Item>
          {posting === "posting" && category === "asset" ? (
            <Form.Item name="liquidityKind" label="Jenis kas atau bank (opsional)">
              <AsyncSelect
                allowClear
                options={liquidityOptions}
                placeholder="Pilih jika akun digunakan untuk kas atau bank"
              />
            </Form.Item>
          ) : null}
          <Form.Item name="description" label="Keterangan (opsional)">
            <Input.TextArea rows={2} maxLength={1000} />
          </Form.Item>
          <FormSettingSwitch
            name="isActive"
            title="Akun aktif"
            description="Akun aktif tersedia sesuai peruntukannya."
          />
        </Form>
      </AppModal>
      {close.confirmCloseOpen && (
        <ConfirmDialog
          open
          title="Buang perubahan?"
          description="Isian yang belum disimpan akan dilepas."
          danger
          confirmText="Buang perubahan"
          onClose={close.keepEditing}
          onConfirm={close.discardChanges}
        />
      )}
    </>
  );
}
