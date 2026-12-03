// The input rules of SRS 8.1.4, for instant feedback in forms. The API and
// database enforce the same rules; their messages are shown when they differ.

export type Errors = Record<string, string>;

/** File types accepted on messages, amendments and work notes (no voice). */
export const FILE_ACCEPT = ".jpg,.jpeg,.png,.webp,.heic,.heif,.mp4,.mov,.pdf";

export function checkUsername(value: string): string | null {
  return /^[a-z0-9_.]{3,30}$/.test(value.trim().toLowerCase())
    ? null
    : "Username must be 3–30 characters: lower-case letters, digits, _ or .";
}

export function checkFullName(value: string): string | null {
  const name = value.trim().replace(/\s+/g, " ");
  return name.length >= 2 && name.length <= 100 && /^\p{L}[\p{L}'. -]*$/u.test(name)
    ? null
    : "Name must be 2–100 characters: letters, spaces, hyphens or apostrophes";
}

export function checkEmail(value: string): string | null {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value.trim()) ? null : "Please enter a valid email address";
}

export function checkPassword(value: string): string | null {
  if (value.length < 8 || value.length > 128) return "Password must be 8–128 characters";
  if (!/[A-Za-z]/.test(value) || !/[0-9]/.test(value))
    return "Password must contain at least one letter and one digit";
  return null;
}

export function checkComplaint(fields: {
  title: string;
  description: string;
  category_id: string;
  location: string;
}): Errors {
  const errors: Errors = {};
  if (!fields.category_id) errors.category_id = "Please select a category";
  const title = fields.title.trim().length;
  if (title < 10 || title > 100) errors.title = "Title must be 10–100 characters";
  const description = fields.description.trim().length;
  if (description < 30 || description > 5000)
    errors.description = "Please describe the issue in 30–5,000 characters";
  if (fields.location.trim().length > 150) errors.location = "Location is too long";
  return errors;
}
