import { LogOut, PencilLine } from "lucide-react";
import { useEffect, useState } from "react";
import type { ConnectionState } from "@/features/chat/realtime/realtimeTypes";
import { toastStore } from "@/shared/model/toastStore";
import type { CurrentUser } from "@/features/auth/types/auth";
import { validateDisplayName } from "@/utils/displayName";
import { Avatar } from "@/components/ui/Avatar";
import { Button } from "@/components/ui/Button";
import { Input } from "@/components/ui/Input";
import { PushNotificationsPanel } from "@/features/push/ui/PushNotificationsPanel";
import { ConnectionBadge } from "@/features/chat/ui/ConnectionBadge";
import { ThemeControl } from "@/components/ui/ThemeControl";

export function UserMenu({
  user,
  connectionState,
  onUpdateDisplayName,
  onLogout,
}: {
  user: CurrentUser;
  connectionState: ConnectionState;
  onUpdateDisplayName: (displayName: string) => Promise<void>;
  onLogout: () => void;
}) {
  const [isEditing, setEditing] = useState(false);
  const [displayName, setDisplayName] = useState(user.displayName);
  const [isSaving, setSaving] = useState(false);

  useEffect(() => {
    setDisplayName(user.displayName);
  }, [user.displayName]);

  return (
    <div className="rounded-2xl border border-[var(--bf-border)] bg-[var(--bf-surface)] p-4">
      <div className="app-kicker mb-3">Профиль</div>
      <div className="flex items-start justify-between gap-3">
        <div className="flex min-w-0 items-center gap-3">
          <Avatar name={user.displayName} size="lg" />
          <div className="min-w-0">
            <p className="truncate text-base font-semibold text-[var(--bf-text)]">
              {user.displayName}
            </p>
            <p className="truncate text-sm text-[var(--bf-muted)]">
              {user.phone ?? user.contact}
            </p>
            <div className="mt-2">
              <ConnectionBadge state={connectionState} />
            </div>
          </div>
        </div>
        <Button variant="ghost" size="sm" onClick={onLogout}>
          <LogOut className="h-4 w-4" />
          Выйти
        </Button>
      </div>

      <p className="mt-4 text-xs leading-5 text-[var(--bf-muted)]">
        Настройте имя профиля, внешний вид и уведомления.
      </p>

      {isEditing ? (
        <div className="mt-4 space-y-3">
          <div className="space-y-2">
            <label
              className="text-sm font-medium text-[var(--bf-text)]"
              htmlFor="display-name"
            >
              Имя профиля
            </label>
            <Input
              id="display-name"
              aria-label="Имя профиля"
              value={displayName}
              onChange={(event) => setDisplayName(event.target.value)}
            />
          </div>

          <div className="flex gap-2">
            <Button
              variant="secondary"
              block
              onClick={() => {
                setDisplayName(user.displayName);
                setEditing(false);
              }}
            >
              Отмена
            </Button>
            <Button
              block
              isLoading={isSaving}
              disabled={isSaving}
              onClick={async () => {
                const trimmed = displayName.trim();
                const validationMessage = validateDisplayName(trimmed);
                if (validationMessage) {
                  toastStore.getState().showToast({
                    tone: "warning",
                    title: "Профиль",
                    message: validationMessage,
                  });
                  return;
                }

                setSaving(true);
                try {
                  await onUpdateDisplayName(trimmed);
                  toastStore.getState().showToast({
                    tone: "success",
                    title: "Профиль",
                    message: "Имя обновлено",
                  });
                  setEditing(false);
                } catch (error) {
                  toastStore.getState().showToast({
                    tone: "danger",
                    title: "Профиль",
                    message:
                      error instanceof Error
                        ? error.message
                        : "Не удалось обновить имя.",
                  });
                } finally {
                  setSaving(false);
                }
              }}
            >
              Сохранить
            </Button>
          </div>
        </div>
      ) : (
        <div className="mt-4">
          <Button
            variant="secondary"
            className="w-full"
            onClick={() => setEditing(true)}
          >
            <PencilLine className="h-4 w-4" />
            Изменить имя
          </Button>
        </div>
      )}

      <div className="mt-4 space-y-4 border-t border-[var(--bf-border)] pt-4">
        <ThemeControl />
        <PushNotificationsPanel />
      </div>
    </div>
  );
}
