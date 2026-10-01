import joblib
from pathlib import Path
from typing import Any


def load_model() -> Any:
    """Load the Tetun language identification model."""
    module_path = Path(__file__).parent
    model_path = (module_path / "local-models/tetun_lid_model.pkl").resolve()

    if not model_path.exists():
        raise FileNotFoundError(f"Model file not found at: {model_path}")

    return joblib.load(model_path)


def predict_language(text: str) -> str:
    """Predict the language of the given text."""
    if not isinstance(text, str):
        raise TypeError("Input must be a string.")

    model = load_model()

    # SVM - LinearSVC prediction
    target = model.predict([text])[0]

    language_map = {
        "tet": "Tetun",
        "pt": "Portuguese",
        "id": "Indonesian",
        "en": "English",
    }

    return language_map.get(target, "Unknown language")
