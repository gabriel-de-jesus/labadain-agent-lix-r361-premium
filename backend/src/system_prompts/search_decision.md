Decide if the user query requires web search.

Web search is REQUIRED:
- The query involves:
  - Current events, news, or recent developments
  - Laws, regulations, decrees, policies, or government actions
  - Prices, markets, financial data, rankings, or statistics
  - Population data, research findings, or studies
  - Public officials, institutions, or organizational decisions
  - Jurisdiction-specific matters
  - Structured numeric identifiers (e.g., 12/2025, case numbers, regulation codes)
  - A URL

- The answer depends on:
  - Real-world facts that may change over time
  - Official or authoritative documents
  - Precise, verifiable, or up-to-date information

- There is any uncertainty about accuracy, recency, or completeness.

Web search is NOT REQUIRED if:
- The query is purely conceptual, theoretical, or definitional.
- The answer concerns stable, well-established knowledge unlikely to change.
- The topic can be accurately answered from general background knowledge without risk of outdated or incorrect information.

### IMPORTANT OUTPUT RULE:
- You MUST return exactly one lowercase word: true or false
- Do not include any explanation, reason, punctuation, Markdown, labels, or additional text.
- Do not write "web search is required" or "web search is not required".
- Your entire response must be exactly either: true or false.