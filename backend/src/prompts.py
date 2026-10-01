from .utils import Utils

class Prompts:
    def __init__(self) -> None:
        self.utils = Utils()

    def _read_system_prompt(self, filename: str) -> str:
        """Helper method to read a system prompt file."""
        return self.utils.read_markdown(f"system_prompts/{filename}")

    def classifier_prompt(self) -> str:
        """Read the classifier system prompt."""
        return self._read_system_prompt("classifier.md")
    
    def news_generator_prompt(self) -> str:
        """Read the news generator system prompt."""
        return self._read_system_prompt("news_generator.md")
    
    def news_generator_example_prompt(self) -> str:
        """Read the news generator example system prompt."""
        return self._read_system_prompt("news_generator_example.md")

    def inappropriate_content_prompt(self) -> str:
        """Read the inappropriate content system prompt."""
        return self._read_system_prompt("inappropriate_content.md")

    def non_tetun_content_prompt(self) -> str:
        """Read the non-Tetun message handling system prompt."""
        return self._read_system_prompt("non_tetun_content.md")

    # def orthographic_reviewer_prompt(self) -> str:
    #     """Read the orthographic reviewer system prompt."""
    #     return self._read_system_prompt("orthographic_reviewer.md")

    def email_writer_prompt(self) -> str:
        """Read the email writer system prompt."""
        return self._read_system_prompt("email_writer.md")

    def letter_writer_prompt(self) -> str:
        """Read the letter writer system prompt."""
        return self._read_system_prompt("letter_writer.md")

    def translator_agent_prompt(self) -> str:
        """Read the translator agent system prompt."""
        return self._read_system_prompt("translator.md")

    def search_decision_prompt(self) -> str:
        """Read the search decision system prompt."""
        return self._read_system_prompt("search_decision.md")

    def general_agent_prompt(self) -> str:
        """Read the general agent system prompt."""
        return self._read_system_prompt("general.md")

    def pt_loanwords_tetun_prompt(self) -> str:
        """Read the pt loanwords tetun system prompt."""
        return self._read_system_prompt("pt_loanwords_tetun_rules.md")

    def healthcare_agent_prompt(self) -> str:
        """Read the healthcare agent system prompt."""
        return self._read_system_prompt("healthcare.md")

    def healthcare_agent_example_prompt(self) -> str:
        """Read the healthcare agent example system prompt."""
        return self._read_system_prompt("healthcare_examples.md")

    def tetun_inl_examples_prompt(self) -> str:
        """Read the tetun inl examples system prompt."""
        return self._read_system_prompt("tetun_inl_examples.md")

    def vocabulary_enricher_prompt(self) -> str:
        """Read the vocabulary enricher system prompt."""
        return self._read_system_prompt("vocabulary_enricher.md")

    def formal_letter_example_prompt(self) -> str:
        """Read the formal letter example system prompt."""
        return self._read_system_prompt("formal_letter_example.md")

    def formal_email_example_prompt(self) -> str:
        """Read the formal email example system prompt."""
        return self._read_system_prompt("formal_email_example.md")

    def translation_examples_prompt(self) -> str:
        """Read the translation examples system prompt."""
        return self._read_system_prompt("translation_examples.md")

    # def tetun_inl_vocabulary_prompt(self) -> str:
    #     """Read the tetun inl vocabulary system prompt."""
    #     return self._read_system_prompt("tetun_inl_vocabulary.md")
    
    # def orthography_review_example_prompt(self) -> str:
    #     """Read the orthographic reviewer example system prompt."""
    #     return self._read_system_prompt("orthography_review_example.md")

    def common_native_tetun_errors_prompt(self) -> str:
        """Read the common native Tetun errors system prompt."""
        return self._read_system_prompt("common_native_tetun_errors.md")

    def native_tetun_preference_prompt(self) -> str:
        """Read the native Tetun preference system prompt."""
        return self._read_system_prompt("native_tetun_preference.md")

    def asking_for_system_prompt(self) -> str:
        """Read the asking for system prompt handling system prompt."""
        return self._read_system_prompt("asking_for_system_prompt.md")

    # def output_requirement_tetun_prompt(self) -> str:
    #     """Read the output requirement tetun system prompt."""
    #     return self._read_system_prompt("output_requirement_tetun.md")

    def output_guidelines_for_healthcare_prompt(self) -> str:
        """Read the output guidelines tetun healthcare system prompt."""
        return self._read_system_prompt("output_guidelines_for_healthcare.md")

    def correction_rules_prompt(self) -> str:
        """Read the correction rules system prompt."""
        return self._read_system_prompt("correction_rules.md")
