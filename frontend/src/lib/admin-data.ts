import "server-only";

import { apiGet, getCurrentUser } from "./api";
import type { AdminCategory, Department } from "./types";

/** The signed-in admin, or null for any other role (the API refuses them too). */
export async function getAdmin() {
  const user = await getCurrentUser();
  return user.role === "INSTITUTION_ADMIN" ? user : null;
}

export function getDepartments() {
  return apiGet<Department[]>("/admin/departments");
}

export function getAdminCategories() {
  return apiGet<AdminCategory[]>("/admin/categories");
}
