import clsx from "clsx";

export function Skeleton({ className }: { className?: string }) {
  return (
    <div
      aria-hidden="true"
      className={clsx(
        "animate-pulse rounded-2xl border border-white/8 bg-white/[0.07]",
        className,
      )}
    />
  );
}
