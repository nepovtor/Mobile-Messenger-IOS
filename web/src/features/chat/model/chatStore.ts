import { create } from "zustand";
import { chatApi } from "@/features/chat/api/chatApi";
import type { ChatSummary, MessagesByChatId } from "@/features/chat/types/chat";
import type { Message } from "@/features/chat/types/message";
import {
  dedupeMessages,
  isSameMessage,
  upsertMessage,
} from "@/utils/messageDedup";
import { deliverTextMessage } from "@/features/chat/services/chatDelivery";
import { uploadVoiceMessage } from "@/features/chat/services/voiceMessageUpload";

export const MESSAGE_ACK_TIMEOUT_MS = 15_000;
let sessionController = new AbortController();
let latestChatListRequest = 0;
const historyRequests = new Map<string, object>();
const acknowledgements = new Map<string, number>();

function pendingKey(chatId: string, authorId: string, clientMessageId: string) {
  return JSON.stringify([chatId, authorId, clientMessageId]);
}

function clearAcknowledgement(message: Message) {
  const key = pendingKey(
    message.chatID,
    message.authorID,
    message.clientMessageId ?? message.messageID,
  );
  const timer = acknowledgements.get(key);
  if (timer !== undefined) window.clearTimeout(timer);
  acknowledgements.delete(key);
}

function isPending(message: Message) {
  return message.status === "sending" || message.status === "failed";
}

async function sendPendingText(message: Message, signal: AbortSignal) {
  const chatId = message.chatID;
  const clientMessageId = message.clientMessageId!;
  try {
    const persisted = await deliverTextMessage({
      chatId,
      text: message.text!,
      clientMessageId,
      signal,
    });
    if (signal.aborted) return;
    if (persisted) {
      chatStore.getState().upsertMessage(chatId, {
        ...persisted,
        clientMessageId,
        status: persisted.status === "sending" ? "sent" : persisted.status,
        error: null,
        isLocal: false,
      });
      await chatStore.getState().loadChats();
    } else {
      // WebSocket send only confirms that bytes entered the local socket buffer.
      // Do not leave a message in "sending" forever when the ACK is lost.
      const current = chatStore
        .getState()
        .messagesByChatId[
          chatId
        ]?.find((item) => item.authorID === message.authorID && item.clientMessageId === clientMessageId);
      if (current?.status === "sending") {
        clearAcknowledgement(message);
        acknowledgements.set(
          pendingKey(chatId, message.authorID, clientMessageId),
          window.setTimeout(() => {
            if (!signal.aborted) {
              chatStore
                .getState()
                .markMessageFailed(
                  chatId,
                  clientMessageId,
                  "Нет подтверждения доставки. Повторите отправку.",
                );
            }
          }, MESSAGE_ACK_TIMEOUT_MS),
        );
      }
    }
  } catch (error) {
    if (!signal.aborted) {
      chatStore
        .getState()
        .markMessageFailed(
          chatId,
          clientMessageId,
          error instanceof Error
            ? error.message
            : "Не удалось отправить сообщение.",
        );
    }
  }
}

function createLocalMessage(
  chatId: string,
  text: string,
  clientMessageId: string,
  authorID: string,
  authorName: string,
): Message {
  return {
    id: clientMessageId,
    messageID: clientMessageId,
    clientMessageId,
    chatID: chatId,
    authorID,
    authorName,
    kind: "text",
    text,
    mediaID: null,
    mediaURL: null,
    status: "sending",
    createdAt: new Date().toISOString(),
    editedAt: null,
    deletedAt: null,
    error: null,
    isLocal: true,
  };
}

type ChatStore = {
  chats: ChatSummary[];
  messagesByChatId: MessagesByChatId;
  selectedChatId: string | null;
  isLoadingChats: boolean;
  isLoadingMessages: boolean;
  error: string | null;
  loadChats: () => Promise<void>;
  loadMessages: (chatId: string) => Promise<void>;
  selectChat: (chatId: string) => void;
  sendMessage: (
    chatId: string,
    text: string,
    currentUser: { userID: string; displayName: string },
  ) => Promise<void>;
  sendVoiceMessage: (chatId: string, recording: Blob) => Promise<void>;
  retryMessage: (
    chatId: string,
    clientMessageId: string,
    currentUser: { userID: string; displayName: string },
  ) => Promise<void>;
  upsertMessage: (chatId: string, message: Message) => void;
  updateMessage: (chatId: string, message: Message) => void;
  removeMessage: (chatId: string, message: Message) => void;
  editMessage: (
    chatId: string,
    messageId: string,
    text: string,
  ) => Promise<void>;
  deleteMessage: (chatId: string, messageId: string) => Promise<void>;
  markMessageFailed: (
    chatId: string,
    clientMessageId: string,
    reason: string,
  ) => void;
  markMessageRead: (chatId: string, messageId: string) => void;
  updateTyping: (chatId: string, typingParticipants: string[]) => void;
  clearError: () => void;
  clear: () => void;
};

export const chatStore = create<ChatStore>((set, get) => ({
  chats: [],
  messagesByChatId: {},
  selectedChatId: null,
  isLoadingChats: false,
  isLoadingMessages: false,
  error: null,
  async loadChats() {
    const signal = sessionController.signal;
    const request = ++latestChatListRequest;
    set({ isLoadingChats: true, error: null });
    try {
      const chats = await chatApi.getChats(signal);
      if (signal.aborted || request !== latestChatListRequest) return;
      set({ chats, isLoadingChats: false });
    } catch (error) {
      if (signal.aborted || request !== latestChatListRequest) return;
      set({
        error:
          error instanceof Error ? error.message : "Не удалось загрузить чаты.",
        isLoadingChats: false,
      });
    }
  },
  async loadMessages(chatId) {
    if (historyRequests.has(chatId)) return;
    const signal = sessionController.signal;
    const request = {};
    historyRequests.set(chatId, request);
    const baseline = get().messagesByChatId[chatId] ?? [];
    if (get().selectedChatId === chatId)
      set({ isLoadingMessages: true, error: null });
    try {
      const messages = await chatApi.getMessages(chatId, signal);
      if (signal.aborted || historyRequests.get(chatId) !== request) return;
      set((state) => {
        // Keep optimistic messages and events received since the fetch began.
        const current = state.messagesByChatId[chatId] ?? [];
        const concurrent = current.filter(
          (message) => isPending(message) || !baseline.includes(message),
        );
        const matching = current.filter((message) =>
          messages.some((remote) => isSameMessage(message, remote)),
        );
        const merged = dedupeMessages([
          ...matching,
          ...messages,
          ...concurrent,
        ]);
        for (const message of merged) {
          if (!isPending(message)) {
            clearAcknowledgement(message);
          }
        }
        return {
          messagesByChatId: { ...state.messagesByChatId, [chatId]: merged },
        };
      });
    } catch (error) {
      if (!signal.aborted && historyRequests.get(chatId) === request) {
        set({
          error:
            error instanceof Error
              ? error.message
              : "Не удалось загрузить сообщения.",
        });
      }
    } finally {
      if (!signal.aborted && historyRequests.get(chatId) === request) {
        historyRequests.delete(chatId);
        if (get().selectedChatId === chatId) set({ isLoadingMessages: false });
      }
    }
  },
  selectChat(chatId) {
    set({
      selectedChatId: chatId,
      isLoadingMessages: historyRequests.has(chatId),
    });
  },
  async sendMessage(chatId, text, currentUser) {
    const trimmedText = text.trim();
    if (!trimmedText) {
      return;
    }

    const clientMessageId = crypto.randomUUID();
    const localMessage = createLocalMessage(
      chatId,
      trimmedText,
      clientMessageId,
      currentUser.userID,
      currentUser.displayName,
    );
    get().upsertMessage(chatId, localMessage);

    await sendPendingText(localMessage, sessionController.signal);
  },
  async sendVoiceMessage(chatId, recording) {
    const signal = sessionController.signal;
    const clientMessageId = crypto.randomUUID();
    try {
      const persisted = await uploadVoiceMessage({
        chatId,
        recording,
        clientMessageId,
        signal,
      });
      if (signal.aborted) return;
      get().upsertMessage(chatId, {
        ...persisted,
        clientMessageId,
        status: persisted.status === "sending" ? "sent" : persisted.status,
        error: null,
        isLocal: false,
      });
      await get().loadChats();
    } catch (error) {
      if (!signal.aborted) throw error;
    }
  },
  async retryMessage(chatId, clientMessageId, currentUser) {
    const message = (get().messagesByChatId[chatId] ?? []).find(
      (item) =>
        item.clientMessageId === clientMessageId &&
        item.authorID === currentUser.userID &&
        item.status === "failed" &&
        item.kind === "text" &&
        !item.deletedAt,
    );
    if (!message?.text) return;

    // Use the same idempotency key even when the original ACK was lost.
    const pending: Message = { ...message, status: "sending", error: null };
    get().upsertMessage(chatId, pending);
    await sendPendingText(pending, sessionController.signal);
  },
  upsertMessage(chatId, message) {
    if (!isPending(message)) {
      clearAcknowledgement(message);
    }
    set((state) => buildMessageState(state, chatId, message));
  },
  updateMessage(chatId, message) {
    get().upsertMessage(chatId, message);
  },
  removeMessage(chatId, message) {
    get().upsertMessage(chatId, message);
  },
  async editMessage(chatId, messageId, text) {
    const trimmedText = text.trim();
    if (!trimmedText) {
      return;
    }
    const signal = sessionController.signal;
    try {
      const updated = await chatApi.updateMessage(
        chatId,
        messageId,
        trimmedText,
        signal,
      );
      if (!signal.aborted) get().updateMessage(chatId, updated);
    } catch (error) {
      if (!signal.aborted) throw error;
    }
  },
  async deleteMessage(chatId, messageId) {
    const signal = sessionController.signal;
    try {
      const deleted = await chatApi.deleteMessage(chatId, messageId, signal);
      if (!signal.aborted) get().removeMessage(chatId, deleted);
    } catch (error) {
      if (!signal.aborted) throw error;
    }
  },
  markMessageFailed(chatId, clientMessageId, reason) {
    for (const message of get().messagesByChatId[chatId] ?? []) {
      if (message.clientMessageId === clientMessageId && isPending(message)) {
        clearAcknowledgement(message);
      }
    }
    set((state) => ({
      messagesByChatId: {
        ...state.messagesByChatId,
        [chatId]: (state.messagesByChatId[chatId] ?? []).map((message) =>
          message.clientMessageId === clientMessageId && isPending(message)
            ? {
                ...message,
                status: "failed",
                error: reason,
              }
            : message,
        ),
      },
    }));
  },
  markMessageRead(chatId, messageId) {
    set((state) => ({
      messagesByChatId: {
        ...state.messagesByChatId,
        [chatId]: (state.messagesByChatId[chatId] ?? []).map((message) =>
          message.id === messageId || message.messageID === messageId
            ? { ...message, status: "read" }
            : message,
        ),
      },
    }));
  },
  updateTyping(chatId, typingParticipants) {
    set((state) => ({
      chats: state.chats.map((chat) =>
        chat.id === chatId ? { ...chat, typingParticipants } : chat,
      ),
    }));
  },
  clearError() {
    set({ error: null });
  },
  clear() {
    sessionController.abort();
    sessionController = new AbortController();
    historyRequests.clear();
    for (const timer of acknowledgements.values()) window.clearTimeout(timer);
    acknowledgements.clear();
    set({
      chats: [],
      messagesByChatId: {},
      selectedChatId: null,
      isLoadingChats: false,
      isLoadingMessages: false,
      error: null,
    });
  },
}));

function buildMessageState(
  state: ChatStore,
  chatId: string,
  message: Message,
): Pick<ChatStore, "messagesByChatId" | "chats"> {
  const messages = upsertMessage(state.messagesByChatId[chatId] ?? [], {
    ...message,
    clientMessageId: message.clientMessageId ?? message.messageID,
  });
  const lastMessage = messages[messages.length - 1] ?? null;
  const chats = state.chats.map((chat) =>
    chat.id === chatId
      ? {
          ...chat,
          lastMessagePreview: lastMessage
            ? lastMessage.deletedAt
              ? "Сообщение удалено"
              : lastMessage.kind === "image"
                ? "Фото"
                : lastMessage.kind === "audio"
                  ? "Голосовое сообщение"
                  : lastMessage.text
            : chat.lastMessagePreview,
          lastActivity: lastMessage?.createdAt ?? chat.lastActivity,
        }
      : chat,
  );

  return {
    messagesByChatId: {
      ...state.messagesByChatId,
      [chatId]: messages,
    },
    chats: chats.sort(
      (left, right) =>
        new Date(right.lastActivity).getTime() -
        new Date(left.lastActivity).getTime(),
    ),
  };
}
