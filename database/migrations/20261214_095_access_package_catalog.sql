ALTER TABLE access_packages
  ADD COLUMN scope_kind varchar(20) NOT NULL DEFAULT 'organization',
  ADD CONSTRAINT ck_access_packages_scope_kind CHECK (scope_kind IN ('organization','warehouse')),
  ADD COLUMN selection_group varchar(60);

UPDATE access_packages
SET scope_kind='warehouse'
WHERE code IN ('inventory_reader','inventory_manager','inventory_opening_corrector');

UPDATE access_packages
SET selection_group='finance'
WHERE code IN ('finance_full_v1','finance_accounts_manager','finance_accounts_reader');

ALTER TABLE access_package_permissions
  ADD COLUMN required_module_code varchar(40) REFERENCES access_modules(code);

UPDATE access_package_permissions mapping
SET required_module_code='finance_accounts'
FROM permissions permission
WHERE permission.id=mapping.permission_id
  AND permission.code IN ('finance.accounts.read','finance.accounts.manage');

COMMENT ON COLUMN access_packages.scope_kind IS 'Cakupan bawaan paket, seluruh organisasi atau gudang.';
COMMENT ON COLUMN access_packages.selection_group IS 'Paket dengan kelompok yang sama merupakan alternatif dalam satu akun.';
COMMENT ON COLUMN access_package_permissions.required_module_code IS 'Aktivasi fitur tambahan yang diperlukan oleh izin ini.';
