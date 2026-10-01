import os
import smtplib
from fastapi import Request
from dotenv import load_dotenv
from fastapi import File, Form, UploadFile
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from typing import Any, List, Literal, Optional
from email.message import EmailMessage
from pydantic import BaseModel
from starlette.responses import StreamingResponse, JSONResponse, HTMLResponse
from langchain_core.messages import AIMessage
from src.nodes import Nodes
from src.states import extract_text_content
from src import db as db_utils
from src.utils import Utils


class ChatMessage(BaseModel):
    """A single chat message."""
    role: Literal["user", "assistant", "system"]
    content: str


class ChatRequest(BaseModel):
    """A chat request containing multiple messages."""
    messages: List[ChatMessage]
    conversation_id: Optional[str] = None
    force_search: Optional[bool] = None


# class ChatResponse(BaseModel):
#     """A chat response containing a single message."""
#     message: ChatMessage


MAX_INPUT_TEXT_LENGTH = 262000
EXCESSIVE_INPUT_MESSAGE = (
    "Ita-boot nia testu barak loos. Favór redús ka fahe tiha ba fixeiru rua ka tolu hodi "
    "Labadain bele fó resposta ida-ne'ebé di'ak liu. "
    "Ita-boot presiza hahú fali ho 'konversa foun' atu ha'u bele fó resposta ba ita-nia pedidu."
)

def validate_input_text(text: Any) -> str:
    """Reject oversized user input before it reaches the model."""
    normalized = extract_text_content(text)
    if len(normalized) > MAX_INPUT_TEXT_LENGTH:
        return EXCESSIVE_INPUT_MESSAGE
    return normalized


class AuthRequest(BaseModel):
    """User authentication request."""
    email: str
    password: str
    name: Optional[str] = None


class UserOut(BaseModel):
    """User output model."""
    id: int
    email: str
    name: str
    token: str
    avatar_url: Optional[str] = None
    is_active: bool


class GoogleAuthRequest(BaseModel):
    """Google authentication request."""
    email: str
    name: Optional[str] = None
    image: Optional[str] = None
    provider_id: Optional[str] = None


class AppleAuthRequest(BaseModel):
    """Apple authentication request.

    The frontend is expected to perform the Sign in with Apple flow
    and send the resulting profile data (email, name if available,
    avatar if available, and a stable provider_id) to this endpoint.
    """
    email: str
    name: Optional[str] = None
    image: Optional[str] = None
    provider_id: Optional[str] = None


class ProfileUpdateRequest(BaseModel):
    """Request model for updating basic profile information.

    For now we only allow changing the display name. The token and
    user_id are used together to verify that the caller is updating
    their own account.
    """
    user_id: int
    token: str
    name: str


class DeleteAccountRequest(BaseModel):
    """Request model for deleting the currently authenticated account."""
    user_id: int
    token: str


class ResendConfirmRequest(BaseModel):
    """Request model for resending an email confirmation link."""
    email: str


class ChatPayload(BaseModel):
    """Payload for saving a chat."""
    user_id: int
    chat_id: Optional[int] = None
    messages: List[ChatMessage]


class ChatListResponse(BaseModel):
    """Response model for listing chats."""
    chats: List[dict]


class MessageInteractionRequest(BaseModel):
    """Request model for recording a message interaction.

    The `action` field controls whether we add or remove a given
    interaction for a user, so the frontend can toggle likes/dislikes
    and keep the database counts in sync.
    """
    message_id: int
    interaction_type: Literal["like", "dislike", "copy"]
    user_id: Optional[int] = None
    action: Literal["add", "remove"] = "add"


class MessageInteractionCountsResponse(BaseModel):
    """Response model for message interaction counts."""
    message_id: int
    likes: int
    dislikes: int
    copies: int


"""HTTP API server for Labadain LIX-R361."""

# Basic list of known temporary / disposable email providers.
# This is intentionally small and can be expanded as needed.
TEMP_EMAIL_DOMAINS = {
    "mailinator.com",
    "10minutemail.com",
    "tempmail.com",
    "guerrillamail.com",
    "yopmail.com",
    "trashmail.com",
    "dispostable.com",
    "maildrop.cc",
    "fakeinbox.com",
    "getnada.com",
    "veedraw.com",
    "temp-mail.org",
    "throwawaymail.com",
    "mytemp.email",
    "mailcatch.com",
    "spambox.us",
    "mintemail.com",
    "emailondeck.com",
    "tempinbox.com",
    "anonymbox.com",
    "sharklasers.com",
    "spamgourmet.com",
    "disposablemail.com",
    "mailnesia.com",
    "easytrashmail.com",
    "trashmail.net",
    "tempemail.co",
    "getairmail.com",
    "mail-temporaire.fr",
    "lazymail.me",
    "tempmailaddress.com",
    "temp-mail.io",
    "0wnd.net",
    "spambox.info",
    "mail-temp.com",
    "binkmail.com",
    "mailtothis.com",
    "fake-mail.net",
    "tempemail.net",
    "mailfreeonline.com",
    "gopicta.com",
}


def is_temp_email(email: str) -> bool:
    """Return True if the email belongs to a known temp/disposable provider."""

    if "@" not in email:
        return False
    domain = email.split("@", 1)[1].lower()
    # Direct domain match or subdomain of a known provider.
    return any(domain == d or domain.endswith("." + d) for d in TEMP_EMAIL_DOMAINS)


app = FastAPI(title="Labadain Agent API", version="0.1.0")

# CORS for frontend apps (configure origins as needed)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Initialize the agent and database once; the graph is compiled on creation
# Load environment variables from .env (if present) before reading config
load_dotenv()

db_utils.init_db()
nodes = Nodes()
graph = nodes.graph()


SMTP_HOST = os.getenv("SMTP_HOST")
SMTP_PORT = int(os.getenv("SMTP_PORT", "587"))
SMTP_USER = os.getenv("SMTP_USER")
SMTP_PASS = os.getenv("SMTP_PASS")
EMAIL_FROM = os.getenv("EMAIL_FROM") or SMTP_USER or "no-reply@example.com"
EMAIL_CONFIRM_URL_BASE = os.getenv("EMAIL_CONFIRM_URL_BASE", "http://localhost:8000/auth/confirm-email")


def send_confirmation_email(to_email: str, token: str) -> None:
    """Send an email confirmation link to the user.

    If SMTP is not configured, log the URL so it can be used manually.
    """
    confirm_url = f"{EMAIL_CONFIRM_URL_BASE}?token={token}"

    # Always log the confirmation URL so it can be used manually during
    # development or when email delivery is unreliable.
    print(f"[INFO] Confirmation URL for {to_email}: {confirm_url}")

    if not SMTP_HOST or not SMTP_USER or not SMTP_PASS:
        # Fallback: skip SMTP but keep the URL available in logs.
        print("[WARN] SMTP not fully configured; skipping actual email send.")
        print(f"[DEBUG] SMTP_HOST={SMTP_HOST}, SMTP_USER={SMTP_USER}, SMTP_PORT={SMTP_PORT}")
        return

    msg = EmailMessage()
    msg["Subject"] = "Labadain - Favór ida konfirma ita-nia email"
    msg["From"] = EMAIL_FROM
    msg["To"] = to_email
    body = (
        "Loron di'ak!\n\n"
        "Favór klik iha link tuirmai ne'e atu konfirma ita-nia email hodi bele asesu ba Labadain LIX-R361:\n"
        f"{confirm_url}\n\n"
        "Se ita-boot la husu atu kria konta iha Labadain, favór ignora mensajen ida-ne'e.\n\n"
        "Email ida-ne'e haruka automátiku hosi Labadain LIX-R361, favór lalika responde.\n\n"
        "Obrigadu barak,\n"
        "Equipa Labadain LIX-R361"
    )
    msg.set_content(body)

    with smtplib.SMTP(SMTP_HOST, SMTP_PORT) as server:
        server.starttls()
        server.login(SMTP_USER, SMTP_PASS)
        server.send_message(msg)
        print(f"[INFO] Confirmation email sent to {to_email} via {SMTP_HOST}:{SMTP_PORT}")


@app.get("/health")
def health() -> JSONResponse:
    return JSONResponse({"status": "ok"})


@app.post("/auth/signup", response_model=UserOut)
def auth_signup(req: AuthRequest):
    # Reject signups using temporary/disposable email providers.
    if is_temp_email(req.email):
        raise HTTPException(status_code=400, detail="Labadain la aseita ita-boot nia email.")

    user = db_utils.create_user(req.email, req.name or req.email.split("@")[-1], req.password)
    if not user:
        raise HTTPException(status_code=400, detail="Konta ida-ne'e iha tiha ona.")
    # Newly created local users start as inactive until they confirm email.
    confirmation_token = db_utils.create_email_confirmation_token(user["id"])
    # Try to send the confirmation email synchronously. If this fails, roll
    # back the user creation so we don't keep accounts that cannot receive
    # the confirmation link.
    try:
        send_confirmation_email(req.email, confirmation_token)
    except Exception as e:
        print(f"[ERROR] La konsege haruka email konfirmasaun nian: {e}")
        db_utils.delete_user(user["id"])
        raise HTTPException(
            status_code=500,
            detail="Tanba kestaun téknika, ami seidauk konsege haruka email konfirmasaun nian ba ita-nia email. Favór koko filafali iha minutu balu nia laran ka uza konta Google.",
        )
    token = db_utils.create_token(user["id"])
    return {**user, "token": token}


@app.post("/auth/login", response_model=UserOut)
def auth_login(req: AuthRequest):
    user = db_utils.verify_user(req.email, req.password)
    if not user:
        raise HTTPException(status_code=401, detail="Kredensiál laloos")
    if not user.get("is_active", True):
        raise HTTPException(status_code=403, detail="Favór ida konfirma ita-nia email hodi bele halo login!")
    token = db_utils.create_token(user["id"])
    return {**user, "token": token}


@app.post("/auth/resend-confirmation")
def resend_confirmation(req: ResendConfirmRequest):
    """Resend the email confirmation link for a local user.

    This is intended for users who created an account but have not yet
    confirmed their email and can't log in.
    """
    user = db_utils.get_user_by_email(req.email)
    if not user:
        raise HTTPException(status_code=404, detail="Konta ho email ida-ne'e la hetan.")

    if user.get("is_active", False):
        raise HTTPException(status_code=400, detail="Konta ida-ne'e konfirma tiha ona.")

    token = db_utils.create_email_confirmation_token(user["id"])
    try:
        send_confirmation_email(user["email"], token)
    except Exception as e:
        print(f"[ERROR] La konsege haruka fali email konfirmasaun nian: {e}")
        raise HTTPException(
            status_code=500,
            detail="La konsege haruka fali email konfirmasaun nian. Favór koko fali iha minutu balu nia laran.",
        )

    return {"message": "Link konfirmasaun foun haruka tiha ona ba ita-nia email ho susesu. Favór hare ita-nia inbox (nomós iha spam/junk folder"}


@app.post("/auth/profile/update", response_model=UserOut)
def update_profile(req: ProfileUpdateRequest):
    """Update the current user's basic profile information.

    We verify that the provided token belongs to the same user_id.
    Only the display name is editable at the moment.
    """
    token_user = db_utils.get_user_by_token(req.token)
    if not token_user or token_user["id"] != req.user_id:
        raise HTTPException(status_code=401, detail="Token la válidu ba konta ida-ne'e.")

    updated_user = db_utils.update_user_name(req.user_id, req.name)
    if not updated_user:
        raise HTTPException(status_code=500, detail="La konsege atualiza profil.")

    # Ensure is_active flag is present for the response model
    if "is_active" not in updated_user:
        updated_user["is_active"] = True

    # Reuse the existing token; the client remains logged in
    return {**updated_user, "token": req.token}


@app.post("/auth/delete-account")
def delete_account(req: DeleteAccountRequest):
    """Permanently delete the current user's account.

    This removes the user and all dependent records (tokens, chats,
    messages) via ON DELETE CASCADE constraints.
    """
    token_user = db_utils.get_user_by_token(req.token)
    if not token_user or token_user["id"] != req.user_id:
        raise HTTPException(status_code=401, detail="Token la válidu ba konta ida-ne'e.")

    db_utils.delete_user(req.user_id)
    return {"message": "Konta ita-boot apaga tiha ona."}


@app.post("/auth/google", response_model=UserOut)
def auth_google(req: GoogleAuthRequest):
    """Authenticate or create a user via Google sign-in.

    The frontend is expected to validate the Google credential and
    send the extracted profile (email, name, image, provider_id).
    """
    if not req.email:
        raise HTTPException(status_code=400, detail="Email is required for Google authentication")

    user = db_utils.upsert_google_user(
        req.email,
        req.name or req.email.split("@")[0],
        req.image,
        req.provider_id or "",
    )
    if not user:
        raise HTTPException(status_code=500, detail="Failed to authenticate with Google")

    token = db_utils.create_token(user["id"])
    # Google-authenticated users are treated as already verified.
    if "is_active" not in user:
        user["is_active"] = True
    return {**user, "token": token}


@app.post("/auth/apple", response_model=UserOut)
def auth_apple(req: AppleAuthRequest):
    """Authenticate or create a user via Apple sign-in.

    The frontend is expected to validate Apple's identity token and
    send the extracted profile (email, name, image, provider_id).
    """
    if not req.email:
        raise HTTPException(status_code=400, detail="Email is required for Apple authentication")

    user = db_utils.upsert_apple_user(
        req.email,
        req.name or req.email.split("@")[0],
        req.image,
        req.provider_id or "",
    )
    if not user:
        raise HTTPException(status_code=500, detail="Failed to authenticate with Apple")

    token = db_utils.create_token(user["id"])
    # Apple-authenticated users are treated as already verified.
    if "is_active" not in user:
        user["is_active"] = True
    return {**user, "token": token}


@app.get("/auth/confirm-email")
def confirm_email(token: str, request: Request):
    """Confirm a user's email using the token sent via email.

    If opened from a browser, return a simple HTML confirmation page.
    Otherwise, return a JSON payload for API clients.
    """

    user = db_utils.confirm_user_email(token)
    accept = (request.headers.get("accept") or "").lower()

    # Invalid or expired token
    if not user:
        if "text/html" in accept:
            html = """<!DOCTYPE html>
            <html lang=\"en\">
                <head>
                    <meta charset=\"UTF-8\" />
                    <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\" />
                    <title>Labadain - Konfirmasaun Email (Failed)</title>
                    <style>
                        body { font-family: system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif; margin: 0; padding: 0; background: #f4f4f5; color: #18181b; }
                        .page { min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 16px; }
                        .card { max-width: 480px; width: 100%; background: white; border-radius: 16px; box-shadow: 0 10px 30px rgba(15,23,42,0.12); padding: 24px 24px 20px; }
                        .title { font-size: 1.4rem; font-weight: 600; margin-bottom: 8px; }
                        .subtitle { font-size: .95rem; color: #52525b; margin-bottom: 16px; }
                        .status-badge { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 999px; font-size: .8rem; font-weight: 500; background: #fee2e2; color: #b91c1c; margin-bottom: 10px; }
                        .status-dot { width: 8px; height: 8px; border-radius: 999px; background: #b91c1c; }
                        .footer { margin-top: 20px; font-size: .8rem; color: #71717a; }
                        .brand { font-weight: 600; }
                    </style>
                </head>
                <body>
                    <div class=\"page\">
                        <div class=\"card\">
                            <div class=\"status-badge\"><span class=\"status-dot\"></span><span>Token la válidu ka expira tiha ona</span></div>
                            <h1 class=\"title\">Konfirmasaun email la susesu</h1>
                            <p class=\"subtitle\">Link konfirmasaun ida-ne'e bele uza de'it dala ida. Karik ita haree mensajen ida-ne'e, link ne'e karik expira tiha ona ka la loos.</p>
                            <p class=\"subtitle\">Favór tama fali ba ita-nia Labadain LIX-R361 no husu atu haruka filafali link konfirmasaun foun.</p>
                            <div class=\"footer\">&copy; <span class=\"brand\">Labadain LIX-R361</span></div>
                        </div>
                    </div>
                </body>
            </html>"""
            return HTMLResponse(content=html, status_code=400)

        raise HTTPException(status_code=400, detail="Token konfirmasaun nia la válidu ka expira tiha ona.")

    # Successful confirmation
    if "text/html" in accept:
        html = f"""<!DOCTYPE html>
        <html lang=\"en\">
            <head>
                <meta charset=\"UTF-8\" />
                <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\" />
                <title>Labadain - Konfirmasaun Email</title>
                <style>
                    body {{ font-family: system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif; margin: 0; padding: 0; background: #f4f4f5; color: #18181b; }}
                    .page {{ min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 16px; }}
                    .card {{ max-width: 480px; width: 100%; background: white; border-radius: 16px; box-shadow: 0 10px 30px rgba(15,23,42,0.12); padding: 24px 24px 20px; }}
                    .title {{ font-size: 1.4rem; font-weight: 600; margin-bottom: 8px; }}
                    .subtitle {{ font-size: .95rem; color: #52525b; margin-bottom: 16px; }}
                    .status-badge {{ display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 999px; font-size: .8rem; font-weight: 500; background: #dcfce7; color: #166534; margin-bottom: 10px; }}
                    .status-dot {{ width: 8px; height: 8px; border-radius: 999px; background: #16a34a; }}
                    .email-pill {{ display: inline-flex; align-items: center; padding: 4px 10px; border-radius: 999px; border: 1px solid #e4e4e7; font-size: .8rem; color: #3f3f46; margin-bottom: 6px; background: #fafafa; }}
                    .footer {{ margin-top: 20px; font-size: .8rem; color: #71717a; }}
                    .brand {{ font-weight: 600; }}
                    .primary-link {{ display: inline-flex; align-items: center; justify-content: center; padding: 10px 16px; border-radius: 999px; background: #0f766e; color: white; font-size: .9rem; font-weight: 500; text-decoration: none; margin-top: 4px; }}
                    .primary-link:hover {{ background: #115e59; }}
                </style>
            </head>
            <body>
                <div class=\"page\">
                    <div class=\"card\">
                        <div class=\"status-badge\"><span class=\"status-dot\"></span><span>Email konfirma tiha ona</span></div>
                        <div class=\"email-pill\">{user['email']}</div>
                        <h1 class=\"title\">Obrigadu! Ita-nia email konfirma tiha ona ho susesu.</h1>
                        <p class=\"subtitle\">Agora ita-nia konta iha Labadain LIX-R361 ativa tiha ona. Ita bele uza ita-nia email ne'e atu halo login ba plataforma.</p>
                        <a class=\"primary-link\" href=\"https://www.labadain.com\">Loke Labadain</a>
                        <div class=\"footer\">&copy; <span class=\"brand\">Labadain LIX-R361</span></div>
                    </div>
                </div>
            </body>
        </html>"""
        return HTMLResponse(content=html)

    return {
        "message": "Ita-nia email konfirma tiha ona ho susesu. Ita bele ona halo login.",
        "email": user["email"],
    }


@app.get("/chats", response_model=ChatListResponse)
def list_user_chats(user_id: int = Query(..., description="User ID")):
    """List all chats for the given user."""
    chats = db_utils.list_chats(user_id)
    return {"chats": chats}


@app.post("/chats/save")
def save_chat(req: ChatPayload, request: Request):
    """Save or update a chat for the given user.

    Also records basic request metadata (client IP, cache headers, and user agent)
    alongside each stored message.
    """
    # Resolve client IP taking common proxy/CDN headers into account.
    # For Cloudflare, prefer CF-Connecting-IP or True-Client-IP.
    cf_ip = request.headers.get("cf-connecting-ip") or request.headers.get("CF-Connecting-IP")
    true_client_ip = request.headers.get("true-client-ip") or request.headers.get("True-Client-IP")
    xff = request.headers.get("x-forwarded-for") or request.headers.get("X-Forwarded-For")

    if cf_ip:
        client_ip = cf_ip.strip()
    elif true_client_ip:
        client_ip = true_client_ip.strip()
    elif xff:
        client_ip = xff.split(",")[0].strip()
    else:
        client_ip = request.client.host if request.client else None

    cache_info = request.headers.get("cache-control") or request.headers.get("Cache-Control")
    user_agent = request.headers.get("user-agent") or request.headers.get("User-Agent")

    chat_id, updated_at, stored_messages = db_utils.save_chat(
        req.user_id,
        [m.model_dump() for m in req.messages],
        req.chat_id,
        client_ip=client_ip,
        cache_info=cache_info,
        user_agent=user_agent,
    )
    return {"chat_id": chat_id, "updated_at": updated_at, "messages": stored_messages}


@app.delete("/chats/{chat_id}")
def delete_chat(chat_id: int, user_id: int = Query(..., description="User ID")):
    """Delete a chat by its ID for the given user."""
    ok = db_utils.delete_chat(user_id, chat_id)
    if not ok:
        raise HTTPException(status_code=404, detail="Chat not found")
    return {"deleted": True}


# @app.post("/chat", response_model=ChatResponse)
# def chat(req: ChatRequest) -> ChatResponse:
#     """Non-streaming chat endpoint: returns the final assistant message.
#     Compatible with UI chat components like CopilotKitChat when configured
#     to call a custom backend.
#     """
#     import json
#     print(f"\n[DEBUG] ===== INCOMING REQUEST =====")
#     print(f"[DEBUG] Number of messages: {len(req.messages)}")
#     for i, msg in enumerate(req.messages):
#         preview = msg.content[:100] + "..." if len(msg.content) > 100 else msg.content
#         print(f"[DEBUG] Message {i}: role={msg.role}, content={preview}")

#     for message in req.messages:
#         if validate_input_text(message.content) == EXCESSIVE_INPUT_MESSAGE:
#             return ChatResponse(
#                 message=ChatMessage(role="assistant", content=EXCESSIVE_INPUT_MESSAGE)
#             )

#     # Build initial state for the LangGraph
#     state = {
#         "messages": [m.model_dump() for m in req.messages],
#     }
#     if req.force_search:
#         state["force_search"] = True

#     print(f"[DEBUG] Invoking graph with state...")
#     # Invoke the graph to completion
#     result = graph.invoke(state)
#     messages = result.get("messages", [])
#     print(f"[DEBUG] Graph returned {len(messages)} messages")

#     # Find the last assistant message
#     last_assistant_content: Optional[str] = None
#     for m in reversed(messages):
#         role = None
#         content = None
#         if isinstance(m, AIMessage):
#             role = "assistant"
#             content = getattr(m, "content", None)
#         elif isinstance(m, dict):
#             role = m.get("role")
#             content = m.get("content")
#         else:
#             # langchain BaseMessage or other types
#             role = getattr(m, "type", None) or getattr(m, "role", None)
#             content = getattr(m, "content", None)

#         normalized_content = extract_text_content(content)

#         if role == "assistant" and normalized_content:
#             last_assistant_content = normalized_content
#             break

#     if not last_assistant_content:
#         last_assistant_content = ""

#     preview = last_assistant_content[:200] + "..." if len(last_assistant_content) > 200 else last_assistant_content
#     print(f"[DEBUG] Returning assistant message: {preview}")
#     print(f"[DEBUG] ===== END REQUEST =====\n")
#     return ChatResponse(message=ChatMessage(role="assistant", content=last_assistant_content))


@app.post("/chat/stream")
def chat_stream(req: ChatRequest):
    """Streaming chat endpoint using Server-Sent Events (SSE).
    Streams assistant text chunks as they are produced by the graph.
    """
    for message in req.messages:
        if validate_input_text(message.content) == EXCESSIVE_INPUT_MESSAGE:
            def event_generator():
                yield f"data: {EXCESSIVE_INPUT_MESSAGE}\n"
                yield "\n"
                yield "event: end\ndata: [DONE]\n\n"

            return StreamingResponse(
                event_generator(),
                media_type="text/event-stream",
                headers={
                    "Cache-Control": "no-cache",
                    "Connection": "keep-alive",
                    "X-Accel-Buffering": "no",
                },
            )

    state = {
        "messages": [m.model_dump() for m in req.messages],
    }
    if req.force_search:
        state["force_search"] = True

    FINAL_NODES = {
        "non tetun content",
        "inappropriate content",
        "asking for system prompt",
        "orthographic review",
    }

    # def event_generator():
    #     """Yield SSE events, correctly handling multiline content.
    #     Per SSE spec, each logical message should be sent as one or more
    #     `data:` lines, and the client concatenates them with \n.
    #     This preserves all newlines in markdown coming from the model.
    #     """
    #     last_full_message = None
    #     for msg, metadata in graph.stream(state, stream_mode="messages"):
    #         node = metadata.get("langgraph_node")
    #         if node in FINAL_NODES and isinstance(msg, AIMessage) and msg.content:
    #             text = _extract_text_content(msg.content)
    #             if not text:
    #                 continue
    #             # Split on actual newlines and prefix each line with `data: `
    #             lines = text.split("\n")
    #             for line in lines:
    #                 yield f"data: {line}\n"
    #             # Blank line marks end of this SSE event
    #             yield "\n"
    #             last_full_message = msg

    #     # End of stream signal
    #     yield "event: end\ndata: [DONE]\n\n"

    # # Extra headers help ensure proxies and browsers do not buffer SSE
    # # responses and that the connection stays open for streaming.
    # headers = {
    #     "Cache-Control": "no-cache",
    #     "Connection": "keep-alive",
    #     # For Nginx: explicitly disable response buffering for this route
    #     "X-Accel-Buffering": "no",
    # }

    # return StreamingResponse(event_generator(), media_type="text/event-stream", headers=headers)
    
    def event_generator():
        """Yield SSE events, correctly handling multiline content.
        Per SSE spec, each logical message should be sent as one or more
        `data:` lines, and the client concatenates them with \n.
        This preserves all newlines in markdown coming from the model.
        """
        last_full_message = None
        for updates in graph.stream(state, stream_mode="updates"):
            for node, update in updates.items():
                if node not in FINAL_NODES or not isinstance(update, dict):
                    continue

                messages = update.get("messages", [])
                if not messages:
                    continue

                final_message = messages[-1]
                content = (
                    final_message.get("content")
                    if isinstance(final_message, dict)
                    else getattr(final_message, "content", None)
                )
                text = extract_text_content(content)
                if not text:
                    continue

                # Split on actual newlines and prefix each line with `data: `
                for line in text.split("\n"):
                    yield f"data: {line}\n"
                # Blank line marks the end of this SSE event.
                yield "\n"

        # End of stream signal
        yield "event: end\ndata: [DONE]\n\n"

    # Extra headers help ensure proxies and browsers do not buffer SSE
    # responses and that the connection stays open for streaming.
    headers = {
        "Cache-Control": "no-cache",
        "Connection": "keep-alive",
        # For Nginx: explicitly disable response buffering for this route
        "X-Accel-Buffering": "no",
    }

    return StreamingResponse(event_generator(), media_type="text/event-stream", headers=headers)


# Streaming file upload endpoint (SSE) now at /chat/upload
@app.post("/chat/upload")
async def chat_with_file_stream(
    request: Request,
    input_text: str = Form(...),
    file: UploadFile = File(...),
    messages: str = Form(None),  # JSON string of previous messages, optional
    force_search: Optional[bool] = Form(False),
):
    """
    Accepts a user input and a file, concatenates them, and streams the assistant's response as SSE.
    """
    import json
    utils = Utils()
    try:
        combined_input = utils.process_uploaded_file(file, input_text)
    except Exception as e:
        # Log the underlying error for debugging in production logs
        print(f"[ERROR] File processing failed: {repr(e)}")
        raise HTTPException(status_code=400, detail=f"File processing error: {e}")

    if validate_input_text(combined_input) == EXCESSIVE_INPUT_MESSAGE:
        def event_generator():
            yield f"data: {EXCESSIVE_INPUT_MESSAGE}\n"
            yield "\n"
            yield "event: end\ndata: [DONE]\n\n"

        return StreamingResponse(
            event_generator(),
            media_type="text/event-stream",
            headers={
                "Cache-Control": "no-cache",
                "Connection": "keep-alive",
                "X-Accel-Buffering": "no",
            },
        )

    # Prepare messages: add combined input as the latest user message
    if messages:
        try:
            prev_messages = json.loads(messages)
        except Exception:
            prev_messages = []
    else:
        prev_messages = []
    prev_messages.append({"role": "user", "content": combined_input})

    state = {"messages": prev_messages}
    if force_search:
        state["force_search"] = True

    FINAL_NODES = {
        "non tetun content",
        "inappropriate content",
        "asking for system prompt",
        "orthographic review",
    }

    def event_generator():
        last_full_message = None
        for msg, metadata in graph.stream(state, stream_mode="messages"):
            node = metadata.get("langgraph_node")
            if node in FINAL_NODES and isinstance(msg, AIMessage) and msg.content:
                text = extract_text_content(msg.content)
                if not text:
                    continue
                lines = text.split("\n")
                for line in lines:
                    yield f"data: {line}\n"
                yield "\n"
                last_full_message = msg
        yield "event: end\ndata: [DONE]\n\n"

    headers = {
        "Cache-Control": "no-cache",
        "Connection": "keep-alive",
        "X-Accel-Buffering": "no",
    }

    return StreamingResponse(event_generator(), media_type="text/event-stream", headers=headers)


@app.post("/messages/{message_id}/interact")
def record_interaction(message_id: int, req: MessageInteractionRequest):
    """Record a user interaction with a message (like, dislike, copy, share).
    
    This endpoint tracks user engagement with assistant responses and stores
    the interaction count in the database.
    """
    if req.message_id != message_id:
        raise HTTPException(status_code=400, detail="Message ID mismatch")
    
    success = db_utils.record_message_interaction(
        message_id=message_id,
        user_id=req.user_id,
        interaction_type=req.interaction_type,
        action=req.action,
    )
    
    if not success:
        raise HTTPException(status_code=500, detail="Failed to record interaction")
    
    # Return updated counts
    counts = db_utils.get_message_interaction_counts(message_id)
    return {
        "message_id": message_id,
        "success": True,
        **counts
    }


@app.get("/messages/{message_id}/interactions", response_model=MessageInteractionCountsResponse)
def get_interaction_counts(message_id: int):
    """Get the interaction counts for a specific message.
    
    Returns the total count of likes, dislikes, copies, and shares.
    """
    counts = db_utils.get_message_interaction_counts(message_id)
    return {
        "message_id": message_id,
        **counts
    }