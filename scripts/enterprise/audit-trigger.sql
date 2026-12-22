-- audit-trigger.sql — SPEC-SE-037 Append-Only JSONB Audit Trigger
--
-- Compliance primitive: append-only audit_log + generic trigger function
-- adjuntable a cualquier tabla regulada. Postgres >= 14, no extensions.
--
-- AC-01 Tabla append-only (REVOKE UPDATE/DELETE)
-- AC-02 audit_trigger_fn() table-agnostic (9 campos)
-- AC-03 attach_audit(regclass) helper procedure
-- AC-04 RLS multi-tenant (SPEC-SE-002)
-- AC-11 Migration: 5 tablas reguladas
--
-- Reference: SPEC-SE-037 (docs/propuestas/savia-enterprise/SPEC-SE-037-audit-jsonb-trigger.md)
-- Pattern: dreamxist/balance supabase/migrations/00006_audit_log.sql (MIT, clean-room re-implementation)

BEGIN;

-- ── 1. Tabla audit_log append-only ──────────────────────────────────────────

CREATE TABLE IF NOT EXISTS audit_log (
  id           bigserial    PRIMARY KEY,
  table_name   text         NOT NULL,
  record_id    text         NOT NULL,
  operation    text         NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
  old_row      jsonb,
  new_row      jsonb,
  user_id      text,                 -- from current_setting('request.jwt.claims').sub
  agent_id     text,                 -- from current_setting('savia.agent_id', true)
  session_id   text,                 -- from current_setting('savia.session_id', true)
  tenant_id    uuid,                 -- extracted from row.tenant_id, NOT from session setting
  created_at   timestamptz  NOT NULL DEFAULT now()
);

-- Primary query pattern: tenant + table + time range
CREATE INDEX IF NOT EXISTS audit_log_tenant_table_time
  ON audit_log (tenant_id, table_name, created_at DESC);

-- Secondary indexes for common filter patterns
CREATE INDEX IF NOT EXISTS audit_log_operation_time
  ON audit_log (operation, created_at DESC);

CREATE INDEX IF NOT EXISTS audit_log_agent_time
  ON audit_log (agent_id, created_at DESC);

-- ── Append-only enforcement ──────────────────────────────────────────────────
-- Writers (trigger function) can INSERT but NEVER UPDATE or DELETE.
-- Retention purge runs as a dedicated role with explicit grant only.
-- This enforces compliance-grade immutability at the DB layer.
REVOKE ALL ON audit_log FROM PUBLIC;
REVOKE ALL ON SEQUENCE audit_log_id_seq FROM PUBLIC;

-- Lectura del rastro: solo el rol savia_audit_reader (más RLS por tenant).
-- Escritura: solo vía audit_trigger_fn() (SECURITY DEFINER); nadie inserta a mano.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'savia_audit_reader') THEN
    CREATE ROLE savia_audit_reader NOLOGIN;
  END IF;
END $$;
GRANT SELECT ON audit_log TO savia_audit_reader;

-- Purga por retención: rol explícito, único con DELETE (FORCE RLS deja a la
-- dueña sin filas, así que sin este rol la retención sería un no-op silencioso).
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'savia_audit_purger') THEN
    CREATE ROLE savia_audit_purger NOLOGIN;
  END IF;
END $$;
GRANT SELECT, DELETE ON audit_log TO savia_audit_purger;

-- ── RLS multi-tenant isolation (SPEC-SE-002) ─────────────────────────────────
-- Fail-closed: if savia.tenant_id is not set, caller sees nothing.
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log FORCE ROW LEVEL SECURITY;

-- Idempotente hacia el estado nuevo: se sustituyen las políticas antiguas
-- (la original era de todos los comandos y para PUBLIC).
DROP POLICY IF EXISTS audit_log_tenant_isolation ON audit_log;
CREATE POLICY audit_log_tenant_isolation ON audit_log
  FOR SELECT TO savia_audit_reader
  USING (tenant_id::text = current_setting('savia.tenant_id', true));

-- Solo SELECT y DELETE (el DELETE necesita leer el WHERE). Una política FOR ALL
-- sin WITH CHECK abriría INSERT y UPDATE a todo miembro del rol con ese GRANT.
DROP POLICY IF EXISTS audit_log_purge ON audit_log;
DROP POLICY IF EXISTS audit_log_purge_select ON audit_log;
DROP POLICY IF EXISTS audit_log_purge_delete ON audit_log;
CREATE POLICY audit_log_purge_select ON audit_log
  FOR SELECT TO savia_audit_purger
  USING (true);
CREATE POLICY audit_log_purge_delete ON audit_log
  FOR DELETE TO savia_audit_purger
  USING (true);

-- Inserción solo para quien instala (dueña del trigger SECURITY DEFINER),
-- no para PUBLIC: un GRANT ALL ON ALL TABLES no permite forjar filas.
DROP POLICY IF EXISTS audit_log_trigger_insert ON audit_log;
DO $$ BEGIN
  EXECUTE format('CREATE POLICY audit_log_trigger_insert ON audit_log FOR INSERT TO %I WITH CHECK (true)', current_user);
END $$;

-- ── 1b. audit_redact(jsonb): política de redacción de columnas sensibles ───
-- Sustituye por "[REDACTED]" todo valor cuya clave contiene (sin mayúsculas)
-- alguno de los patrones sensibles, a cualquier profundidad (objetos anidados y
-- arrays). Coincidencia por subcadena: pass, secret, token, key, credential,
-- auth, bearer, cookie, session, signature, salt, hash, pin, otp, cvv, iban...
-- La GUC savia.audit_redact_keys solo AMPLÍA la lista (nunca la reduce).
-- Se conserva la clave para que diff_summary siga detectando el cambio.

CREATE OR REPLACE FUNCTION audit_redact(p_row jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_extra   text[] := ARRAY[]::text[];
  v_pattern text   := '(pass|secret|token|key|credential|auth|bearer|cookie|session|signature|salt|hash|otp|cvv|iban|ssn|dni|pin$|^pin)';
  -- Claves que contienen un patrón por subcadena pero no son secretas.
  v_safe    text   := '^(author|authors|authored_by|keyword|keywords|hash_algorithm|hash_alg)$';
  v_key     text;
  v_val     jsonb;
  v_out     jsonb;
  v_elem    jsonb;
BEGIN
  IF p_row IS NULL THEN RETURN NULL; END IF;

  IF jsonb_typeof(p_row) = 'array' THEN
    v_out := '[]'::jsonb;
    FOR v_elem IN SELECT * FROM jsonb_array_elements(p_row) LOOP
      v_out := v_out || jsonb_build_array(audit_redact(v_elem));
    END LOOP;
    RETURN v_out;
  END IF;
  IF jsonb_typeof(p_row) <> 'object' THEN RETURN p_row; END IF;

  IF COALESCE(current_setting('savia.audit_redact_keys', true), '') <> '' THEN
    v_extra := string_to_array(lower(current_setting('savia.audit_redact_keys', true)), ',');
  END IF;

  v_out := p_row;
  FOR v_key, v_val IN SELECT * FROM jsonb_each(p_row) LOOP
    IF (lower(v_key) ~ v_pattern AND lower(v_key) !~ v_safe)
       OR lower(v_key) = ANY (SELECT trim(k) FROM unnest(v_extra) k) THEN
      v_out := jsonb_set(v_out, ARRAY[v_key], '"[REDACTED]"'::jsonb);
    ELSIF jsonb_typeof(v_val) IN ('object', 'array') THEN
      v_out := jsonb_set(v_out, ARRAY[v_key], audit_redact(v_val));
    END IF;
  END LOOP;
  RETURN v_out;
END;
$$;

-- ── 2. Generic trigger function audit_trigger_fn() ─────────────────────────
-- Table-agnostic: captures 9 fields for every INSERT/UPDATE/DELETE.
-- Uses AFTER trigger semantics — records the final committed state.
-- current_setting(..., true) silences missing-setting errors → NULL default.
-- tenant_id extracted from the row itself (not from session) for integrity.

CREATE OR REPLACE FUNCTION audit_trigger_fn() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_user_id    text;
  v_agent_id   text;
  v_session_id text;
  v_tenant_id  uuid;
  v_record_id  text;
BEGIN
  -- Extract caller identity from session settings (all silently NULL if not set)
  BEGIN
    v_user_id := current_setting('request.jwt.claims', true)::jsonb->>'sub';
  EXCEPTION WHEN others THEN
    v_user_id := NULL;
  END;

  v_agent_id   := current_setting('savia.agent_id',   true);
  v_session_id := current_setting('savia.session_id', true);

  -- Extract tenant_id and record_id from the row (not from session setting)
  -- to avoid drift between session context and actual row ownership.
  IF TG_OP = 'DELETE' THEN
    BEGIN v_tenant_id := (to_jsonb(OLD)->>'tenant_id')::uuid; EXCEPTION WHEN others THEN v_tenant_id := NULL; END;
    v_record_id := COALESCE(to_jsonb(OLD)->>'id', '');
  ELSE
    BEGIN v_tenant_id := (to_jsonb(NEW)->>'tenant_id')::uuid; EXCEPTION WHEN others THEN v_tenant_id := NULL; END;
    v_record_id := COALESCE(to_jsonb(NEW)->>'id', '');
  END IF;

  INSERT INTO audit_log
    (table_name, record_id, operation, old_row,  new_row,
     user_id,    agent_id,  session_id, tenant_id)
  VALUES
    (TG_TABLE_NAME,
     v_record_id,
     TG_OP,
     CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE audit_redact(to_jsonb(OLD)) END,
     CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE audit_redact(to_jsonb(NEW)) END,
     v_user_id,
     v_agent_id,
     v_session_id,
     v_tenant_id);

  RETURN COALESCE(NEW, OLD);
END;
$$;
REVOKE ALL ON FUNCTION audit_trigger_fn() FROM PUBLIC;

-- ── 3. Helper procedure: attach_audit(p_table regclass) ────────────────────
-- One-liner to add the audit trigger to any regulated table.
-- Usage: CALL attach_audit('tenants'::regclass);
-- Idempotent: drops existing trigger before creating.

CREATE OR REPLACE PROCEDURE attach_audit(p_table regclass)
LANGUAGE plpgsql AS $$
DECLARE
  v_trigger_name text;
BEGIN
  -- Build trigger name: audit_<table> (replace schema dots with underscore)
  v_trigger_name := 'audit_' || replace(p_table::text, '.', '_');

  -- Idempotent: drop if exists, then recreate
  EXECUTE format(
    'DROP TRIGGER IF EXISTS %I ON %s',
    v_trigger_name, p_table
  );

  EXECUTE format(
    'CREATE TRIGGER %I '
    'AFTER INSERT OR UPDATE OR DELETE ON %s '
    'FOR EACH ROW EXECUTE FUNCTION audit_trigger_fn()',
    v_trigger_name, p_table
  );

  RAISE NOTICE 'audit trigger "%" attached to table %', v_trigger_name, p_table;
END;
$$;

-- ── 4. AC-11: Attach audit trigger to the 5 regulated tables ───────────────
-- These CALL statements require the tables to exist (run after table migrations).
-- In pm-workspace they serve as documentation; apply in Savia Enterprise repo.

CALL attach_audit('tenants'::regclass);
CALL attach_audit('projects'::regclass);
CALL attach_audit('billing_invoices'::regclass);
CALL attach_audit('agent_sessions'::regclass);
CALL attach_audit('api_keys'::regclass);

COMMIT;
