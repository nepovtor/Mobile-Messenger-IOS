import { useState } from "react";
import appIcon from "../../../../../MobileMessengerIOS/Assets.xcassets/AppIcon.appiconset/icon-180.png";
import { LoginForm } from "@/features/auth/ui/LoginForm";
import { Card } from "@/components/ui/Card";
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
    <div className="app-page app-page--auth px-4 py-6 sm:px-6 sm:py-8">
      <div className="mx-auto flex min-h-[calc(100dvh-3rem)] w-full max-w-[420px] flex-col justify-center sm:min-h-[calc(100dvh-4rem)]">
        <header className="mb-6 flex items-center gap-3">
          <img
            src={appIcon}
            alt=""
            aria-hidden="true"
            className="h-10 w-10 rounded-xl"
            draggable={false}
          />
          <div className="text-lg font-semibold tracking-[-0.02em] text-white">
            Mobile Messenger
          </div>
        </header>

        <main>
          <Card className="p-5 sm:p-6">
            <div className="relative">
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

  if (/too many requests/i.test(message)) {
    return "Слишком много попыток";
  }

  if (/sign in failed|authentication request/i.test(message)) {
    return "Не удалось войти";
  }

  return message;
}
