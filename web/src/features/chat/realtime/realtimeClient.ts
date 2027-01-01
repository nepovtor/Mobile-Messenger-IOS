import { appConfig } from "@/config/api";
import { getLegacyAccessToken } from "@/shared/auth/legacySession";
import type {
  ConnectionState,
  MessageAckEvent,
  MessageCreatedEvent,
  MessageFailedEvent,
  RealtimeEnvelope,
  ReadEvent,
  TypingEvent,
} from "@/features/chat/realtime/realtimeTypes";

type RealtimeHandlers = {
  onConnectionStateChange?: (
    state: ConnectionState,
    reason?: string,
    retryCount?: number,
  ) => void;
  onEvent?: (event: RealtimeEnvelope) => void;
};

export class RealtimeClient {
  private socket: WebSocket | null = null;
  private reconnectTimer: number | null = null;
  private shouldReconnect = false;
  private authenticated = false;
  private retryCount = 0;
  private handlers: RealtimeHandlers;

  constructor(handlers: RealtimeHandlers = {}) {
    this.handlers = handlers;
  }

  connect() {
    this.shouldReconnect = true;
    if (!this.socket && this.reconnectTimer === null) {
      this.openSocket();
    }
  }

  reconnect() {
    this.disconnect();
    this.connect();
  }

  disconnect() {
    this.shouldReconnect = false;
    this.authenticated = false;
    if (this.reconnectTimer !== null) {
      window.clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.socket) {
      const socket = this.socket;
      this.socket = null;
      socket.close(1000, "disconnect");
    }
    this.retryCount = 0;
    this.handlers.onConnectionStateChange?.("disconnected");
  }

  sendEvent(event: string, data: unknown) {
    if (
      !this.socket ||
      !this.authenticated ||
      this.socket.readyState !== WebSocket.OPEN
    ) {
      throw new Error("WebSocket disconnected");
    }

    this.socket.send(JSON.stringify({ event, data }));
  }

  private openSocket() {
    const state = this.retryCount === 0 ? "connecting" : "reconnecting";
    this.handlers.onConnectionStateChange?.(state, undefined, this.retryCount);

    const url = new URL(appConfig.websocketUrl);
    url.search = "";
    url.hash = "";
    const legacyAccessToken = getLegacyAccessToken();
    if (legacyAccessToken) {
      url.searchParams.set("token", legacyAccessToken);
    }

    this.authenticated = false;
    const socket = new WebSocket(url.toString());
    this.socket = socket;

    socket.onmessage = (message) => {
      if (this.socket !== socket) return;
      try {
        const envelope = JSON.parse(message.data) as RealtimeEnvelope;
        if (envelope.event === "connection.ready") {
          this.authenticated = true;
          this.retryCount = 0;
          this.handlers.onConnectionStateChange?.("connected");
          return;
        }
        if (this.authenticated) this.handlers.onEvent?.(envelope);
      } catch {
        this.handlers.onConnectionStateChange?.(
          "failed",
          "Realtime event decoding failed.",
        );
      }
    };

    socket.onerror = () => {
      if (this.socket !== socket) return;
      this.authenticated = false;
      this.handlers.onConnectionStateChange?.(
        "failed",
        "Realtime connection failed.",
      );
    };

    socket.onclose = (event) => {
      if (this.socket !== socket) return;
      this.socket = null;
      this.authenticated = false;
      if (!this.shouldReconnect) {
        this.handlers.onConnectionStateChange?.("disconnected");
        return;
      }
      if (event.code === 4001) {
        this.shouldReconnect = false;
        this.handlers.onConnectionStateChange?.(
          "failed",
          "Session expired. Please sign in again.",
        );
        return;
      }

      this.retryCount += 1;
      this.handlers.onConnectionStateChange?.(
        "reconnecting",
        "Reconnecting to realtime…",
        this.retryCount,
      );
      const delay = Math.min(1000 * 2 ** (this.retryCount - 1), 10000);
      this.reconnectTimer = window.setTimeout(() => {
        this.reconnectTimer = null;
        if (this.shouldReconnect && !this.socket) this.openSocket();
      }, delay);
    };
  }
}

export function decodeRealtimeEvent(envelope: RealtimeEnvelope) {
  switch (envelope.event) {
    case "message.created":
      return envelope.data as MessageCreatedEvent;
    case "message.send.ack":
      return envelope.data as MessageAckEvent;
    case "message.failed":
      return envelope.data as MessageFailedEvent;
    case "typing.started":
    case "typing.stopped":
      return envelope.data as TypingEvent;
    case "message.read":
      return envelope.data as ReadEvent;
    default:
      return envelope.data;
  }
}
