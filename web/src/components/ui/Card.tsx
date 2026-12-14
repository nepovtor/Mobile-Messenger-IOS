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
        "rounded-2xl border border-white/10 bg-[#181d26]",
        className,
      )}
      {...props}
    >
      {children}
    </div>
  );
}
