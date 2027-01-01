import {
  cleanup,
  fireEvent,
  render,
  screen,
  within,
} from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { Message, MessageStatus } from "@/features/chat/types/message";
import { MessageBubble } from "@/features/chat/ui/MessageBubble";

afterEach(cleanup);

function buildMessage(status: MessageStatus): Message {
  return {
    id: `message-${status}`,
    messageID: `message-${status}`,
    chatID: "chat-1",
    authorID: "user-1",
    authorName: "Anna",
    kind: "text",
    text: "Hello there",
    mediaID: null,
    mediaURL: null,
    status,
    createdAt: "2026-05-04T12:30:00.000Z",
    editedAt: null,
    deletedAt: null,
    clientMessageId: `local-${status}`,
    error: status === "failed" ? "Network error" : null,
  };
}

describe("MessageBubble", () => {
  it.each([
    ["sending", "Отправляется"],
    ["sent", "Отправлено"],
    ["delivered", "Доставлено"],
    ["read", "Прочитано"],
    ["failed", "Не отправлено"],
  ] as const)("renders %s message status", (status, label) => {
    render(
      <MessageBubble
        message={buildMessage(status)}
        isOwn
        showAuthor={false}
        onRetry={status === "failed" ? vi.fn() : undefined}
      />,
    );

    expect(screen.getByLabelText(label)).toBeInTheDocument();
  });

  it("exposes message actions with a keyboard-readable disclosure and restores focus on Escape", () => {
    render(
      <MessageBubble
        message={buildMessage("sent")}
        isOwn
        showAuthor={false}
        onEditMessage={vi.fn()}
        onDeleteMessage={vi.fn()}
      />,
    );

    const disclosure = screen.getByRole("button", {
      name: "Действия с сообщением",
    });
    expect(disclosure).toHaveAttribute("aria-expanded", "false");
    expect(disclosure.className).not.toMatch(/\bhidden\b|opacity-0/);
    fireEvent.click(disclosure);
    expect(disclosure).toHaveAttribute("aria-expanded", "true");
    const actions = screen.getByRole("group", {
      name: "Действия с сообщением",
    });
    expect(disclosure).toHaveAttribute("aria-controls", actions.id);
    const edit = within(actions).getByRole("button", { name: "Изменить" });
    edit.focus();
    fireEvent.keyDown(edit, { key: "Escape" });
    expect(disclosure).toHaveAttribute("aria-expanded", "false");
    expect(disclosure).toHaveFocus();
  });

  it("focuses the labelled editor and restores focus after cancelling", () => {
    render(
      <MessageBubble
        message={buildMessage("sent")}
        isOwn
        showAuthor={false}
        onEditMessage={vi.fn()}
      />,
    );
    fireEvent.click(
      screen.getByRole("button", { name: "Действия с сообщением" }),
    );
    fireEvent.click(screen.getByRole("button", { name: "Изменить" }));
    const input = screen.getByRole("textbox", {
      name: "Изменить текст сообщения",
    });
    expect(input).toHaveFocus();
    fireEvent.click(screen.getByRole("button", { name: "Отмена" }));
    expect(
      screen.getByRole("button", { name: "Действия с сообщением" }),
    ).toHaveFocus();
  });

  it("does not expose actions for received or deleted messages", () => {
    const message = buildMessage("sent");
    const props = {
      showAuthor: false,
      onEditMessage: vi.fn(),
      onDeleteMessage: vi.fn(),
    };
    const { rerender } = render(
      <MessageBubble message={message} isOwn={false} {...props} />,
    );
    expect(
      screen.queryByRole("button", { name: "Действия с сообщением" }),
    ).not.toBeInTheDocument();
    rerender(
      <MessageBubble
        message={{ ...message, deletedAt: message.createdAt }}
        isOwn
        {...props}
      />,
    );
    expect(
      screen.queryByRole("button", { name: "Действия с сообщением" }),
    ).not.toBeInTheDocument();
  });

  it("renders a playable voice message when media is available", () => {
    const message: Message = {
      ...buildMessage("delivered"),
      kind: "audio",
      text: null,
      mediaID: "voice-1",
      mediaURL: "https://storage.example.test/voice.m4a",
    };

    render(<MessageBubble message={message} isOwn showAuthor={false} />);

    const player = screen.getByLabelText("Голосовое сообщение");
    expect(player).toHaveAttribute("src", message.mediaURL);
  });

  it("explains when a voice attachment has no download URL", () => {
    const message: Message = {
      ...buildMessage("delivered"),
      kind: "audio",
      text: null,
      mediaID: "voice-1",
      mediaURL: null,
    };

    render(
      <MessageBubble message={message} isOwn={false} showAuthor={false} />,
    );

    expect(
      screen.getByText("Голосовое сообщение недоступно"),
    ).toBeInTheDocument();
  });
});
