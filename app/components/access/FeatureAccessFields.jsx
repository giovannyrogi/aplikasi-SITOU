"use client";
import AppCollapse from "@/app/components/data-display/AppCollapse";
import { Button, Form, Select } from "antd";
import { DeleteOutlined } from "@ant-design/icons";
import { Box } from "@mui/material";
import FontStyle from "@/app/components/font-style/FontStyle";
import AppIcon from "@/app/components/icons/AppIcon";
import AppNotice from "@/app/components/data-display/AppNotice";
import HrisAccessFields from "./HrisAccessFields";
import {
  FINANCE_ACCESS_PACKAGES,
  isFinancePackage,
  isInventoryPackage,
} from "@/lib/access/packagePolicy.mjs";
import PackageAccessFields from "./PackageAccessFields";
import { accountFeatureGroups, accessScopeSummary } from "@/lib/access/accessDescriptions.mjs";
/** State presentasi fitur mengikuti reset/dirty lifecycle Form. */
function FeatureValue() {
  return null;
}
/** Satu pengaturan fitur, dengan grant HRIS/Inventaris tetap terpisah. */
export default function FeatureAccessFields({
  form,
  roleCode,
  item,
  options,
  optionsReady,
  onDirty,
  organizationId,
  onNavigate,
}) {
  const selected = Form.useWatch("featureModules", form) || [];
  const expanded = Form.useWatch("expandedFeatureSections", form) || [];
  const hrisGrants = Form.useWatch("hrisMenuAccess", form) || [];
  const accountMode = Form.useWatch("hrisAccountAccess", form) || "none";
  const packages = Form.useWatch("packageAccess", { form, preserve: true }) || [];
  const inventoryGrants = packages.filter(
    (grant) => !grant?.packageCode || isInventoryPackage(grant.packageCode),
  );
  const financeGrant = packages.find((grant) => isFinancePackage(grant?.packageCode));
  const full = Form.useWatch("isHrisAdmin", form);
  const canHris = optionsReady && options.canGrantHris && roleCode === "hrd";
  const canInventory = optionsReady && options.canDelegateNonHris;
  const showHris = canHris && (selected.includes("hris") || full);
  const showInventory = canInventory && selected.includes("inventory");
  const canFinance = optionsReady && options.canGrantFinance;
  const showFinance = selected.includes("finance") && (canFinance || Boolean(financeGrant));
  const financePackage = FINANCE_ACCESS_PACKAGES.find(
    ({ code }) => code === financeGrant?.packageCode,
  );
  const addFeature = (code) => {
    form.setFieldValue("featureModules", [...new Set([...selected, code])]);
    if (code === "inventory" && !inventoryGrants.length)
      form.setFieldValue("packageAccess", [
        ...packages,
        { scopeMode: "selected", warehouseIds: [] },
      ]);
    form.setFieldValue("expandedFeatureSections", [...new Set([...expanded, code])]);
    onDirty();
  };
  const removeFeature = (code) => {
    form.setFieldValue(
      "featureModules",
      selected.filter((value) => value !== code),
    );
    if (code === "hris") {
      form.setFieldValue("hrisMenuAccess", []);
      form.setFieldValue("hrisAccountAccess", "none");
    } else
      form.setFieldValue(
        "packageAccess",
        code === "finance"
          ? packages.filter((grant) => !isFinancePackage(grant?.packageCode))
          : packages.filter(
              (grant) => grant?.packageCode && !isInventoryPackage(grant.packageCode),
            ),
      );
    onDirty();
  };
  const available = [
    ...(canHris && !showHris ? [{ value: "hris", label: "HRIS" }] : []),
    ...(canInventory && !showInventory
      ? [{ value: "inventory", label: "Inventaris", disabled: !options.inventoryEnabled }]
      : []),
    ...(canFinance && !showFinance
      ? [{ value: "finance", label: "Keuangan", disabled: Boolean(options.financeUnavailable) }]
      : []),
  ];
  const saved = accountFeatureGroups(item || {});
  if (!canHris && !canInventory && !saved.length && (optionsReady || roleCode === "employee"))
    return null;
  return (
    <Box sx={{ display: "grid", gap: 3, my: 3, minWidth: 0, "& > .ant-form-item": { mb: 0 } }}>
      <Form.Item name="featureModules" hidden>
        <FeatureValue />
      </Form.Item>
      <Box sx={{ display: "grid", gap: 1 }}>
        <FontStyle component="h3" fontWeight={700}>
          Akses fitur
        </FontStyle>
        <FontStyle explanation fontSize={12}>
          Pilih fitur, izin, dan cakupan akses akun ini.
        </FontStyle>
      </Box>
      {!optionsReady ? (
        <FontStyle explanation fontSize={12}>
          Referensi akses fitur belum tersedia. Penyimpanan dibuka setelah data berhasil dimuat.
        </FontStyle>
      ) : null}
      {canHris && !options.hasFullHrisAdmin && !showHris ? (
        <FontStyle explanation fontSize={12}>
          Belum ada admin HRD penuh. Admin SITOU tetap dapat memberikan hak menu secara langsung.
        </FontStyle>
      ) : null}
      {available.length ? (
        <Form.Item label="Tambahkan fitur">
          <Select
            aria-label="Tambahkan fitur"
            virtual={false}
            value={null}
            placeholder="Pilih fitur yang ingin diberikan"
            disabled={!optionsReady}
            options={available}
            onChange={addFeature}
          />
        </Form.Item>
      ) : null}
      {optionsReady && canInventory && !options.inventoryEnabled ? (
        <AppNotice
          tone="warning"
          title="Inventaris belum tersedia"
          description="Admin SITOU dapat mengaktifkannya melalui Data Master → Organisasi → Kelola fitur. Setelah aktif, buka kembali formulir akun ini untuk memberikan akses."
        />
      ) : null}
      {canFinance && options.financeUnavailable && !showFinance ? (
        <FontStyle color="error.main" fontSize={12}>
          {options.financeUnavailable}
        </FontStyle>
      ) : null}
      <Form.Item name="expandedFeatureSections" hidden>
        <FeatureValue />
      </Form.Item>
      {showHris || showInventory || showFinance ? (
        <AppCollapse
          style={{ width: "100%", minWidth: 0 }}
          activeKey={expanded}
          onChange={(keys) => form.setFieldValue("expandedFeatureSections", keys)}
          expandIconPlacement="end"
          items={[
            ...(showHris ? [{ code: "hris", label: "HRIS", icon: "navigation:employees" }] : []),
            ...(showInventory
              ? [{ code: "inventory", label: "Inventaris", icon: "navigation:inventory" }]
              : []),
            ...(showFinance
              ? [{ code: "finance", label: "Keuangan", icon: "navigation:master-data" }]
              : []),
          ].map((feature) => ({
            key: feature.code,
            forceRender: true,
            label: (
              <Box
                sx={{
                  display: "flex",
                  alignItems: "center",
                  gap: 1.5,
                  minWidth: 0,
                  flexWrap: "wrap",
                }}
              >
                <AppIcon icon={feature.icon} fontSize="22px" />
                <Box sx={{ minWidth: 0 }}>
                  <FontStyle component="h4" fontWeight={700}>
                    {feature.label}
                  </FontStyle>
                  <FontStyle fontSize={12} color="text.secondary">
                    {feature.code === "hris"
                      ? full
                        ? "Admin HRD penuh"
                        : `${hrisGrants.filter((grant) => grant.key !== "dashboard").length + (accountMode !== "none" ? 1 : 0)} menu dipilih`
                      : feature.code === "finance"
                        ? financeGrant
                          ? "1 menu dipilih"
                          : "Paket belum dipilih"
                        : `${inventoryGrants.length} izin Inventaris`}
                  </FontStyle>
                </Box>
              </Box>
            ),
            children: (
              <Box
                sx={{
                  display: "grid",
                  gridTemplateColumns: "minmax(0,1fr)",
                  gap: 3,
                  minWidth: 0,
                  maxWidth: "100%",
                }}
              >
                {feature.code === "hris" ? (
                  <HrisAccessFields form={form} item={item} options={options} onDirty={onDirty} />
                ) : feature.code === "finance" ? (
                  <Box sx={{ display: "grid", gap: 1.5, minWidth: 0 }}>
                    <Form.Item
                      label="Paket akses"
                      htmlFor="finance-access-package"
                      style={{ marginBottom: 0 }}
                    >
                      <Select
                        id="finance-access-package"
                        aria-label="Paket akses Keuangan"
                        virtual={false}
                        disabled={!canFinance || Boolean(options.financeUnavailable)}
                        value={financeGrant?.packageCode}
                        placeholder="Pilih paket akses Keuangan"
                        options={FINANCE_ACCESS_PACKAGES.map(({ code, label }) => ({
                          value: code,
                          label,
                        }))}
                        onChange={(packageCode) => {
                          form.setFieldValue("packageAccess", [
                            ...packages.filter((grant) => !isFinancePackage(grant?.packageCode)),
                            { packageCode, scopeMode: "all", warehouseIds: [] },
                          ]);
                          onDirty();
                        }}
                      />
                    </Form.Item>
                    <FontStyle explanation fontSize={12}>
                      Cakupan akses · Seluruh organisasi
                    </FontStyle>
                    <Box
                      sx={{
                        display: "grid",
                        gap: 0.75,
                        p: 1.5,
                        border: "1px solid",
                        borderColor: "divider",
                        borderRadius: 2,
                      }}
                    >
                      <FontStyle fontWeight={600}>Ringkasan izin</FontStyle>
                      <FontStyle fontSize={12}>
                        {financePackage
                          ? `No Akun · ${financePackage.level}`
                          : "Pilih paket untuk melihat izin yang diberikan."}
                      </FontStyle>
                      <FontStyle explanation fontSize={12}>
                        Saat ini paket Keuangan mencakup No Akun. Izin untuk menu baru ditinjau saat
                        menu tersedia.
                      </FontStyle>
                    </Box>
                    {options.financeUnavailable && (
                      <FontStyle color="error.main" fontSize={12}>
                        {options.financeUnavailable}
                      </FontStyle>
                    )}
                    {!canFinance && (
                      <FontStyle explanation fontSize={12}>
                        Izin ini dapat diubah oleh Admin SITOU atau HRD yang berwenang untuk seluruh
                        lokasi.
                      </FontStyle>
                    )}
                  </Box>
                ) : (
                  <PackageAccessFields
                    form={form}
                    options={options}
                    optionsReady={optionsReady}
                    existing={item?.packageAccess}
                    organizationId={organizationId}
                    onNavigate={onNavigate}
                    onDirty={onDirty}
                    embedded
                  />
                )}
                {!(feature.code === "hris" && full) &&
                !(feature.code === "finance" && !canFinance) ? (
                  <Box sx={{ pt: 2, borderTop: "1px solid", borderColor: "divider" }}>
                    <Button
                      type="primary"
                      danger
                      icon={<DeleteOutlined />}
                      aria-label={`Cabut fitur ${feature.label}`}
                      onClick={() => removeFeature(feature.code)}
                    >
                      Cabut akses {feature.label}
                    </Button>
                  </Box>
                ) : null}
              </Box>
            ),
          }))}
        />
      ) : null}
      {optionsReady && !canInventory && saved.some((feature) => feature.key === "inventory") ? (
        <Box sx={{ display: "grid", gap: 1.5 }}>
          <FontStyle fontWeight={600}>Inventaris · Akses tersimpan</FontStyle>
          <FontStyle explanation fontSize={12}>
            Anda hanya mengelola akun Pegawai. Perubahan akses fitur dilakukan oleh admin HRD penuh
            atau HRD dengan izin delegasi.
          </FontStyle>
          {item.packageAccess
            .filter((grant) => isInventoryPackage(grant.packageCode))
            .map((grant) => (
              <Box key={grant.packageCode}>
                <FontStyle fontSize={12}>{grant.name}</FontStyle>
                <FontStyle explanation fontSize={12}>
                  {accessScopeSummary(grant)}
                </FontStyle>
              </Box>
            ))}
        </Box>
      ) : null}
    </Box>
  );
}
