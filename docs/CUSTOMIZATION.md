# Customization Guide

## Step-by-Step: Adapting This Template

### 1. Project Identity

Edit `.claude/CLAUDE.md`:
- Replace `[Project Name]` with your project name
- Describe what your project does
- List your technology stack
- Define your solution structure
- Write your 5-6 critical rules

### 2. Agent Personas

Each file in `.claude/agents/` has `[Customize: ...]` placeholders. Replace them:

**archie.md** — your architect's domain:
- What shared library / contracts look like in your stack
- Your database schema conventions
- Your API spec format

**bex.md** — your backend patterns:
- Your API framework (Express, FastAPI, ASP.NET Minimal API, etc.)
- Your database access pattern (repository, ORM, raw SQL)
- Your error handling convention
- Your logging format

**frankie.md** — your frontend patterns:
- Your component library (MudBlazor, shadcn/ui, Vuetify, etc.)
- Your state management approach
- Rules about external dependencies

**sage.md** — your UX context:
- Who your users are (developers? executives? practitioners?)
- Your design principles (dense vs. spacious, playful vs. professional)
- Your component library reference for specs

**quinn.md** — your testing infrastructure:
- Your test framework (xUnit, Jest, pytest, etc.)
- Your integration test approach (containers, mocks, fixtures)
- Your test naming convention

**delta.md** — your infrastructure:
- Your Docker patterns
- Your API gateway (Kong, Nginx, Traefik, API Gateway)
- Your IaC tool (Pulumi, Terraform, CDK)
- Your CI/CD platform (GitHub Actions, GitLab CI, etc.)

**piper.md** — your data pipeline engineer:
- Your data sources (file paths, APIs, formats)
- Your central entity key (NPI, CUSIP, parcel ID, etc.)
- Your warehouse conventions (schema naming, column prefixes)
- Your ETL toolchain (Steampipe + DuckDB + PostgreSQL is the default)
- Works with the `steampoint` skill for interactive pipeline specification

**vera.md** — typically does NOT need customization. Vera's checklist is generic:
- Verify infrastructure, build, tests (twice), services through gateway, git cleanliness
- The only thing to customize is the build/test commands if your stack doesn't use `dotnet test`

### 3. Sprint Task Files

Copy `.claude/tasks/sprint-1.json.example` to `sprint-1.json` and customize:

1. **id**: Use `S{sprint}-{sequence}` convention (S1-001, S1-002, ...)
2. **agent**: Match the filename (without .md) in `.claude/agents/`
3. **depends_on**: List task IDs that must complete first
4. **prompt**: Write detailed, self-contained instructions. The agent has no context beyond this prompt + its persona + CLAUDE.md
5. **done_when**: Verifiable criteria (tests pass, file exists, endpoint responds)

### 4. Sprint Planning Tips

**Sprint 1 should always be:**
- Initialize repo structure (delta)
- Local dev environment (delta)
- Shared contracts (archie)
- UI shell (frankie)
- Shared library tests (quinn)

**Sprint 2 should always be:**
- First real feature (often auth/identity)
- Integration tests that prove the stack works end-to-end

**Subsequent sprints:**
- Group by feature area (one feature per sprint)
- Each sprint: backend service + UI + tests + validation
- Always end with a quinn validation task
- Vera runs automatically after each sprint (built into build.sh) — no need to add her as a task

### 5. Adding/Removing Agents

**To add an agent:**
1. Create `.claude/agents/{name}.md`
2. Use `{name}` in task `"agent"` fields

**To remove an agent:**
1. Delete the `.md` file
2. Reassign its tasks to other agents

**Included specialist agents:**
- `piper.md` — data engineer for Steampipe/DuckDB/PostgreSQL pipelines (use with `steampoint` skill)

**Common additions:**
- `security.md` — security specialist for auth/encryption
- `mobile.md` — mobile developer for native apps
- `ml.md` — ML engineer for model training/serving

### 6. Model and Budget Configuration

The build script supports environment variables:

```bash
CLAUDE_MODEL=sonnet CLAUDE_BUDGET=2.00 ./scripts/build.sh .claude/tasks/sprint-1.json
```

Or pass flags:
```bash
./scripts/build.sh .claude/tasks/sprint-1.json --model sonnet --budget 2.00
```

Defaults: `opus` model, `$5.00` per task.

## Examples by Stack

### Python / FastAPI / React
- archie: Pydantic models, abstract repository classes
- bex: FastAPI routers, SQLAlchemy repositories
- frankie: React + shadcn/ui components
- delta: Docker + Nginx + Alembic migrations + GitHub Actions

### Node / Express / Vue
- archie: TypeScript interfaces, Zod schemas
- bex: Express routes, Prisma repositories
- frankie: Vue 3 + Vuetify components
- delta: Docker + Traefik + Knex migrations + GitHub Actions

### Go / gRPC / Next.js
- archie: Proto definitions, Go interfaces
- bex: gRPC service implementations, GORM repositories
- frankie: Next.js + Tailwind components
- delta: Docker + Envoy + golang-migrate + GitHub Actions

### .NET / Blazor / AWS (SNAPP pattern)
- archie: C# interfaces, DTOs with DataAnnotations
- bex: ASP.NET Minimal API, DynamoDB repositories
- frankie: Blazor WASM + MudBlazor
- delta: Docker + Kong + Pulumi C# + GitHub Actions

### Data Pipeline / Warehouse
- piper: Steampipe CSV config, DuckDB staging, C# ETL, PostgreSQL DDL
- delta: Docker Compose for PostgreSQL, DuckDB infrastructure
- quinn: Data validation queries, row count checks, provenance audits
- vera: Post-load verification (all files loaded, no silent data loss, provenance complete)

### Using the Steampoint Skill

The `steampoint` skill generates a complete data pipeline specification interactively:

```bash
# In Claude Code, invoke the skill:
/steampoint

# Or describe what you need:
"I need a data pipeline for healthcare provider data"
```

The skill walks through 8 structured questions, audits your data files, designs schemas,
and generates sprint task files that `piper` executes via `build.sh`.

**Output files:**
- `docs/plans/<slug>/spec.md` — full specification
- `docs/plans/<slug>/tasks.md` — Ralph-executable tasks
- `docs/plans/<slug>/data_audit.csv` — file inventory with mappings
- `models/*.sql` — PostgreSQL DDL with provenance comments
- `.claude/tasks/sprint-data-*.json` — orchestrator-compatible task files
