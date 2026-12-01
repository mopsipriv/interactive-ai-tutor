# Interactive AI Tutor (OAMK) — System Manual

> Comprehensive operational, user, architectural, and deployment documentation for the **OAMK Interactive AI Tutor** Telegram assistant supporting degree programmes **TVT2025S-OHJ** (Finnish) and **DIN2025S** (English).

---

## Table of Contents

1. [User Guide (Teachers & Students)](#1-user-guide)
2. [Technical Architecture & Security](#2-technical-architecture--security)
   - [Azure Entra ID (OIDC) Production Integration Plan](#25-azure-entra-id-oidc-integration-plan)
3. [LLM Provider & Model Switching Guide](#3-llm-provider--model-switching-guide)
4. [CSC cPouta Deployment & Operations Guide](#4-csc-cpouta-deployment--operations-guide)

---

## 1. User Guide

### 1.1 Logging In & Security Rules

Start a conversation with the Telegram bot by sending `hi` or `/start`.

- **Teachers** log in with their OAMK **email** + **password** (e.g. `james.white@oamk.fi`).
- **Students** log in with their **student number** + **password** (e.g. `H100001`) — no email required.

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

**Built-in login protections:**
- **Password retry UX:** If you mistype your password, the bot keeps your role and email/student number so you only need to re-enter the password. Type `cancel` or `back` at any time to start over.
- **Brute-force protection (Rate Limiting):** After **5 consecutive failed attempts**, login for that Telegram chat is temporarily locked for **5 minutes**.
- **Session expiration (TTL):** Sessions automatically expire after **24 hours**, requiring re-authentication.
- **Password hygiene:** Always delete your password message from Telegram chat history after logging in.

### 1.2 Teacher Commands

All teacher menu commands run deterministically (**0 LLM tokens**, instant response from MySQL) and are automatically recorded in `teacher_query_log`. Teachers can only view/modify students in their **assigned cohorts** (RBAC).

| Command | Aliases / Finnish | Description & Example |
|---|---|---|
| `students` | `opiskelijat`, `my students` | List all students in your cohorts with student numbers and group codes |
| `risk` | `riskit`, `risk report` | Adaptive risk report combining credit pace and study-right buffer |
| `requests` | `pyynnöt`, `pending requests` | List pending course enrollment requests from your students |
| `approve [id]` | — | Approve request `#id` and enroll the student (`approve 1`) |
| `reject [id]` | — | Reject request `#id` (`reject 1`) |
| `analytics` | `analytiikka`, `course analytics` | Course completion percentages and average grades across OAMK courses |
| `curriculum [code]` | — | Full curriculum grouped by year (`curriculum TVT2025S-OHJ` or `curriculum DIN2025S`) |
| `projects` | `projektit` | View all OAMK projects and their required prerequisite courses |
| `profile [student]` | — | Detailed student card by name or number (`profile John Smith` or `profile H100001`) |
| `enroll [student] [course]` | — | Directly enroll one of your students (`enroll H100001 IN00DL12`) |
| `grade [student] [course] [1-5]` | — | Assign a grade 1–5 and mark course completed (`grade H100001 IN00DL12 5`) |
| `morning brief` | `brief`, `weekly brief` | At-risk summary + pending requests + current month RAG tutoring checklist |
| `stats` | `metrics`, `ai stats` | Live Smart Router AI optimization metrics (deterministic ratio & tokens saved) |
| `change password` | `vaihda salasana` | Secure 2-step password change (current password → new password, min 6 chars) |
| `menu` / `help` | `valikko`, `/start` | Re-display the command menu |
| `logout` | `/logout`, `kirjaudu ulos` | End the active Telegram session |

### 1.3 Student Commands

| Command | Aliases / Finnish | Description & Example |
|---|---|---|
| `my profile` | `profile`, `profiili` | Your academic profile, cohort, study right end date, and credit progress bar |
| `my courses` | `omat kurssit` | Your completed (✅), ongoing (🔄), and planned (📋) courses with grades |
| `courses` | `all courses`, `kurssit` | Full catalog of all 72 OAMK courses grouped by study year |
| `my progress` | `progress`, `study plan` | Year-by-year study plan mapped against your degree curriculum |
| `projects` | `my projects`, `projektit` | Check which OAMK projects you are eligible for (or which prerequisites are missing) |
| `enroll [course]` | — | Submit an enrollment request (`enroll IN00FA96` or `enroll Pilvipalvelut`) |
| `my requests` | `omat pyynnöt` | Check approval status (⏳ pending / ✅ approved / ❌ rejected) of your requests |
| `change password` | `vaihda salasana` | Secure 2-step password change |
| `menu` / `help` | `valikko`, `/start` | Re-display the command menu |
| `logout` | `/logout`, `kirjaudu ulos` | End the active Telegram session |

### 1.4 Natural-Language Questions (RAG + AI Assistant)

Once logged in, any free-text question that does not match a structured menu command is answered by the AI assistant grounded in OAMK's official documents via local ChromaDB RAG:

- *"How do I apply for a study right extension at OAMK?"*
- *"What does course IN00DL11 cover and how many credits is it?"*
- *"What tutoring actions should a teacher complete in November?"*
- *"How do thesis and practical training credits work?"*

---

## 2. Technical Architecture & Security

### 2.1 Component Architecture

```mermaid
flowchart TB
    TG["Telegram Cloud API (Outbound Polling)"] <--> OC["openclaw-gateway\n(127.0.0.1:18789, no raw LLM key)"]
    OC -->|"Private Docker Net\nhttp://peppi-router:8080/v1\nBearer ROUTER_API_KEY"| SR["peppi-router (FastAPI, non-root appuser)\nSmart Router + Login FSM + RAG Trimmer"]
    SR -->|"SQL (aiomysql pool)"| DB[("peppi-mysql\nMySQL 8.0, no host port")]
    SR -->|"Local CPU Embeddings\n(all-MiniLM-L6-v2)"| CH[("ChromaDB\nVolume: chroma_data")]
    SR -->|"Semantic Queries Only\n(Trimmed History + RAG)"| LLM["Upstream LLM API\n(DeepSeek / Groq / OpenAI)"]
    MCP["peppi-mcp (FastMCP SSE)\n127.0.0.1:8000, non-root appuser"] --> DB
    MCP --> CH
```

| Service | Container | Network / Ports | User / Hardening | Role |
|---|---|---|---|---|
| **OpenClaw Gateway** | `openclaw-gateway` | `127.0.0.1:18789` (loopback only) | `node`, `cap_drop: NET_RAW, NET_ADMIN`, `no-new-privileges` | Telegram interface & session transport |
| **Smart Router** | `peppi-router` | `127.0.0.1:8080` (loopback only) | `appuser` (`uid=10001`), `cap_drop: ALL`, `no-new-privileges` | Auth FSM, deterministic commands (0 tokens), RAG enrichment, LLM proxy |
| **MCP Server** | `peppi-mcp` | `127.0.0.1:8000` (loopback only) | `appuser` (`uid=10001`), `cap_drop: ALL`, `no-new-privileges` | FastMCP SSE tool server (30+ academic tools) |
| **MySQL 8.0** | `peppi-mysql` | Internal Docker network only (`3306` not published) | `mysql` | Persistent `peppi_db` (`mysql_data` volume) |

### 2.2 Authentication & Login FSM

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> AWAITING_ROLE: hi / start / unknown
    AWAITING_ROLE --> AWAITING_IDENTIFIER: teacher or student
    IDLE --> AWAITING_PASSWORD: direct email or H-number
    AWAITING_IDENTIFIER --> AWAITING_PASSWORD: email (teacher) or H-number (student)
    AWAITING_PASSWORD --> AUTHENTICATED: bcrypt valid (save MySQL session)
    AWAITING_PASSWORD --> AWAITING_PASSWORD: wrong password (<5 fails)
    AWAITING_PASSWORD --> AWAITING_IDENTIFIER: account not found (<5 fails)
    AWAITING_PASSWORD --> LOCKED_5MIN: 5 consecutive failures
    LOCKED_5MIN --> IDLE: lockout expired
    AUTHENTICATED --> CHG_PASS_CURRENT: change password
    CHG_PASS_CURRENT --> CHG_PASS_NEW: current password verified
    CHG_PASS_NEW --> AUTHENTICATED: new bcrypt hash saved
    AUTHENTICATED --> IDLE: logout or 24h TTL expired
```

### 2.3 Database Schema (`peppi_db`)

Defined in `database/setup.sql`:

| Table | Purpose | Key Columns |
|---|---|---|
| `student` | Student records & credentials | `idstudent`, `student_number`, `fname`, `lname`, `email`, `study_right`, `valid_from`, `valid_until`, `password_hash` |
| `teacher` | Teacher records & credentials | `idteacher`, `fname`, `lname`, `email`, `password_hash` |
| `group_cohort` | Study cohorts assigned to teachers | `idgroup_cohort`, `group_code`, `idteacher` |
| `student_group` | Many-to-many student ↔ cohort mapping | `idstudent`, `idgroup` |
| `course` | Official OAMK course catalog (72 courses) | `idcourse`, `course_code`, `course_name`, `credit`, `category`, `year_of_study` |
| `curriculum` | Program curricula (`TVT2025S-OHJ`, `DIN2025S`) | `program_code`, `program_name`, `year_of_study`, `idcourse`, `course_type` |
| `enrollment` | Student course enrollments & grades | `idenrollment`, `idstudent`, `idcourse`, `grade`, `status` (`completed`/`ongoing`/`planned`) |
| `enrollment_request` | Student → teacher enrollment approval workflow | `idrequest`, `idstudent`, `idcourse`, `status`, `requested_at`, `reviewed_at` |
| `project` & `project_requirement` | Projects and course prerequisites | `idproject`, `project_name`, `description`, `idcourse` |
| `telegram_sessions` | Active authenticated Telegram chats | `chat_id`, `user_role`, `user_id`, `user_name`, `logged_in_at` |
| `teacher_query_log` | Audit log of teacher commands & access denials | `idlog`, `idteacher`, `query_text`, `intent`, `result`, `created_at` |

### 2.4 Implemented Security Controls

- **Zero public application ports:** All container host bindings are restricted to `127.0.0.1`; CSC cPouta Security Group allows inbound traffic **only on TCP/22 (SSH)** restricted to the administrator's `/32` IP.
- **API key isolation (`ROUTER_API_KEY`):** OpenClaw authenticates to `peppi-router` via constant-time `hmac.compare_digest` Bearer token validation. The real upstream `DEEPSEEK_API_KEY` never enters the OpenClaw container.
- **Non-root containers & capability dropping:** Both `peppi-router` and `peppi-mcp` run as `appuser` (`uid=10001`) with `cap_drop: [ALL]` and `no-new-privileges:true`.
- **RBAC / IDOR protection:** `verify_student_ownership()` and `verify_request_ownership()` ensure teachers can only inspect profiles, enroll, grade, or approve/reject requests for students belonging to their own cohorts.
- **Credential & secret hygiene:** `bcrypt` password hashing, password masking in router logs (`'***'`), `chmod 600` on all `.env` and `openclaw.json` files, separate `MYSQL_ROOT_PASSWORD` and application `DB_PASSWORD`, and parameterized SQL queries throughout `database/db_connector.py`.
- **OpenClaw sandboxing:** Dangerous agent tools (`exec`, `process`, `write`, `edit`, `apply_patch`, `cron`, `subagents`) and Telegram group chats (`groupPolicy: "disabled"`) are explicitly disabled.

### 2.5 Azure Entra ID (OIDC) Integration Plan

Currently, the bot authenticates users against `bcrypt` password hashes in MySQL for self-contained testing and demonstration. For **full OAMK university production deployment**, password entry in Telegram should be replaced by **OAMK Microsoft Single Sign-On (Azure Entra ID / OpenID Connect)** so passwords never touch Telegram or the bot server.

#### Target OIDC Authentication Flow

```mermaid
sequenceDiagram
    participant U as User (Telegram)
    participant SR as Smart Router (FastAPI)
    participant AAD as OAMK Azure Entra ID
    participant DB as MySQL (telegram_sessions)

    U->>SR: /login
    SR->>SR: Generate signed state token (chat_id + nonce, TTL 5 min)
    SR-->>U: Click to sign in with OAMK Microsoft account (HTTPS link)
    U->>AAD: Authenticate with OAMK Haka / Entra ID + MFA
    AAD-->>SR: Redirect GET /auth/entra/callback?code=...&state=...
    SR->>AAD: Exchange code for ID Token (JWT) using client_id + client_secret
    SR->>SR: Validate JWT signature via Entra JWKS, iss, aud, exp, nonce
    SR->>SR: Map claims (email / groups / extension_studentNumber) -> teacher or student
    SR->>DB: Save session (chat_id, role, user_id, entra_oid, logged_in_at)
    SR-->>U: "✅ Signed in as <Name> via OAMK SSO"
```

#### Implementation Blueprint (`agents/auth_entra.py`)

1. **Azure Portal App Registration (OAMK Tenant):**
   - Register a web application (`OAMK-AI-Tutor-Bot`) under OAMK's Entra ID tenant.
   - Configure Redirect URI: `https://<tutor-domain>.oamk.fi/auth/entra/callback` (TLS terminated via Caddy/Nginx reverse proxy).
   - Request minimal OIDC scopes: `openid`, `profile`, `email`, plus optional group/directory claims.
2. **Environment Variables:**
   ```env
   AUTH_MODE=entra_id
   ENTRA_TENANT_ID=<oamk-tenant-uuid>
   ENTRA_CLIENT_ID=<app-client-uuid>
   ENTRA_CLIENT_SECRET=<key-vault-secret>
   ENTRA_REDIRECT_URI=https://tutor.oamk.fi/auth/entra/callback
   ENTRA_TEACHER_GROUP_ID=<entra-group-uuid-for-staff>
   ```
3. **Token Validation & Role Mapping:**
   - Validate JWT signatures using `PyJWT` + `PyJWKClient` against `https://login.microsoftonline.com/{ENTRA_TENANT_ID}/discovery/v2.0/keys`.
   - Verify `aud == ENTRA_CLIENT_ID`, `iss == https://login.microsoftonline.com/{ENTRA_TENANT_ID}/v2.0`, and `exp`.
   - Map Entra ID claims to local Peppi/DB roles:
     - If `ENTRA_TEACHER_GROUP_ID` is in `claims["groups"]` (or UPN ends with `@oamk.fi` staff domain) → match `teacher.email`, assign `role = "teacher"`.
     - Otherwise → match `student.email` / `extension_studentNumber`, assign `role = "student"`.
4. **Database & Peppi Integration:**
   - Add `entra_oid VARCHAR(64)` to `telegram_sessions` for audit correlation.
   - Drop password prompts from `smart_router.py` when `AUTH_MODE=entra_id`.
   - Long-term: replace static `peppi_db` tables with live read/write calls to OAMK's official Peppi REST API using managed service credentials.

---

## 3. LLM Provider & Model Switching Guide

Because OpenClaw always talks to `peppi-router` via the OpenAI-compatible API, switching the upstream LLM provider requires **zero code changes**.

### 3.1 Supported Providers in `agents/.env`

Edit `~/interactive-ai-tutor/agents/.env` (and copy to `~/interactive-ai-tutor/.env`):

#### Option A: DeepSeek (Default — Best Cost/Quality)
```env
LLM_PROVIDER=deepseek
DEEPSEEK_API_KEY=sk-...
DEEPSEEK_MODEL=deepseek-chat        # or deepseek-reasoner
```

#### Option B: Groq (Ultra-Low Latency)
```env
LLM_PROVIDER=groq
GROQ_API_KEY=gsk_...
# Smart Router automatically maps deepseek model aliases -> llama-3.3-70b-versatile
```

#### Option C: OpenAI
```env
LLM_PROVIDER=openai
OPENAI_API_KEY=sk-...
```
*(When using OpenAI, also update `models.providers.deepseek.models[0].id` or primary model in `~/.openclaw/openclaw.json` to e.g. `gpt-4o-mini`.)*

#### Option D: Custom / Local LLM (Ollama, vLLM, Azure OpenAI)
```env
LLM_PROVIDER=custom
UPSTREAM_LLM_URL=http://<ollama-host>:11434/v1/chat/completions
DEEPSEEK_API_KEY=ollama
```

### 3.2 Applying the Change Without Downtime to MySQL

```bash
cd ~/interactive-ai-tutor
cp agents/.env .env
chmod 600 agents/.env .env
docker compose up -d --force-recreate router
curl -s http://127.0.0.1:8080/health
```

Expected output confirms the active provider:
```json
{"status":"ok","provider":"groq","auth_enabled":true}
```

### 3.3 OpenClaw Configuration Reference (`~/.openclaw/openclaw.json`)

OpenClaw should always point to the internal Smart Router rather than directly to an external LLM:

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

## 4. CSC cPouta Deployment & Operations Guide

### 4.1 Cloud Infrastructure Setup (OpenStack Horizon)

1. **MyCSC Project & MFA:**
   - Log in to `https://my.csc.fi` with OAMK Haka credentials, enable **CSC Multi-Factor Authentication** under **Profile**, and create a student project with the **cPouta** service enabled.
2. **SSH Key Pair (`Compute → Key Pairs`):**
   - Create an SSH key pair (`ai-tutor-key`) and download `ai-tutor-key.pem`.
3. **Security Group (`Network → Security Groups`):**
   - Create `ai-tutor-ssh` and add **only one inbound rule**: `TCP Port 22 (SSH)` from `<your-ip>/32`.
   - Do **not** open ports `80`, `3306`, `8000`, `8080`, or `18789` — Telegram uses outbound polling via HTTPS.
4. **Launch VM (`Compute → Instances`):**
   - **Image:** `Ubuntu-24.04`
   - **Flavor:** `standard.medium` (recommended: ≥4 GB RAM, 80 GB root disk)
   - **Security Groups:** `default` + `ai-tutor-ssh`
   - **Key Pair:** `ai-tutor-key`
5. **Associate Floating IP:**
   - Allocate a public IP from pool `public` and associate it with `ai-tutor-prod`.

### 4.2 Server Bootstrap & Automated Deployment

Connect via SSH:
```bash
ssh -i ai-tutor-key.pem ubuntu@<FLOATING_IP>
```

Run the deployment script (or execute manually):
```bash
git clone https://github.com/mopsipriv/interactive-ai-tutor.git ~/interactive-ai-tutor
cd ~/interactive-ai-tutor
chmod +x deploy_pouta.sh
./deploy_pouta.sh
```

What `deploy_pouta.sh` configures:
1. Creates a **4 GB swapfile** (`/swapfile`, `vm.swappiness=10`) to prevent OOM during local SentenceTransformers embedding loads on 4 GB RAM instances.
2. Installs **Docker CE + Docker Compose plugin**.
3. Creates `agents/.env` from `agents/.env.example` with fresh random `DB_PASSWORD`, `MYSQL_ROOT_PASSWORD`, `ROUTER_API_KEY`, and `GATEWAY_AUTH_TOKEN` (`chmod 600`).
4. Prepares `chroma_data` volume ownership for non-root `uid=10001` (`appuser`).
5. Launches `mysql`, `mcp_server`, and `router` using `docker-compose.prod.yml`.

Then start OpenClaw (`~/openclaw/docker-compose.yml`) connected to `interactive-ai-tutor_default` with `baseUrl: "http://peppi-router:8080/v1"` and `apiKey: "<ROUTER_API_KEY>"`.

> **Important:** Only **one** OpenClaw instance may poll a given `TELEGRAM_BOT_TOKEN` at a time. Stop any local VirtualBox OpenClaw container before starting the CSC cPouta instance.

### 4.3 Day-2 Operations, Updates & Backups

**Check service health & ports:**
```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
curl -s http://127.0.0.1:8080/health
```

**View live logs:**
```bash
docker logs -f --tail 50 peppi-router
docker logs -f --tail 50 openclaw-gateway
```

**Deploy a code update from GitHub:**
```bash
cd ~/interactive-ai-tutor
git pull
docker compose -f docker-compose.prod.yml up -d --build router mcp_server
```

**Backup MySQL database (`peppi_db`):**
```bash
source ~/interactive-ai-tutor/agents/.env
docker exec peppi-mysql mysqldump -u"$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" \
  > ~/backup_peppi_$(date +%F).sql
chmod 600 ~/backup_peppi_*.sql
```

**Update RAG knowledge base:**
1. Add or edit `.txt` files under `~/interactive-ai-tutor/documents/`.
2. Clear the vector collection or recreate the `chroma_data` volume and restart `peppi-router` — `rag/rag_retriever.py` automatically re-indexes all documents on startup/first query.

**Manage Telegram user access (before demo / production):**
- By default, `~/.openclaw/openclaw.json` restricts DMs via `"dmPolicy": "allowlist"`.
- To grant access to evaluators or all OAMK users, either add their Telegram IDs to `channels.telegram.allowFrom` or set `"dmPolicy": "open"` (protected by the bot's own login FSM + rate limiting), then run `cd ~/openclaw && docker compose restart`.

**Pause billing units when idle:**
- In cPouta Horizon, choose **Shelve Instance** to release compute resources while preserving the disk image. Use **Unshelve Instance** to resume — all Docker containers start automatically (`restart: unless-stopped`).
