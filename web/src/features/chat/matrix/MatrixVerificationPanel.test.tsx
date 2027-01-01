import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { MatrixVerificationPanel } from "./MatrixVerificationPanel";
import type { MatrixSession } from "./matrixSession";
import type { VerificationSnapshot } from "./matrixVerification";

function fixture(snapshot: VerificationSnapshot) {
  const controller = {
    snapshot: () => snapshot,
    subscribe: vi.fn(() => () => undefined),
    accept: vi.fn(async () => undefined),
    confirm: vi.fn(async () => undefined),
    mismatch: vi.fn(),
    cancel: vi.fn(async () => undefined),
    requestOwnDevice: vi.fn(async () => undefined),
    requestUser: vi.fn(async () => undefined),
  };
  const transport = { open: vi.fn() };
  return {
    controller,
    transport,
    session: {
      verification: controller,
      client: { getUserId: () => "@own:example.org" },
      transport,
    } as unknown as MatrixSession,
  };
}

afterEach(cleanup);

describe("Matrix trust presentation", () => {
  it("shows an incoming request without automatically accepting or approving", async () => {
    const { controller, session } = fixture({
      phase: "requested",
      incoming: true,
      flowID: "request-1",
      peer: "@peer:example.org",
      device: "ABC",
    });
    const onPending = vi.fn();
    render(
      <MatrixVerificationPanel
        session={session}
        chatID="chat"
        onError={vi.fn()}
        onPending={onPending}
      />,
    );
    expect(screen.getByText("Входящий запрос проверки")).toBeVisible();
    expect(screen.getByText("@peer:example.org")).toBeVisible();
    expect(onPending).toHaveBeenCalledWith(true);
    expect(controller.accept).not.toHaveBeenCalled();
    expect(controller.confirm).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Принять запрос" }));
    await waitFor(() =>
      expect(controller.accept).toHaveBeenCalledWith("request-1"),
    );
    expect(controller.confirm).not.toHaveBeenCalled();
  });

  it("requires an explicit click and complete SAS for approval", async () => {
    const { controller, session } = fixture({
      phase: "comparing",
      flowID: "request-2",
      emoji: Array.from({ length: 7 }, (_, index) => ["🌳", `Tree ${index}`]),
    });
    render(
      <MatrixVerificationPanel
        session={session}
        chatID="chat"
        onError={vi.fn()}
      />,
    );
    expect(
      screen.getByRole("list", { name: "Семь символов проверки" }),
    ).toBeVisible();
    expect(screen.getAllByRole("listitem")).toHaveLength(7);
    expect(controller.confirm).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Все коды совпадают" }));
    await waitFor(() =>
      expect(controller.confirm).toHaveBeenCalledWith("request-2"),
    );
    expect(controller.mismatch).not.toHaveBeenCalled();
  });

  it("disables confirmation when a partial SAS is received", () => {
    const { controller, session } = fixture({
      phase: "comparing",
      flowID: "request-3",
      decimal: [1234, 5678],
    });
    render(
      <MatrixVerificationPanel
        session={session}
        chatID="chat"
        onError={vi.fn()}
      />,
    );
    expect(
      screen.getByRole("button", { name: "Все коды совпадают" }),
    ).toBeDisabled();
    expect(screen.getByText(/код ещё не получен полностью/)).toBeVisible();
    expect(controller.confirm).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Коды не совпадают" }));
    expect(controller.mismatch).toHaveBeenCalledWith("request-3");
  });

  it("does not initiate peer verification in a conversation left while opening", async () => {
    const { controller, transport, session } = fixture({ phase: "idle" });
    let resolveRoom!: (value: unknown) => void;
    transport.open.mockReturnValue(
      new Promise((resolve) => {
        resolveRoom = resolve;
      }),
    );
    const onError = vi.fn();
    const { rerender } = render(
      <MatrixVerificationPanel
        session={session}
        chatID="old"
        onError={onError}
      />,
    );
    fireEvent.click(
      screen.getByRole("button", { name: "Проверить собеседника" }),
    );
    expect(transport.open).toHaveBeenCalledWith("old");
    rerender(
      <MatrixVerificationPanel
        session={session}
        chatID="new"
        onError={onError}
      />,
    );
    resolveRoom({
      roomId: "!room",
      getMembers: () => [{ membership: "join", userId: "@peer:example.org" }],
    });
    await waitFor(() =>
      expect(
        screen.getByRole("button", { name: "Проверить собеседника" }),
      ).toBeEnabled(),
    );
    expect(controller.requestUser).not.toHaveBeenCalled();
  });
});
