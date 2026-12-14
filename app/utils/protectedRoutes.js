import { ALL_ROLE_CODES, ROLES } from "@/app/constants/roles";

export const PUBLIC_PATHS = ["/login", "/forgot-password"];

export const PUBLIC_PATH_PREFIXES = ["/verify"];

export const PROTECTED_ROUTES = [
  // Halaman server memeriksa permission; master/laporan HRIS tetap mengikuti role lama.
  ...["items", "categories", "units", "warehouses"].map((kind) => ({
    path: `/master-data/inventory-${kind}`,
    roles: ALL_ROLE_CODES,
  })),
  { path: "/master-data/finance-accounts", roles: ALL_ROLE_CODES },
  { path: "/reports/inventory-stock", roles: ALL_ROLE_CODES },
  { path: "/reports/inventory-distribution", roles: ALL_ROLE_CODES },
  { path: "/inventory", roles: ALL_ROLE_CODES },
  {
    path: "/reports",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/profile",
    roles: ALL_ROLE_CODES,
  },
  {
    path: "/employee-dashboard",
    roles: [ROLES.EMPLOYEE],
  },
  {
    path: "/dashboard",
    roles: ALL_ROLE_CODES,
  },
  {
    path: "/master-data/organizations",
    roles: [ROLES.SUPERADMIN],
  },
  { path: "/organization-settings/attendance-point-access", roles: [ROLES.SUPERADMIN, ROLES.HRD] },
  { path: "/master-data/holiday-catalogs", roles: [ROLES.SUPERADMIN] },
  {
    path: "/master-data/admin-users",
    roles: [ROLES.SUPERADMIN],
  },
  {
    path: "/master-data",
    roles: [ROLES.SUPERADMIN, ROLES.HRD],
  },
  {
    path: "/employees",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/employee-assignments",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/employment-contracts",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/discipline",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/leave-requests",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/access",
    roles: [ROLES.SUPERADMIN, ROLES.HRD],
  },
  {
    path: "/organization-settings/disciplinary-actions",
    roles: [ROLES.SUPERADMIN, ROLES.HRD],
  },
  {
    path: "/organization-settings/leave-types",
    roles: [ROLES.SUPERADMIN, ROLES.HRD],
  },
  {
    path: "/organization-settings",
    roles: [ROLES.SUPERADMIN, ROLES.HRD, ROLES.LEADER],
  },
  {
    path: "/system/storage-maintenance",
    roles: [ROLES.SUPERADMIN],
  },
  {
    path: "/system/backups",
    roles: [ROLES.SUPERADMIN],
  },
];

export const isPublicPath = (pathname) =>
  PUBLIC_PATHS.includes(pathname) ||
  PUBLIC_PATH_PREFIXES.some((prefix) => pathname === prefix || pathname.startsWith(`${prefix}/`));

export const getAllowedRolesForPath = (pathname) => {
  const matchedRoute = PROTECTED_ROUTES.find(
    (route) => pathname === route.path || pathname.startsWith(`${route.path}/`),
  );

  return matchedRoute?.roles || ALL_ROLE_CODES;
};
