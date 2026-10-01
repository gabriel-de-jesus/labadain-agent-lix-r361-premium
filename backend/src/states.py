from typing import Annotated, Literal, Callable, Any
from pydantic import BaseModel, Field
from typing_extensions import TypedDict
from langgraph.graph.message import add_messages
from . import templates
from .models import ModelConfig
from .templates import Templates

# Instantiate the model configuration and templates
model = ModelConfig()
templates = Templates()

# Define LLM instances
# claude_haiku_3 = model.anthropic_model()
# gemini_2_5_pro = model.gemini_pro_model()
#gemini_2_5_flash = model.gemini_flash_model()
gemini_3_flash = model.gemini_3_flash_model()
#gemma_4_31b_it = model.gemma4_31b_model()
gemini_3_1_flash_lite = model.gemini_3_1_flash_lite_model()
gemma_31b = model.gemma_31b_model()
deepseek_v4_1_flash = model.deepseek_v4_1_flash_model()


class State(TypedDict):
    """Defines the state structure for the LangGraph."""
    messages: Annotated[list, add_messages]
    message_type: str | None
    agent_type: str | None
    search_results: str | None
    next: str | None
    needs_search: bool | None
    force_search: bool | None


class MessageClassifier(BaseModel):
    """Structured output for message classification."""
    message_type: Literal[
        "non tetun content",
        "inappropriate content",
        "write email",
        "write letter",
        "orthographic review",
        "translation",
        "asking for system prompt",
        "news generator",
        "healthcare",
        "general"] = Field(
        ...,
        description="""
        Classify the user's message into exactly one of the following categories:
        non tetun content, inappropriate content, write email, write letter,
        orthographic review, translation, asking for system prompt,
        news generator, healthcare, or general.
        """
    )


class SearchDecision(BaseModel):
    """Structured output for search decision."""
    needs_search: bool = Field(
        description="True if answering requires external, factual, or up-to-date information"
    )


def extract_text_content(content: Any) -> str:
    """Normalize model content blocks into plain user-visible text only."""
    if isinstance(content, str):
        return content

    if isinstance(content, list):
        text_parts: list[str] = []
        for part in content:
            if isinstance(part, str):
                text_parts.append(part)
                continue

            if not isinstance(part, dict):
                continue

            if part.get("type") == "thinking" or part.get("thought") is True:
                continue

            text = part.get("text") or part.get("content")
            if isinstance(text, str):
                text_parts.append(text)

        return "".join(text_parts)

    if isinstance(content, dict):
        if content.get("type") == "thinking" or content.get("thought") is True:
            return ""

        text = content.get("text") or content.get("content")
        return text if isinstance(text, str) else ""

    return str(content) if content is not None else ""

def _build_history_messages(state: State, k_turns: int = 1) -> list[dict]:
    """Build a short chat history window for generative agents.

    A "turn" is (user, assistant). We take the last k_turns plus the
    current user message and normalize everything into {role, content}
    dicts that chat models expect.
    """
    msgs = state.get("messages", [])
    if not msgs:
        return []

    # Last element is the current user message. Before that we expect
    # alternating user/assistant pairs; this does not have to be perfect
    # to still give useful short-term memory.
    start = max(0, len(msgs) - (2 * k_turns + 1))
    window = msgs[start:]

    history: list[dict] = []
    for m in window:
        # m can be a dict or a LangChain BaseMessage (e.g., AIMessage)
        role = getattr(m, "role", None) or getattr(m, "type", None)
        if isinstance(m, dict):
            role = m.get("role", role)
        content = getattr(m, "content", None)
        if isinstance(m, dict):
            content = m.get("content", content)

        if role and content:
            history.append({"role": role, "content": content})

    return history

# def _post_corrector_tetun(text: str) -> str:
#     """Post-correct Tetun orthography without changing the meaning."""
#     response = gemma_31b.invoke([
#         {"role": "system", "content": templates.tetun_post_corrector_template()},
#         {"role": "user", "content": text},
#     ])
#     return extract_text_content(response.content).strip()


# def _generate_post_corrected(messages: list[dict]) -> dict:
#     """Generate a response, post-correct its Tetun, and return graph state."""
#     response = gemma_31b.invoke(messages)
#     corrected_text = _post_corrector_tetun(extract_text_content(response.content).strip())
#     return {"messages": [{"role": "assistant", "content": corrected_text}]}

def classify_message_agent(state: State) -> dict:
    """Classify the current prompt with the preceding user prompt as context."""
    messages = state["messages"]
    last_message = messages[-1]
    #classifier_llm = gemma_31b.with_structured_output(MessageClassifier)

    classifier_messages = [
        {"role": "system", "content": templates.classifier_agent_template()},
    ]

    previous_user_prompt = next(
        (
            extract_text_content(message.content)
            for message in reversed(messages[:-1])
            if (
                (getattr(message, "type", None) == "human")
                or (
                    isinstance(message, dict)
                    and message.get("role") == "user"
                )
            )
        ),
        "",
    )

    current_prompt = extract_text_content(last_message.content)
    if previous_user_prompt and len(previous_user_prompt.split()) < 750:
        current_prompt = f"Pergunta antes: {previous_user_prompt}\n\nPergunta agora: {current_prompt}"

    classifier_messages.append({
        "role": "user",
        "content": current_prompt,
    })

    response = gemma_31b.invoke(classifier_messages) # updated to use gemma_31b directly
    message_type = response.content.strip().lower() # new
    return {"message_type": message_type}


def router(state: State) -> dict:
    """Route to the appropriate agent based on message type."""
    message_type = state.get("message_type")

    if message_type == "non tetun content":
        return {"next": "non tetun content"}

    if message_type == "inappropriate content":
        return {"next": "inappropriate content"}
    
    if message_type == "asking for system prompt":
        return {"next": "asking for system prompt"}

    if message_type == "news generator":
        return {"next": "news generator"}

    if message_type == "orthographic review":
        return {"next": "orthographic review"}

    if message_type == "translation":
        return {"next": "translation"}

    if message_type == "write email":
        return {"next": "email writer"}

    if message_type == "write letter":
        return {"next": "letter writer"}

    if message_type == "healthcare":
        return {"next": "search decision", "agent_type": "healthcare"}

    return {"next": "search decision", "agent_type": "general"}


def search_decision_agent(state: State) -> dict:
    """Decide if the last message requires a search."""
    query = state["messages"][-1].content
    query_lc = query.lower()

    # Explicit override from frontend tools (i.e., Web Search selected)
    if state.get("force_search"):
        return {"needs_search": True}
    
    # Fast deterministic rules
    rule_hit = any(k in query_lc for k in [
        "ikus", "daudaun", "agora", "notísia", "lei", "regulamente", "presu", "klima", "folin", "populasaun",
        "data", "tempu", "eventu", "loron", "óras", "lokál", "lokálidade",
        "sé", "saida", "bainhira", "iha-ne'ebé", "oinsá", "folin", "estatístika", "relátóriu", "informasaun",
        "peskiza", "investigasaun", "estudu", "jornál", "reportajen", "artigu", "revista", "livru", "dokumentu", "artigu",
    ])

    if rule_hit:
        return {"needs_search": True}

    # LLM fallback
    #llm_fallback = gemma_31b.with_structured_output(SearchDecision)

    try:
        response = gemma_31b.invoke([
            {"role": "system", "content": templates.search_decision_template()},
            {"role": "user", "content": query}
        ])

        decision = response.content.strip().lower() # Foun

        return {
            "needs_search": decision == "true" # Prompt updated to return "true" or "false" as string
        }

    except Exception:
        # Fail-safe: no search rather than infinite loop or crash
        return {"needs_search": False}


def search_router(state: State) -> str:
    """Route to search or the classified agent based on needs_search."""
    if state["needs_search"]:
        return "search"
    return "healthcare" if state.get("agent_type") == "healthcare" else "general"


def _llm_invoke(model: Callable, system_template: str, state: State) -> any:
    """Helper function to invoke the LLM with system and user prompts."""
    last_message = state["messages"][-1]

    response = model.invoke([
        {"role": "system", "content": system_template},
        {"role": "user", "content": last_message.content}
    ])
    return {"messages": [{"role": "assistant", "content": extract_text_content(response.content)}]}


def non_tetun_content_agent(state: State) -> dict:
    """Handle non-Tetun messages based on the last message in the state."""
    return _llm_invoke(
        model=gemma_31b,
        system_template=templates.non_tetun_agent_template(),
        state=state
    )


def inappropriate_content_agent(state: State) -> dict:
    """Handle inappropriate content based on the last message in the state."""
    return _llm_invoke(
        model=gemma_31b,
        system_template=templates.inappropriate_content_agent_template(),
        state=state
    )


def asking_for_system_prompt_agent(state: State) -> dict:
    """Handle requests for system prompts based on the last message in the state."""
    return _llm_invoke(
        model=gemma_31b,
        system_template=templates.asking_for_system_prompt_agent_template(),
        state=state
    )


def email_writer_agent(state: State) -> dict:
    """Generate an email based on the last message in the state."""
    return _llm_invoke(
            model=gemma_31b,
            system_template=templates.email_writer_agent_template(),
            state=state
        )


def letter_writer_agent(state: State) -> dict:
    """Generate a letter based on the last message in the state."""
    return _llm_invoke(
            model=gemma_31b,
            system_template=templates.letter_writer_agent_template(),
            state=state
        )

def news_generator_agent(state: State) -> dict:
    """Generate news content based on the last message in the state."""
    return _llm_invoke(
            model=gemma_31b,
            system_template=templates.news_generator_agent_template(),
            state=state
        )


def translator_agent(state: State) -> dict:
    """Translate text based on the last message in the state."""
    return _llm_invoke(
            model=gemma_31b,
            system_template=templates.translator_agent_template(),
            state=state
        )
 
    # response = gemma_31b.invoke([
    #     {"role": "system", "content": templates.translator_agent_template()},
    #     {"role": "user", "content": last_message.content}
    # ])

    # initial_text = response.content.strip()

    # # Post-correct of the generated Tetun text to ensure it adheres to official orthography
    # corrected_text = _post_corrector_tetun(initial_text)

    # return {"messages": [{"role": "assistant", "content": corrected_text}]}

def healthcare_agent(state: State) -> dict:
    """Handle healthcare-related messages based on the last message in the state."""
    # Keep up to 3 previous user/assistant turns plus the current prompt.
    history = _build_history_messages(state, k_turns=3)

    messages: list[dict] = [
        {"role": "system", "content": templates.healthcare_agent_template()}
    ]

    if state.get("search_results"):
        messages.append({
            "role": "system",
            "content": f"Search results:\n{state['search_results']}\n\nUse them if helpful.",
        })

    messages.extend(history)

    response = gemma_31b.invoke(messages)
    return {"messages": [{"role": "assistant", "content": extract_text_content(response.content)}]}
    # return _generate_post_corrected(messages)

def general_agent(state: State) -> dict:
    """Handle general messages, with short-term (k-turn) conversational memory and search context."""
    # Build a small history window: previous k user/assistant turns
    # plus the current user message.
    history = _build_history_messages(state, k_turns=3)

    messages: list[dict] = [
        {"role": "system", "content": templates.general_agent_template()}
    ]

    # If we have search results, make them available as additional
    # system context before the user/assistant history.
    if state.get("search_results"):
        messages.append({
            "role": "system",
            "content": f"Search results:\n{state['search_results']}\n\nUse them if helpful.",
        })

    messages.extend(history)

    response = gemma_31b.invoke(messages)
    return {"messages": [{"role": "assistant", "content": extract_text_content(response.content)}]}


def orthographic_reviewer_agent(state: State) -> dict:
    """Review orthography based on the last message in the state."""
    return _llm_invoke(
        model=gemma_31b,
            system_template=templates.orthographic_reviewer_agent_template(),
            state=state
        )
