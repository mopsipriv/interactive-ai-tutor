# AI Usage and Token Optimization Plan

## 1. The Problem Before

When I first connected the Telegram bot through OpenClaw, **every single message** went to the DeepSeek API — even simple things like `hi`, typing `teacher`, entering email/password, or running `students` and `risk`.

Because OpenClaw includes the system prompt, conversation history, and MCP tool schemas in every request, this caused a few problems:
- **Too many tokens wasted on simple commands:** 6,000–9,000 tokens per message just to open a menu or list 5 students.
- **Slow replies:** 3–6 seconds for a basic database query.
- **Hallucination risk:** when the chat history got long, the LLM could sometimes make up student names or grades instead of calling the database.
- **Growing context:** OpenClaw adds internal runtime metadata blocks to messages, so the prompt kept getting bigger over a session.

---

## 2. How I Fixed It: Smart Router (`agents/smart_router.py`)

To solve this, I added a lightweight **FastAPI Smart Router** (`peppi-router`, port `8080`) between OpenClaw and the LLM API. It speaks the standard OpenAI `/v1/chat/completions` format, so OpenClaw talks to it over the private Docker network (`http://peppi-router:8080/v1`) without needing any changes to OpenClaw itself.

Every message now takes one of two paths:

```mermaid
flowchart LR
    U[Telegram User] --> OC[OpenClaw Gateway]
    OC --> SR[Smart Router :8080]
    SR -->|Login / Menu commands| DET["Python + MySQL (0 tokens, ~30ms)"]
    DET --> DB[(MySQL 8.0 peppi_db)]
    SR -->|Free-text questions| TRIM[Sliding Window + Local RAG]
    TRIM --> CH[(ChromaDB on CPU)]
    TRIM --> LLM[DeepSeek / Groq / OpenAI]
```

### Path 1: Deterministic commands (0 LLM tokens)

If the message is part of login or matches a known command, Smart Router handles it directly in Python using `database/db_connector.py` and the tool functions from `mcp_server.py`. No LLM call is made at all:

| Group | Handled without LLM | Token cost |
|---|---|---|
| **Login & Auth** | `hi`, role choice (`teacher`/`student`), email or student number, `bcrypt` password check, retry on typo, 5-attempt lockout, 24h session TTL, `change password`, `logout`, `cancel`/`back` | **0 tokens** |
| **Teacher commands (13)** | `students`, `risk`, `requests`, `analytics`, `curriculum [code]`, `projects`, `profile [student]`, `enroll`, `grade`, `morning brief`, `approve [id]`, `reject [id]`, `stats` | **0 tokens** |
| **Student commands (8)** | `my profile`, `my courses`, `courses`, `my progress`, `projects`, `enroll [course]`, `my requests`, `menu`/`help` | **0 tokens** |
| **Security & Logging** | Teacher group ownership checks (`verify_student_ownership`, `verify_request_ownership`), writing actions to `teacher_query_log` | **0 tokens** |

### Path 2: Free-text questions (RAG + Sliding Window)

Only real natural-language questions (like *"How do I apply for a study right extension at OAMK?"* or *"What does course IN00DL11 cover?"*) get forwarded to DeepSeek.

Before sending them to the LLM, Smart Router does three things to keep token usage small:
1. **Local RAG search (0 API tokens):** Searches ChromaDB locally on CPU (`all-MiniLM-L6-v2`) and pulls the top 3 relevant chunks from `documents/*.txt` and `rag/study_right_guide.txt`.
2. **Sliding Window (`MAX_LLM_HISTORY_MESSAGES=6`):** Only keeps the system prompt and the last 6 messages instead of sending the whole chat history.
3. **Strips OpenClaw metadata:** Removes OpenClaw's internal runtime blocks (`OpenClaw runtime context:`, `<<<BEGIN_OPENCLAW_INTERNAL_CONTEXT>>>`, and JSON sender headers) from older turns before forwarding.

---

## 3. Real Numbers From Testing (CSC cPouta)

Here is what I measured before and after adding Smart Router and the Sliding Window:

| Action in a typical session | Before (LLM only) | After (Smart Router) | Savings |
|---|---:|---:|---:|
| Login (`hi` → `teacher` → email → password) | ~24,000 tokens (4 calls) | **0 tokens** | **100%** |
| 5 menu commands (`students`, `risk`, `analytics`, `projects`, `logout`) | ~35,000 tokens (5 calls) | **0 tokens** | **100%** |
| 1 RAG question (*study right extension*) | **8,721 tokens** (full history) | **464–966 tokens** (trimmed + RAG) | **~89–95%** |
| **Total for a 10-message session** | **~67,721 tokens** | **~700 tokens** | **~98.9%** |
| Response time for menu commands | 3.5–5.5 sec | **~30 ms** | **~100x faster** |

### Rough cost at OAMK scale

With 500 students and 30 teachers doing around 3 sessions per week (~6,400 sessions/month):
- **Before:** ~433M tokens/month → roughly **$60–$90 / month**.
- **After:** ~4.5M tokens/month → **under $1 / month** with DeepSeek (`$0.14` per 1M input tokens).

### Checking live stats

Teachers can check the actual savings right inside Telegram with the `stats` command (or via `GET http://127.0.0.1:8080/metrics` with the `ROUTER_API_KEY` Bearer token). It shows total requests, how many were handled for 0 tokens, how many went to the LLM, and estimated tokens saved.

---

## 4. What Could Be Improved Next

1. **FAQ response cache:** Cache answers to common OAMK policy questions (study right extensions, exam retakes, thesis rules) for 24 hours so repeated questions don't hit the LLM at all.
2. **Model routing by complexity:** Keep fast/cheap models (`deepseek-chat` or Groq `llama-3.3-70b-versatile`) for normal Q&A and only use heavier reasoning models if a student asks for a complex multi-year study plan.
3. **Local LLM on CSC Pouta GPU (GDPR):** Since Smart Router uses a standard OpenAI-compatible URL (`UPSTREAM_LLM_URL`), OAMK could point it to a self-hosted **Ollama** or **vLLM** server inside CSC. That way no student data ever leaves Finland and API cost drops to zero.
4. **Tuning RAG chunks:** Review `teacher_query_log` over time to spot new common questions and either improve the docs in `documents/` or turn frequent queries into deterministic commands.
