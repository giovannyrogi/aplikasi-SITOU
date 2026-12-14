-- Katalog izin No Akun. Aktivasi organisasi dan pemberian paket tetap eksplisit.
INSERT INTO access_modules(code,name) VALUES ('finance','Keuangan');
INSERT INTO permissions(code,description) VALUES
  ('finance.accounts.read','Melihat master No Akun.'),
  ('finance.accounts.manage','Mengelola dan mengimpor master No Akun.');
INSERT INTO access_packages(code,module_code,name) VALUES
  ('finance_accounts_reader','finance','Lihat No Akun'),
  ('finance_accounts_manager','finance','Kelola No Akun');
INSERT INTO access_package_permissions(package_code,permission_id)
SELECT package.code,permission.id FROM access_packages package CROSS JOIN permissions permission
WHERE (package.code='finance_accounts_reader' AND permission.code='finance.accounts.read')
   OR (package.code='finance_accounts_manager' AND permission.code IN ('finance.accounts.read','finance.accounts.manage'));
