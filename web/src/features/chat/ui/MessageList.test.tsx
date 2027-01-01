import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import type { Message } from "@/features/chat/types/message";
import { MessageList } from "./MessageList";

function message(id: string): Message {
  return {
    id,
    messageID: id,
    chatID: "room",
    authorID: "other",
    authorName: "Anna",
    kind: "text",
    text: id,
    mediaID: null,
    mediaURL: null,
    status: "sent",
    createdAt: "2026-01-01T09:00:00Z",
    editedAt: null,
    deletedAt: null,
  };
}

afterEach(cleanup);

it("keeps the reader's scroll position when new traffic arrives and offers a jump back", () => {
  const props = {
    currentUserId: "self",
    isLoading: false,
    typingParticipants: [],
    showAuthors: false,
    onRetry: vi.fn(),
    onEditMessage: vi.fn(async () => undefined),
    onDeleteMessage: vi.fn(async () => undefined),
  };
  const first = message("first");
  const second = message("second");
  const { rerender } = render(<MessageList {...props} messages={[first]} />);
  const list = screen.getByLabelText("История сообщений");
  Object.defineProperty(list, "scrollHeight", { value: 1000 });
  Object.defineProperty(list, "clientHeight", { value: 300 });
  list.scrollTop = 120;
  fireEvent.scroll(list);
  rerender(<MessageList {...props} messages={[first, second]} />);
  expect(list.scrollTop).toBe(120);
  fireEvent.click(screen.getByRole("button", { name: "К новым сообщениям" }));
  expect(list.scrollTop).toBe(1000);
  expect(
    screen.queryByRole("button", { name: "К новым сообщениям" }),
  ).not.toBeInTheDocument();
});

it("keeps cached messages visible while history is revalidated", () => {
  render(
    <MessageList
      messages={[message("cached")]}
      currentUserId="self"
      isLoading
      typingParticipants={[]}
      showAuthors={false}
      onRetry={vi.fn()}
      onEditMessage={vi.fn(async () => undefined)}
      onDeleteMessage={vi.fn(async () => undefined)}
    />,
  );
  expect(screen.getByText("cached")).toBeInTheDocument();
});
