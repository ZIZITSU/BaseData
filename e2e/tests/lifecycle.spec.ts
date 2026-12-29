import { expect, test, type Browser, type Page } from "@playwright/test";

// TH-02: one complaint through the whole lifecycle, each step done by the
// role the SRS gives it, through the real screens (SRS 4.1):
//   student files (SUBMITTED) -> Authority claims and approves (APPROVED)
//   -> Management assigns (ASSIGNED) -> worker starts and marks it fixed
//   (IN_PROGRESS -> AWAITING_VERIFICATION) -> Management accepts the fix
//   (RESOLVED) -> the student closes it (CLOSED).
// Uses the dev seed accounts (db/seeds/0002_dev_users.sql).

const PASSWORD = "Dev-pass-2026";
let address = 0;

/** A new browser signed in as the user, with its own client address (the
 * sign-in rate limit counts per address, TH-03). */
async function signIn(browser: Browser, username: string): Promise<Page> {
  address += 1;
  const context = await browser.newContext({
    extraHTTPHeaders: { "x-forwarded-for": `203.0.113.${(Date.now() % 200) + address}` },
  });
  const page = await context.newPage();
  await page.goto("/sign-in");
  await page.getByLabel("Email or username").fill(username);
  await page.getByLabel(/^Password/).fill(PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).not.toHaveURL(/sign-in/);
  return page;
}

test("reports show an inline error for reversed dates and accept a corrected range", async ({ browser }) => {
  const admin = await signIn(browser, "admin");
  await admin.goto("/reports");
  const from = admin.getByLabel("Filed from");
  const to = admin.getByLabel("to", { exact: true });
  await from.fill("1900-01-02");
  await to.fill("1900-01-01");
  await admin.getByRole("button", { name: "Apply" }).click();
  await expect(admin.locator("#reports-date-error")).toHaveText("The start date must not be after the end date.");
  await expect(from).toHaveAttribute("aria-describedby", "reports-date-error");
  await expect(to).toHaveValue("1900-01-01");

  await to.fill("1900-01-03");
  await admin.getByRole("button", { name: "Apply" }).click();
  const status = admin.getByRole("region", { name: "Complaints by status" });
  await expect(status.getByText("No complaints in this period.")).toBeVisible();
  await expect(admin.getByRole("region", { name: "Open backlog by age, today" })).toBeVisible();
});

test("a complaint goes from filing to closed", async ({ browser }) => {
  const title = `Socket sparking in lab ${Date.now() % 100000}`;

  // 1. The student files a public complaint and gets a receipt.
  const student = await signIn(browser, "student");
  await student.goto("/complaints/new");
  await student.getByLabel("Category").selectOption({ label: "Facilities › Electrical" });
  await student.getByLabel("Title").fill(title);
  await student.getByLabel("Description").fill("The wall socket next to the door sparks when anything is plugged in.");
  await student.getByLabel("Location").fill("CSE lab 3");
  await student.locator("summary").filter({ hasText: "Visibility" }).click();
  // The radio is visually hidden inside its label (a segmented control).
  await student.locator("label").filter({ has: student.getByRole("radio", { name: "Public" }) }).click();
  await expect(student.getByRole("radio", { name: "Public" })).toBeChecked();
  await student.getByRole("button", { name: "Submit complaint" }).click();
  await expect(student).toHaveURL(/\/complaints\/\d+\/receipt/);
  const complaintId = student.url().match(/\/complaints\/(\d+)\//)![1];
  const ref = (await student.getByText(/IUT-\d{4}-\d{6}/).first().textContent())!.match(/IUT-\d{4}-\d{6}/)![0];

  // 2. The Complaint Authority claims it and approves it to Facilities.
  const authority = await signIn(browser, "authority");
  await authority.goto("/review");
  await authority.getByRole("button", { name: `Claim ${ref}` }).click();
  const review = authority.getByRole("dialog");
  await review.getByLabel("Department").selectOption({ label: "Facilities and Maintenance" });
  await review.getByRole("button", { name: /approve/i }).click();
  await expect(review).toBeHidden();

  // 3. Management assigns it to the electrician.
  const manager = await signIn(browser, "facilities");
  await manager.goto("/manage");
  await manager.getByRole("button", { name: `Assign ${ref}` }).click();
  const assign = manager.getByRole("dialog");
  await assign.getByRole("radio").first().check(); // the suggested worker is first
  await assign.getByLabel("Task").fill("Replace the socket and check the wiring.");
  await assign.getByRole("button", { name: "Assign", exact: true }).click();
  await expect(assign).toBeHidden();

  // 4. The worker starts the work and marks it fixed.
  const worker = await signIn(browser, "electrician");
  await worker.goto("/tasks");
  const task = worker.getByRole("listitem").filter({ hasText: ref });
  await task.getByRole("button", { name: "Start work" }).click();
  await task.getByRole("button", { name: "Mark fixed" }).click();
  const fixed = worker.getByRole("dialog");
  await fixed.getByLabel("What was done").fill("Replaced the socket; wiring checked.");
  await fixed.getByRole("button", { name: /mark fixed|save|send/i }).click();
  await expect(fixed).toBeHidden();

  // 5. Management accepts the fix: RESOLVED.
  await manager.goto(`/complaints/${complaintId}`);
  await manager.getByRole("button", { name: "Update status" }).click();
  const update = manager.getByRole("dialog");
  await update.getByLabel(/^New status/).selectOption("RESOLVED");
  await update.getByLabel("Resolution summary").fill("New socket fitted and tested.");
  await update.getByRole("button", { name: "Update status" }).click();
  await expect(update).toBeHidden();

  // 6. The student sees it resolved and closes it.
  await student.goto(`/complaints/${complaintId}`);
  await student.getByRole("button", { name: "Yes, it is solved" }).click();
  await student.getByRole("dialog").getByRole("button", { name: "Close complaint" }).click();
  await expect(student.getByRole("button", { name: "Yes, it is solved" })).toBeHidden();
  await expect(student.getByText("Closed").first()).toBeVisible();
});
