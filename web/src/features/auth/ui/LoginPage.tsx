import { useState } from "react";
import appIcon from "../../../../../MobileMessengerIOS/Assets.xcassets/AppIcon.appiconset/icon-180.png";
import { LoginForm } from "@/features/auth/ui/LoginForm";
import { Card } from "@/components/ui/Card";
import { ThemeControl } from "@/components/ui/ThemeControl";
import { authStore } from "@/features/auth/model/authStore";

type PendingAction = "pairing" | "code" | "verify" | null;

export function LoginPage() {
  const {
    requestTelegramPairing,
    requestCode,
    verifyCode,
    isLoading,
    error,
    telegramStartUrl,
    clearTelegramPairing,
    clearError,
  } = authStore();
  const [status, setStatus] = useState<string | null>(null);
  const [codeSent, setCodeSent] = useState(false);
  const [pendingAction, setPendingAction] = useState<PendingAction>(null);

  const resetFeedback = () => {
    if (error) {
      clearError();
    }
    setStatus(null);
  };

  const handlePhoneEdit = () => {
    resetFeedback();
    setCodeSent(false);
    clearTelegramPairing();
  };

  return (
    <div className="app-page app-page--auth px-4 py-6 sm:px-8">
      <div className="mx-auto flex min-h-[calc(100dvh-3rem)] w-full max-w-[1120px] flex-col">
        <header className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--bf-border)] pb-4">
          <div className="flex min-w-0 items-center gap-3">
            <img
              src={appIcon}
              alt=""
              aria-hidden="true"
              className="h-11 w-11 shrink-0 rounded-xl"
              draggable={false}
            />
            <p className="bf-wordmark truncate text-2xl">
              Backforth<span className="text-[var(--bf-accent)]">.</span>
            </p>
          </div>
          <ThemeControl compact />
        </header>
        <main className="grid flex-1 items-center gap-5 py-5 sm:gap-8 sm:py-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,440px)] lg:gap-20 lg:py-10">
          <section aria-labelledby="welcome-title" className="max-w-[560px]">
            <p className="app-kicker mb-4 flex items-center gap-2">
              <span
                className="h-2 w-2 rounded-full bg-[var(--bf-accent)]"
                aria-hidden="true"
              />
              Мессенджер
            </p>
            <h1
              id="welcome-title"
              className="text-3xl font-semibold leading-[1.05] tracking-[-0.055em] text-[var(--bf-text)] sm:text-5xl lg:text-[64px]"
            >
              Важное всегда рядом.
            </h1>
            <p className="mt-3 max-w-[440px] text-sm leading-6 sm:mt-5 sm:text-[17px] sm:leading-7 text-[var(--bf-muted)]">
              Переписка, контакты и голосовые сообщения в одном пространстве.
            </p>
            <ol className="mt-8 hidden max-w-[440px] space-y-3 text-sm text-[var(--bf-muted)] sm:block">
              {[
                "Введите номер телефона",
                "Подтвердите контакт в Telegram",
                "Получите код и войдите",
              ].map((label, index) => (
                <li
                  key={label}
                  className="flex items-center gap-3 border-b border-[var(--bf-border)] py-3"
                >
                  <span className="app-mono text-sm font-semibold text-[var(--bf-accent)]">
                    0{index + 1}
                  </span>
                  {label}
                </li>
              ))}
            </ol>
          </section>
          <Card className="mx-auto w-full max-w-[440px] p-5 sm:p-6">
            <div className="relative">
              <h2 className="mb-2 text-xl font-semibold tracking-tight text-[var(--bf-text)] sm:text-2xl">
                Начните общение
              </h2>
              <p className="mb-6 text-sm leading-6 text-[var(--bf-muted)]">
                Для входа и регистрации используйте номер телефона.
              </p>
              <LoginForm
                isLoading={isLoading}
                error={compactAuthMessage(error)}
                status={status}
                codeSent={codeSent}
                pendingAction={pendingAction}
                telegramStartUrl={telegramStartUrl}
                showTelegramButton
                onResetFeedback={resetFeedback}
                onPhoneEdit={handlePhoneEdit}
                onPrepareTelegram={async ({ phone }) => {
                  if (telegramStartUrl) {
                    return;
                  }

                  resetFeedback();
                  setPendingAction("pairing");
                  try {
                    await requestTelegramPairing(phone.trim());
                    setCodeSent(false);
                    setStatus(
                      "Нажмите «Открыть Telegram» и отправьте боту свой контакт.",
                    );
                  } finally {
                    setPendingAction(null);
                  }
                }}
                onRequestCode={async ({ phone }) => {
                  resetFeedback();
                  const normalizedPhone = phone.trim();
                  setCodeSent(false);
                  setPendingAction("code");
                  try {
                    const response = await requestCode(normalizedPhone);
                    setCodeSent(true);
                    setStatus(
                      response.debugCode
                        ? `Код: ${response.debugCode}`
                        : "Код отправлен",
                    );
                  } finally {
                    setPendingAction(null);
                  }
                }}
                onVerifyCode={async ({ phone, code }) => {
                  resetFeedback();
                  setPendingAction("verify");
                  try {
                    await verifyCode(phone.trim(), code.trim());
                  } finally {
                    setPendingAction(null);
                  }
                }}
              />
            </div>
          </Card>
        </main>
        <footer className="border-t border-[var(--bf-border)] pt-4 text-xs text-[var(--bf-muted)]">
          Backforth · Веб-версия
        </footer>
      </div>
    </div>
  );
}

function compactAuthMessage(message: string | null) {
  if (!message) {
    return null;
  }

  if (
    /international format|valid phone number|E\.164|start with \+|международном формате/i.test(
      message,
    )
  ) {
    return "Введите номер с +";
  }

  if (
    /link telegram|send your own contact to the bot before requesting a code/i.test(
      message,
    )
  ) {
    return "Номер ещё не привязан к Telegram. Откройте Telegram и отправьте боту свой контакт.";
  }

  if (/telegram pairing unavailable/i.test(message)) {
    return "Telegram-вход временно не настроен на сервере.";
  }

  if (/(invalid|incorrect).*(code)|код.*(невер|ошиб)/i.test(message)) {
    return "Неверный код.";
  }

  if (/expired|ист(е|ё)к/i.test(message)) {
    return "Код истёк";
  }

  if (/backend is unavailable|network error|request timed out/i.test(message)) {
    return "Не удалось связаться с сервером. Проверьте подключение и попробуйте снова.";
  }

  if (/too many requests/i.test(message)) {
    return "Слишком много попыток";
  }

  if (/sign in failed|authentication request/i.test(message)) {
    return "Не удалось войти";
  }

  return message;
}
