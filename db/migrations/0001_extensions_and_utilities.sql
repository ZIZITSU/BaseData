-- 0001: extensions and shared helpers used by every later migration.
-- Backlog: S0-02. See docs/database.md.

-- pgcrypto: digest() for SHA-256 receipt and log hashes (FR-AUD-03, FR-SUB-08).
CREATE EXTENSION IF NOT EXISTS pgcrypto;
-- citext: case-insensitive emails and domains.
CREATE EXTENSION IF NOT EXISTS citext;

-- Keeps updated_at current on every UPDATE. Attached per table with:
--   CREATE TRIGGER trg_<table>_updated_at BEFORE UPDATE ON <table>
--     FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE FUNCTION set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;
