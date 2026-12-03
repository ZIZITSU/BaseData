-- Institutions, domains, departments, categories and SLA policies.
-- Each rejection test names the exact constraint it expects, so a test
-- cannot pass because some other rule happened to fail.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(25);

-- institution
SELECT lives_ok($$INSERT INTO institution (name, short_code) VALUES ('Okay', 'AB')$$,
  'a 2-character short code is accepted');
SELECT throws_like($$INSERT INTO institution (name, short_code) VALUES ('Lower', 'iut')$$,
  '%"ck_institution_short_code"%', 'short code must be upper case');
SELECT throws_like($$INSERT INTO institution (name, short_code) VALUES ('One', 'X')$$,
  '%"ck_institution_short_code"%', 'short code needs at least 2 characters');
SELECT throws_like($$INSERT INTO institution (name, short_code) VALUES ('Dup', 'TUA')$$,
  '%"uq_institution_short_code"%', 'short codes are unique');
SELECT throws_like($$INSERT INTO institution (name, short_code) VALUES ('   ', 'BLANK')$$,
  '%"ck_institution_name"%', 'name cannot be blank');
SELECT throws_like($$UPDATE institution SET calendar = '{"time_zone": "Asia/Dhaka"}' WHERE short_code = 'TUA'$$,
  '%"ck_institution_calendar"%', 'calendar needs all its keys');
SELECT throws_like($$UPDATE institution SET calendar = '[]' WHERE short_code = 'TUA'$$,
  '%"ck_institution_calendar"%', 'calendar must be an object');
SELECT is((SELECT calendar->'working_days' FROM institution WHERE short_code = 'TUA'), '[0, 1, 2, 3, 4]'::jsonb,
  'default working days are Sunday to Thursday');

-- updated_at trigger
UPDATE institution SET updated_at = '2000-01-01' WHERE short_code = 'TUB';
UPDATE institution SET name = 'Test University Beta' WHERE short_code = 'TUB';
SELECT ok((SELECT updated_at > '2000-01-01' FROM institution WHERE short_code = 'TUB'),
  'updated_at is refreshed on update');

-- institution_domain
SELECT lives_ok($$INSERT INTO institution_domain VALUES (pg_temp.inst('TUA'), 'tua.ac.bd')$$,
  'a valid domain is accepted');
SELECT throws_like($$INSERT INTO institution_domain VALUES (pg_temp.inst('TUB'), 'TUA.EDU')$$,
  '%"uq_institution_domain_domain"%', 'a domain belongs to one institution, case-insensitively');
SELECT throws_like($$INSERT INTO institution_domain VALUES (pg_temp.inst('TUA'), 'not a domain')$$,
  '%"ck_institution_domain_format"%', 'domain format is checked');
SELECT throws_like($$INSERT INTO institution_domain VALUES (pg_temp.inst('TUA'), 'localhost')$$,
  '%"ck_institution_domain_format"%', 'a domain needs a dot');

-- department
SELECT throws_like($$INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), 'Facilities', 'ACADEMIC')$$,
  '%"uq_department_name"%', 'department names are unique within an institution');
SELECT throws_like($$INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), ' ', 'ACADEMIC')$$,
  '%"ck_department_name"%', 'department name cannot be blank');

-- category
SELECT lives_ok($$INSERT INTO category (institution_id, parent_id, name) VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'Sockets')$$,
  'a sub-category under a parent of the same institution is accepted');
SELECT throws_like($$INSERT INTO category (institution_id, parent_id, name) VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUB', 'Electrical'), 'Bad child')$$,
  '%"fk_category_parent"%', 'a parent category must be in the same institution');
SELECT throws_like($$INSERT INTO category (institution_id, name, default_department_id) VALUES (pg_temp.inst('TUA'), 'Bad route', pg_temp.dept('TUB', 'Facilities'))$$,
  '%"fk_category_default_department"%', 'the default department must be in the same institution');
SELECT throws_like($$UPDATE category SET parent_id = category_id WHERE category_id = pg_temp.cat('TUA', 'Electrical')$$,
  '%"ck_category_not_own_parent"%', 'a category cannot be its own parent');
SELECT throws_like($$INSERT INTO category (institution_id, name) VALUES (pg_temp.inst('TUA'), 'Electrical')$$,
  '%"uq_category_name"%', 'category names are unique within an institution');
SELECT throws_like($$INSERT INTO category (institution_id, name) VALUES (pg_temp.inst('TUA'), '  ')$$,
  '%"ck_category_name"%', 'category name cannot be blank');

-- sla_policy
SELECT lives_ok($$INSERT INTO sla_policy VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'HIGH', 8, 24)$$,
  'a valid SLA policy is accepted');
SELECT throws_like($$INSERT INTO sla_policy VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'LOW', 0, 24)$$,
  '%"ck_sla_policy_review_hours"%', 'review hours must be positive');
SELECT throws_like($$INSERT INTO sla_policy VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'LOW', 8, -1)$$,
  '%"ck_sla_policy_resolution_hours"%', 'resolution hours must be positive');
SELECT throws_like($$INSERT INTO sla_policy VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUB', 'Electrical'), 'LOW', 8, 24)$$,
  '%"fk_sla_policy_category"%', 'an SLA policy cannot point at another institution''s category');

SELECT * FROM finish();
ROLLBACK;
