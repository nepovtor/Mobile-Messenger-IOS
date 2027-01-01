import type { ChatSummary } from "@/features/chat/types/chat";
import type { Message } from "@/features/chat/types/message";
import { httpRequest } from "@/shared/api/httpClient";
import { apiPath } from "@/shared/api/generated/apiContract";

export type MediaUploadTarget = {
  mediaID: string;
  uploadURL: string;
  objectKey: string;
};

export type UploadedVoiceMedia = {
  mediaID: string;
  status: "uploaded";
};

export const chatApi = {
  getChats(signal?: AbortSignal) {
    return httpRequest<ChatSummary[]>(apiPath("listChats"), { signal });
  },
  createChat(title: string, participantContacts: string[]) {
    return httpRequest<ChatSummary>(apiPath("createChat"), {
      method: "POST",
      body: JSON.stringify({
        title,
        participantContacts,
      }),
    });
  },
  getMessages(chatId: string, signal?: AbortSignal) {
    return httpRequest<Message[]>(
      `${apiPath("listMessages", { chatID: chatId })}?limit=100`,
      { signal },
    );
  },
  sendMessageREST(
    chatId: string,
    text: string,
    clientMessageId: string,
    signal?: AbortSignal,
  ) {
    return httpRequest<Message>(apiPath("sendMessage", { chatID: chatId }), {
      method: "POST",
      signal,
      body: JSON.stringify({
        messageID: clientMessageId,
        kind: "text",
        text,
      }),
    });
  },
  requestMediaUpload(mimeType: string, sizeBytes: number) {
    return httpRequest<MediaUploadTarget>(apiPath("requestMediaUpload"), {
      method: "POST",
      body: JSON.stringify({ mimeType, sizeBytes }),
    });
  },
  uploadVoice(recording: Blob, mimeType: string, signal?: AbortSignal) {
    return httpRequest<UploadedVoiceMedia>(apiPath("uploadVoiceMedia"), {
      method: "POST",
      headers: {
        "Content-Type": mimeType,
      },
      body: recording,
      timeoutMs: 60_000,
      signal,
    });
  },
  async uploadMedia(uploadURL: string, data: Blob, mimeType: string) {
    const response = await fetch(uploadURL, {
      method: "PUT",
      headers: {
        "Content-Type": mimeType,
      },
      body: data,
    });

    if (!response.ok) {
      throw new Error("Не удалось загрузить голосовое сообщение.");
    }

    return response.headers.get("ETag");
  },
  confirmMediaUpload(mediaId: string, etag?: string | null) {
    return httpRequest<{ id: string; status: string; etag: string | null }>(
      apiPath("confirmMediaUpload", { mediaID: mediaId }),
      {
        method: "POST",
        body: JSON.stringify(etag ? { etag } : {}),
      },
    );
  },
  sendAudioMessageREST(
    chatId: string,
    mediaId: string,
    clientMessageId: string,
    signal?: AbortSignal,
  ) {
    return httpRequest<Message>(apiPath("sendMessage", { chatID: chatId }), {
      method: "POST",
      signal,
      body: JSON.stringify({
        messageID: clientMessageId,
        kind: "audio",
        mediaID: mediaId,
      }),
    });
  },
  updateMessage(
    chatId: string,
    messageId: string,
    text: string,
    signal?: AbortSignal,
  ) {
    return httpRequest<Message>(
      apiPath("updateMessage", { chatID: chatId, messageID: messageId }),
      {
        method: "PATCH",
        signal,
        body: JSON.stringify({ text }),
      },
    );
  },
  deleteMessage(chatId: string, messageId: string, signal?: AbortSignal) {
    return httpRequest<Message>(
      apiPath("deleteMessage", { chatID: chatId, messageID: messageId }),
      { method: "DELETE", signal },
    );
  },
  markRead(chatId: string, messageId: string) {
    return httpRequest<{ ok: true }>(
      apiPath("markMessageRead", { chatID: chatId, messageID: messageId }),
      {
        method: "POST",
      },
    );
  },
  setTyping(chatId: string, isTyping: boolean) {
    return httpRequest<{
      chatID: string;
      userID: string;
      isTyping: boolean;
      typingParticipants: string[];
    }>(apiPath("setTyping", { chatID: chatId }), {
      method: "POST",
      body: JSON.stringify({ isTyping }),
    });
  },
};
