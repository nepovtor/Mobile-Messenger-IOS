import clsx from "clsx";
import type { ChatSummary } from "@/features/chat/types/chat";
import { formatChatTimestamp } from "@/utils/date";
import { Avatar } from "@/components/ui/Avatar";

export function ChatListItem({
  chat,
  isActive,
  onClick,
}: {
  chat: ChatSummary;
  isActive: boolean;
  onClick: () => void;
}) {
  const isDirectChat = chat.participantCount <= 2;
  const preview =
    chat.typingParticipants.length > 0
      ? `${chat.typingParticipants.join(", ")} печатает...`
      : chat.lastMessagePreview || "Нет сообщений";

  return (
    <button
      type="button"
      aria-current={isActive || undefined}
      className={clsx(
        "w-full rounded-xl border-l-[3px] border-transparent px-3 py-3 text-left transition-colors",
        isActive
          ? "!border-[var(--app-selection-edge)] bg-[var(--app-selected)]"
          : "hover:bg-[var(--bf-hover)] active:bg-[var(--bf-hover)]",
      )}
      onClick={onClick}
    >
      <div className="flex items-center gap-3">
        <Avatar
          name={chat.title}
          size="sm"
          className="h-12 w-12 rounded-full text-sm shadow-none"
        />
        <div className="min-w-0 flex-1">
          <div className="flex items-start gap-3">
            <div className="min-w-0 flex-1">
              <p className="truncate text-[15px] font-semibold text-[var(--bf-text)]">
                {chat.title}
              </p>
              <p
                className={clsx(
                  "mt-1 truncate text-[13px] leading-5",
                  chat.typingParticipants.length > 0
                    ? "text-[var(--bf-info)]"
                    : "text-[var(--bf-muted)]",
                )}
              >
                {preview}
              </p>
              {!isDirectChat && chat.typingParticipants.length === 0 ? (
                <p className="mt-1 text-xs text-[var(--bf-muted)]">
                  {chat.participantCount} участников
                </p>
              ) : null}
            </div>
            <div className="flex shrink-0 flex-col items-end gap-2">
              <span
                className={clsx(
                  "text-xs tabular-nums",
                  chat.unreadCount > 0
                    ? "text-[var(--app-focus)]"
                    : "text-[var(--bf-muted)]",
                )}
              >
                {formatChatTimestamp(chat.lastActivity)}
              </span>
              {chat.unreadCount > 0 ? (
                <span
                  role="img"
                  aria-label={`Непрочитанных: ${chat.unreadCount}`}
                  className="min-w-6 rounded-full bg-[var(--app-action)] px-1.5 py-0.5 text-center text-xs font-semibold tabular-nums text-[var(--app-action-text)]"
                >
                  {chat.unreadCount > 99 ? "99+" : chat.unreadCount}
                </span>
              ) : null}
            </div>
          </div>
        </div>
      </div>
    </button>
  );
}
