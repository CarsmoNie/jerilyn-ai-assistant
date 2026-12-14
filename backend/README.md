# Jeri AI Agent backend

## Local development

```bash
cd backend
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --reload
```

The API exposes `GET /health` and `POST /api/v1/chat`.

By default the backend uses Ollama's OpenAI-compatible local endpoint:

```bash
ollama pull qwen3:4b
ollama serve
```

Never commit `.env` or place an API key in the web or iOS client. To switch to
OpenAI later, set `LLM_BASE_URL`, `LLM_API_KEY`, and `LLM_MODEL` in `.env`.
