import React, { FormEvent, useEffect, useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import remarkMath from "remark-math";
import rehypeHighlight from "rehype-highlight";
import rehypeKatex from "rehype-katex";
import "katex/dist/katex.min.css";
import { Message, User } from "./types";
import { MessageActions } from "./MessageActions";

const INPUT_PLACEHOLDER = "Husu Labadain iha-ne'e...";
const INPUT_HELPER_TEXT = (
  <>
    Labadain bele fó resposta ne'ebé ladún loos. Konfirma filafali informasaun importante sira.
    <br />
    <span className="mt-1 flex flex-wrap items-center justify-center gap-2 text-xs">
      {"© "}
      {new Date().getFullYear()}
      {" LIX"}
      {" | "}
      <a
        href="https://www.labadain.com/privasidade"
        target="_blank"
        rel="noopener noreferrer"
        className="underline"
      >
        Polítika Privasidade
      </a>
      {" | "}
      <span className="inline-flex items-center gap-2">
        <a
          href="https://play.google.com/store/apps/details?id=com.labadain.mobile"
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex items-center gap-1 underline"
          aria-label="Download iha Google Play"
        >
          <svg
            xmlns="http://www.w3.org/2000/svg"
            viewBox="0 0 512 512"
            className="w-4 h-4"
            aria-hidden="true"
          >
            <path fill="currentColor" d="M48 56c0-16.7 13.5-30.2 30.2-30.2 5.5 0 10.9 1.5 15.7 4.4l256.3 150.5L128.7 256 48 210.1V56zm0 96.5v206.9l80.7-45.9L48 256v-103.5zm46.5 271.6c-4.8 2.9-10.2 4.4-15.7 4.4C61.5 428.5 48 415 48 398.3V301.9l80.7 45.9L350.2 331 94.5 424.1zM383.3 312.7 162.5 256l220.8-56.7 41.9 24.6c7.6 4.5 12.3 12.6 12.3 21.5s-4.7 17.1-12.3 21.5l-41.9 24.6z" />
          </svg>
          <span>Google Play</span>
        </a>
        <a
          href="https://apps.apple.com/mn/app/labadain-chat/id6757595339"
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex items-center gap-1 underline"
          aria-label="Download iha App Store"
        >
          <svg
            xmlns="http://www.w3.org/2000/svg"
            viewBox="0 0 384 512"
            className="w-4 h-4"
            aria-hidden="true"
          >
            <path fill="currentColor" d="M318.7 268.7c-.3-36.1 16.1-63.4 49.3-84.2-18.6-26.9-46.8-41.9-84.1-44.7-35.1-2.8-73.6 20.4-87.7 20.4-14.7 0-48.3-19.6-74.8-19.1-48.3 .7-99.8 28.2-126.5 71.6-54.1 87.6-13.8 216.8 38.9 287.8 25.8 34.7 56.6 73.8 96.8 72.4 38.5-1.5 53.1-24.9 99.7-24.9 45.4 0 58.6 24.9 100.5 24.1 41.6-.7 68.1-36.9 93.7-71.8 29.6-42.4 41.8-83.6 42.3-85.7-1-.5-81-31.1-81.6-123.9zM255.9 87.7c27.8-33.6 23.2-64.1 22.4-75.1-24.5 1-53 16.7-69.1 35.4-17.7 20.1-28.2 44.9-25.9 74.1 26.5 2 51.3-11.1 72.6-34.4z" />
          </svg>
          <span>App Store</span>
        </a>
      </span>
    </span>
  </>
);
const MAX_WORDS = 2500;
const RECOMMENDED_QUESTIONS = [
  {
    tetun: "Dadeer di'ak, Labadain!",
    english: "Good morning, Labadain!",
  },
  {
    tetun: "Timor-Leste lokaliza iha-ne'ebé?",
    english: "Where is Timor-Leste located?",
  },
  {
    tetun: "Sé mak Prezidente Timor-Leste daudaun ne'e?",
    english: "Who is the current President of Timor-Leste?",
  },
  {
    tetun: "Saida mak edukasaun?",
    english: "What is education?",
  },
];

interface ChatMessagesProps {
  messages: Message[];
  user: User | null;
  input: string;
  loading: boolean;
  messagesEndRef: React.RefObject<HTMLDivElement>;
  onChangeInput: (value: string) => void;
  onSubmit: (e: FormEvent<HTMLFormElement>, file?: File | null) => void;
  onCancel: () => void;
  onToolsChange?: (tools: string[]) => void;
}

// Reads the plain text out of rendered code (including highlighted spans) for the Copy button.
const getNodeText = (node: React.ReactNode): string => {
  if (node == null || typeof node === "boolean") return "";
  if (typeof node === "string" || typeof node === "number") return String(node);
  if (Array.isArray(node)) return node.map(getNodeText).join("");
  if (React.isValidElement(node)) return getNodeText((node.props as any).children);
  return "";
};

// Last visible character of a Markdown node, looking inside bold/italic text.
const lastChar = (node: any): string => {
  if (!node) return "";
  if (typeof node.value === "string") return node.value.trimEnd().slice(-1);
  if (node.children?.length) return lastChar(node.children[node.children.length - 1]);
  return "";
};

// Like remark-breaks, but a line ending with ":" continues on the same line.
// "1. Enkomenda\nEnkomenda mak..." keeps its line break;
// "hamutuk:\nIta presiza..." becomes "hamutuk: Ita presiza...".
const remarkSmartBreaks = () => (tree: any) => {
  const walk = (node: any) => {
    if (!node.children) return;
    const out: any[] = [];
    for (const child of node.children) {
      if (child.type !== "text" || !/\r?\n|\r/.test(child.value)) {
        walk(child);
        out.push(child);
        continue;
      }
      const parts: string[] = child.value.split(/\r?\n|\r/);
      parts.forEach((part, i) => {
        let joined = false;
        if (i > 0) {
          const prev = parts[i - 1];
          const before = prev.trimEnd() ? prev.trimEnd().slice(-1) : lastChar(out[out.length - 1]);
          joined = before === ":";
          out.push(joined ? { type: "text", value: " " } : { type: "break" });
        }
        if (part) out.push({ type: "text", value: joined ? part.trimStart() : part });
      });
    }
    node.children = out;
  };
  walk(tree);
};

const renderContent = (text: string) => {
  if (!text) return null;

  return (
    <div className="prose prose-invert max-w-none text-gray-200">
      <ReactMarkdown
        remarkPlugins={[remarkGfm, remarkMath, remarkSmartBreaks]}
        rehypePlugins={[rehypeHighlight, rehypeKatex]}
        components={{
          a: ({ node, ...props }) => (
            <a
              {...props}
              target="_blank"
              rel="noopener noreferrer"
              className="text-[#20B8CD] hover:text-[#1BA5BA] underline decoration-[#20B8CD]/30 hover:decoration-[#20B8CD] transition-all underline-offset-2 break-words"
            />
          ),
          // react-markdown v10 no longer passes an `inline` prop, so inline code
          // is rendered here and fenced blocks are handled by the `pre` renderer.
          code: ({ node, className, children, ...props }: any) => (
            <code
              className={`px-1.5 py-0.5 bg-[#2A2A2A] rounded text-[#20B8CD] font-mono text-sm not-prose ${className || ""}`}
              {...props}
            >
              {children}
            </code>
          ),
          pre: ({ node, children }: any) => {
            const codeEl = React.Children.toArray(children)[0] as React.ReactElement<any> | undefined;
            const className: string = codeEl?.props?.className || "";
            const codeChildren = codeEl?.props?.children ?? children;
            const codeText = getNodeText(codeChildren);

            const match = /language-(\w+)/.exec(className);
            const language = match?.[1] || "code";

            const handleCopy = () => {
              const textToCopy = codeText;
              if (!textToCopy) return;
              navigator.clipboard?.writeText(textToCopy).catch(() => {
                // ignore copy errors
              });
            };

            return (
              <div className="rounded-xl overflow-hidden border border-[#2A2A2A] bg-[#0D0D0D] my-4 not-prose">
                <div className="bg-[#1A1A1A] px-4 py-2 flex items-center justify-between">
                  <span className="text-xs text-gray-400 font-medium uppercase tracking-wide">
                    {language}
                  </span>
                  <button
                    type="button"
                    onClick={handleCopy}
                    className="inline-flex items-center gap-1.5 text-xs text-gray-400 hover:text-[#20B8CD] transition-colors px-2 py-1 rounded hover:bg-[#2A2A2A]"
                  >
                    <svg
                      xmlns="http://www.w3.org/2000/svg"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.6"
                      strokeLinecap="round"
                      strokeLinejoin="round"
                      className="w-3.5 h-3.5"
                    >
                      <rect x="8" y="8" width="11" height="13" rx="2" />
                      <path d="M6 17V5a2 2 0 0 1 2-2h9" />
                    </svg>
                    <span>Copy</span>
                  </button>
                </div>
                <pre className="p-4 m-0 w-full max-w-full overflow-x-auto whitespace-pre-wrap break-words">
                  <code
                    className={`text-sm text-gray-200 font-mono leading-relaxed block whitespace-pre-wrap break-words ${className}`}
                  >
                    {codeChildren}
                  </code>
                </pre>
              </div>
            );
          },
          p: ({ node, ...props }) => (
            <p className="leading-7 mb-4 last:mb-0 text-gray-200" {...props} />
          ),
          ul: ({ node, ...props }) => (
            <ul className="space-y-2 pl-6 my-4 list-disc marker:text-[#20B8CD]" {...props} />
          ),
          ol: ({ node, ...props }) => (
            <ol className="space-y-2 pl-6 my-4 list-decimal marker:text-[#20B8CD]" {...props} />
          ),
          li: ({ node, ...props }) => (
            <li className="leading-7 text-gray-200" {...props} />
          ),
          h1: ({ node, ...props }) => (
            <h1 className="text-2xl font-bold text-white mb-4 mt-6 first:mt-0" {...props} />
          ),
          h2: ({ node, ...props }) => (
            <h2 className="text-xl font-bold text-white mb-3 mt-5 first:mt-0" {...props} />
          ),
          h3: ({ node, ...props }) => (
            <h3 className="text-lg font-bold text-white mb-2 mt-4 first:mt-0" {...props} />
          ),
          blockquote: ({ node, ...props }) => (
            <blockquote className="border-l-4 border-[#20B8CD] pl-4 italic text-gray-300 my-4" {...props} />
          ),
          strong: ({ node, ...props }) => (
            <strong className="font-semibold text-white" {...props} />
          ),
        }}
      >
        {text}
      </ReactMarkdown>
    </div>
  );
};

interface ChatInputWithSuggestionsProps {
  mode: "welcome" | "mobile" | "desktop";
  input: string;
  loading: boolean;
  onChangeInput: (value: string) => void;
  onSubmit: (e: FormEvent<HTMLFormElement>, file?: File | null) => void;
  placeholder: string;
  helperText: React.ReactNode;
  formClassName: string;
  helperMarginClass: string;
  onCancel: () => void;
  onToolsChange?: (tools: string[]) => void;
}

function WelcomeText() {
  return (
    <>
      <h2 className="text-3xl font-semibold mb-1.5 text-white">Ita sei konversa ho Labadain</h2>
      <p className="text-gray-400 text-lg">Ita-nia asistente AI ba Tetun</p>
    </>
  );
}

function ChatInputWithSuggestions({
  mode,
  input,
  loading,
  onChangeInput,
  onSubmit,
  placeholder,
  helperText,
  formClassName,
  helperMarginClass,
  onCancel,
  onToolsChange,
}: ChatInputWithSuggestionsProps) {
  const [selectedFile, setSelectedFile] = React.useState<File | null>(null);
  const [fileError, setFileError] = React.useState<string>("");
  const [textError, setTextError] = React.useState<string>("");
  const [dropdownOpen, setDropdownOpen] = React.useState(false);
  const [toolDropdownOpen, setToolDropdownOpen] = React.useState(false);
  const [selectedTools, setSelectedTools] = React.useState<string[]>([]);
  const fileInputRef = React.useRef<HTMLInputElement>(null);
  const textareaRef = React.useRef<HTMLTextAreaElement>(null);

  const handleFileChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (file) {
      if (file.size > 256 * 1024) {
        setFileError('Ita-nia fixeiru la konsege karrega ho susesu tanba tamañu liu tiha ona 256KB.');
        e.target.value = '';
        setSelectedFile(null);
      } else {
        setSelectedFile(file);
      }
    }
    setDropdownOpen(false);
  };
  const handleRemoveFile = () => setSelectedFile(null);
  const handleDropdown = () => setDropdownOpen((v) => !v);
  const handleDropdownBlur = (e: React.FocusEvent<HTMLDivElement>) => {
    if (!e.currentTarget.contains(e.relatedTarget)) setDropdownOpen(false);
  };

  const handleToolDropdownToggle = () => setToolDropdownOpen((v) => !v);
  const handleToolDropdownBlur = (e: React.FocusEvent<HTMLDivElement>) => {
    if (!e.currentTarget.contains(e.relatedTarget)) setToolDropdownOpen(false);
  };

  const handleSelectTool = (tool: string) => {
    setSelectedTools((current) => {
      const next = current.includes(tool)
        ? current.filter((t) => t !== tool)
        : [...current, tool];
      onToolsChange?.(next);
      return next;
    });
    setToolDropdownOpen(false);
  };
  const handleClearTool = (tool: string) => {
    setSelectedTools((current) => {
      const next = current.filter((t) => t !== tool);
      onToolsChange?.(next);
      return next;
    });
  };

  React.useEffect(() => {
    const el = textareaRef.current;
    if (!el) return;
    el.style.height = "auto";
    el.style.height = `${el.scrollHeight}px`;
  }, [input]);

  const handleSelectSuggestion = (tetun: string) => {
    onChangeInput(tetun);
    requestAnimationFrame(() => textareaRef.current?.focus());
  };

  const handleTextChange = (e: React.ChangeEvent<HTMLTextAreaElement>) => {
    const value = e.target.value;
    const trimmed = value.trim();

    if (!trimmed) {
      onChangeInput("");
      return;
    }

    const words = trimmed.split(/\s+/);
    if (words.length <= MAX_WORDS) {
      onChangeInput(value);
      return;
    }

    const limited = words.slice(0, MAX_WORDS).join(" ");
    onChangeInput(limited);

    setTextError(
      "Ita-boot nia testu liu tiha ona limite. Labadain rekomenda atu ita-boot bele tau ba fixeiru ida depois karrega ba iha plataforma."
    );
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) {
      // Cmd/Ctrl + Enter: insert newline without submitting
      e.preventDefault();
      const target = e.currentTarget;
      const { selectionStart, selectionEnd, value } = target;
      const before = value.slice(0, selectionStart);
      const after = value.slice(selectionEnd);
      const newValue = `${before}\n${after}`;
      onChangeInput(newValue);

      // restore caret just after the inserted newline
      requestAnimationFrame(() => {
        const pos = before.length + 1;
        target.selectionStart = target.selectionEnd = pos;
      });
    } else if (
      e.key === "Enter" &&
      !e.shiftKey &&
      !e.metaKey &&
      !e.ctrlKey &&
      !e.altKey
    ) {
      // Plain Enter: submit the form
      e.preventDefault();
      const form = e.currentTarget.form;
      if (form) {
        form.requestSubmit();
      }
    }
  };

  // PopupBox for error/info messages
function PopupBox({ open, message, onClose }: { open: boolean; message: string; onClose: () => void }) {
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60">
      <div className="bg-[#0D0D0D] border border-[#2A2A2A] rounded-2xl px-6 py-5 w-full max-w-sm shadow-xl">
        <h2 className="text-lg font-semibold text-white mb-2">Labadain LIX-R361</h2>
        <p className="text-sm text-gray-300 mb-4 flex items-center gap-2">
          {message}
          <svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" strokeWidth={2} stroke="#FBBF24" className="w-5 h-5 inline-block">
            <path strokeLinecap="round" strokeLinejoin="round" d="M12 9v2m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
          </svg>
        </p>
        <div className="flex justify-end gap-3">
          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 rounded-lg text-sm font-medium text-white bg-[#20B8CD] hover:bg-[#1BA5BA] transition-colors"
          >
            OK
          </button>
        </div>
      </div>
    </div>
  );
}
  
  // Wrap the onSubmit to clear file after submit and pass file to parent
  const handleSubmit = (e: FormEvent<HTMLFormElement>) => {
    onSubmit(e, selectedFile);
    setSelectedFile(null);
  };

  return (
    <>
      <PopupBox open={!!fileError} message={fileError} onClose={() => setFileError("")} />
      <PopupBox open={!!textError} message={textError} onClose={() => setTextError("")} />
      <form onSubmit={handleSubmit} className={formClassName}>
        {/* Always render file input for Chrome compatibility */}
        <input
          ref={fileInputRef}
          type="file"
          className="hidden"
          accept=".pdf,.doc,.docx,.xls,.xlsx,application/pdf,application/msword,application/vnd.openxmlformats-officedocument.wordprocessingml.document,application/vnd.ms-excel,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
          onChange={handleFileChange}
          disabled={loading}
        />
        <div className="relative w-full bg-[#1A1A1A] border border-[#2A2A2A] rounded-2xl px-3 pt-2 pb-3">
          {/* First line: text input (multiline, auto-resize) */}
          <div className="w-full mb-4">
            <textarea
              ref={textareaRef}
              value={input}
              onChange={handleTextChange}
              onKeyDown={handleKeyDown}
              placeholder={placeholder}
              rows={1}
              className="w-full min-h-[1.5em] bg-transparent border-none focus:outline-none text-white placeholder-gray-500 text-lg resize-none leading-snug"
              disabled={loading}
            />
          </div>
          {/* File preview just below input, aligned left */}
          {selectedFile && (
            <div className="mb-2 flex items-center justify-between gap-2 text-xs text-[#20B8CD] bg-[#232323] rounded px-2 py-1">
              <span className="truncate mr-1 max-w-[200px]">{selectedFile.name}</span>
              <button
                type="button"
                onClick={handleRemoveFile}
                className="ml-1 text-gray-400 hover:text-red-400 focus:outline-none"
              >
                &times;
              </button>
            </div>
          )}
          {/* Second line: actions + submit/cancel */}
          <div className="flex items-center justify-between mt-6">
            <div className="flex items-center gap-2">
              {/* Clip icon with dropdown */}
              <div className="relative group" tabIndex={0} onBlur={handleDropdownBlur}>
                <button
                  type="button"
                  className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full border border-[#2A2A2A] bg-transparent text-sm text-gray-200 hover:border-[#20B8CD] hover:bg-[#232323] focus:outline-none focus:ring-2 focus:ring-[#20B8CD] disabled:opacity-60 disabled:cursor-not-allowed"
                  onClick={handleDropdown}
                  aria-label="More options"
                  disabled={loading}
                >
                  <span className="flex items-center justify-center w-6 h-6 rounded-full bg-[#232323] text-[#20B8CD]">
                    <svg
                      xmlns="http://www.w3.org/2000/svg"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.5"
                      className="w-4 h-4"
                    >
                      <path
                        strokeLinecap="round"
                        strokeLinejoin="round"
                        d="M21.44 11.05l-9.19 9.19a5 5 0 01-7.07-7.07l9.19-9.19a3 3 0 014.24 4.24L9.88 16.12a1 1 0 01-1.41-1.41l7.78-7.78"
                      />
                    </svg>
                  </span>
                  <span className="text-sm hidden sm:inline">Aneksu</span>
                </button>
                {dropdownOpen && (
                  <div
                    className="absolute left-0 mt-2 min-w-fit bg-[#181818] border border-[#232323] rounded-lg shadow-lg py-1 px-1 animate-fade-in whitespace-nowrap"
                    tabIndex={-1}
                  >
                    <button
                      type="button"
                      className="w-full text-left px-4 py-2 text-sm text-white hover:bg-[#232323] flex items-center gap-2 whitespace-nowrap"
                      onClick={() => {
                        fileInputRef.current?.click();
                      }}
                    >
                      {/* paperclip icon */}
                      <svg
                        width="18"
                        height="18"
                        fill="none"
                        viewBox="0 0 24 24"
                        stroke="currentColor"
                        strokeWidth="1.5"
                        className="inline-block"
                      >
                        <path
                          strokeLinecap="round"
                          strokeLinejoin="round"
                          d="M21.44 11.05l-9.19 9.19a5 5 0 01-7.07-7.07l9.19-9.19a3 3 0 014.24 4.24L9.88 16.12a1 1 0 01-1.41-1.41l7.78-7.78"
                        />
                      </svg>
                      Karrega fixeiru (Max. 256KB)
                    </button>
                  </div>
                )}
              </div>

              {/* Ferramenta button with dropdown */}
              <div className="relative group" tabIndex={0} onBlur={handleToolDropdownBlur}>
                <button
                  type="button"
                  className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full border border-[#2A2A2A] bg-transparent text-sm text-gray-200 hover:border-[#20B8CD] hover:bg-[#232323] focus:outline-none focus:ring-2 focus:ring-[#20B8CD] disabled:opacity-60 disabled:cursor-not-allowed"
                  onClick={handleToolDropdownToggle}
                  aria-label="Hili ferramenta"
                  disabled={loading}
                >
                  <span className="flex items-center justify-center w-6 h-6 rounded-full bg-[#232323] text-[#20B8CD]">
                    <svg
                      xmlns="http://www.w3.org/2000/svg"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.6"
                      strokeLinecap="round"
                      strokeLinejoin="round"
                      className="w-4 h-4"
                    >
                      {/* magic-wand style tools icon */}
                      <path d="M5 19l6-6" />
                      <rect x="11" y="5" width="5" height="5" rx="1.2" />
                      <path d="M8 5.5L7.2 4" />
                      <path d="M6 8l-1.5.8" />
                      <path d="M16.5 15l1 .5" />
                      <path d="M15.5 6L17 5.2" />
                    </svg>
                  </span>
                  <span className="text-sm hidden sm:inline">Ferramenta</span>
                </button>
                {selectedTools.map((tool) => (
                  <span
                    key={tool}
                    className="ml-1 inline-flex items-center gap-1 px-2 py-1 rounded-full bg-[#232323] text-xs text-[#20B8CD] whitespace-nowrap"
                  >
                    <span>{tool}</span>
                    <button
                      type="button"
                      onClick={() => handleClearTool(tool)}
                      className="text-gray-400 hover:text-red-400 focus:outline-none"
                      aria-label="Hasai ferramenta selecionada"
                    >
                      &times;
                    </button>
                  </span>
                ))}
                {toolDropdownOpen && (
                  <div
                    className="absolute left-0 mt-2 min-w-fit bg-[#181818] border border-[#232323] rounded-lg shadow-lg py-1 px-1 animate-fade-in whitespace-nowrap"
                    tabIndex={-1}
                  >
                    <button
                      type="button"
                      className="w-full text-left px-4 py-2 text-sm text-white hover:bg-[#232323] flex items-center gap-2 whitespace-nowrap"
                      onClick={() => handleSelectTool("Peskiza Web")}
                    >
                      <svg
                        xmlns="http://www.w3.org/2000/svg"
                        viewBox="0 0 24 24"
                        fill="none"
                        stroke="currentColor"
                        strokeWidth="1.5"
                        strokeLinecap="round"
                        strokeLinejoin="round"
                        className="w-4 h-4"
                      >
                        <circle cx="12" cy="12" r="8" />
                        <path d="M4 12h16" />
                        <path d="M12 4a9 9 0 010 16" className="opacity-80" />
                        <path d="M9 4.5a13 13 0 000 15" className="opacity-80" />
                      </svg>
                      Peskiza Web
                    </button>
                  </div>
                )}
              </div>
            </div>
            {loading ? (
              <div className="relative group">
                <button
                  type="button"
                  onClick={onCancel}
                  className="p-2.5 bg-[#20B8CD] hover:bg-[#1BA5BA] text-white rounded-xl transition-all"
                  aria-label="Cancel generation"
                >
                  <svg
                    xmlns="http://www.w3.org/2000/svg"
                    viewBox="0 0 24 24"
                    fill="currentColor"
                    className="w-4 h-4"
                  >
                    <rect x="7" y="7" width="10" height="10" rx="2" />
                  </svg>
                </button>
                <span className="pointer-events-none absolute -top-8 right-1/2 translate-x-1/2 px-2 py-1 rounded bg-[#1A1A1A] text-xs text-gray-200 border border-[#2A2A2A] opacity-0 translate-y-1 group-hover:opacity-100 group-hover:translate-y-0 transition-all whitespace-nowrap">
                  Kansela
                </span>
              </div>
            ) : (
              <button
                type="submit"
                disabled={!input.trim() && !selectedFile}
                className="p-2.5 bg-[#20B8CD] hover:bg-[#1BA5BA] disabled:bg-[#2A2A2A] disabled:cursor-not-allowed text-white rounded-xl transition-all"
              >
                <svg
                  xmlns="http://www.w3.org/2000/svg"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="1.8"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  className="w-5 h-5"
                >
                  <path d="M5 12h14" />
                  <path d="M13 6l6 6-6 6" />
                </svg>
              </button>
            )}
          </div>
        </div>
      </form>
      {mode === "welcome" && (
        <div className="mt-3 grid grid-cols-1 sm:grid-cols-2 gap-2">
          {RECOMMENDED_QUESTIONS.map((question) => (
            <button
              key={question.tetun}
              type="button"
              onClick={() => handleSelectSuggestion(question.tetun)}
              className="w-full px-3 py-2 rounded-xl border border-[#2A2A2A] bg-[#1A1A1A] text-sm text-left text-gray-200 hover:border-[#20B8CD] hover:text-white transition-colors"
            >
              <span>{question.tetun}</span>{" "}
              <span className="text-[#20B8CD]">({question.english})</span>
            </button>
          ))}
        </div>
      )}
      {helperText && (
        <p className={`${helperMarginClass} text-xs text-gray-400 text-center`}>
          {helperText}
        </p>
      )}
    </>
  );
}

export default function ChatMessages({
  messages,
  user,
  input,
  loading,
  messagesEndRef,
  onChangeInput,
  onSubmit,
  onCancel,
  onToolsChange,
}: ChatMessagesProps) {
  const [statusPhase, setStatusPhase] = useState<"prosesa" | "analiza" | "finaliza">("prosesa");

  const hasPendingStream = messages.some(
    (msg) => msg.role === "assistant" && msg.streaming && !msg.content.trim()
  );

  useEffect(() => {
    let timerAnaliza: ReturnType<typeof setTimeout> | undefined;
    let timerFinaliza: ReturnType<typeof setTimeout> | undefined;

    if (hasPendingStream) {
      setStatusPhase("prosesa");
      timerAnaliza = setTimeout(() => {
        setStatusPhase("analiza");
      }, 2000);
      timerFinaliza = setTimeout(() => {
        setStatusPhase("finaliza");
      }, 5000);
    } else {
      setStatusPhase("prosesa");
    }

    return () => {
      if (timerAnaliza) clearTimeout(timerAnaliza);
      if (timerFinaliza) clearTimeout(timerFinaliza);
    };
  }, [hasPendingStream]);

  return (
    <>
      {/* Messages */}
      <div className="flex-1 min-h-0 overflow-y-auto">
        <div className="max-w-3xl mx-auto px-4 py-8 h-full pb-56 lg:pb-8">
          {messages.length === 0 && (
            <>
              {/* Mobile & small devices: centered welcome state */}
              <div className="lg:hidden flex flex-col items-center justify-center text-center h-full">
                <div className="mb-6">
                  <div className="w-16 h-16 mx-auto rounded-full overflow-hidden bg-gradient-to-br from-[#20B8CD] to-[#1BA5BA] flex items-center justify-center">
                    <img
                      src="/ai-avatar.png"
                      alt="AI assistant avatar"
                      className="w-full h-full object-cover"
                    />
                  </div>
                </div>
                <WelcomeText />
              </div>

              {/* Desktop & laptops: avatar + same welcome text above centered input */}
              <div className="hidden lg:flex h-full items-center justify-center">
                <div className="w-full">
                  <div className="mb-6 text-center flex flex-col items-center">
                    <div className="mb-3">
                      <div className="w-16 h-16 mx-auto rounded-full overflow-hidden bg-gradient-to-br from-[#20B8CD] to-[#1BA5BA] flex items-center justify-center">
                        <img
                          src="/ai-avatar.png"
                          alt="AI assistant avatar"
                          className="w-full h-full object-cover"
                        />
                      </div>
                    </div>
                    <WelcomeText />
                  </div>
                  <ChatInputWithSuggestions
                    mode="welcome"
                    input={input}
                    loading={loading}
                    onChangeInput={onChangeInput}
                    onSubmit={onSubmit}
                    placeholder={INPUT_PLACEHOLDER}
                    helperText={INPUT_HELPER_TEXT}
                    formClassName="mt-4 space-y-3"
                    helperMarginClass="mt-3"
                    onCancel={onCancel}
                    onToolsChange={onToolsChange}
                  />
                </div>
              </div>
            </>
          )}

          <div className="space-y-8">
            {messages.map((msg, i) => (
              <div key={msg.id ?? i} className="group">
                {msg.role === "user" ? (
                  <div className="flex gap-4 items-start">
                    <div className="w-8 h-8 rounded-full bg-gradient-to-br from-[#20B8CD] to-[#1BA5BA] flex items-center justify-center text-white font-semibold text-sm flex-shrink-0 overflow-hidden">
                      {user?.avatar_url ? (
                        <img src={user.avatar_url} alt={user.name} className="w-full h-full object-cover" />
                      ) : (
                        (user?.name[0].toUpperCase() || "U")
                      )}
                    </div>
                    <div className="flex-1 pt-1">
                      <div className="text-white text-base leading-relaxed whitespace-pre-wrap">
                        {msg.content}
                      </div>
                    </div>
                  </div>
                ) : (
                  <div className="flex gap-4 items-start">
                    <div className="flex items-center gap-2 flex-shrink-0 text-gray-300 text-sm">
                      <div className="w-8 h-8 rounded-full bg-[#2A2A2A] flex items-center justify-center overflow-hidden">
                        <img
                          src="/ai-avatar.png"
                          alt="AI assistant avatar"
                          className="w-full h-full object-cover"
                        />
                      </div>
                      {msg.streaming && !msg.content.trim() && (
                        <div className="flex items-center gap-1.5">
                          <svg
                            xmlns="http://www.w3.org/2000/svg"
                            viewBox="0 0 24 24"
                            fill="none"
                            className="w-5 h-5 animate-spin"
                          >
                            <circle
                              cx="12"
                              cy="12"
                              r="10"
                              stroke="rgba(255,255,255,0.3)"
                              strokeWidth="4"
                            />
                            <path
                              fill="#FFFFFF"
                              d="M4 12a8 8 0 018-8v4l3-3-3-3v4A10 10 0 002 12h2z"
                            />
                          </svg>
                          <span className="text-gray-400 text-sm">
                            {statusPhase === "prosesa"
                              ? "Prosesa..."
                              : statusPhase === "analiza"
                              ? "Analiza…"
                              : "Finaliza..."}
                          </span>
                        </div>
                      )}
                    </div>
                    <div className="flex-1 pt-1">
                      {renderContent(msg.content)}
                      {msg.content && !msg.streaming && (
                        <MessageActions
                          messageId={msg.id}
                          messageContent={msg.content}
                          userId={user?.id}
                        />
                      )}
                    </div>
                  </div>
                )}
              </div>
            ))}
          </div>
          <div ref={messagesEndRef} className="h-56 lg:h-0" />
        </div>
      </div>

      {/* Input Area */}
      {/* Single bottom input: fixed on mobile, conditional on desktop */}
      <div
        className={`bg-[#0D0D0D] p-4 fixed lg:static inset-x-0 bottom-0 ${
          messages.length > 0 ? "lg:block" : "lg:hidden"
        }`}
      >
        <ChatInputWithSuggestions
          mode="mobile"
          input={input}
          loading={loading}
          onChangeInput={onChangeInput}
          onSubmit={onSubmit}
          placeholder={INPUT_PLACEHOLDER}
          helperText={INPUT_HELPER_TEXT}
          formClassName="max-w-3xl mx-auto space-y-3"
          helperMarginClass="mt-1"
          onCancel={onCancel}
          onToolsChange={onToolsChange}
        />
      </div>
    </>
  );
}
