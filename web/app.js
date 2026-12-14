// When the PWA is served by FastAPI, use the same origin to avoid localhost/127.0.0.1 CORS mismatches.
const API_BASE = window.JERI_API_BASE || window.location.origin;
const form = document.querySelector("#chat-form");
const input = document.querySelector("#message-input");
const messages = document.querySelector("#messages");
const status = document.querySelector("#status");
let conversationId = null;

function addMessage(role, text) {
  const bubble = document.createElement("div");
  bubble.className = `bubble ${role}`;
  bubble.textContent = text;
  messages.appendChild(bubble);
  bubble.scrollIntoView({ behavior: "smooth", block: "end" });
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const message = input.value.trim();
  if (!message) return;

  addMessage("user", message);
  input.value = "";
  status.textContent = "正在处理…";

  try {
    const response = await fetch(`${API_BASE}/api/v1/chat`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ message, conversation_id: conversationId }),
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const data = await response.json();
    conversationId = data.conversation_id;
    addMessage("assistant", data.message);
    status.textContent = "";
  } catch (error) {
    status.textContent = "暂时连不上服务，请确认 FastAPI 已启动。";
  }
});
