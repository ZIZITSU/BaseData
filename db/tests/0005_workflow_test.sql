-- review_decision, work_order, comment, upvote and action_log rules.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(38);

-- review_decision (BR-03)
CREATE FUNCTION pg_temp.decide(p_decision review_outcome, p_reason discard_reason, p_note text,
                               p_reviewer text DEFAULT 'reviewer_a')
RETURNS void LANGUAGE sql AS $$
  INSERT INTO review_decision (institution_id, complaint_id, reviewer_id, decision, reason_code, note)
  VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr(p_reviewer), p_decision, p_reason, p_note)
$$;

SELECT lives_ok($$SELECT pg_temp.decide('APPROVED', NULL, NULL)$$, 'an approval without a reason is accepted');
SELECT throws_like($$SELECT pg_temp.decide('APPROVED', 'DUPLICATE', NULL)$$,
  '%"ck_review_decision_reason"%', 'an approval cannot carry a discard reason');
SELECT throws_like($$SELECT pg_temp.decide('DISCARDED', NULL, 'no reason')$$,
  '%"ck_review_decision_reason"%', 'a discard needs a reason code');
SELECT lives_ok($$SELECT pg_temp.decide('DISCARDED', 'DUPLICATE', NULL)$$, 'a discard with a reason code needs no note');
SELECT throws_like($$SELECT pg_temp.decide('DISCARDED', 'OTHER', NULL)$$,
  '%"ck_review_decision_other_note"%', 'reason OTHER needs a note');
SELECT throws_like($$SELECT pg_temp.decide('DISCARDED', 'OTHER', '   ')$$,
  '%"ck_review_decision_other_note"%', 'a blank note does not count');
SELECT lives_ok($$SELECT pg_temp.decide('DISCARDED', 'OTHER', 'Handled by the hall office directly')$$,
  'reason OTHER with a note is accepted');
SELECT throws_like($$SELECT pg_temp.decide('APPROVED', NULL, NULL, 'student_b')$$,
  '%"fk_review_decision_reviewer"%', 'the reviewer must belong to the complaint''s institution');
SELECT throws_like($$INSERT INTO review_decision (institution_id, complaint_id, reviewer_id, decision)
                     VALUES (pg_temp.inst('TUB'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_b'), 'APPROVED')$$,
  '%"fk_review_decision_complaint"%', 'a decision cannot be filed under another institution');

-- work_order
CREATE FUNCTION pg_temp.order_for(p_worker text DEFAULT 'worker_a', p_task text DEFAULT 'Replace the fan')
RETURNS void LANGUAGE sql AS $$
  INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
  VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr(p_worker),
          pg_temp.usr('manager_a'), p_task, 'HIGH')
$$;

SELECT throws_like($$SELECT pg_temp.order_for(p_task => '  ')$$, '%"ck_work_order_task"%', 'a work order needs a task');
SELECT throws_like($$SELECT pg_temp.order_for('worker_b')$$, '%"fk_work_order_worker"%',
  'the worker must belong to the complaint''s institution');
SELECT throws_like($$INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
                     VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('worker_a'),
                             pg_temp.usr('student_b'), 'Replace the fan', 'HIGH')$$,
  '%"fk_work_order_assigned_by"%', 'the assigning manager must belong to the complaint''s institution');
SELECT throws_like($$INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
                     VALUES (pg_temp.inst('TUB'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('worker_b'),
                             pg_temp.usr('worker_b'), 'Replace the fan', 'HIGH')$$,
  '%"fk_work_order_complaint"%', 'a work order cannot be filed under another institution');
SELECT lives_ok($$SELECT pg_temp.order_for()$$, 'a work order is created OPEN');
SELECT throws_like($$SELECT pg_temp.order_for()$$, '%"uq_work_order_one_active"%',
  'a complaint has at most one live work order');
SELECT throws_like($$UPDATE work_order SET status = 'DONE' WHERE complaint_id = pg_temp.cmp('TUA-2026-000001')$$,
  '%"ck_work_order_completed"%', 'DONE needs completed_at');
SELECT throws_like($$UPDATE work_order SET completed_at = now() WHERE complaint_id = pg_temp.cmp('TUA-2026-000001')$$,
  '%"ck_work_order_completed"%', 'only a DONE order has completed_at');
SELECT lives_ok($$UPDATE work_order SET status = 'DONE', completed_at = now() WHERE complaint_id = pg_temp.cmp('TUA-2026-000001')$$,
  'DONE with completed_at is accepted');
SELECT lives_ok($$SELECT pg_temp.order_for()$$, 'a new order is allowed once the previous one is done');

-- comment (FR-COM-04, FR-PUB-05/06)
CREATE FUNCTION pg_temp.say(p_thread comment_thread, p_body text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
  VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a'), p_thread, p_body)
$$;

SELECT throws_like($$SELECT pg_temp.say('PRIVATE', '   ')$$, '%"ck_comment_body"%', 'a message cannot be empty');
SELECT lives_ok($$SELECT pg_temp.say('PRIVATE', repeat('m', 2000))$$, 'a 2,000-character private message is accepted');
SELECT throws_like($$SELECT pg_temp.say('PRIVATE', repeat('m', 2001))$$, '%"ck_comment_body"%', 'a 2,001-character message is rejected');
SELECT lives_ok($$SELECT pg_temp.say('PUBLIC', repeat('m', 1000))$$, 'a 1,000-character public comment is accepted');
SELECT throws_like($$SELECT pg_temp.say('PUBLIC', repeat('m', 1001))$$, '%"ck_comment_body"%', 'a public comment is limited to 1,000');
SELECT throws_like($$UPDATE comment SET is_hidden = true WHERE thread = 'PUBLIC'$$,
  '%"ck_comment_hidden_reason"%', 'hiding a comment needs a reason');
SELECT throws_like($$INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
                     VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_b'), 'PUBLIC', 'Same here')$$,
  '%"fk_comment_author"%', 'a member of another institution cannot comment');
SELECT throws_like($$INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
                     VALUES (pg_temp.inst('TUB'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_b'), 'PUBLIC', 'Same here')$$,
  '%"fk_comment_complaint"%', 'a comment cannot be filed under another institution');

-- upvote
SELECT lives_ok($$INSERT INTO upvote (institution_id, complaint_id, user_id)
                  VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('reviewer_a'))$$,
  'a member can upvote a complaint');
SELECT throws_like($$INSERT INTO upvote (institution_id, complaint_id, user_id)
                     VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('reviewer_a'))$$,
  '%"upvote_pkey"%', 'a member upvotes a complaint only once');
SELECT throws_like($$INSERT INTO upvote (institution_id, complaint_id, user_id)
                     VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_b'))$$,
  '%"fk_upvote_user"%', 'a member of another institution cannot upvote');
SELECT throws_like($$INSERT INTO upvote (institution_id, complaint_id, user_id)
                     VALUES (pg_temp.inst('TUB'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_b'))$$,
  '%"fk_upvote_complaint"%', 'an upvote cannot be filed under another institution');

-- action_log
SELECT lives_ok($$INSERT INTO action_log (institution_id, actor_role, action_type) VALUES (pg_temp.inst('TUA'), 'SYSTEM', 'ESCALATED')$$,
  'the SYSTEM actor has no user');
SELECT throws_like($$INSERT INTO action_log (institution_id, actor_role, action_type) VALUES (pg_temp.inst('TUA'), 'AUTHORITY', 'APPROVED')$$,
  '%"ck_action_log_system_actor"%', 'a non-system action needs an actor');
SELECT throws_like($$INSERT INTO action_log (institution_id, actor_id, actor_role, action_type) VALUES (pg_temp.inst('TUA'), -1, 'AUTHORITY', 'APPROVED')$$,
  '%"action_log_actor_id_fkey"%', 'the actor must be an existing user');
SELECT throws_like($$INSERT INTO action_log (institution_id, actor_role, action_type, details)
                     VALUES (pg_temp.inst('TUA'), 'SYSTEM', 'ESCALATED', jsonb_build_object('note', repeat('x', 4100)))$$,
  '%"ck_action_log_details"%', 'details are limited to 4 KB');
SELECT results_eq($$WITH e AS (INSERT INTO action_log (institution_id, actor_role, action_type, entry_hash)
                                VALUES (pg_temp.inst('TUA'), 'SYSTEM', 'ESCALATED', repeat('z', 64))
                                RETURNING entry_hash)
                    SELECT entry_hash ~ '^[0-9a-f]{64}$' FROM e$$,
  $$VALUES (true)$$, 'the hash is always computed by trg_log_hash, never taken from the writer');
SELECT throws_like($$INSERT INTO action_log (institution_id, actor_role, action_type, details)
                     VALUES (pg_temp.inst('TUA'), 'SYSTEM', 'ESCALATED', '[]')$$,
  '%"ck_action_log_details"%', 'details must be a JSON object');
SELECT throws_like($$INSERT INTO action_log (institution_id, complaint_id, actor_role, action_type)
                     VALUES (pg_temp.inst('TUB'), pg_temp.cmp('TUA-2026-000001'), 'SYSTEM', 'ESCALATED')$$,
  '%"fk_action_log_complaint"%', 'a log entry cannot point at another institution''s complaint');

SELECT * FROM finish();
ROLLBACK;
