-- 0013: sign-up, email verification, sign-in, sessions and emailed links
-- (S1-02, S1-03; FR-AUTH-01..07/12, FR-PRV-07, NFR-SEC-04).
--
-- These routines run before anyone is signed in, or touch the auth tables
-- the API role cannot read, so they are SECURITY DEFINER: they run with the
-- owner's rights. Each has a fixed search_path, returns only what the caller
-- needs, and is executable by clearissue_app only.
--
-- Password hashing (Argon2id) happens in the API, which is the only place
-- the plain password exists; the database stores and compares nothing secret
-- in clear text.
--
-- Error codes the API maps to HTTP (backend/app/errors.py):
--   22023 invalid input -> 422, COLUMN names the form field
--   28000 cannot sign in -> 401, HINT carries a code for the UI
--   54000 too many requests -> 429


-- start_request: called by the API at the start of every signed-in request.
-- Checks the session token and stores the user in transaction-local
-- settings, which app_user_id(), app_institution_id(), app_role() and the
-- row-level security policies read. Returns no row if the session is not
-- valid: unknown, signed out, expired, idle too long (staff, 30 minutes),
-- or the account or its institution is no longer active.
CREATE FUNCTION start_request(p_token_hash text)
RETURNS TABLE (user_id bigint, institution_id bigint, role user_role,
               username varchar, full_name varchar, email citext)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
DECLARE
  v_session user_session%ROWTYPE;
  v_user    app_user%ROWTYPE;
BEGIN
  SELECT s.* INTO v_session
  FROM user_session s
  WHERE s.token_hash = p_token_hash AND s.revoked_at IS NULL AND s.expires_at > now();
  IF NOT FOUND THEN
    RETURN;
  END IF;

  SELECT u.* INTO v_user FROM app_user u WHERE u.user_id = v_session.user_id;
  IF v_user.status <> 'ACTIVE'
     OR EXISTS (SELECT 1 FROM institution i
                WHERE i.institution_id = v_user.institution_id AND i.status <> 'ACTIVE') THEN
    RETURN;
  END IF;
  -- NFR-SEC-04: staff sessions expire after 30 minutes idle.
  IF v_user.role <> 'COMPLAINANT' AND v_session.last_seen_at < now() - interval '30 minutes' THEN
    RETURN;
  END IF;

  UPDATE user_session s SET last_seen_at = now() WHERE s.session_id = v_session.session_id;

  PERFORM set_config('app.user_id', v_user.user_id::text, true);
  PERFORM set_config('app.institution_id', coalesce(v_user.institution_id::text, ''), true);
  PERFORM set_config('app.role', v_user.role::text, true);

  RETURN QUERY SELECT v_user.user_id, v_user.institution_id, v_user.role,
                      v_user.username, v_user.full_name, v_user.email;
END;
$$;


-- list_institutions: the institution selector on the sign-up form.
CREATE FUNCTION list_institutions()
RETURNS TABLE (institution_id bigint, name varchar, short_code varchar)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT i.institution_id, i.name, i.short_code
  FROM institution i
  WHERE i.status = 'ACTIVE'
  ORDER BY i.name
$$;


-- register_complainant: self-registration (FR-AUTH-01/02, FR-PRV-07).
-- Only complainants register themselves; staff are invited (FR-AUTH-07).
-- The account stays PENDING_VERIFICATION until the email code is entered.
-- Raises 22023 for an unknown institution, missing privacy consent, a bad
-- email or an email outside the institution's domains. Duplicate email or
-- username fail on uq_app_user_email / uq_app_user_username.
CREATE FUNCTION register_complainant(
  p_institution_id   bigint,
  p_username         text,
  p_full_name        text,
  p_email            text,
  p_password_hash    text,
  p_privacy_accepted boolean
) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_institution_name varchar;
  v_email            text := btrim(p_email);
  v_user_id          bigint;
BEGIN
  SELECT i.name INTO v_institution_name
  FROM institution i
  WHERE i.institution_id = p_institution_id AND i.status = 'ACTIVE';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Please select your institution' USING ERRCODE = '22023', COLUMN = 'institution_id';
  END IF;

  IF p_privacy_accepted IS NOT TRUE THEN
    RAISE EXCEPTION 'Please accept the privacy policy to continue'
      USING ERRCODE = '22023', COLUMN = 'privacy_accepted';
  END IF;

  IF v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
    RAISE EXCEPTION 'Please enter a valid email address' USING ERRCODE = '22023', COLUMN = 'email';
  END IF;

  -- FR-AUTH-02: the email domain must be one of the institution's domains.
  IF NOT EXISTS (SELECT 1 FROM institution_domain d
                 WHERE d.institution_id = p_institution_id
                   AND d.domain = split_part(v_email, '@', 2)::citext) THEN
    RAISE EXCEPTION 'Use your % email address', v_institution_name
      USING ERRCODE = '22023', COLUMN = 'email';
  END IF;

  INSERT INTO app_user (institution_id, username, full_name, email, password_hash,
                        role, status, privacy_accepted_at)
  VALUES (p_institution_id, lower(btrim(p_username)),
          -- SRS 6.2.2: full name trimmed and whitespace-normalised.
          regexp_replace(btrim(p_full_name), '\s+', ' ', 'g'),
          v_email, p_password_hash, 'COMPLAINANT', 'PENDING_VERIFICATION', now())
  RETURNING user_id INTO v_user_id;

  RETURN v_user_id;
END;
$$;


-- issue_email_otp: a new 6-digit code for an account waiting for email
-- verification (FR-AUTH-03). Returns the code for the API to email, or NULL
-- when there is no such account (the API answers the same either way, so
-- the endpoint does not reveal which emails exist). A new code ends the
-- previous one. Raises 54000 when asked again within 60 seconds or more
-- than 5 times in an hour.
CREATE FUNCTION issue_email_otp(p_email text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_user_id bigint;
  v_last    timestamptz;
  v_recent  integer;
  v_code    text;
BEGIN
  SELECT u.user_id INTO v_user_id
  FROM app_user u
  WHERE u.email = btrim(p_email)::citext
    AND u.status = 'PENDING_VERIFICATION'
    AND u.password_hash IS NOT NULL;   -- invited staff verify through their link instead
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT max(o.created_at), count(*) FILTER (WHERE o.created_at > now() - interval '1 hour')
  INTO v_last, v_recent
  FROM email_otp o
  WHERE o.user_id = v_user_id;

  IF v_last > now() - interval '60 seconds' THEN
    RAISE EXCEPTION 'Please wait a minute before asking for a new code' USING ERRCODE = '54000';
  END IF;
  IF v_recent >= 5 THEN
    RAISE EXCEPTION 'Too many codes requested. Please try again in an hour' USING ERRCODE = '54000';
  END IF;

  -- End any earlier code: only the newest one works.
  UPDATE email_otp o SET used_at = now() WHERE o.user_id = v_user_id AND o.used_at IS NULL;

  -- Uniform random 6-digit code from 4 random bytes.
  v_code := lpad(((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text,
                 6, '0');

  INSERT INTO email_otp (user_id, code_hash, expires_at)
  VALUES (v_user_id, encode(digest(v_code || ':' || v_user_id, 'sha256'), 'hex'),
          now() + interval '10 minutes');

  RETURN v_code;
END;
$$;


-- verify_email_otp: checks a code (FR-AUTH-03). On success the account
-- becomes ACTIVE and the user id is returned. Otherwise returns NULL, and a
-- wrong code uses up one of the 5 attempts. (It returns NULL rather than
-- raising, because raising would roll back the attempt counter.)
CREATE FUNCTION verify_email_otp(p_email text, p_code text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_user_id bigint;
  v_otp     email_otp%ROWTYPE;
BEGIN
  SELECT u.user_id INTO v_user_id
  FROM app_user u
  WHERE u.email = btrim(p_email)::citext AND u.status = 'PENDING_VERIFICATION';
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT o.* INTO v_otp
  FROM email_otp o
  WHERE o.user_id = v_user_id AND o.used_at IS NULL
  ORDER BY o.created_at DESC
  LIMIT 1
  FOR UPDATE;
  IF NOT FOUND OR v_otp.expires_at <= now() OR v_otp.attempts >= 5 THEN
    RETURN NULL;
  END IF;

  IF v_otp.code_hash <> encode(digest(btrim(p_code) || ':' || v_user_id, 'sha256'), 'hex') THEN
    UPDATE email_otp o SET attempts = o.attempts + 1 WHERE o.otp_id = v_otp.otp_id;
    RETURN NULL;
  END IF;

  UPDATE email_otp o SET used_at = now() WHERE o.otp_id = v_otp.otp_id;
  UPDATE app_user u
  SET status = 'ACTIVE', email_verified_at = now()
  WHERE u.user_id = v_user_id;
  RETURN v_user_id;
END;
$$;


-- find_sign_in_account: the account for an email or username (FR-AUTH-04),
-- with the password hash for the API to check. A username is unique only
-- within an institution, so a username shared by several institutions
-- finds nothing (the user signs in with their email instead).
CREATE FUNCTION find_sign_in_account(p_identifier text)
RETURNS TABLE (user_id bigint, password_hash varchar, email citext, full_name varchar)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
BEGIN
  IF position('@' IN p_identifier) > 0 THEN
    RETURN QUERY
      SELECT u.user_id, u.password_hash, u.email, u.full_name
      FROM app_user u
      WHERE u.email = btrim(p_identifier)::citext;
  ELSE
    RETURN QUERY
      SELECT u.user_id, u.password_hash, u.email, u.full_name
      FROM app_user u
      WHERE u.username = lower(btrim(p_identifier))
        AND (SELECT count(*) FROM app_user x WHERE x.username = lower(btrim(p_identifier))) = 1;
  END IF;
END;
$$;


-- record_failed_sign_in: a wrong password (FR-AUTH-05). The 5th failure in
-- a row locks the account for 15 minutes. Returns 'FAILED', 'LOCKED_NOW'
-- (the API then emails the owner) or 'LOCKED' (already locked; nothing
-- changes, so attempts during a lock do not extend it).
CREATE FUNCTION record_failed_sign_in(p_user_id bigint) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_user   app_user%ROWTYPE;
  v_result text;
BEGIN
  SELECT u.* INTO v_user FROM app_user u WHERE u.user_id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'user % not found', p_user_id USING ERRCODE = 'P0002';
  END IF;
  IF v_user.locked_until > now() THEN
    RETURN 'LOCKED';
  END IF;

  IF v_user.failed_sign_in_count + 1 >= 5 THEN
    UPDATE app_user u
    SET failed_sign_in_count = 0, locked_until = now() + interval '15 minutes'
    WHERE u.user_id = p_user_id;
    v_result := 'LOCKED_NOW';
  ELSE
    UPDATE app_user u
    SET failed_sign_in_count = u.failed_sign_in_count + 1
    WHERE u.user_id = p_user_id;
    v_result := 'FAILED';
  END IF;

  -- NFR-SEC-09: failed sign-ins are security events.
  IF v_user.institution_id IS NOT NULL THEN
    INSERT INTO action_log (institution_id, actor_id, actor_role, action_type, details)
    VALUES (v_user.institution_id, v_user.user_id, v_user.role, 'SIGN_IN',
            jsonb_build_object('success', false, 'locked', v_result = 'LOCKED_NOW'));
  END IF;
  RETURN v_result;
END;
$$;


-- create_session: signs a user in after the API has checked the password.
-- Raises 28000, with a HINT code for the UI, when the account cannot sign
-- in. Session length (NFR-SEC-04): complainants 24 hours, or 7 days with
-- "remember me"; staff 12 hours, and 30 minutes idle (start_request).
CREATE FUNCTION create_session(p_user_id bigint, p_token_hash text, p_remember boolean)
RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_user    app_user%ROWTYPE;
  v_expires timestamptz;
BEGIN
  SELECT u.* INTO v_user FROM app_user u WHERE u.user_id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'user % not found', p_user_id USING ERRCODE = 'P0002';
  END IF;

  IF v_user.locked_until > now() THEN
    RAISE EXCEPTION 'This account is locked after 5 failed sign-ins. Try again in 15 minutes'
      USING ERRCODE = '28000', HINT = 'LOCKED';
  ELSIF v_user.status = 'PENDING_VERIFICATION' THEN
    RAISE EXCEPTION 'Please verify your email address first'
      USING ERRCODE = '28000', HINT = 'VERIFY_EMAIL';
  ELSIF v_user.status <> 'ACTIVE' THEN
    RAISE EXCEPTION 'This account is not active. Please contact your institution''s administrator'
      USING ERRCODE = '28000', HINT = 'INACTIVE';
  ELSIF EXISTS (SELECT 1 FROM institution i
                WHERE i.institution_id = v_user.institution_id AND i.status <> 'ACTIVE') THEN
    -- FR-TEN-02: users of a suspended institution cannot sign in.
    RAISE EXCEPTION 'Your institution''s access to ClearIssue is suspended'
      USING ERRCODE = '28000', HINT = 'INSTITUTION_SUSPENDED';
  END IF;

  v_expires := now() + CASE
    WHEN v_user.role <> 'COMPLAINANT' THEN interval '12 hours'
    WHEN p_remember THEN interval '7 days'
    ELSE interval '24 hours'
  END;

  UPDATE app_user u SET failed_sign_in_count = 0, locked_until = NULL WHERE u.user_id = p_user_id;
  INSERT INTO user_session (user_id, token_hash, expires_at)
  VALUES (p_user_id, p_token_hash, v_expires);

  IF v_user.institution_id IS NOT NULL THEN
    INSERT INTO action_log (institution_id, actor_id, actor_role, action_type, details)
    VALUES (v_user.institution_id, v_user.user_id, v_user.role, 'SIGN_IN',
            jsonb_build_object('success', true));
  END IF;
  RETURN v_expires;
END;
$$;


-- end_session: sign out of this browser (FR-AUTH-12).
CREATE FUNCTION end_session(p_token_hash text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  UPDATE user_session s SET revoked_at = now()
  WHERE s.token_hash = p_token_hash AND s.revoked_at IS NULL
$$;


-- end_all_sessions: sign the signed-in user out of every device
-- (FR-AUTH-12). Returns how many sessions ended.
CREATE FUNCTION end_all_sessions() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_count integer;
BEGIN
  IF app_user_id() IS NULL THEN
    RAISE EXCEPTION 'Please sign in' USING ERRCODE = '28000';
  END IF;
  UPDATE user_session s SET revoked_at = now()
  WHERE s.user_id = app_user_id() AND s.revoked_at IS NULL AND s.expires_at > now();
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;


-- request_password_reset: stores a reset link token, valid 30 minutes
-- (FR-AUTH-06). Returns the name and email to send it to, or no row when
-- there is no usable account or 5 links were already sent this hour (the
-- API answers the same either way).
CREATE FUNCTION request_password_reset(p_email text, p_token_hash text)
RETURNS TABLE (full_name varchar, email citext)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
DECLARE
  v_user app_user%ROWTYPE;
BEGIN
  SELECT u.* INTO v_user FROM app_user u WHERE u.email = btrim(p_email)::citext;
  IF NOT FOUND OR v_user.status = 'DEACTIVATED' THEN
    RETURN;
  END IF;
  IF (SELECT count(*) FROM account_token t
      WHERE t.user_id = v_user.user_id AND t.purpose = 'PASSWORD_RESET'
        AND t.created_at > now() - interval '1 hour') >= 5 THEN
    RETURN;
  END IF;

  INSERT INTO account_token (user_id, purpose, token_hash, expires_at)
  VALUES (v_user.user_id, 'PASSWORD_RESET', p_token_hash, now() + interval '30 minutes');
  RETURN QUERY SELECT v_user.full_name, v_user.email;
END;
$$;


-- issue_invitation: stores an invitation link token, valid 7 days, for an
-- invited staff member who has not set a password yet (FR-TEN-07). Callable
-- by that institution's Admin, or by the Platform Operator for an
-- institution's first Admin (FR-TEN-01). A new invitation ends older ones.
CREATE FUNCTION issue_invitation(p_user_id bigint, p_token_hash text)
RETURNS TABLE (full_name varchar, email citext)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
DECLARE
  v_user app_user%ROWTYPE;
BEGIN
  SELECT u.* INTO v_user FROM app_user u WHERE u.user_id = p_user_id;
  IF NOT FOUND
     OR NOT ((app_role() = 'INSTITUTION_ADMIN' AND v_user.institution_id = app_institution_id())
             OR (app_role() = 'PLATFORM_OPERATOR' AND v_user.role = 'INSTITUTION_ADMIN')) THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
  IF v_user.status <> 'PENDING_VERIFICATION' OR v_user.password_hash IS NOT NULL THEN
    RAISE EXCEPTION 'This person has already accepted their invitation'
      USING ERRCODE = '55000';
  END IF;

  UPDATE account_token t SET used_at = now()
  WHERE t.user_id = p_user_id AND t.purpose = 'INVITATION' AND t.used_at IS NULL;
  INSERT INTO account_token (user_id, purpose, token_hash, expires_at)
  VALUES (p_user_id, 'INVITATION', p_token_hash, now() + interval '7 days');
  RETURN QUERY SELECT v_user.full_name, v_user.email;
END;
$$;


-- describe_account_token: who a still-valid emailed link is for, so the
-- "set your password" page can greet them. No row if the link is not valid.
CREATE FUNCTION describe_account_token(p_token_hash text)
RETURNS TABLE (purpose account_token_purpose, full_name varchar, email citext)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT t.purpose, u.full_name, u.email
  FROM account_token t
  JOIN app_user u ON u.user_id = t.user_id
  WHERE t.token_hash = p_token_hash
    AND t.used_at IS NULL AND t.expires_at > now()
    AND u.status <> 'DEACTIVATED'
$$;


-- redeem_account_token: sets a new password from an emailed link. The link
-- works once. An invited or unverified account becomes ACTIVE (following the
-- link proves the email address). Every existing session of the user ends
-- (FR-AUTH-06). Raises 22023 when the link is invalid, used or expired.
CREATE FUNCTION redeem_account_token(p_token_hash text, p_password_hash text)
RETURNS TABLE (user_id bigint, purpose account_token_purpose)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
DECLARE
  v_token account_token%ROWTYPE;
BEGIN
  SELECT t.* INTO v_token
  FROM account_token t
  JOIN app_user u ON u.user_id = t.user_id
  WHERE t.token_hash = p_token_hash
    AND t.used_at IS NULL AND t.expires_at > now()
    AND u.status <> 'DEACTIVATED'
  FOR UPDATE OF t;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This link is invalid or has expired' USING ERRCODE = '22023', COLUMN = 'token';
  END IF;

  -- The link and any other open link of the same kind stop working.
  UPDATE account_token t SET used_at = now()
  WHERE t.user_id = v_token.user_id AND t.purpose = v_token.purpose AND t.used_at IS NULL;

  UPDATE app_user u
  SET password_hash        = p_password_hash,
      status               = CASE WHEN u.status = 'PENDING_VERIFICATION' THEN 'ACTIVE' ELSE u.status END,
      email_verified_at    = coalesce(u.email_verified_at, now()),
      failed_sign_in_count = 0,
      locked_until         = NULL
  WHERE u.user_id = v_token.user_id;

  UPDATE user_session s SET revoked_at = now()
  WHERE s.user_id = v_token.user_id AND s.revoked_at IS NULL;

  RETURN QUERY SELECT v_token.user_id, v_token.purpose;
END;
$$;


-- Only the API role may call these.
REVOKE EXECUTE ON FUNCTION
  start_request(text), list_institutions(),
  register_complainant(bigint, text, text, text, text, boolean),
  issue_email_otp(text), verify_email_otp(text, text), find_sign_in_account(text),
  record_failed_sign_in(bigint), create_session(bigint, text, boolean),
  end_session(text), end_all_sessions(), request_password_reset(text, text),
  issue_invitation(bigint, text), describe_account_token(text),
  redeem_account_token(text, text)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  start_request(text), list_institutions(),
  register_complainant(bigint, text, text, text, text, boolean),
  issue_email_otp(text), verify_email_otp(text, text), find_sign_in_account(text),
  record_failed_sign_in(bigint), create_session(bigint, text, boolean),
  end_session(text), end_all_sessions(), request_password_reset(text, text),
  issue_invitation(bigint, text), describe_account_token(text),
  redeem_account_token(text, text)
TO clearissue_app;
