// Prints where each service of the stack answers: the default ports, or the
// ones set in your shell environment.
const port = (name, fallback) => process.env[name] ?? fallback;

console.log(`
  Web app       http://localhost:${port("WEB_PORT", 3000)}
  API docs      http://localhost:${port("API_PORT", 8000)}/docs
  Emails        http://localhost:${port("MAIL_UI_PORT", 8025)}
  PostgreSQL    localhost:${port("DB_PORT", 5433)} (npm run psql)
`);
