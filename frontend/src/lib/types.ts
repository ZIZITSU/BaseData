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

export type Priority = "LOW" | "MEDIUM" | "HIGH" | "URGENT";

/** One row of v_complaint_overview (backend Overview). */
export type IntakeSuggestion = {
  title: string;
  description: string;
  category_id: number | null;
  department_name: string | null;
  priority: Priority;
  confidence: number;
  sensitive: boolean;
  emergency: boolean;
  clarification: string | null;
  source: "local" | "gemini" | "ollama";
};

export type Overview = {
  intake_suggestion?: IntakeSuggestion | null;
  routing_reason?: string | null;
  complaint_id: number;
  public_ref: string;
  title: string;
  description: string;
  location: string | null;
  status: string;
  visibility: "PUBLIC" | "PRIVATE";
  is_anonymous: boolean;
  priority: Priority;
  is_no_capacity: boolean;
  category_id: number;
  category_name: string;
  is_sensitive: boolean;
  department_id: number | null;
  department_name: string | null;
  /** null on an anonymous complaint for Management and Workers. */
  complainant_name: string | null;
  claimed_by_id: number | null;
  claimed_by_name: string | null;
  claim_expires_at: string | null;
  responsible_user_id: number | null;
  responsible_name: string | null;
  responsible_role: Role | null;
  work_order_id: number | null;
  assignee_id: number | null;
  assignee_name: string | null;
  review_due_at: string | null;
  resolution_due_at: string | null;
  escalation_level: number;
  /** Share of the running phase's SLA used (S3-02); null when none runs. */
  sla_used_pct: number | null;
  /** FR-PUB-04: upvotes at the institution's threshold. */
  is_trending: boolean;
  upvote_count: number;
  message_count: number;
  created_at: string;
  updated_at: string;
};

export type Decision = {
  decision: "APPROVED" | "DISCARDED";
  reason_code: DiscardReason | null;
  note: string | null;
  decided_at: string;
};

export type Message = {
  comment_id: number;
  thread: "PRIVATE" | "INTERNAL" | "AMENDMENT";
  body: string;
  created_at: string;
  edited_at: string | null;
  author_name: string | null;
  author_role: Role | null;
  is_mine: boolean;
  can_edit: boolean;
  attachments: Attachment[];
};

export type ComplaintDetail = Overview & {
  intake_suggestion?: (IntakeSuggestion & { category_name: string | null }) | null;
  receipt_hash: string;
  resolution_summary: string | null;
  resolved_at: string | null;
  closed_at: string | null;
  reopen_count: number;
  revisions: Revision[];
  attachments: Attachment[];
  decision: Decision | null;
  messages: Message[];
};

export type ReviewDepartment = { department_id: number; name: string; has_manager: boolean };

export type ManageDashboard = {
  department_name: string;
  stats: { total: number; pending: number; in_progress: number; resolved: number; breached: number };
  complaints: Overview[];
};

export type EligibleWorker = {
  user_id: number;
  full_name: string;
  load: number;
  last_assigned_at: string | null;
  is_suggested: boolean;
  is_current: boolean;
};

export type WorkOrder = {
  work_order_id: number;
  status: "OPEN" | "IN_PROGRESS";
  task_description: string;
  priority: Priority;
  due_at: string | null;
  assigned_at: string;
  complaint_id: number;
  public_ref: string;
  title: string;
  location: string | null;
  complaint_status: string;
};

export type DiscardReason =
  | "DUPLICATE"
  | "INSUFFICIENT_DETAIL"
  | "OUT_OF_SCOPE"
  | "NOT_A_COMPLAINT"
  | "ABUSIVE_OR_FALSE"
  | "ALREADY_RESOLVED"
  | "OTHER";

/** SRS 4.5, Table 23. */
export const DISCARD_REASONS: Record<DiscardReason, string> = {
  DUPLICATE: "Duplicate of another complaint",
  INSUFFICIENT_DETAIL: "Not enough detail",
  OUT_OF_SCOPE: "Outside what the institution handles",
  NOT_A_COMPLAINT: "Not a complaint",
  ABUSIVE_OR_FALSE: "Abusive or false",
  ALREADY_RESOLVED: "Already resolved",
  OTHER: "Other",
};

export const PRIORITY_LABELS: Record<Priority, string> = {
  LOW: "Low",
  MEDIUM: "Medium",
  HIGH: "High",
  URGENT: "Urgent",
};

/** Precise status names for staff screens (ui-guidelines: same colours as the pills). */
export const STATUS_NAMES: Record<string, string> = {
  SUBMITTED: "Waiting for review",
  UNDER_REVIEW: "Under review",
  APPROVED: "Approved",
  ASSIGNED: "Assigned",
  IN_PROGRESS: "In progress",
  AWAITING_VERIFICATION: "Awaiting verification",
  RESOLVED: "Resolved",
  CLOSED: "Closed",
  DISCARDED: "Discarded",
  WITHDRAWN: "Withdrawn",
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

/** GET /admin/escalations (S3-02). */
export type Escalation = {
  complaint_id: number;
  public_ref: string;
  title: string;
  department_name: string | null;
  status: string;
  priority: Priority;
  escalated_at: string | null;
};

/** GET /complaints/{id}/timeline (S3-03). */
export type TimelineEntry = {
  log_id: number;
  created_at: string;
  action_type: string;
  prev_status: string | null;
  new_status: string | null;
  actor_role: string;
  actor_name: string | null;
  details: Record<string, unknown>;
};

/** GET/POST /admin/log-checks (S3-03). */
export type ChainCheck = {
  check_id: number;
  checked_at: string;
  head_log_id: number | null;
  head_hash: string | null;
  broken_log_id: number | null;
};

/** GET /notifications (S3-04). */
export type Inbox = {
  unread_count: number;
  latest_id: number | null;
  email_optional_events: boolean;
  items: {
    notification_id: number;
    complaint_id: number | null;
    message: string;
    link: string;
    created_at: string;
    read_at: string | null;
    email_status: string;
  }[];
};

/** A card of the public feed (S4-01, GET /public/complaints). */
export type FeedCard = {
  complaint_id: number;
  public_ref: string;
  title: string;
  description: string;
  location: string | null;
  display_status: "PENDING" | "IN_PROGRESS" | "RESOLVED";
  category_id: number;
  category_name: string;
  department_name: string | null;
  is_anonymous: boolean;
  author_name: string | null;
  is_mine: boolean;
  upvote_count: number;
  has_upvoted: boolean;
  has_downvoted: boolean;
  downvote_count: number | null;
  is_trending: boolean;
  comment_count: number;
  image_id: number | null;
  created_at: string;
};

export type FeedPage = { items: FeedCard[]; has_more: boolean };

export type FeedDetail = FeedCard & {
  timeline: { created_at: string; new_status: string }[];
  comments: PublicComment[];
};

/** A public comment; parent_comment_id is the comment it replies to (0037). */
export type PublicComment = {
  comment_id: number;
  parent_comment_id: number | null;
  body: string;
  created_at: string;
  author_name: string;
  is_complainant: boolean;
  is_mine: boolean;
  is_hidden: boolean;
  hidden_reason: string | null;
};

/** GET /moderation/reports (S4-01). */
export type AbuseReport = {
  report_id: number;
  complaint_id: number;
  public_ref: string;
  title: string;
  comment_id: number | null;
  comment_body: string | null;
  reason: string;
  created_at: string;
  report_count: number;
};

/** GET /reports (S4-02). Counts that may be masked ("<5", FR-RPT-10) are text. */
export type Reports = {
  by_status: { status: string; complaints: number }[];
  summary: {
    row_level: number;
    department_name: string;
    category_name: string;
    open_count: string;
    closed_count: string;
    total: string;
  }[];
  ageing: { age_bucket: string; level_0: number; level_1: number; level_2: number; total: number }[];
  hotspots: { hotspot_rank: number; location: string; category_name: string; complaints: string }[];
  monthly: { month: string; complaints: number; previous_month: number | null; change_pct: number | null }[];
};

/** GET /complaints/mine/counts (FR-RPT-02). */
export type ComplaintCounts = { total: number; resolved: number; pending: number };

/** Weekly duty window (0 = Sunday), or "24/7" (S4-03). */
export type DutyWindow = { day: number; start: string; end: string };

export type EmergencyContact = {
  emergency_contact_id: number;
  department_id: number | null;
  department_name: string | null;
  display_name: string;
  designation: string;
  phone: string;
  alt_phone: string | null;
  duty_hours: "24/7" | DutyWindow[];
  is_primary: boolean;
  is_official_number: boolean;
  consent_at: string | null;
  on_duty: boolean;
  is_stale: boolean;
  verified_at: string;
  can_manage: boolean;
};

/** GET /emergency/contacts. */
export type EmergencyDirectory = {
  contacts: EmergencyContact[];
  manageable_departments: { department_id: number; name: string }[];
  can_manage_institution_wide: boolean;
  departments_without_contact: { department_id: number; name: string }[];
};
