import { forwardRef } from "react";
import type { InputHTMLAttributes, TextareaHTMLAttributes } from "react";
import clsx from "clsx";

export const Input = forwardRef<
  HTMLInputElement,
  InputHTMLAttributes<HTMLInputElement>
>(function Input({ className, ...props }, ref) {
  return (
    <input
      ref={ref}
      className={clsx(
        "w-full rounded-xl border border-white/10 bg-[#10141b] px-4 py-3.5 text-sm text-white placeholder:text-slate-500",
        "transition-colors caret-blue-200",
        "focus:border-blue-200/70 focus:outline-none focus:ring-2 focus:ring-blue-300/20",
        className,
      )}
      {...props}
    />
  );
});

export const Textarea = forwardRef<
  HTMLTextAreaElement,
  TextareaHTMLAttributes<HTMLTextAreaElement>
>(function Textarea({ className, ...props }, ref) {
  return (
    <textarea
      ref={ref}
      className={clsx(
        "w-full resize-none rounded-xl border border-white/10 bg-[#10141b] px-4 py-3.5 text-sm text-white placeholder:text-slate-500",
        "transition-colors caret-blue-200",
        "focus:border-blue-200/70 focus:outline-none focus:ring-2 focus:ring-blue-300/20",
        className,
      )}
      {...props}
    />
  );
});
