from typing import Literal, Optional

from pydantic import BaseModel, Field


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=4000)
    conversation_id: Optional[str] = None


class ChatResponse(BaseModel):
    conversation_id: str
    message: str
    requires_confirmation: bool = False
    confirmation_token: Optional[str] = None


class HealthResponse(BaseModel):
    status: Literal["ok"]
    environment: str
