-- Aktivasi Bagan Akun mengikuti modul induk Keuangan.
-- Simpan konfigurasi lama untuk riwayat, dan lepas dependensi izin pada sakelar lama.
UPDATE access_package_permissions mapping
SET required_module_code = NULL
FROM access_packages package
JOIN permissions permission ON permission.code IN ('finance.accounts.read', 'finance.accounts.manage')
WHERE mapping.package_code = package.code
  AND mapping.permission_id = permission.id
  AND package.module_code = 'finance'
  AND mapping.required_module_code = 'finance_accounts';
