import { describe, expect, it } from "vitest";
import { dedupeMessages, upsertMessage } from "@/utils/messageDedup";
import type { Message } from "@/features/chat/types/message";

const baseMessage: Message = {
  id: "server-1",
  messageID: "client-1",
  clientMessageId: "client-1",
  chatID: "chat-1",
  authorID: "user-1",
  authorName: "Anna",
  kind: "text",
  text: "Hello",
  mediaID: null,
  mediaURL: null,
  status: "sending",
  createdAt: "2026-04-28T09:00:00.000Z",
  editedAt: null,
  deletedAt: null,
};

describe("messageDedup", () => {
  it("deduplicates ack and broadcast for the same message", () => {
    const result = dedupeMessages([
      baseMessage,
      {
        ...baseMessage,
        id: "server-2",
        status: "sent",
      },
      {
        ...baseMessage,
        id: "server-2",
        status: "delivered",
      },
    ]);

    expect(result).toHaveLength(1);
    expect(result[0].id).toBe("server-2");
    expect(result[0].status).toBe("delivered");
  });

  it("upserts a new server version over the local sending version", () => {
    const result = upsertMessage([baseMessage], {
      ...baseMessage,
      id: "server-9",
      status: "sent",
    });

    expect(result).toHaveLength(1);
    expect(result[0].id).toBe("server-9");
    expect(result[0].status).toBe("sent");
  });

  it("does not conflate identical client IDs from two distinct authors", () => {
    expect(
      dedupeMessages([
        { ...baseMessage, id: "server-a", status: "sent" },
        { ...baseMessage, id: "server-b", authorID: "other", status: "sent" },
      ]),
    ).toHaveLength(2);
  });

  it("keeps deletion, newer revision and read status when an old snapshot arrives", () => {
    const deleted = {
      ...baseMessage,
      status: "read" as const,
      text: null,
      deletedAt: "2026-04-28T09:03:00.000Z",
    };
    const result = upsertMessage([deleted], { ...baseMessage, status: "sent" });
    expect(result[0]).toMatchObject({
      text: null,
      deletedAt: deleted.deletedAt,
      status: "read",
    });
  });

  it("clears an old error when the authoritative result arrives", () => {
    const result = upsertMessage(
      [{ ...baseMessage, status: "failed", error: "timeout", isLocal: true }],
      { ...baseMessage, status: "sent" },
    );
    expect(result[0]).toMatchObject({
      error: null,
      isLocal: false,
      status: "sent",
    });
  });
});
