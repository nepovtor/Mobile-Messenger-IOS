import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ChatListItem } from "@/features/chat/ui/ChatListItem";
import type { ChatSummary } from "@/features/chat/types/chat";

afterEach(cleanup);

const chat: ChatSummary = {
  id: "chat-1",
  title: "Ирина",
  lastMessagePreview: "Привет!",
  lastActivity: "2026-12-31T12:00:00.000Z",
  unreadCount: 137,
  typingParticipants: [],
  participantNames: ["Ирина"],
  participantCount: 2,
};

describe("ChatListItem", () => {
  it("marks the current conversation and keeps the exact unread count accessible", () => {
    const onClick = vi.fn();
    const { rerender } = render(
      <ChatListItem chat={chat} isActive onClick={onClick} />,
    );
    const button = screen.getByRole("button");
    expect(button).toHaveAttribute("aria-current", "true");
    expect(
      screen.getByRole("img", { name: "Непрочитанных: 137" }),
    ).toHaveTextContent("99+");
    fireEvent.click(button);
    expect(onClick).toHaveBeenCalledOnce();
    rerender(<ChatListItem chat={chat} isActive={false} onClick={onClick} />);
    expect(button).not.toHaveAttribute("aria-current");
  });

  it("does not announce unread messages for a read conversation", () => {
    render(
      <ChatListItem
        chat={{ ...chat, unreadCount: 0 }}
        isActive={false}
        onClick={vi.fn()}
      />,
    );
    expect(
      screen.queryByRole("img", { name: /Непрочитанных/ }),
    ).not.toBeInTheDocument();
  });
});
