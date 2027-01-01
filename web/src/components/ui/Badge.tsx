import type { PropsWithChildren } from "react";
import clsx from "clsx";

export function Badge({
  children,
  tone = "neutral",
  pulseDot = false,
}: PropsWithChildren<{
  tone?: "neutral" | "success" | "warning" | "danger";
  pulseDot?: boolean;
}>) {
  return (
    <span
      className={clsx(
        "inline-flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-xs font-medium leading-snug",
        tone === "neutral" &&
          "border-[var(--bf-border)] bg-[var(--bf-hover)] text-[var(--bf-text)]",
        tone === "success" &&
          "border-[var(--bf-border)] bg-[var(--bf-success-bg)] text-[var(--bf-success)]",
        tone === "warning" &&
          "border-[var(--bf-border)] bg-[var(--bf-warning-bg)] text-[var(--bf-warning)]",
        tone === "danger" &&
          "border-[var(--bf-border)] bg-[var(--bf-danger-bg)] text-[var(--bf-danger)]",
      )}
    >
      {pulseDot ? (
        <span
          aria-hidden="true"
          className={clsx(
            "h-1.5 w-1.5 rounded-full",
            tone === "neutral" && "bg-[var(--bf-muted)]",
            tone === "success" && "bg-[var(--bf-success)]",
            tone === "warning" && "bg-[var(--bf-warning)]",
            tone === "danger" && "bg-[var(--bf-danger)]",
          )}
        />
      ) : null}
      {children}
    </span>
  );
}
