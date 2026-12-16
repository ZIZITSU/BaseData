import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { getAdmin, getAdminCategories, getDepartments } from "@/lib/admin-data";

import { CategoriesPanel } from "./categories-panel";

export const metadata: Metadata = { title: "Categories · ClearIssue Admin" };

export default function CategoriesPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Categories</h1>
      <Suspense fallback={<p className="text-muted">Loading categories…</p>}>
        <Categories />
      </Suspense>
    </>
  );
}

async function Categories() {
  if (!(await getAdmin())) return <NotForYou role="Institution Admin" />;
  const [categories, departments] = await Promise.all([getAdminCategories(), getDepartments()]);
  return <CategoriesPanel categories={categories} departments={departments} />;
}
