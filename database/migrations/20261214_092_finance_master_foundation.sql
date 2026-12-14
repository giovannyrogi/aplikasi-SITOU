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
