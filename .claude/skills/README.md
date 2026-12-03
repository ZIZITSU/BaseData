# Project skills

Claude Code loads every folder here that has a `SKILL.md`, for everyone who
works in this repository. How the project uses them: `CLAUDE.md` (Skills).

| Skill | Source | Pinned commit |
|---|---|---|
| `frontend-design` | github.com/anthropics/skills, `skills/frontend-design` | `6e83444f` |
| `vercel-react-best-practices` | github.com/vercel-labs/agent-skills, `skills/react-best-practices` | `5a37a632` |
| `web-design-guidelines` | github.com/vercel-labs/agent-skills, `skills/web-design-guidelines` | `5a37a632` |

They are vendored copies. To update one, replace its folder with the newer
version from the source, review the diff, and update the commit above in the
same PR.

The Karpathy guidelines are a plugin, not a skill folder: `.claude/settings.json`
registers its marketplace and enables it, and Claude Code offers to install it
when you first trust this folder.
