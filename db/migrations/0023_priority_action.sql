-- 0023: a log entry type for priority changes (BR-12, S3-01). A new enum
-- value cannot be used in the transaction that adds it, so this migration
-- holds only this.
ALTER TYPE action_type ADD VALUE 'PRIORITY_CHANGED';
