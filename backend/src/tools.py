from langchain_google_community import GoogleSearchAPIWrapper
from .states import State
from langchain_core.tools import Tool
# from .lid import predict_language


class GoogleSearchTool:
    """Google Search Tool using LangChain's GoogleSearchAPIWrapper."""

    def __init__(self) -> None:
        self.search = GoogleSearchAPIWrapper(k=5)

    def get_top5_results(self, query) -> list[dict]:
        """Define search tool"""
        return self.search.results(query, 5)

    def tool(self) -> Tool:
        """Return the search tool as a LangChain Tool."""
        return Tool(
            name="Google Search Snippets",
            description="Search Google for recent results.",
            func=self.get_top5_results,
        )

    def search_using_google(self, query) -> list[str]:
        """Use Google Search to get top 5 results for a query."""
        results = []

        # Retrieve search results
        search_results = self.tool().run(query)

        if not search_results:
            return []

        for result in search_results:
            title = result.get('title')
            url = result.get('link')
            snippet = result.get('snippet')

            #print("Title: ", predict_language(title))
            # if predict_language(title) == "Tetun" and title not in [res[0] for res in results]:
            results.append((title, url, snippet))
            
            # Limit to top 5 results
            # if len(results) == 5:
            #     break
        
        top5_results = [f"{title}\n{url}\n{snippet}" for title, url, snippet in results]
        
        return top5_results


    def search_tool(self, state: State) -> dict:
        """Perform a search based on the last message in the state."""
        last_message = state["messages"][-1]

        try:
            results_list = self.search_using_google(last_message.content)
        except Exception:
            results_list = []

        results_text = "\n\n".join(results_list) if results_list else ""

        return {
            "search_results": results_text
        }
