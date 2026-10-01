from src.nodes import Nodes
from langchain_core.messages import AIMessage

class Agent:
    """An agent that runs a chatbot using a LangGraph defined in Nodes."""
    def __init__(self) -> None:
        self.nodes = Nodes()
        self.graph = self.nodes.graph()

    def run_chatbot(self) -> None:
        # State initialization
        state = {"messages": []}

        while True:
            user_input = input("\nUser: ")
            if user_input.lower() in ["exit", "quit"]:
                print("Bye!")
                break

            # Add user message to state
            state["messages"].append({"role": "user", "content": user_input})

            # Use stream_mode="messages" to get token chunks
            # This iterates through the graph and streams content as it arrives
            last_full_message = None

            FINAL_NODES = {
                "non tetun content",
                "inappropriate content",
                "news generator",
                "review orthographic",
                "email writer",
                "letter writer",
                "translation",
                "general",
            }

            for msg, metadata in self.graph.stream(state, stream_mode="messages"):
                node = metadata.get("langgraph_node")

                # Only stream assistant output from FINAL nodes
                if (
                    node in FINAL_NODES
                    and isinstance(msg, AIMessage)
                    and msg.content
                ):
                    print(msg.content, end="", flush=True)
                    last_full_message = msg
                
                # After streaming finishes, update the state with the complete AI message
                # to maintain conversation history for the next turn
                if last_full_message:
                    state["messages"].append(last_full_message)

            print()  # For better formatting after each response

if __name__ == "__main__":
    agent = Agent()
    agent.run_chatbot()
