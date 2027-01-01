import { afterEach, describe, expect, it, vi } from "vitest";
import {
  decodeRealtimeEvent,
  RealtimeClient,
} from "@/features/chat/realtime/realtimeClient";
import {
  clearLegacyAccessToken,
  setLegacyAccessToken,
} from "@/shared/auth/legacySession";

class WebSocketStub {
  static readonly OPEN = 1;
  static instances: WebSocketStub[] = [];

  readonly url: string;
  readyState = 0;
  onopen: (() => void) | null = null;
  onmessage: ((event: { data: string }) => void) | null = null;
  onerror: (() => void) | null = null;
  onclose: ((event: { code: number }) => void) | null = null;

  constructor(url: string | URL) {
    this.url = String(url);
    WebSocketStub.instances.push(this);
  }

  close() {}

  send = vi.fn();
}

describe("decodeRealtimeEvent", () => {
  afterEach(() => {
    clearLegacyAccessToken();
    WebSocketStub.instances = [];
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it("opens a clean cookie-authenticated URL without a query token", () => {
    vi.stubGlobal("WebSocket", WebSocketStub);
    const client = new RealtimeClient();

    client.connect();

    expect(WebSocketStub.instances).toHaveLength(1);
    const socketUrl = new URL(WebSocketStub.instances[0].url);
    expect(socketUrl.search).toBe("");
    expect(socketUrl.hash).toBe("");
    expect(socketUrl.searchParams.has("token")).toBe(false);

    client.disconnect();
  });

  it("uses a query token only for an in-memory legacy session", () => {
    vi.stubGlobal("WebSocket", WebSocketStub);
    setLegacyAccessToken("legacy-token");
    const client = new RealtimeClient();

    client.connect();

    const socketUrl = new URL(WebSocketStub.instances[0].url);
    expect(socketUrl.searchParams.get("token")).toBe("legacy-token");

    client.disconnect();
  });

  it("returns typed payload for message ack envelopes", () => {
    const result = decodeRealtimeEvent({
      event: "message.send.ack",
      data: {
        chatID: "chat-1",
        clientMessageId: "client-1",
        message: {
          id: "server-1",
        },
      },
    });

    expect(result).toMatchObject({
      chatID: "chat-1",
      clientMessageId: "client-1",
    });
  });

  it("will not send until the server authenticates the socket", () => {
    vi.stubGlobal("WebSocket", WebSocketStub);
    const client = new RealtimeClient();
    client.connect();
    const socket = WebSocketStub.instances[0];
    socket.readyState = WebSocketStub.OPEN;
    expect(() => client.sendEvent("message.send", {})).toThrow();
    socket.onmessage?.({
      data: JSON.stringify({ event: "connection.ready", data: {} }),
    });
    client.sendEvent("message.send", { text: "Hi" });
    expect(socket.send).toHaveBeenCalledTimes(1);
    client.disconnect();
  });

  it("ignores messages and close events from a superseded socket", () => {
    vi.useFakeTimers();
    vi.stubGlobal("WebSocket", WebSocketStub);
    const onEvent = vi.fn();
    const client = new RealtimeClient({ onEvent });
    client.connect();
    const old = WebSocketStub.instances[0];
    client.reconnect();
    const current = WebSocketStub.instances[1];
    old.onmessage?.({
      data: JSON.stringify({ event: "message.created", data: {} }),
    });
    old.onclose?.({ code: 1006 });
    current.onmessage?.({
      data: JSON.stringify({ event: "connection.ready", data: {} }),
    });
    current.onmessage?.({
      data: JSON.stringify({
        event: "message.created",
        data: { chatID: "current" },
      }),
    });
    vi.advanceTimersByTime(20_000);
    expect(onEvent).toHaveBeenCalledTimes(1);
    expect(WebSocketStub.instances).toHaveLength(2);
    client.disconnect();
  });

  it("manual reconnect clears a pending backoff; disconnect never reconnects", () => {
    vi.useFakeTimers();
    vi.stubGlobal("WebSocket", WebSocketStub);
    const client = new RealtimeClient();
    client.connect();
    WebSocketStub.instances[0].onclose?.({ code: 1006 });
    client.reconnect();
    vi.advanceTimersByTime(20_000);
    expect(WebSocketStub.instances).toHaveLength(2);
    WebSocketStub.instances[1].onclose?.({ code: 1006 });
    client.disconnect();
    vi.advanceTimersByTime(20_000);
    expect(WebSocketStub.instances).toHaveLength(2);
  });
});
