"use client";

import { useCallback, useState } from "react";
import { Button } from "antd";
import {
  EditOutlined,
  PlusOutlined,
  SettingOutlined,
  StopOutlined,
  SyncOutlined,
} from "@ant-design/icons";
import { Box, ButtonBase, Tooltip } from "@mui/material";
import PageHeader from "@/app/components/layout/PageHeader";
import DataPanel from "@/app/components/data-display/DataPanel";
import OperationalFilterSection from "@/app/components/filters/OperationalFilterSection";
import ResponsiveDataView from "@/app/components/data-display/ResponsiveDataView";
import CompactInfoChip from "@/app/components/chips/CompactInfoChip";
import AppModal from "@/app/components/modals/AppModal";
import AppCollapse from "@/app/components/data-display/AppCollapse";
import RowActionMenu from "@/app/components/actions/RowActionMenu";
import ConfirmDialog from "@/app/components/actions/ConfirmDialog";
import Notification from "@/app/components/Notifications/Notification";
import FontStyle from "@/app/components/font-style/FontStyle";
import { useLoadingBackdrop } from "@/app/components/loading/LoadingBackdropProvider";
import useDataList from "@/app/hooks/useDataList";
import useAppNotification from "@/app/hooks/useAppNotification";
import OrganizationForm from "./OrganizationForm";
import SubscriptionModal from "./SubscriptionModal";
import OrganizationModulesModal from "@/app/components/access/OrganizationModulesModal";
import { ORGANIZATION_MODULES } from "@/lib/access/organizationModules.mjs";
import { ReportCardFields } from "@/app/components/reports/ReportEmployeeFields";

/** Memformat tanggal database menjadi tanggal pendek yang mudah dipindai pengguna. */
const fmt = (value) =>
  value
    ? new Intl.DateTimeFormat("id-ID", { day: "2-digit", month: "short", year: "numeric" }).format(
        new Date(`${value}T00:00:00`),
      )
    : "—";

function ActiveFeatures({ organization, onShow }) {
  const codes = new Set(organization.active_features?.map((feature) => feature.code));
  const features = ORGANIZATION_MODULES.filter(
    ({ code, parent }) => codes.has(code) && (!parent || codes.has(parent)),
  );
  const [first] = features;
  if (!first) return <FontStyle color="text.secondary">Belum ada fitur aktif</FontStyle>;

  return (
    <Box sx={{ display: "flex", alignItems: "center", flexWrap: "wrap", gap: 0.5 }}>
      <CompactInfoChip label={first.label} status="active" wrap />
      {features.length > 1 && (
        <Tooltip title="Lihat semua fitur aktif">
          <ButtonBase
            type="button"
            aria-label={`Lihat semua fitur aktif untuk ${organization.name}`}
            aria-haspopup="dialog"
            onClick={() => onShow({ name: organization.name, features })}
            sx={(theme) => ({
              minWidth: 44,
              minHeight: 44,
              borderRadius: 999,
              "& .MuiChip-root": { borderColor: theme.status.info.main, boxShadow: 1 },
              "&:hover .MuiChip-root, &.Mui-focusVisible .MuiChip-root": {
                color: theme.palette.common.white,
                backgroundColor: theme.status.info.text,
              },
              "&.Mui-focusVisible": {
                outline: `2px solid ${theme.status.info.main}`,
                outlineOffset: 2,
              },
            })}
          >
            <CompactInfoChip component="span" label={`+${features.length - 1}`} tone="info" />
          </ButtonBase>
        </Tooltip>
      )}
    </Box>
  );
}

function ActiveFeatureRow({ label, isModule = false }) {
  return (
    <Box
      component="span"
      sx={{
        display: "flex",
        alignItems: "center",
        flexWrap: "wrap",
        justifyContent: "space-between",
        gap: 1,
        py: isModule ? 0 : 1.25,
      }}
    >
      <FontStyle
        component="span"
        fontSize={13}
        fontWeight={isModule ? 700 : 600}
        sx={{ flex: "1 1 110px" }}
      >
        {label}
      </FontStyle>
      <CompactInfoChip component="span" status="active" />
    </Box>
  );
}

function ActiveFeatureList({ features }) {
  const modules = features.filter(({ parent }) => !parent);
  return (
    <Box
      sx={(theme) => ({
        "& .feature-preview-header": {
          alignItems: "center",
          bgcolor: "background.paper",
          paddingInline: 2,
        },
        "& .feature-preview-header:not([aria-disabled='true']):hover": {
          bgcolor: theme.status.info.background,
        },
        "& .feature-preview-header:focus-visible": {
          outline: `2px solid ${theme.status.info.main}`,
          outlineOffset: -2,
        },
        "& .feature-preview-header .feature-preview-chevron": {
          color: theme.status.info.text,
          width: 16,
          flexShrink: 0,
          justifyContent: "center",
          marginInline: "8px 0",
        },
      })}
    >
      <AppCollapse
        expandIconPlacement="end"
        classNames={{ header: "feature-preview-header", icon: "feature-preview-chevron" }}
        defaultActiveKey={modules.map(({ code }) => code)}
        styles={{ body: { padding: 0 } }}
        items={modules.map(({ code, label }) => {
          const children = features.filter(({ parent }) => parent === code);
          return {
            key: code,
            label: <ActiveFeatureRow label={label} isModule />,
            collapsible: children.length ? undefined : "disabled",
            showArrow: children.length > 0,
            styles: {
              header: { color: "inherit", opacity: 1 },
              title: children.length ? undefined : { paddingInlineEnd: 24 },
            },
            children: children.length > 0 && (
              <Box
                component="ul"
                sx={{
                  m: 0,
                  pl: { xs: 4, sm: 5 },
                  pr: 5,
                  pb: 0.5,
                  listStyle: "none",
                }}
              >
                {children.map((feature) => (
                  <Box component="li" key={feature.code}>
                    <ActiveFeatureRow label={feature.label} />
                  </Box>
                ))}
              </Box>
            ),
          };
        })}
      />
    </Box>
  );
}

export default function OrganizationsPage() {
  const list = useDataList("/api/organizations");
  const refreshOrganizations = list.refresh;
  const { runWithLoadingBackdrop } = useLoadingBackdrop();
  const { notification, showNotification, closeNotification } = useAppNotification();
  const [form, setForm] = useState({ open: false, item: null });
  const [confirm, setConfirm] = useState(null);
  const [subscription, setSubscription] = useState(null);
  const [moduleOrganization, setModuleOrganization] = useState(null);
  const [activeFeatures, setActiveFeatures] = useState(null);
  const handleSubscriptionChanged = useCallback(
    async (message) => {
      showNotification(message);
      await refreshOrganizations();
    },
    [refreshOrganizations, showNotification],
  );
  const handleSubscriptionError = useCallback(
    (message) => showNotification(message, "error"),
    [showNotification],
  );
  const saved = async (message) => {
    setForm({ open: false, item: null });
    showNotification(message);
    await list.refresh();
  };
  const deactivate = async () => {
    try {
      await runWithLoadingBackdrop(
        async () => {
          const r = await fetch(`/api/organizations/${confirm.id}`, { method: "DELETE" });
          const b = await r.json();
          if (!r.ok) throw new Error(b.message);
          showNotification(b.message);
          await refreshOrganizations();
        },
        { message: "Menonaktifkan organisasi..." },
      );
    } catch (e) {
      showNotification(e.message, "error");
    } finally {
      setConfirm(null);
    }
  };
  const actions = (item) => [
    {
      key: "modules",
      icon: <SettingOutlined />,
      label: "Kelola fitur",
      onClick: () => setModuleOrganization(item),
    },
    {
      key: "edit",
      icon: <EditOutlined />,
      label: "Edit",
      onClick: () => setForm({ open: true, item }),
    },
    {
      key: "renew",
      icon: <SyncOutlined />,
      label: "Perpanjang masa akses",
      onClick: () => setSubscription(item),
    },
    { type: "divider" },
    {
      key: "deactivate",
      danger: true,
      disabled: !item.is_active,
      icon: <StopOutlined />,
      label: "Nonaktifkan organisasi",
      onClick: () => setConfirm(item),
    },
  ];
  const accessStatus = (item) => (
    <CompactInfoChip wrap status={item.is_active ? item.subscription_status : "inactive"} />
  );
  const accessEnd = (item) =>
    item.subscription_status === "grace"
      ? item.subscription_grace_ends_on || item.subscription_ends_on
      : item.subscription_ends_on;
  const columns = [
    {
      title: "Nama organisasi",
      dataIndex: "name",
      width: 230,
      render: (value) => (
        <FontStyle fontSize={13} fontWeight={600}>
          {value}
        </FontStyle>
      ),
    },
    { title: "Lokasi aktif", dataIndex: "location_count", width: 100, align: "center" },
    { title: "Akun HRD", dataIndex: "admin_count", width: 100, align: "center" },
    {
      title: "Akses berakhir",
      key: "access_end",
      width: 150,
      render: (_, item) => (accessEnd(item) ? fmt(accessEnd(item)) : "Belum diatur"),
    },
    {
      title: "Status akses",
      key: "effective_status",
      width: 165,
      render: (_, item) => accessStatus(item),
    },
    {
      title: "Fitur aktif",
      key: "active_features",
      width: 200,
      render: (_, item) => <ActiveFeatures organization={item} onShow={setActiveFeatures} />,
    },
    {
      title: "Aksi",
      key: "action",
      fixed: "right",
      width: 72,
      render: (_, item) => (
        <RowActionMenu items={actions(item)} triggerLabel={"Aksi untuk " + item.name} />
      ),
    },
  ];
  const card = (item) => (
    <Box sx={{ minWidth: 0 }}>
      <FontStyle fontSize={14} fontWeight={600}>
        {item.name}
      </FontStyle>
      <ReportCardFields
        stacked
        fields={[
          ["Lokasi aktif", item.location_count],
          ["Akun HRD", item.admin_count],
          ["Akses berakhir", accessEnd(item) ? fmt(accessEnd(item)) : "Belum diatur"],
          ["Status akses", accessStatus(item)],
          [
            "Fitur aktif",
            <ActiveFeatures key="active-features" organization={item} onShow={setActiveFeatures} />,
          ],
        ]}
      />
      <Box sx={{ mt: 2, pt: 1.5, borderTop: 1, borderColor: "divider" }}>
        <RowActionMenu
          items={actions(item)}
          triggerLabel={"Aksi untuk " + item.name}
          buttonLabel="Aksi organisasi"
          fullWidth
        />
      </Box>
    </Box>
  );
  return (
    <Box sx={{ display: "grid", gap: 3 }}>
      <PageHeader
        title="Organisasi"
        description="Kelola identitas organisasi, masa akses SITOU, dan fitur yang tersedia."
        action={
          <Button
            type="primary"
            icon={<PlusOutlined />}
            onClick={() => setForm({ open: true, item: null })}
          >
            Tambah organisasi
          </Button>
        }
      />
      <OperationalFilterSection
        title="Filter organisasi"
        description="Cari dan saring daftar organisasi sesuai kebutuhan."
        searchLabel="Cari organisasi"
        searchPlaceholder="Nama organisasi"
        statusLabel="Status organisasi"
        search={list.search}
        onSearchChange={list.setSearch}
        status={list.status}
        onStatusChange={list.setStatus}
        onRefresh={list.refresh}
      />
      <DataPanel
        title="Daftar organisasi"
        description="Lihat lokasi aktif, akun HRD, masa akses, dan fitur aktif setiap organisasi."
      >
        <ResponsiveDataView
          scrollX={1020}
          cardMediaQuery="(max-width:1199px)"
          cardColumns="repeat(auto-fit, minmax(min(100%, 310px), 1fr))"
          data={list.data}
          columns={columns}
          loading={list.loading}
          error={list.error}
          onRetry={list.refresh}
          pagination={list.pagination}
          onPageChange={list.setPage}
          renderCard={card}
        />
      </DataPanel>
      <OrganizationForm
        open={form.open}
        item={form.item}
        onClose={() => setForm({ open: false, item: null })}
        onSaved={saved}
        onError={(m) => showNotification(m, "error")}
      />
      <OrganizationModulesModal
        organization={moduleOrganization}
        onClose={() => setModuleOrganization(null)}
        onSaved={async (message) => {
          setModuleOrganization(null);
          showNotification(message);
          await list.refresh();
        }}
        onError={(message) => showNotification(message, "error")}
      />
      <AppModal
        open={Boolean(activeFeatures)}
        title="Fitur aktif"
        description={activeFeatures?.name}
        icon="navigation:organization-settings"
        size="sm"
        onClose={() => setActiveFeatures(null)}
        footer={<Button onClick={() => setActiveFeatures(null)}>Tutup</Button>}
      >
        {activeFeatures && <ActiveFeatureList features={activeFeatures.features} />}
      </AppModal>
      <SubscriptionModal
        open={Boolean(subscription)}
        organization={subscription}
        onClose={() => setSubscription(null)}
        onChanged={handleSubscriptionChanged}
        onError={handleSubscriptionError}
      />
      <ConfirmDialog
        open={Boolean(confirm)}
        title="Nonaktifkan organisasi?"
        message={`Akun organisasi ${confirm?.name || ""} tidak dapat memakai SITOU setelah dinonaktifkan.`}
        confirmText="Nonaktifkan"
        danger
        onClose={() => setConfirm(null)}
        onConfirm={deactivate}
      />
      <Notification {...notification} onClose={closeNotification} />
    </Box>
  );
}
