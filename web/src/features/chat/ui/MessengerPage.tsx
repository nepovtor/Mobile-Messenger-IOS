import { lazy, Suspense, useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { AppShell } from "@/components/layout/AppShell";
import { authStore } from "@/features/auth/model/authStore";
import { chatStore } from "@/features/chat/model/chatStore";
import { realtimeStore } from "@/features/chat/model/realtimeStore";
import type { Message } from "@/features/chat/types/message";
import { logoutUserSession } from "@/app/sessionCoordinator";
import {
  matrixApi,
  type MatrixBackendConfig,
} from "@/features/chat/matrix/matrixApi";

const MatrixWorkspace = lazy(async () => ({
  default: (await import("@/features/chat/matrix/MatrixWorkspace"))
    .MatrixWorkspace,
}));

export function MessengerPage() {
  const [matrixConfig, setMatrixConfig] = useState<
    MatrixBackendConfig | null | undefined
  >();
  const [configOwner, setConfigOwner] = useState<string>();
  const [matrixError, setMatrixError] = useState<{
    owner: string;
    message: string;
  } | null>(null);
  const [configAttempt, setConfigAttempt] = useState(0);
  const navigate = useNavigate();
  const { currentUser, isAuthenticated, error, clearError, updateDisplayName } =
    authStore();
  const {
    loadChats,
    upsertMessage,
    updateMessage,
    removeMessage,
    markMessageFailed,
    markMessageRead,
    updateTyping,
  } = chatStore();

  const userID = currentUser?.userID;

  useEffect(() => {
    if (!isAuthenticated || !userID) return;
    let active = true;
    void matrixApi
      .config(userID)
      .then((config) => {
        if (active) {
          setMatrixConfig(config);
          setConfigOwner(userID);
          setMatrixError(null);
        }
      })
      .catch(() => {
        if (active)
          setMatrixError({
            owner: userID,
            message: "Не удалось проверить настройки защищённой переписки.",
          });
      });
    return () => {
      active = false;
    };
  }, [isAuthenticated, userID, configAttempt]);

  useEffect(() => {
    if (!isAuthenticated || !userID) {
      navigate("/", { replace: true });
      return;
    }

    if (matrixConfig !== null || configOwner !== userID) return;

    void loadChats();
    realtimeStore.getState().connect((event) => {
      if (event.event === "message.created") {
        const data = event.data as {
          chatID: string;
          message: Message;
        };
        upsertMessage(data.chatID, {
          ...data.message,
          clientMessageId: data.message.messageID ?? data.message.id,
        });
        void loadChats();
      }

      if (event.event === "message.send.ack") {
        const data = event.data as {
          chatID: string;
          clientMessageId: string;
          message: Message;
        };
        upsertMessage(data.chatID, {
          ...data.message,
          clientMessageId: data.clientMessageId,
          status: "sent",
          error: null,
          isLocal: false,
        });
        void loadChats();
      }

      if (event.event === "message.failed") {
        const data = event.data as {
          chatID: string;
          clientMessageId: string;
          reason: string;
        };
        markMessageFailed(data.chatID, data.clientMessageId, data.reason);
      }

      if (event.event === "message.read") {
        const data = event.data as { chatID: string; messageID: string };
        markMessageRead(data.chatID, data.messageID);
      }

      if (event.event === "message.updated") {
        const data = event.data as { chatID: string; message: Message };
        updateMessage(data.chatID, data.message);
        void loadChats();
      }

      if (event.event === "message.deleted") {
        const data = event.data as { chatID: string; message: Message };
        removeMessage(data.chatID, data.message);
        void loadChats();
      }

      if (
        event.event === "typing.started" ||
        event.event === "typing.stopped"
      ) {
        const data = event.data as {
          chatID: string;
          typingParticipants: string[];
        };
        updateTyping(data.chatID, data.typingParticipants);
      }
    });

    return () => {
      realtimeStore.getState().clear();
    };
  }, [
    configOwner,
    userID,
    matrixConfig,
    isAuthenticated,
    loadChats,
    markMessageFailed,
    markMessageRead,
    navigate,
    removeMessage,
    updateTyping,
    updateMessage,
    upsertMessage,
  ]);

  useEffect(() => {
    if (error) {
      navigate("/", { replace: true });
      clearError();
    }
  }, [clearError, error, navigate]);

  if (!currentUser) {
    return null;
  }

  if (matrixError && matrixError.owner === userID)
    return (
      <main className="p-6 text-[var(--bf-text)]">
        <p role="alert">{matrixError.message}</p>
        <button
          type="button"
          className="mt-4 rounded-xl border border-[var(--bf-control-border)] px-4 py-3"
          onClick={() => {
            setMatrixError(null);
            setConfigAttempt((attempt) => attempt + 1);
          }}
        >
          Повторить проверку
        </button>
      </main>
    );
  if (matrixConfig === undefined || configOwner !== userID)
    return (
      <main className="p-6 text-[var(--bf-text)]">
        Проверяем настройки переписки…
      </main>
    );
  if (
    matrixConfig &&
    !matrixConfig.expectedUserID.startsWith(
      `@u_${currentUser.userID.replaceAll("-", "").toLowerCase()}:`,
    )
  )
    return (
      <main className="p-6 text-[var(--bf-text)]">
        Проверяем настройки аккаунта…
      </main>
    );
  if (matrixConfig)
    return (
      <Suspense
        fallback={
          <main className="p-6 text-[var(--bf-text)]">
            Открываем защищённую переписку…
          </main>
        }
      >
        <MatrixWorkspace
          key={matrixConfig.expectedUserID}
          config={matrixConfig}
          user={currentUser}
        />
      </Suspense>
    );

  return (
    <AppShell
      currentUser={currentUser}
      onLogout={() => void logoutUserSession()}
      onUpdateDisplayName={(displayName) => updateDisplayName(displayName)}
    />
  );
}
