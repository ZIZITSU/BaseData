-- A tap on an emergency contact's Call button is logged (S4-03; FR-EMC-10).
-- On its own: a new enum value cannot be used in the transaction that adds
-- it.

ALTER TYPE action_type ADD VALUE 'EMERGENCY_CALL';
