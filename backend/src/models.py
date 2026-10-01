import os
from dotenv import load_dotenv
from langchain_anthropic import ChatAnthropic
from langchain_openai import ChatOpenAI
from langchain_google_genai import ChatGoogleGenerativeAI
from langchain_ollama import ChatOllama

_ = load_dotenv()

class ModelConfig:
    """Configuration for different LLM models."""

    def __init__(self) -> None:
        pass

    def anthropic_model(self) -> ChatAnthropic:
        """Anthropic model configuration."""
        model = ChatAnthropic(
            anthropic_api_key=os.getenv("ANTHROPIC_API_KEY"),
            model="claude-3-haiku-20240307",
            temperature=0.0
        )
        return model

    def gemini_pro_model(self) -> ChatGoogleGenerativeAI:
        """Gemini model from Google Generative AI."""
        api_key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY")

        model = ChatGoogleGenerativeAI(
            model="gemini-2.5-pro",
            api_key=api_key,
            temperature=0.0,
            max_output_tokens=8192,
            max_retries=2,
        )
        return model
    
    def gemini_flash_model(self) -> ChatGoogleGenerativeAI:
        """Gemini Flash model from Google Generative AI."""
        api_key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY")

        model = ChatGoogleGenerativeAI(
            model="gemini-2.5-flash",
            api_key=api_key,
            temperature=0.0,
            max_output_tokens=8192,
            max_retries=2,
        )
        return model
    
    def deepseek_model(self) -> ChatOpenAI:
        """Deep Seek model."""
        deepseek_api = os.environ['DEEPSEEK_API_KEY']
        model = ChatOpenAI(
            model='deepseek-chat',
            openai_api_key=deepseek_api,
            openai_api_base='https://api.deepseek.com'
        )
        return model

    def gemini_3_flash_model(self) -> ChatGoogleGenerativeAI:
        """Gemini Flash model from Google Generative AI."""
        api_key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY")

        model = ChatGoogleGenerativeAI(
            model="gemini-3.1-flash-lite",
            api_key=api_key,
            temperature=0.0,
            max_output_tokens=8192,
            max_retries=2,
        )
        return model

    def gemini_3_1_flash_lite_model(self) -> ChatGoogleGenerativeAI:
            """Gemini Flash model from Google Generative AI."""
            api_key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY")
    
            model = ChatGoogleGenerativeAI(
                model="gemini-3.1-flash-lite",
                api_key=api_key,
                temperature=0.0,
                max_output_tokens=8192,
                max_retries=2,
            )
            return model


    def gemma_31b_model(self) -> ChatOllama:
        """Gemma4 model from Ollama."""
        model = ChatOllama(
            model='gemma4:31b-cloud',
            temperature=0.2,
        )
        return model


    def deepseek_v4_1_flash_model(self) -> ChatOllama:
            """DeepSeek V4.1 Flash model from Ollama."""
            model = ChatOllama(
                model='deepseek-v4.1-flash:cloud',
                temperature=0.2,
                reasoning=False,
                num_predict=2048,
            )
            return model