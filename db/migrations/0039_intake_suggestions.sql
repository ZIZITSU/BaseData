CREATE TABLE intake_suggestion (
  suggestion_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint NOT NULL,
  user_id bigint NOT NULL,
  complaint_id bigint,
  suggestion jsonb NOT NULL,
  outcome text NOT NULL DEFAULT 'PENDING',
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ck_intake_outcome CHECK (outcome IN ('PENDING', 'APPLIED', 'EDITED', 'IGNORED')),
  CONSTRAINT fk_intake_user FOREIGN KEY (institution_id, user_id) REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_intake_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id)
);

ALTER TABLE intake_suggestion ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_intake_read ON intake_suggestion FOR SELECT USING (
  institution_id = app_institution_id()
  AND (user_id = app_user_id() OR (
    app_role() = 'AUTHORITY'
    AND EXISTS (SELECT 1 FROM v_complaint_overview c WHERE c.complaint_id = intake_suggestion.complaint_id)
  ))
);
CREATE POLICY p_intake_insert ON intake_suggestion FOR INSERT WITH CHECK (
  institution_id = app_institution_id() AND user_id = app_user_id() AND app_role() = 'COMPLAINANT'
);
CREATE POLICY p_intake_update ON intake_suggestion FOR UPDATE
  USING (institution_id = app_institution_id() AND user_id = app_user_id() AND complaint_id IS NULL)
  WITH CHECK (institution_id = app_institution_id() AND user_id = app_user_id());

GRANT SELECT, INSERT ON intake_suggestion TO clearissue_app;
GRANT UPDATE (complaint_id, outcome) ON intake_suggestion TO clearissue_app;
