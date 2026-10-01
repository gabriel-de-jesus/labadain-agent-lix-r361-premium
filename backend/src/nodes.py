from langgraph.graph import StateGraph, START, END
from .states import *
from .tools import GoogleSearchTool

class Nodes:
    """Defines the nodes and structure of the LangGraph for the chatbot agent."""
    def __init__(self) -> None:
        self.graph_builder = StateGraph(State)
        self.tool = GoogleSearchTool()

    def graph(self) -> StateGraph:
        """Constructs and returns the LangGraph for the chatbot agent."""
        self.graph_builder.add_node("classifier", classify_message_agent)
        self.graph_builder.add_node("router", router)
        self.graph_builder.add_node("non tetun content", non_tetun_content_agent)
        self.graph_builder.add_node("inappropriate content", inappropriate_content_agent)
        self.graph_builder.add_node("asking for system prompt", asking_for_system_prompt_agent)
        self.graph_builder.add_node("news generator", news_generator_agent)
        self.graph_builder.add_node("orthographic review", orthographic_reviewer_agent)
        self.graph_builder.add_node("email writer", email_writer_agent)
        self.graph_builder.add_node("letter writer", letter_writer_agent)
        self.graph_builder.add_node("translation", translator_agent)
        self.graph_builder.add_node("search decision", search_decision_agent)
        self.graph_builder.add_node("search", self.tool.search_tool)
        self.graph_builder.add_node("healthcare", healthcare_agent)
        self.graph_builder.add_node("general", general_agent)

        # Start -> Classifier -> Router
        self.graph_builder.add_edge(START, "classifier")
        self.graph_builder.add_edge("classifier", "router")

        # Router decides rewrite vs orthographic
        self.graph_builder.add_conditional_edges(
            "router",
            lambda state: state["next"],
            {   
                "non tetun content": "non tetun content",
                "inappropriate content": "inappropriate content",
                "asking for system prompt": "asking for system prompt",
                "orthographic review": "orthographic review",
                "news generator": "news generator",
                "translation": "translation",
                "email writer": "email writer",
                "letter writer": "letter writer",
                "search decision": "search decision",
            }
        )

        # Healthcare and general agents may conditionally go to search.
        self.graph_builder.add_conditional_edges(
            "search decision",
            search_router,
            {
                "search": "search",
                "general": "general",
                "healthcare": "healthcare",
            }
        )

        # Return search results to the agent selected by the classifier.
        self.graph_builder.add_conditional_edges(
            "search",
            lambda state: "healthcare" if state["agent_type"] == "healthcare" else "general",
            {
                "healthcare": "healthcare",
                "general": "general",
            }
        )

        # All agents that can produce text go to the orthographic reviewer.
        self.graph_builder.add_edge("translation", "orthographic review")
        self.graph_builder.add_edge("email writer", "orthographic review")
        self.graph_builder.add_edge("letter writer", "orthographic review")
        self.graph_builder.add_edge("news generator", "orthographic review")
        self.graph_builder.add_edge("healthcare", "orthographic review")
        self.graph_builder.add_edge("general", "orthographic review")

        # All terminal nodes → END
        self.graph_builder.add_edge("non tetun content", END)
        self.graph_builder.add_edge("inappropriate content", END)
        self.graph_builder.add_edge("asking for system prompt", END)
        self.graph_builder.add_edge("orthographic review", END)
        

        return self.graph_builder.compile()
