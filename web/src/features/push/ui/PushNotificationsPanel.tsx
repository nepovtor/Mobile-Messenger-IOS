import { Bell, BellOff } from "lucide-react";
import { useEffect } from "react";
import { pushStore } from "@/features/push/model/pushStore";
import { Badge } from "@/components/ui/Badge";
import { Button } from "@/components/ui/Button";

function getStatusMeta(state: {
  capabilityState: ReturnType<typeof pushStore.getState>["capabilityState"];
  isSupported: boolean;
}) {
  if (!state.isSupported || state.capabilityState === "unsupported") {
    return {
      label: "Не поддерживается",
      tone: "danger" as const,
      detail: "В этом браузере уведомления недоступны.",
    };
  }

  if (state.capabilityState === "denied") {
    return {
      label: "Нет разрешения",
      tone: "warning" as const,
      detail: "Разрешение на уведомления отключено в настройках браузера.",
    };
  }

  if (state.capabilityState === "enabled") {
    return {
      label: "Включены",
      tone: "success" as const,
      detail: "Новые сообщения будут приходить в уведомлениях браузера.",
    };
  }

  return {
    label: "Отключены",
    tone: "neutral" as const,
    detail:
      "Разрешение запрашивается только после нажатия на кнопку включения.",
  };
}

export function PushNotificationsPanel({ className }: { className?: string }) {
  const capabilityState = pushStore((state) => state.capabilityState);
  const isSupported = pushStore((state) => state.isSupported);
  const isLoading = pushStore((state) => state.isLoading);
  const isInitialized = pushStore((state) => state.isInitialized);
  const isServerConfigured = pushStore((state) => state.isServerConfigured);
  const feedback = pushStore((state) => state.feedback);
  const initialize = pushStore((state) => state.initialize);
  const enable = pushStore((state) => state.enable);
  const disable = pushStore((state) => state.disable);

  useEffect(() => {
    if (!isInitialized) {
      void initialize();
    }
  }, [initialize, isInitialized]);

  const meta = getStatusMeta({
    capabilityState,
    isSupported,
  });
  const canEnable =
    isSupported &&
    capabilityState !== "enabled" &&
    capabilityState !== "denied";
  const canDisable = capabilityState === "enabled";

  return (
    <div
      className={[
        "rounded-[18px] border border-[var(--bf-border)] bg-[var(--bf-hover)] p-3",
        className,
      ]
        .filter(Boolean)
        .join(" ")}
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex min-w-0 items-center gap-2">
          <Bell
            className="h-4 w-4 shrink-0 text-[var(--bf-info)]"
            aria-hidden="true"
          />
          <p className="text-sm font-semibold text-[var(--bf-text)]">
            Уведомления
          </p>
        </div>
        <Badge tone={meta.tone}>{meta.label}</Badge>
      </div>
      <p className="mt-2 text-xs leading-5 text-[var(--bf-muted)]">
        {meta.detail}
      </p>

      {!isServerConfigured && isSupported ? (
        <p className="mt-3 text-[11px] leading-5 text-[var(--bf-warning)]">
          Сервер пока не настроен для отправки уведомлений.
        </p>
      ) : null}

      {feedback ? (
        <p className="mt-3 text-[11px] leading-5 text-[var(--bf-text)]">
          {feedback}
        </p>
      ) : null}

      <div className="mt-3 flex flex-wrap gap-2">
        {canEnable ? (
          <Button
            size="sm"
            disabled={isLoading}
            isLoading={isLoading}
            onClick={() => {
              void enable();
            }}
          >
            Включить
          </Button>
        ) : null}
        {canDisable ? (
          <Button
            size="sm"
            variant="secondary"
            disabled={isLoading}
            isLoading={isLoading}
            onClick={() => {
              void disable();
            }}
          >
            <BellOff className="h-4 w-4" />
            Отключить
          </Button>
        ) : null}
      </div>
    </div>
  );
}
