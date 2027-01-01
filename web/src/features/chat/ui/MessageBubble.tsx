import clsx from "clsx";
import {
  AlertCircle,
  Check,
  CheckCheck,
  Clock3,
  Ellipsis,
  Pencil,
  RotateCcw,
  Trash2,
  Volume2,
} from "lucide-react";
import { useEffect, useId, useRef, useState } from "react";
import { toastStore } from "@/shared/model/toastStore";
import type { Message, MessageStatus } from "@/features/chat/types/message";
import { formatMessageTimestamp } from "@/utils/date";
import { Button } from "@/components/ui/Button";

const messageStatusMeta = {
  sending: {
    icon: Clock3,
    label: "Отправляется",
  },
  sent: {
    icon: Check,
    label: "Отправлено",
  },
  delivered: {
    icon: CheckCheck,
    label: "Доставлено",
  },
  read: {
    icon: CheckCheck,
    label: "Прочитано",
  },
  failed: {
    icon: AlertCircle,
    label: "Не отправлено",
  },
} as const;

function getMessageStatusMeta(status: MessageStatus) {
  return messageStatusMeta[status];
}

function getMessageText(message: Message) {
  if (message.deletedAt) {
    return message.text || "Сообщение удалено";
  }

  if (message.text) {
    return message.text;
  }

  if (message.kind === "image") {
    return "Изображение";
  }
  if (message.kind === "audio") {
    return "Голосовое сообщение";
  }
  return "Сообщение";
}

export function MessageBubble({
  message,
  isOwn,
  showAuthor,
  onRetry,
  onEditMessage,
  onDeleteMessage,
}: {
  message: Message;
  isOwn: boolean;
  showAuthor: boolean;
  onRetry?: () => void;
  onEditMessage?: (text: string) => Promise<void>;
  onDeleteMessage?: () => Promise<void>;
}) {
  const [draft, setDraft] = useState(message.text ?? "");
  const [isEditing, setEditing] = useState(false);
  const [isSaving, setSaving] = useState(false);
  const [isDeleting, setDeleting] = useState(false);
  const [isMenuOpen, setMenuOpen] = useState(false);
  const [mediaFailed, setMediaFailed] = useState(false);
  const actionsId = useId();
  const actionsButtonRef = useRef<HTMLButtonElement>(null);
  const editInputRef = useRef<HTMLTextAreaElement>(null);
  const wasEditing = useRef(false);
  const statusMeta = getMessageStatusMeta(message.status);
  const StatusIcon = statusMeta.icon;
  const canManage = Boolean(
    isOwn &&
    !isEditing &&
    !message.deletedAt &&
    (onEditMessage || onDeleteMessage),
  );

  useEffect(() => {
    if (isEditing) {
      editInputRef.current?.focus();
    } else if (wasEditing.current) {
      actionsButtonRef.current?.focus();
    }
    wasEditing.current = isEditing;
  }, [isEditing]);

  async function handleSave() {
    if (!onEditMessage) {
      return;
    }

    setSaving(true);
    try {
      await onEditMessage(draft.trim());
      setEditing(false);
    } catch (error) {
      toastStore.getState().showToast({
        tone: "danger",
        title: "Сообщение",
        message:
          error instanceof Error
            ? error.message
            : "Не удалось изменить сообщение.",
      });
    } finally {
      setSaving(false);
    }
  }

  async function handleDelete() {
    if (!onDeleteMessage) {
      return;
    }

    setDeleting(true);
    try {
      await onDeleteMessage();
      setMenuOpen(false);
    } catch (error) {
      toastStore.getState().showToast({
        tone: "danger",
        title: "Сообщение",
        message:
          error instanceof Error
            ? error.message
            : "Не удалось удалить сообщение.",
      });
    } finally {
      setDeleting(false);
    }
  }

  return (
    <div
      className={clsx("group flex", isOwn ? "justify-end" : "justify-start")}
      onKeyDown={(event) => {
        if (event.key === "Escape" && isMenuOpen) {
          event.stopPropagation();
          setMenuOpen(false);
          actionsButtonRef.current?.focus();
        }
      }}
    >
      <div className="relative min-w-0 max-w-[92%] sm:max-w-[78%]">
        {showAuthor && !isOwn ? (
          <p className="mb-1 px-1 text-xs font-medium text-[var(--bf-info)]">
            {message.authorName}
          </p>
        ) : null}

        <div
          className={clsx(
            "rounded-2xl border px-3.5 py-2.5 sm:px-4",
            message.status === "failed"
              ? "border-[var(--bf-danger)] bg-[var(--bf-danger-bg)] text-[var(--bf-danger)]"
              : isOwn
                ? "rounded-br-md border-[var(--bf-border)] bg-[var(--app-bubble-own)] text-[var(--bf-text)]"
                : "rounded-bl-md border-[var(--bf-border)] bg-[var(--app-bubble-incoming)] text-[var(--bf-text)]",
            message.status === "sending" && "opacity-90",
          )}
        >
          {isEditing ? (
            <div className="space-y-3">
              <textarea
                aria-label="Изменить текст сообщения"
                ref={editInputRef}
                className="min-h-22 w-full rounded-xl border border-[var(--bf-control-border)] bg-[var(--app-control)] px-3 py-2 text-[15px] text-[var(--bf-text)] focus:border-[var(--app-focus)]"
                value={draft}
                onChange={(event) => setDraft(event.target.value)}
                maxLength={4000}
              />
              <div className="flex justify-end gap-2">
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => {
                    setDraft(message.text ?? "");
                    setEditing(false);
                  }}
                >
                  Отмена
                </Button>
                <Button
                  size="sm"
                  disabled={isSaving || draft.trim().length === 0}
                  onClick={() => void handleSave()}
                >
                  {isSaving ? "Сохранение..." : "Сохранить"}
                </Button>
              </div>
            </div>
          ) : (
            <>
              {message.deletedAt || message.kind === "text" ? (
                <p
                  className={clsx(
                    "whitespace-pre-wrap [overflow-wrap:anywhere] text-base leading-relaxed",
                    message.deletedAt && "italic opacity-80",
                  )}
                >
                  {getMessageText(message)}
                </p>
              ) : message.kind === "image" ? (
                message.mediaURL && !mediaFailed ? (
                  <div className="space-y-2">
                    <img
                      src={message.mediaURL}
                      alt={message.text || "Изображение"}
                      loading="lazy"
                      className="max-h-96 max-w-full rounded-xl object-contain"
                      onError={() => setMediaFailed(true)}
                    />
                    {message.text ? (
                      <p className="whitespace-pre-wrap [overflow-wrap:anywhere] text-base leading-relaxed">
                        {message.text}
                      </p>
                    ) : null}
                  </div>
                ) : (
                  <p className="text-sm leading-6 text-[var(--bf-text)]">
                    Изображение недоступно
                  </p>
                )
              ) : message.mediaURL && !mediaFailed ? (
                <div className="min-w-0 max-w-full space-y-2 sm:min-w-56">
                  <div className="flex items-center gap-2 text-xs font-medium text-[var(--bf-text)]">
                    <Volume2 className="h-4 w-4" />
                    Голосовое сообщение
                  </div>
                  <audio
                    controls
                    preload="metadata"
                    aria-label="Голосовое сообщение"
                    src={message.mediaURL}
                    className="h-11 w-full max-w-72"
                    onError={() => setMediaFailed(true)}
                  />
                  {message.text ? (
                    <p className="whitespace-pre-wrap [overflow-wrap:anywhere] text-base leading-relaxed">
                      {message.text}
                    </p>
                  ) : null}
                </div>
              ) : (
                <p className="text-sm leading-6 text-[var(--bf-text)]">
                  Голосовое сообщение недоступно
                </p>
              )}

              <div
                className={clsx(
                  "mt-1 flex flex-wrap items-center justify-end gap-1.5 text-xs tabular-nums",
                  "text-[var(--bf-muted)]",
                  message.status === "failed" && "text-[var(--bf-danger)]",
                )}
              >
                {message.editedAt ? <span>изм.</span> : null}
                <span>{formatMessageTimestamp(message.createdAt)}</span>
                {isOwn ? (
                  <span
                    role="img"
                    aria-label={statusMeta.label}
                    title={statusMeta.label}
                    className={clsx(
                      "inline-flex items-center gap-1",
                      message.status === "read" && "text-[var(--bf-focus)]",
                    )}
                  >
                    <StatusIcon aria-hidden="true" className="h-4 w-4" />
                    {message.status === "read" ? (
                      <span aria-hidden="true">проч.</span>
                    ) : null}
                  </span>
                ) : null}
                {canManage ? (
                  <button
                    type="button"
                    ref={actionsButtonRef}
                    aria-label="Действия с сообщением"
                    aria-expanded={isMenuOpen}
                    aria-controls={isMenuOpen ? actionsId : undefined}
                    className="-my-1 inline-flex min-h-11 min-w-11 items-center justify-center rounded-lg text-current transition-colors hover:bg-[var(--bf-raised)] focus-visible:bg-[var(--bf-raised)]"
                    onClick={() => setMenuOpen((value) => !value)}
                  >
                    <Ellipsis aria-hidden="true" className="h-5 w-5" />
                  </button>
                ) : null}
              </div>
            </>
          )}
        </div>

        {message.status === "failed" && onRetry ? (
          <div
            className={clsx(
              "mt-1.5 flex",
              isOwn ? "justify-end" : "justify-start",
            )}
          >
            <button
              type="button"
              className="inline-flex items-center gap-1 min-h-11 rounded-lg px-3 text-xs text-[var(--bf-danger)] transition hover:bg-[var(--bf-danger-bg)] hover:text-[var(--bf-danger)]"
              onClick={onRetry}
            >
              <RotateCcw aria-hidden="true" className="h-4 w-4" />
              Повторить
            </button>
          </div>
        ) : null}

        {message.status === "failed" && message.error ? (
          <p className="mt-1 px-1 text-[11px] text-[var(--bf-danger)]">
            {message.error}
          </p>
        ) : null}

        {isMenuOpen && canManage ? (
          <div
            id={actionsId}
            aria-label="Действия с сообщением"
            role="group"
            className="mt-1 min-w-0 rounded-xl border border-[var(--app-border)] bg-[var(--app-surface)] p-1"
          >
            {onEditMessage ? (
              <button
                type="button"
                className="flex w-full items-center gap-2 min-h-11 rounded-lg px-3 py-2 text-left text-sm text-[var(--bf-text)] transition hover:bg-[var(--bf-hover)]"
                onClick={() => {
                  setDraft(message.text ?? "");
                  setEditing(true);
                  setMenuOpen(false);
                }}
              >
                <Pencil className="h-4 w-4" />
                Изменить
              </button>
            ) : null}
            {onDeleteMessage ? (
              <button
                type="button"
                className="flex w-full items-center gap-2 min-h-11 rounded-lg px-3 py-2 text-left text-sm text-[var(--bf-danger)] transition hover:bg-[var(--bf-danger-bg)]"
                disabled={isDeleting}
                onClick={() => void handleDelete()}
              >
                <Trash2 className="h-4 w-4" />
                {isDeleting ? "Удаление..." : "Удалить"}
              </button>
            ) : null}
          </div>
        ) : null}
      </div>
    </div>
  );
}
