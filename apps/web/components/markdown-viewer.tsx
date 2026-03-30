"use client";

import ReactMarkdown from "react-markdown";
import { cn } from "@/lib/utils";

interface MarkdownViewerProps {
  content: string;
  className?: string;
}

export function MarkdownViewer({ content, className }: MarkdownViewerProps) {
  if (!content) {
    return null;
  }

  return (
    <div
      className={cn(
        "prose prose-sm max-w-none",
        "prose-headings:font-semibold prose-headings:text-slate-900",
        "prose-h1:mb-4 prose-h1:mt-6 prose-h1:text-2xl",
        "prose-h2:mb-3 prose-h2:mt-5 prose-h2:text-xl",
        "prose-h3:mb-2 prose-h3:mt-4 prose-h3:text-lg",
        "prose-h4:mb-2 prose-h4:mt-3 prose-h4:text-base",
        "prose-p:mb-3 prose-p:leading-relaxed prose-p:text-slate-700",
        "prose-ul:my-2 prose-ul:pl-5 prose-ol:my-2 prose-ol:pl-5",
        "prose-li:my-1 prose-li:text-slate-700",
        "prose-a:text-blue-600 prose-a:underline prose-a:underline-offset-2",
        "prose-code:rounded-md prose-code:bg-slate-100 prose-code:px-1.5 prose-code:py-0.5 prose-code:text-[0.85em]",
        "prose-code:before:content-none prose-code:after:content-none",
        "prose-pre:overflow-x-auto prose-pre:rounded-lg prose-pre:bg-slate-900 prose-pre:p-4 prose-pre:text-slate-100",
        "prose-blockquote:border-l-4 prose-blockquote:border-slate-300 prose-blockquote:pl-4 prose-blockquote:italic prose-blockquote:text-slate-500",
        "prose-strong:text-slate-900",
        "prose-hr:my-6 prose-hr:border-slate-200",
        className
      )}
    >
      <ReactMarkdown>{content}</ReactMarkdown>
    </div>
  );
}

