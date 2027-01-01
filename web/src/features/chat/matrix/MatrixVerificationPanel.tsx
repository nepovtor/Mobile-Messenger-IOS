import { useEffect, useRef, useState } from "react";
import {
  Check,
  Fingerprint,
  ShieldAlert,
  Smartphone,
  UserRoundCheck,
} from "lucide-react";
import { Button } from "@/components/ui/Button";
import type { MatrixSession } from "./matrixSession";
import type { VerificationSnapshot } from "./matrixVerification";

const pendingPhases = ["requested", "waiting", "comparing"];

export function MatrixVerificationPanel({
  session,
  chatID,
  onError,
  onPending,
}: {
  session: MatrixSession;
  chatID: string | null;
  onError: (message: string) => void;
  onPending?: (pending: boolean) => void;
}) {
  const [state, setState] = useState<VerificationSnapshot>({ phase: "idle" });
  const [busy, setBusy] = useState(false);
  const operationPending = useRef(false);
  const selection = useRef(chatID);
  const controller = session.verification;
  useEffect(() => {
    selection.current = chatID;
  }, [chatID]);
  useEffect(() => {
    if (!controller) return;
    const changed = () => setState(controller.snapshot());
    changed();
    return controller.subscribe(changed);
  }, [controller]);

  const pending = pendingPhases.includes(state.phase);
  useEffect(() => {
    onPending?.(pending);
  }, [pending, onPending]);

  async function perform(operation: () => Promise<void>) {
    if (operationPending.current) return;
    operationPending.current = true;
    setBusy(true);
    try {
      await operation();
    } catch {
      onError(
        "Не удалось выполнить проверку устройства. Повторите попытку на обоих устройствах",
      );
    } finally {
      operationPending.current = false;
      setBusy(false);
    }
  }
  async function requestPeer() {
    if (!chatID || !session.transport || !controller) return;
    const room = await session.transport.open(chatID);
    if (selection.current !== chatID) return;
    const others = room
      .getMembers()
      .filter(
        (member) =>
          member.membership === "join" &&
          member.userId !== session.client?.getUserId(),
      );
    if (others.length !== 1)
      throw new Error("Откройте личный диалог для проверки собеседника");
    await controller.requestUser(others[0].userId, room.roomId);
  }
  if (!controller) return null;
  const ownVerification = state.peer === session.client?.getUserId();
  const comparable = state.emoji?.length === 7 || state.decimal?.length === 3;
  return (
    <section
      aria-labelledby="matrix-device-title"
      className="space-y-4 text-sm"
    >
      <div className="flex items-start gap-3">
        <Fingerprint
          aria-hidden="true"
          size={22}
          className="mx-muted mt-0.5 shrink-0"
        />
        <div>
          <h3 id="matrix-device-title" className="font-semibold">
            Устройства и доверие
          </h3>
          <p className="mx-muted mt-1 text-sm leading-6">
            Подтверждение связывает ключи с устройством или собеседником. Оно не
            заменяет проверку личности при личном общении.
          </p>
        </div>
      </div>
      {!pending && (
        <div className="grid gap-2">
          <button
            className="mx-control flex items-center gap-2 text-left"
            disabled={busy}
            onClick={() => void perform(() => controller.requestOwnDevice())}
          >
            <Smartphone size={17} aria-hidden="true" /> Подтвердить это
            устройство
          </button>
          <button
            className="mx-control flex items-center gap-2 text-left"
            disabled={busy || !chatID}
            onClick={() => void perform(requestPeer)}
          >
            <UserRoundCheck size={17} aria-hidden="true" /> Проверить
            собеседника
          </button>
          {!chatID && (
            <p className="mx-muted text-xs">
              Для проверки собеседника откройте личный диалог.
            </p>
          )}
        </div>
      )}
      {state.phase !== "idle" && (
        <div className="mx-security-flow space-y-3">
          <div aria-live="polite" className="space-y-1">
            <p className="font-semibold">
              {state.phase === "requested"
                ? state.incoming
                  ? "Входящий запрос проверки"
                  : "Запрос отправлен"
                : state.phase === "waiting"
                  ? "Ожидаем второе устройство"
                  : state.phase === "comparing"
                    ? "Сравните проверочный код"
                    : state.phase === "done"
                      ? "Проверка завершена"
                      : state.phase === "cancelled"
                        ? "Проверка отменена"
                        : "Проверка не завершена"}
            </p>
            {state.peer && (
              <div className="mx-muted text-xs leading-5">
                <p>
                  {ownVerification ? "Ваше устройство" : "Аккаунт собеседника"}
                </p>
                <p className="break-all font-mono">{state.peer}</p>
                {state.device && (
                  <p className="break-all">Устройство: {state.device}</p>
                )}
              </div>
            )}
          </div>
          {state.phase === "requested" &&
            (state.incoming ? (
              <>
                <p className="mx-muted leading-6">
                  Примите запрос, только если вы ожидаете проверку именно с
                  этого устройства или аккаунта.
                </p>
                <Button
                  block
                  disabled={busy || !state.flowID}
                  onClick={() =>
                    void perform(() => controller.accept(state.flowID!))
                  }
                >
                  Принять запрос
                </Button>
              </>
            ) : (
              <p className="mx-muted">
                Откройте уведомление на втором устройстве и примите запрос.
              </p>
            ))}
          {state.phase === "waiting" && (
            <p className="mx-muted">
              Откройте Backforth на втором устройстве. Дождитесь появления кода.
            </p>
          )}
          {state.phase === "comparing" && (
            <>
              <p className="leading-6">
                Сравните каждый символ или все числа лично либо по доверенному
                звонку. Не подтверждайте, если хотя бы один знак отличается.
              </p>
              {state.emoji && (
                <ol className="mx-sas-grid" aria-label="Семь символов проверки">
                  {state.emoji.map(([symbol, name], index) => (
                    <li className="mx-sas-tile" key={index}>
                      <span className="text-[10px] mx-muted">{index + 1}</span>
                      <span
                        className="text-3xl leading-none"
                        aria-hidden="true"
                      >
                        {symbol}
                      </span>
                      <span className="break-words text-[11px] leading-4">
                        {name}
                      </span>
                    </li>
                  ))}
                </ol>
              )}
              {state.decimal && (
                <p
                  className="mx-secret text-center tabular-nums text-lg"
                  aria-label="Числовой код проверки"
                >
                  {state.decimal.join(" · ")}
                </p>
              )}
              {!comparable && (
                <p className="mx-warning" role="status">
                  Проверочный код ещё не получен полностью. Дождитесь второго
                  устройства.
                </p>
              )}
              <div className="grid gap-2">
                <Button
                  block
                  disabled={busy || !state.flowID || !comparable}
                  onClick={() =>
                    void perform(() => controller.confirm(state.flowID!))
                  }
                >
                  <Check size={18} aria-hidden="true" /> Все коды совпадают
                </Button>
                <button
                  className="mx-control mx-danger flex items-center justify-center gap-2"
                  disabled={busy || !state.flowID}
                  onClick={() => {
                    try {
                      controller.mismatch(state.flowID!);
                    } catch {
                      onError(
                        "Запрос проверки изменился. Начните проверку заново.",
                      );
                    }
                  }}
                >
                  <ShieldAlert size={17} aria-hidden="true" /> Коды не совпадают
                </button>
              </div>
            </>
          )}
          {state.phase === "done" && (
            <p className="mx-success" role="status">
              SDK подтвердил завершение этой проверки. Другие устройства
              проверяются отдельно.
            </p>
          )}
          {state.phase === "cancelled" && (
            <p className="mx-muted" role="status">
              Никакого нового подтверждения не добавлено.
            </p>
          )}
          {state.phase === "error" && (
            <p className="mx-danger" role="alert">
              {state.error ?? "Повторите проверку на обоих устройствах"}
            </p>
          )}
          {pending && (
            <button
              className="mx-icon-action w-full text-sm"
              disabled={busy}
              onClick={() => void perform(() => controller.cancel())}
            >
              Отменить проверку
            </button>
          )}
        </div>
      )}
    </section>
  );
}
