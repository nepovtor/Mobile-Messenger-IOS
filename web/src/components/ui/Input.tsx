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
        "w-full rounded-xl border border-[var(--app-border)] bg-[var(--app-control)] px-4 py-3.5 text-sm text-white placeholder:text-slate-400",
        "transition-colors caret-[var(--app-focus)] disabled:cursor-not-allowed disabled:opacity-65 aria-invalid:border-rose-400",
        "focus:border-[var(--app-focus)] focus:outline-none focus:ring-2 focus:ring-[var(--app-focus)]/35",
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
        "w-full resize-none rounded-xl border border-[var(--app-border)] bg-[var(--app-control)] px-4 py-3.5 text-sm text-white placeholder:text-slate-400",
        "transition-colors caret-[var(--app-focus)] disabled:cursor-not-allowed disabled:opacity-65 aria-invalid:border-rose-400",
        "focus:border-[var(--app-focus)] focus:outline-none focus:ring-2 focus:ring-[var(--app-focus)]/35",
        className,
      )}
      {...props}
    />
  );
});
