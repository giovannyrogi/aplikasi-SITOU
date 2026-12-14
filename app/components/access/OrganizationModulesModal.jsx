"use client";
import { useEffect, useRef, useState } from "react";
import { Button, Form, Space } from "antd";
import { Box } from "@mui/material";
import AppModal from "@/app/components/modals/AppModal";
import ConfirmDialog from "@/app/components/actions/ConfirmDialog";
import FormSettingSwitch from "@/app/components/forms/FormSettingSwitch";
import AppNotice from "@/app/components/data-display/AppNotice";
import AppCollapse from "@/app/components/data-display/AppCollapse";
import CompactInfoChip from "@/app/components/chips/CompactInfoChip";
import FontStyle from "@/app/components/font-style/FontStyle";
import {
  FINANCE_ACCOUNTS_MODULE,
  FINANCE_DESCRIPTION,
  ORGANIZATION_MODULES,
  SELFIE_CHECK_MODULE,
} from "@/lib/access/organizationModules.mjs";
import { useLoadingBackdrop } from "@/app/components/loading/LoadingBackdropProvider";
import useFormModalClose from "@/app/hooks/useFormModalClose";
import { readApiResponse, applyApiFieldErrors } from "@/lib/api/clientError";

const featureDescriptions = {
  finance: {
    summary: FINANCE_DESCRIPTION,
    on: "Pengguna yang diberi izin dapat menggunakan fitur Keuangan yang aktif sesuai hak aksesnya.",
    off: "Akses ke fitur Keuangan ditangguhkan. Data dan izin yang sudah tersimpan tetap tersedia saat modul diaktifkan kembali.",
  },
  [FINANCE_ACCOUNTS_MODULE]: {
    on: "Fitur tersedia bagi pengguna dengan izin yang sesuai.",
    off: "Akses ke fitur ditangguhkan. Data dan izin tetap tersimpan.",
  },
  inventory: {
    summary: "Kelola gudang, persediaan, dan transaksi.",
    on: "Akun yang diberi akses dapat menggunakan Inventaris.",
    off: "Akses Inventaris ditutup. Data tetap tersimpan.",
  },
  attendance: {
    summary: "Kelola jadwal kerja, kalender libur, dan titik absen.",
    on: "Akun yang diberi akses dapat menggunakan Absensi.",
    off: "Akses Absensi ditutup. Data dan hak akses tetap tersimpan.",
  },
  [SELFIE_CHECK_MODULE]: {
    on: "Sistem mendeteksi posisi wajah dan memeriksa kejelasan foto saat absen.",
    off: "Fitur Deteksi wajah tidak aktif. Pegawai tetap mengambil foto saat absen.",
  },
};

export default function OrganizationModulesModal({ organization, onClose, onSaved, onError }) {
  const [form] = Form.useForm();
  const [modules, setModules] = useState(null);
  const [error, setError] = useState("");
  const [retry, setRetry] = useState(0);
  const [saving, setSaving] = useState(false);
  const [pending, setPending] = useState(null);
  const { runWithLoadingBackdrop } = useLoadingBackdrop();
  const featureValues = Form.useWatch([], form);
  const dirtyRef = useRef(false);
  const close = useFormModalClose(form, onClose, () => dirtyRef.current);
  const callbacks = useRef({ onError, onSaved });
  useEffect(() => {
    callbacks.current = { onError, onSaved };
  }, [onError, onSaved]);
  useEffect(() => {
    if (!organization) return;
    dirtyRef.current = false;
    const controller = new AbortController();
    void runWithLoadingBackdrop(
      async () => {
        setModules(null);
        setError("");
        setPending(null);
        const body = await readApiResponse(
          await fetch("/api/access/modules?view=all&organizationId=" + organization.id, {
            signal: AbortSignal.any([controller.signal, AbortSignal.timeout(45000)]),
            cache: "no-store",
          }),
        );
        if (!controller.signal.aborted) {
          setModules(body.data.modules);
          form.resetFields();
          form.setFieldsValue(
            Object.fromEntries(
              ORGANIZATION_MODULES.map((item) => [
                item.code,
                body.data.modules[item.code].is_enabled,
              ]),
            ),
          );
        }
      },
      { message: "Memuat fitur organisasi..." },
    ).catch((failure) => {
      if (!controller.signal.aborted) {
        setError(failure.message);
        callbacks.current.onError(failure.message);
      }
    });
    return () => controller.abort();
  }, [organization, form, retry, runWithLoadingBackdrop]);
  const save = async (changes) => {
    if (saving || !modules) return;
    setSaving(true);
    try {
      await runWithLoadingBackdrop(
        async () => {
          const body = await readApiResponse(
            await fetch("/api/access/modules", {
              method: "PATCH",
              headers: { "Content-Type": "application/json" },
              signal: AbortSignal.timeout(45000),
              body: JSON.stringify({ organizationId: Number(organization.id), changes }),
            }),
          );
          dirtyRef.current = false;
          window.dispatchEvent(new Event("sitou:access-changed"));
          await callbacks.current.onSaved(body.message);
        },
        { message: "Menyimpan fitur organisasi..." },
      );
    } catch (failure) {
      applyApiFieldErrors(form, failure);
      callbacks.current.onError(failure.message);
    } finally {
      setSaving(false);
    }
  };
  const disabledNames = pending
    ?.filter((change) => !change.isEnabled && change.moduleCode !== SELFIE_CHECK_MODULE)
    .map((change) => ORGANIZATION_MODULES.find((item) => item.code === change.moduleCode).label)
    .join(" dan ");
  return (
    <>
      <AppModal
        open={Boolean(organization)}
        title="Fitur organisasi"
        description={organization?.name}
        icon="navigation:organization-settings"
        size="sm"
        onClose={close.requestClose}
        disableClose={saving}
        footer={
          <Space wrap>
            <Button disabled={saving} onClick={close.requestClose}>
              Batal
            </Button>
            <Button
              type="primary"
              loading={saving}
              disabled={!modules}
              onClick={() => form.submit()}
            >
              Simpan fitur
            </Button>
          </Space>
        }
      >
        {error ? (
          <AppNotice
            tone="danger"
            title="Fitur organisasi tidak dapat dimuat"
            description={error}
            action={<Button onClick={() => setRetry((value) => value + 1)}>Coba lagi</Button>}
          />
        ) : null}
        <Form
          form={form}
          layout="vertical"
          disabled={saving || !modules}
          onValuesChange={() => {
            dirtyRef.current = true;
          }}
          onFinish={(values) => {
            if (!modules) return;
            const changes = ORGANIZATION_MODULES.filter(
              (item) =>
                (!item.parent || values[item.parent]) &&
                Boolean(values[item.code]) !== modules[item.code].is_enabled,
            ).map((item) => ({
              moduleCode: item.code,
              isEnabled: Boolean(values[item.code]),
              version: modules[item.code].version,
            }));
            if (!changes.length) {
              onClose();
              return;
            }
            if (
              changes.some(
                (change) => !change.isEnabled && change.moduleCode !== SELFIE_CHECK_MODULE,
              )
            )
              setPending(changes);
            else void save(changes);
          }}
        >
          {modules && (
            <Box
              sx={(theme) => ({
                "& .organization-feature-header": {
                  alignItems: "center",
                  backgroundColor: theme.palette.background.paper,
                  "&:hover": { backgroundColor: theme.status.info.background },
                  "&:focus-visible": {
                    outline: "2px solid " + theme.status.info.main,
                    outlineOffset: -2,
                  },
                },
                "& .organization-feature-chevron": {
                  color: theme.status.info.text,
                  alignSelf: "center",
                },
              })}
            >
              <AppCollapse
                expandIconPlacement="end"
                classNames={{
                  header: "organization-feature-header",
                  icon: "organization-feature-chevron",
                }}
                styles={{ body: { padding: 0 } }}
                items={ORGANIZATION_MODULES.filter(({ parent }) => !parent).map((item) => {
                  const enabled = Boolean(featureValues?.[item.code]);
                  const descriptions = featureDescriptions[item.code];
                  const children = ORGANIZATION_MODULES.filter(
                    ({ parent }) => parent === item.code,
                  );
                  return {
                    key: item.code,
                    forceRender: true,
                    label: (
                      <Box
                        component="span"
                        sx={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: 1.25 }}
                      >
                        <Box
                          component="span"
                          sx={{ display: "grid", flex: "1 1 164px", minWidth: 0 }}
                        >
                          <FontStyle component="span" fontSize={15} fontWeight={700}>
                            {item.label}
                          </FontStyle>
                          <FontStyle component="span" fontSize={12.5} color="text.secondary">
                            {descriptions.summary}
                          </FontStyle>
                        </Box>
                        <CompactInfoChip
                          component="span"
                          label={enabled ? "Aktif" : "Nonaktif"}
                          tone={enabled ? "success" : "neutral"}
                        />
                      </Box>
                    ),
                    children: (
                      <Box
                        sx={(theme) => ({
                          bgcolor: "background.paper",
                          px: { xs: 1.5, sm: 2 },
                          "& .form-setting-switch [data-sitou-font][id]": {
                            textAlign: { xs: "left", sm: "justify" },
                          },
                          "& .ant-switch-checked:not(.ant-switch-disabled)": {
                            backgroundColor: theme.status.success.main,
                          },
                          "& .ant-switch-checked:not(.ant-switch-disabled):hover": {
                            backgroundColor: theme.status.success.text,
                          },
                        })}
                      >
                        <FormSettingSwitch
                          name={item.code}
                          title={"Akses " + item.label}
                          description={enabled ? descriptions.on : descriptions.off}
                        />
                        {children.map(({ code, label }) => (
                          <Box key={code} sx={{ borderTop: 1, borderColor: "divider" }}>
                            <FormSettingSwitch
                              name={code}
                              title={label}
                              description={
                                featureDescriptions[code][
                                  enabled && featureValues?.[code] ? "on" : "off"
                                ]
                              }
                              disabled={!enabled}
                              disabledReason={
                                "Fitur " +
                                label +
                                " tidak aktif. Aktifkan " +
                                item.label +
                                " terlebih dahulu."
                              }
                              formItemProps={
                                !enabled ? { getValueProps: () => ({ checked: false }) } : undefined
                              }
                            />
                          </Box>
                        ))}
                      </Box>
                    ),
                  };
                })}
              />
            </Box>
          )}
        </Form>
      </AppModal>
      <ConfirmDialog
        open={Boolean(pending)}
        title="Nonaktifkan fitur organisasi?"
        message={
          "Akses " +
          disabledNames +
          " akan ditutup untuk akun organisasi. Data dan hak akses tetap tersimpan. Pengaktifan kembali mengikuti hak akses yang masih berlaku."
        }
        confirmText="Nonaktifkan fitur"
        danger
        onClose={() => setPending(null)}
        onConfirm={() => {
          const changes = pending;
          setPending(null);
          void save(changes);
        }}
      />
      <ConfirmDialog
        open={close.confirmCloseOpen}
        title="Tutup tanpa menyimpan?"
        message="Perubahan fitur belum disimpan."
        confirmText="Tutup"
        onClose={close.keepEditing}
        onConfirm={close.discardChanges}
      />
    </>
  );
}
