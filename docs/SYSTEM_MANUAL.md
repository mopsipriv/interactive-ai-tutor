# Interactive AI Tutor (OAMK) — System Manual

Manual for the OAMK Interactive AI Tutor Telegram bot (supports **TVT2025S-OHJ** in Finnish and **DIN2025S** in English).

## Contents

1. [User Guide](#1-user-guide)
2. [Architecture & Security](#2-architecture--security)
   - [Azure Entra ID (OIDC) Plan](#25-azure-entra-id-oidc-integration-plan)
3. [Switching the LLM Provider](#3-switching-the-llm-provider)
4. [CSC cPouta Deployment & Maintenance](#4-csc-cpouta-deployment--maintenance)

---

## 1. User Guide

### 1.1 Logging in

Send `hi` or `/start` to the bot in Telegram.

- **Teachers** log in with their OAMK **email** and password (e.g. `james.white@oamk.fi`).
- **Students** log in with their **student number** and password (e.g. `H100001`), no email needed.

```text
User: hi
Bot:  🔐 Login to AI Tutor (OAMK)
      Are you a teacher or student?
      Reply: "teacher" or "student"

User: student
Bot:  Enter your student number (e.g. H100001):

User: H100001
Bot:  Enter your password:

User: ********
Bot:  🎓 Welcome, John Smith! You are logged in as student.
      🔒 Security tip: delete your password message from this chat.
```

A few things built into login:
- **Mistyped password:** if you type the wrong password, you don't have to re-enter your role or email — just type the password again. Send `cancel` or `back` anytime to restart.
- **Lockout:** 5 wrong attempts in a row locks login for that chat for 5 minutes.
- **Session timeout:** sessions expire automatically after 24 hours.
- **Password tip:** delete your password message from the Telegram chat after logging in.

### 1.2 Teacher Commands

All of these run directly against MySQL (0 LLM tokens, instant reply) and are logged to `teacher_query_log`. Teachers are assigned to student groups (`group_cohort.idteacher`), so they can only view or modify students in their own groups.

| Command | Finnish / Aliases | What it does |
|---|---|---|
| `students` | `opiskelijat`, `my students` | Lists students in your groups with student numbers and group codes |
| `risk` | `riskit`, `risk report` | Shows risk report based on credit pace and study right end date |
| `requests` | `pyynnöt`, `pending requests` | Pending enrollment requests from your students |
| `approve [id]` | — | Approves request `#id` and enrolls the student (`approve 1`) |
| `reject [id]` | — | Rejects request `#id` (`reject 1`) |
| `analytics` | `analytiikka` | Completion rate and average grade per course |
| `curriculum [code]` | — | Full curriculum by year (`curriculum TVT2025S-OHJ` or `curriculum DIN2025S`) |
| `projects` | `projektit` | Lists OAMK projects and their required prerequisite courses |
| `profile [student]` | — | Student profile by name or H-number (`profile John Smith` or `profile H100001`) |
| `enroll [student] [course]` | — | Enrolls one of your students directly (`enroll H100001 IN00DL12`) |
| `grade [student] [course] [1-5]` | — | Sets grade 1–5 and marks the course completed (`grade H100001 IN00DL12 5`) |
| `morning brief` | `brief`, `weekly brief` | At-risk students + pending requests + current month tutoring reminder (RAG) |
| `stats` | `metrics`, `ai stats` | Live Smart Router stats (deterministic % and estimated tokens saved) |
| `change password` | `vaihda salasana` | 2-step password change (current password → new password, min 6 chars) |
| `menu` / `help` | `valikko`, `/start` | Shows the command menu again |
| `logout` | `/logout`, `kirjaudu ulos` | Logs out |

### 1.3 Student Commands

| Command | Finnish / Aliases | What it does |
|---|---|---|
| `my profile` | `profile`, `profiili` | Your profile, group, study right end date, and credit progress bar |
| `my courses` | `omat kurssit` | Your completed (✅), ongoing (🔄), and planned (📋) courses with grades |
| `courses` | `all courses`, `kurssit` | All 72 OAMK courses grouped by study year |
| `my progress` | `progress`, `study plan` | Your study plan mapped against the degree curriculum |
| `projects` | `my projects`, `projektit` | Checks which projects you are eligible for and which courses are still missing |
| `enroll [course]` | — | Sends an enrollment request to your group tutor (`enroll IN00FA96`) |
| `my requests` | `omat pyynnöt` | Status of your enrollment requests (⏳ pending / ✅ approved / ❌ rejected) |
| `change password` | `vaihda salasana` | 2-step password change |
| `menu` / `help` | `valikko`, `/start` | Shows the command menu |
| `logout` | `/logout`, `kirjaudu ulos` | Logs out |

### 1.4 Asking Free-Text Questions (RAG + LLM)

Any normal question that isn't a menu command goes through local ChromaDB RAG and then to the LLM, so answers are based on the real OAMK text files in `documents/`. Examples:
- *"How do I apply for a study right extension at OAMK?"*
- *"What does course IN00DL11 cover?"*
- *"What should a tutor do in November?"*

---

## 2. Architecture & Security

### 2.1 How the Services Connect

![System Architecture](system_architecture.png)

| Container | Host Port | User / Hardening | What it does |
|---|---|---|---|
| `openclaw-gateway` | `127.0.0.1:18789` | `node`, `cap_drop: NET_RAW, NET_ADMIN`, `no-new-privileges` | Connects Telegram to the router |
| `peppi-router` | `127.0.0.1:8080` | `appuser` (`uid=10001`), `cap_drop: ALL`, `no-new-privileges` | Login FSM, 0-token commands, RAG + Sliding Window, LLM proxy |
| `peppi-mcp` | `127.0.0.1:8000` | `appuser` (`uid=10001`), `cap_drop: ALL`, `no-new-privileges` | FastMCP SSE server (30+ tools) for CLI / MCP clients |
| `peppi-mysql` | None (internal only) | `mysql` | MySQL 8.0 database (`peppi_db`, volume `mysql_data`) |

### 2.2 Login State Machine (FSM)

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> AWAITING_ROLE: hi / start
    AWAITING_ROLE --> AWAITING_IDENTIFIER: teacher or student
    IDLE --> AWAITING_PASSWORD: direct email or H-number
    AWAITING_IDENTIFIER --> AWAITING_PASSWORD: email or student number
    AWAITING_PASSWORD --> AUTHENTICATED: bcrypt ok (saved in MySQL)
    AWAITING_PASSWORD --> AWAITING_PASSWORD: wrong password (<5 tries)
    AWAITING_PASSWORD --> AWAITING_IDENTIFIER: account not found (<5 tries)
    AWAITING_PASSWORD --> LOCKED_5MIN: 5 failed tries
    LOCKED_5MIN --> IDLE: lockout over
    AUTHENTICATED --> CHG_PASS_CURRENT: change password
    CHG_PASS_CURRENT --> CHG_PASS_NEW: current password ok
    CHG_PASS_NEW --> AUTHENTICATED: new bcrypt hash saved
    AUTHENTICATED --> IDLE: logout or 24h TTL
```

### 2.3 Database Tables (`peppi_db`)

Defined in `database/setup.sql`:

| Table | Purpose | Main columns |
|---|---|---|
| `student` | Students and login hashes | `idstudent`, `student_number`, `fname`, `lname`, `email`, `study_right`, `valid_from`, `valid_until`, `password_hash` |
| `teacher` | Teachers and login hashes | `idteacher`, `fname`, `lname`, `email`, `password_hash` |
| `group_cohort` | Study groups assigned to a tutor teacher | `idgroup_cohort`, `group_code`, `idteacher` |
| `student_group` | Links students to their cohort | `idstudent`, `idgroup` |
| `course` | 72 official OAMK courses | `idcourse`, `course_code`, `course_name`, `credit`, `category`, `year_of_study` |
| `curriculum` | TVT2025S-OHJ and DIN2025S curricula | `program_code`, `program_name`, `year_of_study`, `idcourse`, `course_type` |
| `enrollment` | Student courses and grades | `idenrollment`, `idstudent`, `idcourse`, `grade`, `status` |
| `enrollment_request` | Student requests waiting for tutor approval | `idrequest`, `idstudent`, `idcourse`, `status`, `requested_at`, `reviewed_at` |
| `project` / `project_requirement` | Projects and required courses | `idproject`, `project_name`, `description`, `idcourse` |
| `telegram_sessions` | Active Telegram login sessions | `chat_id`, `user_role`, `user_id`, `user_name`, `logged_in_at` |
| `teacher_query_log` | Audit log of teacher actions | `idlog`, `idteacher`, `query_text`, `intent`, `result`, `created_at` |

Note on how enrollment requests work: teachers are linked to **student groups** (`group_cohort.idteacher`), not individual courses, matching the OAMK tutor teacher (*opettajatuutori*) role. When a student requests a course, it goes to their group's tutor.

### 2.4 Security Measures Implemented

- **No public app ports:** all Docker ports are bound to `127.0.0.1` only. In CSC cPouta Security Groups, only `TCP 22 (SSH)` is open (restricted to my `/32` IP).
- **Isolated API keys (`ROUTER_API_KEY`):** OpenClaw authenticates to `peppi-router` with a Bearer token checked via `hmac.compare_digest`. OpenClaw never gets the real `DEEPSEEK_API_KEY`.
- **Non-root containers:** `peppi-router` and `peppi-mcp` run as `appuser` (`uid=10001`) with `cap_drop: ALL` and `no-new-privileges:true`.
- **RBAC / ownership checks:** `verify_student_ownership()` and `verify_request_ownership()` stop teachers from viewing, enrolling, grading, or approving students outside their own groups.
- **Auth & data safety:** `bcrypt` password hashing, passwords masked as `'***'` in logs, `chmod 600` on `.env` and `openclaw.json`, separate `MYSQL_ROOT_PASSWORD` and `DB_PASSWORD`, parameterized SQL queries.
- **OpenClaw lockdown:** dangerous tools (`exec`, `process`, `write`, `edit`, `apply_patch`, `cron`, `subagents`) and group chats are disabled.

### 2.5 Azure Entra ID (OIDC) Integration Plan

Right now the bot uses `bcrypt` passwords in MySQL so it can run standalone without university IT access. For real OAMK production use, password login in Telegram should be replaced with **OAMK Microsoft SSO (Azure Entra ID / OIDC)** so users never type passwords into Telegram.

```mermaid
sequenceDiagram
    participant U as User (Telegram)
    participant SR as Smart Router (FastAPI)
    participant AAD as OAMK Azure Entra ID
    participant DB as MySQL (telegram_sessions)

    U->>SR: /login
    SR->>SR: Create signed state token (chat_id + nonce, 5 min TTL)
    SR-->>U: Send HTTPS OAMK Microsoft login link
    U->>AAD: Log in with OAMK account + MFA
    AAD-->>SR: Redirect GET /auth/entra/callback?code=...&state=...
    SR->>AAD: Exchange code for ID Token (JWT)
    SR->>SR: Verify JWT signature (JWKS), iss, aud, exp, nonce
    SR->>SR: Map claims (email / groups / studentNumber) -> teacher or student
    SR->>DB: Save session in telegram_sessions
    SR-->>U: "✅ Signed in as <Name> via OAMK SSO"
```

**Steps needed when OAMK IT enables it (`agents/auth_entra.py`):**
1. Register an app (`OAMK-AI-Tutor-Bot`) in OAMK's Azure Entra ID tenant with redirect URI `https://<domain>/auth/entra/callback` (behind Caddy/Nginx HTTPS).
2. Add env vars: `AUTH_MODE=entra_id`, `ENTRA_TENANT_ID`, `ENTRA_CLIENT_ID`, `ENTRA_CLIENT_SECRET`, `ENTRA_REDIRECT_URI`, `ENTRA_TEACHER_GROUP_ID`.
3. Verify the returned JWT using `PyJWT` + `PyJWKClient` against Microsoft's JWKS endpoint (`https://login.microsoftonline.com/{ENTRA_TENANT_ID}/discovery/v2.0/keys`).
4. Map roles from claims: staff group (`ENTRA_TEACHER_GROUP_ID`) → `teacher` (matched by email), students → `student` (matched by email or student number).
5. Save `entra_oid` in `telegram_sessions` and disable the Telegram password steps in `smart_router.py`. Later, `peppi_db` can also be swapped for live OAMK Peppi API calls.

---

## 3. Switching the LLM Provider

Because OpenClaw always calls `peppi-router`, changing the LLM provider only takes editing `agents/.env` — no code changes needed.

### 3.1 Provider Settings in `agents/.env`

**DeepSeek (default — cheapest):**
```env
LLM_PROVIDER=deepseek
DEEPSEEK_API_KEY=sk-...
DEEPSEEK_MODEL=deepseek-chat
```

**Groq (very fast):**
```env
LLM_PROVIDER=groq
GROQ_API_KEY=gsk_...
# Smart Router maps deepseek model names -> llama-3.3-70b-versatile automatically
```

**OpenAI:**
```env
LLM_PROVIDER=openai
OPENAI_API_KEY=sk-...
```
*(If using OpenAI, also set the model id in `~/.openclaw/openclaw.json` to e.g. `gpt-4o-mini`.)*

**Local / Custom OpenAI-compatible server (Ollama, vLLM, etc.):**
```env
LLM_PROVIDER=custom
UPSTREAM_LLM_URL=http://<host>:11434/v1/chat/completions
DEEPSEEK_API_KEY=ollama
```

### 3.2 Apply Without Restarting MySQL

```bash
cd ~/interactive-ai-tutor
cp agents/.env .env
chmod 600 agents/.env .env
docker compose -f docker-compose.prod.yml up -d --force-recreate router
curl -s http://127.0.0.1:8080/health
```

### 3.3 OpenClaw Provider Block (`~/.openclaw/openclaw.json`)

OpenClaw should always point to `peppi-router` over the private Docker network:

```json
"models": {
  "providers": {
    "deepseek": {
      "api": "openai-completions",
      "baseUrl": "http://peppi-router:8080/v1",
      "apiKey": "<ROUTER_API_KEY>",
      "models": [
        { "id": "deepseek-v4.1-flash", "name": "deepseek-v4.1-flash" }
      ]
    }
  }
}
```

---

## 4. CSC cPouta Deployment & Maintenance

### 4.1 Setting Up the VM in cPouta

1. **MyCSC:** Log in at `https://my.csc.fi` with Haka, enable **CSC Multi-Factor Authentication** in **Profile**, and create a project with **cPouta** enabled.
2. **SSH Key (`Compute → Key Pairs`):** Create `ai-tutor-key` and save `ai-tutor-key.pem`.
3. **Firewall (`Network → Security Groups`):** Create `ai-tutor-ssh` and allow **only `SSH` (TCP 22)** from your IP (`<your-ip>/32`). No other incoming ports are needed because Telegram uses outbound polling.
4. **Launch VM (`Compute → Instances`):**
   - Image: `Ubuntu-24.04`
   - Flavor: `standard.medium` (80 GB root disk)
   - Security Groups: `default` + `ai-tutor-ssh`
   - Key Pair: `ai-tutor-key`
5. **Floating IP:** Allocate a public IP from `public` and associate it with the VM.

### 4.2 Deploying the Stack

SSH into the server:
```bash
ssh -i ai-tutor-key.pem ubuntu@<FLOATING_IP>
```

Clone and run `deploy_pouta.sh`:
```bash
git clone https://github.com/mopsipriv/interactive-ai-tutor.git ~/interactive-ai-tutor
cd ~/interactive-ai-tutor
chmod +x deploy_pouta.sh
./deploy_pouta.sh
```

The script sets up a **4 GB swapfile** (so `SentenceTransformers` won't hit OOM on a 4 GB RAM instance), installs Docker + Compose, generates random DB and Router passwords into `agents/.env` (`chmod 600`), sets ownership on the `chroma_data` volume for `uid=10001`, and starts `mysql`, `mcp_server`, and `router` via `docker-compose.prod.yml`.

After that, start `openclaw-gateway` in `~/openclaw` on the same Docker network (`interactive-ai-tutor_default`).

> Note: make sure no other local OpenClaw container is running with the same `TELEGRAM_BOT_TOKEN`, otherwise Telegram throws a `409 Conflict`.

### 4.3 Common Server Commands

**Check containers and router health:**
```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
curl -s http://127.0.0.1:8080/health
```

**Watch logs:**
```bash
docker logs -f --tail 50 peppi-router
docker logs -f --tail 50 openclaw-gateway
```

**Pull updates from GitHub:**
```bash
cd ~/interactive-ai-tutor
git pull
docker compose -f docker-compose.prod.yml up -d --build router mcp_server
```

**Backup MySQL:**
```bash
source ~/interactive-ai-tutor/agents/.env
docker exec peppi-mysql mysqldump -u"$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" \
  > ~/backup_peppi_$(date +%F).sql
chmod 600 ~/backup_peppi_*.sql
```

**Update RAG documents:**
Edit or add `.txt` files in `documents/`, recreate the `chroma_data` volume, and restart `peppi-router` — `rag/rag_retriever.py` re-indexes automatically.

**Letting other people test the bot:**
In `~/.openclaw/openclaw.json`, `dmPolicy` is set to `"allowlist"` by default. To let a teacher or other users message the bot, add their Telegram ID to `allowFrom` (or change `dmPolicy` to `"open"`, since login is protected by passwords and rate limiting) and run `cd ~/openclaw && docker compose restart`.

**Saving Billing Units when not needed:**
Use **Shelve Instance** in cPouta to freeze the VM without losing the disk, and **Unshelve Instance** when you need it back — all Docker containers restart automatically (`restart: unless-stopped`).
