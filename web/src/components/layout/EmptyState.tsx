import { MessageSquareText } from "lucide-react";

export function EmptyState() {
  return (
    <section
      aria-labelledby="empty-dialog-title"
      className="flex h-full min-h-0 flex-col items-center justify-center px-6 py-8 text-center"
    >
      <div
        aria-hidden="true"
        className="flex h-16 w-16 items-center justify-center rounded-2xl border border-[var(--app-border)] bg-[var(--app-selected)]"
      >
        <MessageSquareText className="h-7 w-7 text-[var(--app-action)]" />
      </div>
      <h2
        id="empty-dialog-title"
        className="mt-5 text-xl font-semibold text-[var(--app-text)]"
      >
        Выберите диалог
      </h2>
      <p className="mt-2 max-w-[17rem] text-sm leading-relaxed text-[var(--app-muted)]">
        Откройте чат или найдите контакт, чтобы начать переписку.
      </p>
    </section>
  );
}
