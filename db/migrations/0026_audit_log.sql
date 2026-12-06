-- Tamper-evident action log (S3-03; FR-AUD-01..08, UC-09).
--
--   trg_log_hash    every new entry is chained to the institution's previous
--                   one: entry_hash = SHA-256(prev_hash || canonical entry).
--   trg_log_locked  no role may change or delete an entry (FR-AUD-02).
--   verify_log_chain / check_log_chain  recompute the chain, daily from
--                   run_timers and on demand by the Institution Admin; each
--                   check is kept in log_chain_check with the head hash
--                   (FR-AUD-04/05).
--   complaint_timeline  the log of one complaint, filtered for the viewer
--                   (FR-AUD-08).
--   verify_receipt  the public receipt check (FR-AUD-06, UC-09).
--
-- Every routine already writes its own log entry with log_action, so no
-- generic trg_audit on the domain tables is needed (it would log twice).


-- log_entry_hash: the hash of one entry given the previous hash. The
-- canonical entry is a jsonb object (jsonb sorts its keys, so the text is
-- always the same) with the time in UTC to the microsecond.
CREATE FUNCTION log_entry_hash(p_prev_hash text, p_entry action_log) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT encode(digest(p_prev_hash || jsonb_build_object(
      'log_id',         p_entry.log_id,
      'institution_id', p_entry.institution_id,
      'complaint_id',   p_entry.complaint_id,
      'actor_id',       p_entry.actor_id,
      'actor_role',     p_entry.actor_role,
      'action_type',    p_entry.action_type,
      'prev_status',    p_entry.prev_status,
      'new_status',     p_entry.new_status,
      'details',        p_entry.details,
      'created_at',     to_char(p_entry.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    )::text, 'sha256'), 'hex')
$$;

-- The first entry of an institution chains to 64 zeros.
CREATE FUNCTION log_genesis_hash() RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT repeat('0', 64) $$;


-- Chain the entries written before this migration, institution by
-- institution, in log_id order.
DO $$
DECLARE
  v_entry action_log;
  v_prev  text;
  v_inst  bigint := NULL;
BEGIN
  FOR v_entry IN SELECT * FROM action_log ORDER BY institution_id, log_id LOOP
    IF v_inst IS DISTINCT FROM v_entry.institution_id THEN
      v_inst := v_entry.institution_id;
      v_prev := log_genesis_hash();
    END IF;
    UPDATE action_log SET prev_hash = v_prev, entry_hash = log_entry_hash(v_prev, v_entry)
    WHERE log_id = v_entry.log_id;
    v_prev := log_entry_hash(v_prev, v_entry);
  END LOOP;
END;
$$;

ALTER TABLE action_log
  ALTER COLUMN prev_hash SET NOT NULL,
  ALTER COLUMN entry_hash SET NOT NULL;


-- trg_log_hash: chain each new entry (FR-AUD-03). An advisory lock per
-- institution makes concurrent writers take turns, and log_id is drawn only
-- once the lock is held, so log_id order is always chain order. SECURITY
-- DEFINER: the writer may not be allowed to read the previous entry (a
-- complainant reads only the log of their own complaints).
CREATE FUNCTION log_hash() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('action_log'), NEW.institution_id::integer);
  NEW.log_id := nextval(pg_get_serial_sequence('action_log', 'log_id'));
  NEW.prev_hash := coalesce(
    (SELECT entry_hash FROM action_log WHERE institution_id = NEW.institution_id
     ORDER BY log_id DESC LIMIT 1),
    log_genesis_hash());
  NEW.entry_hash := log_entry_hash(NEW.prev_hash, NEW);
  RETURN NEW;
END;
$$;
REVOKE EXECUTE ON FUNCTION log_hash() FROM PUBLIC;

CREATE TRIGGER trg_log_hash BEFORE INSERT ON action_log
  FOR EACH ROW EXECUTE FUNCTION log_hash();


-- trg_log_locked: the log is append-only for every role, the owner included
-- (FR-AUD-02). The API role has no UPDATE or DELETE grant either.
CREATE FUNCTION log_locked() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'The action log cannot be changed or deleted' USING ERRCODE = '42501';
END;
$$;

CREATE TRIGGER trg_log_locked BEFORE UPDATE OR DELETE ON action_log
  FOR EACH ROW EXECUTE FUNCTION log_locked();
CREATE TRIGGER trg_log_locked_truncate BEFORE TRUNCATE ON action_log
  FOR EACH STATEMENT EXECUTE FUNCTION log_locked();


-- verify_log_chain: the first entry of the institution's chain that does
-- not match, or NULL when the whole chain is intact (FR-AUD-04). Walks the
-- chain in log_id order with a cursor, recomputing every hash.
CREATE FUNCTION verify_log_chain(p_institution_id bigint) RETURNS bigint
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_entry action_log;
  v_prev  text := log_genesis_hash();
  c_log CURSOR FOR SELECT * FROM action_log WHERE institution_id = p_institution_id ORDER BY log_id;
BEGIN
  OPEN c_log;
  LOOP
    FETCH c_log INTO v_entry;
    EXIT WHEN NOT FOUND;
    IF v_entry.prev_hash <> v_prev OR v_entry.entry_hash <> log_entry_hash(v_prev, v_entry) THEN
      CLOSE c_log;
      RETURN v_entry.log_id;
    END IF;
    v_prev := v_entry.entry_hash;
  END LOOP;
  CLOSE c_log;
  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION verify_log_chain(bigint) FROM PUBLIC;


-- log_chain_check: one row per verification, with the chain head at that
-- moment (FR-AUD-05: the Admin can copy the daily head hash elsewhere).
-- Append-only like the log: rows are written only by the definer routines.
CREATE TABLE log_chain_check (
  check_id       bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint      NOT NULL REFERENCES institution (institution_id),
  checked_at     timestamptz NOT NULL DEFAULT now(),
  -- The last entry checked and its hash; NULL while the log is empty.
  head_log_id    bigint,
  head_hash      char(64),
  -- The first entry that does not match; NULL when the chain is intact.
  broken_log_id  bigint,

  CONSTRAINT ck_log_chain_check_head CHECK ((head_log_id IS NULL) = (head_hash IS NULL))
);

GRANT SELECT ON log_chain_check TO clearissue_app;
ALTER TABLE log_chain_check ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_log_chain_check_read ON log_chain_check FOR SELECT
  USING (institution_id = app_institution_id() AND app_role() = 'INSTITUTION_ADMIN');


-- record_chain_check: verify one institution's chain and keep the result.
CREATE FUNCTION record_chain_check(p_institution_id bigint) RETURNS log_chain_check
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_check log_chain_check;
BEGIN
  INSERT INTO log_chain_check (institution_id, head_log_id, head_hash, broken_log_id)
  SELECT p_institution_id, head.log_id, head.entry_hash, verify_log_chain(p_institution_id)
  FROM (SELECT NULL) AS one
  LEFT JOIN LATERAL (SELECT log_id, entry_hash FROM action_log WHERE institution_id = p_institution_id
                     ORDER BY log_id DESC LIMIT 1) AS head ON true
  RETURNING * INTO v_check;
  RETURN v_check;
END;
$$;
REVOKE EXECUTE ON FUNCTION record_chain_check(bigint) FROM PUBLIC;

-- check_log_chain: the Institution Admin verifies on demand (FR-AUD-04).
CREATE FUNCTION check_log_chain() RETURNS log_chain_check
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');
  RETURN record_chain_check(app_institution_id());
END;
$$;
REVOKE EXECUTE ON FUNCTION check_log_chain() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION check_log_chain() TO clearissue_app;

-- check_log_chains_daily: every active institution not checked in the last
-- 24 hours (FR-AUD-04, "daily"). Called by run_timers every minute; only
-- one check a day per institution does any work.
CREATE PROCEDURE check_log_chains_daily()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_inst bigint;
BEGIN
  FOR v_inst IN
    SELECT i.institution_id FROM institution i
    WHERE NOT EXISTS (SELECT 1 FROM log_chain_check k WHERE k.institution_id = i.institution_id
                        AND k.checked_at > now() - interval '24 hours')
  LOOP
    PERFORM record_chain_check(v_inst);
  END LOOP;
END;
$$;
REVOKE EXECUTE ON PROCEDURE check_log_chains_daily() FROM PUBLIC;

CREATE OR REPLACE PROCEDURE run_timers()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  CALL release_expired_claims();
  CALL close_resolved_complaints();
  CALL escalate_overdue();
  CALL check_log_chains_daily();
END;
$$;


-- complaint_timeline: the history of one complaint from the log, for
-- whoever may see the complaint (FR-AUD-08). What the viewer sees:
--   Complainant: what happened to their complaint, without staff-only steps
--     (claims, SLA alerts, priority changes, internal notes) and without the
--     details object, which can hold internal notes.
--   Staff: every entry with its details. Management and Workers do not see
--     an anonymous complainant's name (BR-07).
-- Edits (revisions) and moderation (HIDDEN) are entries of their own, so they
-- show as such.
CREATE FUNCTION complaint_timeline(p_complaint_id bigint)
RETURNS TABLE (log_id bigint, created_at timestamptz, action_type action_type,
               prev_status complaint_status, new_status complaint_status,
               actor_role user_role, actor_name varchar, details jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_complainant boolean := app_role() = 'COMPLAINANT';
  v_anonymous   boolean;
  v_owner       bigint;
BEGIN
  IF NOT can_access_complaint(p_complaint_id) THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  SELECT c.is_anonymous, c.complainant_id INTO v_anonymous, v_owner
  FROM complaint c WHERE c.complaint_id = p_complaint_id;

  RETURN QUERY
  SELECT l.log_id, l.created_at, l.action_type, l.prev_status, l.new_status, l.actor_role,
         CASE WHEN l.actor_id = v_owner AND v_anonymous AND app_role() IN ('MANAGEMENT', 'WORKER')
              THEN NULL ELSE u.full_name END,
         CASE WHEN v_complainant THEN '{}'::jsonb ELSE l.details END
  FROM action_log l
  LEFT JOIN app_user u ON u.user_id = l.actor_id
  LEFT JOIN comment m ON m.comment_id = (l.details ->> 'comment_id')::bigint
  WHERE l.complaint_id = p_complaint_id
    AND NOT (v_complainant AND (
          l.action_type IN ('CLAIMED', 'SLA_WARNING', 'ESCALATED', 'PRIORITY_CHANGED', 'ACCESS_DENIED', 'BREAK_GLASS')
          OR (l.action_type = 'COMMENTED' AND m.thread = 'INTERNAL')))
  ORDER BY l.log_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION complaint_timeline(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION complaint_timeline(bigint) TO clearissue_app;


-- verify_receipt: anyone holding a receipt (complaint ID and receipt hash)
-- checks that the original submission is unchanged (FR-AUD-06, UC-09). The
-- hash is recomputed from revision 1 exactly as submit_complaint made it.
-- An unknown ID or a wrong hash is 'not found' (P0002), so nothing leaks;
-- a matching receipt whose stored original no longer matches is a breach of
-- integrity and returns false. No complaint content is returned.
CREATE FUNCTION verify_receipt(p_public_ref text, p_receipt_hash text,
                               OUT is_unchanged boolean, OUT submitted_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_original complaint_revision;
BEGIN
  SELECT r.* INTO v_original
  FROM complaint c
  JOIN complaint_revision r ON r.complaint_id = c.complaint_id AND r.revision_no = 1
  WHERE c.public_ref = upper(btrim(p_public_ref)) AND c.receipt_hash = lower(btrim(p_receipt_hash));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No complaint matches this receipt' USING ERRCODE = 'P0002';
  END IF;

  submitted_at := v_original.edited_at;
  is_unchanged := lower(btrim(p_receipt_hash)) = encode(digest(jsonb_build_object(
      'public_ref',   upper(btrim(p_public_ref)),
      'title',        v_original.title,
      'description',  v_original.description,
      'category_id',  v_original.category_id,
      'location',     v_original.location,
      'submitted_at', to_char(v_original.edited_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    )::text, 'sha256'), 'hex');
END;
$$;
REVOKE EXECUTE ON FUNCTION verify_receipt(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION verify_receipt(text, text) TO clearissue_app;
