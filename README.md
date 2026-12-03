# Interactive AI Tutor Assistant

An AI-powered tutoring assistant for university tutors and students at OAMK (Oulu University of Applied Sciences). Built with FastAPI Smart Router, LangGraph, FastMCP, ChromaDB RAG, and DeepSeek LLM via OpenClaw, deployed on CSC cPouta. Supports two real degree programs: **TVT2025S-OHJ** (Finnish) and **DIN2025S** (English).

## Docs

- [System Manual](docs/SYSTEM_MANUAL.md) — user guide for teachers and students, architecture, security, Azure Entra ID plan, LLM switching, and CSC cPouta deployment.
- [AI Optimization Plan](docs/AI_OPTIMIZATION_PLAN.md) — how Smart Router handles menu commands with 0 LLM tokens and trims RAG history (8,721 → 464–966 tokens).
- [Research & Technology Choices](docs/RESEARCH.md) — why I chose LangGraph, MCP, MySQL, RAG, and DeepSeek.

## Features

### Teacher
- Monitor student progress, credits, study rights, and risk status
- Enroll students in courses with **prerequisites check** for projects
- Update grades and enrollment status
- Approve or reject student enrollment requests (with ownership verification)
- View curriculum by year (TVT and DIN programs)
- View analytics — course stats, group performance
- **Adaptive risk scoring** combining credit gap and study right buffer
- **Morning Brief on login** — at-risk students + pending requests + calendar hint
- **Fuzzy student search** — find by partial name or student number
- **"Back" to cancel** at any step without losing context
- Query history logging
- Export reports (risk, analytics, courses)

### Student
- View own academic profile and full study plan with progress indicators (✅🔄📋❌)
- Check project eligibility based on completed prerequisites
- Get AI-powered study recommendations (RAG-based)
- Request enrollment in courses
- Track status of enrollment requests
- Ask questions about curriculum, courses, and study guidelines

### Autonomous Scheduler
- **Weekly Brief every Monday at 08:00** — sends Telegram notification automatically
- Runs as a separate process independently of the CLI
- Combines at-risk analysis, pending requests, and calendar reminders

## Tech Stack

| Component | Technology |
|---|---|
| Smart Router (LLM Proxy) | FastAPI (`agents/smart_router.py`), 0-token deterministic FSM + Sliding Window RAG |
| Agent framework | LangGraph 20+ agents, Router pattern |
| LLM | DeepSeek (`deepseek-chat`) — switchable to Groq / OpenAI / Ollama via `.env` |
| MCP server | FastMCP, 33 tools, SSE transport |
| Database | MySQL 8.0 (`peppi_db`), connection pooling, audit log (`teacher_query_log`) |
| Authentication & Security | `bcrypt`, rate limiting (5 attempts / 5 min), 24h session TTL, RBAC/IDOR checks, `ROUTER_API_KEY` Bearer auth |
| RAG | ChromaDB (persistent volume) + `sentence-transformers` (CPU-only `all-MiniLM-L6-v2`), auto-indexing |
| Telegram | OpenClaw gateway (private Docker network, loopback-only host bindings) |
| Scheduler | APScheduler (AsyncIOScheduler), cron trigger |
| Infrastructure | Docker (non-root `appuser`, `cap_drop: ALL`), CSC cPouta cloud, GitHub Actions CI/CD |

## Programs in the System

**TVT2025S-OHJ** — Tietotekniikan tutkinto-ohjelma, Ohjelmistokehitys
- 4 years, 240 credits, taught in Finnish
- 36 real courses with official codes (IN00CS84, IN00DL11, etc.)

**DIN2025S** — Degree Programme in Information Technology
- 4 years, 240 credits, taught in English
- 34 courses with official OAMK codes (ID00CS34, ID00EK08, etc.)

## Database

- **15 students** (10 TVT + 5 DIN) with realistic progress scenarios
- **10 teachers** across 4 group cohorts (TVT24SPO, TVT25SPO, AVOVAY25S, DIN25SPO)
- **72 courses** from official OAMK curriculum
- **3 projects** with prerequisite checks (AI Chatbot, Web App, Mobile App)
- **42 enrollments** with realistic grade distribution


## Commands

### Teacher
```
profile       — Student profile (fuzzy search by name or number)
course        — Students in a specific course
enroll        — Enroll student in a course (with prerequisites check)
grade         — Update student grade (1-5)
status        — Update enrollment status
group         — All students in a group
bulk          — Enroll entire group in a course
courses       — All available courses
curriculum    — Program curriculum by year (TVT2025S-OHJ / DIN2025S)
analytics     — Course or group analytics
risk          — Adaptive risk report (credit gap + study right buffer)
history       — Teacher query history
ask           — RAG-powered question answering
export        — Export reports to file
requests      — Pending/approve/reject enrollment requests
me            — Teacher profile and groups
morning_brief — On-demand morning brief summary
password      — Change password
help          — Show all commands
exit          — Logout
```

### Student
```
profile      — Own academic profile
eligibility  — Project eligibility check
recommend    — AI course recommendations
courses      — All available courses
plan         — Full study plan with progress (✅🔄📋❌)
ask          — RAG-powered question answering
request      — Request enrollment in a course
my_requests  — Track enrollment request status
password     — Change password
help         — Show all commands
exit         — Logout
```

## Risk Scoring Algorithm

The system uses adaptive risk scoring combining two factors as specified in the project assignment:

```
credits_remaining = 240 - credits_earned
months_needed = credits_remaining / 5  (60 credits/year = 5/month)
months_left = (valid_until - today).days / 30
buffer = months_left - months_needed
completion_rate = credits_earned / credits_expected_now
```

Example from assignment specification:
- Student A: 100/240 credits, 12 months left → buffer = -11 months → 🔴 Critical
- Student B: 235/240 credits, 12 months left → buffer = +11 months → 🟢 On track

## RAG Knowledge Base

The system uses RAG (Retrieval-Augmented Generation) with real OAMK course descriptions:

- `course_descriptions.txt` — DIN2025S course descriptions (English)
- `course_descriptions_tvt.txt` — TVT2025S-OHJ course descriptions (Finnish)
- `curriculum_guide.txt` — Program structure and prerequisites
- `student_faq.txt` — Student FAQ with real course codes
- `study_right_guide.txt` — Study right and credit pace guidelines
- `tutoring_calendar.txt` — Month-by-month tutoring calendar with system commands

Smart chunking: documents with `---` separators are chunked per course/section, others use character-based chunking with 50-character overlap.

## Getting Started

### Prerequisites
- Docker and Docker Compose
- OpenClaw (for Telegram integration)

### Setup
```bash
git clone https://github.com/mopsipriv/interactive-ai-tutor.git
cd interactive-ai-tutor
cp agents/.env.example agents/.env  # fill in your credentials
cp agents/.env .env
docker compose up -d
```

### Run CLI
```bash
docker compose run --rm app
```

### Run Telegram bot
```bash
cd ~/openclaw && docker compose up -d
./update_mcp_ip.sh
docker network connect interactive-ai-tutor_default openclaw-openclaw-gateway-1
# Bot is now active in Telegram
```

### Run scheduler (optional)
```bash
docker compose run --rm app python run_scheduler.py
```

### Services
| Container | Description | Host Binding |
|---|---|---|
| `peppi-mysql` | MySQL 8.0 database (`mysql_data` volume) | Internal network only |
| `peppi-mcp` | FastMCP server (SSE, non-root `appuser`) | `127.0.0.1:8000` |
| `peppi-router` | Smart Router FastAPI proxy (non-root `appuser`, Bearer auth) | `127.0.0.1:8080` |
| `openclaw-gateway` | OpenClaw Telegram gateway (`http://peppi-router:8080/v1`) | `127.0.0.1:18789` |
| `peppi-app` | Local LangGraph CLI app (excluded in `docker-compose.prod.yml`) | — |

### Production Deployment (CSC cPouta)
```bash
./deploy_pouta.sh
# Or directly:
docker compose -f docker-compose.prod.yml up -d --build
```
See [Section 4 of `docs/SYSTEM_MANUAL.md`](docs/SYSTEM_MANUAL.md#4-csc-cpouta-deployment--operations-guide) for full OpenStack setup, Security Group rules, and MySQL backup commands.

### Default credentials (demo)
| Role | Email / Number | Password |
|---|---|---|
| Teacher | james.white@oamk.fi | password123 |
| Student | H100001 | password123 |


## Screenshots

### CLI — Morning Brief on teacher login
![Morning Brief](docs/morning_brief.png)

### Telegram — Teacher login and menu
![Telegram Login](docs/telegram_login_teacher.png)

### Telegram — Risk report
![Telegram Risk](docs/telegram_risk_teacher.png)

### Telegram — Student login and menu
![Telegram Student](docs/telegram_student.png)

## System Architecture

![System Architecture](docs/system_architecture.png)

## Agent Flow

![LangGraph Agent Flow](docs/langgraph_agent_flow.png)

## Database Schema (ERD)

![ERD](docs/erd.png)


### Core Agents (as specified in project assignment)

**Calendar Agent** (`calendar_agent`)
Understands the tutoring calendar via RAG. Retrieves relevant actions and reminders for the current month from the knowledge base.

**Progress Analysis Agent** (`progress_analysis_agent`)
Analyzes student credit accumulation and progression pace. Calculates expected vs actual credits based on enrollment date.

**Study Right Agent** (`study_right_agent`)
Monitors study right expiry dates and combines them with remaining credits using the buffer formula to assess real urgency.

**Recommendation Agent** (`recommendation_agent`)
Generates personalized study recommendations based on student progress, completed courses, and curriculum requirements.

**Communication Agent** (`communication_agent`)
Creates summaries and messages for tutors. Generates the Morning Brief combining at-risk data, pending requests, and calendar hints.

### Additional Agents (beyond specification)

| Agent | Purpose |
|---|---|
| `fetch_students_agent` | Loads students for teacher's groups with credit calculations |
| `eligibility_agent` | Checks project prerequisites against completed courses |
| `enroll_agent` | Enrolls student in a course via MCP tool |
| `grade_agent` | Updates student grade via MCP tool |
| `profile_agent` | Retrieves full student academic profile |
| `curriculum_agent` | Shows program curriculum by year (TVT/DIN) via RAG |
| `analytics_report_agent` | Course and group performance analytics |
| `rag_agent` | RAG-powered Q&A using course descriptions and guidelines |
| `request_course_agent` | Student enrollment request submission |
| `handle_request_agent` | Teacher approval/rejection with ownership verification |
| `morning_brief_agent` | Autonomous morning summary for teachers on login |
| `student_plan_agent` | Full study plan with progress indicators |

### Agent Flow

```
Input → router_by_command
   │
   ├── risk/eligibility/recommend
   │      └── fetch_students → progress_analysis → study_right
   │                        → eligibility → calendar → risk_report
   │                        → status → analytics → recommendation
   │                                             → communication
   │
   ├── Teacher CRUD commands
   │      └── enroll / grade / status_update / bulk_enroll / ...
   │
   ├── Student commands
   │      └── profile → student_recommendation
   │          plan / eligibility / ask / request / my_requests
   │
   └── Shared
          └── curriculum / courses / rag / morning_brief
```

### Why LangGraph over a simple chatbot

A traditional chatbot processes one question and returns one answer. LangGraph models the workflow as a directed graph where each node is a specialized agent with a specific responsibility. This allows:

- **Parallel concerns** — study rights and credit progress analyzed by separate agents
- **Conditional routing** — different commands trigger different agent chains
- **State persistence** — shared `State` TypedDict passes data between agents without re-querying the database
- **Extensibility** — new agents added as graph nodes without modifying existing logic

## Security

- Passwords hashed with bcrypt (`$2b$12$...`), password values masked in logs
- Login rate limiting (5 failed attempts → 5 minute lockout) and 24-hour session TTL
- Teachers can only view, enroll, grade, or approve requests for students in their own groups (`group_cohort.idteacher`)
- Teacher commands logged to `teacher_query_log` for auditing
- Bearer token (`ROUTER_API_KEY`) between OpenClaw and Smart Router — OpenClaw does not have the real DeepSeek API key
- Non-root Docker containers (`appuser`, `cap_drop: ALL`, `no-new-privileges`), all ports bound to `127.0.0.1` only (MySQL internal only)
- MySQL connection pooling (`aiomysql.create_pool`, maxsize=10) and parameterized SQL queries
- Input validation on grades (1-5), statuses, request IDs
- "Back" / "cancel" at any input step
- OpenClaw: Telegram allowlist, group chats disabled, dangerous tools (`exec`, `write`, `edit`, `cron`) denied

## CI/CD

GitHub Actions pipeline runs on push to `main` and `rag-implementation` branches:
- Lint and syntax checks
- Docker build verification

## Project Status

- ✅ LangGraph 20+ agents with Router pattern
- ✅ FastMCP server with 30+ tools (SSE transport)
- ✅ Smart Router (`agents/smart_router.py`) — 0-token deterministic login & menu commands + Sliding Window RAG
- ✅ MySQL database with real TVT + DIN curriculum (72 courses)
- ✅ bcrypt authentication, teacher/student roles, rate limiting (5 attempts / 5 min), 24h session TTL, `change password`
- ✅ RAG system with official OAMK course descriptions (persistent `chroma_data` volume, auto-indexing)
- ✅ Smart chunking (separator-based + character-based fallback)
- ✅ Enrollment requests workflow with group tutor ownership verification
- ✅ Analytics, risk reports, curriculum, project eligibility (`projects`), live router metrics (`stats`)
- ✅ Adaptive risk scoring (credit gap + study right buffer)
- ✅ Morning Brief on demand & weekly scheduler (APScheduler)
- ✅ Fuzzy student search (partial name or student number)
- ✅ "Back" / "cancel" at any input step
- ✅ Docker hardening (non-root `appuser`, `cap_drop: ALL`, `127.0.0.1` bindings, `ROUTER_API_KEY`)
- ✅ Deployed 24/7 on CSC cPouta cloud (`docker-compose.prod.yml`, `deploy_pouta.sh`)
- ✅ 17 automated unit tests (`test_smart_router.py`) + GitHub Actions CI/CD
- ✅ OpenClaw + Telegram bot connected over private Docker network
- ✅ Full documentation (`docs/SYSTEM_MANUAL.md`, `docs/AI_OPTIMIZATION_PLAN.md`, `docs/RESEARCH.md`)