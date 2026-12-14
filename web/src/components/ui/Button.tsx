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
        "inline-flex items-center justify-center gap-2 min-h-10 rounded-xl font-semibold transition-colors",
        "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-cyan-200/70 focus-visible:ring-offset-2 focus-visible:ring-offset-slate-950",
        "disabled:cursor-not-allowed disabled:opacity-60",
        block && "w-full",
        size === "sm" && "px-3.5 py-2 text-xs",
        size === "md" && "px-4.5 py-3 text-sm",
        size === "lg" && "px-5 py-3.5 text-sm",
        variant === "primary" &&
          "border border-transparent bg-blue-600 text-white hover:bg-blue-500",
        variant === "secondary" &&
          "border border-white/12 bg-white/[0.06] text-white hover:border-white/18 hover:bg-white/[0.1]",
        variant === "ghost" &&
          "text-slate-300 hover:bg-white/[0.06] hover:text-white",
        variant === "danger" &&
          "border border-rose-400/28 bg-rose-500/12 text-rose-50 hover:bg-rose-500/20",
        className,
      )}
      disabled={disabled || isLoading}
      {...props}
    >
      {isLoading ? <Spinner className="h-4 w-4" /> : null}
      {children}
    </button>
  );
}
