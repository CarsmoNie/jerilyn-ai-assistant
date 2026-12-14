from openai import AsyncOpenAI

from .config import Settings


class LLMService:
    def __init__(self, settings: Settings) -> None:
        self.provider = settings.llm_provider
        self.model = settings.llm_model
        self.client = AsyncOpenAI(
            api_key=settings.llm_api_key,
            base_url=settings.llm_base_url,
        )

    async def reply(self, message: str) -> str:
        response = await self.client.chat.completions.create(
            model=self.model,
            messages=[
                {
                    "role": "system",
                    "content": "你是 Jeri，一名面向中国用户的私人生活助手。回答简洁、自然；涉及付款或下单时必须先请求用户明确确认。",
                },
                {"role": "user", "content": message},
            ],
            temperature=0.7,
        )
        return response.choices[0].message.content or "我暂时没有生成有效回复。"
