-- 0008: discussion (private thread, internal notes, public comments) and
-- "me too" upvotes. SRS 6.2.4, FR-COM, FR-PUB.

CREATE TABLE comment (
  comment_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint         NOT NULL,
  complaint_id   bigint         NOT NULL,
  author_id      bigint         NOT NULL,
  thread         comment_thread NOT NULL,
  body           text           NOT NULL,
  -- Hidden by moderation; the row is kept (FR-PUB-06).
  is_hidden      boolean        NOT NULL DEFAULT false,
  hidden_reason  varchar(500),
  created_at     timestamptz    NOT NULL DEFAULT now(),
  -- Set when edited inside the 5-minute window (FR-COM-04).
  edited_at      timestamptz,

  CONSTRAINT fk_comment_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_comment_author FOREIGN KEY (institution_id, author_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT ck_comment_body CHECK (
    char_length(btrim(body)) BETWEEN 1 AND 2000
    AND (thread <> 'PUBLIC' OR char_length(btrim(body)) <= 1000)
  ),
  CONSTRAINT ck_comment_hidden_reason CHECK (NOT is_hidden OR btrim(coalesce(hidden_reason, '')) <> '')
);


-- M:N link: a member supports a public complaint once (FR-PUB-04).
-- "Not on your own complaint" and "public only" are enforced in S4-01.
CREATE TABLE upvote (
  institution_id bigint      NOT NULL,
  complaint_id   bigint      NOT NULL,
  user_id        bigint      NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),

  PRIMARY KEY (complaint_id, user_id),
  CONSTRAINT fk_upvote_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_upvote_user FOREIGN KEY (institution_id, user_id)
    REFERENCES app_user (institution_id, user_id)
);
