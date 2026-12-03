-- 0017: amendments (FR-SUB-11, S2-02). After review has started the
-- complainant cannot change the original content (BR-02) but can add
-- amendments: append-only text with up to 5 more files. They are stored as
-- comments in their own "thread", next to the private thread and internal
-- notes. (A new enum value cannot be used in the transaction that adds it,
-- so this migration holds only this.)

ALTER TYPE comment_thread ADD VALUE 'AMENDMENT';
