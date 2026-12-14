-- Aktivasi mandiri No Akun. Organisasi Keuangan yang sudah aktif tetap dapat mengaksesnya.
INSERT INTO access_modules(code,name) VALUES ('finance_accounts','No Akun');
INSERT INTO organization_modules(organization_id,module_code,is_enabled)
SELECT organization_id,'finance_accounts',true
FROM organization_modules
WHERE module_code='finance' AND is_enabled;

-- Paket versi ini mencakup No Akun. Buat versi baru untuk cakupan yang bertambah.
INSERT INTO access_packages(code,module_code,name)
VALUES ('finance_full_v1','finance','Akses Penuh Keuangan');
INSERT INTO access_package_permissions(package_code,permission_id)
SELECT 'finance_full_v1',id FROM permissions
WHERE code IN ('finance.accounts.read','finance.accounts.manage');
