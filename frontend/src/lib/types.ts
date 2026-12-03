// Shapes of the API's JSON (backend/app/api/v1). Keep in step with the
// Pydantic models there.

export type Role =
  | "COMPLAINANT"
  | "AUTHORITY"
  | "MANAGEMENT"
  | "WORKER"
  | "INSTITUTION_ADMIN"
  | "PLATFORM_OPERATOR";

export type CurrentUser = {
  user_id: number;
  institution_id: number | null;
  role: Role;
  username: string;
  full_name: string;
  email: string;
};

export type Institution = { institution_id: number; name: string; short_code: string };

export type Category = {
  category_id: number;
  name: string;
  description: string | null;
  parent_id: number | null;
  is_sensitive: boolean;
};

export type ComplaintSummary = {
  complaint_id: number;
  public_ref: string;
  title: string;
  category_name: string;
  status: string;
  visibility: "PUBLIC" | "PRIVATE";
  is_anonymous: boolean;
  created_at: string;
  updated_at: string;
};

export type Attachment = {
  attachment_id: number;
  kind: "IMAGE" | "VIDEO" | "PDF" | "VOICE";
  file_name: string;
  mime_type: string;
  size_bytes: number;
  duration_seconds: number | null;
  created_at: string;
};

export type Revision = {
  revision_no: number;
  title: string;
  description: string;
  category_name: string;
  location: string | null;
  edited_at: string;
};

export type ComplaintDetail = ComplaintSummary & {
  description: string;
  location: string | null;
  category_id: number;
  receipt_hash: string;
  revisions: Revision[];
  attachments: Attachment[];
};

export type Department = {
  department_id: number;
  name: string;
  type: "ACADEMIC" | "ADMINISTRATIVE";
  is_active: boolean;
};

export type AdminCategory = Category & {
  requires_site_visit: boolean;
  default_department_id: number | null;
  is_active: boolean;
};

export type StaffUser = {
  user_id: number;
  username: string;
  full_name: string;
  email: string;
  role: Role;
  status: "PENDING_VERIFICATION" | "ACTIVE" | "SUSPENDED" | "DEACTIVATED";
  department_id: number | null;
  designation: string | null;
  is_sensitive_reviewer: boolean;
  skill_category_ids: number[];
};

export type PlatformInstitution = {
  institution_id: number;
  name: string;
  short_code: string;
  status: string;
  domains: string[];
};

export const ROLE_LABELS: Record<Role, string> = {
  COMPLAINANT: "Complainant",
  AUTHORITY: "Complaint Authority",
  MANAGEMENT: "Management",
  WORKER: "Worker",
  INSTITUTION_ADMIN: "Institution Admin",
  PLATFORM_OPERATOR: "Platform Operator",
};
