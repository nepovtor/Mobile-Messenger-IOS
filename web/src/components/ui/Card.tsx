import type { HTMLAttributes, PropsWithChildren } from "react";
import clsx from "clsx";

export function Card({
  children,
  className,
  ...props
}: PropsWithChildren<HTMLAttributes<HTMLDivElement>>) {
  return (
    <div
      className={clsx(
        "rounded-2xl border border-[var(--bf-border)] bg-[var(--bf-surface)]",
        className,
      )}
      {...props}
    >
      {children}
    </div>
  );
}
