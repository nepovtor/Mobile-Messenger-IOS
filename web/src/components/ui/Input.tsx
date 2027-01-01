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
        "w-full rounded-xl border border-[var(--bf-control-border)] bg-[var(--app-control)] px-3.5 py-3 text-base text-[var(--bf-text)] placeholder:text-[var(--bf-muted)]",
        "transition-colors caret-[var(--app-focus)] disabled:cursor-not-allowed disabled:opacity-65 aria-invalid:border-[var(--bf-danger)]",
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
        "w-full resize-none rounded-xl border border-[var(--bf-control-border)] bg-[var(--app-control)] px-3.5 py-3 text-base text-[var(--bf-text)] placeholder:text-[var(--bf-muted)]",
        "transition-colors caret-[var(--app-focus)] disabled:cursor-not-allowed disabled:opacity-65 aria-invalid:border-[var(--bf-danger)]",
        "focus:border-[var(--app-focus)] focus:outline-none focus:ring-2 focus:ring-[var(--app-focus)]/35",
        className,
      )}
      {...props}
    />
  );
});
