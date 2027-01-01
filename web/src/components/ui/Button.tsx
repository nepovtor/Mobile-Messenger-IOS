import type { ButtonHTMLAttributes, PropsWithChildren } from "react";
import clsx from "clsx";
import { Spinner } from "@/components/ui/Spinner";

type ButtonProps = PropsWithChildren<
  ButtonHTMLAttributes<HTMLButtonElement> & {
    variant?: "primary" | "secondary" | "ghost" | "danger";
    block?: boolean;
    size?: "sm" | "md" | "lg";
    isLoading?: boolean;
  }
>;

export function Button({
  children,
  className,
  variant = "primary",
  block = false,
  size = "md",
  isLoading = false,
  disabled,
  ...props
}: ButtonProps) {
  return (
    <button
      className={clsx(
        "inline-flex items-center justify-center gap-2 min-h-11 rounded-xl font-semibold transition-colors",
        "disabled:cursor-not-allowed disabled:opacity-60",
        block && "w-full",
        size === "sm" && "px-3.5 py-2 text-xs",
        size === "md" && "px-4.5 py-3 text-sm",
        size === "lg" && "px-5 py-3.5 text-sm",
        variant === "primary" &&
          "border border-transparent bg-[var(--app-action)] text-[var(--app-action-text)] hover:bg-[var(--app-action-hover)]",
        variant === "secondary" &&
          "border border-[var(--bf-control-border)] bg-[var(--bf-control)] text-[var(--bf-text)] hover:border-[var(--bf-accent)] hover:bg-[var(--bf-raised)]",
        variant === "ghost" &&
          "text-[var(--bf-text)] hover:bg-[var(--bf-hover)] hover:text-[var(--bf-text)]",
        variant === "danger" &&
          "border border-[var(--bf-border)] bg-[var(--bf-danger-bg)] text-[var(--bf-danger)] hover:bg-[var(--bf-danger-hover)]",
        className,
      )}
      disabled={disabled || isLoading}
      aria-busy={isLoading || undefined}
      {...props}
    >
      {isLoading ? <Spinner className="h-4 w-4" /> : null}
      {children}
    </button>
  );
}
