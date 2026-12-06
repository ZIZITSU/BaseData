-- S4-01: an abuse report is a logged action (FR-AUD-01, moderation). A new
-- enum value needs its own migration (it cannot be used in the transaction
-- that adds it).
ALTER TYPE action_type ADD VALUE 'REPORTED';
