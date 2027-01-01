import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, describe, expect, it, vi } from "vitest";
import { Sidebar } from "@/components/layout/Sidebar";

vi.mock("@/features/push/ui/PushNotificationsPanel", () => ({
  PushNotificationsPanel: () => <div>Уведомления</div>,
}));

afterEach(cleanup);

describe("Sidebar accessibility", () => {
  it("closes the profile disclosure with Escape and returns keyboard focus", () => {
    render(
      <MemoryRouter>
        <Sidebar
          user={{
            userID: "sample",
            displayName: "Мария",
            contact: "+100000000",
            method: "phone",
          }}
          chats={[]}
          contacts={[]}
          selectedChatId={null}
          isLoading={false}
          isLoadingContacts={false}
          connectionState="connected"
          isAddingContact={false}
          openingContactId={null}
          removingContactId={null}
          onSelectChat={vi.fn()}
          onOpenContact={async () => true}
          onAddContact={async () => true}
          onRemoveContact={async () => true}
          onUpdateDisplayName={async () => undefined}
          onLogout={vi.fn()}
        />
      </MemoryRouter>,
    );
    const trigger = screen.getByRole("button", { name: "Профиль" });
    expect(trigger).toHaveAttribute("aria-expanded", "false");
    fireEvent.click(trigger);
    const region = screen.getByRole("region", { name: "Настройки профиля" });
    expect(trigger).toHaveAttribute("aria-controls", region.id);
    const edit = screen.getByRole("button", { name: "Изменить имя" });
    edit.focus();
    fireEvent.keyDown(edit, { key: "Escape" });
    expect(trigger).toHaveFocus();
    expect(trigger).toHaveAttribute("aria-expanded", "false");
    expect(region).not.toBeInTheDocument();
  });
});
