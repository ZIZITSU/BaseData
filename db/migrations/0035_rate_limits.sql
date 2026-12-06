-- Rate limits (TH-03; NFR-SEC-06): sign-in, sign-up, email codes, password
-- links and the public receipt check per client address; comments per
-- author. Complaint filing (10 in 24 hours, FR-SUB-13) and code resends
-- (FR-AUTH-03) were already limited in their own routines.
--
-- The limits live here, not in the API: check_rate_limit holds the table of
-- limits, and the API only names the bucket and the client address.


-- rate_limit: one fixed window per bucket and client address. UNLOGGED: a
-- counter, not a record; after a crash the counts start again from zero,
-- which is acceptable. Not a tenant table: these requests come before
-- anyone has signed in.
CREATE UNLOGGED TABLE rate_limit (
  bucket       text        NOT NULL,
  client_key   text        NOT NULL,
  window_start timestamptz NOT NULL,
  hits         integer     NOT NULL,
  CONSTRAINT pk_rate_limit PRIMARY KEY (bucket, client_key)
);

-- check_rate_limit: count one request; raise 54000 (HTTP 429) past the
-- bucket's limit. The API commits the count before it goes on, so failed
-- attempts count too. SECURITY DEFINER: the API role has no rights on the
-- table.
CREATE FUNCTION check_rate_limit(p_bucket text, p_client_key text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_limit  integer;
  v_window interval;
  v_hits   integer;
BEGIN
  SELECT l.max_hits, l.per INTO v_limit, v_window
  FROM (VALUES ('sign_in',        10, interval '1 minute'),    -- NFR-SEC-06's example
               ('sign_up',        10, interval '1 hour'),
               ('email_code',     10, interval '1 minute'),    -- verify a code, ask for a new one
               ('password_link',   5, interval '15 minutes'),  -- forgot password, set password
               ('receipt_check',  30, interval '1 minute')) l (bucket, max_hits, per)
  WHERE l.bucket = p_bucket;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Unknown rate limit bucket %', p_bucket;  -- a bug in the caller: HTTP 500
  END IF;

  INSERT INTO rate_limit AS r (bucket, client_key, window_start, hits)
  VALUES (p_bucket, p_client_key, now(), 1)
  ON CONFLICT (bucket, client_key) DO UPDATE
    SET hits         = CASE WHEN r.window_start <= now() - v_window THEN 1 ELSE r.hits + 1 END,
        window_start = CASE WHEN r.window_start <= now() - v_window THEN now() ELSE r.window_start END
  RETURNING hits INTO v_hits;

  IF v_hits > v_limit THEN
    RAISE EXCEPTION 'Too many attempts. Please wait a few minutes and try again' USING ERRCODE = '54000';
  END IF;
END;
$$;
REVOKE EXECUTE ON FUNCTION check_rate_limit(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION check_rate_limit(text, text) TO clearissue_app;


-- trg_comment_rate_limit: at most 20 comments in 10 minutes per author, on
-- every thread (messages, internal notes, amendments, public comments).
CREATE FUNCTION comment_rate_limit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT count(*) FROM comment
      WHERE author_id = NEW.author_id AND created_at > now() - interval '10 minutes') >= 20 THEN
    RAISE EXCEPTION 'You have posted a lot in the last few minutes. Please wait a little and try again'
      USING ERRCODE = '54000';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE EXECUTE ON FUNCTION comment_rate_limit() FROM PUBLIC;

CREATE TRIGGER trg_comment_rate_limit BEFORE INSERT ON comment
  FOR EACH ROW EXECUTE FUNCTION comment_rate_limit();
