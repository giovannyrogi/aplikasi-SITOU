"use client";
import { Button, Form, Select, Input } from "antd";
import { PlusOutlined, DeleteOutlined } from "@ant-design/icons";
import { Box } from "@mui/material";
import PrerequisiteHint from "@/app/components/forms/PrerequisiteHint";
import { useAuthenticatedUser } from "@/app/components/auth/AuthenticatedUserProvider";
import { accessFeatureDescription } from "@/lib/access/featureLabels.mjs";
import FontStyle from "@/app/components/font-style/FontStyle";
import AccessExplanation from "./AccessExplanation";
import AppNotice from "@/app/components/data-display/AppNotice";
import { SCOPE_DESCRIPTIONS, FEATURE_DESCRIPTIONS } from "@/lib/access/accessDescriptions.mjs";

function PackageRow({
  field,
  grants,
  form,
  options,
  existing,
  onRemove,
  organizationId,
  onNavigate,
  canReadWarehouses,
  optionsReady,
}) {
  const { packageCode, scopeMode } = grants[field.name] || {};
  const isMaster = packageCode === "inventory_master";
  const locked = options.lockedPackageCodes?.includes(packageCode);
  const warehouseOptions = [...options.warehouses];
  for (const grant of existing || [])
    for (const warehouse of grant.warehouses || [])
      if (!warehouseOptions.some((w) => w.id === warehouse.id))
        warehouseOptions.push({ ...warehouse, disabled: true });
  return (
    <Box
      sx={{
        p: 2,
        border: "1px solid",
        borderColor: "divider",
        borderRadius: 2,
        minWidth: 0,
        display: "grid",
        gridTemplateColumns: "minmax(0,1fr)",
        "& .ant-form-item": { minWidth: 0 },
        gap: 1.5,
      }}
    >
      <Box
        sx={{
          display: "grid",
          gridTemplateColumns: { xs: "minmax(0,1fr)", sm: "repeat(2,minmax(0,1fr))" },
          gap: 2,
          minWidth: 0,
          "& .ant-form-item": { minWidth: 0 },
        }}
      >
        <Form.Item
          name={[field.name, "packageCode"]}
          label="Fitur dan izin"
          extra={
            optionsReady ? (
              <AccessExplanation title="Kemampuan dan batas izin">
                {accessFeatureDescription(packageCode) ||
                  "Pilih izin sesuai tugas akun: Lihat Saja, Pengelola Gudang, atau Pengelola Master Inventaris."}
              </AccessExplanation>
            ) : undefined
          }
          rules={[{ required: true, message: "Pilih fitur dan izin pengguna." }]}
        >
          <Select
            disabled={!optionsReady || !options.inventoryEnabled || locked}
            onChange={(code) => {
              if (code === "inventory_master") {
                form.setFieldValue(["inventoryPackageAccess", field.name, "scopeMode"], "all");
                form.setFieldValue(["inventoryPackageAccess", field.name, "warehouseIds"], []);
              } else if (isMaster) {
                form.setFieldValue(["inventoryPackageAccess", field.name, "scopeMode"], "selected");
                form.setFieldValue(["inventoryPackageAccess", field.name, "warehouseIds"], []);
              }
            }}
            options={[
              ...options.packages,
              ...(existing || [])
                .filter((g) => !options.packages.some((p) => p.code === g.packageCode))
                .map((g) => ({ code: g.packageCode, name: g.name, disabled: true })),
            ].map((p) => ({
              value: p.code,
              label: p.name,
              disabled:
                p.disabled ||
                grants.some(
                  (grant, index) => index !== field.name && grant?.packageCode === p.code,
                ),
            }))}
          />
        </Form.Item>
        {isMaster ? (
          <>
            <Form.Item name={[field.name, "scopeMode"]} hidden>
              <Input />
            </Form.Item>
            <Form.Item label="Cakupan akses">
              <FontStyle explanation fontSize={12}>
                {SCOPE_DESCRIPTIONS.master}
              </FontStyle>
            </Form.Item>
          </>
        ) : (
          <Form.Item
            name={[field.name, "scopeMode"]}
            label="Cakupan gudang"
            rules={[{ required: true }]}
            extra={
              <FontStyle explanation fontSize={12}>
                {SCOPE_DESCRIPTIONS[scopeMode] || "Pilih cakupan gudang untuk akses ini."}
              </FontStyle>
            }
          >
            <Select
              disabled={!optionsReady || !options.inventoryEnabled || locked}
              onChange={(mode) => {
                if (mode === "all")
                  form.setFieldValue(["inventoryPackageAccess", field.name, "warehouseIds"], []);
              }}
              options={[
                { value: "selected", label: "Pilih Gudang" },
                {
                  value: "all",
                  label: "Seluruh gudang organisasi",
                  disabled: !options.canGrantAll,
                },
              ]}
            />
          </Form.Item>
        )}
      </Box>
      {!isMaster && scopeMode === "selected" ? (
        <Form.Item
          name={[field.name, "warehouseIds"]}
          label="Gudang yang dapat diakses"
          extra={
            optionsReady && !options.warehouses.length ? (
              <PrerequisiteHint
                text="Belum ada gudang aktif dalam cakupan pemberian akses Anda. Minta Admin SITOU atau Pengelola Master Inventaris menyiapkannya melalui Data Master → Gudang."
                href={
                  canReadWarehouses && organizationId
                    ? `/master-data/inventory-warehouses?organizationId=${organizationId}`
                    : undefined
                }
                onNavigate={onNavigate}
                linkLabel="Buka Gudang"
              />
            ) : undefined
          }
          rules={[{ required: true, type: "array", min: 1, message: "Pilih minimal satu gudang." }]}
        >
          <Select
            mode="multiple"
            notFoundContent="Tidak ada gudang yang sesuai."
            disabled={!optionsReady || !options.inventoryEnabled || locked}
            showSearch
            optionFilterProp="label"
            options={warehouseOptions.map((w) => ({
              value: w.id,
              label: `${w.name} · ${w.location_name}${w.is_active === false ? " (Nonaktif)" : ""}`,
              disabled: w.disabled,
            }))}
          />
        </Form.Item>
      ) : null}
      {locked ? (
        <FontStyle explanation fontSize={12} sx={{ color: "text.secondary" }}>
          Akses ini di luar kewenangan Anda. Minta Admin SITOU atau HRD seluruh lokasi mengubahnya.
        </FontStyle>
      ) : null}
      <Button
        disabled={locked}
        danger
        icon={<DeleteOutlined />}
        onClick={onRemove}
        style={{ justifySelf: "start" }}
      >
        Hapus izin Inventaris
      </Button>
    </Box>
  );
}
export default function PackageAccessFields({
  form,
  options,
  existing,
  organizationId,
  onNavigate,
  optionsReady,
  embedded = false,
  onDirty,
}) {
  const user = useAuthenticatedUser();
  const assigned = Form.useWatch("inventoryPackageAccess", { form, preserve: true }) || [];
  const inventoryOptions = options.packages.filter((item) => item.module_code === "inventory");
  const canReadWarehouses =
    user.role_code === "superadmin" ||
    (user.access?.permissions?.includes("inventory.master.read") &&
      user.access?.permissions?.includes("inventory.warehouses.read"));
  return (
    <Box
      sx={{
        display: "grid",
        gridTemplateColumns: "minmax(0,1fr)",
        gap: 2,
        my: embedded ? 0 : 3,
        minWidth: 0,
      }}
    >
      {!embedded ? (
        <FontStyle component="h3" fontWeight={700}>
          Akses fitur
        </FontStyle>
      ) : null}
      <FontStyle explanation fontSize={12} sx={{ color: "text.secondary" }}>
        {FEATURE_DESCRIPTIONS.inventory}
      </FontStyle>
      <FontStyle explanation fontSize={12} sx={{ color: "text.secondary" }}>
        Gudang disiapkan melalui Data Master → Gudang oleh Admin SITOU atau Pengelola Master
        Inventaris.
      </FontStyle>
      {optionsReady && !options.inventoryEnabled ? (
        <AppNotice tone="warning" compact title="Inventaris belum aktif">
          Minta Admin SITOU membuka Data Master → Organisasi → Kelola fitur untuk mengaktifkannya.
          Akses yang sudah tersimpan tidak dihapus.
        </AppNotice>
      ) : null}
      <Form.List name="inventoryPackageAccess">
        {(fields, { add, remove }) => (
          <Box sx={{ display: "grid", gridTemplateColumns: "minmax(0,1fr)", gap: 2, minWidth: 0 }}>
            {fields.map((field) => (
              <PackageRow
                key={field.key}
                field={field}
                grants={assigned}
                organizationId={organizationId}
                onNavigate={onNavigate}
                canReadWarehouses={canReadWarehouses}
                optionsReady={optionsReady}
                form={form}
                options={{
                  ...options,
                  packages: inventoryOptions,
                }}
                existing={existing}
                onRemove={() => {
                  remove(field.name);
                  onDirty?.();
                }}
              />
            ))}
            {inventoryOptions.some(
              (option) =>
                !option.disabled && !assigned.some((grant) => grant?.packageCode === option.code),
            ) ? (
              <Button
                icon={<PlusOutlined />}
                disabled={!optionsReady || !options.inventoryEnabled}
                onClick={() => {
                  add({ scopeMode: "selected", warehouseIds: [] });
                  onDirty?.();
                }}
                style={{ justifySelf: "start" }}
              >
                Tambahkan izin Inventaris
              </Button>
            ) : null}
          </Box>
        )}
      </Form.List>
    </Box>
  );
}
