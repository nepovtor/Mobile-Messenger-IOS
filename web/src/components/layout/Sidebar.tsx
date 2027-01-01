import clsx from "clsx";
import {
  LogOut,
  MapPinned,
  MessageSquareText,
  PencilLine,
  Search,
  Trash2,
  UserRound,
  Users,
} from "lucide-react";
import { useEffect, useId, useMemo, useRef, useState } from "react";
import { Link } from "react-router-dom";
import appIcon from "../../../../MobileMessengerIOS/Assets.xcassets/AppIcon.appiconset/icon-180.png";
import type { ConnectionState } from "@/features/chat/realtime/realtimeTypes";
import { toastStore } from "@/shared/model/toastStore";
import type { CurrentUser } from "@/features/auth/types/auth";
import type { ChatSummary } from "@/features/chat/types/chat";
import type { ContactEntry } from "@/features/contacts/types/contact";
import { validateDisplayName } from "@/utils/displayName";
import { ChatList } from "@/features/chat/ui/ChatList";
import { ConnectionBadge } from "@/features/chat/ui/ConnectionBadge";
import { Avatar } from "@/components/ui/Avatar";
import { Button } from "@/components/ui/Button";
import { Input } from "@/components/ui/Input";
import { PushNotificationsPanel } from "@/features/push/ui/PushNotificationsPanel";
import { Skeleton } from "@/components/ui/Skeleton";
import { ThemeControl } from "@/components/ui/ThemeControl";

export function Sidebar({
  user,
  chats,
  contacts,
  selectedChatId,
  isLoading,
  isLoadingContacts,
  connectionState,
  isAddingContact,
  openingContactId,
  removingContactId,
  onSelectChat,
  onOpenContact,
  onAddContact,
  onRemoveContact,
  onUpdateDisplayName,
  onLogout,
}: {
  user: CurrentUser;
  chats: ChatSummary[];
  contacts: ContactEntry[];
  selectedChatId: string | null;
  isLoading: boolean;
  isLoadingContacts: boolean;
  connectionState: ConnectionState;
  isAddingContact: boolean;
  openingContactId: string | null;
  removingContactId: string | null;
  onSelectChat: (chatId: string) => void;
  onOpenContact: (contact: ContactEntry) => Promise<boolean>;
  onAddContact: (phone: string) => Promise<boolean>;
  onRemoveContact: (contact: ContactEntry) => Promise<boolean>;
  onUpdateDisplayName: (displayName: string) => Promise<void>;
  onLogout: () => void;
}) {
  const [query, setQuery] = useState("");
  const [phone, setPhone] = useState("");
  const [activeTab, setActiveTab] = useState<"chats" | "contacts">("chats");
  const [isMenuOpen, setMenuOpen] = useState(false);
  const profilePanelId = useId();
  const profileTrigger = useRef<HTMLButtonElement>(null);
  const [isEditingProfile, setEditingProfile] = useState(false);
  const [displayName, setDisplayName] = useState(user.displayName);
  const [isSavingProfile, setSavingProfile] = useState(false);

  useEffect(() => {
    setDisplayName(user.displayName);
  }, [user.displayName]);

  const filteredChats = useMemo(() => {
    if (!query.trim()) {
      return chats;
    }

    const normalized = query.trim().toLowerCase();
    return chats.filter((chat) =>
      [chat.title, chat.lastMessagePreview, ...chat.participantNames]
        .filter(Boolean)
        .some((value) => value!.toLowerCase().includes(normalized)),
    );
  }, [chats, query]);

  const filteredContacts = useMemo(() => {
    if (!query.trim()) {
      return contacts;
    }

    const normalized = query.trim().toLowerCase();
    return contacts.filter((contact) =>
      [contact.displayName, contact.phone].some((value) =>
        value.toLowerCase().includes(normalized),
      ),
    );
  }, [contacts, query]);

  const connectionDotClass = getConnectionDotClass(connectionState);

  return (
    <aside className="messenger-sidebar flex h-full min-h-0 flex-col">
      <div className="border-b border-[var(--bf-border)] px-4 py-3 sm:px-5 sm:py-4">
        <div className="flex items-center justify-between gap-3">
          <div className="flex min-w-0 items-center gap-3">
            <img
              src={appIcon}
              alt=""
              aria-hidden="true"
              className="h-10 w-10 rounded-[14px]"
              draggable={false}
            />
            <div className="min-w-0">
              <p className="bf-wordmark truncate text-xl leading-none">
                Backforth<span className="text-[var(--bf-accent)]">.</span>
              </p>
              <p className="bf-subtitle mt-1 truncate">Мессенджер</p>
            </div>
          </div>

          <div className="flex items-center gap-1.5">
            <Link
              to="/map"
              aria-label="Открыть карту"
              className="inline-flex h-11 w-11 items-center justify-center rounded-xl text-[var(--bf-text)] transition-colors hover:bg-[var(--bf-hover)] hover:text-[var(--app-focus)]"
            >
              <MapPinned className="h-4.5 w-4.5" />
            </Link>

            <div
              className="relative"
              onKeyDown={(event) => {
                if (event.key === "Escape" && isMenuOpen) {
                  event.stopPropagation();
                  setMenuOpen(false);
                  setEditingProfile(false);
                  profileTrigger.current?.focus();
                }
              }}
            >
              <button
                type="button"
                aria-label="Профиль"
                aria-expanded={isMenuOpen}
                aria-controls={isMenuOpen ? profilePanelId : undefined}
                ref={profileTrigger}
                className="relative inline-flex min-h-11 min-w-11 items-center justify-center rounded-xl p-0.5 transition-colors hover:bg-[var(--bf-hover)]"
                onClick={() => {
                  setMenuOpen((value) => !value);
                  setEditingProfile(false);
                }}
              >
                <Avatar
                  name={user.displayName}
                  size="sm"
                  className="h-10 w-10 rounded-xl text-[11px] shadow-none"
                />
                <span
                  aria-hidden="true"
                  className={clsx(
                    "absolute bottom-0.5 right-0.5 h-2.5 w-2.5 rounded-full ring-2 ring-[var(--bf-sidebar)]",
                    connectionDotClass,
                  )}
                />
              </button>

              {isMenuOpen ? (
                <div
                  id={profilePanelId}
                  role="region"
                  aria-label="Настройки профиля"
                  className="mobile-sheet-shadow absolute right-0 top-full z-20 mt-2 max-h-[70dvh] w-[min(310px,calc(100vw-2rem))] overflow-y-auto rounded-xl border border-[var(--app-border)] bg-[var(--app-surface)] p-3"
                >
                  <div className="flex items-center gap-3 border-b border-[var(--bf-border)] pb-3">
                    <Avatar name={user.displayName} size="md" />
                    <div className="min-w-0">
                      <p className="truncate text-sm font-semibold text-[var(--bf-text)]">
                        {user.displayName}
                      </p>
                      <p className="truncate text-xs text-[var(--bf-muted)]">
                        {user.phone ?? user.contact}
                      </p>
                      <div className="mt-2">
                        <ConnectionBadge state={connectionState} />
                      </div>
                    </div>
                  </div>

                  {isEditingProfile ? (
                    <div className="space-y-3 pt-3">
                      <div className="space-y-2">
                        <label
                          className="text-xs font-medium text-[var(--bf-text)]"
                          htmlFor="sidebar-display-name"
                        >
                          Имя
                        </label>
                        <Input
                          id="sidebar-display-name"
                          aria-label="Имя"
                          value={displayName}
                          onChange={(event) =>
                            setDisplayName(event.target.value)
                          }
                        />
                      </div>

                      <div className="grid grid-cols-2 gap-2">
                        <Button
                          variant="secondary"
                          onClick={() => {
                            setDisplayName(user.displayName);
                            setEditingProfile(false);
                          }}
                        >
                          Отмена
                        </Button>
                        <Button
                          isLoading={isSavingProfile}
                          disabled={isSavingProfile}
                          onClick={() => {
                            void (async () => {
                              const trimmed = displayName.trim();
                              const validationMessage =
                                validateDisplayName(trimmed);

                              if (validationMessage) {
                                toastStore.getState().showToast({
                                  tone: "warning",
                                  title: "Профиль",
                                  message: validationMessage,
                                });
                                return;
                              }

                              setSavingProfile(true);
                              try {
                                await onUpdateDisplayName(trimmed);
                                toastStore.getState().showToast({
                                  tone: "success",
                                  title: "Профиль",
                                  message: "Имя обновлено",
                                });
                                setEditingProfile(false);
                              } catch (error) {
                                toastStore.getState().showToast({
                                  tone: "danger",
                                  title: "Профиль",
                                  message:
                                    error instanceof Error
                                      ? error.message
                                      : "Не удалось обновить имя",
                                });
                              } finally {
                                setSavingProfile(false);
                              }
                            })();
                          }}
                        >
                          Сохранить
                        </Button>
                      </div>
                    </div>
                  ) : (
                    <div className="space-y-2 pt-3">
                      <button
                        type="button"
                        className="flex min-h-11 w-full items-center gap-2 rounded-xl px-3 py-2.5 text-left text-sm text-[var(--bf-text)] transition hover:bg-[var(--bf-hover)]"
                        onClick={() => setEditingProfile(true)}
                      >
                        <PencilLine className="h-4 w-4" />
                        Изменить имя
                      </button>
                      <button
                        type="button"
                        className="flex min-h-11 w-full items-center gap-2 rounded-xl px-3 py-2.5 text-left text-sm text-[var(--bf-danger)] transition hover:bg-[var(--bf-danger-bg)]"
                        onClick={onLogout}
                      >
                        <LogOut className="h-4 w-4" />
                        Выйти
                      </button>
                    </div>
                  )}

                  <div className="mt-3 space-y-3 border-t border-[var(--bf-border)] pt-3">
                    <ThemeControl />
                    <PushNotificationsPanel />
                  </div>
                </div>
              ) : null}
            </div>
          </div>
        </div>

        <div className="mt-5 flex items-baseline justify-between gap-2">
          <h1 className="text-2xl font-semibold tracking-[-0.035em] text-[var(--bf-text)]">
            Сообщения
          </h1>
          {chats.length > 0 && (
            <span className="text-xs tabular-nums text-[var(--bf-muted)]">
              Диалоги: {chats.length}
            </span>
          )}
        </div>
        <div className="relative mt-3">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[var(--bf-muted)]" />
          <Input
            aria-label="Поиск"
            className="h-11 pl-10 text-[16px] sm:text-sm"
            placeholder="Поиск чатов и контактов"
            value={query}
            onChange={(event) => setQuery(event.target.value)}
          />
        </div>

        <div className="mt-3 grid grid-cols-2 gap-2">
          <button
            type="button"
            aria-pressed={activeTab === "chats"}
            className={clsx(
              "flex min-h-11 items-center justify-center gap-2 rounded-t-md border-b-2 border-transparent px-2 py-2.5 text-sm font-semibold transition-colors",
              activeTab === "chats"
                ? "!border-[var(--bf-selection-edge)] bg-[var(--bf-selected)] text-[var(--bf-text)]"
                : "text-[var(--bf-muted)] hover:bg-[var(--bf-hover)] hover:text-[var(--bf-text)]",
            )}
            onClick={() => setActiveTab("chats")}
          >
            <MessageSquareText className="h-4 w-4" />
            Чаты
          </button>
          <button
            type="button"
            aria-pressed={activeTab === "contacts"}
            className={clsx(
              "flex min-h-11 items-center justify-center gap-2 rounded-t-md border-b-2 border-transparent px-2 py-2.5 text-sm font-semibold transition-colors",
              activeTab === "contacts"
                ? "!border-[var(--bf-selection-edge)] bg-[var(--bf-selected)] text-[var(--bf-text)]"
                : "text-[var(--bf-muted)] hover:bg-[var(--bf-hover)] hover:text-[var(--bf-text)]",
            )}
            onClick={() => setActiveTab("contacts")}
          >
            <Users className="h-4 w-4" />
            Контакты
          </button>
        </div>
      </div>

      <div className="min-h-0 flex-1 overflow-y-auto px-2 py-2 overscroll-contain sm:px-3">
        {activeTab === "chats" ? (
          <ChatList
            chats={filteredChats}
            selectedChatId={selectedChatId}
            isLoading={isLoading}
            emptyMessage={query.trim() ? "Чаты не найдены" : undefined}
            onSelect={onSelectChat}
          />
        ) : (
          <div className="space-y-3 px-2 pb-3">
            <div className="rounded-xl border border-[var(--bf-border)] bg-[var(--bf-surface)] p-3">
              <h2 className="mb-2 text-sm font-semibold text-[var(--bf-text)]">
                Новый контакт
              </h2>
              <div className="flex gap-2">
                <Input
                  aria-label="Телефон контакта"
                  type="tel"
                  inputMode="tel"
                  autoComplete="off"
                  placeholder="+375291234567"
                  value={phone}
                  onChange={(event) => setPhone(event.target.value)}
                  className="h-11 min-w-0 text-[16px] sm:text-sm"
                />
                <Button
                  className="h-11 shrink-0 px-4"
                  size="sm"
                  disabled={isAddingContact || !phone.trim()}
                  isLoading={isAddingContact}
                  onClick={() => {
                    void (async () => {
                      const success = await onAddContact(phone.trim());
                      if (success) {
                        setPhone("");
                      }
                    })();
                  }}
                >
                  Добавить
                </Button>
              </div>
            </div>

            {isLoadingContacts ? (
              <div className="space-y-2">
                {Array.from({ length: 4 }).map((_, index) => (
                  <Skeleton key={index} className="h-17 rounded-xl" />
                ))}
              </div>
            ) : filteredContacts.length === 0 ? (
              <div className="rounded-xl border border-dashed border-[var(--bf-border)] bg-[var(--bf-hover)] px-4 py-8 text-center text-sm text-[var(--bf-muted)]">
                {query.trim() ? "Контакты не найдены" : "Нет контактов"}
              </div>
            ) : (
              <div className="space-y-1">
                {filteredContacts.map((contact) => (
                  <div
                    key={contact.id}
                    className="flex items-center gap-2 rounded-xl px-2 py-2 transition hover:bg-[var(--bf-hover)]"
                  >
                    <button
                      type="button"
                      className="flex min-w-0 flex-1 items-center gap-3 rounded-xl px-2 py-1 text-left"
                      onClick={() => {
                        void onOpenContact(contact);
                      }}
                    >
                      <Avatar name={contact.displayName} size="sm" />
                      <div className="min-w-0 flex-1">
                        <p className="truncate text-sm font-medium text-[var(--bf-text)]">
                          {contact.displayName}
                        </p>
                        <p className="truncate text-xs text-[var(--bf-muted)]">
                          {contact.phone}
                        </p>
                      </div>
                      {openingContactId === contact.id ? (
                        <span className="text-[11px] text-[var(--bf-muted)]">
                          Открытие...
                        </span>
                      ) : (
                        <UserRound className="h-4 w-4 text-[var(--bf-muted)]" />
                      )}
                    </button>

                    <button
                      type="button"
                      aria-label={`Удалить контакт ${contact.displayName}`}
                      className="inline-flex min-h-11 min-w-11 shrink-0 items-center justify-center rounded-xl text-[var(--bf-muted)] transition-colors hover:bg-[var(--bf-danger-bg)] hover:text-[var(--bf-danger)]"
                      disabled={removingContactId === contact.id}
                      onClick={() => {
                        void onRemoveContact(contact);
                      }}
                    >
                      <Trash2 className="h-4 w-4" />
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </div>
      <footer className="flex min-h-14 shrink-0 items-center justify-between gap-3 border-t border-[var(--bf-border)] px-4 py-2 pb-[max(0.5rem,var(--safe-bottom))]">
        <p className="min-w-0 truncate text-xs font-medium text-[var(--bf-muted)]">
          {user.displayName}
        </p>
        <ConnectionBadge state={connectionState} />
      </footer>
    </aside>
  );
}

function getConnectionDotClass(state: ConnectionState) {
  if (state === "connected") {
    return "bg-[var(--bf-success)]";
  }

  if (state === "connecting" || state === "reconnecting") {
    return "bg-[var(--bf-warning)]";
  }

  return "bg-[var(--bf-danger)]";
}
