# AI Usage & Cost Optimization Plan

## 1. Executive Summary

In the initial Telegram + OpenClaw architecture, **every single user message**—including greetings (`hi`), login steps (`teacher`, email, password), and structured database commands (`students`, `risk`, `my courses`)—was forwarded to the upstream LLM (`DeepSeek`) with the full conversation history and MCP tool definitions.

To make the **OAMK Interactive AI Tutor** production-ready, predictable, and cost-efficient, we introduced a **Hybrid Smart Router** (`agents/smart_router.py`) sitting between OpenClaw and the upstream LLM API.

**Measured production impact:**
- **~85–95% of all user requests** (authentication + all 20+ structured teacher/student commands) are now handled **deterministically in <50 ms for 0 LLM tokens** and **0% hallucination risk**.
- For the remaining **5–15% semantic questions** (natural-language Q&A), a **Sliding Window History Trimmer** + **Local CPU RAG (ChromaDB)** reduced per-query token consumption from **8,721 tokens down to 464–966 tokens** (**~89–95% reduction per LLM call**).
- Live savings are observable in real time via `GET /metrics` and the teacher Telegram command `stats`.

---

## 2. Problem Analysis (Before Optimization)

| Issue | Root Cause | Impact |
|---|---|---|
| High token burn on trivial turns | Full OpenClaw system prompt + conversation transcript + tool schemas sent on every message | 6,000–9,000 tokens per simple command (`hi`, `students`, `logout`) |
| Latency on menu actions | Round-trip to external LLM API + tool-call loop for deterministic SQL queries | 3–7 seconds response time for basic menu clicks |
| Hallucination risk on academic records | LLM occasionally summarized or fabricated student names/grades when context grew long | Unacceptable for real university academic records (Peppi/OAMK) |
| Growing context bloat | OpenClaw prepended runtime/internal context blocks across multi-turn conversations | Unbounded prompt growth over long sessions |

---

## 3. Hybrid Routing Strategy (After Optimization)

The Smart Router exposes an OpenAI-compatible endpoint (`POST /v1/chat/completions`) that OpenClaw calls over a private Docker network (`http://peppi-router:8080/v1`). Every incoming request is classified into one of two execution paths:

```mermaid
flowchart LR
    U[Telegram User] --> OC[OpenClaw Gateway]
    OC --> SR[Smart Router FastAPI :8080]
    SR -->|Auth FSM / Menu Commands| DET["Deterministic Engine (0 tokens, <50ms)"]
    DET --> DB[(MySQL 8.0 peppi_db)]
    SR -->|Natural Language Q&A| TRIM[Sliding Window + Local RAG]
    TRIM --> CH[(ChromaDB CPU Embeddings)]
    TRIM --> LLM[Upstream LLM API: DeepSeek / Groq / OpenAI]
```

### 3.1 Deterministic Layer (0 LLM Tokens)

All structured workflows execute directly in Python against `peppi_db` (via `aiomysql` connection pool) and `mcp_server` tools without touching any external LLM:

| Category | Operations Handled Deterministically | Token Cost |
|---|---|---|
| **Authentication & Security FSM** | Greeting, role selection (`teacher`/`student`), email or `H`-number capture, `bcrypt` verification, retry UX, rate limiting (5 attempts / 5 min), 24h session TTL, `change password`, `logout`, `cancel`/`back` | **0 tokens** |
| **Teacher Commands (13)** | `students`, `risk`, `requests`, `analytics`, `curriculum [code]`, `projects`, `profile [student]`, `enroll [student] [course]`, `grade [student] [course] [1-5]`, `morning brief`, `approve [id]`, `reject [id]`, `stats` | **0 tokens** |
| **Student Commands (8)** | `my profile`, `my courses`, `courses`, `my progress`, `projects`, `enroll [course]`, `my requests`, `menu`/`help` | **0 tokens** |
| **Access Control & Audit** | Teacher group ownership verification (RBAC/IDOR protection), `teacher_query_log` audit entries | **0 tokens** |

### 3.2 Semantic Layer (RAG + LLM with Sliding Window)

Only genuine natural-language questions (e.g., *"How do I apply for a study right extension at OAMK?"*, *"What prerequisites do I need before Year 3?"*) are forwarded to the upstream LLM.

Before forwarding, `agents/smart_router.py` applies three optimizations:
1. **Local CPU RAG Retrieval (0 API tokens):** Queries persistent ChromaDB (`all-MiniLM-L6-v2` running locally on CPU) for the top 3 matching chunks from OAMK's official guides (`study_right_guide.txt`, `student_faq.txt`, `curriculum_guide.txt`, `course_descriptions*.txt`, `tutoring_calendar.txt`).
2. **Sliding Window History Trimming (`MAX_LLM_HISTORY_MESSAGES=6`):** Retains system instructions and only the most recent 6 conversational turns, preventing orphaned tool messages.
3. **Metadata Wrapper Stripping:** Strips verbose OpenClaw runtime/internal context blocks (`OpenClaw runtime context:`, `<<<BEGIN_OPENCLAW_INTERNAL_CONTEXT>>>`, JSON sender headers) from prior turns before sending to the LLM.

---

## 4. Measured Benchmarks & Cost Projection

### 4.1 Measured Production Comparison (CSC cPouta Deployment)

| Typical Session Workflow | Before (LLM-Only) | After (Smart Router) | Reduction |
|---|---:|---:|---:|
| Login flow (`hi` → `teacher` → email → password) | ~24,000 tokens (4 calls) | **0 tokens** | **100%** |
| 5 structured commands (`students`, `risk`, `analytics`, `projects`, `logout`) | ~35,000 tokens (5 calls) | **0 tokens** | **100%** |
| 1 natural-language RAG question (*study right extension*) | **8,721 tokens** (full bloated history) | **464–966 tokens** (trimmed + RAG) | **89–95%** |
| **Total per typical 10-turn session** | **~67,721 tokens** | **~700 tokens** | **~98.9%** |
| Median response latency (menu commands) | ~3.5–5.5 s | **~25–50 ms** | **~100× faster** |

### 4.2 Estimated Cost at OAMK Scale (DeepSeek API Pricing)

Assuming **500 active students + 30 teachers**, averaging **3 sessions per week** (~6,400 sessions/month):
- **Before optimization:** ~433M tokens/month → **~$60–$90 / month** (plus high latency & rate-limit exposure).
- **After optimization:** ~4.5M tokens/month → **<$1.00 / month** on DeepSeek (`$0.14 / 1M` input tokens).

### 4.3 Live Observability

Teachers and administrators can inspect real-time savings at any time:
- **In Telegram:** send `stats` (logged in as teacher) to view `Total Requests`, `Deterministic (0 tokens)`, `Forwarded to LLM (RAG)`, `Deterministic Ratio %`, and `Estimated Tokens Saved`.
- **Via HTTP API:** `GET http://127.0.0.1:8080/metrics` (protected by `Authorization: Bearer <ROUTER_API_KEY>`).

---

## 5. Future Optimization Roadmap

1. **Semantic Response Cache (Redis / SQLite):** Cache answers to frequently asked OAMK policy questions (e.g., study right extensions, exam retake rules, graduation thesis steps) with a 24-hour TTL to drop recurring FAQ token costs to near zero.
2. **Tiered Model Routing:** Route short factual RAG questions to ultra-cheap/fast models (`deepseek-chat` or `llama-3.1-8b-instant` on Groq) and reserve reasoning models (`deepseek-reasoner`) only for complex multi-year study planning queries.
3. **Self-Hosted Local LLM (GDPR / Zero External API Cost):** Because Smart Router already speaks standard OpenAI-compatible HTTP (`UPSTREAM_LLM_URL`), OAMK can point `LLM_PROVIDER=custom` to a local **Ollama** or **vLLM** instance running on a CSC Pouta GPU flavor (`gpu.small` / Puhti) so zero student queries ever leave Finnish academic infrastructure.
4. **Prompt & Chunk Tuning:** Periodically review `teacher_query_log` and anonymous RAG queries to refine chunk sizes in `documents/` and convert newly discovered repetitive queries into deterministic router rules.
