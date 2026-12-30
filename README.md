# ClearIssue

A complaint management system for universities, by **Team BaseData** (IUT).
Students, faculty and staff file complaints and track them to closure. The
Complaint Authority reviews each one, Management routes it to a department and
a worker, the worker fixes it, and the complainant confirms the fix. Every
step has a named responsible person, a deadline (SLA) and an entry in a
tamper-evident, hash-chained log.

One project for two courses: **CSE 4508** RDBMS Programming Lab (the
database: schema, PL/pgSQL, queries, performance) and **CSE 4510** Software
Development Lab (the product and the process).

## Quick start

Requirements: Docker (Desktop, running), Node.js 20 or newer, and Ollama for
local drafting. The database, Python API and web app all run in Docker.

```bash
git clone https://github.com/ZIZITSU/BaseData.git
cd BaseData
cp .env.example .env      # optional: defaults work as-is
npm run dev               # build and start everything; Ctrl+C stops it
```

## Local AI models and system requirements

| Feature | Default model and runtime | Processing |
|---|---|---|
| Complaint drafting, categorization and photo analysis | [Qwen3.5 9B](https://ollama.com/library/qwen3.5:9b), run with Ollama | Text and photos on the host |
| English voice transcription | Whisper `small`, using [faster-whisper](https://github.com/SYSTRAN/faster-whisper) | CPU, int8, in the API container |
| Bangla voice transcription | [SayedShaun/bengali-whisper-medium-ct2](https://huggingface.co/SayedShaun/bengali-whisper-medium-ct2), using faster-whisper | CPU, int8, in the API container |

Install Ollama on the host, run `ollama pull qwen3.5:9b`, and keep Ollama
running while using complaint drafting. Docker Desktop reaches the host at
`http://host.docker.internal:11434`. Configure `OLLAMA_BASE_URL`, `OLLAMA_MODEL`,
`OLLAMA_TIMEOUT_SECONDS`, `ENGLISH_WHISPER_MODEL`, and `BANGLA_WHISPER_MODEL`
in `.env` if needed. An unavailable drafting model falls back to keyword routing.
Responses identify model output as `ollama` and keyword results as `local`.

The installed Qwen3.5 9B Q4 package used in our tests occupies about **6.6 GB**
on disk. Allow additional space for Ollama, Docker images, and both Whisper
models. The speech models download on first use inside the API container and
may need downloading again if its cache is removed. Download model weights
before an offline demonstration.

For planning, allow at least **16 GB system RAM**, with **24 GB or more**
recommended when running the full Docker stack and local models together.
These are estimates, not verified minimums. CPU inference works without a
dedicated GPU. Memory use and speed vary with the model, photo size, context,
and other applications. A compatible GPU can improve performance.

On our Ryzen 5 7535U laptop with approximately 23 GiB RAM, Qwen ran on CPU.
The small demo benchmark measured a median of 20.9 seconds for text and
136.5 seconds for text with a photo. A live photo request took 191 seconds.
Results depend on the machine and workload. See the [benchmark report](tools/local-model-benchmark/COMPARISON.md).

| Service | URL |
|---|---|
| Web app | http://localhost:3000 |
| API docs (Swagger) | http://localhost:8000/docs |
| Emails sent by the app (Mailpit) | http://localhost:8025 |
| PostgreSQL | `localhost:5433`, user/password/db `clearissue` (`npm run psql`) |

Sign in with a development account, all with the password `Dev-pass-2026`:

| Username | Role |
|---|---|
| `student` | Complainant |
| `authority` | Complaint Authority (sensitive reviewer) |
| `facilities` | Management, Facilities and Maintenance |
| `electrician` | Worker, Facilities and Maintenance |
| `admin` | Institution Admin of IUT |
| `operator` | Platform Operator |

Or sign up with any `@iut-dhaka.edu` address: the verification code arrives
in Mailpit, not a real inbox.

The api and web containers run under your own user ID, so files they write
into `backend/` and `frontend/` belong to you. The npm scripts (and `make`)
set this for you; if you run `docker compose` directly and your user ID is not 1000, first run
`export HOST_UID=$(id -u) HOST_GID=$(id -g)`. A "permission denied" on
`backend/.pytest_cache`, `.ruff_cache` or `frontend/next-env.d.ts` means
older root-owned files: delete them once with `sudo rm -rf` on those paths.

Every command (all in the root `package.json`):

```bash
npm run dev       # start everything with logs in the terminal; Ctrl+C stops it
npm start         # start everything in the background (npm stop to stop, npm run logs to watch)
npm test          # pgTAP database tests + pytest API tests (on a separate test database)
npm run lint      # ruff, eslint, tsc
npm run format    # ruff format the API
npm run migrate   # apply new migrations
npm run reset-db  # wipe the database and rebuild from migrations + seeds
npm run psql      # psql shell on the dev database
```

The same commands exist as `make` targets (`make help`; CI uses them), and
`make er-diagram` regenerates `docs/er-diagram.*` from the schema (needs
graphviz).

## Documentation

Start here, in this order:

1. [docs/progress.md](docs/progress.md): where the project stands, what the
   last person did, what is next.
2. [CONTRIBUTING.md](CONTRIBUTING.md): workflow, branches, PRs, definition of done.
3. [docs/architecture.md](docs/architecture.md): stack, the database-first
   principle, repository layout, decisions log.
4. [docs/database.md](docs/database.md): the schema, the rules and where each
   is enforced, the routine roadmap, migrations and pgTAP.
5. [docs/requirements.md](docs/requirements.md): the SRS essentials
   (lifecycle, business rules, SLA, input rules). Full SRS in
   [docs/reference/](docs/reference/).
6. [docs/backlog.md](docs/backlog.md): backlog items, owners and sprints.
   [docs/performance.md](docs/performance.md): indexes and their
   before/after `EXPLAIN ANALYZE` evidence on 50k complaints.
7. [docs/coding-style.md](docs/coding-style.md),
   [docs/frontend.md](docs/frontend.md),
   [docs/ui-guidelines.md](docs/ui-guidelines.md),
   [docs/wireframes/](docs/wireframes/README.md).

Using Claude Code? [CLAUDE.md](CLAUDE.md) is loaded automatically, and the
project's skills are in [.claude/skills/](.claude/skills/).

## Team

| Member | ID | Owns (RDBMS roles) |
|---|---|---|
| Eshad Bin Reza | 230041117 | Lead: schema, ER, constraints |
| Zahin Ahmed | 230041123 | Procedures and transactions |
| Mahir Labib | 230041139 | Functions: SLA, load, hashes |
| Abrar Faiyaz | 230041143 | Triggers and the audit log |
| Mueej Al Basit | 230041151 | Indexes, roles, test data |

Backlog item owners: [docs/backlog.md](docs/backlog.md).
