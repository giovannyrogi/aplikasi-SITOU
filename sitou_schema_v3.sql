-- ============================================================================
-- SITOU - PostgreSQL 18 schema v3
-- Sistem Informasi Teknologi dan Organisasi Unit - by Perumda Pasar Manado
-- Tujuan: HRIS multi-organisasi, siap dashboard saat ini dan mobile attendance.
-- Konvensi: seluruh waktu absolut memakai timestamptz; tanggal bisnis mengikuti
-- timezone organisasi. File privat disimpan di storage, database menyimpan metadata.
-- ============================================================================

BEGIN;

-- citext membuat email tidak peka huruf besar/kecil.
CREATE EXTENSION IF NOT EXISTS citext;
-- pg_trgm mempercepat pencarian nama/kode memakai ILIKE.
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Fungsi umum untuk mengisi updated_at tanpa mengulang logika di aplikasi.
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- ============================================================================
-- 1. ORGANISASI, FILE PRIVAT, BRANDING, DAN STRUKTUR ORGANISASI
-- ============================================================================

CREATE TABLE organizations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID internal organisasi.
  parent_id bigint REFERENCES organizations(id), -- Induk organisasi bila berbentuk grup/holding.
  name varchar(200) NOT NULL, -- Nama tampilan organisasi.
  legal_name varchar(250), -- Nama badan hukum lengkap.
  organization_type varchar(30) NOT NULL DEFAULT 'company' CHECK (organization_type IN ('holding','company','agency')), -- Jenis organisasi.
  timezone varchar(50) NOT NULL DEFAULT 'Asia/Makassar', -- Zona waktu untuk tanggal kerja dan rekap.
  locale varchar(10) NOT NULL DEFAULT 'id-ID', -- Lokal antarmuka dan format data.
  is_active boolean NOT NULL DEFAULT true, -- Status administratif organisasi; masa akses SITOU diperiksa dari organization_subscriptions.
  settings jsonb NOT NULL DEFAULT '{}'::jsonb, -- Konfigurasi tambahan noninti yang tervalidasi aplikasi.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu pembuatan record.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu perubahan terakhir.
  CONSTRAINT uq_organizations_tenant_id UNIQUE (id)
);
COMMENT ON TABLE organizations IS 'Identitas organisasi. Histori masa penggunaan SITOU disimpan pada organization_subscriptions.';

CREATE TABLE organization_subscriptions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID unik setiap periode langganan atau masa penggunaan SITOU.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik periode langganan.
  starts_on date NOT NULL, -- Tanggal pertama organisasi boleh menggunakan SITOU pada periode ini.
  ends_on date NOT NULL, -- Tanggal terakhir organisasi boleh menggunakan SITOU pada periode ini dan bersifat inklusif.
  grace_ends_on date, -- Akhir masa tenggang setelah ends_on; NULL berarti tidak ada masa tenggang.
  status varchar(20) NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','active','grace','expired','suspended','cancelled')), -- Status periode langganan.
  notes text, -- Catatan perpanjangan, penghentian, atau informasi administratif lainnya.
  created_by_user_id bigint, -- User superadmin pembuat periode; foreign key ditambahkan setelah tabel users dibuat.
  request_id uuid, -- Kunci idempotensi mutation pembentukan periode; NULL hanya untuk backfill/migration.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu record periode langganan dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu record periode langganan terakhir diubah.
  CONSTRAINT uq_organization_subscriptions_org_id UNIQUE (organization_id,id),
  CONSTRAINT uq_organization_subscriptions_request UNIQUE (organization_id,request_id),
  CONSTRAINT ck_organization_subscription_dates CHECK (ends_on >= starts_on),
  CONSTRAINT ck_organization_subscription_grace CHECK (grace_ends_on IS NULL OR grace_ends_on >= ends_on),
  CONSTRAINT ex_organization_subscriptions_period EXCLUDE USING gist (
    organization_id WITH =,
    daterange(starts_on,COALESCE(grace_ends_on,ends_on),'[]') WITH &&
  ) WHERE (status NOT IN ('suspended','cancelled'))
);
COMMENT ON TABLE organization_subscriptions IS 'Histori masa penggunaan SITOU per organisasi; perpanjangan membuat record baru dan tidak menimpa periode lama.';

-- Mempercepat pemeriksaan akses organisasi dan pembacaan histori langganan.
CREATE INDEX ix_organization_subscriptions_access
ON organization_subscriptions(organization_id,status,starts_on,ends_on,grace_ends_on);

-- Mempercepat dashboard daftar organisasi aktif yang segera berakhir.
CREATE INDEX ix_organization_subscriptions_expiring
ON organization_subscriptions(ends_on,organization_id)
WHERE status = 'active';

CREATE TABLE stored_files (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID metadata file privat.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Pemilik file dan batas organisasi.
  employee_id bigint, -- Pegawai pemilik file bila file merupakan dokumen kepegawaian.
  onboarding_draft_id bigint, -- Draft onboarding pemilik file sebelum pegawai difinalisasi.
  lifecycle_status varchar(20) NOT NULL DEFAULT 'active', -- draft, active, deleted, purged, retained, atau quarantined.
  draft_slot varchar(100), -- Slot stabil file pada draft onboarding.
  storage_provider varchar(30) NOT NULL DEFAULT 'local_private' CHECK (storage_provider IN ('local_private','s3','r2','azure_blob','other')), -- Backend penyimpanan.
  object_key text NOT NULL, -- Kunci relatif privat; bukan URL publik atau path absolut.
  original_name text NOT NULL, -- Nama file saat diunggah pengguna.
  mime_type varchar(150) NOT NULL, -- MIME type hasil validasi server.
  size_bytes bigint NOT NULL CHECK (size_bytes >= 0), -- Ukuran file untuk limit dan audit.
  sha256 char(64), -- Hash integritas dan deteksi duplikasi.
  malware_scan_status varchar(24) NOT NULL DEFAULT 'legacy_unscanned' CONSTRAINT ck_stored_files_malware_scan_status CHECK (malware_scan_status IN ('pending','clean','infected','scan_error','legacy_unscanned')), -- Status antivirus byte file.
  malware_scanned_at timestamptz, -- Waktu pemeriksaan antivirus terakhir.
  malware_scan_engine varchar(80), -- Engine dan versi antivirus.
  malware_signature text, -- Nama signature bila ancaman ditemukan.
  category varchar(40) NOT NULL CONSTRAINT ck_stored_files_category CHECK (category IN ('logo','employee_photo','attendance_photo','medical_letter','leave_attachment','contract','assignment_decree','discipline_letter','identity','education','employee_import_source','other','inventory_item_photo','inventory_transaction_attachment')), -- Kelompok kegunaan file.
  is_confidential boolean NOT NULL DEFAULT true, -- Menandai file membutuhkan izin sensitif.
  uploaded_by_user_id bigint, -- User pengunggah; FK ditambahkan setelah tabel users.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu file diregistrasikan.
  deleted_at timestamptz, -- Soft delete metadata; objek dihapus melalui retention job.
  CONSTRAINT uq_stored_files_org_id UNIQUE (organization_id,id),
  CONSTRAINT uq_stored_files_object UNIQUE (storage_provider,object_key),
  CONSTRAINT ck_stored_files_key CHECK (object_key !~ '(^/|\\.\\.)')
);
COMMENT ON TABLE stored_files IS 'Metadata file privat. Byte file tidak disimpan di tabel dan hanya diakses melalui API berizin.';
CREATE INDEX ix_stored_files_malware_scan_pending ON stored_files(organization_id,malware_scan_status,id)
  WHERE lifecycle_status IN ('draft','active') AND malware_scan_status IN ('pending','scan_error','legacy_unscanned');

CREATE TABLE file_purge_jobs (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  stored_file_id bigint NOT NULL,
  object_key text NOT NULL,
  status varchar(20) NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','processing','retry','completed','failed','cancelled')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts>=0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  last_error_code varchar(80),
  created_at timestamptz NOT NULL DEFAULT now(),
  started_at timestamptz,
  completed_at timestamptz,
  CONSTRAINT fk_file_purge_job_file FOREIGN KEY (organization_id,stored_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_file_purge_job_key CHECK (object_key !~ '(^/|\.\.)')
);
CREATE UNIQUE INDEX uq_file_purge_jobs_pending_file ON file_purge_jobs(organization_id,stored_file_id)
  WHERE status IN ('queued','processing','retry');
CREATE INDEX ix_file_purge_jobs_ready ON file_purge_jobs(next_attempt_at,id)
  WHERE status IN ('queued','retry');

CREATE TABLE security_rate_limit_buckets (
  action varchar(80) NOT NULL,
  bucket_key char(64) NOT NULL,
  window_started_at timestamptz NOT NULL,
  request_count integer NOT NULL DEFAULT 0 CHECK (request_count>=0),
  expires_at timestamptz NOT NULL,
  PRIMARY KEY(action,bucket_key,window_started_at)
);
CREATE INDEX ix_security_rate_limit_expiry ON security_rate_limit_buckets(expires_at);

CREATE TABLE organization_branding (
  organization_id bigint PRIMARY KEY REFERENCES organizations(id) ON DELETE CASCADE, -- Organisasi pemilik branding.
  logo_file_id bigint NOT NULL, -- Logo organisasi pada stored_files.
  primary_color varchar(7) DEFAULT '#E30613' CHECK (primary_color ~ '^#[0-9A-Fa-f]{6}$'), -- Warna utama heksadesimal.
  secondary_color varchar(7) DEFAULT '#FFFFFF' CHECK (secondary_color ~ '^#[0-9A-Fa-f]{6}$'), -- Warna sekunder heksadesimal.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu branding terakhir diubah.
  CONSTRAINT fk_branding_logo FOREIGN KEY (organization_id,logo_file_id) REFERENCES stored_files(organization_id,id)
);
COMMENT ON TABLE organization_branding IS 'Logo dan warna berbeda untuk setiap organisasi.';

CREATE TABLE locations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID kantor/cabang/unit pasar/lokasi kerja.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik lokasi.
  parent_location_id bigint, -- Lokasi induk untuk hierarki area.
  name varchar(200) NOT NULL, -- Nama lokasi.
  location_type varchar(30) NOT NULL DEFAULT 'branch' CHECK (location_type IN ('head_office','branch','market','site','warehouse','other')), -- Jenis lokasi.
  address text, -- Alamat lengkap lokasi.
  latitude numeric(10,7) CHECK (latitude BETWEEN -90 AND 90), -- Koordinat pusat informatif.
  longitude numeric(10,7) CHECK (longitude BETWEEN -180 AND 180), -- Koordinat pusat informatif.
  logo_file_id bigint, -- Logo khusus lokasi bila berbeda; NULL memakai logo organisasi.
  operational_from date NOT NULL DEFAULT current_date, -- Tanggal lokasi mulai beroperasi atau mulai digunakan dalam struktur organisasi.
  operational_until date, -- Tanggal terakhir lokasi beroperasi; NULL berarti masih beroperasi.
  is_active boolean NOT NULL DEFAULT true, -- Menentukan apakah lokasi boleh dipilih pada transaksi dan penempatan baru.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu record dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu record terakhir diubah.
  CONSTRAINT uq_locations_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_locations_parent FOREIGN KEY (organization_id,parent_location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT fk_locations_logo FOREIGN KEY (organization_id,logo_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_locations_operational_dates CHECK (operational_until IS NULL OR operational_until >= operational_from)
);
COMMENT ON TABLE locations IS 'Kantor pusat, cabang, pasar, site, dan lokasi kerja; periode tanggal menunjukkan umur operasional, bukan masa langganan SITOU.';

CREATE TABLE organization_unit_types (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID master jenis unit organisasi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik jenis unit.
  name varchar(100) NOT NULL, -- Nama jenis yang ditampilkan pada UI.
  description text, -- Penjelasan penggunaan jenis unit.
  sort_order smallint NOT NULL DEFAULT 100, -- Urutan pilihan pada UI.
  is_active boolean NOT NULL DEFAULT true, -- Jenis nonaktif dipertahankan untuk histori.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu diubah.
  CONSTRAINT uq_organization_unit_types_org_id UNIQUE (organization_id,id),
  CONSTRAINT ck_organization_unit_types_name CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  CONSTRAINT ck_organization_unit_types_sort_order CHECK (sort_order >= 0)
);
COMMENT ON TABLE organization_unit_types IS 'Master jenis struktur organisasi yang dapat disesuaikan pada setiap organisasi.';
CREATE UNIQUE INDEX uq_organization_unit_types_org_name_ci ON organization_unit_types(organization_id,lower(btrim(name)));
CREATE INDEX ix_organization_unit_types_active_list ON organization_unit_types(organization_id,sort_order,name,id) WHERE is_active=true;

CREATE TABLE organization_units (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID unit organisasi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik unit.
  parent_unit_id bigint, -- Unit induk untuk struktur bertingkat.
  name varchar(200) NOT NULL, -- Nama unit/divisi/departemen.
  unit_type_id bigint NOT NULL, -- Jenis unit dari master fleksibel milik organisasi yang sama.
  is_active boolean NOT NULL DEFAULT true, -- Status master unit.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu diubah.
  CONSTRAINT uq_units_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_units_parent FOREIGN KEY (organization_id,parent_unit_id) REFERENCES organization_units(organization_id,id),
  CONSTRAINT fk_organization_units_type FOREIGN KEY (organization_id,unit_type_id) REFERENCES organization_unit_types(organization_id,id)
);
COMMENT ON TABLE organization_units IS 'Struktur organisasi bertingkat dengan klasifikasi fleksibel dari organization_unit_types dan cakupan lokasi many-to-many.';
CREATE INDEX ix_organization_units_type ON organization_units(organization_id,unit_type_id);

CREATE TABLE organization_unit_locations (
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi pada relasi.
  organization_unit_id bigint NOT NULL, -- Divisi/unit yang beroperasi di lokasi.
  location_id bigint NOT NULL, -- Cabang/lokasi tempat unit beroperasi.
  is_primary boolean NOT NULL DEFAULT false, -- Menandai lokasi utama unit.
  active_from date NOT NULL, -- Awal relasi berlaku dan wajib ditentukan eksplisit.
  active_until date, -- Akhir relasi berlaku.
  PRIMARY KEY (organization_id,organization_unit_id,location_id,active_from),
  CONSTRAINT fk_unit_locations_unit FOREIGN KEY (organization_id,organization_unit_id) REFERENCES organization_units(organization_id,id),
  CONSTRAINT fk_unit_locations_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT ck_unit_locations_dates CHECK (active_until IS NULL OR active_until >= active_from),
  CONSTRAINT ex_unit_locations_period EXCLUDE USING gist (
    organization_id WITH =,
    organization_unit_id WITH =,
    location_id WITH =,
    daterange(active_from,COALESCE(active_until,'infinity'::date),'[]') WITH &&
  )
);
COMMENT ON TABLE organization_unit_locations IS 'Relasi periode many-to-many agar satu unit dapat beroperasi di beberapa lokasi tanpa menimpa histori.';
COMMENT ON COLUMN organization_unit_locations.active_from IS 'Tanggal efektif eksplisit ketika unit mulai beroperasi pada lokasi; tidak memakai tanggal pencatatan otomatis.';

CREATE TABLE positions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID master jabatan.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik jabatan.
  name varchar(200) NOT NULL, -- Nama jabatan.
  grade varchar(50), -- Golongan/grade opsional.
  level_no smallint, -- Urutan level untuk laporan struktur.
  is_managerial boolean NOT NULL DEFAULT false, -- Penanda jabatan pimpinan/manajerial.
  is_active boolean NOT NULL DEFAULT true, -- Status master jabatan.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu diubah.
  CONSTRAINT uq_positions_org_id UNIQUE (organization_id,id)
);
COMMENT ON TABLE positions IS 'Master jabatan terpisah dari pegawai agar histori rolling, mutasi, promosi, dan demosi tetap utuh.';

-- ============================================================================
-- 2. USER, ROLE, DAN BATAS AKSES
-- ============================================================================

CREATE TABLE users (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  username citext NOT NULL UNIQUE,
  password_hash text,
  is_active boolean NOT NULL DEFAULT true,
  credential_version integer NOT NULL DEFAULT 1 CHECK (credential_version > 0),
  last_login_at timestamptz,
  last_login_ip inet,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE users IS 'Kredensial global. Identitas berasal dari profil pegawai atau profil platform.';

CREATE TABLE platform_user_profiles (
  user_id bigint PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  full_name varchar(200) NOT NULL,
  email citext,
  whatsapp varchar(30),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ck_platform_profiles_whatsapp CHECK (whatsapp IS NULL OR whatsapp ~ '^\+628[1-9][0-9]{7,10}$')
);
CREATE UNIQUE INDEX uq_platform_profiles_email ON platform_user_profiles(email) WHERE email IS NOT NULL;
CREATE UNIQUE INDEX uq_platform_profiles_whatsapp ON platform_user_profiles(whatsapp) WHERE whatsapp IS NOT NULL;
COMMENT ON TABLE platform_user_profiles IS 'Identitas Superadmin/platform yang tidak memiliki profil pegawai organisasi.';
ALTER TABLE organization_subscriptions
  ADD CONSTRAINT fk_organization_subscriptions_creator
  FOREIGN KEY (created_by_user_id) REFERENCES users(id);

ALTER TABLE stored_files
  ADD CONSTRAINT fk_stored_files_uploader FOREIGN KEY (uploaded_by_user_id) REFERENCES users(id);

ALTER TABLE stored_files
  ADD COLUMN deleted_by_user_id bigint REFERENCES users(id),
  ADD COLUMN deletion_reason_code varchar(40),
  ADD COLUMN content_purged_at timestamptz,
  ADD COLUMN retained_at timestamptz,
  ADD COLUMN retained_by_user_id bigint REFERENCES users(id),
  ADD COLUMN retention_reason text,
  ADD COLUMN quarantined_at timestamptz,
  ADD CONSTRAINT ck_stored_files_lifecycle_status
    CHECK (lifecycle_status IN ('draft','active','deleted','purged','retained','quarantined')),
  ADD CONSTRAINT ck_stored_files_lifecycle_consistency CHECK (
    (lifecycle_status='draft' AND onboarding_draft_id IS NOT NULL
      AND draft_slot IS NOT NULL AND deleted_at IS NULL AND content_purged_at IS NULL)
    OR (lifecycle_status='active' AND deleted_at IS NULL AND content_purged_at IS NULL)
    OR (lifecycle_status='deleted' AND deleted_at IS NOT NULL AND content_purged_at IS NULL)
    OR (lifecycle_status='purged' AND deleted_at IS NOT NULL AND content_purged_at IS NOT NULL)
    OR (lifecycle_status='retained' AND deleted_at IS NOT NULL AND retained_at IS NOT NULL AND content_purged_at IS NULL)
    OR (lifecycle_status='quarantined' AND quarantined_at IS NOT NULL AND content_purged_at IS NULL)
  );

CREATE TABLE roles (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID role.
  code varchar(40) NOT NULL UNIQUE, -- Kode role stabil: superadmin, leader, hrd, employee.
  name varchar(100) NOT NULL, -- Nama role untuk UI.
  scope varchar(20) NOT NULL CHECK (scope IN ('platform','organization','self')), -- Cakupan role.
  description text, -- Penjelasan kewenangan role.
  is_system boolean NOT NULL DEFAULT false -- Role bawaan tidak boleh dihapus sembarang.
);
COMMENT ON TABLE roles IS 'Role dasar platform: superadmin, pimpinan, HRD, dan pegawai.';

CREATE TABLE permissions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID permission.
  code varchar(100) NOT NULL UNIQUE, -- Kode permission modul.aksi.
  description text -- Penjelasan hak akses.
);
COMMENT ON TABLE permissions IS 'Hak akses granular yang wajib diperiksa server, bukan hanya disembunyikan di UI.';

CREATE TABLE role_permissions (
  role_id bigint NOT NULL REFERENCES roles(id) ON DELETE CASCADE, -- Role penerima izin.
  permission_id bigint NOT NULL REFERENCES permissions(id) ON DELETE CASCADE, -- Izin yang diberikan.
  PRIMARY KEY (role_id,permission_id)
);
COMMENT ON TABLE role_permissions IS 'Relasi role dan permission.';

CREATE TABLE user_organization_roles (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID penugasan role.
  user_id bigint NOT NULL REFERENCES users(id) ON DELETE CASCADE, -- Akun yang menerima role.
  organization_id bigint REFERENCES organizations(id) ON DELETE CASCADE, -- Organisasi; NULL hanya untuk superadmin platform.
  role_id bigint NOT NULL REFERENCES roles(id), -- Role yang diberikan.
  location_scope_mode varchar(20) NOT NULL DEFAULT 'selected' CHECK (location_scope_mode IN ('all','selected')), -- Mode eksplisit mencegah akses penuh karena scope kosong.
  active_from timestamptz NOT NULL DEFAULT now(), -- Awal role berlaku.
  active_until timestamptz, -- Akhir role berlaku.
  created_by_user_id bigint REFERENCES users(id), -- Superadmin/HRD pemberi role.
  CONSTRAINT uq_user_org_roles_org_id UNIQUE (organization_id,id),
  CONSTRAINT ck_user_roles_dates CHECK (active_until IS NULL OR active_until > active_from)
);
COMMENT ON TABLE user_organization_roles IS 'Role akun per organisasi; organization_id NULL hanya untuk role platform.';
CREATE UNIQUE INDEX uq_user_org_role ON user_organization_roles(user_id,organization_id,role_id) WHERE organization_id IS NOT NULL;
CREATE UNIQUE INDEX uq_user_platform_role ON user_organization_roles(user_id,role_id) WHERE organization_id IS NULL;
CREATE INDEX ix_user_roles_active ON user_organization_roles(organization_id,user_id,active_until);

CREATE TABLE user_location_scopes (
  user_organization_role_id bigint NOT NULL REFERENCES user_organization_roles(id) ON DELETE CASCADE, -- Role organisasi yang dibatasi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi eksplisit.
  location_id bigint NOT NULL, -- Lokasi yang boleh diakses akun.
  PRIMARY KEY (user_organization_role_id,location_id),
  CONSTRAINT fk_user_location_role FOREIGN KEY (organization_id,user_organization_role_id) REFERENCES user_organization_roles(organization_id,id),
  CONSTRAINT fk_user_location_scope FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id)
);
COMMENT ON TABLE user_location_scopes IS 'Pembatas akses lokasi bagi admin/pimpinan bila tidak berhak melihat seluruh organisasi.';

-- ============================================================================
-- 3. DATA PEGAWAI DAN HISTORI KEPEGAWAIAN
-- ============================================================================

CREATE TABLE employees (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID pegawai internal.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik pegawai.
  employee_no varchar(60) NOT NULL, -- NIP; teks agar nol awal tidak hilang.
  user_id bigint UNIQUE REFERENCES users(id), -- Akun self-service pegawai bila sudah dibuat.
  full_name varchar(200) NOT NULL, -- Nama lengkap.
  preferred_name varchar(100), -- Nama panggilan.
  national_id varchar(30) NOT NULL CONSTRAINT ck_employees_national_id CHECK (national_id ~ '^[0-9]{16}$'), -- NIK canonical 16 digit wajib; akses wajib dimasking sesuai permission.
  birth_place varchar(120), -- Tempat lahir.
  birth_date date, -- Tanggal lahir; umur dihitung saat query.
  gender varchar(20) CHECK (gender IN ('male','female','other','undisclosed')), -- Jenis kelamin terstruktur.
  religion varchar(50), -- Agama sesuai data administrasi.
  marital_status varchar(30) CONSTRAINT ck_employees_marital_status CHECK (marital_status IS NULL OR marital_status IN ('single','married','divorced','widowed')), -- Status perkawinan memakai kode stabil; label UI berbahasa Indonesia.
  blood_type varchar(3), -- Golongan darah.
  nationality varchar(60) NOT NULL DEFAULT 'Indonesia', -- Kewarganegaraan.
  joined_date date, -- Tanggal pertama bergabung untuk hitung masa kerja.
  employment_status varchar(30) NOT NULL DEFAULT 'draft' CONSTRAINT ck_employees_employment_status CHECK (employment_status IN ('draft','active','probation','suspended','terminated','retired','deceased')), -- Status hubungan kerja; cuti dan izin berasal dari leave_requests.
  termination_date date, -- Tanggal hubungan kerja berakhir.
  termination_reason text, -- Alasan pengakhiran.
  profile_photo_file_id bigint, -- Foto profil privat.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu data dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu data diubah.
  deleted_at timestamptz, -- Soft delete untuk mencegah hilangnya histori.
  CONSTRAINT uq_employees_org_number UNIQUE (organization_id,employee_no),
  CONSTRAINT uq_employees_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_employees_photo FOREIGN KEY (organization_id,profile_photo_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_employees_dates CHECK (termination_date IS NULL OR joined_date IS NULL OR termination_date >= joined_date)
);
COMMENT ON TABLE employees IS 'Profil inti pegawai. Posisi, lokasi, dan divisi saat ini berasal dari histori employee_assignments.';
ALTER TABLE stored_files
  ADD CONSTRAINT fk_stored_files_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id);
CREATE INDEX ix_stored_files_employee ON stored_files(organization_id,employee_id,created_at DESC) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX uq_employees_org_number_normalized ON employees(organization_id,upper(btrim(employee_no)));
CREATE UNIQUE INDEX uq_employees_org_nik ON employees(organization_id,national_id) WHERE national_id IS NOT NULL;
CREATE INDEX ix_employees_org_status ON employees(organization_id,employment_status,id) WHERE deleted_at IS NULL;
CREATE INDEX ix_employees_name_trgm ON employees USING gin(full_name gin_trgm_ops) WHERE deleted_at IS NULL;
CREATE INDEX ix_employees_org_joined ON employees(organization_id,joined_date DESC) WHERE deleted_at IS NULL;

CREATE TABLE employee_contacts (
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint PRIMARY KEY, -- Pegawai pemilik kontak.
  personal_email citext, -- Email pribadi.
  work_email citext, -- Email organisasi.
  phone varchar(30), -- Nomor telepon.
  whatsapp varchar(30), -- Nomor WhatsApp E.164 Indonesia, misalnya +628123456789.
  ktp_address text, -- Alamat sesuai KTP.
  domicile_address text, -- Alamat domisili.
  village varchar(100), -- Kelurahan/desa.
  district varchar(100), -- Kecamatan.
  city varchar(100), -- Kota/kabupaten.
  province varchar(100), -- Provinsi.
  postal_code varchar(10), -- Kode pos.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu perubahan terakhir.
  CONSTRAINT fk_employee_contacts_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT ck_employee_contacts_whatsapp_e164 CHECK (whatsapp IS NULL OR whatsapp ~ '^\+628[1-9][0-9]{7,10}$')
);
COMMENT ON TABLE employee_contacts IS 'Kontak dan alamat pegawai; dipisahkan agar hak akses data sensitif lebih mudah.';

CREATE TABLE employee_identifiers (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID identitas administrasi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pemilik identitas.
  identifier_type varchar(40) NOT NULL CHECK (identifier_type IN ('bpjs_health','bpjs_employment','tax_npwp','family_card','passport','other')), -- Jenis nomor identitas selain KTP yang tetap bersumber dari employees.national_id.
  identifier_label varchar(100), -- Nama identitas khusus ketika jenisnya other.
  identifier_value varchar(100) NOT NULL, -- Nilai nomor; wajib dimasking pada list umum.
  issued_at date, -- Tanggal diterbitkan.
  expires_at date, -- Tanggal kedaluwarsa.
  is_verified boolean NOT NULL DEFAULT false, -- Status verifikasi HRD.
  document_file_id bigint, -- Foto atau PDF identitas privat.
  CONSTRAINT fk_employee_identifiers_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_employee_identifier_file FOREIGN KEY (organization_id,document_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT uq_employee_identifier UNIQUE (employee_id,identifier_type,identifier_value),
  CONSTRAINT ck_employee_identifier_label CHECK (identifier_type <> 'other' OR identifier_label IS NOT NULL)
);
COMMENT ON TABLE employee_identifiers IS 'BPJS Kesehatan, BPJS Ketenagakerjaan, NPWP, dan identitas lain.';
CREATE INDEX ix_identifiers_employee_type ON employee_identifiers(organization_id,employee_id,identifier_type);
CREATE INDEX ix_employee_identifiers_file ON employee_identifiers(organization_id,document_file_id) WHERE document_file_id IS NOT NULL;

CREATE TABLE employee_bank_accounts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID rekening.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik rekening.
  bank_name varchar(100) NOT NULL, -- Nama bank.
  account_number varchar(100) NOT NULL, -- Nomor rekening; wajib dimasking.
  account_holder varchar(200) NOT NULL, -- Nama pemilik rekening.
  is_primary boolean NOT NULL DEFAULT true, -- Rekening utama pembayaran.
  verified_at timestamptz, -- Waktu diverifikasi HRD.
  CONSTRAINT fk_bank_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE
);
COMMENT ON TABLE employee_bank_accounts IS 'Rekening pegawai sebagai data sangat sensitif.';
CREATE UNIQUE INDEX uq_employee_primary_bank ON employee_bank_accounts(employee_id) WHERE is_primary;

CREATE TABLE employee_dependents (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID anggota keluarga/tanggungan.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai terkait.
  relationship varchar(30) NOT NULL CONSTRAINT employee_dependents_relationship_check CHECK (relationship IN ('wife','husband','child','father','mother','sibling','father_in_law','mother_in_law','grandfather','grandmother','grandchild','guardian','other')), -- Hubungan keluarga eksplisit.
  full_name varchar(200) NOT NULL, -- Nama anggota keluarga.
  birth_date date, -- Tanggal lahir.
  national_id varchar(30), -- NIK anggota keluarga; data sensitif.
  is_dependent boolean NOT NULL DEFAULT true, -- Apakah menjadi tanggungan resmi.
  notes text, -- Catatan administrasi.
  CONSTRAINT fk_dependents_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE
);
COMMENT ON COLUMN employee_dependents.relationship IS 'Hubungan keluarga canonical: istri, suami, anak, ayah, ibu, saudara kandung, mertua, kakek, nenek, cucu, wali, atau lainnya.';
COMMENT ON TABLE employee_dependents IS 'Anggota keluarga dan tanggungan pegawai; data komunikasi dikelola melalui employee_emergency_contacts.';
CREATE INDEX ix_dependents_employee ON employee_dependents(organization_id,employee_id,relationship);

CREATE TABLE employee_emergency_contacts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID kontak darurat.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik kontak.
  full_name varchar(200) NOT NULL, -- Nama kontak darurat.
  relationship varchar(50), -- Hubungan dengan pegawai.
  phone varchar(30) NOT NULL, -- Nomor seluler E.164 Indonesia yang dapat dihubungi.
  address text, -- Alamat kontak bila diperlukan.
  is_primary boolean NOT NULL DEFAULT false, -- Penanda kontak pertama yang dihubungi.
  CONSTRAINT fk_emergency_contact_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT ck_employee_emergency_contacts_phone_e164 CHECK (phone ~ '^\+628[1-9][0-9]{7,10}$')
);
COMMENT ON TABLE employee_emergency_contacts IS 'Kontak darurat dapat berupa keluarga atau pihak lain.';
CREATE INDEX ix_emergency_contacts_employee ON employee_emergency_contacts(organization_id,employee_id,is_primary DESC);
CREATE UNIQUE INDEX uq_employee_primary_emergency_contact ON employee_emergency_contacts(employee_id) WHERE is_primary;

CREATE TABLE employee_social_accounts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID akun media sosial.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik akun.
  platform varchar(50) NOT NULL, -- Nama platform.
  handle_or_url text NOT NULL, -- Username atau URL akun.
  CONSTRAINT fk_social_account_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT uq_employee_social_account UNIQUE (employee_id,platform,handle_or_url)
);
COMMENT ON TABLE employee_social_accounts IS 'Akun media sosial pegawai bila memang diperlukan administrasi organisasi.';

CREATE TABLE employee_educations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID riwayat pendidikan.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik riwayat.
  education_level varchar(30) NOT NULL, -- Jenjang pendidikan.
  institution varchar(200), -- Nama institusi.
  field_of_study varchar(150), -- Jurusan/bidang studi.
  graduation_year smallint CHECK (graduation_year BETWEEN 1900 AND 2200), -- Tahun lulus.
  is_highest boolean NOT NULL DEFAULT false, -- Penanda pendidikan tertinggi.
  certificate_file_id bigint, -- Ijazah/sertifikat privat.
  CONSTRAINT ck_employee_education_details CHECK (
    (
      education_level IN ('Tidak/Belum Pernah Sekolah', 'Tidak/Belum Tamat SD')
      AND institution IS NULL
      AND field_of_study IS NULL
      AND graduation_year IS NULL
      AND certificate_file_id IS NULL
      AND is_highest
    )
    OR
    (
      education_level NOT IN ('Tidak/Belum Pernah Sekolah', 'Tidak/Belum Tamat SD')
      AND institution IS NOT NULL
      AND btrim(institution) <> ''
    )
  ),
  CONSTRAINT fk_education_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_education_file FOREIGN KEY (organization_id,certificate_file_id) REFERENCES stored_files(organization_id,id)
);
COMMENT ON TABLE employee_educations IS 'Riwayat pendidikan pegawai; tidak hanya satu kolom pendidikan terakhir.';
CREATE INDEX ix_educations_employee ON employee_educations(organization_id,employee_id,is_highest DESC);
CREATE UNIQUE INDEX uq_employee_highest_education ON employee_educations(employee_id) WHERE is_highest;

CREATE TABLE employee_skills (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID keahlian pegawai.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik keahlian.
  skill_name varchar(150) NOT NULL, -- Nama keahlian.
  proficiency_level varchar(30), -- Tingkat kemampuan sesuai kamus organisasi.
  notes text, -- Catatan pengalaman atau verifikasi.
  CONSTRAINT fk_employee_skill_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT uq_employee_skill UNIQUE (employee_id,skill_name)
);
COMMENT ON TABLE employee_skills IS 'Daftar keahlian pegawai untuk penempatan dan pengembangan.';

CREATE TABLE employee_certifications (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID sertifikasi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik sertifikasi.
  certification_name varchar(200) NOT NULL, -- Nama sertifikasi.
  issuer varchar(200), -- Lembaga penerbit.
  credential_no varchar(100), -- Nomor kredensial.
  issued_at date, -- Tanggal terbit.
  expires_at date, -- Tanggal kedaluwarsa.
  certificate_file_id bigint, -- File sertifikat privat.
  CONSTRAINT fk_certification_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_certification_file FOREIGN KEY (organization_id,certificate_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_certification_dates CHECK (expires_at IS NULL OR issued_at IS NULL OR expires_at >= issued_at)
);
COMMENT ON TABLE employee_certifications IS 'Sertifikasi profesional dan masa berlakunya.';
CREATE INDEX ix_certifications_expiring ON employee_certifications(organization_id,expires_at,employee_id) WHERE expires_at IS NOT NULL;

CREATE TABLE employee_documents (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID dokumen pegawai.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik dokumen.
  document_type varchar(50) NOT NULL, -- Jenis KTP, KK, kontrak, sertifikat, dan lain-lain.
  file_id bigint NOT NULL, -- Metadata file privat.
  issued_at date, -- Tanggal dokumen diterbitkan.
  expires_at date, -- Tanggal kedaluwarsa.
  verified_at timestamptz, -- Waktu verifikasi HRD.
  verified_by_user_id bigint REFERENCES users(id), -- HRD pemeriksa.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu unggah.
  CONSTRAINT uq_employee_documents_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_documents_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_documents_file FOREIGN KEY (organization_id,file_id) REFERENCES stored_files(organization_id,id)
);
COMMENT ON TABLE employee_documents IS 'Relasi dokumen privat dengan pegawai.';
CREATE INDEX ix_documents_employee_type ON employee_documents(organization_id,employee_id,document_type,expires_at);

CREATE TABLE employee_import_batches (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  source_file_id bigint NOT NULL,
  status varchar(20) NOT NULL DEFAULT 'uploaded' CHECK (status IN ('uploaded','validating','validated','committing','partially_committed','committed','failed','cancelled')),
  total_rows integer NOT NULL DEFAULT 0 CHECK (total_rows >= 0),
  valid_rows integer NOT NULL DEFAULT 0 CHECK (valid_rows >= 0),
  invalid_rows integer NOT NULL DEFAULT 0 CHECK (invalid_rows >= 0),
  total_employees integer NOT NULL DEFAULT 0 CHECK (total_employees >= 0),
  valid_employees integer NOT NULL DEFAULT 0 CHECK (valid_employees >= 0),
  invalid_employees integer NOT NULL DEFAULT 0 CHECK (invalid_employees >= 0),
  committed_employees integer NOT NULL DEFAULT 0 CHECK (committed_employees >= 0),
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  validated_at timestamptz,
  committed_at timestamptz,
  error_summary jsonb NOT NULL DEFAULT '{}'::jsonb,
  CONSTRAINT uq_employee_import_batches_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_employee_import_source FOREIGN KEY (organization_id,source_file_id) REFERENCES stored_files(organization_id,id)
);

CREATE TABLE employee_import_rows (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  batch_id bigint NOT NULL,
  row_number integer NOT NULL CHECK (row_number > 0),
  sheet_name varchar(40) NOT NULL DEFAULT 'Pegawai',
  entity_type varchar(40) NOT NULL DEFAULT 'employee',
  entity_ref varchar(100),
  employee_no varchar(60),
  raw_data jsonb NOT NULL,
  normalized_data jsonb,
  validation_errors jsonb NOT NULL DEFAULT '[]'::jsonb,
  status varchar(20) NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','valid','invalid','committed','skipped')),
  employee_id bigint,
  CONSTRAINT uq_employee_import_row UNIQUE (batch_id,sheet_name,row_number),
  CONSTRAINT fk_employee_import_row_batch FOREIGN KEY (organization_id,batch_id) REFERENCES employee_import_batches(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_employee_import_row_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id)
);
CREATE INDEX ix_employee_import_batches_status ON employee_import_batches(organization_id,status,created_at DESC);
CREATE INDEX ix_employee_import_rows_status ON employee_import_rows(organization_id,batch_id,status,row_number);
CREATE INDEX ix_employee_import_rows_employee ON employee_import_rows(organization_id,batch_id,employee_no,status,sheet_name,row_number);

CREATE TABLE employment_types (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID jenis hubungan kerja.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi; memungkinkan istilah berbeda per organisasi.
  name varchar(100) NOT NULL, -- Nama tampilan.
  requires_end_date boolean NOT NULL DEFAULT false, -- True: tanggal kedaluwarsa wajib; false: tidak digunakan. Penutupan histori tetap dipertahankan.
  is_active boolean NOT NULL DEFAULT true, -- Status master.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu diubah.
  CONSTRAINT uq_employment_types_org_id UNIQUE (organization_id,id)
);
COMMENT ON TABLE employment_types IS 'Jenis hubungan kerja dibuat per organisasi agar fleksibel.';

CREATE TABLE employment_contracts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID periode kontrak.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai terkait.
  employment_type_id bigint NOT NULL, -- Jenis hubungan kerja.
  contract_no varchar(100), -- Nomor kontrak.
  start_date date NOT NULL, -- Tanggal mulai kontrak.
  end_date date, -- Tanggal akhir kontrak.
  status varchar(20) NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','active','expired','terminated','renewed','cancelled')), -- Status periode kontrak; cancelled mempertahankan salah input sebagai histori audit.
  document_file_id bigint, -- Dokumen kontrak privat.
  notes text, -- Catatan HRD.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dicatat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Versi optimistik untuk koreksi kontrak.
  cancelled_at timestamptz, -- Waktu kontrak dibatalkan karena salah input.
  cancellation_reason text, -- Alasan pembatalan yang wajib diaudit.
  cancelled_by_user_id bigint REFERENCES users(id), -- Admin/HRD atau Superadmin pembatal.
  CONSTRAINT uq_contracts_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_contract_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_contract_type FOREIGN KEY (organization_id,employment_type_id) REFERENCES employment_types(organization_id,id),
  CONSTRAINT fk_contract_file FOREIGN KEY (organization_id,document_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_contract_dates CHECK (end_date IS NULL OR end_date >= start_date),
  CONSTRAINT ck_contract_cancellation CHECK (
    status <> 'cancelled'
    OR (cancelled_at IS NOT NULL AND cancellation_reason IS NOT NULL AND cancelled_by_user_id IS NOT NULL)
  )
);
COMMENT ON TABLE employment_contracts IS 'Seluruh histori kontrak; perpanjangan membuat baris baru dan tidak menimpa kontrak lama.';
CREATE INDEX ix_contracts_expiring ON employment_contracts(organization_id,end_date,employee_id) WHERE status = 'active' AND end_date IS NOT NULL;
CREATE INDEX ix_contracts_employee ON employment_contracts(organization_id,employee_id,start_date DESC);
CREATE TRIGGER trg_employment_contracts_updated_at BEFORE UPDATE ON employment_contracts FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE employee_onboarding_drafts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID draft form tambah pegawai.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  created_by_user_id bigint NOT NULL REFERENCES users(id), -- HRD/Superadmin pemilik draft.
  status varchar(20) NOT NULL DEFAULT 'active' CHECK (status IN ('active','finalizing','completed','discarded','expired')), -- Lifecycle draft.
  current_step smallint NOT NULL DEFAULT 0 CONSTRAINT ck_employee_onboarding_draft_current_step CHECK (current_step BETWEEN 0 AND 4), -- Step wizard terakhir (Profil, Pendidikan, Kontrak, Penempatan, Jadwal kerja).
  payload jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(payload)='object'), -- Nilai form sementara privat.
  version integer NOT NULL DEFAULT 1 CHECK (version > 0), -- Optimistic concurrency penyimpanan draft.
  submitted_employee_id bigint, -- Pegawai hasil finalisasi untuk idempotensi.
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '7 days'), -- Batas retensi draft.
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_employee_onboarding_drafts_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_employee_onboarding_draft_employee FOREIGN KEY (organization_id,submitted_employee_id) REFERENCES employees(organization_id,id)
);
CREATE UNIQUE INDEX uq_active_employee_onboarding_draft ON employee_onboarding_drafts(organization_id,created_by_user_id) WHERE status IN ('active','finalizing');
CREATE INDEX ix_employee_onboarding_drafts_expiry ON employee_onboarding_drafts(status,expires_at) WHERE status='active';
CREATE TRIGGER trg_employee_onboarding_drafts_updated_at BEFORE UPDATE ON employee_onboarding_drafts FOR EACH ROW EXECUTE FUNCTION set_updated_at();
ALTER TABLE stored_files ADD CONSTRAINT fk_stored_file_onboarding_draft FOREIGN KEY (organization_id,onboarding_draft_id) REFERENCES employee_onboarding_drafts(organization_id,id);
CREATE INDEX ix_stored_files_onboarding_draft ON stored_files(organization_id,onboarding_draft_id,category,created_at DESC) WHERE onboarding_draft_id IS NOT NULL AND deleted_at IS NULL;
CREATE UNIQUE INDEX uq_stored_files_active_draft_slot
  ON stored_files(organization_id,onboarding_draft_id,draft_slot)
  WHERE lifecycle_status='draft';
CREATE INDEX ix_stored_files_lifecycle_cleanup
  ON stored_files(organization_id,lifecycle_status,deleted_at,id)
  WHERE lifecycle_status IN ('deleted','purged');

CREATE TABLE employee_assignments (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID periode penempatan/rolling.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai yang ditempatkan.
  location_id bigint NOT NULL, -- Cabang/lokasi pada periode ini.
  organization_unit_id bigint NOT NULL, -- Divisi/unit pada periode ini.
  position_id bigint, -- Jabatan pada periode ini.
  supervisor_employee_id bigint, -- Atasan langsung pada periode ini.
  assignment_type varchar(25) NOT NULL DEFAULT 'primary' CHECK (assignment_type IN ('primary','acting','temporary','additional')), -- Jenis penugasan.
  change_type varchar(25) NOT NULL DEFAULT 'initial' CHECK (change_type IN ('initial','rotation','transfer','promotion','demotion','acting','correction')), -- Alasan klasifikasi perubahan.
  effective_from date NOT NULL, -- Tanggal awal inklusif.
  effective_until date, -- Tanggal akhir inklusif; NULL berarti aktif.
  decree_no varchar(100), -- Nomor SK/surat penempatan.
  document_file_id bigint, -- Dokumen pendukung.
  notes text, -- Alasan/catatan rolling.
  created_by_user_id bigint REFERENCES users(id), -- HRD pencatat.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu record dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Versi optimistik untuk koreksi penempatan.
  CONSTRAINT uq_assignments_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_assignment_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_assignment_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT fk_assignment_unit FOREIGN KEY (organization_id,organization_unit_id) REFERENCES organization_units(organization_id,id),
  CONSTRAINT fk_assignment_position FOREIGN KEY (organization_id,position_id) REFERENCES positions(organization_id,id),
  CONSTRAINT fk_assignment_supervisor FOREIGN KEY (organization_id,supervisor_employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_assignment_file FOREIGN KEY (organization_id,document_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_assignment_dates CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
CREATE TABLE employment_contract_document_versions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  employment_contract_id bigint NOT NULL,
  file_id bigint NOT NULL,
  version_no integer NOT NULL CHECK (version_no>0),
  is_current boolean NOT NULL DEFAULT true,
  correction_reason text,
  created_by_user_id bigint REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_contract_document_version UNIQUE (organization_id,employment_contract_id,version_no),
  CONSTRAINT fk_contract_document_version_contract FOREIGN KEY (organization_id,employment_contract_id) REFERENCES employment_contracts(organization_id,id),
  CONSTRAINT fk_contract_document_version_file FOREIGN KEY (organization_id,file_id) REFERENCES stored_files(organization_id,id)
);
CREATE UNIQUE INDEX uq_contract_document_current
  ON employment_contract_document_versions(organization_id,employment_contract_id) WHERE is_current;

CREATE TABLE employee_assignment_document_versions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  employee_assignment_id bigint NOT NULL,
  file_id bigint NOT NULL,
  version_no integer NOT NULL CHECK (version_no>0),
  is_current boolean NOT NULL DEFAULT true,
  correction_reason text,
  created_by_user_id bigint REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_assignment_document_version UNIQUE (organization_id,employee_assignment_id,version_no),
  CONSTRAINT fk_assignment_document_version_assignment FOREIGN KEY (organization_id,employee_assignment_id) REFERENCES employee_assignments(organization_id,id),
  CONSTRAINT fk_assignment_document_version_file FOREIGN KEY (organization_id,file_id) REFERENCES stored_files(organization_id,id)
);
CREATE UNIQUE INDEX uq_assignment_document_current
  ON employee_assignment_document_versions(organization_id,employee_assignment_id) WHERE is_current;

COMMENT ON TABLE employee_assignments IS 'Sumber histori lokasi, divisi, jabatan, atasan, mutasi, dan rolling pegawai.';
-- Satu pegawai hanya boleh mempunyai satu penempatan utama yang masih aktif.
CREATE UNIQUE INDEX uq_current_primary_assignment ON employee_assignments(employee_id)
WHERE effective_until IS NULL AND assignment_type='primary';
CREATE INDEX ix_assignments_employee_history ON employee_assignments(organization_id,employee_id,effective_from DESC);
CREATE INDEX ix_assignments_current_location ON employee_assignments(organization_id,location_id,employee_id) WHERE effective_until IS NULL AND assignment_type='primary';
CREATE INDEX ix_assignments_current_unit ON employee_assignments(organization_id,organization_unit_id,employee_id) WHERE effective_until IS NULL AND assignment_type='primary';
CREATE TRIGGER trg_employee_assignments_updated_at BEFORE UPDATE ON employee_assignments FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ============================================================================
-- 4. SHIFT FLEKSIBEL DAN JADWAL HARIAN
-- ============================================================================

CREATE TABLE work_shifts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID master shift.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik shift.
  code varchar(30) NOT NULL, -- Kode shift unik.
  name varchar(100) NOT NULL, -- Nama shift.
  shift_type varchar(20) NOT NULL CHECK (shift_type IN ('fixed','flexible','field','off')), -- Fixed punya jam pasti; flexible/field dinilai berdasar durasi/kebijakan.
  start_time time, -- Jam mulai target untuk fixed.
  end_time time, -- Jam selesai target untuk fixed.
  check_in_window_start time, -- Batas awal clock-in yang diterima.
  check_in_window_end time, -- Batas akhir clock-in yang diterima.
  required_work_minutes integer NOT NULL DEFAULT 0 CHECK (required_work_minutes >= 0), -- Durasi kerja wajib untuk flexible/field.
  break_minutes integer NOT NULL DEFAULT 0 CHECK (break_minutes >= 0), -- Durasi istirahat standar.
  crosses_midnight boolean NOT NULL DEFAULT false, -- Shift berakhir pada hari berikutnya.
  late_tolerance_minutes integer NOT NULL DEFAULT 0 CHECK (late_tolerance_minutes >= 0), -- Toleransi sebelum ditandai terlambat.
  early_leave_tolerance_minutes integer NOT NULL DEFAULT 0 CHECK (early_leave_tolerance_minutes >= 0), -- Toleransi pulang awal.
  overtime_threshold_minutes integer NOT NULL DEFAULT 0 CHECK (overtime_threshold_minutes >= 0), -- Minimal lewat jadwal sebelum jadi kandidat lembur.
  overtime_policy varchar(20) NOT NULL DEFAULT 'approval_required' CHECK (overtime_policy IN ('disabled','automatic','approval_required')), -- Pulang telat tidak selalu otomatis lembur.
  is_active boolean NOT NULL DEFAULT true, -- Status master shift.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu diubah.
  CONSTRAINT uq_work_shifts_code UNIQUE (organization_id,code),
  CONSTRAINT uq_work_shifts_org_id UNIQUE (organization_id,id),
  CONSTRAINT ck_fixed_shift_times CHECK (shift_type <> 'fixed' OR (start_time IS NOT NULL AND end_time IS NOT NULL))
);
COMMENT ON TABLE work_shifts IS 'Master shift tetap, fleksibel, lapangan, dan hari libur beserta toleransi.';

CREATE TABLE shift_patterns (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID pola mingguan/rotasi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik pola.
  code varchar(30) NOT NULL, -- Kode pola.
  name varchar(100) NOT NULL, -- Nama pola.
  cycle_days smallint NOT NULL DEFAULT 7 CHECK (cycle_days BETWEEN 1 AND 366), -- Panjang siklus pola.
  is_active boolean NOT NULL DEFAULT true, -- Status pola.
  CONSTRAINT uq_shift_patterns_code UNIQUE (organization_id,code),
  CONSTRAINT uq_shift_patterns_org_id UNIQUE (organization_id,id)
);
COMMENT ON TABLE shift_patterns IS 'Pola jadwal; mendukung Senin-Jumat maupun roster bergilir.';

CREATE TABLE shift_pattern_days (
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  shift_pattern_id bigint NOT NULL, -- Pola induk.
  day_no smallint NOT NULL CHECK (day_no BETWEEN 1 AND 366), -- Urutan hari dalam siklus.
  shift_id bigint NOT NULL, -- Shift pada hari tersebut, termasuk shift off.
  PRIMARY KEY (shift_pattern_id,day_no),
  CONSTRAINT fk_pattern_days_pattern FOREIGN KEY (organization_id,shift_pattern_id) REFERENCES shift_patterns(organization_id,id),
  CONSTRAINT fk_pattern_days_shift FOREIGN KEY (organization_id,shift_id) REFERENCES work_shifts(organization_id,id)
);
COMMENT ON TABLE shift_pattern_days IS 'Isi setiap hari pada pola shift.';

CREATE TABLE shift_assignments (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID aturan penetapan pola.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint, -- Target pegawai; prioritas tertinggi.
  organization_unit_id bigint, -- Target divisi/unit; prioritas kedua.
  location_id bigint, -- Target cabang/lokasi; prioritas ketiga.
  shift_pattern_id bigint NOT NULL, -- Pola yang diberlakukan.
  effective_from date NOT NULL, -- Awal berlaku.
  effective_until date, -- Akhir berlaku.
  priority smallint NOT NULL DEFAULT 100, -- Nilai lebih kecil dipilih lebih dahulu dalam target setara.
  created_by_user_id bigint REFERENCES users(id), -- HRD pembuat aturan.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  CONSTRAINT uq_shift_assignments_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_shift_assignment_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_shift_assignment_unit FOREIGN KEY (organization_id,organization_unit_id) REFERENCES organization_units(organization_id,id),
  CONSTRAINT fk_shift_assignment_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT fk_shift_assignment_pattern FOREIGN KEY (organization_id,shift_pattern_id) REFERENCES shift_patterns(organization_id,id),
  CONSTRAINT ck_shift_assignment_one_target CHECK (num_nonnulls(employee_id,organization_unit_id,location_id) = 1),
  CONSTRAINT ck_shift_assignment_dates CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
COMMENT ON TABLE shift_assignments IS 'Aturan pola shift untuk pegawai, divisi, atau cabang. Resolusi: pegawai > divisi > lokasi.';
CREATE INDEX ix_shift_assign_employee ON shift_assignments(organization_id,employee_id,effective_from,effective_until) WHERE employee_id IS NOT NULL;
CREATE INDEX ix_shift_assign_unit ON shift_assignments(organization_id,organization_unit_id,effective_from,effective_until) WHERE organization_unit_id IS NOT NULL;
CREATE INDEX ix_shift_assign_location ON shift_assignments(organization_id,location_id,effective_from,effective_until) WHERE location_id IS NOT NULL;

CREATE TABLE employee_daily_schedules (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID jadwal harian hasil resolusi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai terjadwal.
  work_date date NOT NULL, -- Tanggal kerja lokal.
  shift_id bigint NOT NULL, -- Shift yang berlaku.
  location_id bigint, -- Lokasi kerja untuk hari itu.
  source_assignment_id bigint, -- Aturan asal jadwal.
  scheduled_start_at timestamptz, -- Waktu mulai absolut snapshot.
  scheduled_end_at timestamptz, -- Waktu selesai absolut snapshot.
  status varchar(20) NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','off','holiday','cancelled')), -- Status jadwal.
  is_override boolean NOT NULL DEFAULT false, -- Jadwal diubah manual dari pola.
  override_reason text, -- Alasan perubahan manual.
  generated_at timestamptz NOT NULL DEFAULT now(), -- Waktu jadwal dibentuk.
  CONSTRAINT uq_daily_schedule UNIQUE (organization_id,employee_id,work_date),
  CONSTRAINT uq_daily_schedule_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_daily_schedule_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_daily_schedule_shift FOREIGN KEY (organization_id,shift_id) REFERENCES work_shifts(organization_id,id),
  CONSTRAINT fk_daily_schedule_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT fk_daily_schedule_source FOREIGN KEY (organization_id,source_assignment_id) REFERENCES shift_assignments(organization_id,id),
  CONSTRAINT ck_daily_schedule_times CHECK (scheduled_end_at IS NULL OR scheduled_start_at IS NULL OR scheduled_end_at > scheduled_start_at)
);
COMMENT ON TABLE employee_daily_schedules IS 'Snapshot jadwal per hari; menjaga perhitungan historis walau master shift berubah.';
CREATE INDEX ix_daily_schedule_org_date ON employee_daily_schedules(organization_id,work_date,status,employee_id);
CREATE INDEX ix_daily_schedule_employee ON employee_daily_schedules(organization_id,employee_id,work_date DESC);

-- ============================================================================
-- 5. TITIK ABSENSI, FOTO, GEOFENCE, IMPORT, DAN EVENT MOBILE
-- ============================================================================

CREATE TABLE attendance_points (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID titik/geofence absensi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik titik.
  location_id bigint, -- Lokasi administratif terkait.
  code varchar(40) NOT NULL, -- Kode titik unik.
  name varchar(150) NOT NULL, -- Nama titik absensi.
  latitude numeric(10,7) NOT NULL CHECK (latitude BETWEEN -90 AND 90), -- Latitude pusat geofence.
  longitude numeric(10,7) NOT NULL CHECK (longitude BETWEEN -180 AND 180), -- Longitude pusat geofence.
  radius_m integer NOT NULL CHECK (radius_m BETWEEN 5 AND 50000), -- Toleransi jarak dalam meter.
  max_accuracy_m integer CHECK (max_accuracy_m > 0), -- Akurasi GPS terburuk yang masih diterima.
  requires_photo boolean NOT NULL DEFAULT true, -- Foto wajib saat absensi.
  requires_liveness boolean NOT NULL DEFAULT false, -- Flag kebutuhan liveness di aplikasi masa depan.
  requires_background_match boolean NOT NULL DEFAULT false, -- Flag validasi latar/referensi lokasi.
  reference_background_file_id bigint, -- Gambar referensi background bila digunakan.
  is_active boolean NOT NULL DEFAULT true, -- Status titik.
  active_from date NOT NULL DEFAULT current_date, -- Awal titik berlaku.
  active_until date, -- Akhir titik berlaku.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu diubah.
  CONSTRAINT uq_attendance_points_code UNIQUE (organization_id,code),
  CONSTRAINT uq_attendance_points_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_attendance_point_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT fk_attendance_point_reference FOREIGN KEY (organization_id,reference_background_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_attendance_point_dates CHECK (active_until IS NULL OR active_until >= active_from)
);
COMMENT ON TABLE attendance_points IS 'Titik geofence yang dapat dipindah/diubah tanpa mengubah histori event lama.';

CREATE TABLE attendance_point_assignments (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID aturan akses titik.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  attendance_point_id bigint NOT NULL, -- Titik yang boleh digunakan.
  employee_id bigint, -- Target pegawai; prioritas tertinggi.
  organization_unit_id bigint, -- Target divisi/unit.
  location_id bigint, -- Target cabang/lokasi.
  effective_from date NOT NULL, -- Awal berlaku.
  effective_until date, -- Akhir berlaku.
  created_by_user_id bigint REFERENCES users(id), -- Superadmin/HRD pembuat aturan.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dibuat.
  CONSTRAINT fk_point_assignment_point FOREIGN KEY (organization_id,attendance_point_id) REFERENCES attendance_points(organization_id,id),
  CONSTRAINT fk_point_assignment_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_point_assignment_unit FOREIGN KEY (organization_id,organization_unit_id) REFERENCES organization_units(organization_id,id),
  CONSTRAINT fk_point_assignment_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id),
  CONSTRAINT ck_point_assignment_one_target CHECK (num_nonnulls(employee_id,organization_unit_id,location_id) = 1),
  CONSTRAINT ck_point_assignment_dates CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
COMMENT ON TABLE attendance_point_assignments IS 'Aturan titik absensi per pegawai, divisi, atau cabang dengan periode berlaku.';
CREATE INDEX ix_point_assign_employee ON attendance_point_assignments(organization_id,employee_id,effective_from,effective_until) WHERE employee_id IS NOT NULL;
CREATE INDEX ix_point_assign_unit ON attendance_point_assignments(organization_id,organization_unit_id,effective_from,effective_until) WHERE organization_unit_id IS NOT NULL;
CREATE INDEX ix_point_assign_location ON attendance_point_assignments(organization_id,location_id,effective_from,effective_until) WHERE location_id IS NOT NULL;

CREATE TABLE attendance_devices (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID sumber/perangkat absensi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik perangkat.
  device_code varchar(80) NOT NULL, -- Kode unik perangkat/instalasi.
  name varchar(150), -- Nama ramah perangkat.
  device_type varchar(30) NOT NULL CHECK (device_type IN ('mobile','web_kiosk','fingerprint','face_terminal','import','api')), -- Jenis sumber.
  location_id bigint, -- Lokasi tetap bila perangkat dipasang permanen.
  api_key_hash text, -- Hash kredensial perangkat; bukan API key asli.
  is_active boolean NOT NULL DEFAULT true, -- Status perangkat.
  last_seen_at timestamptz, -- Waktu terakhir berkomunikasi.
  CONSTRAINT uq_attendance_devices_code UNIQUE (organization_id,device_code),
  CONSTRAINT uq_attendance_devices_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_attendance_device_location FOREIGN KEY (organization_id,location_id) REFERENCES locations(organization_id,id)
);
COMMENT ON TABLE attendance_devices IS 'Registry sumber absensi web, mobile, mesin, import, dan API.';

CREATE TABLE attendance_import_batches (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID proses import massal.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi tujuan import.
  source_file_id bigint NOT NULL, -- File Excel/CSV privat.
  status varchar(20) NOT NULL DEFAULT 'uploaded' CHECK (status IN ('uploaded','validating','invalid','ready','committed','failed')), -- Tahap import.
  total_rows integer NOT NULL DEFAULT 0 CHECK (total_rows >= 0), -- Jumlah baris sumber.
  valid_rows integer NOT NULL DEFAULT 0 CHECK (valid_rows >= 0), -- Jumlah baris valid.
  invalid_rows integer NOT NULL DEFAULT 0 CHECK (invalid_rows >= 0), -- Jumlah baris bermasalah.
  uploaded_by_user_id bigint NOT NULL REFERENCES users(id), -- HRD pengunggah.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu import dimulai.
  committed_at timestamptz, -- Waktu seluruh baris valid dimasukkan.
  error_summary jsonb NOT NULL DEFAULT '{}'::jsonb, -- Ringkasan error tanpa data sensitif berlebih.
  CONSTRAINT uq_import_batches_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_import_batch_file FOREIGN KEY (organization_id,source_file_id) REFERENCES stored_files(organization_id,id)
);
COMMENT ON TABLE attendance_import_batches IS 'Header import Excel/CSV agar HRD tidak menginput absensi satu per satu.';
CREATE INDEX ix_import_batches_status ON attendance_import_batches(organization_id,status,created_at DESC);

CREATE TABLE attendance_import_rows (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID baris staging.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  batch_id bigint NOT NULL, -- Batch sumber.
  row_no integer NOT NULL CHECK (row_no > 0), -- Nomor baris Excel/CSV.
  employee_no varchar(60), -- NIP dari file sebelum resolusi.
  employee_id bigint, -- Pegawai hasil pencocokan.
  occurred_at timestamptz, -- Waktu absensi hasil parsing.
  event_type varchar(20), -- check_in/check_out hasil parsing.
  raw_data jsonb NOT NULL DEFAULT '{}'::jsonb, -- Data staging untuk preview, bukan sumber kebenaran setelah commit.
  validation_status varchar(20) NOT NULL DEFAULT 'pending' CHECK (validation_status IN ('pending','valid','invalid','committed')), -- Hasil validasi.
  validation_errors jsonb NOT NULL DEFAULT '[]'::jsonb, -- Daftar pesan validasi per baris.
  CONSTRAINT uq_import_row UNIQUE (batch_id,row_no),
  CONSTRAINT fk_import_row_batch FOREIGN KEY (organization_id,batch_id) REFERENCES attendance_import_batches(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_import_row_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id)
);
COMMENT ON TABLE attendance_import_rows IS 'Staging import yang mendukung preview, koreksi, validasi, lalu commit transaksi.';
CREATE INDEX ix_import_rows_validation ON attendance_import_rows(batch_id,validation_status,row_no);

CREATE TABLE attendance_event_receipts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID penerimaan idempotensi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pengirim.
  client_event_id uuid NOT NULL, -- UUID dari aplikasi mobile/web, tetap sama saat retry.
  employee_id bigint NOT NULL, -- Pegawai pengirim.
  event_date date NOT NULL, -- Tanggal partisi event berdasarkan occurred_at.
  received_at timestamptz NOT NULL DEFAULT now(), -- Waktu pertama diterima server.
  processing_status varchar(20) NOT NULL DEFAULT 'received' CHECK (processing_status IN ('received','stored','rejected')), -- Status pemrosesan.
  rejection_code varchar(50), -- Kode penolakan stabil untuk klien.
  CONSTRAINT uq_event_receipt UNIQUE (organization_id,client_event_id),
  CONSTRAINT uq_event_receipts_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_event_receipt_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id)
);
COMMENT ON TABLE attendance_event_receipts IS 'Kunci idempotensi global; retry mobile tidak menggandakan event walau tabel event dipartisi.';
CREATE INDEX ix_event_receipts_employee ON attendance_event_receipts(organization_id,employee_id,received_at DESC);

CREATE TABLE attendance_events (
  id bigint GENERATED ALWAYS AS IDENTITY, -- ID event dalam partisi.
  event_date date NOT NULL, -- Kunci partisi; harus sama dengan tanggal lokal occurred_at.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai pemilik event.
  receipt_id bigint, -- Receipt idempotensi untuk mobile/web; NULL untuk import lama.
  daily_schedule_id bigint, -- Jadwal snapshot yang dibandingkan.
  attendance_point_id bigint, -- Titik yang divalidasi saat kejadian.
  device_id bigint, -- Sumber/perangkat.
  event_type varchar(20) NOT NULL CHECK (event_type IN ('check_in','check_out','break_start','break_end')), -- Jenis kejadian.
  occurred_at timestamptz NOT NULL, -- Waktu kejadian menurut perangkat setelah validasi.
  received_at timestamptz NOT NULL DEFAULT now(), -- Waktu server menerima event.
  source varchar(20) NOT NULL CHECK (source IN ('mobile','web_kiosk','device','import','api','manual')), -- Kanal input.
  latitude numeric(10,7) CHECK (latitude BETWEEN -90 AND 90), -- Koordinat saat capture.
  longitude numeric(10,7) CHECK (longitude BETWEEN -180 AND 180), -- Koordinat saat capture.
  accuracy_m numeric(9,2) CHECK (accuracy_m IS NULL OR accuracy_m >= 0), -- Akurasi GPS dari perangkat.
  distance_from_point_m numeric(10,2) CHECK (distance_from_point_m IS NULL OR distance_from_point_m >= 0), -- Jarak hasil hitung backend.
  allowed_radius_m integer, -- Snapshot radius saat event agar histori tidak berubah.
  photo_file_id bigint, -- Foto capture privat.
  validation_status varchar(20) NOT NULL DEFAULT 'pending' CHECK (validation_status IN ('pending','valid','invalid','needs_review')), -- Hasil validasi keseluruhan.
  geofence_status varchar(20) CHECK (geofence_status IN ('inside','outside','unavailable','not_required')), -- Hasil geofence.
  photo_status varchar(20) CHECK (photo_status IN ('valid','invalid','unavailable','not_required','needs_review')), -- Hasil foto/liveness/background.
  validation_details jsonb NOT NULL DEFAULT '{}'::jsonb, -- Alasan dan skor provider yang tidak menjadi kolom inti.
  is_offline_capture boolean NOT NULL DEFAULT false, -- Event dibuat offline lalu disinkronkan.
  captured_timezone varchar(50), -- Zona waktu perangkat saat capture untuk audit.
  created_by_user_id bigint REFERENCES users(id), -- User untuk input manual/koreksi.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu record disimpan.
  PRIMARY KEY (event_date,id),
  CONSTRAINT fk_attendance_event_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_attendance_event_receipt FOREIGN KEY (organization_id,receipt_id) REFERENCES attendance_event_receipts(organization_id,id),
  CONSTRAINT fk_attendance_event_schedule FOREIGN KEY (organization_id,daily_schedule_id) REFERENCES employee_daily_schedules(organization_id,id),
  CONSTRAINT fk_attendance_event_point FOREIGN KEY (organization_id,attendance_point_id) REFERENCES attendance_points(organization_id,id),
  CONSTRAINT fk_attendance_event_device FOREIGN KEY (organization_id,device_id) REFERENCES attendance_devices(organization_id,id),
  CONSTRAINT fk_attendance_event_photo FOREIGN KEY (organization_id,photo_file_id) REFERENCES stored_files(organization_id,id)
) PARTITION BY RANGE (event_date);
COMMENT ON TABLE attendance_events IS 'Event absensi mentah append-only, siap mobile dan dipartisi bulanan berdasarkan event_date.';

-- Default partition mencegah insert gagal bila partisi bulanan belum dibuat.
CREATE TABLE attendance_events_default PARTITION OF attendance_events DEFAULT;

-- Index partitioned otomatis dibuat pada setiap partisi saat ini dan mendatang.
CREATE INDEX ix_attendance_events_employee_time ON attendance_events(organization_id,employee_id,occurred_at DESC);
CREATE INDEX ix_attendance_events_org_date ON attendance_events(organization_id,event_date,event_type);
CREATE INDEX ix_attendance_events_review ON attendance_events(organization_id,event_date,validation_status) WHERE validation_status IN ('invalid','needs_review');
CREATE INDEX ix_attendance_events_receipt ON attendance_events(receipt_id) WHERE receipt_id IS NOT NULL;

-- Membuat partisi bulanan. Jalankan scheduler sebelum bulan baru.
CREATE OR REPLACE FUNCTION ensure_attendance_month_partition(month_start date)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  partition_start date := date_trunc('month',month_start)::date;
  partition_end date := (date_trunc('month',month_start) + interval '1 month')::date;
  partition_name text := format('attendance_events_%s',to_char(partition_start,'YYYY_MM'));
BEGIN
  EXECUTE format(
    'CREATE TABLE IF NOT EXISTS %I PARTITION OF attendance_events FOR VALUES FROM (%L) TO (%L)',
    partition_name,partition_start,partition_end
  );
END;
$$;

CREATE TABLE attendance_daily_summaries (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID rekap harian.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai yang direkap.
  work_date date NOT NULL, -- Tanggal kerja lokal.
  daily_schedule_id bigint, -- Jadwal yang menjadi dasar penilaian.
  first_check_in timestamptz, -- Clock-in valid pertama.
  last_check_out timestamptz, -- Clock-out valid terakhir.
  worked_minutes integer NOT NULL DEFAULT 0 CHECK (worked_minutes >= 0), -- Durasi kerja bersih.
  late_minutes integer NOT NULL DEFAULT 0 CHECK (late_minutes >= 0), -- Menit terlambat setelah toleransi.
  early_leave_minutes integer NOT NULL DEFAULT 0 CHECK (early_leave_minutes >= 0), -- Menit pulang awal setelah toleransi.
  overtime_candidate_minutes integer NOT NULL DEFAULT 0 CHECK (overtime_candidate_minutes >= 0), -- Kandidat lembur dari jam aktual.
  approved_overtime_minutes integer NOT NULL DEFAULT 0 CHECK (approved_overtime_minutes >= 0), -- Lembur yang disetujui HRD.
  attendance_status varchar(25) NOT NULL CHECK (attendance_status IN ('present','late','absent','leave','permission','sick','official_duty','off','holiday','incomplete','needs_review')), -- Status utama dashboard.
  calculation_version varchar(30) NOT NULL DEFAULT 'v1', -- Versi aturan agar rekap dapat dihitung ulang.
  is_manual_override boolean NOT NULL DEFAULT false, -- Penanda koreksi HRD.
  override_reason text, -- Alasan koreksi.
  calculated_at timestamptz NOT NULL DEFAULT now(), -- Waktu kalkulasi terakhir.
  calculated_by_user_id bigint REFERENCES users(id), -- User bila rekap dikoreksi manual.
  CONSTRAINT uq_daily_summary UNIQUE (organization_id,employee_id,work_date),
  CONSTRAINT fk_summary_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_summary_schedule FOREIGN KEY (organization_id,daily_schedule_id) REFERENCES employee_daily_schedules(organization_id,id)
);
COMMENT ON TABLE attendance_daily_summaries IS 'Rekap cepat untuk dashboard. Dapat dihitung ulang dari jadwal, event, cuti, dan koreksi.';
CREATE INDEX ix_summary_dashboard_status ON attendance_daily_summaries(organization_id,work_date,attendance_status,employee_id);
CREATE INDEX ix_summary_employee_history ON attendance_daily_summaries(organization_id,employee_id,work_date DESC);
CREATE INDEX ix_summary_late_rank ON attendance_daily_summaries(organization_id,work_date,late_minutes DESC) WHERE late_minutes > 0;
CREATE INDEX ix_summary_absence ON attendance_daily_summaries(organization_id,employee_id,work_date DESC) WHERE attendance_status='absent';

-- ============================================================================
-- 6. CUTI DAN IZIN - KEPUTUSAN HANYA OLEH HRD
-- ============================================================================

CREATE TABLE leave_types (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID jenis cuti/izin.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik aturan.
  code varchar(30) NOT NULL, -- Kode unik jenis.
  name varchar(100) NOT NULL, -- Nama jenis.
  category varchar(20) NOT NULL CHECK (category IN ('leave','permission','sick','official_duty','other')), -- Kelompok rekap.
  unit varchar(10) NOT NULL DEFAULT 'day' CHECK (unit IN ('day','hour')), -- Satuan saldo/durasi.
  requires_attachment boolean NOT NULL DEFAULT false, -- Lampiran wajib atau tidak.
  required_attachment_category varchar(40), -- Contoh medical_letter untuk izin sakit.
  uses_balance boolean NOT NULL DEFAULT true, -- Mengurangi saldo atau tidak.
  annual_allowance integer, -- Hak tahunan default dalam bilangan bulat.
  eligible_gender varchar(10) NOT NULL DEFAULT 'all' CONSTRAINT ck_leave_types_eligible_gender CHECK (eligible_gender IN ('all','male','female')), -- Pegawai yang dapat memakai jenis ini.
  is_active boolean NOT NULL DEFAULT true, -- Status master.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu master dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Versi optimistic concurrency.
  CONSTRAINT uq_leave_types_code UNIQUE (organization_id,code),
  CONSTRAINT uq_leave_types_org_id UNIQUE (organization_id,id),
  CONSTRAINT ck_leave_types_allowance CHECK (annual_allowance IS NULL OR annual_allowance::numeric >= 0::numeric),
  CONSTRAINT ck_leave_types_attachment CHECK (NOT requires_attachment OR required_attachment_category IS NOT NULL)
);
COMMENT ON TABLE leave_types IS 'Master cuti/izin. Izin sakit dapat mewajibkan surat dokter.';

CREATE TABLE leave_requests (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID pengajuan/catatan izin.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  request_no varchar(60) NOT NULL, -- Nomor pengajuan unik.
  employee_id bigint NOT NULL, -- Pegawai pemohon.
  leave_type_id bigint NOT NULL, -- Jenis cuti/izin.
  start_at timestamptz NOT NULL, -- Awal izin.
  end_at timestamptz NOT NULL, -- Akhir izin.
  requested_units integer NOT NULL CHECK (requested_units::numeric > 0::numeric), -- Cast constraint dipertahankan sesuai upgrade migration 024; kolom tetap integer.
  reason text, -- Alasan pengajuan.
  submission_source varchar(20) NOT NULL DEFAULT 'hrd_entry' CHECK (submission_source IN ('hrd_entry','employee_web','employee_mobile','import','api')), -- Kanal input sekarang dan masa depan.
  status varchar(20) NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','submitted','approved','rejected','cancelled')), -- Status proses.
  submitted_at timestamptz, -- Waktu diajukan.
  created_by_user_id bigint NOT NULL REFERENCES users(id), -- HRD saat ini atau pegawai kelak.
  cancelled_at timestamptz, -- Waktu pembatalan logis.
  cancelled_by_user_id bigint REFERENCES users(id), -- HRD pembatal.
  cancellation_reason text, -- Alasan pembatalan wajib dan diaudit.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu record dibuat.
  updated_at timestamptz NOT NULL DEFAULT now(), -- Waktu record diubah.
  CONSTRAINT uq_leave_request_no UNIQUE (organization_id,request_no),
  CONSTRAINT uq_leave_requests_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_leave_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_leave_type FOREIGN KEY (organization_id,leave_type_id) REFERENCES leave_types(organization_id,id),
  CONSTRAINT ck_leave_dates CHECK (end_at >= start_at),
  CONSTRAINT ck_leave_requests_cancellation CHECK (
    (status<>'cancelled' AND cancelled_at IS NULL AND cancelled_by_user_id IS NULL AND cancellation_reason IS NULL)
    OR (status='cancelled' AND cancelled_at IS NOT NULL AND cancelled_by_user_id IS NOT NULL AND char_length(btrim(cancellation_reason))>=10)
  )
);
COMMENT ON TABLE leave_requests IS 'Pengajuan atau input HRD atas cuti/izin; pimpinan tidak menjadi approver.';
CREATE INDEX ix_leave_pending ON leave_requests(organization_id,status,submitted_at) WHERE status='submitted';
CREATE INDEX ix_leave_employee_history ON leave_requests(organization_id,employee_id,start_at DESC);

CREATE TABLE leave_request_attachments (
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  leave_request_id bigint NOT NULL, -- Pengajuan terkait.
  file_id bigint NOT NULL, -- Surat dokter/foto/dokumen privat.
  attachment_category varchar(40) NOT NULL, -- Jenis lampiran.
  uploaded_at timestamptz NOT NULL DEFAULT now(), -- Waktu unggah.
  PRIMARY KEY (leave_request_id,file_id),
  CONSTRAINT fk_leave_attachment_request FOREIGN KEY (organization_id,leave_request_id) REFERENCES leave_requests(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_leave_attachment_file FOREIGN KEY (organization_id,file_id) REFERENCES stored_files(organization_id,id)
);
COMMENT ON TABLE leave_request_attachments IS 'Lampiran izin, termasuk surat dokter yang tersimpan privat.';

CREATE TABLE leave_decisions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID keputusan.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  leave_request_id bigint NOT NULL UNIQUE, -- Pengajuan yang diputus.
  decision varchar(20) NOT NULL CHECK (decision IN ('approved','rejected')), -- Hasil keputusan HRD.
  decided_by_user_id bigint NOT NULL REFERENCES users(id), -- User HRD pengambil keputusan.
  decision_role varchar(20) NOT NULL DEFAULT 'hrd' CONSTRAINT ck_leave_decisions_role CHECK (decision_role IN ('hrd','superadmin')), -- Guard bahwa approver hanya HRD atau Superadmin berizin.
  notes text, -- Catatan keputusan.
  decided_at timestamptz NOT NULL DEFAULT now(), -- Waktu keputusan.
  CONSTRAINT fk_leave_decision_request FOREIGN KEY (organization_id,leave_request_id) REFERENCES leave_requests(organization_id,id) ON DELETE CASCADE
);
COMMENT ON TABLE leave_decisions IS 'Satu keputusan final oleh HRD; permission backend wajib memverifikasi role aktif.';

CREATE TABLE leave_entitlements (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  employee_id bigint NOT NULL,
  leave_type_id bigint NOT NULL,
  period_start date NOT NULL,
  period_end date NOT NULL,
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_leave_entitlements_org_id UNIQUE (organization_id,id),
  CONSTRAINT uq_leave_entitlement_period UNIQUE (organization_id,employee_id,leave_type_id,period_start),
  CONSTRAINT fk_leave_entitlement_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_leave_entitlement_type FOREIGN KEY (organization_id,leave_type_id) REFERENCES leave_types(organization_id,id),
  CONSTRAINT ck_leave_entitlement_period CHECK (period_end>=period_start)
);
COMMENT ON TABLE leave_entitlements IS 'Periode hak saldo cuti pegawai; nilai saldo berasal dari penjumlahan ledger.';

CREATE TABLE leave_balance_transactions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  entitlement_id bigint NOT NULL,
  leave_request_id bigint,
  transaction_type varchar(20) NOT NULL CHECK (transaction_type IN ('grant','carryover','adjustment','usage','restoration')),
  units integer NOT NULL CHECK (units<>0),
  reason text NOT NULL CHECK (char_length(btrim(reason))>=5),
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_leave_balance_transactions_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_leave_balance_entitlement FOREIGN KEY (organization_id,entitlement_id) REFERENCES leave_entitlements(organization_id,id),
  CONSTRAINT fk_leave_balance_request FOREIGN KEY (organization_id,leave_request_id) REFERENCES leave_requests(organization_id,id),
  CONSTRAINT ck_leave_balance_direction CHECK ((transaction_type IN ('grant','carryover','restoration') AND units>0) OR transaction_type='adjustment' OR (transaction_type='usage' AND units<0))
);
COMMENT ON TABLE leave_balance_transactions IS 'Ledger saldo cuti append-only untuk grant, koreksi, pemakaian, dan pengembalian.';
CREATE UNIQUE INDEX uq_leave_balance_request_usage ON leave_balance_transactions(organization_id,leave_request_id,transaction_type) WHERE leave_request_id IS NOT NULL AND transaction_type IN ('usage','restoration');
CREATE INDEX ix_leave_entitlements_employee ON leave_entitlements(organization_id,employee_id,period_start DESC);
CREATE INDEX ix_leave_balance_entitlement ON leave_balance_transactions(organization_id,entitlement_id,created_at,id);
CREATE INDEX ix_leave_requests_period ON leave_requests(organization_id,start_at,end_at,status);

-- ============================================================================
-- 7. PELANGGARAN, INDIKATOR, KASUS, DAN SANKSI RESMI
-- ============================================================================

CREATE TABLE discipline_rules (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID aturan indikator.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi pemilik aturan.
  code varchar(50) NOT NULL, -- Kode aturan stabil.
  name varchar(200) NOT NULL, -- Nama indikator/pelanggaran.
  severity varchar(15) NOT NULL CHECK (severity IN ('light','moderate','severe')), -- Ringan/sedang/berat sesuai peraturan.
  metric_type varchar(40) NOT NULL CHECK (metric_type IN ('absence_consecutive','absence_monthly','late_count','early_leave_count','missing_punch','manual')), -- Sumber indikator.
  threshold_value integer CHECK (threshold_value > 0), -- Ambang angka bila dapat dihitung.
  window_days integer CHECK (window_days > 0), -- Jendela evaluasi bila diperlukan.
  legal_reference varchar(100), -- Referensi pasal/ayat.
  recommended_action varchar(30), -- Rekomendasi nonmengikat; bukan keputusan otomatis.
  is_active boolean NOT NULL DEFAULT true, -- Status aturan.
  CONSTRAINT uq_discipline_rule_code UNIQUE (organization_id,code),
  CONSTRAINT uq_discipline_rule_org_id UNIQUE (organization_id,id)
);
COMMENT ON TABLE discipline_rules IS 'Aturan pembentuk indikator. Sistem tidak otomatis menjatuhkan sanksi.';

CREATE TABLE discipline_indicators (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID sinyal dashboard.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  employee_id bigint NOT NULL, -- Pegawai yang terindikasi.
  rule_id bigint NOT NULL, -- Aturan pemicu.
  period_start date NOT NULL, -- Awal periode perhitungan.
  period_end date NOT NULL, -- Akhir periode perhitungan.
  measured_value numeric(12,2), -- Nilai aktual, misalnya jumlah hari mangkir.
  status varchar(20) NOT NULL DEFAULT 'open' CHECK (status IN ('open','reviewed','dismissed','converted_to_case')), -- Status tinjauan HRD.
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb, -- Referensi tanggal/rekap pendukung.
  generated_at timestamptz NOT NULL DEFAULT now(), -- Waktu indikator dibuat.
  reviewed_by_user_id bigint REFERENCES users(id), -- HRD pemeriksa.
  reviewed_at timestamptz, -- Waktu pemeriksaan.
  CONSTRAINT uq_discipline_indicators_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_indicator_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_indicator_rule FOREIGN KEY (organization_id,rule_id) REFERENCES discipline_rules(organization_id,id),
  CONSTRAINT ck_indicator_dates CHECK (period_end >= period_start)
);
COMMENT ON TABLE discipline_indicators IS 'Daftar siapa sering absen/terlambat untuk ditinjau HRD; bukan sanksi.';
CREATE INDEX ix_indicators_dashboard ON discipline_indicators(organization_id,status,generated_at DESC,employee_id);

CREATE TABLE discipline_cases (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID pemeriksaan kasus.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  case_no varchar(60) NOT NULL, -- Nomor kasus unik.
  employee_id bigint NOT NULL, -- Pegawai terperiksa.
  indicator_id bigint, -- Indikator asal bila ada.
  severity varchar(15) NOT NULL CHECK (severity IN ('light','moderate','severe')), -- Klasifikasi hasil HRD.
  incident_date date NOT NULL, -- Tanggal kejadian utama.
  description text NOT NULL, -- Uraian pelanggaran.
  employee_explanation text, -- Penjelasan/pembelaan pegawai.
  status varchar(20) NOT NULL DEFAULT 'open' CHECK (status IN ('open','investigating','closed_no_action','action_issued')), -- Tahap pemeriksaan.
  opened_by_user_id bigint NOT NULL REFERENCES users(id), -- HRD pembuka kasus.
  opened_at timestamptz NOT NULL DEFAULT now(), -- Waktu kasus dibuka.
  closed_at timestamptz, -- Waktu kasus selesai.
  CONSTRAINT uq_discipline_case_no UNIQUE (organization_id,case_no),
  CONSTRAINT uq_discipline_cases_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_case_indicator FOREIGN KEY (organization_id,indicator_id) REFERENCES discipline_indicators(organization_id,id),
  CONSTRAINT fk_case_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id)
);
COMMENT ON TABLE discipline_cases IS 'Pemeriksaan HRD yang memisahkan indikator otomatis dari keputusan manusia.';
CREATE INDEX ix_cases_employee_history ON discipline_cases(organization_id,employee_id,incident_date DESC);
CREATE INDEX ix_cases_open ON discipline_cases(organization_id,status,opened_at DESC) WHERE status IN ('open','investigating');

CREATE TABLE disciplinary_action_types (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  system_key varchar(30), -- Identitas internal bawaan; tidak ditampilkan di UI.
  name varchar(100) NOT NULL,
  duration_mode varchar(15) NOT NULL DEFAULT 'fixed' CHECK (duration_mode IN ('fixed','indefinite')),
  duration_value integer,
  duration_unit varchar(10),
  requires_document boolean NOT NULL DEFAULT true,
  is_active boolean NOT NULL DEFAULT true,
  created_by_user_id bigint REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_disciplinary_action_types_org_id UNIQUE (organization_id,id),
  CONSTRAINT ck_disciplinary_action_type_duration CHECK (
    (duration_mode='indefinite' AND duration_value IS NULL AND duration_unit IS NULL)
    OR (duration_mode='fixed' AND duration_value BETWEEN 1 AND 36500 AND duration_unit IN ('day','month'))
  )
);
CREATE UNIQUE INDEX uq_disciplinary_action_type_system_key ON disciplinary_action_types(organization_id,system_key) WHERE system_key IS NOT NULL;
CREATE UNIQUE INDEX uq_disciplinary_action_type_name ON disciplinary_action_types(organization_id,lower(name));
CREATE INDEX ix_disciplinary_action_types_options ON disciplinary_action_types(organization_id,is_active,name,id);
COMMENT ON TABLE disciplinary_action_types IS 'Pilihan dan kebijakan tindakan disiplin per organisasi. Jenis yang pernah dipakai dinonaktifkan, bukan dihapus.';

INSERT INTO disciplinary_action_types
  (organization_id,system_key,name,duration_mode,duration_value,duration_unit,requires_document,is_active)
SELECT organization.id,seed.system_key,seed.name,seed.duration_mode,seed.duration_value,
  seed.duration_unit,seed.requires_document,true
FROM organizations organization CROSS JOIN (VALUES
  ('oral_warning','Teguran Lisan','fixed',3,'month',false),
  ('sp1','SP1','fixed',3,'month',true),
  ('sp2','SP2','fixed',3,'month',true),
  ('sp3','SP3','fixed',3,'month',true),
  ('suspension','Skorsing','fixed',1,'month',true),
  ('demotion','Demosi','indefinite',NULL::integer,NULL::varchar,true)
) AS seed(system_key,name,duration_mode,duration_value,duration_unit,requires_document);

CREATE TABLE disciplinary_actions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID tindakan/sanksi resmi.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Batas organisasi.
  discipline_case_id bigint NOT NULL, -- Kasus yang mendasari tindakan.
  employee_id bigint NOT NULL, -- Pegawai penerima tindakan untuk query histori cepat.
  action_type_id bigint NOT NULL,
  action_name_snapshot varchar(100) NOT NULL,
  duration_value_snapshot integer,
  duration_unit_snapshot varchar(10),
  requires_document_snapshot boolean NOT NULL,
  letter_no varchar(100),
  issued_date date NOT NULL, -- Tanggal diterbitkan.
  effective_from date NOT NULL, -- Awal berlaku.
  effective_until date,
  status varchar(20) NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','active','expired','revoked','appealed','superseded')),
  direct_escalation boolean NOT NULL DEFAULT false, -- SP2/SP3 langsung pada kasus sedang/berat.
  escalation_reason text, -- Alasan wajib untuk lompatan tahapan.
  document_file_id bigint, -- Surat resmi privat; wajib oleh aplikasi untuk tindakan tertulis.
  issued_by_user_id bigint NOT NULL REFERENCES users(id), -- HRD pencatat/penerbit di sistem.
  notes text, -- Catatan internal berizin.
  revoked_at timestamptz, -- Waktu tindakan aktif dicabut secara logis.
  revoked_by_user_id bigint REFERENCES users(id), -- HRD/Superadmin pencabut tindakan.
  revocation_reason text, -- Alasan wajib yang dipertahankan dalam histori.
  created_at timestamptz NOT NULL DEFAULT now(), -- Waktu dicatat.
  CONSTRAINT uq_disciplinary_action_case UNIQUE (organization_id,discipline_case_id), -- Satu tindakan resmi per kasus.
  CONSTRAINT fk_action_case FOREIGN KEY (organization_id,discipline_case_id) REFERENCES discipline_cases(organization_id,id),
  CONSTRAINT fk_action_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_disciplinary_action_type FOREIGN KEY (organization_id,action_type_id) REFERENCES disciplinary_action_types(organization_id,id),
  CONSTRAINT fk_action_document FOREIGN KEY (organization_id,document_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_action_dates CHECK (effective_until IS NULL OR effective_until >= effective_from),
  CONSTRAINT ck_action_letter CHECK (status='draft' OR NOT requires_document_snapshot OR (letter_no IS NOT NULL AND document_file_id IS NOT NULL)),
  CONSTRAINT ck_action_duration_snapshot CHECK (
    (duration_value_snapshot IS NULL AND duration_unit_snapshot IS NULL)
    OR (duration_value_snapshot BETWEEN 1 AND 36500 AND duration_unit_snapshot IN ('day','month'))
  ),
  CONSTRAINT ck_action_escalation CHECK (NOT direct_escalation OR escalation_reason IS NOT NULL),
  CONSTRAINT ck_disciplinary_action_revocation CHECK (
    (status='revoked' AND revoked_at IS NOT NULL AND revoked_by_user_id IS NOT NULL AND length(btrim(revocation_reason)) >= 10)
    OR (status<>'revoked' AND revoked_at IS NULL AND revoked_by_user_id IS NULL AND revocation_reason IS NULL)
  )
);
COMMENT ON TABLE disciplinary_actions IS 'Tindakan resmi HRD dengan snapshot kebijakan saat diterbitkan; histori tidak ditimpa.';
CREATE INDEX ix_actions_employee_history ON disciplinary_actions(organization_id,employee_id,issued_date DESC);
CREATE INDEX ix_actions_active ON disciplinary_actions(organization_id,status,effective_until,employee_id) WHERE status='active';
CREATE INDEX ix_actions_official_report
  ON disciplinary_actions(organization_id,issued_date DESC,employee_id,id DESC)
  INCLUDE (discipline_case_id,action_type_id,action_name_snapshot,status,effective_from,effective_until)
  WHERE status<>'draft';
COMMENT ON INDEX ix_actions_official_report IS 'Pemindaian laporan tindakan resmi per organisasi dan tanggal; draft sengaja dikecualikan.';

-- Seed aturan berdasarkan Pasal 56-58. Rekomendasi tetap harus ditinjau HRD.
INSERT INTO discipline_rules(organization_id,code,name,severity,metric_type,threshold_value,window_days,legal_reference,recommended_action)
SELECT id,'ABSENT_1_DAY','Mangkir 1 hari kerja','light','absence_consecutive',1,31,'Pasal 56 ayat (2) huruf a','oral_warning' FROM organizations;
INSERT INTO discipline_rules(organization_id,code,name,severity,metric_type,threshold_value,window_days,legal_reference,recommended_action)
SELECT id,'ABSENT_3_CONSECUTIVE','Mangkir 3 hari kerja berturut-turut','moderate','absence_consecutive',3,31,'Pasal 57 ayat (2) huruf a','sp1' FROM organizations;
INSERT INTO discipline_rules(organization_id,code,name,severity,metric_type,threshold_value,window_days,legal_reference,recommended_action)
SELECT id,'ABSENT_5_CONSECUTIVE','Mangkir 5 hari kerja berturut-turut atau lebih','severe','absence_consecutive',5,31,'Pasal 58 ayat (2) huruf a','sp3' FROM organizations;
INSERT INTO discipline_rules(organization_id,code,name,severity,metric_type,threshold_value,window_days,legal_reference,recommended_action)
SELECT id,'ABSENT_9_MONTHLY','Mangkir 9 hari kerja dalam 1 bulan','severe','absence_monthly',9,31,'Pasal 58 ayat (2) huruf b','sp3' FROM organizations;

-- ============================================================================
-- 8. AUDIT, OUTBOX, VIEW DASHBOARD, DAN TRIGGER
-- ============================================================================

CREATE TABLE audit_logs (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID audit immutable.
  organization_id bigint REFERENCES organizations(id), -- Organisasi; NULL untuk aksi platform.
  actor_user_id bigint REFERENCES users(id), -- Pelaku tindakan.
  action varchar(60) NOT NULL, -- Kode aksi create/update/approve/export/login/dll.
  entity_type varchar(80) NOT NULL, -- Nama entitas.
  entity_id text NOT NULL, -- ID entitas dalam bentuk teks.
  before_data jsonb, -- Snapshot sebelum dengan data sensitif yang sudah disaring.
  after_data jsonb, -- Snapshot sesudah dengan data sensitif yang sudah disaring.
  ip_address inet, -- IP sumber.
  user_agent text, -- Perangkat/browser sumber.
  request_id uuid, -- Korelasi log API.
  occurred_at timestamptz NOT NULL DEFAULT now() -- Waktu aksi.
);
COMMENT ON TABLE audit_logs IS 'Jejak audit append-only; aplikasi tidak menyediakan edit atau delete.';
CREATE INDEX ix_audit_tenant_time ON audit_logs(organization_id,occurred_at DESC);
CREATE INDEX ix_audit_entity ON audit_logs(organization_id,entity_type,entity_id,occurred_at DESC);
CREATE INDEX ix_audit_actor ON audit_logs(actor_user_id,occurred_at DESC);
CREATE INDEX ix_audit_employee_create_lookup ON audit_logs(organization_id,entity_id,actor_user_id)
WHERE entity_type='employee' AND action='employee.create';

CREATE TABLE system_backup_jobs (
  id uuid PRIMARY KEY,
  time_zone varchar(80) NOT NULL DEFAULT 'UTC' CONSTRAINT ck_system_backup_time_zone CHECK (length(btrim(time_zone)) > 0),
  requested_by_user_id bigint NOT NULL REFERENCES users(id),
  request_id uuid NOT NULL UNIQUE,
  status varchar(24) NOT NULL DEFAULT 'queued'
    CHECK (status IN ('queued','copying','securing','verifying','ready','ready_with_warnings','failed','expired','deleted')),
  organization_count integer,
  file_count bigint,
  issue_count bigint NOT NULL DEFAULT 0 CHECK (issue_count >= 0),
  file_bytes bigint,
  package_bytes bigint,
  package_sha256 char(64),
  package_path text,
  error_code varchar(60),
  error_message text,
  created_at timestamptz NOT NULL DEFAULT now(),
  started_at timestamptz,
  heartbeat_at timestamptz,
  progress_stage varchar(32),
  progress_done bigint NOT NULL DEFAULT 0 CHECK (progress_done >= 0),
  progress_total bigint CHECK (progress_total IS NULL OR progress_total >= 0),
  progress_unit varchar(8) CHECK (progress_unit IS NULL OR progress_unit IN ('files','bytes')),
  progress_category varchar(32),
  progress_updated_at timestamptz,
  completed_at timestamptz,
  expires_at timestamptz,
  deleted_at timestamptz,
  deleted_by_user_id bigint REFERENCES users(id),
  CONSTRAINT ck_system_backup_ready CHECK (
    status NOT IN ('ready','ready_with_warnings') OR
    (package_path IS NOT NULL AND package_sha256 IS NOT NULL)
  ),
  CONSTRAINT ck_system_backup_deleted CHECK (
    status <> 'deleted' OR (deleted_at IS NOT NULL AND deleted_by_user_id IS NOT NULL)
  )
);
CREATE UNIQUE INDEX uq_system_backup_active ON system_backup_jobs ((true))
WHERE status IN ('queued','copying','securing','verifying');
COMMENT ON COLUMN system_backup_jobs.time_zone IS 'Zona waktu snapshot pekerjaan untuk nama artefak dan tampilan; pekerjaan lama tetap UTC.';
CREATE INDEX ix_system_backup_history ON system_backup_jobs(created_at DESC,id DESC);
CREATE INDEX ix_system_backup_stale ON system_backup_jobs(heartbeat_at)
WHERE status IN ('queued','copying','securing','verifying');

CREATE TABLE system_backup_file_issues (
  job_id uuid NOT NULL REFERENCES system_backup_jobs(id) ON DELETE CASCADE,
  organization_id bigint NOT NULL,
  organization_name varchar(200) NOT NULL,
  stored_file_id bigint NOT NULL,
  employee_id bigint,
  employee_name varchar(200),
  employee_no_masked varchar(80),
  file_label varchar(120) NOT NULL,
  issue_type varchar(24) NOT NULL CHECK (issue_type IN ('missing','size_mismatch','hash_mismatch')),
  priority varchar(20) NOT NULL CHECK (priority IN ('restore','cleanup_review')),
  relationships jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(relationships)='array'),
  PRIMARY KEY (job_id,stored_file_id)
);
CREATE INDEX ix_system_backup_file_issues_filters
  ON system_backup_file_issues(job_id,organization_id,priority,issue_type,stored_file_id);

CREATE TABLE system_backup_artifacts (
  job_id uuid NOT NULL REFERENCES system_backup_jobs(id) ON DELETE CASCADE,
  kind varchar(20) NOT NULL CHECK (kind IN ('database_zip','uploads_zip')),
  status varchar(16) NOT NULL CHECK (status IN ('pending','creating','ready','failed','expired','deleted')),
  size_bytes bigint CHECK (size_bytes >= 0),
  sha256 char(64),
  internal_path text,
  error_message text,
  progress_done bigint NOT NULL DEFAULT 0 CHECK (progress_done >= 0),
  progress_total bigint CHECK (progress_total IS NULL OR progress_total >= 0),
  progress_updated_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (job_id,kind),
  CONSTRAINT ck_system_backup_artifact_ready CHECK (
    status <> 'ready' OR (size_bytes IS NOT NULL AND sha256 IS NOT NULL AND internal_path IS NOT NULL)
  )
);
CREATE INDEX ix_system_backup_artifacts_status ON system_backup_artifacts(status,updated_at);

CREATE TABLE file_cleanup_runs (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID proses pemeriksaan atau pembersihan.
  organization_id bigint NOT NULL REFERENCES organizations(id), -- Organisasi yang diperiksa; proses lintas organisasi dilarang.
  run_type varchar(20) NOT NULL CHECK (run_type IN ('scan','cleanup')), -- Jenis pekerjaan worker.
  source_scan_run_id bigint REFERENCES file_cleanup_runs(id), -- Pemeriksaan sumber untuk pekerjaan pembersihan.
  status varchar(20) NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','running','completed','partial','failed','cancelled')), -- Status antrean.
  requested_by_user_id bigint NOT NULL REFERENCES users(id), -- Superadmin pemohon.
  total_items integer NOT NULL DEFAULT 0 CHECK (total_items>=0),
  candidate_items integer NOT NULL DEFAULT 0 CHECK (candidate_items>=0),
  issue_items integer NOT NULL DEFAULT 0 CHECK (issue_items>=0),
  selected_items integer NOT NULL DEFAULT 0 CHECK (selected_items>=0),
  cleaned_items integer NOT NULL DEFAULT 0 CHECK (cleaned_items>=0),
  skipped_items integer NOT NULL DEFAULT 0 CHECK (skipped_items>=0),
  failed_items integer NOT NULL DEFAULT 0 CHECK (failed_items>=0),
  candidate_bytes bigint NOT NULL DEFAULT 0 CHECK (candidate_bytes>=0),
  cleaned_bytes bigint NOT NULL DEFAULT 0 CHECK (cleaned_bytes>=0),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts>=0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  started_at timestamptz,
  completed_at timestamptz,
  last_error_code varchar(80), -- Kode aman tanpa path atau detail internal.
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_file_cleanup_runs_org_id UNIQUE (organization_id,id),
  CONSTRAINT fk_file_cleanup_source_scan FOREIGN KEY (organization_id,source_scan_run_id) REFERENCES file_cleanup_runs(organization_id,id),
  CONSTRAINT ck_file_cleanup_source CHECK ((run_type='scan' AND source_scan_run_id IS NULL) OR (run_type='cleanup' AND source_scan_run_id IS NOT NULL))
);
COMMENT ON TABLE file_cleanup_runs IS 'Antrean dan histori pemeriksaan atau pembersihan file per organisasi.';
CREATE INDEX ix_file_cleanup_runs_queue ON file_cleanup_runs(next_attempt_at,id) WHERE status='queued';
CREATE UNIQUE INDEX uq_file_cleanup_runs_active_org ON file_cleanup_runs(organization_id) WHERE status IN ('queued','running');
CREATE INDEX ix_file_cleanup_runs_org_time ON file_cleanup_runs(organization_id,created_at DESC,id DESC);

CREATE TABLE file_cleanup_items (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  run_id bigint NOT NULL,
  stored_file_id bigint,
  object_key varchar(1000), -- Hanya untuk rekonsiliasi server; tidak dikirim ke browser.
  item_kind varchar(20) NOT NULL CHECK (item_kind IN ('candidate','issue')),
  status varchar(30) NOT NULL CHECK (status IN ('eligible','selected','needs_review','already_absent','queued','processing','cleaned','skipped','failed','pending_retry')),
  reason_code varchar(80) NOT NULL,
  reference_labels text[] NOT NULL DEFAULT '{}', -- Nama penggunaan file yang aman ditampilkan tanpa ID internal.
  category varchar(40) NOT NULL,
  size_bytes bigint NOT NULL DEFAULT 0 CHECK (size_bytes>=0),
  mime_type varchar(150),
  malware_scan_status varchar(24),
  malware_signature varchar(240),
  malware_scanned_at timestamptz,
  file_modified_at timestamptz,
  quarantine_key text, -- Path internal karantina; tidak pernah dikirim ke browser.
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts>=0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  last_error_code varchar(80),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ck_file_cleanup_item_target CHECK (
    (stored_file_id IS NOT NULL AND object_key IS NULL)
    OR (stored_file_id IS NULL AND object_key IS NOT NULL)
  ),
  CONSTRAINT fk_file_cleanup_item_run FOREIGN KEY (organization_id,run_id) REFERENCES file_cleanup_runs(organization_id,id) ON DELETE CASCADE,
  CONSTRAINT fk_file_cleanup_item_file FOREIGN KEY (organization_id,stored_file_id) REFERENCES stored_files(organization_id,id)
);
COMMENT ON TABLE file_cleanup_items IS 'Hasil per file tanpa menghapus metadata stored_files atau jejak audit.';
CREATE UNIQUE INDEX uq_file_cleanup_item_stored_file
  ON file_cleanup_items(run_id,stored_file_id) WHERE stored_file_id IS NOT NULL;
CREATE UNIQUE INDEX uq_file_cleanup_item_object_key
  ON file_cleanup_items(run_id,object_key) WHERE object_key IS NOT NULL;
CREATE INDEX ix_file_cleanup_items_run_status ON file_cleanup_items(run_id,status,id);
CREATE INDEX ix_stored_files_cleanup_candidates ON stored_files(organization_id,deleted_at,id)
WHERE lifecycle_status='deleted' AND content_purged_at IS NULL;
CREATE TRIGGER trg_file_cleanup_runs_updated_at BEFORE UPDATE ON file_cleanup_runs FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_file_cleanup_items_updated_at BEFORE UPDATE ON file_cleanup_items FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE file_quarantine_items (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  stored_file_id bigint,
  source_cleanup_item_id bigint REFERENCES file_cleanup_items(id) ON DELETE SET NULL,
  reason varchar(30) NOT NULL CHECK (reason IN ('filesystem_orphan','temporary_file','trash_file','malware')),
  status varchar(20) NOT NULL DEFAULT 'quarantined' CHECK (status IN ('quarantined','restored','purged','failed')),
  original_object_key text NOT NULL, quarantine_object_key text NOT NULL,
  original_name text NOT NULL, mime_type varchar(150),
  size_bytes bigint NOT NULL CHECK (size_bytes>=0), sha256 char(64) NOT NULL,
  malware_scan_status varchar(24) NOT NULL CHECK (malware_scan_status IN ('clean','infected','scan_error','legacy_unscanned')),
  malware_scan_engine varchar(80), malware_signature varchar(240),
  quarantined_by_user_id bigint REFERENCES users(id), quarantined_at timestamptz NOT NULL DEFAULT now(),
  purge_after timestamptz NOT NULL,
  restored_by_user_id bigint REFERENCES users(id), restored_at timestamptz,
  purged_by_user_id bigint REFERENCES users(id), purged_at timestamptz,
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts>=0), last_error_code varchar(80),
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT fk_file_quarantine_stored_file FOREIGN KEY (organization_id,stored_file_id) REFERENCES stored_files(organization_id,id),
  CONSTRAINT ck_file_quarantine_keys CHECK (original_object_key !~ '(^/|\.\.)' AND quarantine_object_key !~ '(^/|\.\.)'),
  CONSTRAINT ck_file_quarantine_result CHECK ((status='quarantined' AND restored_at IS NULL AND purged_at IS NULL) OR (status='restored' AND restored_at IS NOT NULL AND purged_at IS NULL) OR (status='purged' AND purged_at IS NOT NULL) OR status='failed')
);
CREATE UNIQUE INDEX uq_file_quarantine_active_source ON file_quarantine_items(organization_id,original_object_key) WHERE status='quarantined';
CREATE UNIQUE INDEX uq_file_quarantine_active_stored_file ON file_quarantine_items(organization_id,stored_file_id) WHERE status='quarantined' AND stored_file_id IS NOT NULL;
CREATE INDEX ix_file_quarantine_due ON file_quarantine_items(purge_after,id) WHERE status='quarantined';
CREATE INDEX ix_file_quarantine_org_time ON file_quarantine_items(organization_id,quarantined_at DESC,id DESC);
CREATE TRIGGER trg_file_quarantine_items_updated_at BEFORE UPDATE ON file_quarantine_items FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE integration_outbox (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- ID event integrasi.
  organization_id bigint REFERENCES organizations(id), -- Organisasi pemilik event.
  event_type varchar(100) NOT NULL, -- Nama event versi API.
  aggregate_type varchar(80) NOT NULL, -- Jenis entitas sumber.
  aggregate_id text NOT NULL, -- ID entitas sumber.
  payload jsonb NOT NULL, -- Payload minimal tanpa rahasia.
  occurred_at timestamptz NOT NULL DEFAULT now(), -- Waktu transaksi bisnis.
  published_at timestamptz, -- Waktu berhasil dikirim.
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0), -- Jumlah percobaan.
  next_attempt_at timestamptz NOT NULL DEFAULT now(), -- Jadwal retry.
  last_error text -- Error internal terakhir.
);
COMMENT ON TABLE integration_outbox IS 'Transactional outbox untuk sinkronisasi mobile, notifikasi, dan integrasi tanpa dual-write.';
CREATE INDEX ix_outbox_pending ON integration_outbox(next_attempt_at,id) WHERE published_at IS NULL;

-- Profil aktif untuk dashboard pimpinan/HRD tanpa menghitung histori berulang.
CREATE VIEW v_employee_current_profile AS
SELECT
  e.organization_id,
  e.id AS employee_id,
  e.employee_no,
  e.full_name,
  e.employment_status,
  e.joined_date,
  a.location_id,
  l.name AS location_name,
  a.organization_unit_id,
  ou.name AS organization_unit_name,
  a.position_id,
  p.name AS position_name,
  a.supervisor_employee_id,
  a.effective_from AS assignment_since
FROM employees e
LEFT JOIN employee_assignments a
  ON a.organization_id=e.organization_id
 AND a.employee_id=e.id
 AND a.assignment_type='primary'
 AND a.effective_until IS NULL
LEFT JOIN locations l ON l.organization_id=a.organization_id AND l.id=a.location_id
LEFT JOIN organization_units ou ON ou.organization_id=a.organization_id AND ou.id=a.organization_unit_id
LEFT JOIN positions p ON p.organization_id=a.organization_id AND p.id=a.position_id
WHERE e.deleted_at IS NULL;
COMMENT ON VIEW v_employee_current_profile IS 'Penempatan aktif pegawai untuk pencarian dashboard; histori tetap di employee_assignments.';

-- Ringkasan indikator pimpinan: hanya agregat dan status, bukan dokumen sensitif.
CREATE VIEW v_employee_attention_summary AS
SELECT
  e.organization_id,
  e.id AS employee_id,
  e.employee_no,
  e.full_name,
  count(*) FILTER (WHERE s.attendance_status='absent') AS absent_days,
  count(*) FILTER (WHERE s.late_minutes>0) AS late_days,
  COALESCE(sum(s.late_minutes),0) AS total_late_minutes,
  count(*) FILTER (WHERE s.attendance_status='needs_review') AS attendance_needs_review
FROM employees e
LEFT JOIN attendance_daily_summaries s
  ON s.organization_id=e.organization_id
 AND s.employee_id=e.id
 AND s.work_date >= current_date - 30
WHERE e.deleted_at IS NULL
GROUP BY e.organization_id,e.id,e.employee_no,e.full_name;
COMMENT ON VIEW v_employee_attention_summary IS 'Ringkasan 30 hari untuk dashboard pimpinan/HRD tanpa membuka bukti sensitif.';

CREATE VIEW v_user_identity AS
SELECT user_account.id AS user_id,user_account.username::text AS username,
  COALESCE(employee.full_name,platform_profile.full_name,'@' || user_account.username::text) AS display_name,
  CASE WHEN employee.id IS NOT NULL THEN 'employee' WHEN platform_profile.user_id IS NOT NULL THEN 'platform' ELSE 'username' END AS identity_source,
  COALESCE(contact.work_email,contact.personal_email,platform_profile.email)::text AS contact_email,
  COALESCE(contact.whatsapp,platform_profile.whatsapp) AS whatsapp,
  employee.id AS employee_id,employee.organization_id AS employee_organization_id,
  employee.preferred_name,contact.personal_email::text AS personal_email,contact.work_email::text AS work_email
FROM users user_account
LEFT JOIN employees employee ON employee.user_id=user_account.id AND employee.deleted_at IS NULL
LEFT JOIN employee_contacts contact ON contact.organization_id=employee.organization_id AND contact.employee_id=employee.id
LEFT JOIN platform_user_profiles platform_profile ON platform_profile.user_id=user_account.id;
COMMENT ON VIEW v_user_identity IS 'Identitas terpusat: profil pegawai, profil platform, lalu username.';
-- updated_at diterapkan hanya pada tabel yang memang dapat diedit.
DO $$
DECLARE table_name text;
BEGIN
  FOREACH table_name IN ARRAY ARRAY[
    'organizations','organization_subscriptions','organization_branding','locations','organization_unit_types','organization_units','positions',
    'users','platform_user_profiles','employees','employee_contacts','employment_types','work_shifts','attendance_points','leave_types','leave_requests','leave_entitlements','disciplinary_action_types'
  ]
  LOOP
    EXECUTE format(
      'CREATE TRIGGER trg_%I_updated_at BEFORE UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION set_updated_at()',
      table_name,table_name
    );
  END LOOP;
END;
$$;

-- Role sistem. Permission detail sebaiknya di-seed melalui migration aplikasi.
INSERT INTO roles(code,name,scope,description,is_system) VALUES
  ('superadmin','Super Administrator','platform','Membuat organisasi, lokasi awal, dan akun admin.',true),
  ('leader','Pimpinan','organization','Memantau dashboard dan histori sesuai cakupan tanpa mengubah data HRD.',true),
  ('hrd','HRD','organization','Mengelola pegawai, absensi, izin, rolling, kontrak, dan tindakan disiplin.',true),
  ('employee','Pegawai','self','Mengakses data sendiri dan kanal self-service masa depan.',true)
ON CONFLICT (code) DO NOTHING;

INSERT INTO permissions(code,description) VALUES
  ('employees.read','Melihat daftar dan detail pegawai.'),
  ('employees.read_sensitive','Melihat data pribadi dan administrasi sensitif pegawai.'),
  ('employees.export_sensitive','Mengekspor profil administratif sensitif pegawai ke Excel.'),
  ('employees.create','Membuat profil pegawai.'),
  ('employees.update','Memperbarui profil pegawai.'),
  ('employees.deactivate','Mengakhiri status aktif pegawai.'),
  ('assignments.read','Melihat histori penempatan pegawai.'),
  ('assignments.manage','Membuat penempatan awal, rolling, mutasi, promosi, dan demosi.'),
  ('contracts.read','Melihat kontrak kerja pegawai.'),
  ('contracts.manage','Membuat dan memperbarui siklus kontrak kerja.'),
  ('discipline.read','Melihat kasus dan histori sanksi.'),
  ('discipline.manage','Membuka kasus dan menerbitkan tindakan disiplin.'),
  ('discipline_settings.read','Melihat pengaturan sanksi organisasi.'),
  ('discipline_settings.manage','Mengubah pengaturan sanksi organisasi.'),
  ('accounts.read','Melihat akun organisasi.'),
  ('accounts.manage','Membuat, menautkan, dan mengubah akun organisasi.'),
  ('employee_import.read','Melihat batch dan pratinjau import pegawai.'),
  ('employee_import.manage','Mengunggah, memvalidasi, dan commit import pegawai.'),
  ('leave_types.read','Melihat master jenis cuti dan izin.'),
  ('leave_types.manage','Membuat dan mengubah master jenis cuti dan izin.'),
  ('leave_requests.read','Melihat pencatatan, saldo, dan histori cuti atau izin.'),
  ('leave_requests.manage','Mencatat dan membatalkan cuti atau izin.'),
  ('leave_balances.manage','Menyesuaikan saldo cuti pegawai.'),
  ('private_files.read','Melihat metadata file privat.'),
  ('private_files.read_sensitive','Melihat dan mengunduh file sensitif.'),
  ('private_files.manage','Mengunggah dan melakukan soft delete file privat.'),
  ('storage_maintenance.manage','Memeriksa dan membersihkan byte file profil yang tidak lagi digunakan.'),
  ('system_backup.manage','Membuat, melihat, memverifikasi, mengunduh, dan menghapus paket backup seluruh sistem.'),
  ('employees.read_self','Melihat profil pegawai milik akun sendiri.'),
  ('assignments.read_self','Melihat penempatan milik akun sendiri.'),
  ('contracts.read_self','Melihat kontrak milik akun sendiri.'),
  ('private_files.read_self','Melihat file privat milik akun sendiri.'),
  ('profile_self.read','Membaca profil akun sendiri.'),
  ('profile_self.update','Memperbarui kontak profil dan password akun sendiri.')
ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description;

INSERT INTO role_permissions(role_id,permission_id)
SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code IN ('superadmin','hrd')
  AND permission.code IN (
    'employees.read','employees.read_sensitive','employees.export_sensitive','employees.create','employees.update','employees.deactivate',
    'assignments.read','assignments.manage','contracts.read','contracts.manage',
    'discipline.read','discipline.manage','discipline_settings.read','discipline_settings.manage','accounts.read','accounts.manage',
    'employee_import.read','employee_import.manage',
    'leave_types.read','leave_types.manage','leave_requests.read','leave_requests.manage','leave_balances.manage',
    'private_files.read','private_files.read_sensitive','private_files.manage',
    'profile_self.read','profile_self.update'
  )
ON CONFLICT DO NOTHING;

INSERT INTO role_permissions(role_id,permission_id)
SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code='superadmin' AND permission.code='storage_maintenance.manage'
ON CONFLICT DO NOTHING;

INSERT INTO role_permissions(role_id,permission_id)
SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code='superadmin' AND permission.code='system_backup.manage'
ON CONFLICT DO NOTHING;

INSERT INTO role_permissions(role_id,permission_id)
SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code='leader'
  AND permission.code IN (
    'employees.read','employees.read_sensitive','assignments.read','contracts.read',
    'discipline.read','leave_types.read','leave_requests.read','private_files.read','private_files.read_sensitive',
    'profile_self.read','profile_self.update'
  )
ON CONFLICT DO NOTHING;

INSERT INTO role_permissions(role_id,permission_id)
SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code='employee'
  AND permission.code IN (
    'employees.read_self','assignments.read_self','contracts.read_self','private_files.read_self',
    'profile_self.read','profile_self.update'
  )
ON CONFLICT DO NOTHING;

DO $$
DECLARE
  superadmin_permission_count integer;
  hrd_permission_count integer;
  leader_permission_count integer;
  employee_permission_count integer;
BEGIN
  SELECT COUNT(*) FILTER (WHERE role.code='superadmin'),
         COUNT(*) FILTER (WHERE role.code='hrd'),
         COUNT(*) FILTER (WHERE role.code='leader'),
         COUNT(*) FILTER (WHERE role.code='employee')
  INTO superadmin_permission_count,hrd_permission_count,
       leader_permission_count,employee_permission_count
  FROM role_permissions mapping
  JOIN roles role ON role.id=mapping.role_id
  JOIN permissions permission ON permission.id=mapping.permission_id
  WHERE permission.code IN (
    'employees.read','employees.read_sensitive','employees.export_sensitive','employees.create','employees.update','employees.deactivate',
    'assignments.read','assignments.manage','contracts.read','contracts.manage',
    'discipline.read','discipline.manage','discipline_settings.read','discipline_settings.manage','accounts.read','accounts.manage',
    'employee_import.read','employee_import.manage',
    'leave_types.read','leave_types.manage','leave_requests.read','leave_requests.manage','leave_balances.manage',
    'private_files.read','private_files.read_sensitive','private_files.manage',
    'storage_maintenance.manage',
    'employees.read_self','assignments.read_self','contracts.read_self','private_files.read_self',
    'profile_self.read','profile_self.update'
  );

  IF superadmin_permission_count<>29 OR hrd_permission_count<>28
    OR leader_permission_count<>11 OR employee_permission_count<>6 THEN
    RAISE EXCEPTION
      'Seed permission tidak lengkap: superadmin %, hrd %, leader %, employee %',
      superadmin_permission_count,hrd_permission_count,
      leader_permission_count,employee_permission_count;
  END IF;
END;
$$;
CREATE TABLE organization_retirement_policies (
  organization_id bigint PRIMARY KEY REFERENCES organizations(id),
  retirement_age smallint NOT NULL CHECK (retirement_age BETWEEN 18 AND 100),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by_user_id bigint REFERENCES users(id),
  change_reason text NOT NULL CHECK (length(trim(change_reason)) BETWEEN 5 AND 1000)
);

-- Pertahankan hasil proyeksi organisasi lama; organisasi baru wajib mengatur kebijakannya.
INSERT INTO organization_retirement_policies(organization_id, retirement_age, change_reason)
SELECT id, 58, 'Kebijakan awal dari perhitungan SITOU sebelum pengaturan per organisasi.'
FROM organizations;

INSERT INTO permissions(code, description) VALUES
('retirement_policy.read', 'Melihat kebijakan pensiun organisasi.'),
('retirement_policy.manage', 'Mengatur usia pensiun organisasi dengan alasan dan audit.')
ON CONFLICT (code) DO NOTHING;
INSERT INTO role_permissions(role_id, permission_id)
SELECT r.id, p.id FROM roles r CROSS JOIN permissions p
WHERE (r.code IN ('superadmin','hrd','leader') AND p.code='retirement_policy.read')
   OR (r.code IN ('superadmin','hrd') AND p.code='retirement_policy.manage')
ON CONFLICT DO NOTHING;
-- Dashboard Pegawai: izin baca pribadi (migration 059).
-- Ringkasan pribadi saja. Tidak memberi akses administrasi, dokumen atau persetujuan.
INSERT INTO permissions(code,description) VALUES
 ('leave_requests.read_self','Melihat cuti, izin dan saldo milik akun sendiri.'),
 ('disciplinary_actions.read_self','Melihat ringkasan tindakan disiplin resmi milik akun sendiri.')
ON CONFLICT (code) DO NOTHING;

INSERT INTO role_permissions(role_id,permission_id)
SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code='employee' AND permission.code IN ('leave_requests.read_self','disciplinary_actions.read_self')
ON CONFLICT DO NOTHING;

-- Ringkasan pribadi HRD/Pimpinan (migration 062). Service tetap mengunci ke profil sesi.
INSERT INTO role_permissions(role_id, permission_id)
SELECT role.id, permission.id FROM roles role CROSS JOIN permissions permission
WHERE role.code IN ('hrd','leader') AND permission.code IN (
  'employees.read_self','assignments.read_self','contracts.read_self',
  'leave_requests.read_self','disciplinary_actions.read_self','private_files.read_self'
)
ON CONFLICT DO NOTHING;

COMMIT;

-- CATATAN DEPLOYMENT:
-- 1. Onboarding organisasi dilakukan dalam satu transaksi: buat organizations, branding,
--    periode pertama organization_subscriptions, role HRD, serta master awal organisasi.
-- 2. Seed discipline_rules di atas hanya berlaku untuk organisasi yang sudah ada
--    saat migration dijalankan; onboarding organisasi baru wajib membuat seed yang sama.
-- 3. Jalankan ensure_attendance_month_partition() untuk bulan berjalan dan 2 bulan
--    ke depan melalui migration/scheduler.
-- 4. Seluruh query organisasi wajib memuat organization_id walaupun sudah memakai FK.
-- 5. Query file tidak pernah mengembalikan object_key langsung ke klien; API membuat
--    respons stream atau URL singkat setelah pemeriksaan permission.
-- 6. Organisasi hanya boleh masuk jika organizations.is_active=true dan memiliki periode
--    organization_subscriptions berstatus active/grace pada tanggal berjalan.
-- 7. Perpanjangan langganan selalu INSERT record baru. Jangan mengubah ends_on periode
--    lama karena histori penggunaan dan perpanjangan harus tetap dapat diaudit.
-- 8. Service wajib mencegah dua periode active/grace untuk organisasi yang sama saling
--    bertumpang tindih dan memperbarui status berdasarkan tanggal melalui scheduled job.

-- Migration 045: fondasi Inventaris.
-- Fondasi Inventaris: modul, paket akses per membership, dan gudang.
CREATE TABLE access_modules (
  code varchar(40) PRIMARY KEY, name varchar(100) NOT NULL
);
CREATE TABLE access_packages (
  code varchar(60) PRIMARY KEY, module_code varchar(40) NOT NULL REFERENCES access_modules(code),
  name varchar(100) NOT NULL, UNIQUE(module_code,code)
);
CREATE TABLE access_package_permissions (
  package_code varchar(60) NOT NULL REFERENCES access_packages(code),
  permission_id bigint NOT NULL REFERENCES permissions(id), PRIMARY KEY(package_code,permission_id)
);
CREATE TABLE organization_modules (
  organization_id bigint NOT NULL REFERENCES organizations(id),
  module_code varchar(40) NOT NULL REFERENCES access_modules(code),
  is_enabled boolean NOT NULL DEFAULT false, version integer NOT NULL DEFAULT 1 CHECK(version>0),
  updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(organization_id,module_code)
);
CREATE TABLE inventory_warehouses (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id), location_id bigint NOT NULL,
  name varchar(100) NOT NULL CHECK(length(trim(name))>0), notes text,
  is_active boolean NOT NULL DEFAULT true, version integer NOT NULL DEFAULT 1 CHECK(version>0),
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(organization_id,id),
  FOREIGN KEY(organization_id,location_id) REFERENCES locations(organization_id,id)
);
CREATE INDEX ix_inventory_warehouses_location ON inventory_warehouses(organization_id,location_id,id);
CREATE TABLE user_access_packages (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id), membership_id bigint NOT NULL,
  package_code varchar(60) NOT NULL REFERENCES access_packages(code),
  scope_mode varchar(20) NOT NULL CHECK(scope_mode IN ('all','selected')),
  is_active boolean NOT NULL DEFAULT true, updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(organization_id,id), UNIQUE(organization_id,membership_id,package_code),
  FOREIGN KEY(organization_id,membership_id) REFERENCES user_organization_roles(organization_id,id)
);
CREATE TABLE user_package_warehouse_scopes (
  organization_id bigint NOT NULL, grant_id bigint NOT NULL, warehouse_id bigint NOT NULL,
  PRIMARY KEY(organization_id,grant_id,warehouse_id),
  FOREIGN KEY(organization_id,grant_id) REFERENCES user_access_packages(organization_id,id),
  FOREIGN KEY(organization_id,warehouse_id) REFERENCES inventory_warehouses(organization_id,id)
);
CREATE INDEX ix_package_warehouse_reference ON user_package_warehouse_scopes(organization_id,warehouse_id,grant_id);
COMMENT ON TABLE user_access_packages IS 'Paket permission per membership organisasi; permission dan scope harus dievaluasi berpasangan.';
COMMENT ON TABLE inventory_warehouses IS 'Gudang organisasi pada lokasi operasional; bukan saldo stok atau aset.';
COMMENT ON TABLE organization_modules IS 'Aktivasi fitur organisasi terpisah dari paket akun; tanpa record berarti nonaktif.';
INSERT INTO access_modules(code,name) VALUES('inventory','Inventaris');
INSERT INTO access_modules(code,name) VALUES('attendance','Absensi');
INSERT INTO access_modules(code,name) VALUES('attendance_selfie_check','Pemeriksaan selfie');
INSERT INTO access_packages(code,module_code,name) VALUES
 ('inventory_reader','inventory','Pembaca Persediaan'),('inventory_manager','inventory','Pengelola Persediaan');
INSERT INTO permissions(code,description) VALUES
 ('inventory.stock.read','Membuka Stok Barang'),('inventory.transactions.read','Membuka Transaksi Barang'),
 ('inventory.reports.read','Membuka Laporan Distribusi'),('inventory.master.read','Membuka Data Master Inventaris'),
 ('inventory.warehouses.read','Membaca gudang berizin'),('inventory.warehouses.create','Membuat gudang dengan cakupan seluruh gudang'),
 ('inventory.warehouses.update','Mengubah gudang berizin'),('access.packages.delegate','Memberikan paket akses dalam batas delegasi'),
 ('access.modules.manage','Mengaktifkan modul organisasi');
INSERT INTO access_package_permissions(package_code,permission_id)
 SELECT package.code,permission.id FROM access_packages package CROSS JOIN permissions permission
 WHERE permission.code LIKE 'inventory.%' AND
 (package.code='inventory_manager' OR permission.code LIKE '%.read');
INSERT INTO role_permissions(role_id,permission_id)
 SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
 WHERE (role.code='superadmin' AND (permission.code LIKE 'inventory.%' OR permission.code LIKE 'access.%'))
 OR (role.code='hrd' AND permission.code='access.packages.delegate');

-- Migration 046: kunci lokasi historis gudang.
-- Lokasi tetap terkunci setelah pernah dipakai dalam grant, termasuk scope yang berubah.
ALTER TABLE inventory_warehouses ADD COLUMN location_locked boolean NOT NULL DEFAULT false;
UPDATE inventory_warehouses warehouse SET location_locked=true
WHERE EXISTS(SELECT 1 FROM user_package_warehouse_scopes scope WHERE scope.organization_id=warehouse.organization_id AND scope.warehouse_id=warehouse.id)
   OR EXISTS(SELECT 1 FROM user_access_packages grant_record WHERE grant_record.organization_id=warehouse.organization_id AND grant_record.scope_mode='all');

-- Migration 047: katalog dan gudang.
CREATE TABLE inventory_categories (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, organization_id bigint NOT NULL REFERENCES organizations(id),
 name varchar(100) NOT NULL CHECK(length(trim(name))>0), notes text, is_active boolean NOT NULL DEFAULT true,
 version integer NOT NULL DEFAULT 1 CHECK(version>0), created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id)
);
CREATE UNIQUE INDEX uq_inventory_category_name ON inventory_categories(organization_id,lower(trim(name)));
CREATE TABLE inventory_units (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, organization_id bigint NOT NULL REFERENCES organizations(id),
 code varchar(40) NOT NULL CHECK(code=upper(trim(code)) AND code ~ '^[A-Z0-9_-]+$'),
 name varchar(100) NOT NULL CHECK(length(trim(name))>0), notes text, allows_fractional boolean NOT NULL DEFAULT false,
 is_active boolean NOT NULL DEFAULT true,version integer NOT NULL DEFAULT 1 CHECK(version>0),created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id),UNIQUE(organization_id,code)
);
CREATE UNIQUE INDEX uq_inventory_unit_name ON inventory_units(organization_id,lower(trim(name)));
CREATE TABLE inventory_items (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,organization_id bigint NOT NULL REFERENCES organizations(id),
 code varchar(40) NOT NULL CHECK(code=upper(trim(code)) AND code ~ '^[A-Z0-9_-]+$'),name varchar(160) NOT NULL CHECK(length(trim(name))>0),
 category_id bigint NOT NULL,unit_id bigint NOT NULL,photo_file_id bigint,notes text,is_active boolean NOT NULL DEFAULT true,
 version integer NOT NULL DEFAULT 1 CHECK(version>0),created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id),UNIQUE(organization_id,code),
 FOREIGN KEY(organization_id,category_id) REFERENCES inventory_categories(organization_id,id),
 FOREIGN KEY(organization_id,unit_id) REFERENCES inventory_units(organization_id,id),
 FOREIGN KEY(organization_id,photo_file_id) REFERENCES stored_files(organization_id,id)
);
CREATE TABLE inventory_item_warehouses (
 organization_id bigint NOT NULL,item_id bigint NOT NULL,warehouse_id bigint NOT NULL,
 minimum_stock numeric(18,3) NOT NULL DEFAULT 0 CHECK(minimum_stock>=0),is_active boolean NOT NULL DEFAULT true,
 version integer NOT NULL DEFAULT 1 CHECK(version>0),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(organization_id,item_id,warehouse_id),
 FOREIGN KEY(organization_id,item_id) REFERENCES inventory_items(organization_id,id),
 FOREIGN KEY(organization_id,warehouse_id) REFERENCES inventory_warehouses(organization_id,id)
);
CREATE INDEX ix_inventory_items_category ON inventory_items(organization_id,category_id,id);
CREATE INDEX ix_inventory_items_unit ON inventory_items(organization_id,unit_id,id);
CREATE INDEX ix_inventory_item_warehouses_scope ON inventory_item_warehouses(organization_id,warehouse_id,item_id);
COMMENT ON TABLE inventory_items IS 'Katalog bersama organisasi; tidak menyimpan saldo stok atau aset.';
COMMENT ON TABLE inventory_item_warehouses IS 'Ketersediaan katalog dan batas minimum per gudang; saldo berasal dari ledger pada tahap transaksi berikutnya.';
INSERT INTO permissions(code,description) VALUES
 ('inventory.catalog.read','Membaca katalog bersama organisasi'),('inventory.catalog.create','Menambah katalog dengan cakupan seluruh gudang'),
 ('inventory.catalog.update','Mengubah katalog dengan cakupan seluruh gudang'),('inventory.item_warehouses.update','Mengatur barang dan stok minimum gudang berizin');
INSERT INTO access_package_permissions(package_code,permission_id)
 SELECT package.code,permission.id FROM access_packages package CROSS JOIN permissions permission
 WHERE package.module_code='inventory' AND permission.code IN ('inventory.catalog.read','inventory.catalog.create','inventory.catalog.update','inventory.item_warehouses.update')
 AND (package.code='inventory_manager' OR permission.code='inventory.catalog.read');
INSERT INTO role_permissions(role_id,permission_id) SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
 WHERE role.code='superadmin' AND permission.code IN ('inventory.catalog.read','inventory.catalog.create','inventory.catalog.update','inventory.item_warehouses.update');

-- Migration 049: master Inventaris hanya bagi Pengelola.
-- Lihat Saja tetap membaca data operasional, tetapi tidak membuka master Inventaris.
DELETE FROM access_package_permissions mapping
USING permissions permission
WHERE mapping.permission_id=permission.id
  AND mapping.package_code='inventory_reader'
  AND permission.code='inventory.master.read';
UPDATE access_packages SET name='Lihat Saja Persediaan' WHERE code='inventory_reader';

-- Migration 050: akses master organisasi terpisah dari gudang operasional.
-- Pisahkan master organisasi dari operasional gudang tanpa memberi grant baru otomatis.
INSERT INTO access_packages(code,module_code,name)
VALUES('inventory_master','inventory','Pengelola Master Inventaris');
UPDATE access_packages SET name='Pengelola Gudang' WHERE code='inventory_manager';
DELETE FROM access_package_permissions mapping USING permissions permission
WHERE mapping.permission_id=permission.id AND mapping.package_code='inventory_manager'
  AND permission.code IN ('inventory.master.read','inventory.catalog.create','inventory.catalog.update',
    'inventory.warehouses.create','inventory.warehouses.update');
INSERT INTO access_package_permissions(package_code,permission_id)
SELECT 'inventory_master',id FROM permissions WHERE code IN (
  'inventory.master.read','inventory.catalog.read','inventory.catalog.create','inventory.catalog.update',
  'inventory.warehouses.read','inventory.warehouses.create','inventory.warehouses.update');
ALTER TABLE user_access_packages ADD CONSTRAINT ck_inventory_master_organization_scope
CHECK(package_code <> 'inventory_master' OR scope_mode='all');

-- Migration 051: hak menu HRIS dan satu admin penuh organisasi.
-- Konfigurasi HRD; migration 053 membekukan hak akun lama sebagai grant eksplisit.
CREATE TABLE organization_hris_access_policies (
 organization_id bigint PRIMARY KEY REFERENCES organizations(id),
 enabled boolean NOT NULL DEFAULT false, primary_membership_id bigint,
 version integer NOT NULL DEFAULT 1, updated_at timestamptz NOT NULL DEFAULT now(),
 updated_by_user_id bigint REFERENCES users(id),
 FOREIGN KEY(organization_id,primary_membership_id) REFERENCES user_organization_roles(organization_id,id)
);
COMMENT ON COLUMN organization_hris_access_policies.primary_membership_id IS
 'NULL berarti belum ada admin HRD penuh; grant HRIS eksplisit tetap berlaku.';
CREATE TABLE hris_menu_definitions (
 code varchar(80) PRIMARY KEY, label varchar(120) NOT NULL, group_label varchar(80) NOT NULL,
 route_path varchar(160) NOT NULL UNIQUE, can_manage boolean NOT NULL
);
INSERT INTO hris_menu_definitions(code,label,group_label,route_path,can_manage) VALUES
 ('leave-summary-report','Rekap Cuti & Izin','Laporan','/reports/leave-summary',false),
 ('attendance-summary-report','Rekap Absensi','Laporan','/reports/attendance-summary',false),
 ('dashboard','Dashboard','Dashboard','/dashboard',false),
 ('master-locations','Lokasi','Data Master','/master-data/locations',true),
 ('master-organization-unit-types','Jenis Unit Organisasi','Data Master','/master-data/organization-unit-types',true),
 ('master-organization-units','Divisi & Unit','Data Master','/master-data/organization-units',true),
 ('master-positions','Jabatan','Data Master','/master-data/positions',true),
 ('master-employment-types','Jenis Kepegawaian','Data Master','/master-data/employment-types',true),
 ('employees','Data Pegawai','Kepegawaian','/employees',true),
 ('leave-requests','Cuti & Izin','Kepegawaian','/leave-requests',true),
 ('expiring-contracts-report','Kontrak Akan Berakhir','Laporan','/reports/expiring-contracts',false),
 ('retirement-report','Proyeksi Pensiun','Laporan','/reports/retirements',false),
 ('disciplinary-actions-report','Sanksi Pegawai','Laporan','/reports/disciplinary-actions',false),
 ('leave-settings','Aturan Cuti & Izin','Pengaturan Organisasi','/organization-settings/leave-types',true),
 ('disciplinary-action-settings','Pengaturan Sanksi','Pengaturan Organisasi','/organization-settings/disciplinary-actions',true),
 ('retirement-policy','Kebijakan Pensiun','Pengaturan Organisasi','/organization-settings/retirement',true);
CREATE TABLE user_hris_menu_grants (
 organization_id bigint NOT NULL REFERENCES organizations(id), membership_id bigint NOT NULL,
 menu_code varchar(80) NOT NULL REFERENCES hris_menu_definitions(code),
 access_level varchar(10) NOT NULL CHECK(access_level IN ('read','manage')),
 PRIMARY KEY(organization_id,membership_id,menu_code),
 FOREIGN KEY(organization_id,membership_id) REFERENCES user_organization_roles(organization_id,id)
);
CREATE TABLE user_hris_access_settings (
 organization_id bigint NOT NULL REFERENCES organizations(id), membership_id bigint NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now(), updated_by_user_id bigint REFERENCES users(id),
 PRIMARY KEY(organization_id,membership_id),
 FOREIGN KEY(organization_id,membership_id) REFERENCES user_organization_roles(organization_id,id)
);

-- Migration 052: delegasi akun Pegawai dan fitur non-HRIS.
-- Delegasi akun Pegawai terpisah dari penggunaan fitur dan administrasi HRIS penuh.
ALTER TABLE user_hris_access_settings
 ADD COLUMN can_manage_employee_accounts boolean NOT NULL DEFAULT false,
 ADD COLUMN can_delegate_employee_features boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT hris_delegation_requires_account_management
 CHECK (NOT can_delegate_employee_features OR can_manage_employee_accounts);

-- Migration 054: transaksi dan riwayat stok Inventaris.
CREATE TABLE inventory_transactions (
  id uuid PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  warehouse_id bigint,
  kind varchar(20) NOT NULL CHECK (kind IN ('opening','receipt','issue','return','stocktake','reversal')),
  status varchar(12) NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','posted')),
  occurred_on date,
  recorded_at timestamptz,
  reference_no varchar(100),
  notes text,
  late_reason text,
  destination_location_id bigint,
  destination_unit_id bigint,
  recipient_employee_id bigint,
  source_transaction_id uuid,
  reversal_of_id uuid,
  draft_payload jsonb,
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id,id),
  UNIQUE (organization_id,warehouse_id,id),
  FOREIGN KEY (organization_id,warehouse_id) REFERENCES inventory_warehouses(organization_id,id),
  FOREIGN KEY (organization_id,destination_location_id) REFERENCES locations(organization_id,id),
  FOREIGN KEY (organization_id,destination_unit_id) REFERENCES organization_units(organization_id,id),
  FOREIGN KEY (organization_id,recipient_employee_id) REFERENCES employees(organization_id,id),
  FOREIGN KEY (organization_id,source_transaction_id) REFERENCES inventory_transactions(organization_id,id),
  FOREIGN KEY (organization_id,reversal_of_id) REFERENCES inventory_transactions(organization_id,id),
  CHECK ((status='draft' AND recorded_at IS NULL) OR (status='posted' AND warehouse_id IS NOT NULL AND recorded_at IS NOT NULL AND occurred_on IS NOT NULL)),
  CHECK ((kind='reversal') = (reversal_of_id IS NOT NULL))
);
CREATE UNIQUE INDEX uq_inventory_reversal_once ON inventory_transactions(organization_id,reversal_of_id) WHERE reversal_of_id IS NOT NULL;
CREATE INDEX ix_inventory_transactions_list ON inventory_transactions(organization_id,warehouse_id,occurred_on DESC,id DESC) WHERE status='posted';
CREATE INDEX ix_inventory_transactions_drafts ON inventory_transactions(organization_id,created_by_user_id,created_at DESC) WHERE status='draft';
CREATE TABLE inventory_transaction_lines (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  transaction_id uuid NOT NULL,
  item_id bigint NOT NULL,
  quantity numeric(18,3) NOT NULL CHECK (quantity >= 0),
  delta numeric(18,3) NOT NULL,
  source_line_id bigint,
  UNIQUE (organization_id,id),
  UNIQUE (organization_id,transaction_id,item_id),
  FOREIGN KEY (organization_id,transaction_id) REFERENCES inventory_transactions(organization_id,id),
  FOREIGN KEY (organization_id,item_id) REFERENCES inventory_items(organization_id,id),
  FOREIGN KEY (organization_id,source_line_id) REFERENCES inventory_transaction_lines(organization_id,id)
);
CREATE INDEX ix_inventory_lines_source ON inventory_transaction_lines(organization_id,source_line_id) WHERE source_line_id IS NOT NULL;
CREATE TABLE inventory_stock_openings (
  organization_id bigint NOT NULL,
  warehouse_id bigint NOT NULL,
  item_id bigint NOT NULL,
  transaction_id uuid NOT NULL,
  occurred_on date NOT NULL,
  PRIMARY KEY (organization_id,warehouse_id,item_id),
  FOREIGN KEY (organization_id,warehouse_id,transaction_id) REFERENCES inventory_transactions(organization_id,warehouse_id,id),
  FOREIGN KEY (organization_id,item_id,warehouse_id) REFERENCES inventory_item_warehouses(organization_id,item_id,warehouse_id)
);
CREATE TABLE inventory_stock_movements (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  warehouse_id bigint NOT NULL,
  item_id bigint NOT NULL,
  transaction_id uuid NOT NULL,
  line_id bigint NOT NULL,
  occurred_on date NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  delta numeric(18,3) NOT NULL,
  UNIQUE (organization_id,line_id),
  FOREIGN KEY (organization_id,warehouse_id,transaction_id) REFERENCES inventory_transactions(organization_id,warehouse_id,id),
  FOREIGN KEY (organization_id,line_id) REFERENCES inventory_transaction_lines(organization_id,id),
  FOREIGN KEY (organization_id,item_id,warehouse_id) REFERENCES inventory_item_warehouses(organization_id,item_id,warehouse_id)
);
CREATE INDEX ix_inventory_movements_history ON inventory_stock_movements(organization_id,warehouse_id,item_id,occurred_on,id);
CREATE TABLE inventory_stock_balances (
  organization_id bigint NOT NULL,
  warehouse_id bigint NOT NULL,
  item_id bigint NOT NULL,
  quantity numeric(18,3) NOT NULL CHECK (quantity >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id,warehouse_id,item_id),
  FOREIGN KEY (organization_id,item_id,warehouse_id) REFERENCES inventory_item_warehouses(organization_id,item_id,warehouse_id)
);
CREATE TABLE inventory_transaction_files (
  organization_id bigint NOT NULL,
  transaction_id uuid NOT NULL,
  file_id bigint NOT NULL,
  purpose varchar(24) NOT NULL CHECK (purpose IN ('purchase_proof','request_document','handover_photo')),
  PRIMARY KEY (organization_id,transaction_id,file_id),
  FOREIGN KEY (organization_id,transaction_id) REFERENCES inventory_transactions(organization_id,id),
  FOREIGN KEY (organization_id,file_id) REFERENCES stored_files(organization_id,id)
);
INSERT INTO permissions(code,description) VALUES
 ('inventory.transactions.create','Mencatat transaksi stok pada gudang berizin'),
 ('inventory.transactions.cancel','Membatalkan transaksi stok pada gudang berizin');
INSERT INTO access_package_permissions(package_code,permission_id)
 SELECT 'inventory_manager',id FROM permissions WHERE code IN ('inventory.transactions.create','inventory.transactions.cancel');
INSERT INTO role_permissions(role_id,permission_id)
 SELECT role.id,permission.id FROM roles role CROSS JOIN permissions permission
 WHERE role.code='superadmin' AND permission.code IN ('inventory.transactions.create','inventory.transactions.cancel');
COMMENT ON TABLE inventory_stock_movements IS 'Riwayat perubahan stok append-only; saldo dihitung ulang ketika transaksi bertanggal lampau diposting.';

-- Migration 055: lampiran transaksi dan pembatasan mutasi histori di database.
CREATE FUNCTION prevent_inventory_posted_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status='posted' THEN
    RAISE EXCEPTION 'Transaksi stok terposting tidak boleh diubah atau dihapus.';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER inventory_posted_immutable BEFORE UPDATE OR DELETE ON inventory_transactions
  FOR EACH ROW EXECUTE FUNCTION prevent_inventory_posted_change();
CREATE FUNCTION prevent_inventory_ledger_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Riwayat stok tidak boleh diubah atau dihapus.';
END $$;
CREATE TRIGGER inventory_lines_immutable BEFORE UPDATE OR DELETE ON inventory_transaction_lines
  FOR EACH ROW EXECUTE FUNCTION prevent_inventory_ledger_change();
CREATE TRIGGER inventory_movements_immutable BEFORE UPDATE OR DELETE ON inventory_stock_movements
  FOR EACH ROW EXECUTE FUNCTION prevent_inventory_ledger_change();
CREATE TRIGGER inventory_openings_immutable BEFORE UPDATE OR DELETE ON inventory_stock_openings
  FOR EACH ROW EXECUTE FUNCTION prevent_inventory_ledger_change();

-- Migration 056: draft transaksi yang dapat dipulihkan bersama lampiran privat.
ALTER TABLE inventory_transactions
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN draft_expires_at timestamptz,
  ADD COLUMN draft_discarded_at timestamptz,
  ADD COLUMN draft_step smallint NOT NULL DEFAULT 0 CHECK (draft_step BETWEEN 0 AND 3);
ALTER TABLE inventory_transactions ADD CONSTRAINT ck_inventory_draft_expiry
  CHECK ((status='draft' AND draft_expires_at IS NOT NULL) OR (status='posted' AND draft_expires_at IS NULL));
CREATE INDEX ix_inventory_draft_expiry ON inventory_transactions(draft_expires_at) WHERE status='draft';
ALTER TABLE stored_files ADD COLUMN inventory_transaction_draft_id uuid;
ALTER TABLE stored_files ADD CONSTRAINT fk_stored_file_inventory_draft
  FOREIGN KEY (organization_id,inventory_transaction_draft_id) REFERENCES inventory_transactions(organization_id,id);
ALTER TABLE stored_files DROP CONSTRAINT ck_stored_files_lifecycle_consistency;
ALTER TABLE stored_files ADD CONSTRAINT ck_stored_files_lifecycle_consistency CHECK (
  (lifecycle_status='draft' AND ((onboarding_draft_id IS NOT NULL AND inventory_transaction_draft_id IS NULL)
    OR (onboarding_draft_id IS NULL AND inventory_transaction_draft_id IS NOT NULL))
    AND draft_slot IS NOT NULL AND deleted_at IS NULL AND content_purged_at IS NULL)
  OR (lifecycle_status='active' AND deleted_at IS NULL AND content_purged_at IS NULL)
  OR (lifecycle_status='deleted' AND deleted_at IS NOT NULL AND content_purged_at IS NULL)
  OR (lifecycle_status='purged' AND deleted_at IS NOT NULL AND content_purged_at IS NOT NULL)
  OR (lifecycle_status='retained' AND deleted_at IS NOT NULL AND retained_at IS NOT NULL AND content_purged_at IS NULL)
  OR (lifecycle_status='quarantined' AND quarantined_at IS NOT NULL AND content_purged_at IS NULL)
);
CREATE UNIQUE INDEX uq_inventory_draft_file_slot ON stored_files(organization_id,inventory_transaction_draft_id,draft_slot)
  WHERE lifecycle_status='draft' AND inventory_transaction_draft_id IS NOT NULL;
CREATE INDEX ix_inventory_draft_file ON stored_files(organization_id,inventory_transaction_draft_id)
  WHERE inventory_transaction_draft_id IS NOT NULL AND deleted_at IS NULL;

-- Migration 057: revisi saldo awal dan proyeksi stok
-- Tidak mengubah dokumen, ledger, atau saldo lama. Proyeksi legacy disalin persis.
ALTER TABLE inventory_transaction_lines ADD UNIQUE(organization_id,item_id,id);
ALTER TABLE inventory_stock_movements ADD UNIQUE(organization_id,line_id,id);
CREATE TABLE inventory_opening_revisions (
 id uuid PRIMARY KEY,
 organization_id bigint NOT NULL,
 warehouse_id bigint NOT NULL,
 item_id bigint NOT NULL,
 original_line_id bigint NOT NULL,
 previous_revision_id uuid,
 occurred_on date NOT NULL,
 quantity numeric(18,3) NOT NULL CHECK(quantity>=0),
 reason text NOT NULL CHECK(length(trim(reason))>=10),
 created_by_user_id bigint NOT NULL REFERENCES users(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 operation_id uuid NOT NULL,
 UNIQUE(organization_id,id),
 UNIQUE(organization_id,warehouse_id,item_id,id),
 UNIQUE(organization_id,operation_id,item_id,warehouse_id),
 FOREIGN KEY(organization_id,warehouse_id,item_id) REFERENCES inventory_stock_openings(organization_id,warehouse_id,item_id),
 FOREIGN KEY(organization_id,item_id,original_line_id) REFERENCES inventory_transaction_lines(organization_id,item_id,id),
 FOREIGN KEY(organization_id,warehouse_id,item_id,previous_revision_id) REFERENCES inventory_opening_revisions(organization_id,warehouse_id,item_id,id)
);
CREATE UNIQUE INDEX uq_inventory_opening_revision_chain ON inventory_opening_revisions(organization_id,warehouse_id,item_id,COALESCE(previous_revision_id,'00000000-0000-0000-0000-000000000000'::uuid));
CREATE INDEX ix_inventory_opening_revision_latest ON inventory_opening_revisions(organization_id,warehouse_id,item_id,created_at DESC);
CREATE TRIGGER inventory_opening_revisions_immutable BEFORE UPDATE OR DELETE ON inventory_opening_revisions
 FOR EACH ROW EXECUTE FUNCTION prevent_inventory_ledger_change();
CREATE TABLE inventory_stock_calculations (
 organization_id bigint NOT NULL,
 warehouse_id bigint NOT NULL,
 item_id bigint NOT NULL,
 version bigint NOT NULL DEFAULT 1,
 state text NOT NULL DEFAULT 'active' CHECK(state IN ('legacy','active')),
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(organization_id,warehouse_id,item_id),
 FOREIGN KEY(organization_id,item_id,warehouse_id) REFERENCES inventory_item_warehouses(organization_id,item_id,warehouse_id)
);
CREATE TABLE inventory_stock_projection (
 organization_id bigint NOT NULL,
 warehouse_id bigint NOT NULL,
 item_id bigint NOT NULL,
 line_id bigint NOT NULL,
 movement_id bigint NOT NULL,
 effective_on date NOT NULL,
 effective_delta numeric(18,3) NOT NULL,
 balance numeric(18,3) NOT NULL CHECK(balance>=0),
 PRIMARY KEY(organization_id,line_id),
 FOREIGN KEY(organization_id,line_id,movement_id) REFERENCES inventory_stock_movements(organization_id,line_id,id),
 FOREIGN KEY(organization_id,line_id) REFERENCES inventory_transaction_lines(organization_id,id),
 FOREIGN KEY(organization_id,item_id,warehouse_id) REFERENCES inventory_item_warehouses(organization_id,item_id,warehouse_id)
);
CREATE INDEX ix_inventory_projection_history ON inventory_stock_projection(organization_id,warehouse_id,item_id,effective_on,movement_id);
INSERT INTO inventory_stock_calculations(organization_id,warehouse_id,item_id,state)
 SELECT DISTINCT organization_id,warehouse_id,item_id,'legacy' FROM inventory_stock_movements;
INSERT INTO inventory_stock_projection(organization_id,warehouse_id,item_id,line_id,movement_id,effective_on,effective_delta,balance)
 SELECT organization_id,warehouse_id,item_id,line_id,id,occurred_on,delta,
 sum(delta) OVER(PARTITION BY organization_id,warehouse_id,item_id ORDER BY occurred_on,id ROWS UNBOUNDED PRECEDING)
 FROM inventory_stock_movements;
INSERT INTO permissions(code,description) VALUES('inventory.openings.correct','Mengoreksi saldo awal pada gudang dengan izin pengelolaan dan koreksi');
INSERT INTO access_packages(code,module_code,name) VALUES('inventory_opening_corrector','inventory','Koreksi Saldo Awal');
INSERT INTO access_package_permissions(package_code,permission_id)
 SELECT 'inventory_opening_corrector',id FROM permissions WHERE code='inventory.openings.correct';
INSERT INTO role_permissions(role_id,permission_id)
 SELECT r.id,p.id FROM roles r CROSS JOIN permissions p WHERE r.code='superadmin' AND p.code='inventory.openings.correct';

-- Migration 063: relasi pemulihan sanksi dan hapus kasus tanpa tindakan.
-- Relasi penggantian eksplisit dan penghapusan logis kasus tanpa tindakan.
ALTER TABLE discipline_cases ADD COLUMN deleted_at timestamptz,
  ADD COLUMN deleted_by_user_id bigint REFERENCES users(id);
ALTER TABLE disciplinary_actions ADD CONSTRAINT uq_actions_org_employee_id UNIQUE(organization_id,employee_id,id);
CREATE TABLE disciplinary_action_replacements (
  organization_id bigint NOT NULL REFERENCES organizations(id),
  employee_id bigint NOT NULL,
  predecessor_action_id bigint NOT NULL,
  successor_action_id bigint NOT NULL,
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(organization_id,predecessor_action_id,successor_action_id),
  CHECK(predecessor_action_id<>successor_action_id),
  FOREIGN KEY(organization_id,employee_id,predecessor_action_id) REFERENCES disciplinary_actions(organization_id,employee_id,id),
  FOREIGN KEY(organization_id,employee_id,successor_action_id) REFERENCES disciplinary_actions(organization_id,employee_id,id)
);
CREATE INDEX ix_action_replacement_successor ON disciplinary_action_replacements(organization_id,successor_action_id);
-- Histori hanya dihubungkan bila audit membuktikan satu publikasi pada request/pelaku yang sama.
WITH publication AS (
 SELECT organization_id,actor_user_id,request_id,entity_id,occurred_at,
 count(*) OVER(PARTITION BY organization_id,actor_user_id,request_id) AS n
 FROM audit_logs WHERE entity_type='disciplinary_action'
 AND action IN ('disciplinary_action.create','disciplinary_action.update')
 AND after_data->>'status'='active' AND request_id IS NOT NULL
)
INSERT INTO disciplinary_action_replacements(organization_id,employee_id,predecessor_action_id,successor_action_id,created_by_user_id,created_at)
SELECT DISTINCT old_action.organization_id,old_action.employee_id,old_action.id,new_action.id,p.actor_user_id,p.occurred_at
FROM publication p JOIN audit_logs old_audit ON old_audit.organization_id=p.organization_id
 AND old_audit.actor_user_id=p.actor_user_id AND old_audit.request_id=p.request_id
 AND old_audit.action='disciplinary_action.supersede' AND old_audit.entity_type='disciplinary_action'
JOIN disciplinary_actions old_action ON old_action.organization_id=p.organization_id AND old_action.id::text=old_audit.entity_id
JOIN disciplinary_actions new_action ON new_action.organization_id=p.organization_id AND new_action.id::text=p.entity_id
 AND new_action.employee_id=old_action.employee_id
WHERE p.n=1 AND old_action.id<>new_action.id ON CONFLICT DO NOTHING;

-- Migration 064: counter nomor kasus per organisasi dan tahun pencatatan.
-- Nomor tidak bergantung pada tanggal kejadian yang dapat dikoreksi.
CREATE TABLE discipline_case_number_counters (
  organization_id bigint NOT NULL REFERENCES organizations(id),
  case_year integer NOT NULL CHECK (case_year BETWEEN 1 AND 9999),
  last_value bigint NOT NULL DEFAULT 0 CHECK (last_value >= 0),
  PRIMARY KEY (organization_id,case_year)
);

-- Sertakan kasus terhapus; baca tahun dan angka dari nomor yang sudah diterbitkan.
-- Nomor lama tidak diubah. Suffix yang melampaui bigint menggagalkan migration
-- agar data tersebut ditinjau, bukan diabaikan lalu berisiko digunakan ulang.
INSERT INTO discipline_case_number_counters(organization_id,case_year,last_value)
SELECT organization_id,(parts)[1]::integer,max((parts)[2]::numeric)::bigint
FROM (
  SELECT organization_id,regexp_match(case_no,'^KASUS-([0-9]{4})-([0-9]+)$') AS parts
  FROM discipline_cases
) numbered
WHERE parts IS NOT NULL
GROUP BY organization_id,(parts)[1]::integer;

CREATE INDEX ix_discipline_cases_employee_recorded
  ON discipline_cases(organization_id,employee_id,opened_at DESC,id DESC)
  WHERE deleted_at IS NULL;
-- Sesi native terpisah dari cookie web; credential mentah tidak disimpan.
CREATE TABLE mobile_auth_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id bigint NOT NULL REFERENCES organizations(id),
  user_id bigint NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  employee_id bigint NOT NULL,
  role_assignment_id bigint NOT NULL,
  credential_version integer NOT NULL CHECK (credential_version>0),
  token_hash varchar(64) NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  CONSTRAINT fk_mobile_session_employee FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  CONSTRAINT fk_mobile_session_membership FOREIGN KEY (organization_id,role_assignment_id) REFERENCES user_organization_roles(organization_id,id),
  CONSTRAINT ck_mobile_session_expiry CHECK (expires_at>created_at AND expires_at<=created_at+interval '7 days'),
  CONSTRAINT ck_mobile_session_revocation CHECK (revoked_at IS NULL OR revoked_at>=created_at)
);
CREATE INDEX ix_mobile_sessions_expiry ON mobile_auth_sessions(expires_at);
CREATE INDEX ix_mobile_sessions_actor ON mobile_auth_sessions(organization_id,user_id) WHERE revoked_at IS NULL;
COMMENT ON TABLE mobile_auth_sessions IS 'Sesi bearer native 7 hari, hash saja, tidak memberi akses cookie web.';


-- BEGIN FOUNDATION 066
-- Fondasi jadwal; tidak mengubah event absensi atau memberikan grant HRD baru.
-- Kode master ini belum dipakai oleh API existing. Jangan memakai CASCADE.
DO $$ BEGIN
  IF EXISTS(SELECT 1 FROM work_shifts GROUP BY organization_id,lower(btrim(name)) HAVING count(*)>1)
    OR EXISTS(SELECT 1 FROM shift_patterns GROUP BY organization_id,lower(btrim(name)) HAVING count(*)>1)
  THEN RAISE EXCEPTION 'Nama shift/pola duplikat harus diperiksa sebelum migration 066'; END IF;
END $$;
ALTER TABLE work_shifts DROP CONSTRAINT uq_work_shifts_code, DROP COLUMN code;
ALTER TABLE shift_patterns DROP CONSTRAINT uq_shift_patterns_code, DROP COLUMN code;
CREATE UNIQUE INDEX uq_work_shifts_name ON work_shifts(organization_id,lower(btrim(name)));
CREATE UNIQUE INDEX uq_shift_patterns_name ON shift_patterns(organization_id,lower(btrim(name)));
ALTER TABLE work_shifts ADD COLUMN version integer NOT NULL DEFAULT 1 CHECK(version>0);

CREATE TABLE work_shift_revisions (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 organization_id bigint NOT NULL REFERENCES organizations(id),
 shift_id bigint NOT NULL,
 effective_from date NOT NULL,
 effective_until date,
 rules jsonb NOT NULL CHECK(jsonb_typeof(rules)='object'),
 reason text NOT NULL CHECK(length(btrim(reason))>=5),
 created_by_user_id bigint REFERENCES users(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id),UNIQUE(organization_id,id,shift_id),
 FOREIGN KEY(organization_id,shift_id) REFERENCES work_shifts(organization_id,id),
 CHECK(effective_until IS NULL OR effective_until>=effective_from),
 EXCLUDE USING gist(organization_id WITH =,shift_id WITH =,daterange(effective_from,effective_until,'[]') WITH &&)
);
INSERT INTO work_shift_revisions(organization_id,shift_id,effective_from,rules,reason)
 SELECT organization_id,id,'-infinity',jsonb_build_object(
 'type',shift_type,'startTime',to_char(start_time,'HH24:MI'),'endTime',to_char(end_time,'HH24:MI'),
 'windowStart',to_char(check_in_window_start,'HH24:MI'),'windowEnd',to_char(check_in_window_end,'HH24:MI'),
 'requiredMinutes',required_work_minutes,'breakMinutes',break_minutes,'deductBreak',true,
 'nextDay',crosses_midnight,'lateTolerance',late_tolerance_minutes,'earlyTolerance',early_leave_tolerance_minutes,
 'latestFinish',to_char(end_time,'HH24:MI')), 'Data sebelum fondasi jadwal' FROM work_shifts;
CREATE FUNCTION protect_shift_revision_rules() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
 IF TG_OP='DELETE' OR NEW.rules IS DISTINCT FROM OLD.rules OR NEW.effective_from IS DISTINCT FROM OLD.effective_from
 OR NEW.organization_id<>OLD.organization_id OR NEW.shift_id<>OLD.shift_id THEN
 RAISE EXCEPTION 'Revisi shift tidak boleh ditimpa atau dihapus'; END IF; RETURN NEW; END $$;
CREATE TRIGGER protect_shift_revision BEFORE UPDATE OR DELETE ON work_shift_revisions FOR EACH ROW EXECUTE FUNCTION protect_shift_revision_rules();

CREATE TABLE work_calendars (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 organization_id bigint NOT NULL REFERENCES organizations(id), name varchar(100) NOT NULL CHECK(length(btrim(name))>0),
 is_active boolean NOT NULL DEFAULT true, version integer NOT NULL DEFAULT 1 CHECK(version>0),
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE(organization_id,id)
);
CREATE UNIQUE INDEX uq_work_calendars_name ON work_calendars(organization_id,lower(btrim(name)));
CREATE TABLE work_calendar_days (
 organization_id bigint NOT NULL REFERENCES organizations(id),calendar_id bigint NOT NULL,
 holiday_date date NOT NULL,name varchar(100) NOT NULL CHECK(length(btrim(name))>0),
 PRIMARY KEY(calendar_id,holiday_date),
 FOREIGN KEY(organization_id,calendar_id) REFERENCES work_calendars(organization_id,id)
);
ALTER TABLE shift_patterns ADD COLUMN pattern_type varchar(10) NOT NULL DEFAULT 'weekly' CHECK(pattern_type IN ('weekly','rotation')),
 ADD COLUMN calendar_id bigint, ADD COLUMN holiday_policy varchar(10) NOT NULL DEFAULT 'roster' CHECK(holiday_policy IN ('calendar','roster')),
 ADD COLUMN version integer NOT NULL DEFAULT 1 CHECK(version>0), ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),
 ADD CONSTRAINT fk_pattern_calendar FOREIGN KEY(organization_id,calendar_id) REFERENCES work_calendars(organization_id,id),
 ADD CONSTRAINT ck_pattern_calendar CHECK(holiday_policy<>'calendar' OR calendar_id IS NOT NULL);
UPDATE shift_patterns SET pattern_type='rotation' WHERE cycle_days<>7;
ALTER TABLE shift_patterns ADD CONSTRAINT ck_weekly_cycle CHECK(pattern_type<>'weekly' OR cycle_days=7);
ALTER TABLE shift_pattern_days DROP CONSTRAINT shift_pattern_days_pkey, ALTER COLUMN shift_id DROP NOT NULL,
 ADD COLUMN session_no smallint NOT NULL DEFAULT 1 CHECK(session_no BETWEEN 1 AND 16),
 ADD PRIMARY KEY(shift_pattern_id,day_no,session_no);
-- NULL shift_id satu baris hari tersebut berarti hari libur, bukan hari tak terisi.
ALTER TABLE shift_assignments ADD COLUMN anchor_date date, ADD COLUMN version integer NOT NULL DEFAULT 1 CHECK(version>0),
 ADD COLUMN cancelled_at timestamptz, ADD COLUMN change_reason text, ADD COLUMN cancellation_reason text,
 ADD COLUMN cancelled_by_user_id bigint REFERENCES users(id);
UPDATE shift_assignments SET anchor_date=effective_from;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM shift_assignments a JOIN shift_assignments b ON a.organization_id=b.organization_id
 AND a.employee_id=b.employee_id AND a.id<b.id AND daterange(a.effective_from,a.effective_until,'[]') && daterange(b.effective_from,b.effective_until,'[]'))
 THEN RAISE EXCEPTION 'Periode jadwal Pegawai tumpang tindih; periksa sebelum migration 066'; END IF;
END $$;
ALTER TABLE shift_assignments ADD CONSTRAINT ex_employee_shift_period EXCLUDE USING gist(
 organization_id WITH =, employee_id WITH =, daterange(effective_from,effective_until,'[]') WITH &&)
 WHERE(employee_id IS NOT NULL AND cancelled_at IS NULL);

CREATE TABLE work_schedule_exceptions (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, organization_id bigint NOT NULL REFERENCES organizations(id),
 employee_id bigint NOT NULL,work_date date NOT NULL,
 shift_ids bigint[] NOT NULL DEFAULT '{}',reason text NOT NULL CHECK(length(btrim(reason))>=5),
 version integer NOT NULL DEFAULT 1 CHECK(version>0),created_by_user_id bigint NOT NULL REFERENCES users(id),
 updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE(organization_id,employee_id,work_date),UNIQUE(organization_id,id),
 FOREIGN KEY(organization_id,employee_id) REFERENCES employees(organization_id,id),CHECK(cardinality(shift_ids)<=16)
);
CREATE TABLE work_schedule_exception_sessions (
 organization_id bigint NOT NULL REFERENCES organizations(id),exception_id bigint NOT NULL,session_no smallint NOT NULL CHECK(session_no BETWEEN 1 AND 16),shift_id bigint NOT NULL,
 PRIMARY KEY(exception_id,session_no),
 FOREIGN KEY(organization_id,exception_id) REFERENCES work_schedule_exceptions(organization_id,id),
 FOREIGN KEY(organization_id,shift_id) REFERENCES work_shifts(organization_id,id)
);
ALTER TABLE employee_daily_schedules ALTER COLUMN shift_id DROP NOT NULL,
 ADD COLUMN is_holiday boolean NOT NULL DEFAULT false, ADD COLUMN holiday_name varchar(100),
 ADD COLUMN version integer NOT NULL DEFAULT 1 CHECK(version>0), ADD COLUMN rule_hash varchar(64),
 ADD COLUMN source_exception_id bigint,
 ADD CONSTRAINT fk_daily_exception FOREIGN KEY(organization_id,source_exception_id) REFERENCES work_schedule_exceptions(organization_id,id),
 ADD CONSTRAINT uq_daily_schedule_actor UNIQUE(organization_id,id,employee_id);
ALTER TABLE employee_daily_schedules DROP CONSTRAINT employee_daily_schedules_status_check;
ALTER TABLE employee_daily_schedules ADD CHECK(status IN ('scheduled','off','holiday','cancelled','needs_review'));
CREATE TABLE work_schedule_sessions (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,organization_id bigint NOT NULL REFERENCES organizations(id),
 daily_schedule_id bigint NOT NULL, employee_id bigint NOT NULL,session_no smallint NOT NULL CHECK(session_no BETWEEN 1 AND 16),
 shift_id bigint NOT NULL,shift_revision_id bigint NOT NULL,starts_at timestamptz NOT NULL,ends_at timestamptz NOT NULL,
 rules jsonb NOT NULL CHECK(jsonb_typeof(rules)='object'), UNIQUE(organization_id,id),UNIQUE(daily_schedule_id,session_no),
 FOREIGN KEY(organization_id,daily_schedule_id,employee_id) REFERENCES employee_daily_schedules(organization_id,id,employee_id),
 FOREIGN KEY(organization_id,shift_id) REFERENCES work_shifts(organization_id,id),
 FOREIGN KEY(organization_id,shift_revision_id,shift_id) REFERENCES work_shift_revisions(organization_id,id,shift_id),
 CHECK(ends_at>starts_at),
 EXCLUDE USING gist(organization_id WITH =,employee_id WITH =,tstzrange(starts_at,ends_at,'[)') WITH &&)
);
CREATE INDEX ix_schedule_exception_date ON work_schedule_exceptions(organization_id,employee_id,work_date);
CREATE INDEX ix_schedule_sessions_actor ON work_schedule_sessions(organization_id,employee_id,starts_at);
INSERT INTO work_schedule_sessions(organization_id,daily_schedule_id,employee_id,session_no,shift_id,shift_revision_id,starts_at,ends_at,rules)
 SELECT d.organization_id,d.id,d.employee_id,1,d.shift_id,r.id,d.scheduled_start_at,d.scheduled_end_at,r.rules
 FROM employee_daily_schedules d JOIN work_shift_revisions r ON r.organization_id=d.organization_id AND r.shift_id=d.shift_id
 WHERE d.status='scheduled' AND d.scheduled_start_at IS NOT NULL AND d.scheduled_end_at>d.scheduled_start_at;
CREATE TABLE work_schedule_requests (
 organization_id bigint NOT NULL REFERENCES organizations(id),actor_user_id bigint NOT NULL REFERENCES users(id),
 operation varchar(40) NOT NULL,request_key uuid NOT NULL,payload_hash varchar(64) NOT NULL,
 result jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(organization_id,actor_user_id,operation,request_key)
);

INSERT INTO hris_menu_definitions(code,label,group_label,route_path,can_manage) VALUES
 ('work-shifts','Shift & Pola Kerja','Data Master','/master-data/work-shifts',true),
 ('work-calendars','Kalender Libur','Pengaturan Organisasi','/organization-settings/work-calendars',true),
 ('work-schedules','Jadwal Kerja','Kepegawaian','/work-schedules',true);
COMMENT ON TABLE work_schedule_sessions IS 'Sesi jadwal; range fleksibel adalah reservasi jendela, bukan jam aktual kehadiran.';
COMMENT ON COLUMN work_shifts.start_time IS 'Kolom legacy; sumber aturan efektif baru adalah work_shift_revisions.rules.';
COMMENT ON TABLE work_schedule_exceptions IS 'Jadwal khusus oleh HRD; bukan persetujuan lembur atau penggantian waktu.';


-- Kelompok pilihan shift. Tidak mengubah penetapan atau histori yang sudah ada.
CREATE TABLE work_schedule_groups (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 organization_id bigint NOT NULL REFERENCES organizations(id),
 name varchar(100) NOT NULL CHECK(length(btrim(name))>0),
 working_days smallint[] NOT NULL CHECK(cardinality(working_days) BETWEEN 1 AND 7 AND working_days <@ ARRAY[1,2,3,4,5,6,7]::smallint[]),
 calendar_id bigint,
 holiday_policy varchar(10) NOT NULL CHECK(holiday_policy IN ('calendar','roster')),
 is_active boolean NOT NULL DEFAULT true,
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id),
 FOREIGN KEY(organization_id,calendar_id) REFERENCES work_calendars(organization_id,id),
 CHECK(holiday_policy<>'calendar' OR calendar_id IS NOT NULL)
);
CREATE UNIQUE INDEX uq_work_schedule_groups_name ON work_schedule_groups(organization_id,lower(btrim(name)));
CREATE TABLE work_schedule_group_items (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 organization_id bigint NOT NULL REFERENCES organizations(id),
 group_id bigint NOT NULL,
 pattern_id bigint NOT NULL,
 shift_id bigint NOT NULL,
 name varchar(100) NOT NULL CHECK(length(btrim(name))>0),
 position smallint NOT NULL CHECK(position BETWEEN 1 AND 16),
 is_current boolean NOT NULL DEFAULT true,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id),
 UNIQUE(organization_id,pattern_id),
 UNIQUE(organization_id,shift_id),
 FOREIGN KEY(organization_id,group_id) REFERENCES work_schedule_groups(organization_id,id),
 FOREIGN KEY(organization_id,pattern_id) REFERENCES shift_patterns(organization_id,id),
 FOREIGN KEY(organization_id,shift_id) REFERENCES work_shifts(organization_id,id)
);
CREATE UNIQUE INDEX uq_work_schedule_group_item_name ON work_schedule_group_items(organization_id,group_id,lower(btrim(name))) WHERE is_current;
CREATE UNIQUE INDEX uq_work_schedule_group_item_position ON work_schedule_group_items(organization_id,group_id,position) WHERE is_current;
CREATE INDEX ix_work_schedule_group_items_group ON work_schedule_group_items(organization_id,group_id);

-- Migration 069: platform holiday reference and explicit organization copies
-- Platform reference only. No organization calendar or schedule is changed by this migration.
CREATE TABLE holiday_catalogs (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 year integer NOT NULL CHECK(year BETWEEN 2000 AND 2200),
 revision integer NOT NULL CHECK(revision>0),
 status varchar(12) NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','published')),
 decision_number varchar(200) NOT NULL,
 source_url varchar(1000) NOT NULL,
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 system_seed boolean NOT NULL DEFAULT false,
 created_by_user_id bigint REFERENCES users(id),
 published_by_user_id bigint REFERENCES users(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 published_at timestamptz,
 UNIQUE(year,revision),
 CHECK((status='draft' AND published_at IS NULL) OR
       (status='published' AND published_at IS NOT NULL AND (system_seed OR published_by_user_id IS NOT NULL)))
);
CREATE UNIQUE INDEX uq_holiday_catalog_draft ON holiday_catalogs(year) WHERE status='draft';
ALTER TABLE holiday_catalogs
  ADD COLUMN revision_of_id bigint CHECK (revision_of_id > 0 AND revision_of_id <> id);
COMMENT ON COLUMN holiday_catalogs.revision_of_id IS
  'Identitas katalog terbit yang dipilih saat membuat revisi. Snapshot tetap tersimpan jika acuan dihapus melalui alur resmi.';
CREATE TABLE holiday_catalog_days (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 catalog_id bigint NOT NULL REFERENCES holiday_catalogs(id),
 holiday_date date NOT NULL,
 name varchar(100) NOT NULL CHECK(length(btrim(name))>0),
 category varchar(16) NOT NULL CHECK(category IN ('national','joint_leave')),
 UNIQUE(catalog_id,holiday_date)
);
CREATE TABLE holiday_catalog_requests (
 actor_user_id bigint NOT NULL REFERENCES users(id),
 request_key uuid NOT NULL,
 payload_hash char(64) NOT NULL,
 result jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(actor_user_id,request_key)
);
ALTER TABLE work_calendar_days ADD COLUMN catalog_day_id bigint REFERENCES holiday_catalog_days(id);
CREATE INDEX idx_calendar_catalog_day ON work_calendar_days(catalog_day_id) WHERE catalog_day_id IS NOT NULL;

CREATE FUNCTION guard_holiday_catalog() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF OLD.status='published' THEN RAISE EXCEPTION 'Published holiday catalog is immutable' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF NEW.year<>OLD.year OR NEW.revision<>OLD.revision THEN
  RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514';
 END IF;
 IF NEW.status='published' AND NOT EXISTS(SELECT 1 FROM holiday_catalog_days WHERE catalog_id=NEW.id) THEN
  RAISE EXCEPTION 'Catalog must contain dates' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER guard_holiday_catalog BEFORE UPDATE OR DELETE ON holiday_catalogs FOR EACH ROW EXECUTE FUNCTION guard_holiday_catalog();
CREATE FUNCTION guard_holiday_catalog_day() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE c holiday_catalogs;
BEGIN
 SELECT * INTO c FROM holiday_catalogs WHERE id=CASE WHEN TG_OP='DELETE' THEN OLD.catalog_id ELSE NEW.catalog_id END FOR UPDATE;
 IF c.status='published' THEN RAISE EXCEPTION 'Published holiday dates are immutable' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_OP='UPDATE' AND NEW.catalog_id<>OLD.catalog_id THEN RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514'; END IF;
 IF extract(year FROM NEW.holiday_date)<>c.year THEN RAISE EXCEPTION 'Date outside catalog year' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER guard_holiday_catalog_day BEFORE INSERT OR UPDATE OR DELETE ON holiday_catalog_days FOR EACH ROW EXECUTE FUNCTION guard_holiday_catalog_day();

-- Verified against the attached SKB, not an external API. Initial publisher is the system.
INSERT INTO holiday_catalogs(year,revision,decision_number,source_url,system_seed) VALUES
(2026,1,'1497 Tahun 2025 / 2 Tahun 2025 / 5 Tahun 2025','https://www.kemenkopmk.go.id/sites/default/files/pengumuman/2025-09/SKB%20Libur%20Nasional%20dan%20Cuti%20Bersama%20Tahun%202026.pdf',true),
(2027,1,'1205 Tahun 2026 / 3 Tahun 2026 / 2 Tahun 2026','https://kemenkopmk.go.id/sites/default/files/pengumuman/2026-09/SKB%20Libur%20Nasional%20dan%20Cuti%20Bersama%20Tahun%202027.pdf',true);
INSERT INTO holiday_catalog_days(catalog_id,holiday_date,name,category)
SELECT c.id,v.d::date,v.n,v.k FROM (VALUES
('2026-01-01','Tahun Baru 2026 Masehi','national'),
('2026-01-16','Isra Mikraj Nabi Muhammad saw.','national'),
('2026-02-17','Tahun Baru Imlek 2577 Kongzili','national'),
('2026-03-19','Hari Suci Nyepi (Tahun Baru Saka 1948)','national'),
('2026-03-21','Idulfitri 1447 Hijriah','national'),
('2026-03-22','Idulfitri 1447 Hijriah','national'),
('2026-04-03','Wafat Yesus Kristus','national'),
('2026-04-05','Hari Kebangkitan Yesus Kristus (Paskah)','national'),
('2026-05-01','Hari Buruh Internasional','national'),
('2026-05-14','Kenaikan Yesus Kristus','national'),
('2026-05-27','Iduladha 1447 Hijriah','national'),
('2026-05-31','Hari Raya Waisak 2570 BE','national'),
('2026-06-01','Hari Lahir Pancasila','national'),
('2026-06-16','1 Muharam Tahun Baru Islam 1448 Hijriah','national'),
('2026-08-17','Proklamasi Kemerdekaan','national'),
('2026-08-25','Maulid Nabi Muhammad saw.','national'),
('2026-12-25','Kelahiran Yesus Kristus (Natal)','national'),
('2026-02-16','Tahun Baru Imlek 2577 Kongzili','joint_leave'),
('2026-03-18','Hari Suci Nyepi (Tahun Baru Saka 1948)','joint_leave'),
('2026-03-20','Idulfitri 1447 Hijriah','joint_leave'),
('2026-03-23','Idulfitri 1447 Hijriah','joint_leave'),
('2026-03-24','Idulfitri 1447 Hijriah','joint_leave'),
('2026-05-15','Kenaikan Yesus Kristus','joint_leave'),
('2026-05-28','Iduladha 1447 Hijriah','joint_leave'),
('2026-12-24','Kelahiran Yesus Kristus (Natal)','joint_leave'),
('2027-01-01','Tahun Baru 2027 Masehi','national'),
('2027-01-05','Isra Mikraj Nabi Muhammad saw.','national'),
('2027-02-06','Tahun Baru Imlek 2578 Kongzili','national'),
('2027-03-08','Hari Suci Nyepi (Tahun Baru Saka 1949)','national'),
('2027-03-10','Idulfitri 1448 Hijriah','national'),
('2027-03-11','Idulfitri 1448 Hijriah','national'),
('2027-03-26','Wafat Yesus Kristus','national'),
('2027-03-28','Hari Kebangkitan Yesus Kristus (Paskah)','national'),
('2027-05-01','Hari Buruh Internasional','national'),
('2027-05-06','Kenaikan Yesus Kristus','national'),
('2027-05-17','Iduladha 1448 Hijriah','national'),
('2027-05-20','Hari Raya Waisak 2571 BE','national'),
('2027-06-01','Hari Lahir Pancasila','national'),
('2027-06-06','1 Muharam Tahun Baru Islam 1449 Hijriah','national'),
('2027-08-15','Maulid Nabi Muhammad saw.','national'),
('2027-08-17','Proklamasi Kemerdekaan','national'),
('2027-12-25','Kelahiran Yesus Kristus (Natal)','national'),
('2027-12-26','Isra Mikraj Nabi Muhammad saw.','national'),
('2027-02-05','Tahun Baru Imlek 2578 Kongzili','joint_leave'),
('2027-03-09','Idulfitri 1448 Hijriah','joint_leave'),
('2027-03-12','Idulfitri 1448 Hijriah','joint_leave'),
('2027-03-15','Idulfitri 1448 Hijriah','joint_leave'),
('2027-03-25','Wafat Yesus Kristus','joint_leave'),
('2027-05-18','Iduladha 1448 Hijriah','joint_leave'),
('2027-05-19','Hari Raya Waisak 2571 BE','joint_leave'),
('2027-12-24','Kelahiran Yesus Kristus (Natal)','joint_leave')
) AS v(d,n,k) JOIN holiday_catalogs c ON c.year=extract(year FROM v.d::date) AND c.revision=1;
UPDATE holiday_catalogs SET status='published',published_at=now() WHERE system_seed;
INSERT INTO audit_logs(organization_id,actor_user_id,action,entity_type,entity_id,after_data)
SELECT NULL,NULL,'holiday_catalog.system_seed','holiday_catalog',id::text,
 jsonb_build_object('year',year,'revision',revision,'source','migration_069','publisher','system')
FROM holiday_catalogs WHERE system_seed;

-- Migration 070: private platform SKB documents and extraction queue.
-- Platform documents are an explicit, narrow exception to organization-owned files.
ALTER TABLE stored_files ADD COLUMN ownership_scope varchar(20) NOT NULL DEFAULT 'organization';
ALTER TABLE stored_files ALTER COLUMN organization_id DROP NOT NULL;
ALTER TABLE stored_files DROP CONSTRAINT ck_stored_files_category;
ALTER TABLE stored_files ADD CONSTRAINT ck_stored_files_category CHECK (category IN ('logo','employee_photo','attendance_photo','medical_letter','leave_attachment','contract','assignment_decree','discipline_letter','identity','education','employee_import_source','other','inventory_item_photo','inventory_transaction_attachment','holiday_catalog_source'));
ALTER TABLE stored_files ADD CONSTRAINT ck_stored_files_ownership CHECK (
 (ownership_scope='organization' AND organization_id IS NOT NULL AND category<>'holiday_catalog_source') OR
 (ownership_scope='platform' AND organization_id IS NULL AND employee_id IS NULL AND onboarding_draft_id IS NULL AND category='holiday_catalog_source')
);
CREATE TABLE holiday_pdf_imports (
 id uuid PRIMARY KEY,
 actor_user_id bigint NOT NULL REFERENCES users(id),
 request_key uuid NOT NULL,
 year integer NOT NULL CHECK(year BETWEEN 2000 AND 2200),
 file_id bigint NOT NULL REFERENCES stored_files(id),
 status varchar(20) NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','running','ready','incomplete','failed','expired')),
 stage varchar(40) NOT NULL DEFAULT 'checking',
 progress integer NOT NULL DEFAULT 0 CHECK(progress BETWEEN 0 AND 100),
 attempts integer NOT NULL DEFAULT 0,
 worker_token uuid,
 heartbeat_at timestamptz,
 next_attempt_at timestamptz NOT NULL DEFAULT now(),
 parser_version varchar(40),
 result jsonb,
 error_code varchar(80),
 created_at timestamptz NOT NULL DEFAULT now(),
 completed_at timestamptz,
 UNIQUE(actor_user_id,request_key)
);
CREATE INDEX ix_holiday_pdf_queue ON holiday_pdf_imports(next_attempt_at,created_at) WHERE status='queued';
ALTER TABLE holiday_catalogs ADD COLUMN source_file_id bigint REFERENCES stored_files(id);
ALTER TABLE holiday_catalogs ADD COLUMN pdf_import_id uuid REFERENCES holiday_pdf_imports(id);
ALTER TABLE holiday_catalogs ADD COLUMN pdf_review jsonb;
ALTER TABLE holiday_catalogs ADD CONSTRAINT ck_holiday_pdf_reference CHECK ((pdf_import_id IS NULL AND source_file_id IS NULL AND pdf_review IS NULL) OR (pdf_import_id IS NOT NULL AND source_file_id IS NOT NULL AND pdf_review IS NOT NULL));
COMMENT ON TABLE holiday_pdf_imports IS 'Global Admin SITOU PDF extraction queue; uploaded content is untrusted and never publishes a catalog automatically.';

ALTER TABLE system_backup_file_issues ALTER COLUMN organization_id DROP NOT NULL;
ALTER TABLE system_backup_file_issues ADD CONSTRAINT ck_backup_issue_platform CHECK(organization_id IS NOT NULL OR (organization_name='Platform SITOU' AND employee_id IS NULL));

DROP INDEX ix_stored_files_cleanup_candidates;
CREATE INDEX ix_stored_files_cleanup_candidates ON stored_files(organization_id,deleted_at,id) WHERE lifecycle_status='deleted' AND content_purged_at IS NULL;

-- Migration 071: safe permanent holiday deletion
-- Permanent usage evidence survives removal of operational references.
ALTER TABLE work_calendars ADD COLUMN deletion_history_verified boolean NOT NULL DEFAULT true;
ALTER TABLE holiday_catalogs ADD COLUMN deletion_history_verified boolean NOT NULL DEFAULT true;
CREATE TABLE holiday_catalog_usage (
 catalog_id bigint NOT NULL REFERENCES holiday_catalogs(id),
 organization_id bigint NOT NULL REFERENCES organizations(id),
 calendar_id bigint NOT NULL, calendar_name varchar(100) NOT NULL,
 first_used_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(catalog_id,organization_id,calendar_id)
);
CREATE TABLE work_calendar_usage (
 organization_id bigint NOT NULL REFERENCES organizations(id), calendar_id bigint NOT NULL,
 source_type varchar(40) NOT NULL, source_id varchar(100) NOT NULL, source_name varchar(200) NOT NULL,
 first_used_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(organization_id,calendar_id,source_type,source_id),
 FOREIGN KEY(organization_id,calendar_id) REFERENCES work_calendars(organization_id,id)
);
CREATE TABLE holiday_deletions (
 actor_user_id bigint NOT NULL REFERENCES users(id), request_key uuid NOT NULL,
 kind varchar(10) NOT NULL CHECK(kind IN ('catalog','calendar')), target_id bigint NOT NULL,
 organization_id bigint REFERENCES organizations(id), version integer NOT NULL,
 payload_hash char(64) NOT NULL, result jsonb, cleanup_file_id bigint,
 transaction_id bigint NOT NULL DEFAULT txid_current(), created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(actor_user_id,request_key), UNIQUE(kind,target_id),
 CHECK((kind='catalog' AND organization_id IS NULL) OR (kind='calendar' AND organization_id IS NOT NULL))
);
CREATE TABLE holiday_pdf_purge_jobs (
 file_id bigint PRIMARY KEY REFERENCES stored_files(id), attempts integer NOT NULL DEFAULT 0,
 next_attempt_at timestamptz NOT NULL DEFAULT now(), last_error varchar(80),
 created_at timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION holiday_json_refs(value jsonb, names text[]) RETURNS SETOF text
LANGUAGE sql IMMUTABLE AS $$
 WITH RECURSIVE nodes(v) AS (
 SELECT value UNION ALL
 SELECT child.v FROM nodes n CROSS JOIN LATERAL (
 SELECT e.value v FROM jsonb_each(CASE WHEN jsonb_typeof(n.v)='object' THEN n.v ELSE '{}'::jsonb END) e
 UNION ALL SELECT a.value FROM jsonb_array_elements(CASE WHEN jsonb_typeof(n.v)='array' THEN n.v ELSE '[]'::jsonb END) a
 ) child
 ) SELECT DISTINCT e.value #>> '{}' FROM nodes n CROSS JOIN LATERAL
 jsonb_each(CASE WHEN jsonb_typeof(n.v)='object' THEN n.v ELSE '{}'::jsonb END) e
 WHERE e.key=ANY(names) AND jsonb_typeof(e.value) IN ('number','string')
$$;

CREATE FUNCTION remember_holiday_catalog_use() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE source_id bigint; calendar_label text;
BEGIN
 IF NEW.catalog_day_id IS NULL THEN RETURN NEW; END IF;
 SELECT c.id INTO source_id FROM holiday_catalogs c JOIN holiday_catalog_days d ON d.catalog_id=c.id
 WHERE d.id=NEW.catalog_day_id FOR UPDATE OF c;
 IF source_id IS NULL THEN RAISE EXCEPTION 'Catalog no longer available' USING ERRCODE='23503'; END IF;
 SELECT name INTO calendar_label FROM work_calendars WHERE organization_id=NEW.organization_id AND id=NEW.calendar_id;
 INSERT INTO holiday_catalog_usage(catalog_id,organization_id,calendar_id,calendar_name)
 VALUES(source_id,NEW.organization_id,NEW.calendar_id,calendar_label) ON CONFLICT DO NOTHING;
 RETURN NEW;
END $$;
CREATE TRIGGER remember_holiday_catalog_use BEFORE INSERT OR UPDATE OF catalog_day_id ON work_calendar_days
 FOR EACH ROW EXECUTE FUNCTION remember_holiday_catalog_use();

CREATE FUNCTION remember_work_calendar_use() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.calendar_id IS NULL THEN RETURN NEW; END IF;
 PERFORM 1 FROM work_calendars WHERE organization_id=NEW.organization_id AND id=NEW.calendar_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Calendar no longer available' USING ERRCODE='23503'; END IF;
 INSERT INTO work_calendar_usage(organization_id,calendar_id,source_type,source_id,source_name)
 VALUES(NEW.organization_id,NEW.calendar_id,TG_TABLE_NAME,NEW.id::text,NEW.name) ON CONFLICT DO NOTHING;
 RETURN NEW;
END $$;
CREATE TRIGGER remember_work_calendar_use BEFORE INSERT OR UPDATE OF calendar_id ON shift_patterns
 FOR EACH ROW EXECUTE FUNCTION remember_work_calendar_use();
CREATE TRIGGER remember_work_calendar_use BEFORE INSERT OR UPDATE OF calendar_id ON work_schedule_groups
 FOR EACH ROW EXECUTE FUNCTION remember_work_calendar_use();

INSERT INTO holiday_catalog_usage(catalog_id,organization_id,calendar_id,calendar_name)
 SELECT DISTINCT d.catalog_id,w.organization_id,w.calendar_id,c.name FROM work_calendar_days w
 JOIN holiday_catalog_days d ON d.id=w.catalog_day_id JOIN work_calendars c ON c.organization_id=w.organization_id AND c.id=w.calendar_id;
INSERT INTO work_calendar_usage(organization_id,calendar_id,source_type,source_id,source_name)
 SELECT organization_id,calendar_id,'shift_patterns',id::text,name FROM shift_patterns WHERE calendar_id IS NOT NULL
 UNION ALL SELECT organization_id,calendar_id,'work_schedule_groups',id::text,name FROM work_schedule_groups WHERE calendar_id IS NOT NULL;
-- Audited requests/results include previous calendar IDs and immutable definition snapshots.
INSERT INTO work_calendar_usage(organization_id,calendar_id,source_type,source_id,source_name,first_used_at)
 SELECT DISTINCT c.organization_id,c.id,'audit',a.id::text,'Riwayat jadwal kerja',a.occurred_at
 FROM audit_logs a JOIN work_calendars c ON c.organization_id=a.organization_id
 WHERE a.action LIKE 'work_schedule.%' AND EXISTS(
 SELECT 1 FROM holiday_json_refs(jsonb_build_array(a.before_data,a.after_data),ARRAY['calendarId','calendar_id']) r WHERE r=c.id::text)
 ON CONFLICT DO NOTHING;
INSERT INTO holiday_catalog_usage(catalog_id,organization_id,calendar_id,calendar_name,first_used_at)
 SELECT DISTINCT d.catalog_id,c.organization_id,c.id,c.name,min(a.occurred_at)
 FROM audit_logs a JOIN work_calendars c ON c.organization_id=a.organization_id
 AND (a.after_data->'result'->>'id')=c.id::text
 JOIN holiday_catalog_days d ON EXISTS(SELECT 1 FROM holiday_json_refs(a.after_data,ARRAY['catalogDayId','catalog_day_id']) r WHERE r=d.id::text)
 WHERE a.action='work_schedule.calendars.save' GROUP BY d.catalog_id,c.organization_id,c.id,c.name
 ON CONFLICT DO NOTHING;
-- Older records without a complete audited version sequence fail closed.
UPDATE work_calendars c SET deletion_history_verified=(
 SELECT count(DISTINCT (a.after_data->'result'->>'version'))>=c.version
 FROM audit_logs a WHERE a.organization_id=c.organization_id AND a.action='work_schedule.calendars.save'
 AND a.after_data->'result'->>'id'=c.id::text);
-- Existing published trigger allows no ordinary updates, including migration metadata.
CREATE OR REPLACE FUNCTION guard_holiday_catalog() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  IF NOT OLD.deletion_history_verified OR EXISTS(SELECT 1 FROM holiday_catalog_usage WHERE catalog_id=OLD.id)
   OR NOT EXISTS(SELECT 1 FROM holiday_deletions WHERE kind='catalog' AND target_id=OLD.id AND transaction_id=txid_current() AND result IS NULL)
  THEN RAISE EXCEPTION 'Catalog deletion blocked' USING ERRCODE='23514'; END IF;
  RETURN OLD;
 END IF;
 IF OLD.status='published' AND (to_jsonb(NEW)-'deletion_history_verified')<>(to_jsonb(OLD)-'deletion_history_verified')
 THEN RAISE EXCEPTION 'Published holiday catalog is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.year<>OLD.year OR NEW.revision<>OLD.revision THEN RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.status='published' AND NOT EXISTS(SELECT 1 FROM holiday_catalog_days WHERE catalog_id=NEW.id)
 THEN RAISE EXCEPTION 'Catalog must contain dates' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
UPDATE holiday_catalogs c SET deletion_history_verified=(
 NOT EXISTS(SELECT 1 FROM work_calendars WHERE NOT deletion_history_verified)
 AND EXISTS(SELECT 1 FROM audit_logs a WHERE a.entity_type='holiday_catalog' AND a.entity_id=c.id::text
 AND a.action IN ('holiday_catalog.system_seed','holiday_catalog.save')));
-- Restore strict update immutability after the one-time backfill.
CREATE OR REPLACE FUNCTION guard_holiday_catalog() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  IF NOT OLD.deletion_history_verified OR EXISTS(SELECT 1 FROM holiday_catalog_usage WHERE catalog_id=OLD.id)
   OR NOT EXISTS(SELECT 1 FROM holiday_deletions WHERE kind='catalog' AND target_id=OLD.id AND transaction_id=txid_current() AND result IS NULL)
  THEN RAISE EXCEPTION 'Catalog deletion blocked' USING ERRCODE='23514'; END IF;
  RETURN OLD;
 END IF;
 IF OLD.status='published' THEN RAISE EXCEPTION 'Published holiday catalog is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.year<>OLD.year OR NEW.revision<>OLD.revision THEN RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.status='published' AND NOT EXISTS(SELECT 1 FROM holiday_catalog_days WHERE catalog_id=NEW.id)
 THEN RAISE EXCEPTION 'Catalog must contain dates' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION guard_holiday_catalog_day() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE c holiday_catalogs;
BEGIN
 SELECT * INTO c FROM holiday_catalogs WHERE id=CASE WHEN TG_OP='DELETE' THEN OLD.catalog_id ELSE NEW.catalog_id END FOR UPDATE;
 IF c.status='published' THEN
  IF TG_OP<>'DELETE' OR NOT c.deletion_history_verified OR EXISTS(SELECT 1 FROM holiday_catalog_usage WHERE catalog_id=c.id)
   OR NOT EXISTS(SELECT 1 FROM holiday_deletions WHERE kind='catalog' AND target_id=c.id AND transaction_id=txid_current() AND result IS NULL)
  THEN RAISE EXCEPTION 'Published holiday dates are immutable' USING ERRCODE='23514'; END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_OP='UPDATE' AND NEW.catalog_id<>OLD.catalog_id THEN RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514'; END IF;
 IF extract(year FROM NEW.holiday_date)<>c.year THEN RAISE EXCEPTION 'Date outside catalog year' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION protect_holiday_usage() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Holiday usage evidence is immutable' USING ERRCODE='23514'; END $$;
CREATE TRIGGER protect_holiday_usage BEFORE UPDATE OR DELETE ON holiday_catalog_usage FOR EACH ROW EXECUTE FUNCTION protect_holiday_usage();
CREATE TRIGGER protect_holiday_usage BEFORE UPDATE OR DELETE ON work_calendar_usage FOR EACH ROW EXECUTE FUNCTION protect_holiday_usage();
CREATE FUNCTION guard_work_calendar_deletion() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NOT OLD.deletion_history_verified OR EXISTS(SELECT 1 FROM work_calendar_usage WHERE organization_id=OLD.organization_id AND calendar_id=OLD.id)
 OR NOT EXISTS(SELECT 1 FROM holiday_deletions WHERE kind='calendar' AND target_id=OLD.id AND organization_id=OLD.organization_id AND transaction_id=txid_current() AND result IS NULL)
 THEN RAISE EXCEPTION 'Calendar deletion blocked' USING ERRCODE='23514'; END IF;
 RETURN OLD;
END $$;
CREATE TRIGGER guard_work_calendar_deletion BEFORE DELETE ON work_calendars FOR EACH ROW EXECUTE FUNCTION guard_work_calendar_deletion();

-- Migration 072: legacy audited version sequence
-- Legacy save receipts returned only id; input.version is the audited prior version.
CREATE OR REPLACE FUNCTION guard_holiday_catalog() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  IF NOT OLD.deletion_history_verified OR EXISTS(SELECT 1 FROM holiday_catalog_usage WHERE catalog_id=OLD.id)
   OR NOT EXISTS(SELECT 1 FROM holiday_deletions WHERE kind='catalog' AND target_id=OLD.id AND transaction_id=txid_current() AND result IS NULL)
  THEN RAISE EXCEPTION 'Catalog deletion blocked' USING ERRCODE='23514'; END IF;
  RETURN OLD;
 END IF;
 IF OLD.status='published' AND (to_jsonb(NEW)-'deletion_history_verified')<>(to_jsonb(OLD)-'deletion_history_verified')
 THEN RAISE EXCEPTION 'Published holiday catalog is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.year<>OLD.year OR NEW.revision<>OLD.revision THEN RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.status='published' AND NOT EXISTS(SELECT 1 FROM holiday_catalog_days WHERE catalog_id=NEW.id)
 THEN RAISE EXCEPTION 'Catalog must contain dates' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;

UPDATE work_calendars c SET deletion_history_verified=(
 SELECT count(DISTINCT coalesce((a.after_data->>'version')::integer+1,1))>=c.version
 FROM audit_logs a WHERE a.organization_id=c.organization_id AND a.action='work_schedule.calendars.save'
 AND a.after_data->'result'->>'id'=c.id::text);
UPDATE holiday_catalogs c SET deletion_history_verified=(
 NOT EXISTS(SELECT 1 FROM work_calendars WHERE NOT deletion_history_verified)
 AND EXISTS(SELECT 1 FROM audit_logs a WHERE a.entity_type='holiday_catalog' AND a.entity_id=c.id::text
 AND a.action IN ('holiday_catalog.system_seed','holiday_catalog.save')));
CREATE OR REPLACE FUNCTION guard_holiday_catalog() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  IF NOT OLD.deletion_history_verified OR EXISTS(SELECT 1 FROM holiday_catalog_usage WHERE catalog_id=OLD.id)
   OR NOT EXISTS(SELECT 1 FROM holiday_deletions WHERE kind='catalog' AND target_id=OLD.id AND transaction_id=txid_current() AND result IS NULL)
  THEN RAISE EXCEPTION 'Catalog deletion blocked' USING ERRCODE='23514'; END IF;
  RETURN OLD;
 END IF;
 IF OLD.status='published' THEN RAISE EXCEPTION 'Published holiday catalog is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.year<>OLD.year OR NEW.revision<>OLD.revision THEN RAISE EXCEPTION 'Catalog identity is immutable' USING ERRCODE='23514'; END IF;
 IF NEW.status='published' AND NOT EXISTS(SELECT 1 FROM holiday_catalog_days WHERE catalog_id=NEW.id)
 THEN RAISE EXCEPTION 'Catalog must contain dates' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;

-- Effective-dated definitions retain the same assignment identity and historical hours.
CREATE TABLE work_schedule_definition_revisions (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 organization_id bigint NOT NULL REFERENCES organizations(id),
 pattern_id bigint NOT NULL,
 effective_from date NOT NULL,
 pattern_type varchar(10) NOT NULL CHECK(pattern_type IN ('weekly','rotation')),
 cycle_days smallint NOT NULL CHECK(cycle_days BETWEEN 1 AND 366),
 calendar_id bigint,
 holiday_policy varchar(10) NOT NULL CHECK(holiday_policy IN ('calendar','roster')),
 days jsonb NOT NULL CHECK(jsonb_typeof(days)='array'),
 reason text NOT NULL CHECK(length(btrim(reason))>=5),
 created_by_user_id bigint REFERENCES users(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,id), UNIQUE(organization_id,pattern_id,effective_from),
 FOREIGN KEY(organization_id,pattern_id) REFERENCES shift_patterns(organization_id,id),
 FOREIGN KEY(organization_id,calendar_id) REFERENCES work_calendars(organization_id,id),
 CHECK(pattern_type<>'weekly' OR cycle_days=7),
 CHECK(holiday_policy<>'calendar' OR calendar_id IS NOT NULL)
);
COMMENT ON TABLE work_schedule_definition_revisions IS 'Definisi jadwal berdasarkan tanggal berlaku; append-only. Tidak menulis ulang penetapan, snapshot absensi atau rekap.';
CREATE FUNCTION protect_schedule_definition_revision() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Schedule definition revisions are immutable'; END $$;
CREATE TRIGGER protect_schedule_definition_revision BEFORE UPDATE OR DELETE ON work_schedule_definition_revisions
 FOR EACH ROW EXECUTE FUNCTION protect_schedule_definition_revision();
CREATE FUNCTION remember_schedule_revision_calendar() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.calendar_id IS NOT NULL THEN
  PERFORM 1 FROM work_calendars WHERE organization_id=NEW.organization_id AND id=NEW.calendar_id FOR UPDATE;
  INSERT INTO work_calendar_usage(organization_id,calendar_id,source_type,source_id,source_name)
  VALUES(NEW.organization_id,NEW.calendar_id,'schedule_revision',NEW.id::text,'Riwayat jadwal kerja') ON CONFLICT DO NOTHING;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER remember_schedule_revision_calendar BEFORE INSERT ON work_schedule_definition_revisions
 FOR EACH ROW EXECUTE FUNCTION remember_schedule_revision_calendar();


-- Migration 075
ALTER TABLE attendance_point_assignments ADD COLUMN revoked_at timestamptz;
INSERT INTO hris_menu_definitions(code,label,group_label,route_path,can_manage)
VALUES ('attendance-point-access','Akses Titik Absensi','Pengaturan Organisasi','/organization-settings/attendance-point-access',true)
ON CONFLICT (code) DO NOTHING;

ALTER TABLE work_schedule_sessions
  ADD CONSTRAINT uq_attendance_session_identity UNIQUE (organization_id, employee_id, daily_schedule_id, id);
ALTER TABLE attendance_events
  ADD COLUMN schedule_session_id bigint,
  ADD COLUMN attendance_note text CHECK (char_length(attendance_note) <= 500),
  ADD CONSTRAINT fk_attendance_work_session
    FOREIGN KEY (organization_id, employee_id, daily_schedule_id, schedule_session_id)
    REFERENCES work_schedule_sessions (organization_id, employee_id, daily_schedule_id, id),
  ADD CONSTRAINT ck_mobile_work_session CHECK (schedule_session_id IS NULL OR daily_schedule_id IS NOT NULL);
ALTER TABLE attendance_event_receipts ADD COLUMN payload_hash char(64);
CREATE INDEX ix_attendance_session_events ON attendance_events
  (organization_id, employee_id, schedule_session_id, occurred_at)
  WHERE schedule_session_id IS NOT NULL;

ALTER TABLE organizations
  ADD COLUMN attendance_map_provider varchar(20) NOT NULL DEFAULT 'openstreetmap',
  ADD CONSTRAINT ck_organizations_attendance_map_provider
    CHECK (attendance_map_provider IN ('openstreetmap', 'google'));

-- 079: Bukti terstruktur absensi dan rekap yang dapat dihitung ulang.
-- Event lama tetap append-only. Nilai baru NULL menandakan bukti historis belum tersedia.
ALTER TABLE attendance_events
  ADD COLUMN assessment_version smallint CHECK (assessment_version = 1),
  ADD COLUMN timing_category varchar(30) CHECK (timing_category IN
    ('on_time','early_check_in','late_check_in','early_check_out','late_check_out','flexible_check_in')),
  ADD COLUMN schedule_reference_at timestamptz,
  ADD COLUMN schedule_offset_seconds integer,
  ADD COLUMN early_arrival_minutes integer CHECK (early_arrival_minutes >= 0),
  ADD COLUMN late_minutes integer CHECK (late_minutes >= 0),
  ADD COLUMN early_leave_minutes integer CHECK (early_leave_minutes >= 0),
  ADD COLUMN late_departure_minutes integer CHECK (late_departure_minutes >= 0),
  ADD COLUMN point_location_id_snapshot bigint,
  ADD COLUMN point_name_snapshot varchar(200),
  ADD COLUMN point_latitude_snapshot numeric(10,7) CHECK (point_latitude_snapshot BETWEEN -90 AND 90),
  ADD COLUMN point_longitude_snapshot numeric(10,7) CHECK (point_longitude_snapshot BETWEEN -180 AND 180),
  ADD COLUMN max_accuracy_m_snapshot integer CHECK (max_accuracy_m_snapshot > 0),
  ADD COLUMN organization_timezone_snapshot varchar(50),
  ADD CONSTRAINT fk_attendance_location_snapshot
    FOREIGN KEY (organization_id,point_location_id_snapshot) REFERENCES locations(organization_id,id),
  ADD CONSTRAINT ck_attendance_assessment_complete CHECK (
    assessment_version IS NULL OR (
      source='mobile' AND event_type IN ('check_in','check_out')
      AND timing_category IS NOT NULL AND schedule_reference_at IS NOT NULL
      AND schedule_offset_seconds IS NOT NULL AND early_arrival_minutes IS NOT NULL
      AND late_minutes IS NOT NULL AND early_leave_minutes IS NOT NULL AND late_departure_minutes IS NOT NULL
      AND point_location_id_snapshot IS NOT NULL AND point_name_snapshot IS NOT NULL
      AND point_latitude_snapshot IS NOT NULL AND point_longitude_snapshot IS NOT NULL
      AND max_accuracy_m_snapshot IS NOT NULL AND organization_timezone_snapshot IS NOT NULL
      AND allowed_radius_m IS NOT NULL AND allowed_radius_m>0 AND schedule_session_id IS NOT NULL
    )
  ),
  ADD CONSTRAINT ck_attendance_timing_action CHECK (
    timing_category IS NULL OR
    (event_type='check_in' AND timing_category IN ('on_time','early_check_in','late_check_in','flexible_check_in')) OR
    (event_type='check_out' AND timing_category IN ('on_time','early_check_out','late_check_out'))
  );
CREATE INDEX ix_attendance_timing_date ON attendance_events(organization_id,event_date,timing_category)
  WHERE assessment_version IS NOT NULL;
CREATE INDEX ix_attendance_daily_events ON attendance_events(organization_id,employee_id,daily_schedule_id,occurred_at)
  WHERE daily_schedule_id IS NOT NULL;

ALTER TABLE attendance_daily_summaries
  ADD COLUMN scheduled_minutes integer NOT NULL DEFAULT 0 CHECK (scheduled_minutes>=0),
  ADD COLUMN early_arrival_minutes integer NOT NULL DEFAULT 0 CHECK (early_arrival_minutes>=0),
  ADD COLUMN late_departure_minutes integer NOT NULL DEFAULT 0 CHECK (late_departure_minutes>=0),
  ADD COLUMN scheduled_session_count integer NOT NULL DEFAULT 0 CHECK (scheduled_session_count>=0),
  ADD COLUMN completed_session_count integer NOT NULL DEFAULT 0 CHECK (completed_session_count>=0),
  ADD COLUMN open_session_count integer NOT NULL DEFAULT 0 CHECK (open_session_count>=0),
  ADD COLUMN missing_check_in_count integer NOT NULL DEFAULT 0 CHECK (missing_check_in_count>=0),
  ADD COLUMN missing_check_out_count integer NOT NULL DEFAULT 0 CHECK (missing_check_out_count>=0),
  ADD COLUMN unassessed_event_count integer NOT NULL DEFAULT 0 CHECK (unassessed_event_count>=0),
  ADD COLUMN outside_event_count integer NOT NULL DEFAULT 0 CHECK (outside_event_count>=0),
  ADD COLUMN calculation_details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(calculation_details)='object');
COMMENT ON COLUMN attendance_events.schedule_offset_seconds IS 'Selisih bertanda terhadap acuan masuk/pulang efektif; toleransi tidak menghapus bukti selisih.';
COMMENT ON COLUMN attendance_daily_summaries.overtime_candidate_minutes IS 'Selisih menit setelah jam pulang efektif; kandidat pemeriksaan, bukan persetujuan lembur.';

-- Attendance on days off is opt-in per effective schedule definition.
ALTER TABLE shift_patterns ADD COLUMN allow_holiday_attendance boolean NOT NULL DEFAULT false;
ALTER TABLE work_schedule_groups ADD COLUMN allow_holiday_attendance boolean NOT NULL DEFAULT false;
ALTER TABLE work_schedule_definition_revisions ADD COLUMN allow_holiday_attendance boolean NOT NULL DEFAULT false;
ALTER TABLE employee_daily_schedules ADD COLUMN allow_holiday_attendance boolean NOT NULL DEFAULT false;

ALTER TABLE attendance_events
  ADD COLUMN work_context varchar(20) NOT NULL DEFAULT 'scheduled'
    CHECK (work_context IN ('scheduled','holiday_work')),
  DROP CONSTRAINT attendance_events_assessment_version_check,
  DROP CONSTRAINT attendance_events_timing_category_check,
  DROP CONSTRAINT ck_attendance_assessment_complete,
  DROP CONSTRAINT ck_attendance_timing_action;
ALTER TABLE attendance_events
  ADD CHECK (assessment_version IN (1,2)),
  ADD CHECK (timing_category IN ('on_time','early_check_in','late_check_in','early_check_out','late_check_out','flexible_check_in','not_applicable')),
  ADD CONSTRAINT ck_attendance_assessment_complete CHECK (
    assessment_version IS NULL OR (
      source='mobile' AND event_type IN ('check_in','check_out')
      AND point_location_id_snapshot IS NOT NULL AND point_name_snapshot IS NOT NULL
      AND point_latitude_snapshot IS NOT NULL AND point_longitude_snapshot IS NOT NULL
      AND max_accuracy_m_snapshot IS NOT NULL AND organization_timezone_snapshot IS NOT NULL
      AND allowed_radius_m IS NOT NULL AND allowed_radius_m>0
      AND ((assessment_version=1 AND work_context='scheduled' AND schedule_session_id IS NOT NULL
        AND timing_category IS NOT NULL AND timing_category<>'not_applicable'
        AND schedule_reference_at IS NOT NULL AND schedule_offset_seconds IS NOT NULL
        AND early_arrival_minutes IS NOT NULL AND late_minutes IS NOT NULL
        AND early_leave_minutes IS NOT NULL AND late_departure_minutes IS NOT NULL)
      OR (assessment_version=2 AND work_context='holiday_work' AND daily_schedule_id IS NOT NULL
        AND schedule_session_id IS NULL AND timing_category IS NOT NULL AND timing_category='not_applicable'
        AND schedule_reference_at IS NULL AND schedule_offset_seconds IS NULL
        AND early_arrival_minutes IS NULL AND late_minutes IS NULL
        AND early_leave_minutes IS NULL AND late_departure_minutes IS NULL
        AND length(btrim(attendance_note))>0))
    )
  ),
  ADD CONSTRAINT ck_attendance_holiday_evidence CHECK (
    work_context<>'holiday_work' OR (assessment_version IS NOT NULL AND assessment_version=2 AND attendance_note IS NOT NULL)
  ),
  ADD CONSTRAINT ck_attendance_timing_action CHECK (
    timing_category IS NULL OR timing_category='not_applicable' OR
    (event_type='check_in' AND timing_category IN ('on_time','early_check_in','late_check_in','flexible_check_in')) OR
    (event_type='check_out' AND timing_category IN ('on_time','early_check_out','late_check_out'))
  );

ALTER TABLE attendance_daily_summaries
  ADD COLUMN worked_on_day_off boolean NOT NULL DEFAULT false,
  ADD COLUMN timing_applicable boolean NOT NULL DEFAULT true,
  ALTER COLUMN scheduled_minutes DROP NOT NULL,
  ALTER COLUMN early_arrival_minutes DROP NOT NULL,
  ALTER COLUMN late_minutes DROP NOT NULL,
  ALTER COLUMN early_leave_minutes DROP NOT NULL,
  ALTER COLUMN late_departure_minutes DROP NOT NULL,
  ALTER COLUMN overtime_candidate_minutes DROP NOT NULL;
COMMENT ON COLUMN attendance_events.work_context IS 'holiday_work records actual work without planned hours or timing assessment. It does not approve overtime.';

-- Store the stable pair number for additional, non-rostered attendance.
ALTER TABLE attendance_events
  ADD COLUMN outside_schedule_session_no smallint,
  DROP CONSTRAINT attendance_events_work_context_check,
  DROP CONSTRAINT ck_attendance_assessment_complete;

ALTER TABLE attendance_events
  ADD CONSTRAINT attendance_events_work_context_check
    CHECK (work_context IN ('scheduled','holiday_work','outside_schedule')),
  ADD CONSTRAINT ck_attendance_assessment_complete CHECK (
    assessment_version IS NULL OR (
      source='mobile' AND event_type IN ('check_in','check_out')
      AND point_location_id_snapshot IS NOT NULL AND point_name_snapshot IS NOT NULL
      AND point_latitude_snapshot IS NOT NULL AND point_longitude_snapshot IS NOT NULL
      AND max_accuracy_m_snapshot IS NOT NULL AND organization_timezone_snapshot IS NOT NULL
      AND allowed_radius_m IS NOT NULL AND allowed_radius_m>0
      AND ((assessment_version=1 AND work_context='scheduled' AND schedule_session_id IS NOT NULL
        AND timing_category IS NOT NULL AND timing_category<>'not_applicable'
        AND schedule_reference_at IS NOT NULL AND schedule_offset_seconds IS NOT NULL
        AND early_arrival_minutes IS NOT NULL AND late_minutes IS NOT NULL
        AND early_leave_minutes IS NOT NULL AND late_departure_minutes IS NOT NULL)
      OR (assessment_version=2 AND work_context IN ('holiday_work','outside_schedule') AND daily_schedule_id IS NOT NULL
        AND schedule_session_id IS NULL AND timing_category IS NOT NULL AND timing_category='not_applicable'
        AND schedule_reference_at IS NULL AND schedule_offset_seconds IS NULL
        AND early_arrival_minutes IS NULL AND late_minutes IS NULL
        AND early_leave_minutes IS NULL AND late_departure_minutes IS NULL
        AND length(btrim(attendance_note))>0))
    )
  ),
  ADD CONSTRAINT ck_attendance_outside_schedule_evidence CHECK (
    (work_context <> 'outside_schedule' AND outside_schedule_session_no IS NULL)
    OR (work_context='outside_schedule' AND assessment_version IS NOT NULL AND assessment_version=2
      AND outside_schedule_session_no IS NOT NULL AND outside_schedule_session_no BETWEEN 17 AND 32
      AND attendance_note IS NOT NULL AND length(btrim(attendance_note))>0)
  );
COMMENT ON COLUMN attendance_events.work_context IS 'scheduled uses a planned shift. holiday_work and outside_schedule record actual work without approving overtime.';
COMMENT ON COLUMN attendance_events.outside_schedule_session_no IS 'Stable additional attendance pair number within the work date; reserved range 17-32.';

CREATE TABLE attendance_correction_requests (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  employee_id bigint NOT NULL,
  source_event_date date NOT NULL,
  source_event_id bigint NOT NULL,
  work_date date NOT NULL,
  requested_checkout_at timestamptz NOT NULL,
  timezone varchar(50) NOT NULL,
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 1 AND 500),
  request_key uuid NOT NULL,
  requested_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  status varchar(12) NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
  reviewed_by_user_id bigint REFERENCES users(id),
  reviewed_at timestamptz,
  review_note text,
  FOREIGN KEY (organization_id,employee_id) REFERENCES employees(organization_id,id),
  FOREIGN KEY (source_event_date,source_event_id) REFERENCES attendance_events(event_date,id),
  UNIQUE (organization_id,id),
  UNIQUE (organization_id,employee_id,request_key),
  CHECK ((status='pending') = (reviewed_by_user_id IS NULL AND reviewed_at IS NULL)),
  CHECK (status='pending' OR (reviewed_by_user_id IS NOT NULL AND reviewed_at IS NOT NULL)),
  CHECK (status<>'rejected' OR nullif(btrim(review_note),'') IS NOT NULL)
);
CREATE UNIQUE INDEX uq_attendance_open_correction
  ON attendance_correction_requests(organization_id,employee_id,source_event_date,source_event_id)
  WHERE status IN ('pending','approved');
CREATE INDEX ix_attendance_correction_employee
  ON attendance_correction_requests(organization_id,employee_id,id DESC);

COMMENT ON TABLE attendance_correction_requests IS
  'Pengajuan koreksi absen pulang terkait event masuk asli; pengajuan tidak mengubah event atau rekap sebelum keputusan.';
-- Expand the existing request lifecycle; raw attendance evidence remains immutable.
ALTER TABLE attendance_correction_requests
  ALTER COLUMN source_event_date DROP NOT NULL,
  ALTER COLUMN source_event_id DROP NOT NULL,
  ALTER COLUMN requested_checkout_at DROP NOT NULL,
  ADD COLUMN requested_checkin_at timestamptz,
  ADD COLUMN correction_part varchar(12) NOT NULL DEFAULT 'departure',
  ADD COLUMN session_key varchar(120),
  ADD COLUMN basis_snapshot jsonb NOT NULL DEFAULT '{}',
  ADD COLUMN payload_hash varchar(64);

UPDATE attendance_correction_requests q SET session_key = CASE
  WHEN a.schedule_session_id IS NOT NULL THEN 'scheduled:' || s.session_no
  WHEN a.work_context = 'outside_schedule' THEN 'outside:' || a.outside_schedule_session_no
  WHEN a.work_context = 'holiday_work' THEN 'holiday'
  ELSE 'legacy:' || a.event_date || ':' || a.id END
FROM attendance_events a
LEFT JOIN work_schedule_sessions s ON (s.organization_id,s.employee_id,s.id) =
  (a.organization_id,a.employee_id,a.schedule_session_id)
WHERE (q.source_event_date,q.source_event_id)=(a.event_date,a.id);

ALTER TABLE attendance_correction_requests
  ALTER COLUMN session_key SET NOT NULL,
  ADD CONSTRAINT ck_correction_source_pair CHECK ((source_event_date IS NULL) = (source_event_id IS NULL)),
  ADD CONSTRAINT ck_correction_parts CHECK (
    (correction_part='arrival' AND requested_checkin_at IS NOT NULL AND requested_checkout_at IS NULL) OR
    (correction_part='departure' AND requested_checkin_at IS NULL AND requested_checkout_at IS NOT NULL) OR
    (correction_part='both' AND requested_checkin_at IS NOT NULL AND requested_checkout_at > requested_checkin_at)
  );
DROP INDEX uq_attendance_open_correction;
CREATE UNIQUE INDEX uq_attendance_open_correction
  ON attendance_correction_requests(organization_id,employee_id,work_date,session_key)
  WHERE status='pending';
COMMENT ON COLUMN attendance_correction_requests.basis_snapshot IS
  'Jadwal dan jam asli saat pengajuan; tidak menggantikan event mentah. Dasar pemeriksaan perubahan sebelum keputusan HRD.';
COMMENT ON TABLE attendance_correction_requests IS
  'Pengajuan koreksi masuk, pulang, atau keduanya untuk satu tanggal kerja dan sesi; tidak mengubah event/rekap sebelum keputusan HRD.';

-- Migration 090: mobile leave workflow
-- Reuse leave records/ledger. Only workflow metadata and durable mutation receipts are new.
ALTER TABLE leave_types
  ADD COLUMN template_file_id bigint,
  ADD COLUMN attachment_label varchar(100),
  ADD COLUMN document_instructions varchar(2000),
  ADD CONSTRAINT fk_leave_template FOREIGN KEY (organization_id,template_file_id)
    REFERENCES stored_files(organization_id,id);
ALTER TABLE leave_requests
  ADD COLUMN policy_snapshot jsonb,
  ADD COLUMN schedule_snapshot jsonb,
  ADD COLUMN review_notes text,
  ADD COLUMN reviewed_by_user_id bigint REFERENCES users(id),
  ADD COLUMN reviewed_at timestamptz;
ALTER TABLE leave_requests DROP CONSTRAINT leave_requests_status_check;
ALTER TABLE leave_requests ADD CONSTRAINT leave_requests_status_check
  CHECK(status IN ('draft','submitted','needs_revision','approved','rejected','cancelled'));
ALTER TABLE leave_request_attachments ADD COLUMN is_current boolean NOT NULL DEFAULT true;
CREATE INDEX ix_leave_current_documents ON leave_request_attachments(organization_id,leave_request_id) WHERE is_current;
CREATE TABLE leave_request_operations (
  organization_id bigint NOT NULL REFERENCES organizations(id),
  actor_user_id bigint NOT NULL REFERENCES users(id),
  request_key uuid NOT NULL,
  operation varchar(40) NOT NULL,
  payload_hash char(64) NOT NULL,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(organization_id,actor_user_id,request_key)
);
COMMENT ON COLUMN leave_requests.policy_snapshot IS 'Frozen leave type, balance rule, required document and private template at submission; NULL means legacy HRD entry.';
COMMENT ON COLUMN leave_requests.schedule_snapshot IS 'Resolved work dates/sessions and unit calculation at submission; legacy hourly records have no inferred clock times.';
COMMENT ON TABLE leave_request_operations IS 'Idempotency receipts for leave mutations; independent from attendance and work schedule receipts.';
CREATE INDEX ix_leave_active_reservations ON leave_requests(organization_id,employee_id,leave_type_id,start_at)
  WHERE status IN ('submitted','needs_revision');
INSERT INTO permissions(code,description) VALUES ('leave_requests.submit_self','Mengajukan dan melengkapi cuti/izin sendiri.') ON CONFLICT(code) DO NOTHING;
INSERT INTO role_permissions(role_id,permission_id)
  SELECT r.id,p.id FROM roles r CROSS JOIN permissions p
  WHERE r.code IN ('employee','hrd','leader') AND p.code='leave_requests.submit_self'
  ON CONFLICT DO NOTHING;

-- Migration 091: retained leave templates
-- A relational snapshot keeps historical templates visible to storage retention.
ALTER TABLE leave_requests ADD COLUMN template_file_id bigint;
ALTER TABLE leave_requests ADD CONSTRAINT fk_leave_request_template
  FOREIGN KEY(organization_id,template_file_id) REFERENCES stored_files(organization_id,id);
UPDATE leave_requests SET template_file_id=(policy_snapshot->>'templateFileId')::bigint
  WHERE policy_snapshot->>'templateFileId' IS NOT NULL;
COMMENT ON COLUMN leave_requests.template_file_id IS 'Private template version retained for this request, independent from later master changes.';

-- Fondasi Data Master Keuangan. Jalankan sebagai satu transaksi setelah 091.
CREATE TABLE finance_accounts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  parent_account_id bigint,
  account_number varchar(50) NOT NULL CHECK (account_number <> '' AND account_number = btrim(account_number)),
  name varchar(250) NOT NULL CHECK (btrim(name) <> ''),
  description text,
  category_code varchar(50),
  category_name varchar(150),
  account_class varchar(20) NOT NULL CHECK (account_class IN ('asset','liability','equity','income','expense')),
  is_posting boolean NOT NULL,
  liquidity_kind varchar(10) CHECK (liquidity_kind IN ('cash','bank')),
  is_active boolean NOT NULL DEFAULT true,
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  updated_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id,id),
  UNIQUE (organization_id,id,liquidity_kind),
  FOREIGN KEY (organization_id,parent_account_id) REFERENCES finance_accounts(organization_id,id),
  CHECK (id <> parent_account_id),
  CHECK (liquidity_kind IS NULL OR (is_posting AND account_class = 'asset'))
);
CREATE UNIQUE INDEX uq_finance_account_number ON finance_accounts (organization_id,lower(account_number));
CREATE INDEX ix_finance_account_parent ON finance_accounts (organization_id,parent_account_id);
CREATE TRIGGER trg_finance_account_updated_at BEFORE UPDATE ON finance_accounts
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE FUNCTION check_finance_account_hierarchy() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.organization_id <> OLD.organization_id OR NEW.id <> OLD.id THEN
      RAISE EXCEPTION 'Identitas No Akun tidak dapat diubah.' USING ERRCODE = '23514';
    END IF;
    IF NEW.parent_account_id IS NOT DISTINCT FROM OLD.parent_account_id
       AND NEW.is_posting = OLD.is_posting THEN
      RETURN NEW;
    END IF;
  END IF;

  -- Serialisasi perubahan struktur agar dua perubahan tidak membentuk siklus.
  PERFORM id FROM organizations WHERE id = NEW.organization_id FOR NO KEY UPDATE;
  IF NEW.is_posting AND EXISTS (
    SELECT 1 FROM finance_accounts
    WHERE organization_id = NEW.organization_id AND parent_account_id = NEW.id
  ) THEN
    RAISE EXCEPTION 'Akun induk yang mempunyai subakun tidak dapat dijadikan akun pencatatan.' USING ERRCODE = '23514';
  END IF;
  IF NEW.parent_account_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM finance_accounts
      WHERE organization_id = NEW.organization_id AND id = NEW.parent_account_id AND NOT is_posting
    ) THEN
      RAISE EXCEPTION 'Akun induk harus berupa akun kelompok dari organisasi yang sama.' USING ERRCODE = '23514';
    END IF;
    IF EXISTS (
      WITH RECURSIVE ancestors(id,parent_account_id) AS (
        SELECT id,parent_account_id FROM finance_accounts
        WHERE organization_id = NEW.organization_id AND id = NEW.parent_account_id
        UNION
        SELECT a.id,a.parent_account_id FROM finance_accounts a
        JOIN ancestors p ON p.parent_account_id = a.id
        WHERE a.organization_id = NEW.organization_id
      )
      SELECT 1 FROM ancestors WHERE id = NEW.id
    ) THEN
      RAISE EXCEPTION 'Akun induk tidak boleh membentuk siklus.' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_finance_account_hierarchy BEFORE INSERT OR UPDATE ON finance_accounts
  FOR EACH ROW EXECUTE FUNCTION check_finance_account_hierarchy();

CREATE TABLE finance_bank_accounts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  finance_account_id bigint NOT NULL,
  liquidity_kind varchar(10) GENERATED ALWAYS AS ('bank'::varchar) STORED,
  label varchar(150) NOT NULL CHECK (btrim(label) <> ''),
  bank_name varchar(150) NOT NULL CHECK (bank_name <> '' AND bank_name = btrim(bank_name)),
  account_holder_name varchar(200) NOT NULL CHECK (btrim(account_holder_name) <> ''),
  account_number varchar(50) NOT NULL CHECK (account_number ~ '^[0-9]+$'),
  is_active boolean NOT NULL DEFAULT true,
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  updated_by_user_id bigint NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id,id),
  FOREIGN KEY (organization_id,finance_account_id,liquidity_kind)
    REFERENCES finance_accounts(organization_id,id,liquidity_kind)
);
CREATE UNIQUE INDEX uq_finance_bank_number ON finance_bank_accounts (organization_id,lower(bank_name),account_number);
CREATE INDEX ix_finance_bank_ledger_account ON finance_bank_accounts (organization_id,finance_account_id);
CREATE TRIGGER trg_finance_bank_updated_at BEFORE UPDATE ON finance_bank_accounts
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE finance_rka_revisions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL REFERENCES organizations(id),
  fiscal_year smallint NOT NULL CHECK (fiscal_year BETWEEN 1900 AND 9999),
  revision_no integer NOT NULL CHECK (revision_no >= 1),
  previous_revision_id bigint,
  status varchar(15) NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','active','superseded')),
  change_reason text,
  source_method varchar(10) NOT NULL DEFAULT 'manual' CHECK (source_method IN ('manual','excel','pdf')),
  source_file_id bigint,
  created_by_user_id bigint NOT NULL REFERENCES users(id),
  updated_by_user_id bigint NOT NULL REFERENCES users(id),
  activated_by_user_id bigint REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  activated_at timestamptz,
  UNIQUE (organization_id,id),
  UNIQUE (organization_id,fiscal_year,id),
  UNIQUE (organization_id,fiscal_year,revision_no),
  FOREIGN KEY (organization_id,fiscal_year,previous_revision_id)
    REFERENCES finance_rka_revisions(organization_id,fiscal_year,id),
  FOREIGN KEY (organization_id,source_file_id) REFERENCES stored_files(organization_id,id),
  CHECK (
    (revision_no = 1 AND previous_revision_id IS NULL)
    OR (revision_no > 1 AND previous_revision_id IS NOT NULL AND previous_revision_id <> id
      AND change_reason IS NOT NULL AND btrim(change_reason) <> '')
  ),
  CHECK (source_method = 'manual' OR source_file_id IS NOT NULL),
  CHECK (
    (status = 'draft' AND activated_at IS NULL AND activated_by_user_id IS NULL)
    OR (status IN ('active','superseded') AND activated_at IS NOT NULL AND activated_by_user_id IS NOT NULL)
  )
);
CREATE UNIQUE INDEX uq_finance_rka_active_year ON finance_rka_revisions (organization_id,fiscal_year)
  WHERE status = 'active';
CREATE UNIQUE INDEX uq_finance_rka_draft_year ON finance_rka_revisions (organization_id,fiscal_year)
  WHERE status = 'draft';
CREATE INDEX ix_finance_rka_previous ON finance_rka_revisions (organization_id,fiscal_year,previous_revision_id);
CREATE INDEX ix_finance_rka_source ON finance_rka_revisions (organization_id,source_file_id)
  WHERE source_file_id IS NOT NULL;

CREATE TABLE finance_rka_positions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_id bigint NOT NULL,
  revision_id bigint NOT NULL,
  position_key uuid NOT NULL DEFAULT gen_random_uuid(),
  finance_account_id bigint NOT NULL,
  organization_unit_id bigint,
  account_number_snapshot varchar(50) NOT NULL CHECK (btrim(account_number_snapshot) <> ''),
  account_name_snapshot varchar(250) NOT NULL CHECK (btrim(account_name_snapshot) <> ''),
  unit_name_snapshot varchar(200),
  budget_kind varchar(10) NOT NULL CHECK (budget_kind IN ('income','expense')),
  description varchar(500) NOT NULL CHECK (btrim(description) <> ''),
  warning_threshold numeric(20,2) CHECK (warning_threshold >= 0 AND warning_threshold <> 'NaN'::numeric),
  source_annual_amount numeric(20,2) CHECK (source_annual_amount <> 'NaN'::numeric),
  source_sheet varchar(100),
  source_row integer CHECK (source_row > 0),
  source_page integer CHECK (source_page > 0),
  change_reason text,
  sort_order integer NOT NULL DEFAULT 0 CHECK (sort_order >= 0),
  UNIQUE (organization_id,id),
  UNIQUE (organization_id,revision_id,position_key),
  FOREIGN KEY (organization_id,revision_id) REFERENCES finance_rka_revisions(organization_id,id),
  FOREIGN KEY (organization_id,finance_account_id) REFERENCES finance_accounts(organization_id,id),
  FOREIGN KEY (organization_id,organization_unit_id) REFERENCES organization_units(organization_id,id),
  CHECK (
    (organization_unit_id IS NULL AND unit_name_snapshot IS NULL)
    OR (organization_unit_id IS NOT NULL AND unit_name_snapshot IS NOT NULL AND btrim(unit_name_snapshot) <> '')
  ),
  CHECK (source_sheet IS NULL OR source_page IS NULL)
);
CREATE INDEX ix_finance_rka_position_account ON finance_rka_positions (organization_id,finance_account_id);
CREATE INDEX ix_finance_rka_position_unit ON finance_rka_positions (organization_id,organization_unit_id);

CREATE TABLE finance_rka_monthly_amounts (
  organization_id bigint NOT NULL,
  position_id bigint NOT NULL,
  budget_month smallint NOT NULL CHECK (budget_month BETWEEN 1 AND 12),
  amount numeric(20,2) NOT NULL CHECK (amount <> 'NaN'::numeric),
  PRIMARY KEY (organization_id,position_id,budget_month),
  FOREIGN KEY (organization_id,position_id) REFERENCES finance_rka_positions(organization_id,id)
);

-- Kunci versi sebelum mutasi rincian supaya aktivasi tidak menyalip perubahan pos.
CREATE FUNCTION check_finance_rka_draft_detail() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  detail_org bigint;
  detail_revision bigint;
  revision_status varchar(15);
BEGIN
  IF TG_OP = 'DELETE' THEN
    detail_org := OLD.organization_id;
  ELSE
    detail_org := NEW.organization_id;
  END IF;

  IF TG_TABLE_NAME = 'finance_rka_positions' THEN
    IF TG_OP = 'UPDATE' AND (NEW.organization_id,NEW.id,NEW.revision_id,NEW.position_key)
      IS DISTINCT FROM (OLD.organization_id,OLD.id,OLD.revision_id,OLD.position_key) THEN
      RAISE EXCEPTION 'Identitas pos RKA tidak dapat diubah.' USING ERRCODE = '23514';
    END IF;
    IF TG_OP = 'DELETE' THEN
      detail_revision := OLD.revision_id;
    ELSE
      detail_revision := NEW.revision_id;
    END IF;
  ELSE
    IF TG_OP = 'UPDATE' AND (NEW.organization_id,NEW.position_id,NEW.budget_month)
      IS DISTINCT FROM (OLD.organization_id,OLD.position_id,OLD.budget_month) THEN
      RAISE EXCEPTION 'Identitas alokasi bulanan tidak dapat diubah.' USING ERRCODE = '23514';
    END IF;
    IF TG_OP = 'DELETE' THEN
      SELECT revision_id INTO detail_revision FROM finance_rka_positions
        WHERE organization_id = detail_org AND id = OLD.position_id;
    ELSE
      SELECT revision_id INTO detail_revision FROM finance_rka_positions
        WHERE organization_id = detail_org AND id = NEW.position_id;
    END IF;
  END IF;

  SELECT status INTO revision_status FROM finance_rka_revisions
    WHERE organization_id = detail_org AND id = detail_revision FOR UPDATE;
  IF revision_status IS DISTINCT FROM 'draft' THEN
    RAISE EXCEPTION 'Rincian hanya dapat diubah pada draf RKA.' USING ERRCODE = '23514';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_finance_rka_position_draft BEFORE INSERT OR UPDATE OR DELETE ON finance_rka_positions
  FOR EACH ROW EXECUTE FUNCTION check_finance_rka_draft_detail();
CREATE TRIGGER trg_finance_rka_month_draft BEFORE INSERT OR UPDATE OR DELETE ON finance_rka_monthly_amounts
  FOR EACH ROW EXECUTE FUNCTION check_finance_rka_draft_detail();

CREATE FUNCTION check_finance_rka_revision() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status <> 'draft' THEN
      RAISE EXCEPTION 'Riwayat RKA yang sudah aktif tidak dapat dihapus.' USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'draft' THEN
      RAISE EXCEPTION 'RKA baru harus disimpan sebagai draf.' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF (NEW.organization_id,NEW.id,NEW.fiscal_year,NEW.revision_no,NEW.previous_revision_id,
      NEW.created_at,NEW.created_by_user_id)
    IS DISTINCT FROM
     (OLD.organization_id,OLD.id,OLD.fiscal_year,OLD.revision_no,OLD.previous_revision_id,
      OLD.created_at,OLD.created_by_user_id) THEN
    RAISE EXCEPTION 'Identitas versi RKA tidak dapat diubah.' USING ERRCODE = '23514';
  END IF;

  IF OLD.status <> 'draft' THEN
    IF OLD.status = 'active' AND NEW.status = 'superseded'
       AND (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status')
       AND pg_trigger_depth() = 2 THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'Riwayat RKA hanya dapat digantikan melalui aktivasi revisi.' USING ERRCODE = '23514';
  END IF;

  IF NEW.status = 'superseded' THEN
    RAISE EXCEPTION 'Draf RKA belum pernah aktif.' USING ERRCODE = '23514';
  END IF;

  IF NEW.status = 'active' THEN
    IF NOT EXISTS (
      SELECT 1 FROM finance_rka_positions
      WHERE organization_id = NEW.organization_id AND revision_id = NEW.id
    ) OR EXISTS (
      SELECT 1 FROM finance_rka_positions p
      WHERE p.organization_id = NEW.organization_id AND p.revision_id = NEW.id
        AND NOT EXISTS (
          SELECT 1 FROM finance_rka_monthly_amounts m
          WHERE m.organization_id = p.organization_id AND m.position_id = p.id
        )
    ) THEN
      RAISE EXCEPTION 'RKA harus memiliki pos dengan alokasi bulanan sebelum diaktifkan.' USING ERRCODE = '23514';
    END IF;

    IF NEW.previous_revision_id IS NOT NULL THEN
      UPDATE finance_rka_revisions SET status = 'superseded'
        WHERE organization_id = NEW.organization_id AND fiscal_year = NEW.fiscal_year
          AND id = NEW.previous_revision_id AND revision_no = NEW.revision_no - 1
          AND status = 'active';
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Versi sebelumnya harus merupakan RKA aktif tahun yang sama.' USING ERRCODE = '23514';
      END IF;
    END IF;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_finance_rka_revision BEFORE INSERT OR UPDATE OR DELETE ON finance_rka_revisions
  FOR EACH ROW EXECUTE FUNCTION check_finance_rka_revision();

COMMENT ON TABLE finance_accounts IS 'Master No Akun bertingkat. Kode disimpan sebagai teks dan unik per organisasi.';
COMMENT ON TABLE finance_bank_accounts IS 'Rekening fisik yang terhubung ke akun bank pencatatan. Beberapa rekening dapat memakai No Akun yang sama.';
COMMENT ON TABLE finance_rka_revisions IS 'Draf dan versi RKA tahunan. Aktivasi revisi menggantikan versi sebelumnya dalam transaksi yang sama.';
COMMENT ON COLUMN finance_rka_positions.position_key IS 'Identitas pos lintas versi. Salin saat membuat revisi, gunakan UUID baru untuk pos tambahan.';
COMMENT ON COLUMN finance_rka_positions.source_annual_amount IS 'Nilai tahunan dokumen sumber untuk pemeriksaan. Total rencana dihitung dari alokasi bulanan.';
COMMENT ON TABLE finance_rka_monthly_amounts IS 'Satu nominal per pos dan bulan. Nol eksplisit berbeda dari bulan tanpa baris.';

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

-- Migration 095: metadata paket lintas modul.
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

-- Migration 096: Bagan Akun mengikuti aktivasi modul Keuangan.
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
