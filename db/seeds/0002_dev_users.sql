-- Development seed: one active account per role, so every screen can be
-- tried without signing up. Every account has the password  Dev-pass-2026
-- (the hash below is Argon2id, made by app.security.hash_password).
-- The emails are fake; in development all mail goes to Mailpit anyway.
-- Development only. Safe to run more than once.

BEGIN;

INSERT INTO app_user (institution_id, department_id, username, full_name, email, role, status,
                      password_hash, is_sensitive_reviewer, email_verified_at, privacy_accepted_at)
SELECT CASE WHEN u.role = 'PLATFORM_OPERATOR' THEN NULL ELSE i.institution_id END,
       d.department_id, u.username, u.full_name, u.email, u.role::user_role, 'ACTIVE',
       '$argon2id$v=19$m=65536,t=3,p=4$yYSIkSdz6U5d8nlE37+9Yg$fCl254ZAsCMvWdNkSUgZm6tmS2QVbbIAz4ToBK6u4Go',
       u.role = 'AUTHORITY', now(), now()
FROM institution i
CROSS JOIN (VALUES
  ('operator',    'Platform Operator', 'operator@clearissue.dev',     'PLATFORM_OPERATOR', NULL),
  ('admin',       'Iut Admin',         'dev.admin@iut-dhaka.edu',     'INSTITUTION_ADMIN', NULL),
  ('authority',   'Complaint Officer', 'dev.authority@iut-dhaka.edu', 'AUTHORITY',         NULL),
  ('facilities',  'Facilities Head',   'dev.manager@iut-dhaka.edu',   'MANAGEMENT',        'Facilities and Maintenance'),
  ('electrician', 'Rahim Electrician', 'dev.worker@iut-dhaka.edu',    'WORKER',            'Facilities and Maintenance'),
  ('student',     'Nadia Student',     'dev.student@iut-dhaka.edu',   'COMPLAINANT',       NULL)
) AS u (username, full_name, email, role, department)
LEFT JOIN department d ON d.institution_id = i.institution_id AND d.name = u.department
WHERE i.short_code = 'IUT'
ON CONFLICT DO NOTHING;

-- The worker can fix electrical and plumbing problems.
INSERT INTO worker_skill (institution_id, user_id, category_id)
SELECT u.institution_id, u.user_id, c.category_id
FROM app_user u
JOIN category c ON c.institution_id = u.institution_id AND c.name IN ('Electrical', 'Plumbing')
WHERE u.username = 'electrician' AND u.institution_id IS NOT NULL
ON CONFLICT DO NOTHING;

COMMIT;
