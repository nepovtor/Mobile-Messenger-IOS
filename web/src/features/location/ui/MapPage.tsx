import { Compass, RefreshCcw } from "lucide-react";
import { useEffect, useMemo } from "react";
import { useNavigate } from "react-router-dom";
import { logoutUserSession } from "@/app/sessionCoordinator";
import { chatApi } from "@/features/chat/api/chatApi";
import type { ContactLocation } from "@/features/location/api/locationApi";
import { UserMenu } from "@/features/chat/ui/UserMenu";
import { WorkspaceSwitcher } from "@/components/layout/WorkspaceSwitcher";
import { LocationMap } from "@/features/location/ui/LocationMap";
import { LocationSummaryCard } from "@/features/location/ui/LocationSummaryCard";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { Skeleton } from "@/components/ui/Skeleton";
import { authStore } from "@/features/auth/model/authStore";
import { chatStore } from "@/features/chat/model/chatStore";
import { locationStore } from "@/features/location/model/locationStore";
import { realtimeStore } from "@/features/chat/model/realtimeStore";
import { toastStore } from "@/shared/model/toastStore";
import { mapLocationErrorMessage } from "@/utils/location";

function requestBrowserLocation() {
  return new Promise<GeolocationPosition>((resolve, reject) => {
    if (!navigator.geolocation) {
      reject(new Error("Browser geolocation is not available."));
      return;
    }

    navigator.geolocation.getCurrentPosition(resolve, reject, {
      enableHighAccuracy: true,
      timeout: 15000,
      maximumAge: 0,
    });
  });
}

export function MapPage() {
  const navigate = useNavigate();
  const {
    currentUser,
    isAuthenticated,
    error: authError,
    clearError,
    updateDisplayName,
  } = authStore();
  const {
    myLocation,
    contactLocations,
    isLoading,
    isSharing,
    isStopping,
    error,
    notice,
    loadLocations,
    shareLocation,
    stopSharing,
    clearNotice,
    clearError: clearLocationError,
  } = locationStore();
  const loadChats = chatStore((state) => state.loadChats);
  const selectChat = chatStore((state) => state.selectChat);
  const connectionState = realtimeStore((state) => state.connectionState);

  useEffect(() => {
    if (!isAuthenticated || !currentUser) {
      navigate("/", { replace: true });
      return;
    }

    void loadLocations();
  }, [currentUser, isAuthenticated, loadLocations, navigate]);

  useEffect(() => {
    if (authError) {
      navigate("/", { replace: true });
      clearError();
    }
  }, [authError, clearError, navigate]);

  useEffect(() => {
    if (!notice) {
      return;
    }

    toastStore.getState().showToast({
      tone: "success",
      title: "Location",
      message: notice,
      dedupeKey: `location-notice:${notice}`,
    });
    clearNotice();
  }, [clearNotice, notice]);

  useEffect(() => {
    if (!error) {
      return;
    }

    toastStore.getState().showToast({
      tone: "danger",
      title: "Location",
      message: error,
      dedupeKey: `location-error:${error}`,
    });
    clearLocationError();
  }, [clearLocationError, error]);

  const center = useMemo<[number, number]>(() => {
    if (
      myLocation?.sharingEnabled &&
      myLocation.latitude != null &&
      myLocation.longitude != null
    ) {
      return [myLocation.latitude, myLocation.longitude];
    }
    if (contactLocations[0]) {
      return [contactLocations[0].latitude, contactLocations[0].longitude];
    }
    return [53.9, 27.56];
  }, [contactLocations, myLocation]);

  if (!currentUser) {
    return null;
  }

  async function handleShareLocation() {
    clearNotice();
    try {
      const position = await requestBrowserLocation();
      await shareLocation({
        latitude: position.coords.latitude,
        longitude: position.coords.longitude,
        accuracy: Number.isFinite(position.coords.accuracy)
          ? position.coords.accuracy
          : null,
      });
    } catch (shareError) {
      locationStore.setState({
        error: mapLocationErrorMessage(
          shareError,
          "Could not access the browser location.",
        ),
      });
    }
  }

  async function handleOpenChat(contact: ContactLocation) {
    try {
      const chat = await chatApi.createChat(contact.displayName, [
        contact.phone,
      ]);
      await loadChats();
      selectChat(chat.id);
      navigate(`/messenger?chatId=${chat.id}`);
    } catch (openChatError) {
      toastStore.getState().showToast({
        tone: "danger",
        title: "Чаты",
        message: mapLocationErrorMessage(
          openChatError,
          "Could not open the direct chat from the map.",
        ),
      });
    }
  }

  return (
    <div className="app-page app-page--map px-4 py-4 sm:px-6 sm:py-6">
      <div className="relative z-10 mx-auto flex max-w-[1480px] flex-col gap-4">
        <Card className="app-shell p-4 sm:p-6">
          <div className="flex flex-col gap-4 xl:flex-row xl:items-center xl:justify-between">
            <div>
              <div className="app-kicker">
                <Compass className="h-3.5 w-3.5" />
                Контакты
              </div>
              <h1 className="mt-4 text-3xl font-semibold text-[var(--bf-text)] sm:text-4xl">
                Карта
              </h1>
              <p className="mt-3 max-w-2xl text-sm leading-7 text-[var(--bf-text)]">
                Покажите своё местоположение или откройте чат прямо с карты.
              </p>
            </div>
            <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
              <Card className="p-4">
                <p className="app-mono text-[11px] uppercase tracking-[0.2em] text-[var(--bf-muted)]">
                  Геопозиция
                </p>
                <p className="mt-2 text-sm font-semibold text-[var(--bf-text)]">
                  {myLocation?.sharingEnabled ? "Включена" : "Выключена"}
                </p>
              </Card>
              <Card className="p-4">
                <p className="app-mono text-[11px] uppercase tracking-[0.2em] text-[var(--bf-muted)]">
                  Контакты
                </p>
                <p className="mt-2 text-sm font-semibold text-[var(--bf-text)]">
                  {contactLocations.length} на карте
                </p>
              </Card>
              <Card className="p-4">
                <p className="app-mono text-[11px] uppercase tracking-[0.2em] text-[var(--bf-muted)]">
                  Соединение
                </p>
                <p className="mt-2 text-sm font-semibold capitalize text-[var(--bf-text)]">
                  {(
                    {
                      connected: "В сети",
                      connecting: "Подключение",
                      reconnecting: "Переподключение",
                      disconnected: "Нет связи",
                      idle: "Нет связи",
                      error: "Нет связи",
                    } as Record<string, string>
                  )[connectionState] ?? "Нет связи"}
                </p>
              </Card>
            </div>
          </div>
        </Card>

        <div className="grid gap-4 xl:grid-cols-[360px_minmax(0,1fr)]">
          <aside className="app-shell rounded-2xl p-4">
            <div className="space-y-4">
              <WorkspaceSwitcher />
              <UserMenu
                user={currentUser}
                connectionState={connectionState}
                onUpdateDisplayName={updateDisplayName}
                onLogout={() => void logoutUserSession()}
              />
              <LocationSummaryCard
                myLocation={myLocation}
                contacts={contactLocations}
              />
              <div className="rounded-2xl border border-[var(--bf-border)] bg-[var(--bf-hover)] p-4">
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <p className="text-sm font-semibold text-[var(--bf-text)]">
                      Управление геопозицией
                    </p>
                    <p className="mt-2 text-xs leading-5 text-[var(--bf-muted)]">
                      Всё управление картой происходит вручную. Геопозиция не
                      запрашивается без вашего действия.
                    </p>
                  </div>
                </div>

                <div className="mt-4 space-y-3">
                  <Button
                    block
                    isLoading={isSharing}
                    disabled={isSharing}
                    onClick={() => void handleShareLocation()}
                  >
                    {myLocation?.sharingEnabled
                      ? "Обновить локацию"
                      : "Поделиться локацией"}
                  </Button>
                  <Button
                    block
                    variant="secondary"
                    disabled={!myLocation?.sharingEnabled || isStopping}
                    isLoading={isStopping}
                    onClick={() => void stopSharing()}
                  >
                    Остановить шаринг
                  </Button>
                  <Button
                    block
                    variant="ghost"
                    disabled={isLoading}
                    onClick={() => void loadLocations()}
                  >
                    <RefreshCcw className="h-4 w-4" />
                    Обновить карту
                  </Button>
                </div>
              </div>
            </div>
          </aside>

          <main className="space-y-4">
            <Card className="app-shell p-4">
              <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
                <div>
                  <h2 className="text-xl font-semibold text-[var(--bf-text)]">
                    Shared location map
                  </h2>
                  <p className="mt-1 text-sm text-[var(--bf-muted)]">
                    На карте видны только актуальные точки, которыми кто-то
                    поделился добровольно.
                  </p>
                </div>
                <Button
                  variant="secondary"
                  disabled={isLoading}
                  onClick={() => void loadLocations()}
                >
                  <RefreshCcw className="h-4 w-4" />
                  Refresh
                </Button>
              </div>

              {isLoading ? (
                <div className="space-y-3">
                  <Skeleton className="h-8 w-48" />
                  <Skeleton className="h-[560px] rounded-2xl" />
                </div>
              ) : contactLocations.length === 0 &&
                !myLocation?.sharingEnabled ? (
                <div className="flex h-[560px] items-center justify-center rounded-2xl border border-dashed border-[var(--bf-border)] bg-[var(--bf-hover)] px-6 text-center text-sm text-[var(--bf-muted)]">
                  Лента локаций пока пуста. Включите шаринг для своей точки или
                  дождитесь, пока контакт опубликует свою.
                </div>
              ) : (
                <LocationMap
                  center={center}
                  myLocation={myLocation}
                  contacts={contactLocations}
                  onOpenChat={(contact) => void handleOpenChat(contact)}
                />
              )}
            </Card>
          </main>
        </div>
      </div>
    </div>
  );
}
