-- Development seed: the IUT pilot institution with its departments, the
-- default categories (SRS 4.5) and the default SLA targets (SRS 4.4).
-- Safe to run more than once. Users are not seeded here: password hashes are
-- made by the API (Argon2id), so user seeding arrives with S1-02.

BEGIN;

INSERT INTO institution (name, short_code)
VALUES ('Islamic University of Technology', 'IUT')
ON CONFLICT (short_code) DO NOTHING;

INSERT INTO institution_domain (institution_id, domain)
SELECT institution_id, 'iut-dhaka.edu' FROM institution WHERE short_code = 'IUT'
ON CONFLICT DO NOTHING;

INSERT INTO department (institution_id, name, type)
SELECT i.institution_id, d.name, d.type::department_type
FROM institution i
CROSS JOIN (VALUES
  ('Department of CSE',             'ACADEMIC'),
  ('Department of EEE',             'ACADEMIC'),
  ('Department of MPE',             'ACADEMIC'),
  ('Department of CEE',             'ACADEMIC'),
  ('Department of BTM',             'ACADEMIC'),
  ('Office of the Registrar',       'ADMINISTRATIVE'),
  ('Facilities and Maintenance',    'ADMINISTRATIVE'),
  ('ICT Centre',                    'ADMINISTRATIVE'),
  ('Provost Office',                'ADMINISTRATIVE'),
  ('Office of Students'' Welfare',  'ADMINISTRATIVE'),
  ('Complaint Cell',                'ADMINISTRATIVE')
) AS d (name, type)
WHERE i.short_code = 'IUT'
ON CONFLICT (institution_id, name) DO NOTHING;

-- Top-level categories. Academic and Other have no default department: the
-- Complaint Authority chooses one at review.
INSERT INTO category (institution_id, name, description, is_sensitive, requires_site_visit, default_department_id)
SELECT i.institution_id, c.name, c.description, c.is_sensitive, c.site_visit, d.department_id
FROM institution i
CROSS JOIN (VALUES
  ('Academic',       'Course, exam, grading, class schedule, faculty conduct in class', false, false, NULL),
  ('Administrative', 'Registration, fees, certificates, ID cards, offices',            false, false, 'Office of the Registrar'),
  ('Facilities',     'Electrical, plumbing, HVAC, sanitation, furniture, IT, transport', false, true,  'Facilities and Maintenance'),
  ('Residential',    'Hall rooms, dining, hall security, utilities',                   false, true,  'Provost Office'),
  ('Harassment',     'Sexual harassment, bullying, threats',                           true,  false, 'Complaint Cell'),
  ('Ragging',        'Ragging incidents',                                              true,  false, 'Office of Students'' Welfare'),
  ('Misconduct',     'Indecent or inappropriate behaviour',                            true,  false, 'Office of Students'' Welfare'),
  ('Religious',      'Prayer facilities, religious discrimination',                    false, false, 'Office of Students'' Welfare'),
  ('Other',          'Anything not listed above',                                      false, false, NULL)
) AS c (name, description, is_sensitive, site_visit, department)
LEFT JOIN department d ON d.institution_id = i.institution_id AND d.name = c.department
WHERE i.short_code = 'IUT'
ON CONFLICT (institution_id, name) DO NOTHING;

-- Facilities sub-categories. IT Support goes to the ICT Centre.
INSERT INTO category (institution_id, parent_id, name, description, requires_site_visit, default_department_id)
SELECT i.institution_id, p.category_id, s.name, s.description, true, d.department_id
FROM institution i
JOIN category p ON p.institution_id = i.institution_id AND p.name = 'Facilities'
CROSS JOIN (VALUES
  ('Electrical',  'Lights, fans, sockets, power cuts',       'Facilities and Maintenance'),
  ('Plumbing',    'Leaks, taps, water supply',               'Facilities and Maintenance'),
  ('HVAC/Civil',  'Air conditioning, walls, doors, windows', 'Facilities and Maintenance'),
  ('Sanitation',  'Toilets, cleaning, waste',                'Facilities and Maintenance'),
  ('Furniture',   'Desks, chairs, boards',                   'Facilities and Maintenance'),
  ('IT Support',  'Wi-Fi, lab computers, projectors',        'ICT Centre'),
  ('Transport',   'Buses, schedules, drivers',               'Facilities and Maintenance')
) AS s (name, description, department)
JOIN department d ON d.institution_id = i.institution_id AND d.name = s.department
WHERE i.short_code = 'IUT'
ON CONFLICT (institution_id, name) DO NOTHING;

-- Default SLA targets (SRS Table 20), for every category. A business day is
-- one 8-hour working day (09:00-17:00), so 3 business days = 24 hours.
INSERT INTO sla_policy (institution_id, category_id, priority, review_hours, resolution_hours)
SELECT c.institution_id, c.category_id, t.priority::complaint_priority, t.review_hours, t.resolution_hours
FROM category c
JOIN institution i ON i.institution_id = c.institution_id
CROSS JOIN (VALUES
  ('URGENT',  2,  24),   -- calendar hours
  ('HIGH',    8,  24),   -- 3 business days
  ('MEDIUM', 16,  56),   -- 7 business days
  ('LOW',    24, 112)    -- 14 business days
) AS t (priority, review_hours, resolution_hours)
WHERE i.short_code = 'IUT'
ON CONFLICT (category_id, priority) DO NOTHING;

COMMIT;
