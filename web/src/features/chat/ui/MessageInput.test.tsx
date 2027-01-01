import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { MessageInput } from "./MessageInput";

function callbacks() {
  return {
    onSend: vi.fn<(text: string) => Promise<void>>(async () => undefined),
    onSendVoice: vi.fn<(recording: Blob) => Promise<void>>(
      async () => undefined,
    ),
    onTypingStart: vi.fn(),
    onTypingStop: vi.fn(),
  };
}

class RecorderStub {
  static isTypeSupported() {
    return true;
  }
  static instances: RecorderStub[] = [];
  state = "inactive";
  onstop: (() => void) | null = null;
  ondataavailable: ((event: { data: Blob }) => void) | null = null;
  onerror: (() => void) | null = null;
  constructor() {
    RecorderStub.instances.push(this);
  }
  start() {
    this.state = "recording";
  }
  stop() {
    this.state = "inactive";
    this.ondataavailable?.({ data: new Blob(["recorded"]) });
    this.onstop?.();
  }
}

function mockMediaDevices(getUserMedia: () => Promise<MediaStream>) {
  const navigatorDescriptor = Object.getOwnPropertyDescriptor(
    navigator,
    "mediaDevices",
  );
  Object.defineProperty(navigator, "mediaDevices", {
    configurable: true,
    value: { getUserMedia },
  });
  return () => {
    if (navigatorDescriptor) {
      Object.defineProperty(navigator, "mediaDevices", navigatorDescriptor);
    } else {
      Reflect.deleteProperty(navigator, "mediaDevices");
    }
  };
}

describe("MessageInput", () => {
  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    RecorderStub.instances = [];
  });

  it("does not send a partially composed IME message", async () => {
    const props = callbacks();
    render(<MessageInput {...props} />);
    const input = screen.getByRole("textbox", { name: "Сообщение" });
    fireEvent.change(input, { target: { value: "こんにちは" } });
    fireEvent.keyDown(input, { key: "Enter", isComposing: true });
    expect(props.onSend).not.toHaveBeenCalled();
    fireEvent.keyDown(input, { key: "Enter", isComposing: false });
    await waitFor(() =>
      expect(props.onSend).toHaveBeenCalledWith("こんにちは"),
    );
  });

  it("keeps rejected text available and only signals one typing start", async () => {
    const props = callbacks();
    props.onSend.mockRejectedValueOnce(new Error("offline"));
    render(<MessageInput {...props} />);
    const input = screen.getByRole("textbox", { name: "Сообщение" });
    fireEvent.change(input, { target: { value: "Hel" } });
    fireEvent.change(input, { target: { value: "Hello" } });
    expect(props.onTypingStart).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole("button", { name: "Отправить" }));
    await waitFor(() => expect(input).toHaveValue("Hello"));
    expect(props.onTypingStop).toHaveBeenCalledTimes(1);
  });

  it("does not carry a draft or pending typing state into a different room", () => {
    const previous = callbacks();
    const next = callbacks();
    const { rerender } = render(<MessageInput key="old" {...previous} />);
    fireEvent.change(screen.getByRole("textbox"), {
      target: { value: "Private old draft" },
    });
    rerender(<MessageInput key="new" {...next} />);
    expect(screen.getByRole("textbox")).toHaveValue("");
    expect(previous.onTypingStop).toHaveBeenCalledTimes(1);
    expect(next.onTypingStart).not.toHaveBeenCalled();
  });

  it("releases a late microphone permission after the composer unmounts", async () => {
    vi.stubGlobal("MediaRecorder", RecorderStub);
    let allow!: (stream: MediaStream) => void;
    const pending = new Promise<MediaStream>((resolve) => {
      allow = resolve;
    });
    const requestPermission = vi.fn(() => pending);
    const restore = mockMediaDevices(requestPermission);
    try {
      const props = callbacks();
      const stop = vi.fn();
      const { unmount } = render(<MessageInput {...props} />);
      fireEvent.click(
        screen.getByRole("button", { name: "Записать голосовое сообщение" }),
      );
      expect(requestPermission).toHaveBeenCalledTimes(1);
      unmount();
      await act(async () => {
        allow({ getTracks: () => [{ stop }] } as unknown as MediaStream);
        await pending;
      });
      expect(stop).toHaveBeenCalledTimes(1);
      expect(RecorderStub.instances).toHaveLength(0);
      expect(props.onSendVoice).not.toHaveBeenCalled();
    } finally {
      restore();
    }
  });

  it("cancels an in-progress recording when changing chats", async () => {
    vi.stubGlobal("MediaRecorder", RecorderStub);
    const stop = vi.fn();
    const restore = mockMediaDevices(
      async () =>
        ({
          getTracks: () => [{ stop }],
        }) as unknown as MediaStream,
    );
    try {
      const previous = callbacks();
      const next = callbacks();
      const { rerender } = render(<MessageInput key="old" {...previous} />);
      fireEvent.click(
        screen.getByRole("button", { name: "Записать голосовое сообщение" }),
      );
      await screen.findByText("Идёт запись");
      rerender(<MessageInput key="new" {...next} />);
      expect(stop).toHaveBeenCalledTimes(1);
      expect(previous.onSendVoice).not.toHaveBeenCalled();
      expect(next.onSendVoice).not.toHaveBeenCalled();
      expect(screen.queryByText("Идёт запись")).not.toBeInTheDocument();
    } finally {
      restore();
    }
  });
});
