import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  chatStore,
  MESSAGE_ACK_TIMEOUT_MS,
} from "@/features/chat/model/chatStore";
import { chatApi } from "@/features/chat/api/chatApi";
import { realtimeStore } from "@/features/chat/model/realtimeStore";
import type { Message } from "@/features/chat/types/message";

const user = { userID: "user-1", displayName: "Anna" };
function message(
  clientMessageId: string,
  overrides: Partial<Message> = {},
): Message {
  return {
    id: "server-" + clientMessageId,
    messageID: clientMessageId,
    clientMessageId,
    chatID: "chat-1",
    authorID: user.userID,
    authorName: user.displayName,
    kind: "text",
    text: "Ping",
    mediaID: null,
    mediaURL: null,
    status: "delivered",
    createdAt: "2026-04-28T09:00:00.000Z",
    editedAt: null,
    deletedAt: null,
    ...overrides,
  };
}

function deferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>((done) => {
    resolve = done;
  });
  return { promise, resolve };
}

describe("chatStore", () => {
  beforeEach(() => {
    chatStore.getState().clear();
    realtimeStore.getState().clear();
    chatStore.setState({
      chats: [
        {
          id: "chat-1",
          title: "Chat",
          lastMessagePreview: null,
          lastActivity: "2026-04-28T09:00:00.000Z",
          unreadCount: 0,
          typingParticipants: [],
          participantNames: [],
          participantCount: 2,
        },
      ],
    });
  });

  afterEach(() => {
    chatStore.getState().clear();
    realtimeStore.getState().clear();
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it("message updates keep edited marker fields", () => {
    chatStore.getState().upsertMessage("chat-1", {
      id: "server-1",
      messageID: "client-1",
      chatID: "chat-1",
      authorID: "user-1",
      authorName: "Anna",
      kind: "text",
      text: "Before",
      mediaID: null,
      mediaURL: null,
      status: "sent",
      createdAt: "2026-04-28T09:00:00.000Z",
      editedAt: null,
      deletedAt: null,
    });

    chatStore.getState().updateMessage("chat-1", {
      id: "server-1",
      messageID: "client-1",
      chatID: "chat-1",
      authorID: "user-1",
      authorName: "Anna",
      kind: "text",
      text: "After",
      mediaID: null,
      mediaURL: null,
      status: "sent",
      createdAt: "2026-04-28T09:00:00.000Z",
      editedAt: "2026-04-28T09:05:00.000Z",
      deletedAt: null,
    });

    expect(chatStore.getState().messagesByChatId["chat-1"][0].text).toBe(
      "After",
    );
    expect(chatStore.getState().messagesByChatId["chat-1"][0].editedAt).toBe(
      "2026-04-28T09:05:00.000Z",
    );
  });

  it("ack updates message state to sent", () => {
    chatStore.getState().upsertMessage("chat-1", {
      id: "client-1",
      messageID: "client-1",
      clientMessageId: "client-1",
      chatID: "chat-1",
      authorID: "user-1",
      authorName: "Anna",
      kind: "text",
      text: "Ping",
      mediaID: null,
      mediaURL: null,
      status: "sending",
      createdAt: "2026-04-28T09:00:00.000Z",
      editedAt: null,
      deletedAt: null,
    });
    chatStore.getState().upsertMessage("chat-1", {
      id: "server-1",
      messageID: "client-1",
      clientMessageId: "client-1",
      chatID: "chat-1",
      authorID: "user-1",
      authorName: "Anna",
      kind: "text",
      text: "Ping",
      mediaID: null,
      mediaURL: null,
      status: "sent",
      createdAt: "2026-04-28T09:00:01.000Z",
      editedAt: null,
      deletedAt: null,
    });

    expect(chatStore.getState().messagesByChatId["chat-1"]).toHaveLength(1);
    expect(chatStore.getState().messagesByChatId["chat-1"][0].status).toBe(
      "sent",
    );
  });

  it("failed messages are marked failed with reason", () => {
    chatStore.getState().upsertMessage("chat-1", {
      id: "client-2",
      messageID: "client-2",
      clientMessageId: "client-2",
      chatID: "chat-1",
      authorID: "user-1",
      authorName: "Anna",
      kind: "text",
      text: "Ping",
      mediaID: null,
      mediaURL: null,
      status: "sending",
      createdAt: "2026-04-28T09:00:00.000Z",
      editedAt: null,
      deletedAt: null,
    });
    chatStore
      .getState()
      .markMessageFailed("chat-1", "client-2", "Network down");

    expect(chatStore.getState().messagesByChatId["chat-1"][0].status).toBe(
      "failed",
    );
    expect(chatStore.getState().messagesByChatId["chat-1"][0].error).toBe(
      "Network down",
    );
  });

  it("uses REST when the realtime client is missing and retries the same idempotency key", async () => {
    vi.spyOn(chatApi, "getChats").mockResolvedValue([]);
    const rest = vi
      .spyOn(chatApi, "sendMessageREST")
      .mockRejectedValueOnce(new Error("offline"))
      .mockImplementationOnce(async (_chat, _text, id) => message(id));
    await chatStore.getState().sendMessage("chat-1", "Ping", user);
    const [pending] = chatStore.getState().messagesByChatId["chat-1"];
    expect(pending.status).toBe("failed");
    await chatStore
      .getState()
      .retryMessage("chat-1", pending.clientMessageId!, user);
    expect(rest.mock.calls.map((call) => call[2])).toEqual([
      pending.clientMessageId,
      pending.clientMessageId,
    ]);
    expect(chatStore.getState().messagesByChatId["chat-1"]).toEqual([
      expect.objectContaining({
        status: "delivered",
        isLocal: false,
        error: null,
      }),
    ]);
  });

  it("recovers a lost realtime ACK without sending a duplicate after retry", async () => {
    vi.useFakeTimers();
    const send = vi
      .spyOn(realtimeStore.getState(), "sendEvent")
      .mockImplementation(() => {});
    await chatStore.getState().sendMessage("chat-1", "Ping", user);
    const [pending] = chatStore.getState().messagesByChatId["chat-1"];
    expect(pending.status).toBe("sending");
    await vi.advanceTimersByTimeAsync(MESSAGE_ACK_TIMEOUT_MS);
    expect(chatStore.getState().messagesByChatId["chat-1"][0].status).toBe(
      "failed",
    );
    await chatStore
      .getState()
      .retryMessage("chat-1", pending.clientMessageId!, user);
    expect(send.mock.calls.map((call) => call[1])).toEqual([
      expect.objectContaining({ clientMessageId: pending.clientMessageId }),
      expect.objectContaining({ clientMessageId: pending.clientMessageId }),
    ]);
    chatStore
      .getState()
      .upsertMessage("chat-1", message(pending.clientMessageId!));
    chatStore
      .getState()
      .markMessageFailed("chat-1", pending.clientMessageId!, "late failure");
    await vi.advanceTimersByTimeAsync(MESSAGE_ACK_TIMEOUT_MS);
    const result = chatStore.getState().messagesByChatId["chat-1"];
    expect(result).toHaveLength(1);
    expect(result[0]).toMatchObject({ status: "delivered", error: null });
  });

  it("merges a slow history response with in-flight sends and realtime arrivals", async () => {
    const history = deferred<Message[]>();
    vi.spyOn(chatApi, "getMessages").mockReturnValue(history.promise);
    vi.spyOn(realtimeStore.getState(), "sendEvent").mockImplementation(
      () => {},
    );
    chatStore.getState().selectChat("chat-1");
    const loading = chatStore.getState().loadMessages("chat-1");
    await chatStore.getState().sendMessage("chat-1", "Ping", user);
    chatStore
      .getState()
      .upsertMessage("chat-1", message("incoming", { authorID: "other" }));
    history.resolve([message("old")]);
    await loading;
    expect(chatStore.getState().messagesByChatId["chat-1"]).toEqual(
      expect.arrayContaining([
        expect.objectContaining({ clientMessageId: "old" }),
        expect.objectContaining({ clientMessageId: "incoming" }),
        expect.objectContaining({ status: "sending", text: "Ping" }),
      ]),
    );
    expect(chatStore.getState().isLoadingMessages).toBe(false);
  });

  it("does not let another room's history clear the selected-room loading state", async () => {
    const first = deferred<Message[]>();
    const second = deferred<Message[]>();
    vi.spyOn(chatApi, "getMessages")
      .mockReturnValueOnce(first.promise)
      .mockReturnValueOnce(second.promise);
    chatStore.getState().selectChat("chat-1");
    const firstLoad = chatStore.getState().loadMessages("chat-1");
    chatStore.getState().selectChat("chat-2");
    const secondLoad = chatStore.getState().loadMessages("chat-2");
    first.resolve([]);
    await firstLoad;
    expect(chatStore.getState().isLoadingMessages).toBe(true);
    second.resolve([]);
    await secondLoad;
    expect(chatStore.getState().isLoadingMessages).toBe(false);
  });

  it("cancels old-session chat list, history and send continuations on logout", async () => {
    const history = deferred<Message[]>();
    const list = deferred<ReturnType<typeof chatStore.getState>["chats"]>();
    const deliver = deferred<Message>();
    const chats = vi.spyOn(chatApi, "getChats").mockReturnValue(list.promise);
    const histories = vi
      .spyOn(chatApi, "getMessages")
      .mockReturnValue(history.promise);
    const rest = vi
      .spyOn(chatApi, "sendMessageREST")
      .mockReturnValue(deliver.promise);
    const oldChats = chatStore.getState().chats;
    const historyLoad = chatStore.getState().loadMessages("chat-1");
    const chatLoad = chatStore.getState().loadChats();
    const send = chatStore
      .getState()
      .sendMessage("chat-1", "private old account", user);
    chatStore.getState().clear();
    expect(chats.mock.calls[0][0]?.aborted).toBe(true);
    expect(histories.mock.calls[0][1]?.aborted).toBe(true);
    expect(rest.mock.calls[0][3]?.aborted).toBe(true);
    list.resolve(oldChats);
    history.resolve([message("private")]);
    deliver.resolve(message("private-text"));
    await Promise.all([historyLoad, chatLoad, send]);
    expect(chatStore.getState().chats).toEqual([]);
    expect(chatStore.getState().messagesByChatId).toEqual({});
    expect(chats).toHaveBeenCalledTimes(1);
  });

  it("never creates a voice message using a later session after upload completes", async () => {
    const upload = deferred<{ mediaID: string; status: "uploaded" }>();
    vi.spyOn(chatApi, "uploadVoice").mockReturnValue(upload.promise);
    const send = vi
      .spyOn(chatApi, "sendAudioMessageREST")
      .mockResolvedValue(message("voice"));
    const pending = chatStore
      .getState()
      .sendVoiceMessage("chat-1", new Blob(["voice"], { type: "audio/mp4" }));
    chatStore.getState().clear();
    upload.resolve({ mediaID: "private-media", status: "uploaded" });
    await pending;
    expect(send).not.toHaveBeenCalled();
    expect(chatStore.getState().messagesByChatId).toEqual({});
  });
});
