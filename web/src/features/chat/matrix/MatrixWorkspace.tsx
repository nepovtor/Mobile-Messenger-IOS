import { prepareAttachment } from "./encryptedAttachment";
import { MatrixAttachmentView } from "./MatrixAttachmentView";
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type FormEvent,
} from "react";
import {
  ArrowLeft,
  Fingerprint,
  KeyRound,
  LockKeyhole,
  LogOut,
  MessageCircle,
  Paperclip,
  Plus,
  ShieldAlert,
  ShieldCheck,
  UsersRound,
  X,
} from "lucide-react";
import "./matrixTrust.css";
import { Button } from "@/components/ui/Button";
import { ThemeControl } from "@/components/ui/ThemeControl";
import { Input, Textarea } from "@/components/ui/Input";
import { chatApi } from "@/features/chat/api/chatApi";
import type { ChatSummary } from "@/features/chat/types/chat";
import type { CurrentUser } from "@/features/auth/types/auth";
import { logoutUserSession } from "@/app/sessionCoordinator";
import { MatrixVerificationPanel } from "./MatrixVerificationPanel";
import { MatrixSession, authorizeMatrix } from "./matrixSession";
import type { MatrixBackendConfig } from "./matrixApi";
import { useMatrixHistory } from "./useMatrixHistory";
import type { PendingSecureMessage } from "./messageOutbox";
import {
  UnlockedSessionVault,
  readSealedSession,
  retireSealedSessions,
  type SealedSession,
} from "./sessionVault";

export function MatrixWorkspace({
  config,
  user,
}: {
  config: MatrixBackendConfig;
  user: CurrentUser;
}) {
  const runtime = useRef<MatrixSession | null>(null);
  const generation = useRef(0);
  const loginAbort = useRef<AbortController | null>(null);
  const [stored, setStored] = useState<SealedSession | null | undefined>(
    undefined,
  );
  const [passphrase, setPassphrase] = useState("");
  const [busy, setBusy] = useState(false);
  const [ready, setReady] = useState(false);
  const [revokedDevice, setRevokedDevice] = useState(false);
  const [connectedSession, setConnectedSession] =
    useState<MatrixSession | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [chats, setChats] = useState<ChatSummary[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const {
    messages,
    error: historyError,
    status: historyStatus,
    refresh: refreshHistory,
  } = useMatrixHistory(ready ? connectedSession : null, selected);
  const [pending, setPending] = useState<PendingSecureMessage[]>([]);
  const [deliveryError, setDeliveryError] = useState<string>();
  const [editing, setEditing] = useState<string | null>(null);
  const [pendingRedaction, setPendingRedaction] = useState<string | null>(null);
  const [text, setText] = useState("");
  const [sending, setSending] = useState(false);
  const [phone, setPhone] = useState("");
  const [groupTitle, setGroupTitle] = useState("");
  const [recovery, setRecovery] = useState("");
  const [generatedRecovery, setGeneratedRecovery] = useState<string | null>(
    null,
  );
  const [securityOpen, setSecurityOpen] = useState(false);
  const [verificationPending, setVerificationPending] = useState(false);
  const [showChatList, setShowChatList] = useState(false);
  const [createOpen, setCreateOpen] = useState(false);
  const [recoveryBusy, setRecoveryBusy] = useState(false);
  const [recoveryNotice, setRecoveryNotice] = useState<string>();
  const recoveryOperation = useRef(0);
  const revealSecurity = useCallback(() => setSecurityOpen(true), []);
  const showVerification = useCallback((pending: boolean) => {
    setVerificationPending(pending);
    if (pending) setSecurityOpen(true);
  }, []);

  useEffect(() => {
    const scope = generation;
    const current = ++scope.current;
    void readSealedSession(config.expectedUserID)
      .then((value) => {
        if (generation.current === current) setStored(value ?? null);
      })
      .catch(() => {
        if (generation.current === current)
          setError("Не удалось прочитать локальную сессию");
      });
    return () => {
      scope.current = current + 1;
      loginAbort.current?.abort();
      recoveryOperation.current += 1;
      void runtime.current?.close();
      runtime.current = null;
    };
  }, [config.expectedUserID]);

  async function connect(event: FormEvent) {
    event.preventDefault();
    if (busy || stored === undefined || (!stored && passphrase.length < 12))
      return;
    const current = generation.current;
    const secret = passphrase;
    setPassphrase("");
    setBusy(true);
    setError(null);
    const abort = new AbortController();
    loginAbort.current = abort;
    let next: MatrixSession | undefined;
    let unlockedVault: UnlockedSessionVault | undefined;
    try {
      const unlocked = stored
        ? await UnlockedSessionVault.unlock(
            secret,
            config.expectedUserID,
            stored,
          )
        : await (async () => {
            const authorization = authorizeMatrix(config, abort.signal);
            // Attach a rejection handler while the local key is being derived.
            void authorization.catch(() => undefined);
            const vault = await UnlockedSessionVault.create(
              secret,
              config.expectedUserID,
            );
            return { vault, session: await authorization };
          })();
      unlockedVault = unlocked.vault;
      if (generation.current !== current) {
        unlocked.vault.lock();
        return;
      }
      next = new MatrixSession(
        config,
        unlocked.session,
        unlocked.vault,
        (message, fatal) => {
          if (generation.current !== current) return;
          setError(message);
          if (fatal) {
            setRevokedDevice(runtime.current?.revoked === true);
            setReady(false);
            setVerificationPending(false);
            setPendingRedaction(null);
            recoveryOperation.current += 1;
            setRecoveryBusy(false);
            setGeneratedRecovery(null);
            setRecovery("");
          }
        },
      );
      runtime.current = next;
      await next.open();
      if (generation.current !== current) {
        await next.close();
        return;
      }
      const saved = await readSealedSession(config.expectedUserID);
      if (generation.current !== current) {
        await next.close();
        return;
      }
      if (!saved) throw new Error("Локальная сессия не сохранена");
      setStored(saved);
      setConnectedSession(next);
      setReady(true);
      const metadata = await chatApi.getChats();
      if (generation.current === current) setChats(metadata);
    } catch (failure) {
      await next?.close();
      unlockedVault?.lock();
      if (generation.current === current) {
        runtime.current = null;
        setConnectedSession(null);
        // A session may already have been persisted before metadata loading failed.
        // Preserve that device instead of silently creating and overwriting it.
        const saved = await readSealedSession(config.expectedUserID).catch(
          () => undefined,
        );
        if (generation.current !== current) return;
        if (saved) setStored(saved);
        setError(messageFor(failure));
        setReady(false);
      }
    } finally {
      abort.abort();
      if (generation.current === current) setBusy(false);
    }
  }

  useEffect(() => {
    const outbox = ready ? runtime.current?.outbox : undefined;
    if (!outbox) {
      setPending([]);
      setDeliveryError(undefined);
      return;
    }
    const changed = () => {
      setPending(outbox.snapshot());
      setDeliveryError(outbox.error);
    };
    changed();
    return outbox.subscribe(changed);
  }, [ready]);

  async function send(event: FormEvent) {
    event.preventDefault();
    if (!selected || !text.trim() || sending || !runtime.current?.transport)
      return;
    setSending(true);
    setError(null);
    try {
      if (editing) {
        await runtime.current.transport.editText(selected, editing, text);
        setEditing(null);
      } else {
        if (!runtime.current.outbox)
          throw new Error("Очередь отправки недоступна");
        await runtime.current.outbox.enqueue(selected, text);
      }
      setText("");
      refreshHistory();
    } catch (failure) {
      setError(messageFor(failure));
    } finally {
      setSending(false);
    }
  }

  async function sendFile(file: File) {
    const current = generation.current;
    const chatID = selected;
    const session = runtime.current;
    if (!chatID || sending || !session?.outbox) return;
    setSending(true);
    setError(null);
    try {
      const attachment = await prepareAttachment(file);
      if (generation.current !== current || runtime.current !== session) return;
      await session.outbox.enqueue(chatID, attachment.name, attachment);
    } catch (failure) {
      if (generation.current === current) setError(messageFor(failure));
    } finally {
      if (generation.current === current) setSending(false);
    }
  }

  async function createChat(event: FormEvent) {
    event.preventDefault();
    if (!phone.trim()) return;
    const current = generation.current;
    try {
      const contacts = [
        ...new Set(
          phone
            .split(/[,;\n]/)
            .map((value) => value.trim())
            .filter(Boolean),
        ),
      ];
      if (contacts.length > 20)
        throw new Error("Добавьте не более 20 участников");
      if (contacts.length > 1 && !groupTitle.trim())
        throw new Error("Введите название группы");
      const chat = await chatApi.createChat(
        groupTitle.trim() || contacts[0],
        contacts,
      );
      const metadata = await chatApi.getChats();
      if (generation.current !== current) return;
      setChats(metadata);
      setSelected(chat.id);
      setShowChatList(false);
      setPendingRedaction(null);
      setCreateOpen(false);
      setPhone("");
      setGroupTitle("");
    } catch (failure) {
      setError(messageFor(failure));
    }
  }

  async function closeSession() {
    const current = runtime.current;
    setReady(false);
    setVerificationPending(false);
    setPendingRedaction(null);
    recoveryOperation.current += 1;
    setRecoveryBusy(false);
    setGeneratedRecovery(null);
    setRecovery("");
    try {
      // The backend settles MAS/Matrix revocation before acknowledging logout.
      // Keep the sealed local history/unsent queue; closing only locks its keys.
      await current?.close();
      await logoutUserSession();
    } catch (failure) {
      setError(messageFor(failure));
    }
  }

  async function manageRecovery(mode: "setup" | "restore") {
    const session = runtime.current;
    if (
      !ready ||
      !session ||
      recoveryBusy ||
      (mode === "restore" && !recovery.trim())
    )
      return;
    const current = generation.current;
    const request = ++recoveryOperation.current;
    const secret = recovery;
    if (mode === "restore") setRecovery("");
    setRecoveryBusy(true);
    setRecoveryNotice(undefined);
    setError(null);
    try {
      if (mode === "setup") {
        const key = await session.setupRecovery();
        if (
          generation.current === current &&
          recoveryOperation.current === request &&
          runtime.current === session
        )
          setGeneratedRecovery(key);
      } else {
        await session.recover(secret.trim());
        if (
          generation.current === current &&
          recoveryOperation.current === request &&
          runtime.current === session
        ) {
          setRecoveryNotice(
            "Ключи восстановлены. Проверяем доступную историю…",
          );
          refreshHistory();
        }
      }
    } catch (failure) {
      if (
        generation.current === current &&
        recoveryOperation.current === request
      )
        setError(messageFor(failure));
    } finally {
      if (
        generation.current === current &&
        recoveryOperation.current === request
      )
        setRecoveryBusy(false);
    }
  }

  if (!ready)
    return (
      <main className="mx-shell grid min-h-dvh place-items-center p-4 sm:p-8">
        <section
          aria-labelledby="matrix-unlock-title"
          className="mx-card w-full max-w-lg space-y-6 p-6 sm:p-9"
        >
          <div className="flex items-center gap-3">
            <div className="mx-raised grid size-12 place-items-center rounded-xl border mx-divider">
              <LockKeyhole size={24} aria-hidden="true" />
            </div>
            <div>
              <p className="text-xs font-semibold tracking-wider mx-muted uppercase">
                Backforth
              </p>
              <h1
                id="matrix-unlock-title"
                className="mt-1 text-2xl font-semibold"
              >
                Открыть переписку
              </h1>
            </div>
          </div>
          <div className="space-y-2">
            <p className="font-medium">Локальное хранилище ключей</p>
            <p className="mx-muted text-sm leading-6">
              {stored === undefined
                ? "Проверяем, сохранено ли устройство в этом браузере."
                : stored
                  ? "Введите пароль, которым вы закрыли ключи этого устройства."
                  : "Придумайте пароль не короче 12 символов. Затем подтвердите вход в отдельном окне."}
            </p>
          </div>
          {revokedDevice ? (
            <div className="mx-security-flow space-y-4">
              <div className="flex gap-3">
                <ShieldAlert
                  size={22}
                  aria-hidden="true"
                  className="mx-warning shrink-0"
                />
                <div>
                  <p className="font-semibold">Прежнее устройство отозвано</p>
                  <p className="mx-muted mt-2 text-sm leading-6">
                    Неотправленные сообщения останутся в старом зашифрованном
                    хранилище и не будут отправлены повторно.
                  </p>
                </div>
              </div>
              <Button
                block
                isLoading={busy}
                onClick={() => {
                  setBusy(true);
                  void retireSealedSessions(user.userID)
                    .then(() => {
                      setStored(null);
                      setRevokedDevice(false);
                      setError(null);
                    })
                    .catch(() =>
                      setError(
                        "Не удалось закрыть локальную сессию устройства",
                      ),
                    )
                    .finally(() => setBusy(false));
                }}
              >
                Подготовить вход на новом устройстве
              </Button>
            </div>
          ) : (
            <form
              onSubmit={(event) => void connect(event)}
              className="space-y-4"
            >
              <label
                className="block text-sm font-medium"
                htmlFor="matrix-vault-password"
              >
                Пароль локального хранилища
              </label>
              <Input
                id="matrix-vault-password"
                type="password"
                autoComplete={stored ? "current-password" : "new-password"}
                minLength={stored ? 1 : 12}
                maxLength={1024}
                required
                value={passphrase}
                onChange={(event) => setPassphrase(event.target.value)}
                disabled={busy || stored === undefined}
                aria-describedby="matrix-vault-note"
              />
              <p id="matrix-vault-note" className="mx-muted text-xs leading-5">
                Этот пароль не является ключом восстановления истории. Не
                используйте пароль от другого аккаунта.
              </p>
              <Button
                type="submit"
                block
                isLoading={busy}
                disabled={stored === undefined}
              >
                {stored ? "Открыть переписку" : "Продолжить вход"}
              </Button>
            </form>
          )}
          {error && (
            <p role="alert" className="mx-danger mx-security-flow text-sm">
              {error}
            </p>
          )}
          <div className="border-t mx-divider pt-4">
            <ThemeControl />
          </div>
          <div className="mx-trust-bar text-xs leading-5">
            <KeyRound
              size={18}
              aria-hidden="true"
              className="shrink-0 mx-muted"
            />
            <span>
              Для переноса доступной зашифрованной истории на другое устройство
              нужен отдельный ключ восстановления, если он был настроен.
            </span>
          </div>
        </section>
      </main>
    );

  const activeChat = chats.find((chat) => chat.id === selected);
  const visiblePending = pending.filter(
    (message) => message.chatID === selected,
  );
  const panelError = error || historyError || deliveryError;
  return (
    <main className="mx-shell flex h-dvh min-h-0 flex-col overflow-hidden">
      <header className="flex shrink-0 items-center justify-between gap-3 border-b mx-divider px-4 py-2.5 md:px-6">
        <div className="flex min-w-0 items-center gap-3">
          <span className="mx-raised grid size-10 shrink-0 place-items-center rounded-xl border mx-divider">
            <LockKeyhole size={19} aria-hidden="true" />
          </span>
          <div className="min-w-0">
            <p className="font-semibold">Backforth</p>
            <p className="mx-muted truncate text-xs">
              {user.displayName} · защищённый режим
            </p>
          </div>
        </div>
        <div className="flex shrink-0 items-center gap-1 sm:gap-2">
          <button
            className="mx-icon-action px-2 text-sm"
            aria-expanded={securityOpen}
            aria-controls="matrix-security-panel"
            aria-label={
              verificationPending
                ? "Безопасность — проверка устройства ожидает действия"
                : generatedRecovery
                  ? "Безопасность — сохраните ключ восстановления"
                  : "Безопасность"
            }
            onClick={() => setSecurityOpen((open) => !open)}
          >
            <Fingerprint size={19} aria-hidden="true" />
            {(verificationPending || generatedRecovery) && (
              <span className="mx-warning text-[10px]" aria-hidden="true">
                ●
              </span>
            )}
            <span className="hidden sm:inline">Безопасность</span>
            <span className="sr-only sm:hidden">Безопасность</span>
          </button>
          <button
            className="mx-icon-action px-2 text-sm"
            onClick={() => void closeSession()}
            aria-label="Выйти из аккаунта"
          >
            <LogOut size={19} aria-hidden="true" />
            <span className="hidden sm:inline">Выйти</span>
          </button>
        </div>
      </header>
      <section
        id="matrix-security-panel"
        hidden={!securityOpen}
        aria-label="Безопасность аккаунта"
        className="mx-security-panel shrink-0 px-4 py-5 md:px-6"
      >
        <div className="mx-auto max-w-6xl">
          <div className="mb-4 flex items-center justify-between gap-3">
            <div>
              <h2 className="text-xl font-semibold">Безопасность</h2>
              <p className="mx-muted mt-1 text-sm">
                Управление доверием и восстановлением ключей
              </p>
            </div>
            <button
              className="mx-icon-action"
              aria-label="Закрыть панель безопасности"
              onClick={() => setSecurityOpen(false)}
            >
              <X size={20} aria-hidden="true" />
            </button>
          </div>
          <div className="mb-4 max-w-sm border-b mx-divider pb-4">
            <ThemeControl />
          </div>
          <div className="mx-security-columns">
            {connectedSession && (
              <MatrixVerificationPanel
                session={connectedSession}
                chatID={selected}
                onError={setError}
                onPending={showVerification}
              />
            )}
            <section
              aria-labelledby="matrix-recovery-title"
              className="space-y-4"
            >
              <div className="flex items-start gap-3">
                <KeyRound
                  size={22}
                  aria-hidden="true"
                  className="mx-muted mt-0.5 shrink-0"
                />
                <div>
                  <h3 id="matrix-recovery-title" className="font-semibold">
                    Ключи и восстановление
                  </h3>
                  <p className="mx-muted mt-1 text-sm leading-6">
                    Если восстановление уже настроено, используйте существующий
                    ключ. Новый ключ не заменяет ключи другого устройства.
                  </p>
                </div>
              </div>
              <button
                className="mx-control w-full text-left"
                disabled={recoveryBusy || !!generatedRecovery}
                onClick={() => void manageRecovery("setup")}
              >
                {recoveryBusy
                  ? "Выполняется операция с ключами…"
                  : "Настроить восстановление впервые"}
              </button>
              {generatedRecovery && securityOpen && (
                <div className="mx-security-flow space-y-3">
                  <div className="flex items-center gap-2 mx-warning">
                    <ShieldAlert size={18} aria-hidden="true" />
                    <p className="font-semibold">Сохраните секретный ключ</p>
                  </div>
                  <p className="text-sm leading-6">
                    Храните его в менеджере паролей или офлайн. Не отправляйте
                    его в чат и не показывайте другим людям.
                  </p>
                  <pre
                    className="mx-secret"
                    aria-label="Ваш секретный ключ восстановления"
                  >
                    {generatedRecovery}
                  </pre>
                  <Button block onClick={() => setGeneratedRecovery(null)}>
                    Я сохранил ключ — скрыть
                  </Button>
                </div>
              )}
              <form
                className="space-y-2"
                onSubmit={(event) => {
                  event.preventDefault();
                  void manageRecovery("restore");
                }}
              >
                <label
                  htmlFor="matrix-recovery-key"
                  className="block text-sm font-medium"
                >
                  Есть ключ восстановления?
                </label>
                <Input
                  id="matrix-recovery-key"
                  type="password"
                  autoComplete="off"
                  value={recovery}
                  onChange={(event) => setRecovery(event.target.value)}
                  placeholder="Введите существующий ключ"
                  disabled={recoveryBusy || !!generatedRecovery}
                />
                <button
                  className="mx-control w-full"
                  disabled={
                    recoveryBusy || !recovery.trim() || !!generatedRecovery
                  }
                  type="submit"
                >
                  Восстановить ключи
                </button>
              </form>
              {recoveryNotice && (
                <p role="status" className="mx-success text-sm">
                  {recoveryNotice}
                </p>
              )}
            </section>
          </div>
        </div>
      </section>
      {panelError && (
        <div
          role="alert"
          className="mx-danger mx-raised shrink-0 border-b mx-divider flex items-start gap-3 px-4 py-3 text-sm md:px-6"
        >
          <ShieldAlert size={19} aria-hidden="true" className="shrink-0" />
          <span className="min-w-0 flex-1 break-words">{panelError}</span>
          {historyError && (
            <button className="mx-control shrink-0" onClick={refreshHistory}>
              Проверить снова
            </button>
          )}
        </div>
      )}
      <div
        className="mx-chat overflow-hidden"
        data-open={!!selected && !showChatList}
      >
        <aside className="mx-rail flex min-h-0 flex-col overflow-hidden">
          <div className="flex items-center justify-between gap-2 px-4 pb-3 pt-5">
            <div>
              <h2 className="text-xl font-semibold">Диалоги</h2>
              <p className="mx-muted mt-1 text-xs">
                Личная и групповая переписка
              </p>
            </div>
            <button
              className="mx-icon-action border mx-divider"
              aria-label="Создать переписку"
              aria-expanded={createOpen}
              onClick={() => setCreateOpen((value) => !value)}
            >
              <Plus size={22} aria-hidden="true" />
            </button>
          </div>
          {createOpen && (
            <form
              className="mx-card mx-3 mb-3 space-y-3 p-3"
              onSubmit={(event) => void createChat(event)}
            >
              <label className="text-sm font-medium" htmlFor="matrix-new-chat">
                Номера участников
              </label>
              <Input
                id="matrix-new-chat"
                aria-label="Номера участников через запятую"
                type="text"
                value={phone}
                onChange={(event) => setPhone(event.target.value)}
                placeholder="Номера через запятую"
              />
              {phone.split(/[,;]/).length > 1 && (
                <Input
                  aria-label="Название группы"
                  maxLength={120}
                  value={groupTitle}
                  onChange={(event) => setGroupTitle(event.target.value)}
                  placeholder="Название группы"
                />
              )}
              <Button type="submit" block disabled={!phone.trim()}>
                Создать диалог
              </Button>
            </form>
          )}
          <nav
            aria-label="Диалоги"
            className="min-h-0 flex-1 overflow-y-auto px-3 pb-4"
          >
            {chats.length ? (
              chats.map((chat) => (
                <button
                  key={chat.id}
                  className="mx-room-row"
                  disabled={sending}
                  aria-current={selected === chat.id ? "page" : undefined}
                  onClick={() => {
                    setSelected(chat.id);
                    setShowChatList(false);
                    setText("");
                    setEditing(null);
                    setPendingRedaction(null);
                  }}
                >
                  <span className="mx-raised grid size-11 place-items-center rounded-xl border mx-divider shrink-0">
                    {chat.participantCount > 2 ? (
                      <UsersRound size={20} aria-hidden="true" />
                    ) : (
                      <MessageCircle size={20} aria-hidden="true" />
                    )}
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="block truncate font-medium text-sm">
                      {chat.title}
                    </span>
                    <span className="mx-muted mt-1 block text-xs">
                      {chat.participantCount > 2
                        ? `Группа · ${chat.participantCount} участников`
                        : "Личный диалог"}
                    </span>
                  </span>
                </button>
              ))
            ) : (
              <div className="mx-card m-2 p-4 text-sm">
                <p className="font-medium">Диалогов пока нет</p>
                <p className="mx-muted mt-2 leading-6">
                  Нажмите «Создать переписку» и добавьте участников.
                </p>
              </div>
            )}
          </nav>
        </aside>
        <section className="mx-room flex min-h-0 min-w-0 flex-col">
          <header className="shrink-0 border-b mx-divider px-4 py-4 md:px-6">
            <div className="flex items-center gap-3">
              <button
                className="mx-icon-action md:hidden"
                aria-label="Вернуться к диалогам"
                onClick={() => setShowChatList(true)}
              >
                <ArrowLeft size={22} aria-hidden="true" />
              </button>
              <div className="min-w-0 flex-1">
                <h2 className="truncate text-lg font-semibold">
                  {activeChat?.title ?? "Выберите диалог"}
                </h2>
                {selected && (
                  <p className="mx-muted mt-1 flex items-center gap-1.5 text-xs">
                    <LockKeyhole size={13} aria-hidden="true" />{" "}
                    {historyStatus === "ready"
                      ? "Защищённая история открыта"
                      : historyStatus === "error"
                        ? "История пока недоступна"
                        : "Проверяем комнату и ключи"}
                  </p>
                )}
              </div>
              {selected && (
                <button
                  className="mx-icon-action"
                  aria-label="Сведения о безопасности"
                  onClick={revealSecurity}
                >
                  <ShieldCheck size={21} aria-hidden="true" />
                </button>
              )}
            </div>
          </header>
          <div
            role="log"
            aria-label="История сообщений"
            className="flex min-h-0 flex-1 flex-col gap-3 overflow-y-auto p-4 md:p-6"
          >
            {!selected ? (
              <div className="m-auto max-w-xs space-y-3 text-center">
                <div className="mx-raised mx-auto grid size-16 place-items-center rounded-2xl border mx-divider">
                  <MessageCircle size={30} aria-hidden="true" />
                </div>
                <h3 className="text-xl font-semibold">Начните с диалога</h3>
                <p className="mx-muted text-sm leading-6">
                  Выберите переписку слева. Перед открытием мы проверим привязку
                  комнаты, участников и настройки защиты.
                </p>
              </div>
            ) : (
              <>
                <div className="mx-trust-bar text-xs leading-5">
                  <LockKeyhole
                    size={17}
                    aria-hidden="true"
                    className="mx-muted shrink-0"
                  />
                  <p>
                    Открываются только защищённые сообщения. Перед отправкой
                    проверяются ключи и участники; подтвердить устройство или
                    собеседника можно в разделе «Безопасность».
                  </p>
                </div>
                {historyStatus === "loading" && (
                  <p
                    role="status"
                    className="mx-muted py-6 text-center text-sm"
                  >
                    Проверяем защищённую историю…
                  </p>
                )}
                {historyStatus === "ready" && (
                  <button
                    className="mx-icon-action mx-auto px-4 text-xs"
                    onClick={() =>
                      void runtime.current?.transport
                        ?.paginate(selected)
                        .then(refreshHistory)
                        .catch((failure) => setError(messageFor(failure)))
                    }
                  >
                    Загрузить более ранние сообщения
                  </button>
                )}
                {historyStatus === "ready" &&
                  messages.length === 0 &&
                  visiblePending.length === 0 && (
                    <div className="mx-muted m-auto text-sm">
                      История пуста. Напишите первое сообщение.
                    </div>
                  )}
              </>
            )}
            {messages.map((message) => (
              <article
                key={message.id}
                className={`mx-room-bubble ${message.own ? "mx-room-bubble--own" : ""}`}
              >
                <p className="mx-muted mb-1 break-all text-xs">
                  {message.own ? "Вы" : message.sender}
                </p>
                {message.failedToDecrypt ? (
                  <p className="mx-warning flex gap-2 text-sm">
                    <ShieldAlert
                      size={17}
                      aria-hidden="true"
                      className="shrink-0"
                    />{" "}
                    Не удалось расшифровать сообщение
                  </p>
                ) : (
                  <p className="whitespace-pre-wrap break-words text-sm leading-6">
                    {message.body}
                  </p>
                )}
                {message.attachment &&
                  selected &&
                  connectedSession?.transport && (
                    <MatrixAttachmentView
                      key={`${selected}/${message.id}/${message.attachment.file.hashes?.sha256}`}
                      message={message}
                      chatID={selected}
                      transport={connectedSession.transport}
                    />
                  )}
                <time className="mx-muted mt-1 block text-right text-xs tabular-nums">
                  {new Date(message.timestamp).toLocaleTimeString("ru", {
                    hour: "2-digit",
                    minute: "2-digit",
                  })}
                </time>
                {message.own && !message.failedToDecrypt && (
                  <div className="flex flex-wrap justify-end gap-2">
                    {!message.attachment && (
                      <button
                        className="mx-icon-action px-2 text-xs"
                        disabled={sending}
                        onClick={() => {
                          setEditing(message.id);
                          setText(message.body);
                        }}
                      >
                        Изменить
                      </button>
                    )}
                    {pendingRedaction === message.id ? (
                      <div
                        className="mx-security-flow w-full space-y-2"
                        role="group"
                        aria-label="Подтверждение удаления"
                      >
                        <p className="text-xs">
                          Удалить это сообщение из защищённой переписки?
                        </p>
                        <div className="flex flex-wrap gap-2">
                          <button
                            className="mx-control mx-danger"
                            disabled={sending}
                            onClick={() => {
                              setPendingRedaction(null);
                              if (selected)
                                void runtime.current?.transport
                                  ?.redact(selected, message.id)
                                  .then(refreshHistory)
                                  .catch((failure) =>
                                    setError(messageFor(failure)),
                                  );
                            }}
                          >
                            Удалить сообщение
                          </button>
                          <button
                            className="mx-icon-action px-2 text-xs"
                            onClick={() => setPendingRedaction(null)}
                          >
                            Отменить
                          </button>
                        </div>
                      </div>
                    ) : (
                      <button
                        className="mx-icon-action px-2 text-xs"
                        disabled={sending}
                        onClick={() => setPendingRedaction(message.id)}
                      >
                        Удалить
                      </button>
                    )}
                  </div>
                )}
              </article>
            ))}
            {visiblePending.map((message) => (
              <article
                key={message.transactionID}
                className="mx-room-bubble mx-room-bubble--own"
              >
                <p className="whitespace-pre-wrap break-words text-sm leading-6">
                  {message.body}
                </p>
                <p
                  className={`mt-2 text-xs ${deliveryError ? "mx-warning" : "mx-muted"}`}
                >
                  {deliveryError
                    ? "Не отправлено · возможен повтор"
                    : "В локальной зашифрованной очереди"}
                </p>
              </article>
            ))}
          </div>
          {deliveryError && visiblePending.length > 0 && (
            <button
              className="mx-control mx-4 mb-2 text-left"
              onClick={() => void runtime.current?.outbox?.retry()}
            >
              Повторить отправку после проверки
            </button>
          )}
          {editing && (
            <div className="flex items-center justify-between gap-2 border-t mx-divider px-4 py-2 text-sm">
              <span>Редактирование сообщения</span>
              <button
                className="mx-icon-action px-2"
                onClick={() => {
                  setEditing(null);
                  setText("");
                }}
              >
                Отменить
              </button>
            </div>
          )}
          {selected && (
            <form
              className="flex shrink-0 items-end gap-2 border-t mx-divider p-3 md:p-4"
              onSubmit={(event) => void send(event)}
            >
              {!editing && (
                <label className="mx-icon-action cursor-pointer border mx-divider shrink-0">
                  <Paperclip size={22} aria-hidden="true" />
                  <input
                    type="file"
                    className="sr-only"
                    aria-label="Прикрепить изображение или аудио"
                    disabled={sending}
                    accept="image/jpeg,image/png,image/webp,audio/mp4,audio/mpeg,audio/ogg,audio/webm,audio/wav"
                    onChange={(event) => {
                      const file = event.target.files?.[0];
                      event.target.value = "";
                      if (file) void sendFile(file);
                    }}
                  />
                </label>
              )}
              <Textarea
                aria-label="Сообщение"
                className="min-w-0 flex-1"
                maxLength={4000}
                rows={2}
                value={text}
                onChange={(event) => setText(event.target.value)}
                placeholder="Сообщение"
                disabled={sending}
              />
              <Button type="submit" isLoading={sending} disabled={!text.trim()}>
                {editing ? "Сохранить" : "Отправить"}
              </Button>
            </form>
          )}
        </section>
      </div>
    </main>
  );
}

function messageFor(failure: unknown): string {
  return failure instanceof Error
    ? failure.message
    : "Не удалось выполнить действие";
}
