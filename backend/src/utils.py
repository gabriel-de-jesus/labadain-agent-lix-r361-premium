from fastapi import UploadFile
import openpyxl
import os
import re
import docx
import pdfplumber
from io import BytesIO
from pathlib import Path

BASE_DIR = Path(__file__).parent


class Utils:
    def __init__(self) -> None:
        pass

    def read_markdown(self, file_path: str) -> str:
        """Read a markdown file and return its content as a string."""
        path = BASE_DIR / file_path
        if not path.exists():
            raise FileNotFoundError(f"File not found: {path}")
        return path.read_text(encoding="utf-8")

    def read_pdf(self, file: UploadFile) -> str:
        """Extract and clean text from a PDF file using pdfplumber, preserving paragraph breaks."""
        text = []
        with pdfplumber.open(file.file) as pdf:
            for page in pdf.pages:
                page_text = page.extract_text() or ""
                # Clean up whitespace in each line, keep non-empty
                lines = [re.sub(r'\s+', ' ', line).strip() for line in page_text.splitlines()]
                text.extend([line for line in lines if line])
        return "\n".join(text)

    def read_docx(self, file: UploadFile) -> str:
        """Extract and clean text from a DOCX file, preserving paragraph breaks."""
        # Read the uploaded file into memory and pass a BytesIO stream to
        # python-docx. This avoids compatibility issues with SpooledTemporaryFile
        # implementations that may not expose all expected methods/attributes
        # (e.g. seekable) in some production environments.
        file.file.seek(0)
        data = file.file.read()
        doc = docx.Document(BytesIO(data))
        paragraphs = [re.sub(r'\s+', ' ', p.text).strip() for p in doc.paragraphs if p.text.strip()]
        return "\n".join(paragraphs)

    def read_xlsx(self, file: UploadFile) -> str:
        """Extract and clean text from an XLSX file, preserving row breaks."""
        wb = openpyxl.load_workbook(file.file, data_only=True)
        rows = []
        for sheet in wb.worksheets:
            for row in sheet.iter_rows(values_only=True):
                cells = [re.sub(r'\s+', ' ', str(cell)).strip() if cell is not None else "" for cell in row]
                row_text = " ".join([c for c in cells if c])
                if row_text:
                    rows.append(row_text)
        return "\n".join(rows)

    def process_uploaded_file(self, file: UploadFile, input_text: str) -> str:
        """Process an uploaded file and combine its content with input text."""
        ext = os.path.splitext(file.filename)[1].lower()
        if ext == ".pdf":
            file_text = self.read_pdf(file)
        # Only real DOCX files are supported, not legacy .doc
        elif ext == ".docx":
            file_text = self.read_docx(file)
        elif ext in [".xls", ".xlsx"]:
            file_text = self.read_xlsx(file)
        else:
            raise ValueError("Unsupported file type")
        # Normalize newlines so markdown renders clear paragraphs.
        # Many extractors return a single \n between logical paragraphs;
        # ReactMarkdown treats that as a soft line-break, so we upgrade
        # to double newlines.
        normalized_text = re.sub(r"\n+", "\n\n", file_text.strip())

        # Combine input text and file content
        return f"{input_text}\n\n[Annexed Document Content:]\n\n{normalized_text}"