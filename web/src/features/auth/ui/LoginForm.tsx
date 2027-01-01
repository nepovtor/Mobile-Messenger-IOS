import { useState } from "react";
import clsx from "clsx";
import { Button } from "@/components/ui/Button";
import { InlineAlert } from "@/components/ui/InlineAlert";
import { Input } from "@/components/ui/Input";

type AuthMode = "login" | "register";

type LoginFormProps = {
  initialPhone?: string;
  initialCode?: string;
  isLoading: boolean;
  error: string | null;
  status: string | null;
  codeSent: boolean;
  pendingAction: "pairing" | "code" | "verify" | null;
  telegramStartUrl: string | null;
  showTelegramButton?: boolean;
  onResetFeedback: () => void;
  onPhoneEdit: () => void;
  onPrepareTelegram: (payload: { phone: string }) => Promise<void>;
  onRequestCode: (payload: { phone: string }) => Promise<void>;
  onVerifyCode: (payload: { phone: string; code: string }) => Promise<void>;
};

const authModes = [
  { value: "login", label: "Вход" },
  { value: "register", label: "Регистрация" },
] as const satisfies ReadonlyArray<{ value: AuthMode; label: string }>;

export function LoginForm({
  initialPhone = "",
  initialCode = "",
  isLoading,
  error,
  status,
  codeSent,
  pendingAction,
  telegramStartUrl,
  showTelegramButton = false,
  onResetFeedback,
  onPhoneEdit,
  onPrepareTelegram,
  onRequestCode,
  onVerifyCode,
}: LoginFormProps) {
  const [authMode, setAuthMode] = useState<AuthMode>("login");
  const [phone, setPhone] = useState(initialPhone);
  const [code, setCode] = useState(initialCode);

  const submitLabel = authMode === "login" ? "Войти" : "Создать аккаунт";

  const resetFeedback = () => {
    if (error || status) {
      onResetFeedback();
    }
  };

  return (
    <form
      className="space-y-4"
      onSubmit={async (event) => {
        event.preventDefault();
        if (!phone.trim() || !code.trim()) {
          return;
        }

        try {
          await onVerifyCode({ phone, code });
        } catch {
          return undefined;
        }
      }}
    >
      <div className="grid grid-cols-2 gap-2 rounded-xl border border-[var(--bf-border)] bg-[var(--bf-control)] p-1">
        {authModes.map((mode) => (
          <button
            key={mode.value}
            type="button"
            aria-pressed={authMode === mode.value}
            className={clsx(
              "min-h-11 rounded-lg border-b-2 border-transparent px-3 py-2.5 text-sm font-semibold transition-colors",
              authMode === mode.value
                ? "!border-[var(--bf-selection-edge)] bg-[var(--bf-selected)] text-[var(--bf-text)]"
                : "text-[var(--bf-muted)] hover:bg-[var(--bf-hover)] hover:text-[var(--bf-text)]",
            )}
            onClick={() => {
              setAuthMode(mode.value);
              resetFeedback();
            }}
          >
            {mode.label}
          </button>
        ))}
      </div>

      <div className="space-y-4">
        <div className="space-y-2">
          <label
            className="text-sm font-medium text-[var(--bf-text)]"
            htmlFor="phone"
          >
            Телефон
          </label>
          <Input
            id="phone"
            type="tel"
            autoComplete="tel"
            inputMode="tel"
            aria-label="Телефон"
            value={phone}
            onChange={(event) => {
              const nextPhone = event.target.value;
              setPhone(nextPhone);
              if (code) {
                setCode("");
              }
              onPhoneEdit();
            }}
            onBlur={() => {
              if (phone.trim() && !telegramStartUrl) {
                void onPrepareTelegram({ phone }).catch(() => undefined);
              }
            }}
            placeholder="+375291234567"
          />
        </div>
      </div>

      {status && !error ? (
        <InlineAlert className="rounded-xl px-3.5 py-3" tone="info">
          {status}
        </InlineAlert>
      ) : null}

      {error ? (
        <InlineAlert className="rounded-xl px-3.5 py-3" tone="danger">
          {error}
        </InlineAlert>
      ) : null}

      <div className="space-y-3 rounded-xl border border-[var(--bf-border)] bg-[var(--bf-sidebar)] p-3.5">
        <p className="text-sm font-medium text-[var(--bf-text)]">
          Подтверждение номера
        </p>
        <p className="text-xs leading-5 text-[var(--bf-muted)]">
          Отправьте боту свой контакт, затем запросите код.
        </p>
        <div className="grid gap-2 sm:grid-cols-2">
          {showTelegramButton ? (
            <Button
              type="button"
              variant="secondary"
              block
              size="sm"
              isLoading={pendingAction === "pairing"}
              disabled={isLoading || !telegramStartUrl}
              onClick={() => {
                if (telegramStartUrl)
                  window.open(
                    telegramStartUrl,
                    "_blank",
                    "noopener,noreferrer",
                  );
              }}
            >
              Открыть Telegram
            </Button>
          ) : null}
          <Button
            block
            type="button"
            variant="secondary"
            size="sm"
            isLoading={pendingAction === "code"}
            disabled={isLoading || !phone.trim() || !telegramStartUrl}
            onClick={() => {
              void onRequestCode({ phone }).catch(() => undefined);
            }}
          >
            Получить код
          </Button>
        </div>
      </div>
      <div className="space-y-2">
        <label
          className="text-sm font-medium text-[var(--bf-text)]"
          htmlFor="code"
        >
          Код
        </label>
        <Input
          id="code"
          autoComplete="one-time-code"
          inputMode="numeric"
          aria-label="Код"
          value={code}
          onChange={(event) => {
            setCode(event.target.value);
            resetFeedback();
          }}
          placeholder="123456"
          maxLength={6}
        />
      </div>
      <div>
        <Button
          block
          type="submit"
          isLoading={pendingAction === "verify"}
          variant={codeSent || code.trim() ? "primary" : "secondary"}
          disabled={isLoading || !phone.trim() || !code.trim()}
        >
          {submitLabel}
        </Button>
      </div>
    </form>
  );
}
