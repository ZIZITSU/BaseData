-- Development seed: emergency contacts for IUT (S4-03), so the directory
-- has something to show. The numbers are made up. Development only. Safe
-- to run more than once (it adds nothing if IUT already has contacts).

BEGIN;

INSERT INTO emergency_contact (institution_id, department_id, display_name, designation, phone, alt_phone,
                               duty_hours, is_primary)
SELECT i.institution_id, d.department_id, c.display_name, c.designation, c.phone, c.alt_phone, c.duty_hours::jsonb,
       c.is_primary
FROM institution i
CROSS JOIN (VALUES
  (NULL,                         'Campus security',     'Main gate control room', '+8801700000001', NULL,             '"24/7"', false),
  (NULL,                         'Medical centre',      'Duty doctor',            '+8801700000002', '+8801700000003', '"24/7"', false),
  ('Facilities and Maintenance', 'Rafiq Hasan',         'Duty electrician',       '+8801700000011', NULL,
   '[{"day": 0, "start": "08:00", "end": "17:00"}, {"day": 1, "start": "08:00", "end": "17:00"},
     {"day": 2, "start": "08:00", "end": "17:00"}, {"day": 3, "start": "08:00", "end": "17:00"},
     {"day": 4, "start": "08:00", "end": "17:00"}]', true),
  ('Facilities and Maintenance', 'Night maintenance desk', 'Night shift',         '+8801700000012', NULL,
   '[{"day": 0, "start": "17:00", "end": "24:00"}, {"day": 1, "start": "00:00", "end": "08:00"}]', false),
  ('Provost Office',             'Provost duty officer', 'Residential halls',     '+8801700000021', NULL,             '"24/7"', true)
) AS c (department, display_name, designation, phone, alt_phone, duty_hours, is_primary)
LEFT JOIN department d ON d.institution_id = i.institution_id AND d.name = c.department
WHERE i.short_code = 'IUT'
  AND NOT EXISTS (SELECT 1 FROM emergency_contact e WHERE e.institution_id = i.institution_id);

COMMIT;
