import type { Message, MessageStatus } from "@/features/chat/types/message";

export function dedupeMessages(messages: Message[]): Message[] {
  const result: Message[] = [];
  for (const message of messages) {
    const existingIndex = result.findIndex((candidate) =>
      isSameMessage(candidate, message),
    );

    if (existingIndex >= 0) {
      result[existingIndex] = mergeMessages(result[existingIndex], message);
    } else {
      result.push(message);
    }
  }

  return result.sort(
    (left, right) =>
      new Date(left.createdAt).getTime() - new Date(right.createdAt).getTime(),
  );
}

export function upsertMessage(
  messages: Message[],
  incoming: Message,
): Message[] {
  return dedupeMessages([...messages, incoming]);
}

const confirmedStatusRank: Partial<Record<MessageStatus, number>> = {
  sent: 1,
  delivered: 2,
  read: 3,
};

function revisionTime(message: Message): number {
  return Math.max(
    message.editedAt ? Date.parse(message.editedAt) : 0,
    message.deletedAt ? Date.parse(message.deletedAt) : 0,
  );
}

function mergeMessages(existing: Message, incoming: Message): Message {
  // A delayed history response or duplicate acknowledgement must not resurrect
  // a deleted message or replace a newer edit with its earlier contents.
  const preserveExistingContent =
    (existing.deletedAt !== null && incoming.deletedAt === null) ||
    revisionTime(existing) > revisionTime(incoming);
  const preferred = preserveExistingContent ? existing : incoming;
  const existingRank = confirmedStatusRank[existing.status] ?? 0;
  const incomingRank = confirmedStatusRank[incoming.status] ?? 0;
  const status =
    existingRank > incomingRank ? existing.status : incoming.status;
  const confirmed = existingRank > 0 || incomingRank > 0;
  return {
    ...existing,
    ...incoming,
    ...(preserveExistingContent && {
      text: preferred.text,
      mediaID: preferred.mediaID,
      mediaURL: preferred.mediaURL,
      deletedAt: preferred.deletedAt,
      editedAt: preferred.editedAt,
    }),
    // Optimistic retries must not replace an already confirmed server ID.
    id: existingRank > 0 && incomingRank === 0 ? existing.id : incoming.id,
    messageID: incoming.messageID || existing.messageID,
    clientMessageId:
      incoming.clientMessageId ||
      existing.clientMessageId ||
      existing.messageID,
    status,
    isLocal: confirmed ? false : (incoming.isLocal ?? existing.isLocal),
    error:
      status === "failed" ? (incoming.error ?? existing.error ?? null) : null,
  };
}

export function isSameMessage(left: Message, right: Message): boolean {
  // The server idempotency key is scoped to chat and author. Different authors
  // may legitimately send the same client-generated ID.
  if (left.chatID !== right.chatID || left.authorID !== right.authorID) {
    return false;
  }
  const leftKeys = new Set(
    [left.id, left.messageID, left.clientMessageId].filter(Boolean) as string[],
  );
  const rightKeys = [right.id, right.messageID, right.clientMessageId].filter(
    Boolean,
  ) as string[];

  return rightKeys.some((key) => leftKeys.has(key));
}
