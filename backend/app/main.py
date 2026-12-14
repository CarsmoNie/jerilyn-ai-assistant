from pathlib import Path
from uuid import uuid4

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from .config import get_settings
from .llm import LLMService
from .schemas import ChatRequest, ChatResponse, HealthResponse

settings = get_settings()
app = FastAPI(title=settings.app_name, version="0.1.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_credentials=True,
    allow_methods=["GET", "POST"],
    allow_headers=["*"],
)
llm = LLMService(settings)


@app.get("/health", response_model=HealthResponse)
async def health() -> HealthResponse:
    return HealthResponse(status="ok", environment=settings.environment)


@app.post(f"{settings.api_prefix}/chat", response_model=ChatResponse)
async def chat(request: ChatRequest) -> ChatResponse:
    """Chat through the configured local or remote OpenAI-compatible model."""
    conversation_id = request.conversation_id or str(uuid4())
    try:
        answer = await llm.reply(request.message)
    except Exception:
        answer = "本地模型暂时不可用，请确认 Ollama 已启动并已下载对应模型。"
    return ChatResponse(
        conversation_id=conversation_id,
        message=answer,
    )


web_directory = Path(__file__).resolve().parents[2] / "web"
if web_directory.is_dir():
    app.mount("/", StaticFiles(directory=web_directory, html=True), name="web")
