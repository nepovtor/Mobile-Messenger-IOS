import { ArrowDown, MessageCircleMore } from "lucide-react";
import { useLayoutEffect, useRef, useState } from "react";
import type { Message } from "@/features/chat/types/message";
import { formatMessageDayLabel, isSameMessageDay } from "@/utils/date";
import { Skeleton } from "@/components/ui/Skeleton";
import { MessageBubble } from "@/features/chat/ui/MessageBubble";

export function MessageList({
  messages,
  currentUserId,
  isLoading,
  typingParticipants,
  showAuthors,
  onRetry,
  onEditMessage,
  onDeleteMessage,
}: {
  messages: Message[];
  currentUserId: string;
  isLoading: boolean;
  typingParticipants: string[];
  showAuthors: boolean;
  onRetry: (clientMessageId: string) => void;
  onEditMessage: (messageId: string, text: string) => Promise<void>;
  onDeleteMessage: (messageId: string) => Promise<void>;
}) {
  const listRef = useRef<HTMLDivElement | null>(null);
  const followLatestRef = useRef(true);
  const previousLastIDRef = useRef<string | undefined>(undefined);
  const [showNewMessages, setShowNewMessages] = useState(false);

  useLayoutEffect(() => {
    const list = listRef.current;
    if (!list) return;
    const latest = messages.at(-1);
    const previous = previousLastIDRef.current;
    const latestID = latest
      ? `${latest.authorID}:${latest.clientMessageId ?? latest.id}`
      : undefined;
    const latestChanged = previous !== undefined && latestID !== previous;
    previousLastIDRef.current = latestID;
    if (
      followLatestRef.current ||
      (latestChanged && latest?.isLocal && latest.authorID === currentUserId)
    ) {
      list.scrollTop = list.scrollHeight;
      followLatestRef.current = true;
      setShowNewMessages(false);
    } else if (latestChanged) {
      setShowNewMessages(true);
    }
  }, [messages, typingParticipants, currentUserId]);

  if (isLoading && messages.length === 0) {
    return (
      <div className="flex h-full flex-col gap-2 overflow-y-auto px-3 py-4 sm:px-6 sm:py-5">
        <Skeleton className="h-16 w-2/3 rounded-[18px]" />
        <Skeleton className="ml-auto h-20 w-3/4 rounded-[18px]" />
        <Skeleton className="h-16 w-1/2 rounded-[18px]" />
      </div>
    );
  }

  if (messages.length === 0) {
    return (
      <div className="flex h-full items-center justify-center px-6 text-center">
        <div>
          <div className="mx-auto flex h-14 w-14 items-center justify-center rounded-[20px] border border-[var(--bf-border)] bg-[var(--bf-hover)] text-[var(--bf-info)]">
            <MessageCircleMore className="h-6 w-6" />
          </div>
          <h3 className="mt-4 text-lg font-semibold text-[var(--bf-text)]">
            Нет сообщений
          </h3>
          <p className="mt-2 text-sm text-[var(--bf-muted)]">
            Напишите первое сообщение
          </p>
        </div>
      </div>
    );
  }

  return (
    <div className="relative h-full">
      <div
        ref={listRef}
        aria-label="История сообщений"
        className="flex h-full flex-col gap-2 overflow-y-auto px-3 py-4 sm:px-6 sm:py-5"
        onScroll={(event) => {
          const list = event.currentTarget;
          followLatestRef.current =
            list.scrollHeight - list.scrollTop - list.clientHeight <= 64;
          if (followLatestRef.current) setShowNewMessages(false);
        }}
      >
        <div className="min-h-0 flex-1" aria-hidden="true" />
        {messages.map((message, index) => {
          const previous = messages[index - 1];
          const isOwn = message.authorID === currentUserId;
          const showAuthor =
            showAuthors && !previous
              ? true
              : showAuthors && previous.authorID !== message.authorID;
          const showDayDivider =
            !previous ||
            !isSameMessageDay(previous.createdAt, message.createdAt);

          return (
            <div
              key={`${message.id}:${message.clientMessageId ?? ""}`}
              className="bf-history-content shrink-0 space-y-2"
            >
              {showDayDivider ? (
                <div className="flex items-center justify-center gap-3 py-3">
                  <i
                    className="h-px max-w-24 flex-1 bg-[var(--bf-border)]"
                    aria-hidden="true"
                  />
                  <span className="rounded-full bg-[var(--bf-hover)] px-2.5 py-1 text-[11px] text-[var(--bf-muted)]">
                    {formatMessageDayLabel(message.createdAt)}
                  </span>
                  <i
                    className="h-px max-w-24 flex-1 bg-[var(--bf-border)]"
                    aria-hidden="true"
                  />
                </div>
              ) : null}

              <MessageBubble
                message={message}
                isOwn={isOwn}
                showAuthor={showAuthor}
                onEditMessage={
                  isOwn &&
                  !message.isLocal &&
                  !message.deletedAt &&
                  message.kind === "text" &&
                  message.status !== "sending" &&
                  message.status !== "failed"
                    ? (text) => onEditMessage(message.id, text)
                    : undefined
                }
                onDeleteMessage={
                  isOwn &&
                  !message.isLocal &&
                  !message.deletedAt &&
                  message.status !== "sending" &&
                  message.status !== "failed"
                    ? () => onDeleteMessage(message.id)
                    : undefined
                }
                onRetry={
                  isOwn &&
                  message.clientMessageId &&
                  message.status === "failed"
                    ? () => onRetry(message.clientMessageId!)
                    : undefined
                }
              />
            </div>
          );
        })}

        {typingParticipants.length > 0 ? (
          <div className="bf-history-content flex shrink-0 justify-start">
            <div className="rounded-[20px] rounded-bl-md bg-[var(--bf-hover)] px-3 py-2 text-sm text-[var(--bf-info)]">
              {typingParticipants.join(", ")} печатает...
            </div>
          </div>
        ) : null}
      </div>
      {showNewMessages ? (
        <button
          type="button"
          className="absolute bottom-3 right-4 flex items-center gap-2 rounded-full border border-[var(--bf-control-border)] bg-[var(--bf-sidebar)] px-4 py-3 text-sm text-[var(--bf-text)] shadow-lg"
          onClick={() => {
            const list = listRef.current;
            if (list) list.scrollTop = list.scrollHeight;
            followLatestRef.current = true;
            setShowNewMessages(false);
          }}
        >
          <ArrowDown className="h-4 w-4" aria-hidden="true" />К новым сообщениям
        </button>
      ) : null}
    </div>
  );
}
